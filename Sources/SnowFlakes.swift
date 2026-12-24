import AppKit
import SwiftUI

// 会动的雪。每粒雪是一个小图层，移动交给系统的动画（Core Animation），应用自己不逐帧画。
// 窗口看得见，雪就一直飘；窗口关掉、被完全挡住、屏幕关了，雪就停。
// 鼠标在这个窗口上动、在里面打字时，每秒画 60 次；8 秒没有这些动作，降到每秒 30 次，雪飘的快慢不变。
struct SnowFlakes: NSViewRepresentable {
    let count: Int
    var gusts: Gusts? = nil
    func makeNSView(context: Context) -> SnowFlakesView { SnowFlakesView(count: count, gusts: gusts) }
    func updateNSView(_ v: SnowFlakesView, context: Context) {}
}

final class SnowFlakesView: NSView {
    private struct Flake {
        let layer: CALayer
        let x0, y0, speed, sway, wobble, phase, span: Double
        // 雪的时钟走到 t 时，这粒雪在哪里
        func at(_ t: Double) -> CGPoint {
            CGPoint(x: x0 + sin(t * wobble + phase) * sway,
                    y: (y0 + t * speed).truncatingRemainder(dividingBy: span) - 10)
        }
    }

    // DIAG
    static var log: [String] = []
    static let diag = CommandLine.arguments.contains("--spaces")
    static func note(_ s: String) { if diag { log.append(String(format: "%.3f ", CACurrentMediaTime()) + s) } }
    private var probe: Timer?
    func startProbe() {
        guard Self.diag, probe == nil else { return }
        let t = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            guard let self else { return }
            guard self.running else { return }
            let T = (CACurrentMediaTime() - self.field.beginTime) * Double(self.field.speed) + self.field.timeOffset
            for (i, f) in self.flakes.enumerated() {
                guard let p = f.layer.presentation()?.position else { continue }
                let e = f.at(T)
                if abs(p.y - e.y) > 2.5 && abs(p.y - e.y) < f.span - 5 || abs(p.x - e.x) > 2 {
                    Self.note("粒\(i) 窗宽\(Int(self.bounds.width)) 实际\(String(format: "%.1f,%.1f 应在%.1f,%.1f", p.x, p.y, e.x, e.y)) 动画=\(f.layer.animationKeys() ?? [])")
                }
            }
        }
        RunLoop.main.add(t, forMode: .common)
        probe = t
    }
    // DIAG END
    static let idle = 8.0        // 多少秒没动静，就从每秒 60 次降到 30 次

    private let count: Int
    private let gusts: Gusts?
    private let field = CALayer()     // 所有雪片都放在这一层；调它的速度，雪就整体变慢
    private var flakes: [Flake] = []
    private var built = CGSize.zero
    private var clock = 1.0           // 停着的时候，雪的时钟停在哪一刻
    private var running = false
    private var fps: Float = 60       // 现在每秒画多少次
    private var lastTouch = 0.0
    private var timer: Timer?
    private var tokens: [NSObjectProtocol] = []
    private var keys: Any?

    init(count: Int, gusts: Gusts?) {
        self.count = count
        self.gusts = gusts
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = true
        field.speed = 0
        field.timeOffset = clock
        layer?.addSublayer(field)
        gusts?.onBlow = { [weak self] p in self?.blow(p) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }

    required init?(coder: NSCoder) { fatalError() }

    deinit {
        timer?.invalidate()
        tokens.forEach { NotificationCenter.default.removeObserver($0) }
        if let keys { NSEvent.removeMonitor(keys) }
    }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func mouseMoved(with event: NSEvent) { touch() }
    override func mouseEntered(with event: NSEvent) { touch() }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        tokens.forEach { NotificationCenter.default.removeObserver($0) }
        tokens = []
        if let keys { NSEvent.removeMonitor(keys) }
        keys = nil
        guard let w = window else { stop(); return }
        startProbe()
        tokens.append(NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: w, queue: .main) { [weak self] _ in
            guard let self, let w = self.window else { return }
            Self.note("看得见=\(w.occlusionState.contains(.visible)) 窗宽\(Int(self.bounds.width))")
            if w.occlusionState.contains(.visible) { self.touch() } else { self.stop() }
        })
        keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            if let self, e.window === self.window { self.touch() }
            return e
        }
        touch()
    }

    override func layout() {
        super.layout()
        build()
    }

    // MARK: 飘和停

    // 有动静：每秒画 60 次，重新数 8 秒
    private func touch() {
        lastTouch = CACurrentMediaTime()
        guard let w = window, w.occlusionState.contains(.visible) || !w.isVisible else { return }
        fly(60)
        if timer == nil { wait(Self.idle) }
    }

    // 雪飘着，每秒画 n 次。换次数时，雪片从现在的位置接着飘
    private func fly(_ n: Float) {
        guard !running || fps != n else { return }
        fps = n
        running = true
        setSpeed(1)
        flakes.forEach(animate)
    }

    // 过 s 秒看一眼：这期间又有动静就接着等，没有就降到每秒 30 次
    private func wait(_ s: Double) {
        timer = Timer.scheduledTimer(withTimeInterval: s, repeats: false) { [weak self] _ in
            guard let self else { return }
            let left = Self.idle - (CACurrentMediaTime() - self.lastTouch)
            if left > 0.05 { self.wait(left) } else { self.timer = nil; self.fly(30) }
        }
    }

    // 停住：每粒雪留在现在的位置，动画全部拿掉（不是调成 0 速，这样系统也不用再合成）
    private func stop() {
        timer?.invalidate()
        timer = nil
        guard running else { return }
        setSpeed(0)
        running = false
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for f in flakes {
            f.layer.position = f.at(clock)
            f.layer.removeAllAnimations()
        }
        CATransaction.commit()
    }

    private func setSpeed(_ s: Float) {
        guard field.speed != s else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let now = CACurrentMediaTime()
        clock = (now - field.beginTime) * Double(field.speed) + field.timeOffset
        field.speed = s
        field.beginTime = now
        field.timeOffset = clock
        CATransaction.commit()
    }

    // MARK: 雪片

    // 窗口变大变小时，每跨过 200 点才重新撒一次雪，打字换行时雪不会跳
    private func build() {
        guard bounds.width > 1, bounds.height > 1 else { return }
        let want = CGSize(width: (bounds.width / 200).rounded(.up) * 200, height: (bounds.height / 200).rounded(.up) * 200)
        guard want != built else { return }
        built = want
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        flakes.forEach { $0.layer.removeFromSuperlayer() }
        field.frame = CGRect(origin: .zero, size: want)
        let scale = window?.backingScaleFactor ?? 2
        var s: UInt64 = 0x9E37_79B9_7F4A_7C15
        func rnd() -> Double {
            s = s &* 6364136223846793005 &+ 1442695040888963407
            return Double(s >> 11) / Double(UInt64(1) << 53)
        }
        let n = min(240, Int(Double(count) * Double(want.width * want.height) / Double(bounds.width * bounds.height)))
        flakes = (0..<n).map { _ in
            let x0 = rnd() * want.width, y0 = rnd() * want.height, depth = rnd()
            let wobble = 0.3 + rnd() * 0.5, phase = rnd() * 6.28
            let bokeh = depth > 0.93
            let r = bokeh ? 3.5 + depth * 3 : 0.5 + depth * 1.5
            let l = CALayer()
            l.bounds = CGRect(x: 0, y: 0, width: 2 * r, height: 2 * r)
            l.contentsScale = scale
            l.actions = ["position": NSNull()]   // 改位置时直接到，系统不要自动补一段滑过去的动画
            if bokeh {
                l.contents = Self.soft
                l.opacity = 0.28
            } else {
                l.cornerRadius = r
                l.backgroundColor = NSColor.white.cgColor
                l.opacity = Float(0.3 + depth * 0.6)
            }
            let f = Flake(layer: l, x0: x0, y0: y0, speed: 5 + depth * 20, sway: 3 + depth * 8,
                          wobble: wobble, phase: phase, span: want.height + 20)
            l.position = f.at(clock)
            field.addSublayer(l)
            return f
        }
        CATransaction.commit()
        if running { flakes.forEach(animate) }
    }

    // 落下和左右晃各一个动画，都从雪的时钟 0 刻算起，所以停下再接着飘、换每秒次数时，位置都接得上
    private func animate(_ f: Flake) {
        let rate = CAFrameRateRange(minimum: 30, maximum: fps, preferred: fps)
        // 起点放在它现在该在的位置，切桌面回来时不会先跳到别处
        f.layer.position = f.at((CACurrentMediaTime() - field.beginTime) * Double(field.speed) + field.timeOffset)
        let y = CABasicAnimation(keyPath: "position.y")
        y.fromValue = -10; y.toValue = f.span - 10
        y.duration = f.span / f.speed
        y.timeOffset = f.y0 / f.speed
        let x = CAKeyframeAnimation(keyPath: "position.x")
        x.values = (0...24).map { f.x0 + sin(Double($0) / 24 * 2 * .pi) * f.sway }
        x.calculationMode = .linear
        x.duration = 2 * .pi / f.wobble
        x.timeOffset = f.phase / f.wobble
        for (a, key) in [(y as CAAnimation, "fall"), (x as CAAnimation, "sway")] {
            a.beginTime = 0.0001
            a.repeatCount = .infinity
            a.isRemovedOnCompletion = false
            a.preferredFrameRateRange = rate
            f.layer.add(a, forKey: key)
        }
    }

    // 玻璃上写字：离这里近的雪片先被推开，再慢慢飘回来。p 是窗口里的位置（左上角为原点）
    private func blow(_ p: CGPoint) {
        guard let w = window, running else { return }
        let h = w.contentView?.bounds.height ?? w.frame.height
        let c = convert(NSPoint(x: p.x, y: h - p.y), from: nil)
        for f in flakes {
            let at = f.layer.presentation()?.position ?? f.layer.position
            let dx = at.x - c.x, dy = at.y - c.y
            let d = max(1, (dx * dx + dy * dy).squareRoot())
            let near = exp(-d * d / (2 * 42 * 42))
            guard near > 0.05 else { continue }
            let a = CAKeyframeAnimation(keyPath: "transform.translation")
            a.values = [CGSize.zero, CGSize(width: dx / d * 20 * near, height: dy / d * 14 * near), CGSize.zero].map { NSValue(size: $0) }
            a.keyTimes = [0, 0.1, 1]
            a.timingFunctions = [CAMediaTimingFunction(name: .easeOut), CAMediaTimingFunction(name: .easeInEaseOut)]
            a.duration = 1.4
            a.isAdditive = true
            f.layer.add(a, forKey: nil)
        }
    }

    // 离得近、虚掉的大雪片：中间亮、边上淡到没有
    private static let soft: CGImage? = {
        let n = 32
        guard let g = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                    colors: [NSColor.white.cgColor, NSColor.white.withAlphaComponent(0).cgColor] as CFArray, locations: [0, 1]) else { return nil }
        let m = CGPoint(x: n / 2, y: n / 2)
        g.drawRadialGradient(grad, startCenter: m, startRadius: 0, endCenter: m, endRadius: CGFloat(n / 2), options: [])
        return g.makeImage()
    }()
}

