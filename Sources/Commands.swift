import Cocoa
import ApplicationServices

// Slash commands from the Touch Bar (/compact, /model …, /effort …): typed into the Claude chat in
// front and sent with Return, the same as typing them yourself. Claude Code switches at once.
// macOS asks once for Accessibility (System Settings → Privacy & Security → Accessibility).

enum KeyTyper {
    static var trusted: Bool { AXIsProcessTrusted() }

    /// Shows macOS's own "allow Accessibility" prompt (once; after that it's a switch in System Settings).
    static func askForPermission() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as NSString
        _ = AXIsProcessTrustedWithOptions([key: true] as NSDictionary as CFDictionary)
    }

    /// Text as text, whatever the keyboard layout (unicode key events, 16 UTF-16 units each),
    /// then Return a moment later: Claude Code reads a fast burst as a paste, and a Return inside
    /// one would make a new line instead of sending.
    static func type(_ text: String, pressReturn: Bool) {
        let source = CGEventSource(stateID: .hidSystemState)
        let units = Array(text.utf16)
        var from = 0
        while from < units.count {
            var to = min(from + 16, units.count)
            if to < units.count, UTF16.isLeadSurrogate(units[to - 1]) { to -= 1 }
            let piece = Array(units[from..<to])
            for down in [true, false] {
                guard let e = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: down) else { continue }
                e.keyboardSetUnicodeString(stringLength: piece.count, unicodeString: piece)
                e.flags = []
                e.post(tap: .cghidEventTap)
            }
            from = to
        }
        guard pressReturn else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { Self.pressReturn() }
    }

    static func pressReturn() {
        let source = CGEventSource(stateID: .hidSystemState)
        for down in [true, false] {
            guard let e = CGEvent(keyboardEventSource: source, virtualKey: 36, keyDown: down) else { continue }
            e.flags = []
            e.post(tap: .cghidEventTap)
        }
    }

    /// The text already in the focused text box of the app in front, if macOS lets us read it (nil = unknown).
    /// Used so a command is never typed after a draft: "e" + "/model fable" would go out as a message.
    static func focusedText(of app: NSRunningApplication) -> String? {
        let el = AXUIElementCreateApplication(app.processIdentifier)
        // Electron apps (the Claude app) only expose their text boxes once asked to.
        AXUIElementSetAttributeValue(el, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
              let f = focused, CFGetTypeID(f) == AXUIElementGetTypeID() else { return nil }
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(f as! AXUIElement, kAXValueAttribute as CFString, &value) == .success else { return nil }
        return value as? String
    }

    /// Waits (up to ~1 s) until no modifier key is held, so ⌘/⌃/⌥ can't turn the text into shortcuts.
    static func afterModifiersUp(_ action: @escaping () -> Void, waited: Int = 0) {
        let held = NSEvent.modifierFlags.intersection([.command, .control, .option, .shift])
        if held.isEmpty || waited >= 20 { action(); return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { afterModifiersUp(action, waited: waited + 1) }
    }
}

/// A short record of what the bar typed and whether it went out (~/.claude/claudebar/commands.log), so a command
/// that didn't arrive can be traced. Only the bar's own commands, never what's in your message box.
enum CommandLog {
    static func add(_ line: String) {
        let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/claudebar/commands.log")
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        var text = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        if text.count > 60_000 { text = String(text.suffix(30_000)) }
        text += "\(f.string(from: Date()))  \(line)\n"
        try? text.write(to: url, atomically: true, encoding: .utf8)
    }
}

enum ClaudeApps {
    static let desktop = "com.anthropic.claudefordesktop"
    /// Where Claude Code runs in a terminal or editor: typing there reaches its prompt.
    static let terminals: Set<String> = [
        "com.apple.Terminal", "com.googlecode.iterm2", "dev.warp.Warp-Stable", "net.kovidgoyal.kitty",
        "com.github.wez.wezterm", "co.zeit.hyper", "com.mitchellh.ghostty", "dev.zed.Zed",
        "com.microsoft.VSCode", "com.todesktop.230313mzl4w4u92", "com.exafunction.windsurf", "com.jetbrains.intellij",
    ]
    static func isClaudeApp(_ bundle: String?) -> Bool {
        guard let bundle else { return false }
        return bundle == desktop || terminals.contains(bundle)
    }
}

/// The pickers the details view opens: models (tap MODEL) and effort levels (hold MODEL).
enum Picker: Equatable {
    case model, effort
    /// Context and plan usage, big, with a Compact button (tap CONTEXT, or the usage meter).
    case usage

    var label: String { self == .model ? "MODEL" : self == .effort ? "EFFORT" : "USAGE" }
    var options: [(value: String, title: String)] {
        switch self {
        case .model: return ModelCatalog.options()
        case .effort: return EffortSlider.levels.map { ($0, $0) }
        case .usage: return []
        }
    }
    func command(_ value: String) -> String { (self == .model ? "/model " : "/effort ") + value }

    /// Which option the session uses now, so it can be marked.
    func current(_ d: SessionDetails?) -> String? {
        guard let d else { return nil }
        switch self {
        case .model: return ModelCatalog.family(of: d.model)
        case .effort: return d.effort.isEmpty ? nil : d.effort.lowercased()
        case .usage: return nil
        }
    }
}

/// What each model can do, from the model catalog Claude Code keeps on this Mac (~/.claude/cache/model-catalog,
/// newest file): its name, whether it has fast mode, and its effort levels. Ultracode needs the "xhigh" level.
/// Without a catalog it falls back to what Claude Code itself does: fast mode on Opus 5 / 4.8 and Fable 5.2,
/// xhigh (so ultracode) on every 5.x model and Opus 4.7 / 4.8. Accepts a full model id or a family alias.
/// (Ultracode also needs dynamic workflows on the account, which the bar can't see; that only shows when Claude refuses.)
enum ModelCaps {
    struct Entry { var id: String; var name: String; var fast: Bool; var efforts: [String]; var context: Int? = nil }
    private static var cache: (at: Double, entries: [Entry]) = (-1000, [])
    private static let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/cache/model-catalog")

    static func entries() -> [Entry] {
        let now = CACurrentMediaTime()
        if now - cache.at > 60 { cache = (now, load()) }
        return cache.entries
    }

    private static func load() -> [Entry] {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey]) else { return [] }
        let newest = files.filter { $0.pathExtension == "json" }.max {
            ((try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast)
                < ((try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast)
        }
        guard let url = newest, let data = try? Data(contentsOf: url), let root = try? JSONSerialization.jsonObject(with: data) else { return [] }
        var out: [Entry] = []
        func walk(_ o: Any) {
            if let d = o as? [String: Any] {
                if let id = d["id"] as? String, id.hasPrefix("claude-") {
                    let caps = d["capabilities"] as? [String] ?? []
                    let efforts = (d["runtime"] as? [String: Any])?["effort_levels"] as? [String] ?? []
                    out.append(Entry(id: SessionDetails.baseModel(id), name: d["display_name"] as? String ?? d["name"] as? String ?? "",
                                     fast: d["fast_mode"] != nil || caps.contains("fast_mode"), efforts: efforts,
                                     context: firstInt(d, "max_input_tokens")))
                }
                d.values.forEach(walk)
            } else if let a = o as? [Any] { a.forEach(walk) }
        }
        walk(root)
        // A model can appear more than once (the full entry, and short references elsewhere): merge them.
        var merged: [String: Entry] = [:]
        for e in out {
            var m = merged[e.id] ?? Entry(id: e.id, name: "", fast: false, efforts: [])
            if m.name.isEmpty { m.name = e.name }
            m.fast = m.fast || e.fast
            if e.efforts.count > m.efforts.count { m.efforts = e.efforts }
            m.context = max(m.context ?? 0, e.context ?? 0) > 0 ? max(m.context ?? 0, e.context ?? 0) : nil
            merged[e.id] = m
        }
        return Array(merged.values)
    }

    /// The first `key` holding a number anywhere inside `o`.
    private static func firstInt(_ o: Any, _ key: String) -> Int? {
        if let d = o as? [String: Any] {
            if let n = d[key] as? NSNumber { return n.intValue }
            for v in d.values { if let n = firstInt(v, key) { return n } }
        } else if let a = o as? [Any] {
            for v in a { if let n = firstInt(v, key) { return n } }
        }
        return nil
    }

    /// The model's context window (its input limit in the catalog), e.g. 1M.
    static func contextWindow(_ idOrFamily: String) -> Int? { idOrFamily.isEmpty ? nil : entry(idOrFamily)?.context }

    /// The catalog entry for an id ("claude-fable-5-2") or a family alias ("fable" → its newest model).
    static func entry(_ idOrFamily: String) -> Entry? {
        let id = idOrFamily.hasPrefix("claude-") ? SessionDetails.baseModel(idOrFamily) : (ModelCatalog.latestID(idOrFamily) ?? idOrFamily)
        return entries().first { $0.id == id }
    }

    static func fast(_ idOrFamily: String) -> Bool {
        if let e = entry(idOrFamily) { return e.fast }
        let id = idOrFamily.lowercased()
        return ["opus-5", "opus-4-8", "fable-5-2", "mythos-5-2"].contains { id.contains($0) } || id == "opus"
    }

    /// Effort levels, with "ultracode" added where xhigh exists. A model Claude's catalog lists is taken as
    /// listed (no levels = no effort, like Haiku 4.5); only an unknown one is guessed from its version.
    static func efforts(_ idOrFamily: String) -> [String] {
        var levels: [String]
        if let e = entry(idOrFamily) {
            levels = e.efforts
        } else {
            let id = idOrFamily.lowercased()
            let fam = ModelCatalog.family(of: id) ?? id
            let v = ModelCatalog.version(of: id)
            let five = ModelCatalog.order.contains(id) || (v.first ?? 0) >= 5 || id.contains("opus-4-7") || id.contains("opus-4-8")
            if five { levels = ["low", "medium", "high", "xhigh", "max"] }
            else if fam == "haiku" { levels = [] }
            else { levels = ["low", "medium", "high", "max"] }
        }
        return levels.contains("xhigh") ? levels + ["ultracode"] : levels
    }

    /// The level to use on a model: the one asked for if it has it, else the nearest one below
    /// (ultracode falls back to xhigh, not max). nil if the model has no effort levels.
    static func nearest(_ effort: String?, for idOrFamily: String) -> String? {
        let have = efforts(idOrFamily)
        guard let effort, !have.isEmpty else { return nil }
        if have.contains(effort) { return effort }
        let ladder = ["low", "medium", "high", "xhigh", "max"]
        let start = ladder.firstIndex(of: effort == "ultracode" ? "xhigh" : effort) ?? 2
        for i in stride(from: start, through: 0, by: -1) where have.contains(ladder[i]) { return ladder[i] }
        return have.first { $0 != "ultracode" }
    }

    static func ultracode(_ idOrFamily: String) -> Bool { efforts(idOrFamily).contains("ultracode") }
}

/// The models the picker offers: Haiku, Sonnet, Opus, Fable (small to big), each with the newest version
/// Claude knows on this Mac ("Opus 5.5"), then any other family it finds. Picking sends the family alias
/// (`/model opus`), which Claude Code resolves to the latest version, so the list keeps up by itself:
/// versions come from Claude's own files and from the models the sessions actually use.
enum ModelCatalog {
    static let order = ["haiku", "sonnet", "opus", "fable"]
    static var useFiles = true
    private static var seen: Set<String> = []
    private static var files: (at: Double, ids: [String]) = (-1000, [])
    private static let presets = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Claude/ccd-session-presets.json")

    /// A model a session used (call with each session's model id).
    static func noteSeen(_ id: String) {
        guard id.hasPrefix("claude-") else { return }
        seen.insert(SessionDetails.baseModel(id))
    }
    /// For pictures: fixed models, no files.
    static func useDemo(_ ids: [String]) { useFiles = false; seen = Set(ids) }

    private static func knownIDs() -> [String] {
        var all = seen
        if useFiles { all.formUnion(ModelCaps.entries().map(\.id)) }   // every model Claude Code knows here
        if useFiles {
            let now = CACurrentMediaTime()
            if now - files.at > 60 {
                var ids: [String] = []
                if let text = try? String(contentsOf: presets, encoding: .utf8),
                   let re = try? NSRegularExpression(pattern: "\"(claude-[a-z0-9.-]+)\"") {
                    for m in re.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                        if let r = Range(m.range(at: 1), in: text) { ids.append(SessionDetails.baseModel(String(text[r]))) }
                    }
                }
                files = (now, ids)
            }
            all.formUnion(files.ids)
        }
        return Array(all)
    }

    /// "claude-opus-5-5" → ("opus", [5, 5]); "claude-3-5-sonnet" → ("sonnet", [3, 5]).
    private static func parse(_ id: String) -> (family: String, version: [Int])? {
        let parts = SessionDetails.baseModel(id).dropFirst(7).split(separator: "-").map(String.init)
        guard let family = parts.first(where: { !$0.isEmpty && $0.allSatisfy { $0.isLetter } }) else { return nil }
        return (family, parts.compactMap { Int($0) })
    }

    /// The newest model id known for a family ("opus" → "claude-opus-5-5").
    static func latestID(_ family: String) -> String? {
        knownIDs().filter { parse($0)?.family == family }.max { (parse($0)?.version ?? []).lexicographicallyPrecedes(parse($1)?.version ?? []) }
    }

    /// "claude-opus-4-8" → [4, 8]; [] for an alias.
    static func version(of id: String) -> [Int] { id.hasPrefix("claude-") ? (parse(id)?.version ?? []) : [] }

    static func family(of id: String) -> String? {
        if let f = parse(id)?.family { return f }
        return order.first { id.lowercased().contains($0) }
    }

    static func options() -> [(value: String, title: String)] {
        var best: [String: (version: [Int], id: String)] = [:]
        for id in knownIDs() {
            guard let p = parse(id) else { continue }
            if let b = best[p.family], !b.version.lexicographicallyPrecedes(p.version) { continue }
            best[p.family] = (p.version, id)
        }
        let extras = best.keys.filter { !order.contains($0) }.sorted()
        return (order + extras).map { fam in
            (fam, best[fam].map { SessionDetails.prettyModel($0.id) } ?? fam.prefix(1).uppercased() + fam.dropFirst())
        }
    }
}

