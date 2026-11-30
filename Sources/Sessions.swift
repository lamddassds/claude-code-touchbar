import Cocoa

// Several chats: what the Claude desktop app knows about each one, and the overview that appears when you
// hold Clawd: one little Clawd per running chat, wearing its model's hat, with the chat's name.

/// Read from the first 8 KB of the desktop app's own session files (the rest, often near 1 MB, is never read):
/// the chat's title, model and effort, whether ultracode is on, and when you last had it open.
/// Terminal sessions aren't in there; they fall back to the project's name.
enum DesktopChats {
    struct Info {
        var title: String
        var model: String        // alias the app shows ("fable", "opus") or a full id
        var effort: String
        var ultracode: Bool?     // sessionSettings.ultracode
        var focusedAt: Double    // ms since 1970: the chat you have open has the newest
        var archived: Bool
    }

    private static var index: [String: Info] = [:]   // keyed by the CLI session id (= the hook's session_id)
    private static var at: Double = -1000
    private static let root = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Claude/claude-code-sessions")

    /// Re-read every 5 s off the main thread (it walks a folder of ~170 files), so drawing never waits on it.
    /// `fresh`: read the files right now (before typing into a chat).
    private static let queue = DispatchQueue(label: "touchbarclaude.desktopchats", qos: .utility)
    private static var loading = false
    static func info(_ sessionId: String, fresh: Bool = false) -> Info? {
        let now = CACurrentMediaTime()
        if fresh {
            at = now
            index = scan()
        } else if now - at > 5, !loading {
            at = now
            loading = true
            queue.async {
                let next = scan()
                DispatchQueue.main.async { index = next; loading = false }
            }
        }
        return index[sessionId]
    }

    /// The chat you opened last in the Claude app: the one its window shows.
    static func newestFocused() -> String? {
        index.filter { !$0.value.archived }.max { $0.value.focusedAt < $1.value.focusedAt }?.key
    }

    private static func scan() -> [String: Info] {
        let fm = FileManager.default
        guard let walk = fm.enumerator(at: root, includingPropertiesForKeys: [.contentModificationDateKey],
                                       options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return [:] }
        let cutoff = Date().addingTimeInterval(-12 * 3600)   // the bar forgets sessions after 12 h anyway
        var next: [String: Info] = [:]
        for case let url as URL in walk where url.pathExtension == "json" && url.lastPathComponent.hasPrefix("local_") {
            guard let changed = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
                  changed > cutoff, let fh = try? FileHandle(forReadingFrom: url) else { continue }
            let head = String(decoding: (try? fh.read(upToCount: 8192)) ?? Data(), as: UTF8.self)
            try? fh.close()
            guard let cli = string(head, "cliSessionId") else { continue }
            next[cli] = Info(title: string(head, "title") ?? "", model: string(head, "model") ?? "",
                             effort: string(head, "effort") ?? "", ultracode: bool(head, "ultracode"),
                             focusedAt: number(head, "lastFocusedAt") ?? 0, archived: bool(head, "isArchived") ?? false)
        }
        return next
    }

    /// The first `"key":"value"` in the text, JSON-unescaped.
    private static func string(_ s: String, _ key: String) -> String? {
        guard let re = try? NSRegularExpression(pattern: "\"\(key)\":\"((?:[^\"\\\\]|\\\\.)*)\""),
              let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)),
              let r = Range(m.range(at: 1), in: s) else { return nil }
        let raw = String(s[r])
        return (try? JSONSerialization.jsonObject(with: Data("[\"\(raw)\"]".utf8)) as? [String])?.first ?? raw
    }
    private static func bool(_ s: String, _ key: String) -> Bool? {
        if s.contains("\"\(key)\":true") { return true }
        if s.contains("\"\(key)\":false") { return false }
        return nil
    }
    private static func number(_ s: String, _ key: String) -> Double? {
        guard let re = try? NSRegularExpression(pattern: "\"\(key)\":([0-9]+)"),
              let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)),
              let r = Range(m.range(at: 1), in: s) else { return nil }
        return Double(s[r])
    }
}

/// One running chat, as the overview shows it.
struct ChatItem {
    var id: String
    var mood: Mood
    var model: String     // a model id or alias, for the hat
    var title: String
    var shown: Bool       // the one the bar is about
}

