import Cocoa

/// A tiny runner on the Touch Bar: hold Clawd for 5 seconds and he starts running. Tap to jump over the cacti
/// (hold the tap for a higher jump); it gets faster the longer you last. Tap to play again, hold to quit.
/// All drawn here, in the bar's own pixel style.
final class ClawdRun {
    enum Phase { case off, running, over }

    struct Obstacle { var x: CGFloat; var kind: Int }   // kind: 0 small, 1 tall, 2 pair, 3 tall pair

    private(set) var phase: Phase = .off
    var active: Bool { phase != .off }

    // World, in points of the view (y grows downwards, like the bar's views).
    private let groundY: CGFloat = 28
    private let clawdX: CGFloat = 58
    private let scale: CGFloat = 0.15             // Clawd's 1-unit grid → points (13 pt tall: room to jump in a 30-pt bar)
    private var clawdW: CGFloat { 85 * scale }
    private var clawdH: CGFloat { 86 * scale }

    private var y: CGFloat = 0                    // height above the ground (≥ 0)
    private var vy: CGFloat = 0                   // upwards speed, pt/s
    private var holding = false
    // A held jump peaks at ~14 pt (Clawd's top just inside the bar), a quick tap at ~10 pt; ~0.45 s in the air.
    private let gravity: CGFloat = 700
    private let jumpSpeed: CGFloat = 110
    private let jumpCut: CGFloat = 95              // let go early: a slightly lower jump (a quick tap still clears every cactus)

    private(set) var speed: CGFloat = 0
    private var distance: CGFloat = 0
    private var obstacles: [Obstacle] = []
    private var nextGap: CGFloat = 0
    private var last: Double = 0
    private var started: Double = 0
    private(set) var overAt: Double = 0
    private var runPhase: Double = 0
    private var specks: [CGFloat] = []            // ground pebbles that scroll by
    private var flashUntil: Double = 0
    private var seed: UInt64 = 0x9E3779B97F4A7C15

    var score: Int { Int(distance / 12) }
    /// How far the next cactus is in front of Clawd (for checking the game can be played; nil = none).
    var nextCactus: CGFloat? { obstacles.map { $0.x - (clawdX + clawdW) }.filter { $0 > -20 }.min() }
    var height: CGFloat { y }
    static var best: Int {
        get { UserDefaults.standard.integer(forKey: "clawdRunBest") }
        set { UserDefaults.standard.set(newValue, forKey: "clawdRunBest") }
    }

    // MARK: Control

    func start(width: CGFloat, now: Double = CACurrentMediaTime()) {
        phase = .running
        y = 0; vy = 0; holding = false
        speed = 140
        distance = 0
        obstacles = []
        nextGap = width * 0.55
        last = now; started = now
        seed = UInt64(bitPattern: Int64(now * 1_000_003)) | 1   // a different row of cacti every game
        specks = (0..<14).map { CGFloat($0) * width / 14 + CGFloat(rand(9)) }
    }

    func stop() { phase = .off; obstacles = [] }

    /// Finger down: jump (on the ground), or play again after a crash.
    func press(width: CGFloat, now: Double = CACurrentMediaTime()) {
        switch phase {
        case .running:
            holding = true
            if y <= 0.01 { vy = jumpSpeed }
        case .over:
            if now - overAt > 0.6 { start(width: width, now: now) }   // not the tap that was already on its way
        case .off: break
        }
    }

    /// Finger up: a short tap makes a short hop.
    func release() {
        holding = false
        if vy > jumpCut { vy = jumpCut }
    }

    // MARK: Simulation