enum PickerRenderer {
    private static let optionFont = NSFont.systemFont(ofSize: 12.5, weight: .medium)
    private static let backFont = NSFont.systemFont(ofSize: 11.5, weight: .medium)
    private static let clay = CGColor(srgbRed: 0xD9 / 255, green: 0x77 / 255, blue: 0x57 / 255, alpha: 1)
    static let backWidth: CGFloat = 60
    /// Where the options (or the slider) start: after the mascot and the Back button.
    static func contentX(_ bounds: CGRect) -> CGFloat { bounds.minX + 50 + backWidth + 12 }

    /// The FAST switch at the right end of the effort screen, and the room it takes from the slider.
    static let fastWidth = DetailsRenderer.pillWidth("FAST", glyph: true)
    static let fastReserve = fastWidth + 18

    /// "‹ Back   Haiku  Sonnet  Opus  Fable": picking only previews (the chosen one is orange and underlined,
    /// Clawd tries on its outfit). The model the chat uses now keeps a small dot.
    /// The effort screen: the slider up to ultracode, and FAST beside it (`fast` nil = the model has no fast mode;
    /// `fastMark`: a change waiting to be sent).
    /// Returns the tap areas: "back", then each option (or "track" and "fast" on the effort screen).
    @discardableResult
    static func draw(_ c: CGContext, bounds: CGRect, picker: Picker, current: String?, chosen: String?, pressed: String?,
                     effortIndex: Int? = nil, sliding: Bool = false, fast: Bool? = nil, fastMark: Bool = false,
                     details: SessionDetails? = nil, limits: Limits? = nil,
                     now: Double = CACurrentMediaTime()) -> [(String, CGRect)] {
        var hits = [("back", backButton(c, bounds, pressed: pressed == "back"))]
        if picker == .usage {
            // Context and every plan limit, then Compact at the right end: compacting is a button of its own now,
            // so a tap on CONTEXT only looks.
            let compact = button(c, "Compact", right: bounds.maxX - 4, bounds: bounds, pressed: pressed == "compact")
            DetailsRenderer.draw(c, bounds: bounds, details: details, limits: limits, now: now,
                                 usageOnly: true, startX: contentX(bounds), endX: compact.minX - 4)
            hits.append(("compact", compact))
            return hits
        }
        if picker == .effort {
            EffortSlider.reserveRight = fast == nil ? 0 : fastReserve
            let cur = current.flatMap { EffortSlider.levels.firstIndex(of: $0) }   // "ultracode" counts as the last stop
            EffortSlider.draw(c, bounds: bounds, index: effortIndex ?? cur, sliding: sliding)
            hits.append(("track", EffortSlider.track(in: bounds)))
            if let fast {
                let x = bounds.maxX - 4 - fastWidth
                // A thin divider between the slider and the switch.
                c.setFillColor(CGColor(gray: 1, alpha: 0.15))
                c.fill(CGRect(x: x - 9, y: bounds.minY + 5, width: 1, height: bounds.height - 10))
                let r = DetailsRenderer.pill(c, key: "fast", text: "FAST", on: fast, x: x, w: fastWidth, bounds: bounds,
                                             glyph: Icons.bolt, flow: false, now: now)
                if fastMark {   // the same small orange dot as in the details
                    c.setFillColor(clay)
                    c.fill(CGRect(x: r.maxX - 4 - 7, y: r.minY + 8 + 2, width: 4, height: 4))
                }
                hits.append(("fast", CGRect(x: x - 6, y: bounds.minY, width: bounds.maxX - x + 6, height: bounds.height)))
            }
            return hits
        }
        var x = contentX(bounds)
        let pick = chosen ?? current
        for (value, title) in picker.options {
            let on = value == pick
            let s = NSAttributedString(string: title, attributes: [.font: optionFont,
                .foregroundColor: on ? (NSColor(cgColor: clay) ?? .orange) : NSColor(white: 1, alpha: 0.85)])
            let w = ceil(s.size().width) + 20
            guard x + w <= bounds.maxX - 2 else { break }
            let r = CGRect(x: x, y: bounds.minY + 2, width: w, height: bounds.height - 4)
            if pressed == value {
                c.setFillColor(CGColor(gray: 1, alpha: 0.16))
                c.addPath(CGPath(roundedRect: r, cornerWidth: 6, cornerHeight: 6, transform: nil))
                c.fillPath()
            }
            s.draw(at: NSPoint(x: r.minX + 10, y: r.midY - s.size().height / 2 - 1))
            if on {   // pixel underline, like the segments
                c.setFillColor(clay)
                c.fill(CGRect(x: r.minX + 10, y: r.maxY - 4, width: ceil(s.size().width), height: 2))
            }
            if value == current, current != pick {   // what the chat uses now
                c.setFillColor(CGColor(gray: 1, alpha: 0.55))
                c.fill(CGRect(x: r.midX - 1.5, y: r.maxY - 4, width: 3, height: 3))
            }
            hits.append((value, CGRect(x: r.minX, y: bounds.minY, width: r.width, height: bounds.height)))
            x += w + 2
        }
        return hits
    }

