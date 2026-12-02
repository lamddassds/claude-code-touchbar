import Cocoa
import QuartzCore

// MARK: - Private Touch Bar API (the same calls Pock / MTMR use to own the Touch Bar globally)

enum PrivateTouchBar {
    private static let dfr = dlopen("/System/Library/PrivateFrameworks/DFRFoundation.framework/DFRFoundation", RTLD_NOW)

    static func setControlStripPresence(_ id: NSTouchBarItem.Identifier, _ on: Bool) {
        guard let sym = dlsym(dfr, "DFRElementSetControlStripPresenceForIdentifier") else { return }
        typealias F = @convention(c) (CFString, Bool) -> Void
        unsafeBitCast(sym, to: F.self)(id.rawValue as CFString, on)
    }

    static func showCloseBox(_ on: Bool) {
        guard let sym = dlsym(dfr, "DFRSystemModalShowsCloseBoxWhenFrontMost") else { return }
        typealias F = @convention(c) (Bool) -> Void
        unsafeBitCast(sym, to: F.self)(on)
    }

    static func addSystemTrayItem(_ item: NSTouchBarItem) {
        let sel = NSSelectorFromString("addSystemTrayItem:")
        guard let m = class_getClassMethod(NSTouchBarItem.self, sel) else { return }
        typealias F = @convention(c) (AnyClass, Selector, NSTouchBarItem) -> Void
        unsafeBitCast(method_getImplementation(m), to: F.self)(NSTouchBarItem.self, sel, item)
    }

    static func present(_ bar: NSTouchBar, trayId: NSTouchBarItem.Identifier) {
        let sel = NSSelectorFromString("presentSystemModalTouchBar:systemTrayItemIdentifier:")
        guard let m = class_getClassMethod(NSTouchBar.self, sel) else { return }
        typealias F = @convention(c) (AnyClass, Selector, NSTouchBar, NSString) -> Void
        unsafeBitCast(method_getImplementation(m), to: F.self)(NSTouchBar.self, sel, bar, trayId.rawValue as NSString)
    }

    /// Placement 1 = the whole Touch Bar (the Control Strip folds away); 0 = next to the Control Strip.
    /// Always pass it explicitly: once a bar was shown full width, the plain call keeps that placement.
    static func present(_ bar: NSTouchBar, placement: Int64, trayId: NSTouchBarItem.Identifier) {
        let sel = NSSelectorFromString("presentSystemModalTouchBar:placement:systemTrayItemIdentifier:")
        guard let m = class_getClassMethod(NSTouchBar.self, sel) else { return present(bar, trayId: trayId) }
        typealias F = @convention(c) (AnyClass, Selector, NSTouchBar, Int64, NSString) -> Void
        unsafeBitCast(method_getImplementation(m), to: F.self)(NSTouchBar.self, sel, bar, placement, trayId.rawValue as NSString)
    }

    /// The real Touch Bar width in points: 1085 on 13"/15" MacBook Pros, 1004 on the 16".
    static func screenWidth() -> CGFloat? {
        guard let getMain = dlsym(dfr, "DFRTouchBarGetMain"), let getSize = dlsym(dfr, "DFRTouchBarGetScreenSize") else { return nil }
        typealias Main = @convention(c) () -> UnsafeMutableRawPointer?
        typealias Size = @convention(c) (UnsafeMutableRawPointer?) -> CGSize
        guard let display = unsafeBitCast(getMain, to: Main.self)() else { return nil }
        let w = unsafeBitCast(getSize, to: Size.self)(display).width
        return w > 300 ? w : nil
    }

    static func minimize(_ bar: NSTouchBar) {
        let sel = NSSelectorFromString("minimizeSystemModalTouchBar:")
        guard let m = class_getClassMethod(NSTouchBar.self, sel) else { return }
        typealias F = @convention(c) (AnyClass, Selector, NSTouchBar) -> Void
        unsafeBitCast(method_getImplementation(m), to: F.self)(NSTouchBar.self, sel, bar)
    }
}

// MARK: - Status model (reads the files the Claude Code hook writes)

final class StatusModel {
    struct Session { var id: String; var state: String; var since: Double; var workStart: Double; var updated: Double; var tool: String }

    static let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/claudebar/sessions")
    static let doneHold: Double = 60         // wave the flag this long, then go back to idle
    static let staleWorking: Double = 20 * 60

    private(set) var mood: Mood = .idle
    private(set) var animStart = CACurrentMediaTime()
    private(set) var sessions: [Session] = []
    /// Permission requests waiting for an answer (written by hooks/claudebar-permission.py).
    struct Ask { var sid: String; var id: String; var t: Double; var tool: String; var summary: String; var allowable: Bool }
    static let askDir = dir.deletingLastPathComponent().appendingPathComponent("ask")
    private(set) var asks: [Ask] = []
    private var answered: Set<String> = []
    private var lastPoll = 0.0
    private var preview: (mood: Mood, until: Double)?
    var onMoodChange: ((Mood) -> Void)?

    func tick() {
        let now = CACurrentMediaTime()
        guard now - lastPoll >= 0.4 else { return }
        lastPoll = now
        PlanUsage.refresh()   // cheap check; asks Anthropic at most every 3 minutes, off the main thread
        sessions = Self.readSessions()
        asks = Self.readAsks().filter { !answered.contains($0.id) }
        var m = computeMood()
        if let p = preview {
            if now < p.until { m = p.mood } else { preview = nil }
        }
        setMood(m)
    }

    func startPreview(_ m: Mood) {
        preview = (m, CACurrentMediaTime() + (m == .done ? 20 : 12))
        mood = m == .idle ? .working : .idle   // force a change so the animation restarts
        lastPoll = 0
        tick()
    }

    private func setMood(_ m: Mood) {
        guard m != mood else { return }
        mood = m
        animStart = CACurrentMediaTime()
        onMoodChange?(m)
    }

