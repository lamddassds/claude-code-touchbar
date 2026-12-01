import Cocoa
import CoreAudio
import AudioToolbox

// Music, brightness and volume on the Touch Bar, in the mascot's quiet pixel style:
// no button plates, just pixel glyphs on black like the status text. Added by LoudFlow (https://loudflow.ai).
// Everything stays on your Mac: no network.
//
//   ♫ Song · Artist   ⏮ ⏯ ⏭      ☀ ▮▮▮▯▯▯▯▯     🔊 ▮▮▯▯▯▯▯▯
//   swipe the song = next / previous, tap it = open the player
//   slide on ☀ / 🔊 = set the level, tap ☀ = screen off (moon; tap again = back), tap 🔊 = mute

// MARK: - Brightness (built-in display, private DisplayServices like the brightness keys)

enum Brightness {
    private static let ds = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_NOW)
    private typealias Get = @convention(c) (UInt32, UnsafeMutablePointer<Float>) -> Int32
    private typealias Set = @convention(c) (UInt32, Float) -> Int32
    private static let getF: Get? = dlsym(ds, "DisplayServicesGetBrightness").map { unsafeBitCast($0, to: Get.self) }
    private static let setF: Set? = dlsym(ds, "DisplayServicesSetBrightness").map { unsafeBitCast($0, to: Set.self) }
    private static let restoreKey = "screenOffRestoreBrightness"
    /// What the brightness keys use: it sets *your* brightness, so macOS keeps it. Set through DisplayServices only,
    /// automatic brightness puts the old level back after ~3 seconds (measured: 0.70 → 1.00 after 4 s).
    private typealias SetUser = @convention(c) (UInt32, Double) -> Void
    private static let setUserF: SetUser? = dlopen("/System/Library/Frameworks/CoreDisplay.framework/CoreDisplay", RTLD_NOW)
        .flatMap { dlsym($0, "CoreDisplay_Display_SetUserBrightness") }.map { unsafeBitCast($0, to: SetUser.self) }

    /// The built-in panel if there is one (the Touch Bar Mac's own screen), else the main display.
    private static var display: UInt32 {
        var ids = [CGDirectDisplayID](repeating: 0, count: 8)
        var n: UInt32 = 0
        if CGGetOnlineDisplayList(8, &ids, &n) == .success {
            for i in 0..<Int(n) where CGDisplayIsBuiltin(ids[i]) != 0 { return ids[i] }
        }
        return CGMainDisplayID()
    }

    static func get() -> Float? {
        var v: Float = 0
        guard let g = getF, g(display, &v) == 0 else { return nil }
        return v
    }

    static func set(_ v: Float) {
        let v = min(1, max(0, v))
        if let setUserF { setUserF(display, Double(v)) } else { _ = setF?(display, v) }
    }

    /// The screen's backlight is off (brightness all the way down). Only then does the sun turn into the moon.
    static func isOff(_ v: Float?) -> Bool { (v ?? 1) <= 0.004 }

    /// Tap on ☀: screen off (moon). Tap on the moon: back to the brightness you had.
    static func toggleScreenOff() {
        let d = UserDefaults.standard
        guard let v = get() else { return }
        if isOff(v) {
            set(d.object(forKey: restoreKey) as? Float ?? 0.5)
            d.removeObject(forKey: restoreKey)
        } else {
            d.set(max(v, 1 / 16), forKey: restoreKey)
            set(0)
        }
    }
}

// MARK: - Volume (default output device, CoreAudio)

