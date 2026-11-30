import Cocoa

/// Your plan usage: the 5-hour and weekly limits, the same numbers `/usage` shows.
///
/// The Claude desktop app runs no status line, so these numbers never reach the bar on their own. They're asked
/// from Anthropic the way Claude Code asks: with Claude Code's own sign-in, read from your Keychain through
/// `/usr/bin/security` (Claude Code keeps it there with that same tool, so macOS doesn't ask again).
/// Read-only: the sign-in is never stored, logged or renewed here (an expired one is simply skipped until Claude
/// Code renews it), and goes nowhere but api.anthropic.com. Asked at most every 3 minutes, off the main thread.
/// Switch it off in the menu ("Plan usage").
enum PlanUsage {
    struct Window: Equatable { var pct: Double; var reset: Double? }
    /// A weekly limit for one model ("Fable"), on plans that have one.
    struct Scoped: Equatable { var name: String; var pct: Double; var reset: Double? }
    struct Snapshot: Equatable {
        var session: Window?          // the 5-hour window
        var week: Window?             // all models, this week
        var scoped: [Scoped] = []
        var at: Date
        var isEmpty: Bool { session == nil && week == nil && scoped.isEmpty }
    }

    private(set) static var latest: Snapshot?
    private static var busy = false
    private static var waitUntil = Date.distantPast
    private static var renewedAt = Date.distantPast
    private static let queue = DispatchQueue(label: "touchbarclaude.usage", qos: .utility)