    private static func readSessions() -> [Session] {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(atPath: dir.path) else { return [] }
        let now = Date().timeIntervalSince1970
        var out: [Session] = []
        for f in files where !f.hasPrefix(".") {
            let url = dir.appendingPathComponent(f)
            guard let s = try? String(contentsOf: url, encoding: .utf8) else { continue }
            let parts = s.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: " ", maxSplits: 4).map(String.init)
            guard parts.count >= 4, let since = Double(parts[1]), let ws = Double(parts[2]), let up = Double(parts[3]) else { continue }
            if now - up > 12 * 3600 { try? fm.removeItem(at: url); continue }   // abandoned session
            out.append(Session(id: f, state: parts[0], since: since, workStart: ws, updated: up, tool: parts.count > 4 ? parts[4] : ""))
        }
        return out
    }

    private static func readAsks() -> [Ask] {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(atPath: askDir.path) else { return [] }
        let now = Date().timeIntervalSince1970
        return files.filter { $0.hasSuffix(".json") && !$0.hasSuffix(".answer.json") && !$0.hasPrefix(".") }.compactMap { f in
            guard let data = try? Data(contentsOf: askDir.appendingPathComponent(f)),
                  let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let id = o["id"] as? String, let t = o["t"] as? Double, now - t < 60 else { return nil }
            return Ask(sid: String(f.dropLast(5)), id: id, t: t, tool: o["tool"] as? String ?? "",
                       summary: o["summary"] as? String ?? "", allowable: o["allowable"] as? Bool ?? false)
        }.sorted { $0.t < $1.t }
    }

    /// The request the bar is asking about: the oldest one still open.
    var currentAsk: Ask? { asks.first }

    /// Hands the answer to the waiting hook, which tells Claude Code. Claude's own dialog closes by itself.
    func answer(_ a: Ask, allow: Bool) {
        answered.insert(a.id)
        asks.removeAll { $0.id == a.id }
        let body = try? JSONSerialization.data(withJSONObject: ["id": a.id, "decision": allow ? "allow" : "deny"])
        try? body?.write(to: Self.askDir.appendingPathComponent("\(a.sid).answer.json"), options: .atomic)
        lastPoll = 0
    }

    var working: [Session] {
        let now = Date().timeIntervalSince1970
        return sessions.filter { $0.state == "working" && now - $0.updated < Self.staleWorking }
    }
    var waiting: [Session] { sessions.filter { $0.state == "waiting" } }
    var done: [Session] {
        let now = Date().timeIntervalSince1970
        return sessions.filter { $0.state == "done" && now - $0.since < Self.doneHold }
    }

    private func computeMood() -> Mood {
        if !waiting.isEmpty || !asks.isEmpty { return .waiting }
        if let p = pinnedSession { return Self.mood(of: p) }   // the chat you picked shows its own state
        if !working.isEmpty { return .working }
        if !done.isEmpty { return .done }
        return .idle
    }

    // MARK: Details (shown when you tap the mascot)

    private let reader = TranscriptReader()
    private var detailCache: (at: Double, sid: String?, details: SessionDetails?, limits: Limits?)?

    // MARK: Which chat the bar shows
    // A chat that needs you always comes first. Then the chat you picked in the overview (hold Clawd): it stays
    // until you open another chat in Claude, it ends, or 10 minutes pass. Otherwise the chat you used last:
    // the one you had open last in the Claude app, or for terminal sessions the one that changed last.
    private var pinned: (id: String, at: Double)?

    func pin(_ id: String) {
        pinned = (id, Date().timeIntervalSince1970)
        lastPoll = 0
        tick()
    }

    private var pinnedSession: Session? {
        guard let p = pinned, let s = sessions.first(where: { $0.id == p.id }) else { return nil }
        if Date().timeIntervalSince1970 - p.at > 600 { pinned = nil; return nil }
        let newest = sessions.compactMap { DesktopChats.info($0.id)?.focusedAt }.max() ?? 0
        if newest / 1000 > p.at, (DesktopChats.info(s.id)?.focusedAt ?? 0) < newest { pinned = nil; return nil }
        return s
    }

    private func lastUsed(_ s: Session) -> Double { DesktopChats.info(s.id).map { $0.focusedAt / 1000 } ?? s.updated }

    static func mood(of s: Session) -> Mood {
        let now = Date().timeIntervalSince1970
        switch s.state {
        case "waiting": return .waiting
        case "working": return now - s.updated < staleWorking ? .working : .idle
        case "done": return now - s.since < doneHold ? .done : .idle
        default: return .idle
        }
    }

    /// While the details are open the bar stays on the chat they're about: the changes you collect are for it.
    var holdFocus: String?

    /// The session the bar is currently about.
    var focusSession: Session? {
        if let h = holdFocus, let s = sessions.first(where: { $0.id == h }) { return s }
        if mood != .waiting, let p = pinnedSession { return p }
        let group: [Session]
        switch mood {
        case .waiting: group = waiting
        case .working: group = working
        case .done: group = done
        case .idle: group = sessions
        }
        return (group.isEmpty ? sessions : group).max { lastUsed($0) < lastUsed($1) }
    }

    /// Running chats for the overview: working, asking, just done, or used in the last 30 minutes; at most 6,
    /// the one used last first.
    func chats() -> [ChatItem] {
        let now = Date().timeIntervalSince1970
        let shown = focusSession?.id
        var list = Array(sessions.filter { x in
            x.id == shown || Self.mood(of: x) != .idle || now - max(x.updated, lastUsed(x)) < 30 * 60
        }.sorted { lastUsed($0) > lastUsed($1) }.prefix(6))
        if let shown, !list.contains(where: { $0.id == shown }), let s = sessions.first(where: { $0.id == shown }) {
            list[list.count - 1] = s   // the chat on the bar is always in the overview
        }
        return list.map { x in
            let desk = DesktopChats.info(x.id)
            let brief = chatBrief(x.id)
            let title = (desk?.title).flatMap { $0.isEmpty ? nil : $0 } ?? (brief.project.isEmpty ? "Chat" : brief.project)
            return ChatItem(id: x.id, mood: Self.mood(of: x), model: brief.model.isEmpty ? (desk?.model ?? "") : brief.model,
                            title: title, shown: x.id == shown)
        }
    }

    /// A chat's model (from the end of its transcript) and project, refreshed every couple of seconds.
    /// The transcripts are read off the main thread: the first look at a long chat can take a moment.
    private var briefs: [String: (at: Double, model: String, project: String)] = [:]
    private var briefsLoading: Set<String> = []
    private let briefReader = TranscriptReader()   // only used on briefQueue
    private let briefQueue = DispatchQueue(label: "touchbarclaude.briefs", qos: .utility)
    private func chatBrief(_ sid: String) -> (model: String, project: String) {
        let now = CACurrentMediaTime()
        let b = briefs[sid]
        if (b == nil || now - b!.at >= 2), !briefsLoading.contains(sid) {
            briefsLoading.insert(sid)
            let meta = Self.dir.deletingLastPathComponent().appendingPathComponent("meta/\(sid)")
            briefQueue.async { [weak self] in
                guard let self else { return }
                let lines = (try? String(contentsOf: meta, encoding: .utf8))?.components(separatedBy: "\n") ?? []
                let model = lines.first.flatMap { $0.isEmpty ? nil : self.briefReader.details(transcript: $0)?.model } ?? ""
                let project = lines.count > 5 ? lines[4] : lines.count > 1 ? (lines[1] as NSString).lastPathComponent : ""
                DispatchQueue.main.async {
                    self.briefs[sid] = (CACurrentMediaTime(), model, project)
                    self.briefsLoading.remove(sid)
                }
            }
        }
        return (b?.model ?? "", b?.project ?? "")
    }

    /// The chat's transcript file (from the hook's notes), if known.
    func transcriptPath(_ sid: String) -> String? {
        let meta = Self.dir.deletingLastPathComponent().appendingPathComponent("meta/\(sid)")
        return (try? String(contentsOf: meta, encoding: .utf8))?.components(separatedBy: "\n").first.flatMap { $0.isEmpty ? nil : $0 }
    }

    func detailInfo() -> (SessionDetails?, Limits?) {
        let now = CACurrentMediaTime()
        let sid = focusSession?.id
        if let c = detailCache, now - c.at < 1, c.sid == sid { return (c.details, c.limits) }
        var d: SessionDetails?
        if let sid {
            let meta = Self.dir.deletingLastPathComponent().appendingPathComponent("meta/\(sid)")
            if let lines = (try? String(contentsOf: meta, encoding: .utf8))?.components(separatedBy: "\n"), lines.count > 1 {
                var info = reader.details(transcript: lines[0]) ?? SessionDetails()
                // Lines 5-6 come from the hook; a session last seen by an older hook only has its folder.
                info.project = lines.count > 5 ? lines[4] : (lines[1] as NSString).lastPathComponent
                info.branch = lines.count > 5 ? lines[5] : ""
                d = info
            }
        }
        var l: Limits?
        if let sid, let d {
            var lim = Limits.read(sessionId: sid, details: d) ?? Limits()
            lim.complete(model: d.model)
            l = lim
        }
        detailCache = (now, sid, d, l)
        return (d, l)
    }

    // MARK: Jump to the session (tap)

    /// Brings the app running the focus session to the front (Terminal, iTerm, VS Code, Claude...).
    func activateFocusApp() {
        focusApp(for: focusSession?.id)?.activate(options: [.activateIgnoringOtherApps, .activateAllWindows])
    }

    /// Whether `sid` is the chat typing would reach in `app`: in the Claude app the chat you opened last,
    /// in a terminal or editor the app that runs it.
    func isInFront(_ sid: String, app: NSRunningApplication) -> Bool {
        if DesktopChats.info(sid, fresh: true) != nil {
            return app.bundleIdentifier == ClaudeApps.desktop && DesktopChats.newestFocused() == sid
        }
        guard let owner = focusApp(for: sid) else { return ClaudeApps.isClaudeApp(app.bundleIdentifier) }
        return owner.processIdentifier == app.processIdentifier
    }

    func focusApp(for sid: String?) -> NSRunningApplication? {
        var target: NSRunningApplication?
        if let sid {
            let meta = Self.dir.deletingLastPathComponent().appendingPathComponent("meta/\(sid)")
            let lines = (try? String(contentsOf: meta, encoding: .utf8))?
                .components(separatedBy: "\n") ?? []
            // Walk up from the first ancestor still alive to the GUI app that owns it.
            let pids = (lines.count > 3 ? lines[3] : "").split(separator: " ").compactMap { pid_t($0) }
            if let live = pids.first(where: { kill($0, 0) == 0 }) { target = Self.guiApp(above: live) }
            if target == nil, lines.count > 2, !lines[2].isEmpty {
                target = NSRunningApplication.runningApplications(withBundleIdentifier: lines[2]).first
            }
        }
        if target == nil {   // no session info: fall back to the Claude desktop app if it's open
            target = NSRunningApplication.runningApplications(withBundleIdentifier: ClaudeApps.desktop).first
        }
        return target
    }

    private static func guiApp(above pid: pid_t) -> NSRunningApplication? {
        var p = pid
        for _ in 0..<20 where p > 1 {
            if let app = NSRunningApplication(processIdentifier: p), app.activationPolicy == .regular { return app }
            p = parentPid(p)
        }
        return nil
    }

    private static func parentPid(_ pid: pid_t) -> pid_t {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0 else { return 0 }
        return info.kp_eproc.e_ppid
    }

    // MARK: Text for the bar

    // MARK: Ultracode and fast mode
    // Fast mode shows in every reply (usage.speed). Ultracode leaves no clear mark in the transcript, so the
    // bar remembers what *it* set for each session, and forgets it once a later reply shows a lower effort.
    private var ultraSet: [String: (on: Bool, at: Double)] = [:]
    private var fastSet: [String: (on: Bool, at: Double)] = [:]

    func setUltra(_ on: Bool, for sid: String) { ultraSet[sid] = (on, Date().timeIntervalSince1970) }
    func setFast(_ on: Bool, for sid: String) { fastSet[sid] = (on, Date().timeIntervalSince1970) }

    /// The Claude app keeps ultracode in the chat's settings; the bar's own memory bridges the moment until
    /// that file catches up, and stands in for terminal sessions.
    func ultraOn(_ d: SessionDetails?) -> Bool {
        guard let sid = focusSession?.id else { return false }
        let now = Date().timeIntervalSince1970
        if let o = ultraSet[sid], now - o.at < 20 { return o.on }
        if let u = DesktopChats.info(sid)?.ultracode { return u }
        if let o = ultraSet[sid] {
            if o.on, let reply = d?.lastReply, reply.timeIntervalSince1970 > o.at, !["xhigh", "max", "ultracode"].contains(d?.effort ?? "") {
                ultraSet[sid] = nil   // a later reply ran at a lower effort: it was switched off somewhere else
                return false
            }
            return o.on
        }
        return d?.effort == "ultracode"
    }
    func fastOn(_ d: SessionDetails?) -> Bool {
        if let sid = focusSession?.id, let o = fastSet[sid], (d?.lastReply?.timeIntervalSince1970 ?? 0) < o.at { return o.on }
        return d?.fast ?? false
    }

    /// A short note in place of the subtitle ("Sent /compact"), for a few seconds.
    private var toast: (text: String, until: Double)?
    func show(_ text: String, for seconds: Double = 3) { toast = (text, CACurrentMediaTime() + seconds) }

    func scene() -> Scene {
        var s = baseScene()
        if preview == nil, !(mood == .waiting && currentAsk != nil) {
            // Several chats: the shown chat's name after the status (its Claude title, else the project),
            // and "+N" for the others; the same list as the overview.
            let list = chats()
            if list.count > 1 {
                s.pips = list.map(\.mood)
                s.focusPip = list.firstIndex { $0.shown } ?? -1
                if let title = list.first(where: { $0.shown })?.title, !title.isEmpty { s.subtitle += " · " + title }
            }
        }
        if let toast, CACurrentMediaTime() < toast.until { s.subtitle = toast.text }
        return s
    }

    private func baseScene() -> Scene {
        let t = CACurrentMediaTime() - animStart
        let now = Date().timeIntervalSince1970
        let isPreview = preview != nil
        switch mood {
        case .idle:
            return Scene(mood: .idle, t: t, title: "Ready", subtitle: "Waiting for your prompt")
        case .waiting:
            if let a = currentAsk, !isPreview {   // say exactly what it wants, so you can decide on the bar
                return Scene(mood: .waiting, t: t, title: "Needs you",
                             subtitle: a.summary.isEmpty ? "\(a.tool) wants permission" : "\(a.tool) · \(a.summary)")
            }
            let n = waiting.count
            return Scene(mood: .waiting, t: t, title: "Needs you",
                         subtitle: n > 1 ? "\(n) sessions are asking for permission" : "Claude is asking for permission")
        case .working:
            let dots = String(repeating: ".", count: Int(t * 2.5) % 4)
            let shown = focusSession.flatMap { $0.state == "working" ? $0 : nil } ?? working.max { $0.updated < $1.updated }
            var sub: String
            if let s = shown, !isPreview {
                sub = "\(Self.label(for: s.tool)) · \(Self.duration(now - s.workStart))"
            } else {
                sub = "Editing files · \(Self.duration(t))"
            }
            // A new spinner verb every few seconds, starting somewhere different each prompt.
            let seed = Int(shown?.workStart ?? 0) % SpinnerVerbs.all.count
            let verb = SpinnerVerbs.all[(seed + Int(t / 3.2) * 11) % SpinnerVerbs.all.count]  // 11 is coprime with the count, so every verb comes up
            return Scene(mood: .working, t: t, title: verb + dots, subtitle: sub)
        case .done:
            var sub = "All finished"
            if let s = focusSession.flatMap({ $0.state == "done" ? $0 : nil }) ?? done.max(by: { $0.since < $1.since }),
               !isPreview, s.workStart > 0, s.since > s.workStart {
                sub = "Finished in \(Self.duration(s.since - s.workStart))"
            }
            return Scene(mood: .done, t: t, title: "Done!", subtitle: sub)
        }
    }

    static func label(for tool: String) -> String {
        switch tool {
        case "": return "Thinking"
        case "Bash", "BashOutput", "KillShell": return "Running a command"
        case "Edit", "MultiEdit", "Write", "NotebookEdit": return "Editing files"
        case "Read": return "Reading files"
        case "Grep", "Glob", "LS": return "Searching the code"
        case "WebFetch", "WebSearch": return "Browsing the web"
        case "Task", "Agent": return "Running a subagent"
        case "TodoWrite": return "Planning"
        default: return tool.hasPrefix("mcp__") ? "Using a tool" : tool
        }
    }

    static func duration(_ s: Double) -> String {
        let s = Int(max(0, s))
        if s < 60 { return "\(s)s" }
        if s < 3600 { return "\(s / 60)m \(s % 60)s" }
        return "\(s / 3600)h \(s % 3600 / 60)m"
    }
}