    /// A plain plate with a word, like Back, ending at `right`. Returns its tap area (full height).
    private static func button(_ c: CGContext, _ title: String, right: CGFloat, bounds: CGRect, pressed: Bool) -> CGRect {
        let word = NSAttributedString(string: title, attributes: [.font: backFont, .foregroundColor: NSColor(white: 1, alpha: 0.9)])
        let ws = word.size()
        let r = CGRect(x: right - ceil(ws.width) - 22, y: bounds.minY + 3, width: ceil(ws.width) + 22, height: bounds.height - 6)
        c.setFillColor(CGColor(gray: 1, alpha: pressed ? 0.3 : 0.13))
        c.addPath(CGPath(roundedRect: r, cornerWidth: 6, cornerHeight: 6, transform: nil))
        c.fillPath()
        word.draw(at: NSPoint(x: r.midX - ws.width / 2, y: r.midY - ws.height / 2))
        return CGRect(x: r.minX - 4, y: bounds.minY, width: r.width + 8, height: bounds.height)
    }

    /// A small plate with a pixel chevron: the way out of a picker (and the moment the choice is sent).
    private static func backButton(_ c: CGContext, _ bounds: CGRect, pressed: Bool) -> CGRect {
        let r = CGRect(x: bounds.minX + 50, y: bounds.minY + 3, width: backWidth, height: bounds.height - 6)
        c.setFillColor(CGColor(gray: 1, alpha: pressed ? 0.3 : 0.13))
        c.addPath(CGPath(roundedRect: r, cornerWidth: 6, cornerHeight: 6, transform: nil))
        c.fillPath()
        let word = NSAttributedString(string: "Back", attributes: [.font: backFont, .foregroundColor: NSColor(white: 1, alpha: 0.9)])
        let ws = word.size()
        let x = r.midX - (6 + 5 + ws.width) / 2
        Icons.draw(c, ["..#", ".#.", "#..", ".#.", "..#"], center: CGPoint(x: x + 3, y: r.midY), px: 2, color: CGColor(gray: 1, alpha: 0.9))
        word.draw(at: NSPoint(x: x + 6 + 5, y: r.midY - ws.height / 2))
        return CGRect(x: r.minX, y: bounds.minY, width: r.width, height: bounds.height)
    }
}