enum Volume {
    private static func device() -> AudioDeviceID? {
        var id = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var a = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                           mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &size, &id) == noErr, id != 0 else { return nil }
        return id
    }
    private static var volAddr = AudioObjectPropertyAddress(mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
                                                            mScope: kAudioDevicePropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
    private static var muteAddr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyMute,
                                                             mScope: kAudioDevicePropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)

    static func get() -> Float? {
        guard let d = device() else { return nil }
        var v = Float32(0)
        var size = UInt32(MemoryLayout<Float32>.size)
        guard AudioObjectGetPropertyData(d, &volAddr, 0, nil, &size, &v) == noErr else { return nil }
        return v
    }

    /// Setting a level also turns mute off, like the volume keys.
    static func set(_ v: Float) {
        guard let d = device() else { return }
        var n = Float32(min(1, max(0, v)))
        AudioObjectSetPropertyData(d, &volAddr, 0, nil, UInt32(MemoryLayout<Float32>.size), &n)
        if muted { muted = false }
    }

    static var muted: Bool {
        get {
            guard let d = device() else { return false }
            var m = UInt32(0)
            var size = UInt32(MemoryLayout<UInt32>.size)
            guard AudioObjectGetPropertyData(d, &muteAddr, 0, nil, &size, &m) == noErr else { return false }
            return m != 0
        }
        set {
            guard let d = device() else { return }
            var m = UInt32(newValue ? 1 : 0)
            AudioObjectSetPropertyData(d, &muteAddr, 0, nil, UInt32(MemoryLayout<UInt32>.size), &m)
        }
    }
}

// MARK: - Music (Spotify / Apple Music)

final class Music: NSObject {
    struct Track { var app: String; var name: String; var artist: String; var playing: Bool }
    enum Command { case toggle, next, previous }

    private(set) var track: Track?
    /// For `--render` (README pictures): pretend this song is playing.
    static var demo: Track?
    var current: Track? { Self.demo ?? track }
    private(set) var changedAt = 0.0
    /// Did the system media command reach the player? Remembered, so a dead path is tried only once.
    private var systemPathWorks: Bool? {
        get { UserDefaults.standard.object(forKey: "mediaRemoteWorks") as? Bool }
        set { UserDefaults.standard.set(newValue, forKey: "mediaRemoteWorks") }
    }

    private static let players = [("Spotify", "com.spotify.client"), ("Music", "com.apple.Music")]
    private static let mr = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_NOW)
    private typealias Send = @convention(c) (UInt32, CFDictionary?) -> Bool
    private static let sendF: Send? = dlsym(mr, "MRMediaRemoteSendCommand").map { unsafeBitCast($0, to: Send.self) }

    override init() {
        super.init()
        // Both players announce every play, pause and track change system-wide: no permission needed to listen.
        let dnc = DistributedNotificationCenter.default()
        dnc.addObserver(self, selector: #selector(spotify(_:)), name: .init("com.spotify.client.PlaybackStateChanged"),
                        object: nil, suspensionBehavior: .deliverImmediately)
        dnc.addObserver(self, selector: #selector(appleMusic(_:)), name: .init("com.apple.Music.playerInfo"),
                        object: nil, suspensionBehavior: .deliverImmediately)
    }

    @objc private func spotify(_ n: Notification) { update("Spotify", n.userInfo) }
    @objc private func appleMusic(_ n: Notification) { update("Music", n.userInfo) }

    private func update(_ app: String, _ info: [AnyHashable: Any]?) {
        let state = info?["Player State"] as? String ?? ""
        changedAt = CACurrentMediaTime()
        if state == "Stopped" { track = nil; return }
        track = Track(app: app, name: info?["Name"] as? String ?? "", artist: info?["Artist"] as? String ?? "",
                      playing: state == "Playing")
    }

    /// The player that's open: the one we last heard from, else whichever runs (Spotify first).
    var runningPlayer: String? {
        if let d = Self.demo { return d.app }
        if let t = track {
            if Self.isRunning(t.app) { return t.app }
            track = nil   // the player quit: forget its song, so a fresh start doesn't show an old one
        }
        return Self.players.first { Self.isRunning($0.0) }?.0
    }

    private static func isRunning(_ app: String) -> Bool {
        guard let id = players.first(where: { $0.0 == app })?.1 else { return false }
        return !NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty
    }

    func send(_ cmd: Command) {
        guard let app = runningPlayer else { return }
        if systemPathWorks != false, let send = Self.sendF {
            let before = changedAt
            _ = send(cmd == .toggle ? 2 : cmd == .next ? 4 : 5, nil)
            guard systemPathWorks == nil else { return }
            // First time only: if the player didn't react, macOS blocked it, so use AppleScript from now on.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
                guard let self else { return }
                if self.changedAt != before { self.systemPathWorks = true } else { self.systemPathWorks = false; self.script(app, cmd) }
            }
            return
        }
        script(app, cmd)
    }

    /// Asks once ("Touchbar Claude wants to control Spotify"); runs in its own process so the bar never freezes.
    private func script(_ app: String, _ cmd: Command) {
        let verb = cmd == .toggle ? "playpause" : cmd == .next ? "next track" : "previous track"
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        p.arguments = ["-e", "tell application \"\(app)\" to \(verb)"]
        try? p.run()
    }

    func openPlayer() {
        guard let app = runningPlayer, let id = Self.players.first(where: { $0.0 == app })?.1 else { return }
        NSRunningApplication.runningApplications(withBundleIdentifier: id).first?.activate(options: [.activateAllWindows])
    }
}