// MARK: - Spinner verbs (the playful words Claude Code shows while it works)

enum SpinnerVerbs {
    // Only words of similar width (about 65-86 pt at the title font), so the subtitle column
    // stays tight: no gap left by one very long word, no tiny ones that look lost.
    static let all = [
        "Forging", "Herding", "Stewing", "Brewing", "Ideating", "Crafting", "Honking",
        "Hustling", "Whirring", "Thinking", "Clauding", "Doodling", "Noodling", "Hatching",
        "Finagling", "Churning", "Shucking", "Puttering", "Tinkering", "Moseying", "Conjuring",
        "Mustering", "Wrangling", "Pondering", "Crunching", "Cogitating", "Marinating", "Simmering",
    ]
}

// MARK: - Views

final class MascotView: NSView {
    let model: StatusModel
    let compact: Bool
    var onTap: (() -> Void)?
    /// Full bar: a tap on the words (not on the mascot) shows model / context; nil = whole view acts as `onTap`.
    var onTextTap: (() -> Void)?
    var onLongPress: (() -> Void)?
    private var swallowTap = false
    /// Full bar only: show model / context / usage instead of the status text.
    var detailsUntil: Double = 0
    var showingDetails: Bool { !compact && CACurrentMediaTime() < detailsUntil }
    func toggleDetails() { if showingDetails { closeAndSend() } else { detailsUntil = CACurrentMediaTime() + 15 } }