/// Effort as a slider, like the effort / thinking-time sliders in Claude and ChatGPT: a thin track with
/// round stops, a round thumb and the level names under the stops. After Max, set a little apart,
/// comes **ultracode**, its letters slowly flowing through warm colours (never blinking).
/// Slide or tap; it's set when you let go.
enum EffortSlider {
    static let levels = ["low", "medium", "high", "xhigh", "max", "ultracode"]
    static let ultra = 5
    /// Off for models that can't do ultracode: the slider then ends at max.
    static var ultraAllowed = true
    /// Room kept free at the right end (for the FAST switch).
    static var reserveRight: CGFloat = 0
    static var count: Int { ultraAllowed ? levels.count : ultra }
    private static let labelFont = NSFont.systemFont(ofSize: 9, weight: .semibold)
    private static let nameFont = NSFont.systemFont(ofSize: 9.5, weight: .medium)
    private static let nameFontOn = NSFont.systemFont(ofSize: 9.5, weight: .bold)
    private static let clay = CGColor(srgbRed: 0xD9 / 255, green: 0x77 / 255, blue: 0x57 / 255, alpha: 1)
    /// ultracode's colours: Claude orange, gold, pink, lilac, sky, back to orange.
    private static let flow: [(CGFloat, CGFloat, CGFloat)] = [
        (0.85, 0.47, 0.34), (0.95, 0.76, 0.31), (0.91, 0.44, 0.66), (0.62, 0.55, 1.0), (0.44, 0.72, 0.91), (0.85, 0.47, 0.34)]

