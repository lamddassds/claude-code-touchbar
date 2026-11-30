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
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            for down in [true, false] {
                guard let e = CGEvent(keyboardEventSource: source, virtualKey: 36, keyDown: down) else { continue }
                e.flags = []
                e.post(tap: .cghidEventTap)
            }
        }
    }

    /// Waits (up to ~1 s) until no modifier key is held, so ⌘/⌃/⌥ can't turn the text into shortcuts.
    static func afterModifiersUp(_ action: @escaping () -> Void, waited: Int = 0) {
        let held = NSEvent.modifierFlags.intersection([.command, .control, .option, .shift])
        if held.isEmpty || waited >= 20 { action(); return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { afterModifiersUp(action, waited: waited + 1) }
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

    var label: String { self == .model ? "MODEL" : "EFFORT" }
    var options: [(value: String, title: String)] {
        switch self {
        case .model: return [("opus", "Opus"), ("sonnet", "Sonnet"), ("haiku", "Haiku"), ("fable", "Fable")]
        case .effort: return ["low", "medium", "high", "xhigh", "max"].map { ($0, $0) }
        }
    }
    func command(_ value: String) -> String { (self == .model ? "/model " : "/effort ") + value }

    /// Which option the session uses now, so it can be marked.
    func current(_ d: SessionDetails?) -> String? {
        guard let d else { return nil }
        switch self {
        case .model: return ["opus", "sonnet", "haiku", "fable"].first { d.model.lowercased().contains($0) }
        case .effort: return d.effort.isEmpty ? nil : d.effort.lowercased()
        }
    }
}

enum PickerRenderer {
    private static let labelFont = NSFont.systemFont(ofSize: 9, weight: .semibold)
    private static let optionFont = NSFont.systemFont(ofSize: 12.5, weight: .medium)
    private static let clay = CGColor(srgbRed: 0xD9 / 255, green: 0x77 / 255, blue: 0x57 / 255, alpha: 1)

    /// "MODEL   Opus  Sonnet  Haiku  Fable" — the current one in Claude's colour with a pixel underline.
    /// Returns each option's tap area.
    @discardableResult
    static func draw(_ c: CGContext, bounds: CGRect, picker: Picker, current: String?, pressed: String?,
                     effortIndex: Int? = nil, sliding: Bool = false) -> [(String, CGRect)] {
        if picker == .effort {
            let i = effortIndex ?? current.flatMap { EffortSlider.levels.firstIndex(of: $0) }
            EffortSlider.draw(c, bounds: bounds, index: i, sliding: sliding)
            return [("track", EffortSlider.track(in: bounds))]
        }
        var x = bounds.minX + 54
        let label = NSAttributedString(string: picker.label, attributes: [.font: labelFont, .foregroundColor: NSColor(white: 1, alpha: 0.45)])
        label.draw(at: NSPoint(x: x, y: bounds.midY - label.size().height / 2))
        x += label.size().width + 14
        var hits: [(String, CGRect)] = []
        for (value, title) in picker.options {
            let on = value == current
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
            hits.append((value, CGRect(x: r.minX, y: bounds.minY, width: r.width, height: bounds.height)))
            x += w + 2
        }
        return hits
    }
}

/// Effort as a slider (low … max), like Claude's old thinking slider: 5 stops on a pixel track.
/// Slide or tap; it's set when you let go.
enum EffortSlider {
    static let levels = ["low", "medium", "high", "xhigh", "max"]
    private static let labelFont = NSFont.systemFont(ofSize: 9, weight: .semibold)
    private static let valueFont = NSFont.systemFont(ofSize: 12.5, weight: .semibold)
    private static let clay = CGColor(srgbRed: 0xD9 / 255, green: 0x77 / 255, blue: 0x57 / 255, alpha: 1)

    /// The track's area (for touches): from the label to leave room for the level's name.
    static func track(in bounds: CGRect) -> CGRect {
        let label = NSAttributedString(string: "EFFORT", attributes: [.font: labelFont]).size().width
        let x0 = bounds.minX + 54 + label + 22
        return CGRect(x: x0, y: bounds.minY, width: max(120, bounds.maxX - 84 - x0), height: bounds.height)
    }

    static func stopX(_ i: Int, _ t: CGRect) -> CGFloat { t.minX + 6 + (t.width - 12) * CGFloat(i) / CGFloat(levels.count - 1) }

    static func index(at x: CGFloat, in bounds: CGRect) -> Int {
        let t = track(in: bounds)
        let f = (x - t.minX - 6) / max(1, t.width - 12) * CGFloat(levels.count - 1)
        return min(levels.count - 1, max(0, Int(f.rounded())))
    }

    static func draw(_ c: CGContext, bounds: CGRect, index: Int?, sliding: Bool) {
        let label = NSAttributedString(string: "EFFORT", attributes: [.font: labelFont, .foregroundColor: NSColor(white: 1, alpha: 0.45)])
        label.draw(at: NSPoint(x: bounds.minX + 54, y: bounds.midY - label.size().height / 2))
        let t = track(in: bounds), y = bounds.midY
        let i = index ?? -1
        // The line: lit up to the chosen stop.
        for k in 0..<(levels.count - 1) {
            let a = stopX(k, t), b = stopX(k + 1, t)
            c.setFillColor(k < i ? clay : CGColor(gray: 1, alpha: 0.2))
            c.fill(CGRect(x: a, y: y - 1.5, width: b - a, height: 3))
        }
        // The stops, then the knob on the chosen one.
        for k in 0..<levels.count {
            c.setFillColor(k <= i ? clay : CGColor(gray: 1, alpha: 0.38))
            c.fill(CGRect(x: stopX(k, t) - 3.5, y: y - 3.5, width: 7, height: 7))
        }
        if i >= 0 {
            let kx = stopX(i, t)
            let knob = CGRect(x: kx - 5, y: y - (sliding ? 11 : 9), width: 10, height: sliding ? 22 : 18)
            c.setFillColor(CGColor(gray: 1, alpha: 1))
            c.addPath(CGPath(roundedRect: knob, cornerWidth: 2, cornerHeight: 2, transform: nil))
            c.fillPath()
            let v = NSAttributedString(string: levels[i], attributes: [.font: valueFont, .foregroundColor: NSColor(cgColor: clay) ?? .orange])
            v.draw(at: NSPoint(x: t.maxX + 14, y: y - v.size().height / 2 - 1))
        }
    }
}
