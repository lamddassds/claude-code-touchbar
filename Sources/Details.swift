import Cocoa

/// What we know about one Claude Code session, read from its transcript (.jsonl).
/// Anything that isn't known for sure stays empty, and the details view hides it.
struct SessionDetails: Equatable {
    var model = ""            // e.g. "claude-opus-5-5", from the latest reply
    var effort = ""           // e.g. "medium", from the latest reply
    var contextTokens = 0     // tokens in the context window as of the latest reply
    var fast = false          // the latest reply came from fast mode (usage.speed == "fast")
    var lastReply: Date?
    var project = ""
    var branch = ""

    var modelName: String { Self.prettyModel(model) }

    /// The model id without its "[1m]" marker or release date ("-20251001", or "@20251001" on Vertex).
    static func baseModel(_ id: String) -> String {
        id.replacingOccurrences(of: "[1m]", with: "")
            .replacingOccurrences(of: "[-@][0-9]{8}$", with: "", options: .regularExpression)
    }

    static func prettyModel(_ id: String) -> String {
        guard id.hasPrefix("claude-") else { return id }
        // The family may come before or after the version: claude-opus-5-5, claude-3-5-sonnet.
        let parts = baseModel(id).dropFirst(7).split(separator: "-").map(String.init)
        let isNumber = { (p: String) in p.allSatisfy { $0.isNumber || $0 == "." } }
        guard let family = parts.first(where: { !isNumber($0) }) else { return id }
        let version = parts.filter { isNumber($0) && $0.count <= 3 }.joined(separator: ".")
        return family.prefix(1).uppercased() + family.dropFirst() + (version.isEmpty ? "" : " " + version)
    }
}

/// Reads transcripts incrementally (only the bytes appended since the last read).
final class TranscriptReader {
    private struct Cache {
        var offset: UInt64 = 0
        var details = SessionDetails()
        var tail = Data()
    }
    private var cache: [String: Cache] = [:]
    private let iso: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    /// How much of the end of a transcript to read the first time. Transcripts of long chats are 100+ MB,
    /// and the latest reply (model, effort, context) is always near the end.
    private static let firstTail: UInt64 = 1 << 20

    /// nil until the session's first message, when its transcript is created.
    func details(transcript path: String) -> SessionDetails? {
        guard let fh = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? fh.close() }
        var c = cache[path] ?? Cache()
        let size = (try? fh.seekToEnd()) ?? 0
        if size < c.offset { c = Cache() }   // file was rewritten
        if size > c.offset {
            if c.offset == 0, size > Self.firstTail {
                // First look at a big file: start near the end and reach back further only if no reply is in there.
                var back = Self.firstTail
                while true {
                    let start = size > back ? size - back : 0
                    var probe = Cache()
                    ingest(fh, from: start, into: &probe, dropPartialFirstLine: start > 0)
                    if !probe.details.model.isEmpty || start == 0 { c = probe; break }
                    back *= 6
                }
            } else {
                ingest(fh, from: c.offset, into: &c, dropPartialFirstLine: false)
            }
        }
        cache[path] = c
        return c.details
    }

    /// Reads from `offset` to the end and applies every complete line; a half-written last line waits for next time.
    private func ingest(_ fh: FileHandle, from offset: UInt64, into c: inout Cache, dropPartialFirstLine: Bool) {
        try? fh.seek(toOffset: offset)
        let new = fh.readDataToEndOfFile()
        c.offset = offset + UInt64(new.count)
        var lines = (c.tail + new).split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: false)
        c.tail = Data(lines.removeLast())
        if dropPartialFirstLine, !lines.isEmpty { lines.removeFirst() }   // we started in the middle of a line
        for line in lines where !line.isEmpty { apply(Data(line), to: &c) }
    }

    private func apply(_ line: Data, to c: inout Cache) {
        guard let obj = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { return }
        if (obj["isSidechain"] as? Bool) == true { return }   // subagent traffic: not the main context
        if obj["subtype"] as? String == "compact_boundary" { c.details.contextTokens = 0 }   // unknown until the next reply
        guard obj["type"] as? String == "assistant", let msg = obj["message"] as? [String: Any],
              let model = msg["model"] as? String, model != "<synthetic>" else { return }   // synthetic: error notices, not replies
        let u = msg["usage"] as? [String: Any] ?? [:]
        let n = { (k: String) in (u[k] as? Int) ?? 0 }
        c.details.model = model
        c.details.effort = obj["effort"] as? String ?? ""
        c.details.fast = (u["speed"] as? String) == "fast"
        c.details.lastReply = (obj["timestamp"] as? String).flatMap(iso.date)
        let ctx = n("input_tokens") + n("cache_read_input_tokens") + n("cache_creation_input_tokens")
        if ctx > 0 { c.details.contextTokens = ctx }
    }
}