    static func flowColor(_ phase: Double, alpha: CGFloat = 1) -> NSColor {
        let p = phase - floor(phase)
        let f = p * Double(flow.count - 1)
        let i = Int(f), u = CGFloat(f - Double(i))
        let a = flow[i], b = flow[min(i + 1, flow.count - 1)]
        return NSColor(srgbRed: a.0 + (b.0 - a.0) * u, green: a.1 + (b.1 - a.1) * u, blue: a.2 + (b.2 - a.2) * u, alpha: alpha)
    }

    /// The track's area (for touches), right of the EFFORT label.
    static func track(in bounds: CGRect) -> CGRect {
        let x0 = PickerRenderer.contentX(bounds) + 4
        return CGRect(x: x0, y: bounds.minY, width: max(200, bounds.maxX - 30 - reserveRight - x0), height: bounds.height)
    }

    /// Stops: low … max evenly, ultracode one step further plus a small gap.
    static func stopX(_ i: Int, _ t: CGRect) -> CGFloat {
        let gap: CGFloat = 14
        let step = (t.width - 24 - (ultraAllowed ? gap : 0)) / CGFloat(count - 1)
        return t.minX + 12 + step * CGFloat(i) + (i == ultra ? gap : 0)
    }

    static func index(at x: CGFloat, in bounds: CGRect) -> Int {
        let t = track(in: bounds)
        return (0..<count).min { abs(stopX($0, t) - x) < abs(stopX($1, t) - x) } ?? 0
    }