// MARK: - Pixel glyphs (one string per row, "#" = pixel)

enum Icons {
    static let play = ["#...", "##..", "###.", "####", "###.", "##..", "#..."]
    static let pause = ["##.##", "##.##", "##.##", "##.##", "##.##", "##.##", "##.##"]
    static let next = ["#...#...#", "##..##..#", "###.###.#", "#########", "###.###.#", "##..##..#", "#...#...#"]
    static let prev = next.map { String($0.reversed()) }
    static let sun = ["...#...", ".#...#.", "..###..", "#.###.#", "..###..", ".#...#.", "...#..."]
    static let moon = ["..###..", ".##....", "##.....", "##.....", "##.....", ".##....", "..###.."]
    static let speaker = ["...#...", "..##...", "####.#.", "####.#.", "####.#.", "..##...", "...#..."]
    static let speakerMuted = ["...#...", "..##...", "####.#.#", "####..#.", "####.#.#", "..##...", "...#..."]
    static let note = ["..#####", "..#...#", "..#...#", "..#...#", "###.###", "###.###"]
    static let bolt = ["...#.", "..##.", ".##..", "#####", "..##.", ".##..", ".#..."]
    static let check = ["......#", ".....##", "#...##.", "##.##..", ".###...", "..#...."]
    static let cross = ["#.....#", ".#...#.", "..#.#..", "...#...", "..#.#..", ".#...#.", "#.....#"]
    static let arrow = ["..####", "....##", "...#.#", "..#..#", ".#....", "#....."]

    /// Draws `rows` centred on `center` in a flipped context, `px` points per pixel.
    static func draw(_ c: CGContext, _ rows: [String], center: CGPoint, px: CGFloat, color: CGColor) {
        let w = CGFloat(rows.map(\.count).max() ?? 0) * px, h = CGFloat(rows.count) * px
        let x0 = (center.x - w / 2).rounded(), y0 = (center.y - h / 2).rounded()
        c.setFillColor(color)
        var rects: [CGRect] = []
        for (r, row) in rows.enumerated() {
            for (i, ch) in row.enumerated() where ch == "#" {
                rects.append(CGRect(x: x0 + CGFloat(i) * px, y: y0 + CGFloat(r) * px, width: px, height: px))
            }
        }
        c.addRects(rects)
        c.fillPath()
    }
}

// MARK: - The controls (right-aligned, so the bar keeps the quiet black space of the original)

final class ControlsView: NSView {
    enum Target { case prev, toggle, next, song, light, sound, deny, allow, open }
    private struct Hit { var target: Target; var rect: CGRect }
    private struct Touch { var target: Target; var startX: CGFloat; var x: CGFloat; var moved: Bool; var startLevel: Float? }