    func tick(width: CGFloat, now: Double = CACurrentMediaTime()) {
        guard phase == .running else { return }
        let dt = CGFloat(min(0.05, max(0, now - last)))
        last = now
        // Faster and faster, up to a limit that's still playable on a 30-pt-high bar.
        // Gentler than before (his verdict: "a bit hard"): slower start, slower climb, lower top speed.
        speed = min(360, 140 + CGFloat(now - started) * 4)
        let step = speed * dt
        distance += step
        runPhase += Double(step) / 9

        // Jump: a little floatier while the finger stays down on the way up.
        if y > 0 || vy > 0 {
            let g = holding && vy > 0 ? gravity * 0.62 : gravity
            vy -= g * dt
            y = max(0, y + vy * dt)
            if y == 0 { vy = 0 }
        }

        for i in obstacles.indices { obstacles[i].x -= step }
        obstacles.removeAll { $0.x + 30 < 0 }
        nextGap -= step
        if nextGap <= 0 {
            // Bigger cacti and pairs once it's going; gaps always leave time to land and jump again.
            let kinds = score < 150 ? [0, 0, 1] : score < 400 ? [0, 1, 1, 2] : [0, 1, 2, 2, 3]
            obstacles.append(Obstacle(x: width + 10, kind: kinds[rand(kinds.count)]))
            let airTime = 2 * jumpSpeed / gravity
            nextGap = speed * (airTime + 0.55) + CGFloat(rand(Int(max(40, speed * 0.9))))
        }
        for i in specks.indices {
            specks[i] -= step
            if specks[i] < -4 { specks[i] += width + 8 }
        }
        if score > 0, score % 100 == 0, now > flashUntil + 0.6 { flashUntil = now + 0.5 }

        if obstacles.contains(where: { hit($0) }) {
            phase = .over
            overAt = now
            if score > Self.best { Self.best = score }
        }
    }

    private func cactusRects(_ o: Obstacle) -> [CGRect] {
        func one(_ x: CGFloat, tall: Bool) -> CGRect {
            let h: CGFloat = tall ? 9 : 6.5, w: CGFloat = tall ? 4 : 3.5
            return CGRect(x: x, y: groundY - h, width: w, height: h)
        }
        switch o.kind {
        case 0: return [one(o.x, tall: false)]
        case 1: return [one(o.x, tall: true)]
        case 2: return [one(o.x, tall: false), one(o.x + 6.5, tall: false)]
        default: return [one(o.x, tall: true), one(o.x + 7, tall: false), one(o.x + 12.5, tall: true)]
        }
    }

    /// A forgiving hitbox: the body without its edges, against the cactus trunks.
    private func hit(_ o: Obstacle) -> Bool {
        let body = CGRect(x: clawdX + 2.5, y: groundY - y - clawdH + 2.5, width: clawdW - 5, height: clawdH - 3.5)
        return cactusRects(o).contains { $0.insetBy(dx: 0.9, dy: 0.9).intersects(body) }
    }

    private func rand(_ n: Int) -> Int {
        guard n > 0 else { return 0 }
        seed ^= seed << 13; seed ^= seed >> 7; seed ^= seed << 17
        return Int(seed % UInt64(n))
    }

    // MARK: Drawing

