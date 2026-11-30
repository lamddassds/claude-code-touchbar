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
        if !working.isEmpty { return .working }
        if !done.isEmpty { return .done }
        return .idle
    }

    // MARK: Details (shown when you tap the mascot)

    private let reader = TranscriptReader()
    private var detailCache: (at: Double, sid: String?, details: SessionDetails?, limits: Limits?)?

    /// The session the bar is currently about: the one driving the mood, else the most recent.
    var focusSession: Session? {
        let group: [Session]
        switch mood {
        case .waiting: group = waiting
        case .working: group = working
        case .done: group = done
        case .idle: group = sessions
        }
        return (group.isEmpty ? sessions : group).max { $0.updated < $1.updated }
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
        if let sid, let d { l = Limits.read(sessionId: sid, details: d) }
        detailCache = (now, sid, d, l)
        return (d, l)
    }

    // MARK: Jump to the session (tap)

    /// Brings the app running the focus session to the front (Terminal, iTerm, VS Code, Claude...).
    func activateFocusApp() {
        var target: NSRunningApplication?
        if let sid = focusSession?.id {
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
            target = NSRunningApplication.runningApplications(withBundleIdentifier: "com.anthropic.claudefordesktop").first
        }
        target?.activate(options: [.activateIgnoringOtherApps, .activateAllWindows])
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
    private var ultraSet: [String: Double] = (UserDefaults.standard.dictionary(forKey: "ultraSessions") as? [String: Double]) ?? [:]
    private var fastSet: [String: (on: Bool, at: Double)] = [:]

    func setUltra(_ on: Bool) {
        guard let sid = focusSession?.id else { return }
        if on { ultraSet[sid] = Date().timeIntervalSince1970 } else { ultraSet[sid] = nil }
        if ultraSet.count > 40 { ultraSet = ultraSet.filter { $0.key == sid } }
        UserDefaults.standard.set(ultraSet, forKey: "ultraSessions")
    }
    func setFast(_ on: Bool) { if let sid = focusSession?.id { fastSet[sid] = (on, Date().timeIntervalSince1970) } }

    func ultraOn(_ d: SessionDetails?) -> Bool {
        guard let sid = focusSession?.id else { return false }
        if let at = ultraSet[sid] {
            if let reply = d?.lastReply, reply.timeIntervalSince1970 > at, !["xhigh", "max", "ultracode"].contains(d?.effort ?? "") {
                setUltra(false)   // a later reply ran at a lower effort: it was switched off somewhere else
                return false
            }
            return true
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
        if preview == nil {
            // Several sessions: a pixel for each, and the name of the project the bar is showing.
            let now = Date().timeIntervalSince1970
            let active = sessions.filter { x in
                switch x.state {
                case "working": return now - x.updated < Self.staleWorking
                case "waiting": return true
                case "done": return now - x.since < Self.doneHold
                default: return now - x.updated < 30 * 60
                }
            }.sorted { $0.id < $1.id }.prefix(6)
            if active.count > 1 {
                s.pips = active.map { x in x.state == "working" ? .working : x.state == "waiting" ? .waiting : x.state == "done" ? .done : .idle }
                s.focusPip = active.firstIndex { $0.id == focusSession?.id } ?? -1
                if let project = detailInfo().0?.project, !project.isEmpty { s.subtitle += " · " + project }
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
            let w = working.sorted { $0.updated > $1.updated }
            var sub: String
            if let s = w.first, !isPreview {
                sub = "\(Self.label(for: s.tool)) · \(Self.duration(now - s.workStart))"
            } else {
                sub = "Editing files · \(Self.duration(t))"
            }
            // A new spinner verb every few seconds, starting somewhere different each prompt.
            let seed = Int(working.first?.workStart ?? 0) % SpinnerVerbs.all.count
            let verb = SpinnerVerbs.all[(seed + Int(t / 3.2) * 11) % SpinnerVerbs.all.count]  // 11 is coprime with the count, so every verb comes up
            return Scene(mood: .working, t: t, title: verb + dots, subtitle: sub)
        case .done:
            var sub = "All finished"
            if let s = done.max(by: { $0.since < $1.since }), !isPreview, s.workStart > 0, s.since > s.workStart {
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
    func toggleDetails() { detailsUntil = showingDetails ? 0 : CACurrentMediaTime() + 15 }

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
    }

    /// Effort slider: follow the finger; the level is chosen (not sent) when it lets go.
    @objc private func slid(_ g: NSPanGestureRecognizer) {
        guard !compact, showingPicker, picker == .effort else { return }
        let i = EffortSlider.index(at: g.location(in: self).x, in: bounds)
        switch g.state {
        case .began, .changed: slidingEffort = i
        case .ended: slidingEffort = nil; chosenEffort = i
        default: slidingEffort = nil
        }
        keepPickerOpen()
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
    // Tap CONTEXT = /compact. Tap MODEL = model picker, hold MODEL = effort slider. In the pickers a tap
    // only previews (Clawd tries the outfit on, the slider moves); nothing is sent until you press Back.
    // Holding a model in the model picker opens the effort slider for it.
    var onCommands: (([String]) -> Void)?
    private(set) var picker: Picker?
    private var pickerUntil: Double = 0
    private var pickerHits: [(String, CGRect)] = []
    private var pickerPressed: (String, Double)?
    private var chosenModel: String?
    private var chosenEffort: Int?
    private var slidingEffort: Int?
    var showingPicker: Bool { picker != nil && CACurrentMediaTime() < pickerUntil }

    private func keepPickerOpen() {
        pickerUntil = CACurrentMediaTime() + 20
        detailsUntil = max(detailsUntil, pickerUntil)
    }
    func openPicker(_ p: Picker) {
        if picker == nil { chosenModel = nil; chosenEffort = nil }
        picker = p
        keepPickerOpen()
    }
    /// Closing without Back (it timed out) drops the choice: only Back sends.
    func closePicker() { picker = nil; pickerUntil = 0; chosenModel = nil; chosenEffort = nil; slidingEffort = nil }

    /// Back: send what changed (model first, then effort), then return to the plain bar.
    private func applyAndClose() {
        let (d, _) = model.detailInfo()
        var commands: [String] = []
        if let m = chosenModel, m != Picker.model.current(d) { commands.append(Picker.model.command(m)) }
        let effortNow = model.ultraOn(d) ? "ultracode" : Picker.effort.current(d)
        if let e = chosenEffort, EffortSlider.levels[e] != effortNow { commands.append("/effort " + EffortSlider.levels[e]) }
        closePicker()
        detailsUntil = 0
        if !commands.isEmpty { onCommands?(commands) }
    }

    /// ULTRA: on = `/effort ultracode`, off = back to `/effort xhigh`. FAST: `/fast on` / `/fast off`.
    /// The details stay open, and the switch lights up once the command went in.
    private func toggleUltra() {
        let on = model.ultraOn(model.detailInfo().0)
        onCommands?([on ? "/effort xhigh" : "/effort ultracode"])
        detailsUntil = CACurrentMediaTime() + 15
    }
    private func toggleFast() {
        let on = model.fastOn(model.detailInfo().0)
        onCommands?([on ? "/fast off" : "/fast on"])
        detailsUntil = CACurrentMediaTime() + 15
    }

    private func detailsHit(_ p: CGPoint) -> String? {
        DetailsRenderer.lastRects.first { $0.value.contains(p) }?.key
    }

    private func pickerHit(_ p: CGPoint) -> String? { pickerHits.first { $0.1.contains(p) }?.0 }

    @objc private func tapped(_ g: NSClickGestureRecognizer) {
        if swallowTap { swallowTap = false; return }   // the finger-up that ended a long press
        let p = g.location(in: self)
        if !compact, showingPicker, let picker {
            let hit = pickerHit(p)
            if let hit { pickerPressed = (hit, CACurrentMediaTime()) }
            switch hit {
            case "back"?: applyAndClose(); return
            case "track"?: chosenEffort = EffortSlider.index(at: p.x, in: bounds)
            case let value? where picker == .model: chosenModel = value
            default: break   // beside the options: stay
            }
            keepPickerOpen()
            return
        }
        if !compact, showingDetails {
            switch detailsHit(p) {
            case "context": detailsUntil = 0; onCommands?(["/compact"]); return
            case "model": openPicker(.model); return
            case "ultra": toggleUltra(); return
            case "fast": toggleFast(); return
            default: break
            }
        }
        if !compact, let onTextTap, p.x > Self.mascotZone { onTextTap() } else { onTap?() }
    }

    @objc private func held(_ g: NSPressGestureRecognizer) {
        guard g.state == .began else { return }
        swallowTap = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in self?.swallowTap = false }
        let p = g.location(in: self)
        if !compact, showingPicker {
            // Hold a model: choose it and go on to its effort. (A slow slide on the slider is not a hold.)
            if picker == .model, let hit = pickerHit(p), hit != "back" {
                chosenModel = hit
                openPicker(.effort)
            }
            return
        }
        if !compact, showingDetails {
            switch detailsHit(p) {
            case "model": openPicker(.effort); return
            case "context": detailsUntil = 0; onCommands?(["/compact"]); return
            default: break
            }
        }
        onLongPress?()
    }

    /// Clawd dresses for the model (crown for Opus, beret for Sonnet, sprout for Haiku, wizard hat for Fable).
    static var outfitsOn: Bool {
        get { UserDefaults.standard.object(forKey: "modelOutfits") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "modelOutfits") }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let c = NSGraphicsContext.current?.cgContext else { return }
        let picking = !compact && showingPicker
        // In the model picker Clawd tries on the outfit of the model you're choosing.
        let shownModel = picking ? (chosenModel ?? model.detailInfo().0?.model) : model.detailInfo().0?.model
        if let id = model.detailInfo().0?.model, !id.isEmpty { ModelCatalog.noteSeen(id) }
        Renderer.outfit = Self.outfitsOn ? Outfit.forModel(shownModel) : .none
        if picking, let picker {
            Renderer.draw(c, bounds: NSRect(x: 0, y: 0, width: 46, height: bounds.height), scene: model.scene(), compact: true)
            let (d, _) = model.detailInfo()
            let pressed = pickerPressed.flatMap { CACurrentMediaTime() - $0.1 < 0.2 ? $0.0 : nil }
            let current = picker == .effort && model.ultraOn(d) ? "ultracode" : picker.current(d)
            pickerHits = PickerRenderer.draw(c, bounds: bounds, picker: picker, current: current, chosen: chosenModel,
                                             pressed: pressed, effortIndex: slidingEffort ?? chosenEffort, sliding: slidingEffort != nil)
        } else if showingDetails {
            if picker != nil { closePicker() }
            Renderer.draw(c, bounds: NSRect(x: 0, y: 0, width: 46, height: bounds.height), scene: model.scene(), compact: true)
            let (d, l) = model.detailInfo()
            DetailsRenderer.draw(c, bounds: bounds, details: d, limits: l, ultra: model.ultraOn(d), fast: model.fastOn(d))
        } else {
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
        trayView.onLongPress = { [weak self] in
            self?.showBar()
            self?.fullView.detailsUntil = CACurrentMediaTime() + 15
        }
        // Full bar: tap Clawd = jump to Claude; tap the words (or hold anywhere) = model / context / usage.
        fullView.onTap = { [weak self] in self?.model.activateFocusApp() }
        fullView.onTextTap = { [weak self] in self?.fullView.toggleDetails() }
        fullView.onLongPress = { [weak self] in self?.fullView.toggleDetails() }
        controlsView.onAnswer = { [weak self] allow in
            guard let self, let a = self.model.currentAsk else { return }
            self.model.answer(a, allow: allow)
        }
        controlsView.onOpenClaude = { [weak self] in self?.model.activateFocusApp() }
        fullView.onCommands = { [weak self] cmds in self?.sendCommands(cmds) }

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
    private func remember(_ command: String) {
        switch command {
        case "/effort ultracode": model.setUltra(true)
        case "/fast on": model.setFast(true)
        case "/fast off": model.setFast(false)
        default: if command.hasPrefix("/effort ") { model.setUltra(false) }
        }
    }

    /// Several commands one after another (model, then effort), each typed once the last one went through.
    func sendCommands(_ commands: [String]) {
        for (i, cmd) in commands.enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(i) * 1.4) { [weak self] in self?.sendCommand(cmd) }
        }
    }

    func sendCommand(_ command: String) {
        guard KeyTyper.trusted else {
            KeyTyper.askForPermission()
            model.show("Allow Touchbar Claude in Accessibility first", for: 6)
            return
        }
        guard model.asks.isEmpty, model.waiting.isEmpty else {
            NSSound.beep()
            model.show("Answer Claude's question first")
            return
        }
        if !ClaudeApps.isClaudeApp(NSWorkspace.shared.frontmostApplication?.bundleIdentifier) { model.activateFocusApp() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self] in
            guard let self else { return }
            guard ClaudeApps.isClaudeApp(NSWorkspace.shared.frontmostApplication?.bundleIdentifier) else {
                NSSound.beep()
                self.model.show("Open your Claude chat first")
                return
            }
            KeyTyper.afterModifiersUp { KeyTyper.type(command, pressReturn: true) }
            self.model.show("Sent \(command)")
            self.remember(command)
        }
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

    func menuWillOpen(_ menu: NSMenu) {
        let s = model.scene()
        statusLine.title = "\(s.title.trimmingCharacters(in: CharacterSet(charactersIn: "."))) — \(s.subtitle)"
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