    let music = Music()
    static let width: CGFloat = 520
    /// Current width (wider while Claude asks, so its buttons can sit in the middle of the bar).
    var barWidth: CGFloat = 520 { didSet { if barWidth != oldValue { invalidateIntrinsicContentSize(); needsDisplay = true } } }
    /// The Touch Bar's middle, in this view's coordinates (set from the real layout; --render sets it too).
    var centerOverride: CGFloat?
    var barCenterX: CGFloat {
        if let centerOverride { return centerOverride }
        let barW = PrivateTouchBar.screenWidth() ?? 1085
        return barW / 2 - convert(NSPoint.zero, to: nil).x
    }
    /// How many permission requests are open (shows \"1 of 2\").
    var askCount = 1
    private var hintUntil: Double = 0
    private static let buttonFont = NSFont.systemFont(ofSize: 13, weight: .semibold)
    /// While Claude needs you, the controls step back so "Needs you" is what you see.
    var dimmed = false
    /// For `--render`: fixed levels instead of the real ones, and how far a hold on Allow has filled.
    static var demo: (bri: Float?, vol: Float?, muted: Bool)?
    var demoHold: CGFloat?
    /// A Claude Code permission request: the controls make way for Deny / Hold to Allow.
    var ask: StatusModel.Ask? { didSet { if ask?.id != oldValue?.id { cancelHold() } } }
    var onAnswer: ((Bool) -> Void)?
    var onOpenClaude: (() -> Void)?
    private var holdStart: Double?
    private var holdWork: DispatchWorkItem?
    private static let holdTime = 0.6   // a stray brush of the bar can never approve anything

    private var hits: [Hit] = []
    private var touch: Touch?
    private var flash: (Target, Double)?
    private var cache: (at: Double, bri: Float?, vol: Float?, muted: Bool, night: Bool) = (0, nil, nil, false, false)