enum SessionsRenderer {
    private static let titleFont = NSFont.systemFont(ofSize: 11.5, weight: .semibold)
    private static let stateFont = NSFont.systemFont(ofSize: 9.5, weight: .semibold)

    private static func stateWord(_ m: Mood) -> (String, NSColor) {
        switch m {
        case .working: return ("working", NSColor(srgbRed: 0xD9 / 255, green: 0x77 / 255, blue: 0x57 / 255, alpha: 1))
        case .waiting: return ("needs you", NSColor(srgbRed: 0xF2 / 255, green: 0xC1 / 255, blue: 0x4E / 255, alpha: 1))
        case .done: return ("done", NSColor(srgbRed: 0x8B / 255, green: 0xD1 / 255, blue: 0x7C / 255, alpha: 1))
        case .idle: return ("idle", NSColor(white: 1, alpha: 0.45))
        }
    }

    /// A row of little Clawds, one per chat, each in its model's hat and doing what its chat does, with the
    /// chat's name and state. The one on the bar sits on a soft plate. More than fit: "+N" at the end.
    /// Returns each chat's tap area.
    static func draw(_ c: CGContext, bounds: CGRect, items: [ChatItem], now: Double) -> [(String, CGRect)] {
        guard !items.isEmpty else { return [] }
        let minSlot: CGFloat = 112, gap: CGFloat = 4
        let fit = max(1, Int((bounds.width - 8 + gap) / (minSlot + gap)))
        let shown = Array(items.prefix(fit))
        let extra = items.count - shown.count
        let room = bounds.width - 8 - (extra > 0 ? 34 : 0)
        let slotW = min(170, (room - gap * CGFloat(shown.count - 1)) / CGFloat(shown.count))
        var x = bounds.minX + 4
        var hits: [(String, CGRect)] = []
        let saved = Renderer.outfit
        for (i, item) in shown.enumerated() {
            let r = CGRect(x: x, y: bounds.minY + 1, width: slotW, height: bounds.height - 2)
            if item.shown {
                c.setFillColor(CGColor(gray: 1, alpha: 0.1))
                c.addPath(CGPath(roundedRect: r, cornerWidth: 7, cornerHeight: 7, transform: nil))
                c.fillPath()
            }
            // Each little Clawd does what its chat does; offset in time so they don't move in step.
            let t = item.mood == .done ? 4 + (now + Double(i)).truncatingRemainder(dividingBy: 3) : now + Double(i) * 0.7
            Renderer.outfit = Outfit.forModel(item.model)
            c.saveGState()
            c.clip(to: CGRect(x: r.minX, y: bounds.minY, width: 42, height: bounds.height))
            Renderer.draw(c, bounds: CGRect(x: r.minX, y: bounds.minY, width: 46, height: bounds.height),
                          scene: Scene(mood: item.mood, t: t, title: "", subtitle: ""), compact: true)
            c.restoreGState()
            let tx = r.minX + 42, tw = r.maxX - tx - 4
            let para = NSMutableParagraphStyle()
            para.lineBreakMode = .byTruncatingTail
            NSAttributedString(string: item.title.isEmpty ? "Chat" : item.title, attributes: [
                .font: titleFont, .foregroundColor: NSColor(white: 1, alpha: item.shown ? 1 : 0.85), .paragraphStyle: para])
                .draw(with: NSRect(x: tx, y: bounds.minY + 2, width: tw, height: 15), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
            let (word, col) = stateWord(item.mood)
            NSAttributedString(string: word, attributes: [.font: stateFont, .foregroundColor: col])
                .draw(at: NSPoint(x: tx, y: bounds.minY + 16))
            hits.append((item.id, r))
            x += slotW + gap
        }
        Renderer.outfit = saved
        if extra > 0 {
            let s = NSAttributedString(string: "+\(extra)", attributes: [.font: titleFont, .foregroundColor: NSColor(white: 1, alpha: 0.55)])
            s.draw(at: NSPoint(x: bounds.maxX - 4 - s.size().width, y: bounds.midY - s.size().height / 2))
        }
        return hits
    }
}