func compactTokens(_ n: Int) -> String {
    if n >= 1_000_000 { return String(format: n % 1_000_000 == 0 ? "%.0fM" : "%.1fM", Double(n) / 1_000_000) }
    if n >= 1000 { return "\(Int((Double(n) / 1000).rounded()))k" }
    return "\(n)"
}

/// Plan usage and context limit for one session, captured by the Touchbar Claude status line.
/// Only Claude Code in Terminal runs a status line, so other sessions have none of this.
struct Limits {
    static let freshFor: Double = 5 * 60   // plan usage is account-wide, so it goes out of date while you work elsewhere

    var fiveHour: Double?, fiveReset: Double?
    var week: Double?, weekReset: Double?
    var contextLimit: Int?

    static func read(sessionId: String, details d: SessionDetails, now: Date = Date(),
                     dir: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/claudebar/status")) -> Limits? {
        let url = dir.appendingPathComponent("\(sessionId).json")
        guard let reply = d.lastReply,
              let saved = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date,
              saved > reply.addingTimeInterval(-10),   // else left over from before the session moved elsewhere
              let data = try? Data(contentsOf: url),
              let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        var l = Limits()
        if let w = o["context_window"] as? [String: Any], !(w["current_usage"] is NSNull),
           let id = (o["model"] as? [String: Any])?["id"] as? String,
           SessionDetails.baseModel(id) == SessionDetails.baseModel(d.model) {
            l.contextLimit = (w["context_window_size"] as? Int).flatMap { $0 > 0 ? $0 : nil }
        }
        // Replies bring new numbers, so they must be saved after the latest one. The file is also rewritten
        // without new numbers, so their age counts from that reply.
        if saved >= reply, now.timeIntervalSince(reply) <= freshFor, let rl = o["rate_limits"] as? [String: Any] {
            func window(_ key: String) -> (Double, Double)? {
                guard let w = rl[key] as? [String: Any], let used = (w["used_percentage"] as? NSNumber)?.doubleValue,
                      let reset = (w["resets_at"] as? NSNumber)?.doubleValue, reset > now.timeIntervalSince1970 else { return nil }
                return (used, reset)
            }
            if let (used, reset) = window("five_hour") { l.fiveHour = used; l.fiveReset = reset }
            if let (used, reset) = window("seven_day") { l.week = used; l.weekReset = reset }
        }
        return l
    }
}