    init(model: StatusModel, compact: Bool) {
        self.model = model
        self.compact = compact
        super.init(frame: NSRect(x: 0, y: 0, width: compact ? 46 : MascotView.fullWidth, height: 30))
        wantsLayer = true
        let tap = NSClickGestureRecognizer(target: self, action: #selector(tapped(_:)))
        tap.allowedTouchTypes = .direct
        addGestureRecognizer(tap)
        let hold = NSPressGestureRecognizer(target: self, action: #selector(held(_:)))
        hold.allowedTouchTypes = .direct
        hold.minimumPressDuration = 0.45
        addGestureRecognizer(hold)
        let slide = NSPanGestureRecognizer(target: self, action: #selector(slid(_:)))
        slide.allowedTouchTypes = .direct
        addGestureRecognizer(slide)
        holdRecognizer = hold
        if !compact { allowedTouchTypes = [.direct] }   // the game reads touches directly: a jump on finger-down
    }

    // MARK: The game (hold Clawd for 5 seconds)

    let game = ClawdRun()
    private var gameTimer: Timer?
    private weak var holdRecognizer: NSPressGestureRecognizer?
    private var holdToken = 0

    func startGame() {
        overviewUntil = 0
        detailsUntil = 0
        closePicker()
        swallowTap = true   // the finger that held Clawd is still down
        game.start(width: bounds.width)
        gameTimer?.invalidate()
        // 60 frames a second while playing (the bar's own animation runs at 30).
        let t = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.game.tick(width: self.bounds.width)
            if self.game.phase == .over, CACurrentMediaTime() - self.game.overAt > 15 { self.quitGame() }   // left alone
            self.needsDisplay = true
        }
        RunLoop.main.add(t, forMode: .common)
        gameTimer = t
    }

    func quitGame() {
        guard game.active else { return }
        game.stop()
        gameTimer?.invalidate()
        gameTimer = nil
        needsDisplay = true
    }

    override func touchesBegan(with event: NSEvent) {
        if game.active { game.press(width: bounds.width) }
    }
    override func touchesEnded(with event: NSEvent) {
        if game.active { game.release() }
    }
    override func touchesCancelled(with event: NSEvent) {
        if game.active { game.release() }
    }

    /// Effort slider: follow the finger; the level is chosen (not sent) when it lets go.
    /// Only a slide that starts on the slider moves it (not one that starts on FAST or Back).
    private var slideOnTrack = false
    @objc private func slid(_ g: NSPanGestureRecognizer) {
        guard !compact, showingPicker, picker == .effort else { return }
        layoutEffort()
        let p = g.location(in: self)
        if g.state == .began { slideOnTrack = EffortSlider.track(in: bounds).insetBy(dx: -8, dy: 0).contains(p) }
        guard slideOnTrack else { return }
        let i = EffortSlider.index(at: p.x, in: bounds)
        switch g.state {
        case .began, .changed: slidingEffort = i
        case .ended: slidingEffort = nil; setEffort(EffortSlider.levels[i])
        default: slidingEffort = nil
        }
        if let picker { openPicker(picker) }
        needsDisplay = true
    }
    required init?(coder: NSCoder) { fatalError() }

    /// 660 alone; narrower when the music / brightness / volume controls sit next to it.
    static var fullWidth: CGFloat = 660
    /// Set at launch from the real Touch Bar width (1085 pt on 13"/15", 1004 pt on 16").
    static var fullWidthWithControls: CGFloat = 500
    /// Where the mascot ends and the words begin on the full bar.
    static let mascotZone: CGFloat = 84
    override var isFlipped: Bool { true }
    override var intrinsicContentSize: NSSize { NSSize(width: compact ? 46 : Self.fullWidth, height: 30) }

    // MARK: Details actions
    // Tap the bar: the details (model, context, project, ULTRA, FAST). In there, tap MODEL for the model picker,
    // hold MODEL for the effort slider, tap ULTRA / FAST to switch them. Those are only collected (a small dot marks
    // what will change, Clawd already wears the new model's hat) and sent together, once, when the details close:
    // only what really changed, so switching FAST on and off again sends nothing. Back in a picker returns to the
    // details. Tap CONTEXT for /compact (sent last, after the rest). Hold Clawd: the overview of running chats.
    var onCommands: (([String], String) -> Void)?
    private(set) var picker: Picker?
    private var pickerUntil: Double = 0
    private var pickerHits: [(String, CGRect)] = []
    private var pickerPressed: (String, Double)?
    private var slidingEffort: Int?
    var showingPicker: Bool { picker != nil && CACurrentMediaTime() < pickerUntil }

    /// Your changes, waiting to be sent when you close the details. Only what you chose: what the model you
    /// end up with can't do (fast mode, an effort level) is worked out from it when they're sent, so trying
    /// another model and going back leaves nothing behind.
    struct Pending: Equatable {
        var model: String?, effort: String?, fast: Bool?
        var compact = false
        var isEmpty: Bool { model == nil && effort == nil && fast == nil && !compact }
    }
    private(set) var pending = Pending()
    private var wasOpen = false
    /// Only a close you made sends (a tap beside the details, on Clawd, or on CONTEXT). When the details
    /// just time out, what was collected is dropped: you may be typing somewhere by then.
    private var sendOnClose = false
    private var openFor: String?   // the chat the details were opened for
    private func closeAndSend() { sendOnClose = true; detailsUntil = 0; closePicker() }

    private func keepOpen() { detailsUntil = max(detailsUntil, CACurrentMediaTime() + 15) }
    func openPicker(_ p: Picker) {
        picker = p
        pickerUntil = CACurrentMediaTime() + 20
        detailsUntil = max(detailsUntil, pickerUntil)
    }
    func closePicker() { picker = nil; pickerUntil = 0; slidingEffort = nil }

    // What the chat uses now, and what it will use once the pending changes are sent.
    private var nowModel: String? { Picker.model.current(model.detailInfo().0) }
    private var nowEffort: String? { let d = model.detailInfo().0; return model.ultraOn(d) ? "ultracode" : Picker.effort.current(d) }
    private var nowFast: Bool { model.fastOn(model.detailInfo().0) }
    var targetModelID: String { pending.model.map { ModelCatalog.latestID($0) ?? $0 } ?? model.detailInfo().0?.model ?? "" }
    var targetFamily: String { ModelCatalog.family(of: targetModelID) ?? "" }
    /// The effort it will use: yours (or today's), moved down to the nearest level the model has.
    var targetEffort: String? {
        pending.effort == nil && pending.model == nil ? nowEffort : ModelCaps.nearest(pending.effort ?? nowEffort, for: targetModelID)
    }
    /// Fast mode stays only on a model that has it.
    var targetFast: Bool {
        pending.fast == nil && pending.model == nil ? nowFast : (pending.fast ?? nowFast) && ModelCaps.fast(targetModelID)
    }

    private func setModel(_ m: String) { pending.model = m == nowModel ? nil : m }
    /// The effort screen's shape for the model being set: ultracode at the end if it has it, FAST beside the
    /// slider if it has fast mode.
    private var effortShowsFast: Bool { ModelCaps.fast(targetModelID) }
    private func layoutEffort() {
        EffortSlider.ultraAllowed = ModelCaps.ultracode(targetModelID)
        EffortSlider.reserveRight = effortShowsFast ? PickerRenderer.fastReserve : 0
    }
    private func setEffort(_ e: String) { pending.effort = e == nowEffort ? nil : e }
    /// Context and plan usage, big, with a Compact button.
    private func openUsage() {
        PlanUsage.refresh(maxAge: 60)
        openPicker(.usage)
    }

    /// Hold MODEL: the effort slider, unless the model has no effort levels at all.
    private func openEffort() {
        if ModelCaps.efforts(targetModelID).isEmpty {
            closePicker(); keepOpen()
            model.show("This model has no effort levels")
            return
        }
        openPicker(.effort)
    }
    private func toggleFast() {
        let t = !targetFast
        pending.fast = t == nowFast ? nil : t
        keepOpen()
    }

    /// Sends what really changes, for the chat the details were opened for, in an order that never asks a
    /// model for something it can't do: fast off first, then the model, the effort, fast on, /compact last.
    private func commit(for sid: String?) {
        let p = pending, fast = targetFast, effort = targetEffort, wasFast = nowFast, wasEffort = nowEffort
        pending = Pending()
        guard !p.isEmpty, let sid else { return }
        var cmds: [String] = []
        if wasFast && !fast { cmds.append("/fast off") }
        // The full id ("claude-fable-5-2", the newest the picker showed), not the alias: it's exactly what Claude lists.
        if let m = p.model { cmds.append("/model " + (ModelCatalog.latestID(m) ?? m)) }
        if let e = effort, e != wasEffort { cmds.append("/effort " + e) }
        if fast && !wasFast { cmds.append("/fast on") }
        if p.compact { cmds.append("/compact") }
        if !cmds.isEmpty { onCommands?(cmds, sid) }
    }

    /// Called every frame. When the details open, the bar holds on to their chat; when they close, what's
    /// pending is sent (if you closed them) or dropped (if they timed out).
    func tickClose() {
        let open = !compact && (showingDetails || showingPicker)
        if open && !wasOpen { openFor = model.focusSession?.id; model.holdFocus = openFor }
        if wasOpen && !open {
            closePicker()
            if sendOnClose { commit(for: openFor) } else if !pending.isEmpty {
                pending = Pending()
                model.show("Timed out, nothing sent")
            }
            sendOnClose = false
            openFor = nil
            model.holdFocus = nil
        }
        wasOpen = open
    }

    // MARK: Overview of running chats (hold Clawd)
    private var overviewUntil: Double = 0
    private var overviewHits: [(String, CGRect)] = []
    var showingOverview: Bool { !compact && CACurrentMediaTime() < overviewUntil }
    func openOverview() {
        detailsUntil = 0
        closePicker()
        overviewUntil = CACurrentMediaTime() + 12
    }

    private func detailsHit(_ p: CGPoint) -> String? {
        DetailsRenderer.lastRects.first { $0.value.contains(p) }?.key
    }

    private func pickerHit(_ p: CGPoint) -> String? { pickerHits.first { $0.1.contains(p) }?.0 }

    @objc private func tapped(_ g: NSClickGestureRecognizer) {
        if game.active { swallowTap = false; return }  // in the game, touches jump (touchesBegan)
        if swallowTap { swallowTap = false; return }   // the finger-up that ended a long press
        if compact { onTap?(); return }
        let p = g.location(in: self)
        if showingOverview {
            if let hit = overviewHits.first(where: { $0.1.contains(p) }) { model.pin(hit.0) }
            overviewUntil = 0
            return
        }
        if showingPicker, let picker {
            let hit = pickerHit(p)
            if let hit { pickerPressed = (hit, CACurrentMediaTime()) }
            switch hit {
            case "back"?:   // with a change chosen: send it now; without: back to the details
                if pending.isEmpty { closePicker(); keepOpen() } else { closeAndSend() }
                return
            case "compact"?: pending.compact = true; closeAndSend(); return   // the usage screen's Compact button
            case "fast"?: toggleFast()
            case "track"?:
                layoutEffort()
                setEffort(EffortSlider.levels[EffortSlider.index(at: p.x, in: bounds)])
            case let value? where picker == .model: setModel(value)
            default: break
            }
            openPicker(picker)
            return
        }
        if showingDetails {
            switch detailsHit(p) {
            case "context", "usage": openUsage(); return   // look first; Compact is a button in there
            case "model": openPicker(.model); return
            default: break
            }
            // Clawd: go to the chat and send; anywhere else: close and send.
            if p.x <= Self.mascotZone { onTap?() }
            closeAndSend()
            return
        }
        if let r = Renderer.usageRect, r.contains(p) { openUsage(); return }      // the usage meter
        if let r = Renderer.othersRect, r.contains(p) { openOverview(); return }   // "+N": the other chats
        onTextTap?()   // a tap anywhere else on the bar opens the details
    }

    @objc private func held(_ g: NSPressGestureRecognizer) {
        if g.state == .ended || g.state == .cancelled || g.state == .failed {
            // The finger-up of a long hold isn't a tap, however long the hold was.
            arming = nil
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.swallowTap = false }
            return
        }
        guard g.state == .began else { return }
        if game.active {   // after a crash, hold to quit; while running, a resting finger is just a jump
            if game.phase == .over { quitGame() }
            return
        }
        swallowTap = true
        if compact { onLongPress?(); return }
        let p = g.location(in: self)
        if showingOverview { overviewUntil = 0; return }
        if showingPicker {
            // Hold a model: choose it and go on to its effort. (A slow slide on the slider is not a hold.)
            if picker == .model, let hit = pickerHit(p), hit != "back" {
                setModel(hit)
                openEffort()
            }
            return
        }
        if showingDetails {
            switch detailsHit(p) {
            case "model": openEffort()
            case "context", "usage": openUsage()
            default: if p.x > Self.mascotZone { armGame(after: 1.55) }   // the black space beside them: the game
            }
            return
        }
        // Hold the black bar (not Clawd, the meter or +N) for 2 seconds: the game.
        let onControl = (Renderer.usageRect?.contains(p) ?? false) || (Renderer.othersRect?.contains(p) ?? false)
        if p.x > Self.mascotZone, !onControl {
            armGame(after: 1.55)
            return
        }
        onLongPress?()   // hold Clawd: the overview of running chats
        armGame(after: 4.55)   // keep holding, 5 seconds in all: the game
    }

    /// While the finger stays down, a thin orange line fills along the bottom; when it's full, the game starts.
    private var arming: (start: Double, until: Double)?
    private func armGame(after delay: Double) {
        holdToken += 1
        let token = holdToken
        let now = CACurrentMediaTime()
        arming = (now, now + delay)
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, self.holdToken == token, !self.game.active,
                  let h = self.holdRecognizer, h.state == .began || h.state == .changed else { return }
            self.arming = nil
            self.startGame()
        }
    }
    private func drawArming(_ c: CGContext, now: Double) {
        guard let a = arming, now < a.until, let h = holdRecognizer, h.state == .began || h.state == .changed else { return }
        let f = CGFloat((now - a.start) / (a.until - a.start))
        c.setFillColor(CGColor(srgbRed: 0xD9 / 255, green: 0x77 / 255, blue: 0x57 / 255, alpha: 0.9))
        c.fill(CGRect(x: bounds.minX, y: bounds.maxY - 2, width: bounds.width * f, height: 2))
    }