// 光标的闪动也要歇：光标每闪一下，后面整块磨砂都要重算一遍，一直闪就一直占用显卡。
// 8 秒没打字、没点击，光标就停在原位不闪（还能直接接着打）；一打字、一点击又开始闪。
enum CaretRest {
    private static var last = 0.0
    private static var resting = false
    private static var timer: Timer?
    private static var monitor: Any?

    static let idle = 8.0

    static func start() {
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown]) { e in touch(); return e }
        NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main) { _ in touch() }
        // 窗口不再接键盘：它里面停着不闪的光标收起来
        NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: nil, queue: .main) { n in
            guard let w = n.object as? NSWindow else { return }
            DispatchQueue.main.async { if !w.isKeyWindow { each(w) { if $0.displayMode == .visible { $0.displayMode = .hidden } } } }
        }
        touch()
    }

    private static func touch() {
        last = CACurrentMediaTime()
        if resting {
            resting = false
            NSApp.windows.forEach { w in each(w) { if $0.displayMode == .visible { $0.displayMode = .automatic } } }
        }
        if timer == nil { wait(idle) }
    }

    private static func wait(_ s: Double) {
        timer = Timer.scheduledTimer(withTimeInterval: s, repeats: false) { _ in
            let left = idle - (CACurrentMediaTime() - last)
            if left > 0.05 { wait(left); return }
            timer = nil
            resting = true
            NSApp.windows.forEach { w in each(w) { if $0.displayMode == .automatic { $0.displayMode = .visible } } }
        }
    }

    private static func each(_ w: NSWindow, _ f: (NSTextInsertionIndicator) -> Void) {
        func walk(_ v: NSView) {
            if let c = v as? NSTextInsertionIndicator { f(c) }
            v.subviews.forEach(walk)
        }
        if let v = w.contentView { walk(v) }
    }
}