    private static let green = CGColor(srgbRed: 0.42, green: 0.66, blue: 0.40, alpha: 1)
    private static let greenDark = CGColor(srgbRed: 0.30, green: 0.50, blue: 0.29, alpha: 1)
    private static let scoreFont = NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .semibold)
    private static let hintFont = NSFont.systemFont(ofSize: 11, weight: .medium)

    func draw(_ c: CGContext, bounds: CGRect, now: Double = CACurrentMediaTime()) {
        c.saveGState()
        c.clip(to: bounds)

        // Ground: a thin line and pebbles rolling by.
        c.setFillColor(CGColor(gray: 1, alpha: 0.28))
        c.fill(CGRect(x: bounds.minX, y: groundY, width: bounds.width, height: 1))
        c.setFillColor(CGColor(gray: 1, alpha: 0.2))
        for (i, s) in specks.enumerated() {
            c.fill(CGRect(x: bounds.minX + s, y: groundY + 2 + CGFloat(i % 2), width: i % 3 == 0 ? 2 : 1, height: 1))
        }

        // Cacti: a trunk with little arms, in two greens.
        for o in obstacles {
            for r in cactusRects(o) {
                let rr = r.offsetBy(dx: bounds.minX, dy: 0)
                c.setFillColor(Self.green)
                c.fill(rr)
                c.setFillColor(Self.greenDark)
                c.fill(CGRect(x: rr.maxX - 1.2, y: rr.minY + 1, width: 1.2, height: rr.height - 1))
                c.setFillColor(Self.green)
                let armY = rr.minY + rr.height * 0.4
                c.fill(CGRect(x: rr.minX - 1.5, y: armY, width: 1.5, height: 1.2))
                c.fill(CGRect(x: rr.minX - 1.5, y: armY - 2, width: 1.2, height: 2.5))
                c.fill(CGRect(x: rr.maxX, y: armY + 1, width: 1.5, height: 1.2))
                c.fill(CGRect(x: rr.maxX + 0.3, y: armY - 1, width: 1.2, height: 2.5))
            }
        }

        // Clawd: running legs on the ground, tucked in the air, a squint after a crash.
        var p = Pose()
        p.legHipPivot = true
        if phase == .over {
            p.eyes = .happy
            p.blink = 0.35
            p.bodyRot = -6
        } else if y > 0.5 {
            p.legRot = [-22, 18, -22, 18]
            p.eyes = .normal
        } else {
            let s = CGFloat(sin(runPhase))
            p.legRot = [24 * s, -24 * s, 24 * s, -24 * s]
            p.bodyDY = -abs(s) * 3
            p.eyes = .focused
        }
        c.saveGState()
        c.translateBy(x: bounds.minX + clawdX - 11 * scale, y: groundY - y - 86 * scale)
        c.scaleBy(x: scale, y: scale)
        let outfit = Renderer.outfit
        Renderer.outfit = .none
        Renderer.drawMascot(c, p)
        Renderer.outfit = outfit
        c.restoreGState()

        // Score (and the best), top right; it flashes every 100.
        let flashing = now < flashUntil && Int(now * 8) % 2 == 0
        let s = String(format: "%05d", score)
        let label = NSMutableAttributedString(string: "BEST \(String(format: "%05d", max(Self.best, phase == .over ? score : 0)))   ",
                                              attributes: [.font: Self.scoreFont, .foregroundColor: NSColor(white: 1, alpha: 0.4)])
        label.append(NSAttributedString(string: s, attributes: [.font: Self.scoreFont,
            .foregroundColor: NSColor(white: 1, alpha: flashing ? 0.25 : 0.9)]))
        label.draw(at: NSPoint(x: bounds.maxX - label.size().width - 6, y: bounds.minY + 1))

        // Words: how to jump at the start, what to do after a crash.
        var hint: String?
        if phase == .running, now - started < 2.2 { hint = "Tap to jump" }
        if phase == .over { hint = score >= Self.best && score > 0 ? "New best!  Tap to play again · hold to quit" : "Tap to play again · hold to quit" }
        if let hint {
            let a = NSAttributedString(string: hint, attributes: [.font: Self.hintFont, .foregroundColor: NSColor(white: 1, alpha: 0.75)])
            a.draw(at: NSPoint(x: bounds.minX + clawdX + clawdW + 18, y: bounds.minY + 4))
        }
        c.restoreGState()
    }

    // MARK: Pictures

    /// A fixed moment, for the README pictures.
    static func demo(width: CGFloat, score: Int, jump: CGFloat, cacti: [(CGFloat, Int)], over: Bool = false) -> ClawdRun {
        let g = ClawdRun()
        g.start(width: width, now: 100)
        g.started = -100   // no "Tap to jump" hint
        g.distance = CGFloat(score) * 12
        g.y = jump
        g.vy = jump > 0 ? 20 : 0
        g.runPhase = 1.1
        g.obstacles = cacti.map { Obstacle(x: $0.0, kind: $0.1) }
        if over { g.phase = .over; g.overAt = 100 }
        return g
    }
}