    private static let songFont = NSFont.systemFont(ofSize: 12, weight: .medium)
    private static let artistFont = NSFont.systemFont(ofSize: 12, weight: .regular)
    private static let numberFont = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold)
    static let clay = CGColor(srgbRed: 0xD9 / 255, green: 0x77 / 255, blue: 0x57 / 255, alpha: 1)
    private static let glyph = CGColor(gray: 1, alpha: 0.72)
    private static let stepPoints: CGFloat = 7     // finger travel per 1/16 level step
    private static let swipePoints: CGFloat = 26   // finger travel that counts as a swipe on the song

    override init(frame: NSRect) {
        super.init(frame: NSRect(x: 0, y: 0, width: Self.width, height: 30))
        allowedTouchTypes = [.direct]
        wantsLayer = true
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override var intrinsicContentSize: NSSize { NSSize(width: barWidth, height: 30) }

    /// Redraw every frame only while something moves; otherwise a few times a second catches changes from the keys.
    var isAnimating: Bool {
        touch != nil || holdStart != nil || hintUntil > CACurrentMediaTime() || music.current?.playing == true || (flash.map { CACurrentMediaTime() - $0.1 < 0.3 } ?? false)
    }

    private func startHold() {
        holdStart = CACurrentMediaTime()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.holdStart != nil, self.touch?.target == .allow else { return }
            self.holdStart = nil
            self.touch = nil
            self.flash = (.allow, CACurrentMediaTime())
            self.onAnswer?(true)
            self.needsDisplay = true
        }
        holdWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.holdTime, execute: work)
    }

    private func cancelHold() {
        holdWork?.cancel()
        holdWork = nil
        holdStart = nil
    }

    // MARK: Touch

    private func level(_ t: Target) -> Float? { t == .light ? Brightness.get() : t == .sound ? Volume.get() : nil }

    override func touchesBegan(with event: NSEvent) {
        guard let t = event.touches(matching: .began, in: self).first else { return }
        let p = t.location(in: self)
        guard let h = hits.first(where: { $0.rect.insetBy(dx: -3, dy: -6).contains(p) }) else { return }
        touch = Touch(target: h.target, startX: p.x, x: p.x, moved: false, startLevel: level(h.target))
        if h.target == .allow { startHold() }
        needsDisplay = true
    }

    override func touchesMoved(with event: NSEvent) {
        guard var tc = touch, let t = event.touches(matching: .moved, in: self).first else { return }
        tc.x = t.location(in: self).x
        let dx = tc.x - tc.startX
        if abs(dx) > 5 { tc.moved = true }
        if tc.moved, let start = tc.startLevel, tc.target == .light || tc.target == .sound {
            // Relative, like a trackpad: no jump where the finger lands, one step every few points.
            let steps = (dx / Self.stepPoints).rounded()
            let v = min(1, max(0, ((start * 16).rounded() + Float(steps)) / 16))
            if tc.target == .light { Brightness.set(v) } else { Volume.set(v) }
            cache.at = 0
        }
        touch = tc
        needsDisplay = true
    }

    override func touchesEnded(with event: NSEvent) {
        guard let tc = touch else { return }
        let end = event.touches(matching: .ended, in: self).first?.location(in: self) ?? CGPoint(x: tc.x, y: 15)
        let dx = end.x - tc.startX
        let inside = hits.first { $0.target == tc.target }.map { $0.rect.insetBy(dx: -6, dy: -8).contains(end) } ?? false
        switch tc.target {
        case .light where !tc.moved: Brightness.toggleScreenOff()
        case .sound where !tc.moved: Volume.muted.toggle()
        case .song:
            if dx <= -Self.swipePoints { music.send(.next) }
            else if dx >= Self.swipePoints { music.send(.previous) }
            else if !tc.moved { music.openPlayer() }
        case .prev where inside: music.send(.previous)
        case .toggle where inside: music.send(.toggle)
        case .next where inside: music.send(.next)
        case .deny where inside: onAnswer?(false)
        case .open where inside: onOpenClaude?()
        case .allow where holdStart != nil:   // let go too early: show how it works instead of allowing
            hintUntil = CACurrentMediaTime() + 1.6
        default: break   // .allow only fires after the hold, never on a quick tap
        }
        cancelHold()
        flash = (tc.target, CACurrentMediaTime())
        touch = nil
        cache.at = 0
        needsDisplay = true
    }

    override func touchesCancelled(with event: NSEvent) { cancelHold(); touch = nil; needsDisplay = true }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        guard let c = NSGraphicsContext.current?.cgContext else { return }
        let now = CACurrentMediaTime()
        if let d = Self.demo { cache = (now, d.bri, d.vol, d.muted, Brightness.isOff(d.bri)) }
        else if now - cache.at > 0.5 { let b = Brightness.get(); cache = (now, b, Volume.get(), Volume.muted, Brightness.isOff(b)) }
        hits.removeAll()
        if let ask { drawPermission(c, ask, now: now); return }
        c.saveGState()
        if dimmed && touch == nil { c.setAlpha(0.3) }
        defer { c.restoreGState() }

        // Laid out from the right edge, so the empty black space sits between Claude and the controls.
        var x = bounds.maxX - 2
        x = chip(c, .sound, right: x, icon: cache.muted ? Icons.speakerMuted : Icons.speaker,
                 level: cache.vol, off: cache.muted, accent: false)
        x -= 14
        x = chip(c, .light, right: x, icon: cache.night ? Icons.moon : Icons.sun,
                 level: cache.bri, off: false, accent: cache.night)

        // Music only while a player is open; otherwise the bar stays as calm as the plain status.
        guard let player = music.runningPlayer else { return }
        x -= 20
        let playing = music.current?.playing == true
        x = glyph(c, .next, Icons.next, right: x, w: 26, px: 1.5, color: Self.glyph)
        x = glyph(c, .toggle, playing ? Icons.pause : Icons.play, right: x - 2, w: 28, px: 2, color: Self.clay)
        x = glyph(c, .prev, Icons.prev, right: x - 2, w: 26, px: 1.5, color: Self.glyph)
        x -= 8
        song(c, right: x, player: player, playing: playing, now: now)
    }

    /// Big buttons in the middle of the Touch Bar, where macOS puts its own (Allow / Don't Allow), in
    /// Claude's colours: [ ✗ Deny ] grey, [ ✓ Allow ] orange (hold: it fills, then allows).
    /// Brightness and volume stay on the right; the music steps away until you've answered.
    private func drawPermission(_ c: CGContext, _ a: StatusModel.Ask, now: Double) {
        var right = bounds.maxX - 2
        right = chip(c, .sound, right: right, icon: cache.muted ? Icons.speakerMuted : Icons.speaker,
                     level: cache.vol, off: cache.muted, accent: false)
        right -= 14
        right = chip(c, .light, right: right, icon: cache.night ? Icons.moon : Icons.sun,
                     level: cache.bri, off: false, accent: cache.night)

        // Centred on the whole Touch Bar, never under the brightness / volume chips.
        let denyW: CGFloat = 150, mainW: CGFloat = 176, gap: CGFloat = 10
        let total = denyW + gap + mainW
        let x0 = max(4, min(barCenterX - total / 2, right - 24 - total))
        let deny = CGRect(x: x0, y: 1, width: denyW, height: bounds.height - 2)
        let main = CGRect(x: deny.maxX + gap, y: 1, width: mainW, height: bounds.height - 2)

        plate(c, deny, CGColor(gray: 1, alpha: lit(.deny) ? 0.36 : 0.2))
        buttonLabel(c, "Deny", glyph: Icons.cross, in: deny)
        hits.append(Hit(target: .deny, rect: deny.insetBy(dx: 0, dy: -1)))

        if a.allowable {
            // Claude orange; while you hold, a lighter band fills it from the left, then it allows.
            // A quick tap only shows how it works.
            plate(c, main, Self.clay)
            let p = demoHold ?? holdStart.map { CGFloat(min(1, (now - $0) / Self.holdTime)) } ?? 0
            if p > 0 {
                c.saveGState()
                c.addPath(CGPath(roundedRect: main, cornerWidth: 7, cornerHeight: 7, transform: nil))
                c.clip()
                c.setFillColor(CGColor(gray: 1, alpha: 0.3))
                c.fill(CGRect(x: main.minX, y: main.minY, width: main.width * p, height: main.height))
                c.restoreGState()
            }
            let hinting = hintUntil > now && holdStart == nil
            buttonLabel(c, hinting ? "Hold to allow" : "Allow", glyph: Icons.check, in: main)
            hits.append(Hit(target: .allow, rect: main.insetBy(dx: 0, dy: -1)))
        } else {
            plate(c, main, CGColor(gray: 1, alpha: lit(.open) ? 0.36 : 0.2))
            buttonLabel(c, "Open in Claude", glyph: Icons.arrow, in: main)
            hits.append(Hit(target: .open, rect: main.insetBy(dx: 0, dy: -1)))
        }

        // Several chats asking: say which one of how many this is.
        if askCount > 1 {
            let n = NSAttributedString(string: "1 of \(askCount)", attributes: [
                .font: NSFont.systemFont(ofSize: 9, weight: .semibold), .foregroundColor: NSColor(white: 1, alpha: 0.5)])
            let ns = n.size()
            if deny.minX - 10 - ns.width > 0 { n.draw(at: NSPoint(x: deny.minX - 10 - ns.width, y: (bounds.height - ns.height) / 2)) }
        }
    }

    private func plate(_ c: CGContext, _ r: CGRect, _ col: CGColor) {
        c.setFillColor(col)
        c.addPath(CGPath(roundedRect: r, cornerWidth: 7, cornerHeight: 7, transform: nil))
        c.fillPath()
    }

    /// A pixel glyph and a word, centred together in the button.
    private func buttonLabel(_ c: CGContext, _ text: String, glyph: [String], in r: CGRect) {
        let word = NSAttributedString(string: text, attributes: [.font: Self.buttonFont, .foregroundColor: NSColor.white])
        let ws = word.size()
        let total = 14 + 8 + ws.width
        let x = r.midX - total / 2
        Icons.draw(c, glyph, center: CGPoint(x: x + 7, y: r.midY), px: 2, color: CGColor(gray: 1, alpha: 1))
        word.draw(at: NSPoint(x: x + 14 + 8, y: r.midY - ws.height / 2))
    }

    /// Glyph + word (+ optional 8-segment hold meter), right-aligned at `right`. Returns its left edge.
    private func action(_ c: CGContext, _ t: Target, glyph: [String], glyphColor: CGColor, text: String,
                        right: CGFloat, progress: CGFloat?, fill: CGColor?) -> CGFloat {
        let word = NSAttributedString(string: text, attributes: [.font: Self.songFont, .foregroundColor: NSColor(white: 1, alpha: 0.9)])
        let ws = word.size()
        let segW: CGFloat = 3, gap: CGFloat = 1.5, segs = 8
        let meterW = progress == nil ? 0 : CGFloat(segs) * segW + CGFloat(segs - 1) * gap + 8
        let w = 8 + 14 + 7 + ceil(ws.width) + meterW + 10
        let r = CGRect(x: right - w, y: 2, width: w, height: bounds.height - 4)
        if lit(t) { highlight(c, r) }
        Icons.draw(c, glyph, center: CGPoint(x: r.minX + 8 + 7, y: r.midY), px: 2, color: glyphColor)
        word.draw(at: NSPoint(x: r.minX + 8 + 14 + 7, y: r.midY - ws.height / 2))
        if let progress, let fill {
            let filled = Int((progress * CGFloat(segs)).rounded(.down))
            let bx = r.minX + 8 + 14 + 7 + ceil(ws.width) + 8, by = r.midY - 4
            for i in 0..<segs {
                c.setFillColor(i < filled ? fill : CGColor(gray: 1, alpha: 0.16))
                c.fill(CGRect(x: bx + CGFloat(i) * (segW + gap), y: by, width: segW, height: 8))
            }
        }
        hits.append(Hit(target: t, rect: CGRect(x: r.minX, y: 0, width: r.width, height: bounds.height)))
        return r.minX
    }

    private func lit(_ t: Target) -> Bool {
        if touch?.target == t { return true }
        if let f = flash, f.0 == t, CACurrentMediaTime() - f.1 < 0.18 { return true }
        return false
    }

    private func highlight(_ c: CGContext, _ r: CGRect) {
        c.setFillColor(CGColor(gray: 1, alpha: 0.16))
        c.addPath(CGPath(roundedRect: r, cornerWidth: 6, cornerHeight: 6, transform: nil))
        c.fillPath()
    }

    /// A pixel glyph with no plate; it lights up only under the finger.
    private func glyph(_ c: CGContext, _ t: Target, _ icon: [String], right: CGFloat, w: CGFloat, px: CGFloat, color: CGColor) -> CGFloat {
        let r = CGRect(x: right - w, y: 2, width: w, height: bounds.height - 4)
        if lit(t) { highlight(c, r) }
        Icons.draw(c, icon, center: CGPoint(x: r.midX, y: r.midY), px: px, color: color)
        hits.append(Hit(target: t, rect: CGRect(x: r.minX, y: 0, width: r.width, height: bounds.height)))
        return r.minX
    }

    /// Glyph + 8 pixel segments. Under the finger the glyph turns into the percentage.
    private func chip(_ c: CGContext, _ t: Target, right: CGFloat, icon: [String], level: Float?, off: Bool, accent: Bool) -> CGFloat {
        let segW: CGFloat = 3, gap: CGFloat = 1.5, segs = 8
        let barW = CGFloat(segs) * segW + CGFloat(segs - 1) * gap
        let w: CGFloat = 6 + 16 + 6 + barW + 6
        let r = CGRect(x: right - w, y: 2, width: w, height: bounds.height - 4)
        let touching = touch?.target == t
        if lit(t) { highlight(c, r) }
        let tint = accent ? Self.clay : Self.glyph
        let iconCenter = CGPoint(x: r.minX + 6 + 8, y: r.midY)
        if touching, let level, !off {
            let s = NSAttributedString(string: "\(Int((level * 100).rounded()))", attributes: [
                .font: Self.numberFont, .foregroundColor: NSColor.white])
            let sz = s.size()
            s.draw(at: NSPoint(x: iconCenter.x - sz.width / 2, y: r.midY - sz.height / 2))
        } else {
            Icons.draw(c, icon, center: iconCenter, px: 2, color: tint)
        }
        let filled = level.map { $0 <= 0 ? 0 : max(1, Int(($0 * Float(segs)).rounded())) } ?? 0
        let bx = r.minX + 6 + 16 + 6, by = r.midY - 4
        for i in 0..<segs {
            let on = i < filled
            let col: CGColor = !on ? CGColor(gray: 1, alpha: 0.16)
                : off ? CGColor(gray: 1, alpha: 0.3)
                : accent ? Self.clay
                : CGColor(gray: 1, alpha: touching ? 1 : 0.8)
            c.setFillColor(col)
            c.fill(CGRect(x: bx + CGFloat(i) * (segW + gap), y: by, width: segW, height: 8))
        }
        hits.append(Hit(target: t, rect: CGRect(x: r.minX, y: 0, width: r.width, height: bounds.height)))
        return r.minX
    }

    /// ♫ Song · Artist, right-aligned before the buttons; the note bobs while it plays.
    private func song(_ c: CGContext, right: CGFloat, player: String, playing: Bool, now: Double) {
        let t = music.current
        let name = (t?.name.isEmpty == false ? t!.name : player)
        let artist = t?.artist ?? ""
        let s = NSMutableAttributedString(string: name, attributes: [
            .font: Self.songFont, .foregroundColor: NSColor(white: 1, alpha: playing ? 0.92 : 0.6)])
        if !artist.isEmpty {
            s.append(NSAttributedString(string: "  ·  " + artist, attributes: [
                .font: Self.artistFont, .foregroundColor: NSColor(white: 1, alpha: 0.45)]))
        }
        let para = NSMutableParagraphStyle()
        para.lineBreakMode = .byTruncatingTail
        s.addAttribute(.paragraphStyle, value: para, range: NSRange(location: 0, length: s.length))
        let maxW: CGFloat = 196
        let tw = min(maxW, ceil(s.size().width))
        let textX = right - tw
        // A swipe drags the text a little, so it feels like flicking to the next song.
        var shift: CGFloat = 0
        if let tc = touch, tc.target == .song { shift = max(-18, min(18, (tc.x - tc.startX) * 0.5)) }
        let sh = s.size().height
        s.draw(with: NSRect(x: textX + shift, y: (bounds.height - sh) / 2, width: tw, height: sh),
               options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        let bob: CGFloat = playing ? (sin(now * 5.2) > 0 ? -1.5 : 0) : 0
        let noteX = textX - 12
        Icons.draw(c, Icons.note, center: CGPoint(x: noteX + shift, y: bounds.height / 2 + bob), px: 2,
                   color: playing ? Self.clay : CGColor(gray: 1, alpha: 0.35))
        hits.append(Hit(target: .song, rect: CGRect(x: noteX - 10, y: 0, width: right - noteX + 10, height: bounds.height)))
    }
}