    static func draw(_ c: CGContext, bounds: CGRect, index: Int?, sliding: Bool, now: Double = CACurrentMediaTime()) {
        let t = track(in: bounds)
        let y = bounds.minY + 10           // the track; the names sit under it
        let sel = min(index ?? -1, count - 1)

        // Track: a thin rounded line, lit up to the chosen stop; the bit to ultracode is its own piece.
        func line(_ a: CGFloat, _ b: CGFloat, _ col: CGColor) {
            c.setFillColor(col)
            c.addPath(CGPath(roundedRect: CGRect(x: a, y: y - 1.5, width: b - a, height: 3), cornerWidth: 1.5, cornerHeight: 1.5, transform: nil))
            c.fillPath()
        }
        line(stopX(0, t), stopX(ultra - 1, t), CGColor(gray: 1, alpha: 0.18))
        if ultraAllowed { line(stopX(ultra, t) - 2, stopX(ultra, t) + 2, CGColor(gray: 1, alpha: 0.18)) }
        if sel > 0 { line(stopX(0, t), stopX(min(sel, ultra - 1), t), clay) }
        if sel == ultra {   // the reach into ultracode flows
            let a = stopX(ultra - 1, t) + 4, b = stopX(ultra, t)
            let n = 12
            for k in 0..<n {
                let x = a + (b - a) * CGFloat(k) / CGFloat(n)
                c.setFillColor(flowColor(Double(k) / Double(n) * 0.5 - now * 0.35).cgColor)
                c.fill(CGRect(x: x, y: y - 1.5, width: (b - a) / CGFloat(n) + 0.5, height: 3))
            }
        }

        // Stops: round dots.
        for k in 0..<count {
            let on = k <= sel
            let col: CGColor = k == ultra ? flowColor(-now * 0.35, alpha: on ? 1 : 0.8).cgColor
                : on ? clay : CGColor(gray: 1, alpha: 0.4)
            c.setFillColor(col)
            c.fillEllipse(in: CGRect(x: stopX(k, t) - 2.5, y: y - 2.5, width: 5, height: 5))
        }

        // Names under the stops; ultracode's letters flow through the colours.
        for k in 0..<count {
            let on = k == sel
            let text = levels[k]
            let s = NSMutableAttributedString(string: text, attributes: [.font: on ? nameFontOn : nameFont,
                .foregroundColor: on ? (NSColor(cgColor: clay) ?? .orange) : NSColor(white: 1, alpha: 0.5)])
            if k == ultra {
                for (j, _) in text.enumerated() {
                    s.addAttribute(.foregroundColor, value: flowColor(Double(j) * 0.07 - now * 0.35, alpha: on ? 1 : 0.85),
                                   range: NSRange(location: j, length: 1))
                }
            }
            let sz = s.size()
            var x = stopX(k, t) - sz.width / 2
            x = min(max(x, t.minX - 6), bounds.maxX - 2 - reserveRight - sz.width)
            s.draw(at: NSPoint(x: x, y: bounds.maxY - sz.height - 0.5))
        }

        // Thumb: a round white knob on the chosen stop (a bit bigger under the finger).
        if sel >= 0 {
            let d: CGFloat = sliding ? 15 : 12
            let kx = stopX(sel, t)
            if sel == ultra {   // a soft flowing ring around it
                c.setFillColor(flowColor(-now * 0.35, alpha: 0.45).cgColor)
                c.fillEllipse(in: CGRect(x: kx - d / 2 - 2.5, y: y - d / 2 - 2.5, width: d + 5, height: d + 5))
            }
            c.setFillColor(CGColor(gray: 1, alpha: 1))
            c.fillEllipse(in: CGRect(x: kx - d / 2, y: y - d / 2, width: d, height: d))
        }
    }
}