    /// Clawd dresses for the model (crown for Opus, beret for Sonnet, sprout for Haiku, wizard hat for Fable).
    static var outfitsOn: Bool {
        get { UserDefaults.standard.object(forKey: "modelOutfits") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "modelOutfits") }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let c = NSGraphicsContext.current?.cgContext else { return }
        let now = CACurrentMediaTime()
        if game.active, !compact {
            game.draw(c, bounds: bounds, now: now)
            return
        }
        defer { drawArming(c, now: now) }
        if showingOverview {
            overviewHits = SessionsRenderer.draw(c, bounds: bounds, items: model.chats(), now: now)
            return
        }
        let picking = !compact && showingPicker
        let open = !compact && (picking || showingDetails)
        let (d, l) = model.detailInfo()
        if let id = d?.model, !id.isEmpty { ModelCatalog.noteSeen(id) }
        // While you change things, Clawd already wears the hat of the model you're choosing.
        Renderer.outfit = Self.outfitsOn ? Outfit.forModel(open ? targetModelID : d?.model) : .none
        layoutEffort()
        if picking, let picker {
            Renderer.draw(c, bounds: NSRect(x: 0, y: 0, width: 46, height: bounds.height), scene: model.scene(), compact: true)
            let pressed = pickerPressed.flatMap { now - $0.1 < 0.2 ? $0.0 : nil }
            let current = picker == .effort ? nowEffort : nowModel
            let chosenEffort = pending.effort.flatMap { EffortSlider.levels.firstIndex(of: $0) }
            pickerHits = PickerRenderer.draw(c, bounds: bounds, picker: picker, current: current, chosen: pending.model,
                                             pressed: pressed, effortIndex: slidingEffort ?? chosenEffort, sliding: slidingEffort != nil,
                                             fast: effortShowsFast ? targetFast : nil, fastMark: targetFast != nowFast,
                                             details: d, limits: l, now: now)
        } else if showingDetails {
            if picker != nil { closePicker() }
            Renderer.draw(c, bounds: NSRect(x: 0, y: 0, width: 46, height: bounds.height), scene: model.scene(), compact: true)
            // Show what it will be once sent; a dot marks each change that's waiting.
            var shown = d
            let effort = targetEffort, was = nowEffort, effortChanged = effort != was
            if pending.model != nil { shown?.model = targetModelID }
            if effortChanged, let e = effort { shown?.effort = e == "ultracode" ? (d?.effort ?? "xhigh") : e }
            var marks: Set<String> = []
            if pending.model != nil || effortChanged || targetFast != nowFast { marks.insert("model") }
            if pending.compact { marks.insert("context") }
            DetailsRenderer.draw(c, bounds: bounds, details: shown, limits: l, ultra: targetEffort == "ultracode", fast: targetFast,
                                 marks: marks, now: now)
        } else {
            // The small usage meter at the right of the status line (the chat's model decides which limits).
            Renderer.usageItems = compact ? [] : UsageMeter.items(PlanUsage.current, family: ModelCatalog.family(of: d?.model ?? ""))
            Renderer.draw(c, bounds: bounds, scene: model.scene(), compact: compact)
        }
    }
}

// MARK: - App

final class AppDelegate: NSObject, NSApplicationDelegate, NSTouchBarDelegate, NSMenuDelegate {
    let model = StatusModel()
    let trayId = NSTouchBarItem.Identifier("com.touchbarclaude.tray")
    let mainId = NSTouchBarItem.Identifier("com.touchbarclaude.main")
    let ctrlId = NSTouchBarItem.Identifier("com.touchbarclaude.controls")
    let closeId = NSTouchBarItem.Identifier("com.touchbarclaude.close")
    var closeView: CloseView!
    var bar: NSTouchBar!
    var trayView: MascotView!
    var fullView: MascotView!
    var controlsView: ControlsView!
    private var fullWidthConstraint: NSLayoutConstraint!
    private var controlsWidthConstraint: NSLayoutConstraint!
    /// While Claude asks: a narrower status so Deny / Allow can sit in the middle of the bar.
    static let askStatusWidth: CGFloat = 300
    private var layoutAsking = false

