import Cocoa

/// `TouchbarClaude --render <folder>` draws every state of the bar into PNGs (2170 × 60, the size of a
/// Touch Bar screenshot) without using the real Touch Bar. The README pictures come from here.
enum DocRenderer {
    static let size = CGSize(width: 1085, height: 30)

    struct Shot {
        var name: String
        var scene: Scene
        var ask: StatusModel.Ask? = nil
        var hold: CGFloat? = nil
        var track: Music.Track? = Music.Track(app: "Spotify", name: "Midnight Drive", artist: "Lofi Beats", playing: true)
        var bri: Float = 0.62
        var vol: Float = 0.44
        var muted = false
        var details: SessionDetails? = nil
        var limits: Limits? = nil
        var picker: Picker? = nil
        var outfit: Outfit = .opus
        var ultra = false
        var fast = false
        var chats: [ChatItem]? = nil
        var marks: Set<String> = []
        var chosen: String? = nil
        var pips: [Mood] = []
        var focusPip = -1
        var meter: [(String, Double)] = []
        var game: ClawdRun? = nil
    }

    /// `--render-game <folder>`: 5 seconds of the game at 30 frames a second, played by a simple bot (README GIF).
    static func runGameFrames(outDir: String) {
        _ = NSApplication.shared
        try? FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)
        let w: CGFloat = 520, h: CGFloat = 30
        let g = ClawdRun()
        var t = 5000.0
        g.start(width: w, now: t)
        var releaseAt: Double?
        func step() {
            t += 1.0 / 60
            g.tick(width: w, now: t)
            if let r = releaseAt, t >= r { g.release(); releaseAt = nil }
            if let d = g.nextCactus, g.height <= 0.01, d < g.speed * 0.12 + 4, d > -2 { g.press(width: w, now: t); releaseAt = t + 0.2 }
        }
        for _ in 0..<(60 * 9) { step() }   // get going first
        for frame in 0..<150 {
            step(); step()
            let scale: CGFloat = 2
            guard let ctx = CGContext(data: nil, width: Int(w * scale), height: Int(h * scale), bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { continue }
            ctx.setFillColor(CGColor(gray: 0, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: w * scale, height: h * scale))
            ctx.translateBy(x: 0, y: h * scale)
            ctx.scaleBy(x: scale, y: -scale)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
            g.draw(ctx, bounds: CGRect(x: 0, y: 0, width: w, height: h), now: t)
            NSGraphicsContext.restoreGraphicsState()
            if let img = ctx.makeImage(), let png = NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:]) {
                try? png.write(to: URL(fileURLWithPath: outDir).appendingPathComponent(String(format: "g%03d.png", frame)))
            }
        }
        print("Rendered 150 game frames to \(outDir)")
    }

    static func run(outDir: String) {
        _ = NSApplication.shared
        ModelCatalog.useDemo(["claude-haiku-5-5", "claude-sonnet-5-5", "claude-opus-5-5", "claude-fable-5-2"])
        let titleFont = NSFont.systemFont(ofSize: 14, weight: .semibold)
        Renderer.workingTitleWidth = SpinnerVerbs.all
            .map { NSAttributedString(string: $0 + "...", attributes: [.font: titleFont]).size().width }.max() ?? 82
        let statusW = (size.width - 32 - ControlsView.width - 33).rounded()
        func ask(_ summary: String, _ ok: Bool) -> StatusModel.Ask {
            StatusModel.Ask(sid: "demo", id: "demo", t: 0, tool: "Bash", summary: summary, allowable: ok)
        }
        let now = Date().timeIntervalSince1970
        PlanUsage.useDemo(PlanUsage.Snapshot(session: .init(pct: 34, reset: now + 2 * 3600 + 900),
                                             week: .init(pct: 12, reset: now + 4 * 86400 + 6 * 3600),
                                             scoped: [.init(name: "Fable", pct: 99, reset: now + 4 * 86400 + 6 * 3600)], at: Date()))
        let shots: [Shot] = [
            Shot(name: "ready", scene: Scene(mood: .idle, t: 1.2, title: "Ready", subtitle: "Waiting for your prompt"), meter: [("5H", 34)]),
            Shot(name: "working", scene: Scene(mood: .working, t: 2.4, title: "Hustling...", subtitle: "Editing files · 2m 14s"), meter: [("5H", 34)]),
            Shot(name: "usage-meter", scene: Scene(mood: .idle, t: 1.2, title: "Ready", subtitle: "Waiting for your prompt"),
                 outfit: .fable, meter: [("WEEK", 68), ("FABLE", 99)]),
            Shot(name: "working-2", scene: Scene(mood: .working, t: 5.3, title: "Clauding..", subtitle: "Running a command · 4m 2s · 2 sessions")),
            Shot(name: "needs-you", scene: Scene(mood: .waiting, t: 0.6, title: "Needs you", subtitle: "Bash · npm test"),
                 ask: ask("npm test", true)),
            Shot(name: "hold-to-allow", scene: Scene(mood: .waiting, t: 1.1, title: "Needs you", subtitle: "Bash · npm test"),
                 ask: ask("npm test", true), hold: 0.63),
            Shot(name: "open-in-claude", scene: Scene(mood: .waiting, t: 1.6, title: "Needs you",
                 subtitle: "Bash · git add -A && git commit -m \"ship it\" && git push --force"),
                 ask: ask("git add -A && git commit -m \"ship it\" && git push --force", false)),
            Shot(name: "done", scene: Scene(mood: .done, t: 0.7, title: "Done!", subtitle: "Finished in 3m 12s")),
            Shot(name: "done-flag", scene: Scene(mood: .done, t: 4.2, title: "Done!", subtitle: "Finished in 3m 12s")),
            Shot(name: "details", scene: Scene(mood: .idle, t: 0.4, title: "", subtitle: ""),
                 details: SessionDetails(model: "claude-opus-5-5", effort: "high", contextTokens: 184_000, project: "my-app", branch: "main"),
                 limits: Limits(fiveHour: 34, fiveReset: now + 2 * 3600 + 900, week: 12, weekReset: now + 4 * 86400, contextLimit: 1_000_000)),
            Shot(name: "usage", scene: Scene(mood: .idle, t: 0.4, title: "", subtitle: ""),
                 details: SessionDetails(model: "claude-opus-5-5", effort: "high", contextTokens: 184_000, project: "my-app", branch: "main"),
                 limits: Limits(fiveHour: 34, fiveReset: now + 2 * 3600 + 900, week: 12, weekReset: now + 4 * 86400 + 6 * 3600, contextLimit: 1_000_000),
                 picker: .usage),
            Shot(name: "usage-fable", scene: Scene(mood: .idle, t: 0.4, title: "", subtitle: ""),
                 details: SessionDetails(model: "claude-fable-5-2", effort: "high", contextTokens: 612_000, project: "my-app", branch: "main"),
                 limits: Limits(week: 68, weekReset: now + 4 * 86400 + 6 * 3600, contextLimit: 1_000_000),
                 picker: .usage, outfit: .fable),
            Shot(name: "details-ultra", scene: Scene(mood: .idle, t: 0.4, title: "", subtitle: ""),
                 details: SessionDetails(model: "claude-opus-5-5", effort: "xhigh", contextTokens: 84_000, fast: true, project: "my-app", branch: "main"),
                 limits: Limits(fiveHour: nil, fiveReset: nil, week: nil, weekReset: nil, contextLimit: 200_000), ultra: true, fast: true),
            Shot(name: "chats", scene: Scene(mood: .idle, t: 0, title: "", subtitle: ""), chats: [
                ChatItem(id: "a", mood: .working, model: "claude-opus-5-5", title: "Mac setup", shown: true),
                ChatItem(id: "b", mood: .waiting, model: "claude-fable-5-2", title: "Website redesign", shown: false),
                ChatItem(id: "c", mood: .idle, model: "claude-haiku-5-5", title: "Quick fix", shown: false)]),
            Shot(name: "details-sonnet", scene: Scene(mood: .idle, t: 0.4, title: "", subtitle: ""),
                 details: SessionDetails(model: "claude-sonnet-5-5", effort: "high", contextTokens: 41_000, project: "my-app", branch: "main"),
                 limits: Limits(fiveHour: nil, fiveReset: nil, week: nil, weekReset: nil, contextLimit: 200_000), outfit: .sonnet),
            Shot(name: "details-pending", scene: Scene(mood: .idle, t: 0.4, title: "", subtitle: ""),
                 details: SessionDetails(model: "claude-opus-5-5", effort: "xhigh", contextTokens: 84_000, project: "my-app", branch: "main"),
                 limits: Limits(fiveHour: nil, fiveReset: nil, week: nil, weekReset: nil, contextLimit: 200_000), ultra: true, fast: true, marks: ["model"]),
            Shot(name: "model-picker", scene: Scene(mood: .idle, t: 0.4, title: "", subtitle: ""),
                 details: SessionDetails(model: "claude-opus-5-5", effort: "high"), picker: .model),
            Shot(name: "effort-picker", scene: Scene(mood: .idle, t: 0.9, title: "", subtitle: ""),
                 details: SessionDetails(model: "claude-opus-5-5", effort: "high"), picker: .effort),
            Shot(name: "effort-ultracode", scene: Scene(mood: .idle, t: 0.9, title: "", subtitle: ""),
                 details: SessionDetails(model: "claude-opus-5-5", effort: "ultracode"), picker: .effort),
            Shot(name: "effort-fast", scene: Scene(mood: .idle, t: 0.9, title: "", subtitle: ""),
                 details: SessionDetails(model: "claude-opus-5-5", effort: "xhigh"), picker: .effort, fast: true, marks: ["fast"]),
            Shot(name: "effort-sonnet", scene: Scene(mood: .idle, t: 0.9, title: "", subtitle: ""),
                 details: SessionDetails(model: "claude-sonnet-5-5", effort: "high"), picker: .effort, outfit: .sonnet),
            Shot(name: "model-preview", scene: Scene(mood: .idle, t: 0.4, title: "", subtitle: ""),
                 details: SessionDetails(model: "claude-opus-5-5", effort: "high"), picker: .model, outfit: .sonnet, chosen: "sonnet"),
            Shot(name: "sessions", scene: Scene(mood: .working, t: 2.4, title: "Hustling...", subtitle: "Editing files · 2m 14s · my-app",
                 pips: [.working, .waiting, .idle], focusPip: 0)),
            Shot(name: "game", scene: Scene(mood: .idle, t: 0, title: "", subtitle: ""),
                 game: ClawdRun.demo(width: statusW, score: 214, jump: 0, cacti: [(150, 0), (330, 2)])),
            Shot(name: "game-jump", scene: Scene(mood: .idle, t: 0, title: "", subtitle: ""),
                 game: ClawdRun.demo(width: statusW, score: 487, jump: 12, cacti: [(60, 1), (290, 3)])),
            Shot(name: "game-over", scene: Scene(mood: .idle, t: 0, title: "", subtitle: ""),
                 game: ClawdRun.demo(width: statusW, score: 731, jump: 0, cacti: [(68, 2), (380, 1)], over: true)),
            Shot(name: "sent-compact", scene: Scene(mood: .idle, t: 1.6, title: "Ready", subtitle: "Press Return to send /compact")),
            Shot(name: "outfit-opus", scene: Scene(mood: .idle, t: 1.2, title: "Ready", subtitle: "Opus 5.5"), outfit: .opus),
            Shot(name: "outfit-sonnet", scene: Scene(mood: .idle, t: 1.2, title: "Ready", subtitle: "Sonnet 5.5"), outfit: .sonnet),
            Shot(name: "outfit-haiku", scene: Scene(mood: .idle, t: 1.2, title: "Ready", subtitle: "Haiku 5.5"), outfit: .haiku),
            Shot(name: "outfit-fable", scene: Scene(mood: .idle, t: 1.2, title: "Ready", subtitle: "Fable 5.2"), outfit: .fable),
            Shot(name: "paused", scene: Scene(mood: .idle, t: 2.0, title: "Ready", subtitle: "Waiting for your prompt"),
                 track: Music.Track(app: "Spotify", name: "Midnight Drive", artist: "Lofi Beats", playing: false)),
            Shot(name: "no-music", scene: Scene(mood: .idle, t: 2.6, title: "Ready", subtitle: "Waiting for your prompt"), track: nil),
            Shot(name: "screen-off", scene: Scene(mood: .idle, t: 3.1, title: "Ready", subtitle: "Waiting for your prompt"), bri: 0),
            Shot(name: "muted", scene: Scene(mood: .idle, t: 3.6, title: "Ready", subtitle: "Waiting for your prompt"), muted: true),
        ]
        try? FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)
        for s in shots { write(s, statusW: statusW, to: (outDir as NSString).appendingPathComponent(s.name + ".png")) }
        print("Rendered \(shots.count) pictures to \(outDir)")
    }

    /// `--render-frames <folder>`: numbered frames (10 per second) of a short story for the README GIF:
    /// ready → working → Claude asks → you hold Allow → working → done.
    static func runFrames(outDir: String) {
        _ = NSApplication.shared
        ModelCatalog.useDemo(["claude-haiku-5-5", "claude-sonnet-5-5", "claude-opus-5-5", "claude-fable-5-2"])
        let titleFont = NSFont.systemFont(ofSize: 14, weight: .semibold)
        Renderer.workingTitleWidth = SpinnerVerbs.all
            .map { NSAttributedString(string: $0 + "...", attributes: [.font: titleFont]).size().width }.max() ?? 82
        let statusW = (size.width - 32 - ControlsView.width - 33).rounded()
        try? FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)
        let ask = StatusModel.Ask(sid: "demo", id: "demo", t: 0, tool: "Bash", summary: "npm test", allowable: true)
        var frames: [Shot] = []
        func dots(_ t: Double) -> String { String(repeating: ".", count: Int(t * 2.5) % 4) }
        for i in 0..<20 { let t = Double(i) / 10
            frames.append(Shot(name: "", scene: Scene(mood: .idle, t: t, title: "Ready", subtitle: "Waiting for your prompt"))) }
        for i in 0..<32 { let t = Double(i) / 10
            frames.append(Shot(name: "", scene: Scene(mood: .working, t: t, title: (t < 1.6 ? "Hustling" : "Clauding") + dots(t),
                                                         subtitle: "Editing files · \(Int(t) + 41)s"))) }
        for i in 0..<26 { let t = Double(i) / 10
            let hold: CGFloat? = t < 1.4 ? nil : min(1, CGFloat((t - 1.4) / 0.6))
            frames.append(Shot(name: "", scene: Scene(mood: .waiting, t: t, title: "Needs you", subtitle: "Bash · npm test"),
                               ask: ask, hold: hold)) }
        for i in 0..<14 { let t = Double(i) / 10
            frames.append(Shot(name: "", scene: Scene(mood: .working, t: t, title: "Running" + dots(t),
                                                         subtitle: "Running a command · 1m \(Int(t) + 4)s"))) }
        for i in 0..<42 { let t = Double(i) / 10
            frames.append(Shot(name: "", scene: Scene(mood: .done, t: t, title: "Done!", subtitle: "Finished in 1m 12s"))) }
        for i in frames.indices { frames[i].outfit = .opus }
        for (i, f) in frames.enumerated() {
            write(f, statusW: statusW, to: (outDir as NSString).appendingPathComponent(String(format: "%03d.png", i)))
        }
        print("Rendered \(frames.count) frames to \(outDir)")
    }

    private static func write(_ s: Shot, statusW: CGFloat, to path: String) {
        let scale: CGFloat = 2
        let W = Int(size.width * scale), H = Int(size.height * scale)
        guard let ctx = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        ctx.setFillColor(CGColor(gray: 0, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: W, height: H))
        ctx.translateBy(x: 0, y: CGFloat(H))
        ctx.scaleBy(x: scale, y: -scale)   // flipped, in points, like the views
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        Renderer.outfit = s.outfit
        Renderer.usageItems = s.meter

        let close = CloseView(frame: .zero)
        ctx.saveGState(); ctx.translateBy(x: 4, y: 0); close.draw(close.bounds); ctx.restoreGState()

        // While Claude asks, the status gets narrower and the buttons move to the middle (as in the app).
        let asking = s.ask != nil
        let sw = asking ? AppDelegate.askStatusWidth : statusW
        let cw = asking ? statusW + ControlsView.width - AppDelegate.askStatusWidth : ControlsView.width
        ctx.saveGState()
        ctx.translateBy(x: 4 + 32 + 10, y: 0)
        let b = CGRect(x: 0, y: 0, width: sw, height: size.height)
        if let g = s.game {
            g.draw(ctx, bounds: b, now: 1.6)
        } else if let chats = s.chats {
            _ = SessionsRenderer.draw(ctx, bounds: b, items: chats, now: 2.0)
        } else if let p = s.picker {
            Renderer.draw(ctx, bounds: CGRect(x: 0, y: 0, width: 46, height: size.height), scene: s.scene, compact: true)
            let model = s.details?.model ?? ""
            EffortSlider.ultraAllowed = ModelCaps.ultracode(model)
            PickerRenderer.draw(ctx, bounds: b, picker: p, current: p.current(s.details), chosen: s.chosen, pressed: nil,
                                fast: ModelCaps.fast(model) ? s.fast : nil, fastMark: s.marks.contains("fast"),
                                details: s.details, limits: s.limits, now: 1.6)
        } else if let d = s.details {
            Renderer.draw(ctx, bounds: CGRect(x: 0, y: 0, width: 46, height: size.height), scene: s.scene, compact: true)
            DetailsRenderer.draw(ctx, bounds: b, details: d, limits: s.limits, ultra: s.ultra, fast: s.fast,
                                 marks: s.marks, now: 1.6)
        } else {
            Renderer.draw(ctx, bounds: b, scene: s.scene, compact: false)
        }
        ctx.restoreGState()

        Music.demo = s.track
        ControlsView.demo = (s.bri, s.vol, s.muted)
        let cv = ControlsView(frame: .zero)
        cv.barWidth = cw
        cv.setFrameSize(NSSize(width: cw, height: size.height))
        cv.centerOverride = size.width / 2 - (size.width - cw - 4)
        cv.ask = s.ask
        cv.demoHold = s.hold
        ctx.saveGState(); ctx.translateBy(x: size.width - cw - 4, y: 0); cv.draw(cv.bounds); ctx.restoreGState()

        NSGraphicsContext.restoreGraphicsState()
        guard let img = ctx.makeImage(),
              let png = NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:]) else { return }
        try? png.write(to: URL(fileURLWithPath: path))
    }
}