    static var enabled: Bool {
        get { UserDefaults.standard.object(forKey: "planUsage") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "planUsage"); if !newValue { latest = nil } }
    }

    /// For pictures.
    static func useDemo(_ s: Snapshot?) { latest = s; waitUntil = .distantFuture }

    /// What to show: recent enough, and only windows that haven't reset since.
    static var current: Snapshot? {
        guard enabled, var s = latest, Date().timeIntervalSince(s.at) < 30 * 60 else { return nil }
        let now = Date().timeIntervalSince1970
        func live(_ w: Window?) -> Window? { w.flatMap { ($0.reset ?? .infinity) > now ? $0 : nil } }
        s.session = live(s.session)
        s.week = live(s.week)
        s.scoped = s.scoped.filter { ($0.reset ?? .infinity) > now }
        return s.isEmpty ? nil : s
    }

    /// The model-specific weekly limit for a model family ("fable"), if the plan has one.
    static func scoped(for family: String?) -> Scoped? {
        guard let family, !family.isEmpty else { return nil }
        return current?.scoped.first { $0.name.lowercased() == family.lowercased() }
    }

    /// Asks again if the numbers are older than `maxAge` seconds (and the last try didn't ask to wait).
    static func refresh(maxAge: TimeInterval = 180) {
        guard enabled, !busy, Date() >= waitUntil else { return }
        if let l = latest, Date().timeIntervalSince(l.at) < maxAge { return }
        busy = true
        let first = latest == nil
        queue.async {
            // At launch, show what Claude Code saved last (if it's recent) while the fresh numbers come.
            if first, let cached = readClaudeCodeCache(maxAge: 30 * 60) { DispatchQueue.main.async { if latest == nil { latest = cached } } }
            let (snap, retry) = fetch()
            DispatchQueue.main.async {
                if let snap { latest = snap }
                waitUntil = Date().addingTimeInterval(retry)
                busy = false
            }
        }
    }

    /// Returns the numbers (or nil) and how long to wait before asking again.
    static func fetch() -> (Snapshot?, TimeInterval) {
        guard let token = signIn() else {
            // Claude Code's sign-in has expired (the desktop app doesn't renew it). Let Claude Code renew it the
            // way it does itself, by running its own `/usage` once; that also saves fresh numbers.
            if Date().timeIntervalSince(renewedAt) > 30 * 60 {
                renewedAt = Date()
                if runClaudeUsage(), let s = readClaudeCodeCache(maxAge: 120) { return (s, 0) }
            }
            return (nil, 300)
        }
        var req = URLRequest(url: URL(string: "https://api.anthropic.com/api/oauth/usage")!)
        req.timeoutInterval = 15
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("oauth-2025-04-20", forHTTPHeaderField: "anthropic-beta")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("touchbar-claude", forHTTPHeaderField: "User-Agent")
        let done = DispatchSemaphore(value: 0)
        var body: Data?, status = 0
        URLSession.shared.dataTask(with: req) { data, response, _ in
            body = data
            status = (response as? HTTPURLResponse)?.statusCode ?? 0
            done.signal()
        }.resume()
        _ = done.wait(timeout: .now() + 20)
        guard status == 200, let body, let o = try? JSONSerialization.jsonObject(with: body) as? [String: Any] else {
            return (nil, status == 0 ? 60 : 600)   // offline: try again soon; refused or busy: leave it a while
        }
        let s = parse(o, at: Date())
        return (s.isEmpty ? nil : s, 0)
    }

    /// Reads the answer of Anthropic's usage endpoint (the same shape Claude Code saves).
    static func parse(_ o: [String: Any], at: Date) -> Snapshot {
        var s = Snapshot(at: at)
        func window(_ w: Any?) -> Window? {
            guard let w = w as? [String: Any], let pct = (w["utilization"] as? NSNumber ?? w["percent"] as? NSNumber)?.doubleValue else { return nil }
            return Window(pct: pct, reset: (w["resets_at"] as? String).flatMap(parseDate))
        }
        s.session = window(o["five_hour"])
        s.week = window(o["seven_day"])
        for l in o["limits"] as? [[String: Any]] ?? [] {
            guard let w = window(l) else { continue }
            switch l["kind"] as? String {
            case "session": s.session = s.session ?? w
            case "weekly_all": s.week = s.week ?? w
            case "weekly_scoped":
                if let name = ((l["scope"] as? [String: Any])?["model"] as? [String: Any])?["display_name"] as? String {
                    s.scoped.append(Scoped(name: name, pct: w.pct, reset: w.reset))
                }
            default: break
            }
        }
        return s
    }

    /// What Claude Code saved last in ~/.claude.json, if it's recent enough.
    private static func readClaudeCodeCache(maxAge: TimeInterval) -> Snapshot? {
        let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude.json")
        guard let data = try? Data(contentsOf: url),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let c = root["cachedUsageUtilization"] as? [String: Any],
              let ms = (c["fetchedAtMs"] as? NSNumber)?.doubleValue,
              let u = c["utilization"] as? [String: Any] else { return nil }
        let at = Date(timeIntervalSince1970: ms / 1000)
        guard Date().timeIntervalSince(at) < maxAge else { return nil }
        let s = parse(u, at: at)
        return s.isEmpty ? nil : s
    }

    /// Runs Claude Code's own `/usage` once, quietly: no model is asked, no chat is saved, no hooks run.
    /// It renews Claude Code's sign-in if needed and saves the numbers. Takes ~20 s; runs at most every 30 min,
    /// and only when the sign-in has expired (about every 8 hours).
    private static func runClaudeUsage() -> Bool {
        guard let claude = claudeBinary() else { return false }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: claude)
        p.arguments = ["-p", "/usage", "--no-session-persistence", "--settings", #"{"disableAllHooks":true}"#, "--output-format", "text"]
        p.currentDirectoryURL = URL(fileURLWithPath: NSTemporaryDirectory())
        var env = ProcessInfo.processInfo.environment
        for k in env.keys where k.hasPrefix("CLAUDE_CODE_") || k == "CLAUDECODE" { env[k] = nil }
        p.environment = env
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        p.qualityOfService = .background
        guard (try? p.run()) != nil else { return false }
        let deadline = Date().addingTimeInterval(90)
        while p.isRunning && Date() < deadline { Thread.sleep(forTimeInterval: 0.5) }
        if p.isRunning { p.terminate(); return false }
        return p.terminationStatus == 0
    }

    /// Claude Code: the copy inside the Claude app (newest), else a terminal install.
    private static func claudeBinary() -> String? {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser.path
        let base = home + "/Library/Application Support/Claude/claude-code"
        let versions = ((try? fm.contentsOfDirectory(atPath: base)) ?? []).sorted {
            $0.split(separator: ".").compactMap { Int($0) }.lexicographicallyPrecedes($1.split(separator: ".").compactMap { Int($0) })
        }
        for v in versions.reversed() {
            for h in (try? fm.contentsOfDirectory(atPath: "\(base)/\(v)")) ?? [] {
                let bin = "\(base)/\(v)/\(h)/claude.app/Contents/MacOS/claude"
                if fm.isExecutableFile(atPath: bin) { return bin }
            }
        }
        return [home + "/.local/bin/claude", "/opt/homebrew/bin/claude", "/usr/local/bin/claude"].first { fm.isExecutableFile(atPath: $0) }
    }

    /// Claude Code's access token, or nil (missing, unreadable, or expired). Held only for the one request.
    private static func signIn() -> String? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/security")
        p.arguments = ["find-generic-password", "-a", NSUserName(), "-s", "Claude Code-credentials", "-w"]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        var data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else { return nil }
        // `security -w` prints the item as text, or as hex if it holds bytes it can't print.
        if let text = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !text.hasPrefix("{"), text.count % 2 == 0, text.allSatisfy(\.isHexDigit) {
            var bytes = Data()
            var i = text.startIndex
            while i < text.endIndex {
                let j = text.index(i, offsetBy: 2)
                if let b = UInt8(text[i..<j], radix: 16) { bytes.append(b) }
                i = j
            }
            data = bytes
        }
        guard let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let oauth = o["claudeAiOauth"] as? [String: Any],
              let token = oauth["accessToken"] as? String, !token.isEmpty else { return nil }
        if let exp = (oauth["expiresAt"] as? NSNumber)?.doubleValue, exp / 1000 < Date().timeIntervalSince1970 + 60 { return nil }
        return token
    }

    /// "2026-11-22T14:40:00.204605+00:00" (any number of fraction digits) → seconds since 1970.
    private static func parseDate(_ s: String) -> Double? {
        let plain = s.replacingOccurrences(of: #"\.\d+"#, with: "", options: .regularExpression)
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: plain)?.timeIntervalSince1970
    }
}