    /// Music, brightness and volume next to the mascot (the bar then takes the whole Touch Bar).
    var showControls: Bool {
        get { UserDefaults.standard.object(forKey: "showControls") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "showControls") }
    }
    let controlsItem = NSMenuItem(title: "Music, brightness & volume", action: nil, keyEquivalent: "")
    var statusItem: NSStatusItem!
    var timer: Timer?
    let statusLine = NSMenuItem(title: "", action: nil, keyEquivalent: "")

    /// Bring the bar back on every status change, Ready included. Closing it with ✕ (or Hide)
    /// still works: it stays closed until Claude's status next changes.
    var keepShowing: Bool {
        get { UserDefaults.standard.object(forKey: "keepShowing") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "keepShowing") }
    }
    let keepItem = NSMenuItem(title: "Keep on Touch Bar", action: nil, keyEquivalent: "")
    /// While any screenshot UI is on screen (⌘⇧3 thumbnail, ⌘⇧4 crosshair, ⌘⇧5 toolbar, ⌘⇧6),
    /// the bar steps aside so the Touch Bar shows the screenshot controls (Cancel, Options...).
    private var steppedAside = false
    private var lastScreenshotCheck = 0.0
    private static let screenshotApps: Set<String> = ["com.apple.screencaptureui", "com.apple.screencapture", "com.apple.Screenshot"]

    /// Checks window owners only (no window titles or contents, so no Screen Recording permission).
    private static func screenshotOnScreen() -> Bool {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return false }
        return list.contains { w in
            let name = (w[kCGWindowOwnerName as String] as? String ?? "").lowercased()
            if name.contains("screencapture") || name == "screenshot" { return true }
            guard let pid = w[kCGWindowOwnerPID as String] as? pid_t else { return false }
            return screenshotApps.contains(NSRunningApplication(processIdentifier: pid)?.bundleIdentifier ?? "")
        }
    }

    /// System prompts that bring their own Touch Bar buttons (Allow / Don't Allow, passwords, Touch ID, "Open anyway"…).
    private static let promptApps: Set<String> = ["com.apple.UserNotificationCenter", "com.apple.SecurityAgent",
        "com.apple.universalAccessAuthWarn", "com.apple.accessibility.universalAccessAuthWarn", "com.apple.CoreServicesUIAgent", "com.apple.coreautha", "com.apple.tccd"]
    private static let promptOwners: Set<String> = ["UserNotificationCenter", "SecurityAgent", "universalAccessAuthWarn",
        "CoreServicesUIAgent", "coreautha", "tccd"]

    /// Any app's alert or permission dialog (they sit at the modal-panel window level), or a system prompt.
    private static func dialogOnScreen() -> Bool {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return false }
        let me = ProcessInfo.processInfo.processIdentifier
        return list.contains { w in
            guard let pid = w[kCGWindowOwnerPID as String] as? pid_t, pid != me else { return false }
            if (w[kCGWindowLayer as String] as? Int) == Int(CGWindowLevelForKey(.modalPanelWindow)) { return true }
            if promptOwners.contains(w[kCGWindowOwnerName as String] as? String ?? "") { return true }
            return promptApps.contains(NSRunningApplication(processIdentifier: pid)?.bundleIdentifier ?? "")
        }
    }

    /// A system prompt on screen (a window of UserNotificationCenter, SecurityAgent…): its app and window.
    private static func systemPrompt() -> (pid: pid_t, window: Int)? {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return nil }
        for w in list {
            guard let pid = w[kCGWindowOwnerPID as String] as? pid_t else { continue }
            let owner = w[kCGWindowOwnerName as String] as? String ?? ""
            guard promptOwners.contains(owner) || promptApps.contains(NSRunningApplication(processIdentifier: pid)?.bundleIdentifier ?? "") else { continue }
            return (pid, w[kCGWindowNumber as String] as? Int ?? 0)
        }
        return nil
    }
    private var raisedPrompt: Int?

    /// Steps aside while a screenshot tool or a dialog is up, so the Touch Bar shows *their* buttons
    /// (Allow, Cancel, Options…), then comes back by itself.
    private func checkScreenshot() {
        let now = CACurrentMediaTime()
        guard now - lastScreenshotCheck > 0.4 else { return }
        lastScreenshotCheck = now
        let on = Self.screenshotOnScreen() || Self.dialogOnScreen()
        if on, !steppedAside {
            steppedAside = true
            hideBar()
        } else if !on, steppedAside {
            steppedAside = false
            if keepShowing { showBar() }
        }
        // The Mac's own questions (a drive, a folder, a privacy switch…) often open without becoming the active
        // window, and then the Touch Bar shows the app behind them instead of their buttons. Bring such a prompt
        // forward once, so its own Allow / Don't Allow appear on the Touch Bar. Never while you're typing, so a
        // keystroke can't answer it by accident. The answer is always yours: the bar never presses those buttons.
        if let prompt = Self.systemPrompt() {
            let typing = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .keyDown) < 1.5
            if prompt.window != raisedPrompt, !typing,
               NSWorkspace.shared.frontmostApplication?.processIdentifier != prompt.pid {
                raisedPrompt = prompt.window
                NSRunningApplication(processIdentifier: prompt.pid)?.activate(options: [.activateAllWindows])
            }
        } else {
            raisedPrompt = nil
        }
    }

    var autoShow: Bool {
        get { UserDefaults.standard.object(forKey: "autoShow") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "autoShow") }
    }

    func applicationDidFinishLaunching(_ n: Notification) {
        let titleFont = NSFont.systemFont(ofSize: 14, weight: .semibold)
        Renderer.workingTitleWidth = SpinnerVerbs.all
            .map { NSAttributedString(string: $0 + "...", attributes: [.font: titleFont]).size().width }
            .max() ?? 82
        // Fit the real bar: ✕ (32) + gaps, the controls, and the rest for Claude's status.
        let screen = PrivateTouchBar.screenWidth() ?? 1085
        MascotView.fullWidthWithControls = max(360, (screen - 32 - ControlsView.width - 33).rounded())
        MascotView.fullWidth = showControls ? MascotView.fullWidthWithControls : 660
        fullView = MascotView(model: model, compact: false)
        fullWidthConstraint = fullView.widthAnchor.constraint(equalToConstant: MascotView.fullWidth)
        fullWidthConstraint.isActive = true
        controlsView = ControlsView(frame: .zero)
        controlsWidthConstraint = controlsView.widthAnchor.constraint(equalToConstant: ControlsView.width)
        controlsWidthConstraint.isActive = true
        closeView = CloseView(frame: .zero)
        closeView.widthAnchor.constraint(equalToConstant: 32).isActive = true
        closeView.onTap = { [weak self] in self?.hideBar() }
        trayView = MascotView(model: model, compact: true)
        trayView.widthAnchor.constraint(equalToConstant: 46).isActive = true
        // Tap: jump to the app running Claude. Long-press: model / context / usage details.
        trayView.onTap = { [weak self] in self?.showBar() }
        trayView.onLongPress = { [weak self] in   // hold the small Clawd: the bar, with the chat overview when there are several
            self?.showBar()
            self?.showChatsOrDetails()
        }
        // Full bar: tap Clawd = jump to Claude; tap the words (or hold anywhere) = model / context / usage.
        fullView.onTap = { [weak self] in self?.model.activateFocusApp() }
        fullView.onTextTap = { [weak self] in self?.fullView.toggleDetails() }
        fullView.onLongPress = { [weak self] in self?.showChatsOrDetails() }
        controlsView.onAnswer = { [weak self] allow in
            guard let self, let a = self.model.currentAsk else { return }
            self.model.answer(a, allow: allow)
        }
        controlsView.onOpenClaude = { [weak self] in self?.model.activateFocusApp() }
        fullView.onCommands = { [weak self] cmds, sid in self?.sendCommands(cmds, for: sid) }

        bar = NSTouchBar()
        bar.delegate = self
        bar.defaultItemIdentifiers = showControls ? [closeId, mainId, ctrlId] : [mainId]

        let tray = NSCustomTouchBarItem(identifier: trayId)
        tray.view = trayView
        PrivateTouchBar.addSystemTrayItem(tray)
        PrivateTouchBar.setControlStripPresence(trayId, true)
        PrivateTouchBar.showCloseBox(false)   // no ✕: hide the bar from the menu bar icon instead

        setupMenuBar()

        model.onMoodChange = { [weak self] m in
            guard let self, !self.steppedAside else { return }
            if self.keepShowing || (self.autoShow && m != .idle) { self.showBar() }
        }
        model.tick()
        showBar()

        // Scriptable previews (same as menu bar icon → Preview animation), e.g. for recording demos:
        // post the distributed notification "com.touchbarclaude.preview" with object idle|working|waiting|done|details|hide|show.
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(previewFromNotification(_:)),
            name: .init("com.touchbarclaude.preview"), object: nil, suspensionBehavior: .deliverImmediately)

        // So you only have to flip its switch: ask for Accessibility once per build, a few seconds after launch
        // (that adds the app to System Settings → Privacy & Security → Accessibility).
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
            CommandLog.add("started · Accessibility \(KeyTyper.trusted ? "allowed" : "NOT allowed (model, effort and Compact can't be typed)")")
            guard !KeyTyper.trusted else { return }
            let exe = Bundle.main.executableURL?.path ?? ""
            let stamp = ((try? FileManager.default.attributesOfItem(atPath: exe))?[.modificationDate] as? Date)?.description ?? "?"
            guard UserDefaults.standard.string(forKey: "accessibilityAskedFor") != stamp else { return }
            UserDefaults.standard.set(stamp, forKey: "accessibilityAskedFor")
            KeyTyper.askForPermission()
        }

        timer = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in self?.frame() }
        RunLoop.main.add(timer!, forMode: .common)
    }

    private func frame() {
        model.tick()
        // Claude needs you: the game makes room for the question at once.
        if fullView.game.active, model.mood == .waiting || model.currentAsk != nil { fullView.quitGame() }
        fullView.tickClose()
        checkScreenshot()
        fullView.needsDisplay = true
        trayView.needsDisplay = true
        frameCount &+= 1
        if showControls {
            let dim = model.mood == .waiting
            if dim != controlsView.dimmed { controlsView.dimmed = dim; controlsView.needsDisplay = true }
            let ask = model.currentAsk
            if ask?.id != controlsView.ask?.id { controlsView.ask = ask; controlsView.needsDisplay = true }
            controlsView.askCount = max(1, model.asks.count)
            if (ask != nil) != layoutAsking { layoutAsking = ask != nil; applyAskLayout() }
            if controlsView.isAnimating || frameCount % 10 == 0 { controlsView.needsDisplay = true }
        }
    }
    private var frameCount = 0

    /// Types a slash command into the Claude chat in front and presses Return. Never while Claude is
    /// asking for permission (Return would answer it), and only into Claude or a terminal / editor.
    /// What the bar just set, so ULTRA and FAST light up right away.
    private func remember(_ command: String, for sid: String) {
        switch command {
        case "/effort ultracode": model.setUltra(true, for: sid)
        case "/fast on": model.setFast(true, for: sid)
        case "/fast off": model.setFast(false, for: sid)
        default: if command.hasPrefix("/effort ") { model.setUltra(false, for: sid) }
        }
    }

    /// Hold Clawd: with two or more running chats the overview, otherwise simply the details.
    func showChatsOrDetails() {
        if model.chats().count >= 2 { fullView.openOverview() } else { fullView.detailsUntil = CACurrentMediaTime() + 15 }
    }

    // MARK: Commands go into Claude's message box; you send them
    //
    // The bar puts the command in the message box and stops there: you read it and press Return yourself.
    // With several (a model, then an effort), the next one comes once you've sent the one before: the bar sees it
    // in the chat's transcript ("<command-name>/model…"). Without Accessibility the bar can't type at all; then the
    // command goes on the clipboard and you paste it (⌘V).
    private var queue: (sid: String, cmds: [String])?
    private var watch: (cmd: String, file: String?, offset: UInt64, since: Double)?
    private var watchTimer: Timer?

    func sendCommands(_ commands: [String], for sid: String) {
        guard !commands.isEmpty else { return }
        if watch != nil, queue?.sid == sid {
            // One is still waiting in the box: the new choice comes after it, instead of being typed onto it.
            queue = (sid, [queue!.cmds.first!] + commands)
            model.show("Send the one in the box first", for: 5)
            return
        }
        queue = (sid, commands)
        insertNext()
    }

    private func insertNext() {
        stopWatching()
        guard let q = queue, let cmd = q.cmds.first else { queue = nil; return }
        let more = q.cmds.count - 1
        guard model.asks.isEmpty, model.waiting.isEmpty else {
            NSSound.beep()
            model.show("Answer Claude's question first")
            queue = nil
            return
        }
        guard KeyTyper.trusted else {
            // No permission to type: clipboard, and bring the chat forward to paste into.
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(cmd, forType: .string)
            model.focusApp(for: q.sid)?.activate(options: [.activateAllWindows])
            model.show("Copied \(Self.shortName(cmd)) · paste with ⌘V, then Return", for: 10)
            CommandLog.add("copied (no Accessibility, paste with Cmd+V): \(cmd)")
            startWatching(cmd, sid: q.sid)
            return
        }
        prepareToType(for: q.sid) { [weak self] front in
            guard let self else { return }
            guard let front else { self.queue = nil; return }
            // Never add to a draft: the command would become part of a message.
            if let draft = KeyTyper.focusedText(of: front), !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                NSSound.beep()
                self.model.show("Message box isn't empty, nothing added", for: 5)
                CommandLog.add("not added (message box not empty): \(cmd)")
                self.queue = nil
                return
            }
            KeyTyper.afterModifiersUp { KeyTyper.type(cmd, pressReturn: false) }
            self.model.show(more > 0 ? "Press Return to send · \(more) more after it" : "Press Return to send \(Self.shortName(cmd))", for: 8)
            CommandLog.add("added to the message box (you send it): \(cmd)")
            self.startWatching(cmd, sid: q.sid)
        }
    }

    /// Watches the chat's transcript for the command having run (you pressed Return), then adds the next one.
    /// Gives up after 3 minutes.
    private func startWatching(_ cmd: String, sid: String) {
        let file = model.transcriptPath(sid)
        let size = file.flatMap { (try? FileManager.default.attributesOfItem(atPath: $0))?[.size] as? UInt64 } ?? 0
        watch = (cmd, file, size, CACurrentMediaTime())
        watchTimer?.invalidate()
        let t = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in self?.checkSent() }
        RunLoop.main.add(t, forMode: .common)
        watchTimer = t
    }

    private func stopWatching() {
        watchTimer?.invalidate()
        watchTimer = nil
        watch = nil
    }

    private func checkSent() {
        guard let w = watch, let q = queue else { return stopWatching() }
        if CACurrentMediaTime() - w.since > 180 {
            if q.cmds.count > 1 { model.show("Not sent, the rest dropped", for: 4) }
            CommandLog.add("not sent within 3 min: \(w.cmd)")
            queue = nil
            return stopWatching()
        }
        guard let file = w.file, let fh = FileHandle(forReadingAtPath: file) else { return }
        defer { try? fh.close() }
        let end = (try? fh.seekToEnd()) ?? 0
        guard end > w.offset else { return }
        try? fh.seek(toOffset: w.offset)
        let added = String(decoding: (try? fh.read(upToCount: Int(min(end - w.offset, 2_000_000)))) ?? Data(), as: UTF8.self)
        let name = w.cmd.split(separator: " ").first.map(String.init) ?? w.cmd   // "/model"
        guard added.contains("<command-name>\(name)</command-name>") else { return }
        CommandLog.add("sent by you: \(w.cmd)")
        remember(w.cmd, for: q.sid)
        stopWatching()
        queue = (q.sid, Array(q.cmds.dropFirst()))
        if queue!.cmds.isEmpty { queue = nil; return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in self?.insertNext() }
    }

    private static let appName = Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "Touchbar Claude"

    /// Brings the chat's app to the front and checks it's that chat; nil (after saying why) if not.
    private func prepareToType(for sid: String, _ done: @escaping (NSRunningApplication?) -> Void) {
        // Only ever type into Claude, a terminal or an editor.
        let owner = model.focusApp(for: sid).flatMap { ClaudeApps.isClaudeApp($0.bundleIdentifier) ? $0 : nil }
        if let owner, NSWorkspace.shared.frontmostApplication?.processIdentifier != owner.processIdentifier {
            owner.activate(options: [.activateIgnoringOtherApps, .activateAllWindows])
        }
        waitForFront(owner, tries: 0) { [weak self] front in
            guard let self else { return }
            guard let front else {
                NSSound.beep()
                self.model.show("Open your Claude chat first")
                return done(nil)
            }
            guard self.model.isInFront(sid, app: front) else {
                NSSound.beep()
                self.model.show("Open this chat in Claude first", for: 5)
                return done(nil)
            }
            done(front)
        }
    }

    /// Waits up to 2.5 s for the chat's app (or, not knowing it, any Claude app) to be in front: switching
    /// from another desktop Space can be slow. Gives it a moment more to take keys after it came forward.
    private func waitForFront(_ owner: NSRunningApplication?, tries: Int, _ done: @escaping (NSRunningApplication?) -> Void) {
        let f = NSWorkspace.shared.frontmostApplication
        let ok = f.map { app in owner.map { $0.processIdentifier == app.processIdentifier } ?? ClaudeApps.isClaudeApp(app.bundleIdentifier) } ?? false
        if ok, tries == 0 { return done(f) }
        if ok { DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { done(f) }; return }
        if tries >= 10 { return done(nil) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in self?.waitForFront(owner, tries: tries + 1, done) }
    }

    /// "/model claude-fable-5-2" → "/model Fable 5.2" for the toast.
    private static func shortName(_ cmd: String) -> String {
        guard cmd.hasPrefix("/model claude-") else { return cmd }
        return "/model " + SessionDetails.prettyModel(String(cmd.dropFirst(7)))
    }

    /// Gives the controls the middle of the bar while Claude asks, and back afterwards.
    private func applyAskLayout() {
        let statusW = layoutAsking ? Self.askStatusWidth : MascotView.fullWidthWithControls
        let controlsW = MascotView.fullWidthWithControls + ControlsView.width - statusW
        MascotView.fullWidth = statusW
        fullWidthConstraint.constant = statusW
        controlsWidthConstraint.constant = controlsW
        controlsView.barWidth = controlsW
        fullView.invalidateIntrinsicContentSize()
        fullView.needsDisplay = true
        // Present again so the Touch Bar lays the items out at their new widths right away.
        if !steppedAside { DispatchQueue.main.async { [weak self] in self?.showBar() } }
    }

    @objc func showBar() {
        PrivateTouchBar.present(bar, placement: showControls ? 1 : 0, trayId: trayId)
    }

    @objc private func toggleControls(_ sender: NSMenuItem) {
        showControls.toggle()
        sender.state = showControls ? .on : .off
        MascotView.fullWidth = showControls ? MascotView.fullWidthWithControls : 660
        fullWidthConstraint.constant = MascotView.fullWidth
        fullView.invalidateIntrinsicContentSize()
        bar.defaultItemIdentifiers = showControls ? [closeId, mainId, ctrlId] : [mainId]
        hideBar()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in self?.showBar() }
    }
    /// Folding a full-width bar away can leave the Touch Bar blank with no way back, so put Clawd
    /// back into the Control Strip every time (tap him there to bring the bar back).
    @objc func hideBar() {
        fullView.quitGame()
        PrivateTouchBar.minimize(bar)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            guard let self else { return }
            PrivateTouchBar.setControlStripPresence(self.trayId, true)
        }
    }

    @objc private func toggleKeep(_ sender: NSMenuItem) {
        keepShowing.toggle()
        sender.state = keepShowing ? .on : .off
        if keepShowing { showBar() }
    }

    func touchBar(_ touchBar: NSTouchBar, makeItemForIdentifier id: NSTouchBarItem.Identifier) -> NSTouchBarItem? {
        let item = NSCustomTouchBarItem(identifier: id)
        switch id {
        case mainId: item.view = fullView
        case ctrlId: item.view = controlsView
        case closeId: item.view = closeView
        default: return nil
        }
        return item
    }

    // MARK: Menu bar

    private func setupMenuBar() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.image = Self.menuIcon()
        let menu = NSMenu()
        menu.delegate = self
        statusLine.isEnabled = false
        menu.addItem(statusLine)
        menu.addItem(.separator())
        menu.addItem(withTitle: "Show on Touch Bar", action: #selector(showBar), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Hide from Touch Bar", action: #selector(hideBar), keyEquivalent: "").target = self
        keepItem.action = #selector(toggleKeep(_:))
        keepItem.target = self
        keepItem.state = keepShowing ? .on : .off
        menu.addItem(keepItem)
        let auto = menu.addItem(withTitle: "Pop up when status changes", action: #selector(toggleAuto(_:)), keyEquivalent: "")
        auto.target = self
        auto.state = autoShow ? .on : .off
        controlsItem.action = #selector(toggleControls(_:))
        controlsItem.target = self
        controlsItem.state = showControls ? .on : .off
        menu.addItem(controlsItem)
        let outfits = menu.addItem(withTitle: "Outfit for the model", action: #selector(toggleOutfits(_:)), keyEquivalent: "")
        outfits.target = self
        outfits.state = MascotView.outfitsOn ? .on : .off
        accessItem.action = #selector(openAccessibility)
        accessItem.target = self
        menu.addItem(accessItem)
        let usage = menu.addItem(withTitle: "Plan usage (asks Anthropic)", action: #selector(toggleUsage(_:)), keyEquivalent: "")
        usage.target = self
        usage.state = PlanUsage.enabled ? .on : .off
        menu.addItem(.separator())
        let previewMenu = NSMenu()
        for (title, m) in [("Idle", Mood.idle), ("Building", .working), ("Needs you", .waiting), ("Done + flag", .done)] {
            let it = previewMenu.addItem(withTitle: title, action: #selector(preview(_:)), keyEquivalent: "")
            it.target = self
            it.representedObject = m.rawValue
        }
        let p = menu.addItem(withTitle: "Preview animation", action: nil, keyEquivalent: "")
        menu.setSubmenu(previewMenu, for: p)
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Touchbar Claude", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        statusItem.menu = menu
    }

    /// System Settings → Privacy & Security → Accessibility, where the app's switch is.
    static func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }
    @objc private func openAccessibility() { Self.openAccessibilitySettings() }
    let accessItem = NSMenuItem(title: "⚠︎ Allow typing (Accessibility)…", action: nil, keyEquivalent: "")

    func menuWillOpen(_ menu: NSMenu) {
        accessItem.isHidden = KeyTyper.trusted   // only while switching models can't work yet
        let s = model.scene()
        statusLine.title = "\(s.title.trimmingCharacters(in: CharacterSet(charactersIn: "."))) — \(s.subtitle)"
    }

    @objc private func toggleUsage(_ sender: NSMenuItem) {
        PlanUsage.enabled.toggle()
        sender.state = PlanUsage.enabled ? .on : .off
    }

    @objc private func toggleOutfits(_ sender: NSMenuItem) {
        MascotView.outfitsOn.toggle()
        sender.state = MascotView.outfitsOn ? .on : .off
    }

    @objc private func toggleAuto(_ sender: NSMenuItem) {
        autoShow.toggle()
        sender.state = autoShow ? .on : .off
    }

    @objc private func previewFromNotification(_ n: Notification) {
        guard let raw = n.object as? String else { return }
        switch raw {
        case "details": showBar(); fullView.detailsUntil = CACurrentMediaTime() + 15   // same as holding the mascot
        case "hide": hideBar()
        case "selftest-type":   // types a fixed word into Terminal only, to check typing works (never into a chat)
            guard KeyTyper.trusted, NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.apple.Terminal" else { return }
            KeyTyper.type("touchbar-claude-selftest", pressReturn: true)
        case "show": showBar()
        default:
            guard let m = Mood(rawValue: raw) else { return }
            showBar()
            model.startPreview(m)
        }
    }

    @objc private func preview(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let m = Mood(rawValue: raw) else { return }
        showBar()
        model.startPreview(m)
    }

    private static func menuIcon() -> NSImage {
        let img = NSImage(size: NSSize(width: 26, height: 18), flipped: true) { r in
            guard let c = NSGraphicsContext.current?.cgContext else { return false }
            Renderer.draw(c, bounds: r.insetBy(dx: 0, dy: 0), scene: Scene(mood: .idle, t: 0, title: "", subtitle: ""), compact: true)
            return true
        }
        return img
    }
}

// `TouchbarClaude --version` style CLI flags are not needed; just run the app.
// `TouchbarClaude --render <folder>`: draw every state into PNGs (README pictures), then quit.
if let i = CommandLine.arguments.firstIndex(of: "--render-game"), i + 1 < CommandLine.arguments.count {
    DocRenderer.runGameFrames(outDir: CommandLine.arguments[i + 1])
    exit(0)
}
if CommandLine.arguments.contains("--usage") {   // the plan usage the bar would show (for checking)
    let (s, _) = PlanUsage.fetch()
    if let s {
        print("5 hours:", s.session.map { "\(Int($0.pct))%" } ?? "-", " week:", s.week.map { "\(Int($0.pct))%" } ?? "-",
              " per model:", s.scoped.map { "\($0.name) \(Int($0.pct))%" }.joined(separator: ", "))
    } else { print("No plan usage (not signed in to Claude Code?)") }
    exit(0)
}
if CommandLine.arguments.contains("--caps") {   // what the bar thinks each model can do (for checking)
    for id in ["haiku", "sonnet", "opus", "fable", "claude-haiku-4-5", "claude-sonnet-4-6", "claude-opus-4-8",
               "claude-opus-5-5", "claude-fable-5-2", "claude-sonnet-5-5", "claude-haiku-5-5"] {
        print(id, "fast:", ModelCaps.fast(id), "efforts:", ModelCaps.efforts(id).joined(separator: ","),
              "xhigh→", ModelCaps.nearest("xhigh", for: id) ?? "-", "ultracode→", ModelCaps.nearest("ultracode", for: id) ?? "-")
    }
    exit(0)
}
if let i = CommandLine.arguments.firstIndex(of: "--render-frames"), i + 1 < CommandLine.arguments.count {
    DocRenderer.runFrames(outDir: CommandLine.arguments[i + 1])
    exit(0)
}
if let i = CommandLine.arguments.firstIndex(of: "--render"), i + 1 < CommandLine.arguments.count {
    DocRenderer.run(outDir: CommandLine.arguments[i + 1])
    exit(0)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()