// MARK: - The ✕ on the left, like the system one: folds the bar away (Clawd stays in the Control Strip)

final class CloseView: NSView {
    var onTap: (() -> Void)?
    private var down = false

    override init(frame: NSRect) {
        super.init(frame: NSRect(x: 0, y: 0, width: 32, height: 30))
        allowedTouchTypes = [.direct]
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override var intrinsicContentSize: NSSize { NSSize(width: 32, height: 30) }

    override func touchesBegan(with event: NSEvent) { down = true; needsDisplay = true }
    override func touchesCancelled(with event: NSEvent) { down = false; needsDisplay = true }
    override func touchesEnded(with event: NSEvent) {
        down = false
        needsDisplay = true
        onTap?()
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let c = NSGraphicsContext.current?.cgContext else { return }
        let d: CGFloat = 22
        let r = CGRect(x: bounds.midX - d / 2, y: bounds.midY - d / 2, width: d, height: d)
        c.setFillColor(CGColor(gray: down ? 0.85 : 0.68, alpha: 1))
        c.fillEllipse(in: r)
        c.setStrokeColor(CGColor(gray: 0.12, alpha: 1))
        c.setLineWidth(1.8)
        c.setLineCap(.round)
        let a: CGFloat = 4.2
        c.move(to: CGPoint(x: r.midX - a, y: r.midY - a)); c.addLine(to: CGPoint(x: r.midX + a, y: r.midY + a))
        c.move(to: CGPoint(x: r.midX + a, y: r.midY - a)); c.addLine(to: CGPoint(x: r.midX - a, y: r.midY + a))
        c.strokePath()
    }
}