/// The small usage meter at the right of the status line: up to two limits ("5H" or "WEEK", and the chat's model
/// if it has its own weekly limit, like "FABLE"), each a few pixel segments that fill green, then gold, then red.
/// Tap it for the usage screen.
enum UsageMeter {
    private static let labelFont = NSFont.systemFont(ofSize: 8.5, weight: .semibold)
    private static let segments = 6
    private static let column: CGFloat = 40

    static func width(_ count: Int) -> CGFloat { CGFloat(count) * column - 6 }

    static func color(_ pct: Double) -> CGColor {
        let p = pct / 100
        return p < 0.6 ? CGColor(srgbRed: 0.55, green: 0.82, blue: 0.49, alpha: 1)
            : p < 0.85 ? CGColor(srgbRed: 0.95, green: 0.76, blue: 0.31, alpha: 1)
            : CGColor(srgbRed: 0.91, green: 0.40, blue: 0.36, alpha: 1)
    }

    /// What the status line shows: the 5-hour window if the plan has one, else the week; plus the chat's
    /// model's own weekly limit when it's the tighter one.
    static func items(_ u: PlanUsage.Snapshot?, family: String?) -> [(String, Double)] {
        guard let u else { return [] }
        var out: [(String, Double)] = []
        if let s = u.session { out.append(("5H", s.pct)) } else if let w = u.week { out.append(("WEEK", w.pct)) }
        if let fam = family, let m = u.scoped.first(where: { $0.name.lowercased() == fam.lowercased() }),
           m.pct > (out.first?.1 ?? -1) {
            out.append((m.name.uppercased(), m.pct))
        }
        return out
    }

    /// Draws it with its right edge at `maxX`; returns its tap area.
    @discardableResult
    static func draw(_ c: CGContext, maxX: CGFloat, bounds: CGRect, items: [(String, Double)]) -> CGRect {
        let w = width(items.count)
        var x = maxX - w
        for (label, pct) in items {
            NSAttributedString(string: label, attributes: [.font: labelFont, .foregroundColor: NSColor(white: 1, alpha: 0.45)])
                .draw(at: NSPoint(x: x, y: bounds.minY + 3))
            let segW: CGFloat = 4, gap: CGFloat = 1.5
            let lit = pct <= 0 ? 0 : max(1, Int((pct / 100 * Double(segments)).rounded()))
            for k in 0..<segments {
                c.setFillColor(k < lit ? color(pct) : CGColor(gray: 1, alpha: 0.18))
                c.fill(CGRect(x: x + CGFloat(k) * (segW + gap), y: bounds.minY + 17, width: segW, height: 7))
            }
            x += column
        }
        return CGRect(x: maxX - w - 6, y: bounds.minY, width: w + 12, height: bounds.height)
    }
}