enum DetailsRenderer {
    /// Where MODEL and CONTEXT were drawn last (keys "model", "context"), so taps can find them.
    static var lastRects: [String: CGRect] = [:]
    private static let labelFont = NSFont.systemFont(ofSize: 9, weight: .semibold)
    private static let valueFont = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .medium)

    /// Calm on purpose: no switches here. Ultracode shows in the MODEL label (its letters flowing), fast mode
    /// as a small gold bolt after the model's name; both are set where the effort is (hold MODEL).
    /// `marks`: keys with a change waiting to be sent ("model", "context"), each gets a small orange dot.
    static func draw(_ c: CGContext, bounds: CGRect, details d: SessionDetails?, limits l: Limits?,
                     ultra: Bool = false, fast: Bool = false,
                     marks: Set<String> = [], now: Double = CACurrentMediaTime()) {
        lastRects = [:]
        var x = bounds.minX + 54
        guard let d, d != SessionDetails() else {
            text("No details for this session yet", NSFont.systemFont(ofSize: 12), .init(white: 1, alpha: 0.6),
                 at: NSPoint(x: x, y: bounds.midY - 8))
            return
        }
        let chipsMaxX = bounds.maxX
        var first = true
        func chip(_ label: String, _ value: String, gauge pct: Double? = nil, gaugeWidth: CGFloat = 32,
                  joined: Bool = false, maxWidth: CGFloat = .greatestFiniteMagnitude, key: String? = nil,
                  flowFrom: Int? = nil, bolt: Bool = false) {
            let room = min(maxWidth, chipsMaxX - 4 - x - (first ? 0 : joined ? 14 : 17))
            guard room > (pct == nil ? 24 : gaugeWidth + 6 + width(value, valueFont)) else { return }
            if joined && !first {   // same group as the previous one: no divider
                x += 14
            } else if !first {
                c.setFillColor(CGColor(gray: 1, alpha: 0.15))
                c.fill(CGRect(x: x + 8, y: bounds.minY + 5, width: 1, height: bounds.height - 10))
                x += 17
            }
            first = false
            let vx = x + (pct == nil ? 0 : gaugeWidth + 6)
            if let flowFrom {   // "MODEL · ULTRACODE": the level's letters flow like on the slider
                let s = NSMutableAttributedString(string: label, attributes: [.font: labelFont, .foregroundColor: NSColor(white: 1, alpha: 0.45)])
                for j in flowFrom..<label.count {
                    s.addAttribute(.foregroundColor, value: EffortSlider.flowColor(Double(j - flowFrom) * 0.07 - now * 0.35),
                                   range: NSRange(location: j, length: 1))
                }
                s.draw(at: NSPoint(x: x, y: bounds.minY + 1))
            } else {
                text(label, labelFont, NSColor(white: 1, alpha: 0.45), at: NSPoint(x: x, y: bounds.minY + 1), maxWidth: room)
            }
            if let pct { gauge(c, x: x, y: bounds.minY + 18, pct: pct, width: gaugeWidth) }
            let boltW: CGFloat = bolt ? 11 : 0
            text(value, valueFont, .white, at: NSPoint(x: vx, y: bounds.minY + 13), maxWidth: room - (vx - x) - boltW)
            let valueW = min(width(value, valueFont), room - (vx - x) - boltW)
            if bolt {   // fast mode is on
                Icons.draw(c, Icons.bolt, center: CGPoint(x: vx + ceil(valueW) + 7, y: bounds.minY + 21), px: 1.6, color: Self.gold.cgColor)
            }
            let w = min(room, ceil(max(width(label, labelFont), vx - x + valueW + boltW)))
            if let key { lastRects[key] = CGRect(x: x - 6, y: bounds.minY, width: w + 12, height: bounds.height) }
            x += w
        }

        if !d.model.isEmpty {
            let effort = ultra ? "ultracode" : d.effort
            let label = effort.isEmpty ? "MODEL" : "MODEL · \(effort.uppercased())"
            chip(label, d.modelName, maxWidth: 130, key: "model", flowFrom: ultra ? 8 : nil, bolt: fast)
        }
        if d.contextTokens > 0 {
            if let limit = l?.contextLimit {
                chip("CONTEXT", "\(compactTokens(d.contextTokens))/\(compactTokens(limit))",
                     gauge: Double(d.contextTokens) / Double(limit), key: "context")
            } else {
                chip("CONTEXT", compactTokens(d.contextTokens), key: "context")
            }
        }
        // Plan limits: one group, each a progress bar with its label and reset time on top.
        func limit(_ name: String, _ used: Double, _ reset: Double, joined: Bool) {
            let label = "\(name) ↻\(resetIn(reset))", value = "\(Int(used.rounded()))%"
            let bar = max(44, ceil(width(label, labelFont) - width(value, valueFont)) - 6)
            chip(label, value, gauge: used / 100, gaugeWidth: bar, joined: joined)
        }
        if let used = l?.fiveHour, let reset = l?.fiveReset { limit("5 HOURS", used, reset, joined: false) }
        if let used = l?.week, let reset = l?.weekReset { limit("WEEK", used, reset, joined: l?.fiveHour != nil) }
        if !d.project.isEmpty { chip("PROJECT", d.project + (d.branch.isEmpty ? "" : " (\(d.branch))")) }

        // A small orange dot on each change that is waiting to be sent (when the details close).
        c.setFillColor(CGColor(srgbRed: 0xD9 / 255, green: 0x77 / 255, blue: 0x57 / 255, alpha: 1))
        for key in marks {
            guard let r = lastRects[key] else { continue }
            c.fill(CGRect(x: r.maxX - 4, y: r.minY + 4, width: 4, height: 4))   // just right of the chip, clear of its text
        }
    }

    static let gold = NSColor(srgbRed: 0xF2 / 255, green: 0xC1 / 255, blue: 0x4E / 255, alpha: 1)
    private static let pillFont = NSFont.systemFont(ofSize: 10, weight: .bold)
    static func pillWidth(_ text: String, glyph: Bool) -> CGFloat { ceil(width(text, pillFont)) + 20 + (glyph ? 11 : 0) }

    /// A small switch: grey when off; when on, gold (FAST) or flowing warm colours (ultracode).
    /// Its tap area goes into `lastRects[key]` and is returned.
    @discardableResult
    static func pill(_ c: CGContext, key: String, text: String, on: Bool, x: CGFloat, w: CGFloat, bounds: CGRect,
                             glyph: [String]?, flow: Bool, now: Double) -> CGRect {
        let r = CGRect(x: x, y: bounds.midY - 11, width: w, height: 22)
        let plate: CGColor = !on ? CGColor(gray: 1, alpha: 0.09) : flow ? EffortSlider.flowColor(-now * 0.35, alpha: 0.2).cgColor : gold.withAlphaComponent(0.2).cgColor
        c.setFillColor(plate)
        c.addPath(CGPath(roundedRect: r, cornerWidth: 6, cornerHeight: 6, transform: nil))
        c.fillPath()
        if on {   // a thin ring in the same colour
            c.setStrokeColor(flow ? EffortSlider.flowColor(-now * 0.35, alpha: 0.75).cgColor : gold.withAlphaComponent(0.75).cgColor)
            c.setLineWidth(1)
            c.addPath(CGPath(roundedRect: r.insetBy(dx: 0.5, dy: 0.5), cornerWidth: 5.5, cornerHeight: 5.5, transform: nil))
            c.strokePath()
        }
        var tx = r.minX + 10
        if let glyph {
            Icons.draw(c, glyph, center: CGPoint(x: r.minX + 10 + 3, y: r.midY), px: 1.6, color: on ? gold.cgColor : CGColor(gray: 1, alpha: 0.5))
            tx += 11
        }
        let s = NSMutableAttributedString(string: text, attributes: [.font: pillFont,
            .foregroundColor: on ? (flow ? NSColor.white : gold) : NSColor(white: 1, alpha: 0.5)])
        if on && flow {
            for j in 0..<text.count {
                s.addAttribute(.foregroundColor, value: EffortSlider.flowColor(Double(j) * 0.09 - now * 0.35), range: NSRange(location: j, length: 1))
            }
        }
        s.draw(at: NSPoint(x: tx, y: r.midY - s.size().height / 2))
        lastRects[key] = r.insetBy(dx: -4, dy: -8)
        return lastRects[key]!
    }

    private static func width(_ s: String, _ f: NSFont) -> CGFloat {
        NSAttributedString(string: s, attributes: [.font: f]).size().width
    }

    private static func resetIn(_ epoch: Double) -> String {
        let m = Int(max(0, epoch - Date().timeIntervalSince1970) / 60)
        if m >= 24 * 60 { return "\(m / 1440)d\(m % 1440 / 60)h" }
        return m >= 60 ? "\(m / 60)h\(m % 60)m" : "\(m)m"
    }

    static func gauge(_ c: CGContext, x: CGFloat, y: CGFloat, pct: Double, width w: CGFloat = 32) {
        let h: CGFloat = 6
        c.setFillColor(CGColor(gray: 1, alpha: 0.18))
        c.fill(CGRect(x: x, y: y, width: w, height: h))
        let p = min(1, max(0, pct))
        let color: CGColor = p < 0.6 ? CGColor(srgbRed: 0.55, green: 0.82, blue: 0.49, alpha: 1)
            : p < 0.85 ? CGColor(srgbRed: 0.95, green: 0.76, blue: 0.31, alpha: 1)
            : CGColor(srgbRed: 0.91, green: 0.40, blue: 0.36, alpha: 1)
        c.setFillColor(color)
        c.fill(CGRect(x: x, y: y, width: max(1, w * CGFloat(p)), height: h))
    }

    private static func text(_ s: String, _ f: NSFont, _ col: NSColor, at p: NSPoint, maxWidth: CGFloat = .greatestFiniteMagnitude) {
        let para = NSMutableParagraphStyle()
        para.lineBreakMode = .byTruncatingTail
        let a = NSAttributedString(string: s, attributes: [.font: f, .foregroundColor: col, .paragraphStyle: para])
        if maxWidth < .greatestFiniteMagnitude {
            a.draw(with: NSRect(x: p.x, y: p.y, width: maxWidth, height: f.pointSize + 5), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        } else {
            a.draw(at: p)
        }
    }
}
