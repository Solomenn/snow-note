import AppKit
import SwiftUI

// 写字时画面的反应。盖在文字框上面的一层，不接鼠标，不改便签里的字，只画效果：
// snow（雪上写字）：字慢慢显出来，周围溅起几粒细雪；删字时，字淡掉，细雪落回去。
// sky（玻璃上写字）：字像雾气一样从模糊变清楚，旁边的雪片被吹开；删字时，字化成雾散掉。
// 输入法还在打拼音时不出效果，字真正落下来才出。系统打开了"减弱动态效果"时全部不出。
enum TypeStyle { case snow, sky }

enum FX {
    static var force = false          // 录屏测试用：不管系统的"减弱动态效果"
    static var on: Bool { force || !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    static var log: [String] = []     // 录屏测试用：每次写字有没有出效果
    static func note(_ s: @autoclosure () -> String) { if force { log.append(s()) } }
}

// 玻璃上每写一次字，记下位置和时刻；SnowField 画雪片时，把离这里近的雪片往外推一下
final class Gusts {
    struct Gust { let p: CGPoint; let t: Double }
    private(set) var list: [Gust] = []
    static func now() -> Double { Date().timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 100_000) }
    func blow(at p: CGPoint) {
        let t = Self.now()
        list = Array((list.filter { t - $0.t < 1.6 } + [Gust(p: p, t: t)]).suffix(5))
    }

    // (x, y) 处的雪片在 t 时刻被推开多少
    func push(x: Double, y: Double, t: Double) -> (Double, Double) {
        var ox = 0.0, oy = 0.0
        for g in list {
            let a = t - g.t
            guard a > 0, a < 1.6 else { continue }
            let dx = x - Double(g.p.x), dy = y - Double(g.p.y)
            let d = max(1, (dx * dx + dy * dy).squareRoot())
            let near = exp(-d * d / (2 * 42 * 42))
            // 先在 0.14 秒里推开，再慢慢飘回来
            let e = a < 0.14 ? sin(a / 0.14 * .pi / 2) : exp(-(a - 0.14) * 3)
            ox += dx / d * 20 * near * e
            oy += dy / d * 14 * near * e
        }
        return (ox, oy)
    }
}

struct TypeFX: NSViewRepresentable {
    let style: TypeStyle
    let text: String
    var gusts: Gusts? = nil

    func makeNSView(context: Context) -> TypeFXView { TypeFXView(style: style, text: text, gusts: gusts) }
    func updateNSView(_ v: TypeFXView, context: Context) { v.sync(text) }
}

final class TypeFXView: NSView {
    private let style: TypeStyle
    private let gusts: Gusts?
    private var committed: NSString     // 上一次已经落下来的字（不含输入法里还没选定的拼音）
    private weak var textView: NSTextView?
    private var observer: NSObjectProtocol?

    // 正在慢慢显出来的几段字：start 是开始时刻
    private struct Fade { var range: NSRange; let start: Double }
    private var fades: [Fade] = []
    private var timer: Timer?
    private var fadeTime: Double { style == .sky ? 0.32 : 0.24 }

    init(style: TypeStyle, text: String, gusts: Gusts?) {
        self.style = style
        self.gusts = gusts
        committed = text as NSString
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = false
        observer = NotificationCenter.default.addObserver(forName: NSText.didChangeNotification, object: nil, queue: nil) { [weak self] n in
            guard let self, let tv = n.object as? NSTextView else { return }
            let mine = self.isMine(tv)
            FX.note("\(self.style) 收到改字 是我的=\(mine) 窗口=\(self.window != nil) 我=\(self.convert(self.bounds, to: nil)) 框=\((tv.enclosingScrollView ?? tv).convert((tv.enclosingScrollView ?? tv).bounds, to: nil)) 新版排字=\(tv.textLayoutManager != nil)")
            guard mine else { return }
            self.textView = tv
            self.changed(tv)
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    deinit {
        if let o = observer { NotificationCenter.default.removeObserver(o) }
        timer?.invalidate()
    }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    // 这个文字框是不是正好在我下面
    private func isMine(_ tv: NSTextView) -> Bool {
        guard let w = window, tv.window === w else { return false }
        if tv === textView { return true }
        let v: NSView = tv.enclosingScrollView ?? tv
        let r = v.convert(v.bounds, to: nil), mine = convert(bounds, to: nil)
        return mine.contains(NSPoint(x: r.midX, y: r.midY)) && abs(r.width - mine.width) < 30
    }

    // 字被别处改了（换了一张便签、主页上改了字）：跟上，不出效果
    func sync(_ text: String) {
        if let tv = textView, tv.hasMarkedText() { return }
        if !committed.isEqual(to: text) {
            committed = text as NSString
            finishFades()
        }
    }

    private func changed(_ tv: NSTextView) {
        if tv.hasMarkedText() { return }
        let old = committed, new = tv.string as NSString
        committed = new.copy() as! NSString
        if !FX.on { return }

        // 前面相同的、后面相同的都去掉，剩下的就是删掉的和新写的
        var a = 0
        let m = min(old.length, new.length)
        while a < m && old.character(at: a) == new.character(at: a) { a += 1 }
        var z = 0
        while z < m - a && old.character(at: old.length - 1 - z) == new.character(at: new.length - 1 - z) { z += 1 }
        let removed = NSRange(location: a, length: old.length - a - z)
        let added = NSRange(location: a, length: new.length - a - z)
        shiftFades(at: a, removed: removed.length, added: added.length)

        if added.length > 0 {
            guard added.length <= 12 else { return }   // 粘贴一大段：不出效果
            write(tv, added)
        } else if removed.length > 0 && removed.length <= 4 {
            erase(tv, at: a, old.substring(with: removed))
        }
    }

    // MARK: 写

    private func write(_ tv: NSTextView, _ range: NSRange) {
        let s = tv.string as NSString
        var pieces: [(NSRange, String)] = []
        s.enumerateSubstrings(in: range, options: .byComposedCharacterSequences) { sub, r, _, _ in
            if let sub, !sub.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { pieces.append((r, sub)) }
        }
        guard !pieces.isEmpty else { return }
        for (r, sub) in pieces {
            guard let box = rect(tv, r) else { FX.note("量不到「\(sub)」 \(tv.firstRect(forCharacterRange: r, actualRange: nil))"); continue }
            FX.note("写「\(sub)」 位置=\(box)")
            let look = look(tv, r.location)
            if style == .sky {
                ghost(sub, box, look.0, look.1, blur: 5, from: 0.95, scale: 1.3, time: 0.4)
            } else {
                ghost(sub, box, look.0, look.1, blur: 2.5, from: 0.55, scale: 1.06, time: 0.28)
                spray(box, count: max(3, 9 - pieces.count), up: true)
            }
        }
        if style == .sky, let last = pieces.last, let box = rect(tv, last.0), let w = window {
            let p = convert(NSPoint(x: box.midX, y: box.midY), to: nil)
            gusts?.blow(at: CGPoint(x: p.x, y: (w.contentView?.bounds.height ?? w.frame.height) - p.y))
        }
        fades.append(Fade(range: range, start: CACurrentMediaTime()))
        tick()
        if timer == nil {
            let t = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in self?.tick() }
            RunLoop.main.add(t, forMode: .common)
            timer = t
        }
    }

    // MARK: 删

    private func erase(_ tv: NSTextView, at loc: Int, _ gone: String) {
        let s = tv.string as NSString
        guard loc >= s.length || s.character(at: loc) == 10 else { return }   // 只在行尾删时出：后面还有字的话，字会马上补过来叠在一起
        let shown = gone.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !shown.isEmpty, let c = rect(tv, NSRange(location: loc, length: 0)) else { return }
        let (font, color) = look(tv, max(0, loc - 1))
        let w = (shown as NSString).size(withAttributes: [.font: font]).width
        let box = NSRect(x: c.minX, y: c.minY, width: w, height: c.height)
        if style == .sky {
            ghost(shown, box, font, color, blur: 4, from: 0.8, scale: 1.0, to: 1.35, time: 0.4)
        } else {
            ghost(shown, box, font, color, blur: 1.2, from: 0.7, scale: 1.0, time: 0.28)
            spray(box, count: 7, up: false)
        }
    }

    // MARK: 位置和样子

    // 这几个字在我这一层里的位置
    private func rect(_ tv: NSTextView, _ r: NSRange) -> NSRect? {
        guard let w = window else { return nil }
        var actual = NSRange()
        let screen = tv.firstRect(forCharacterRange: r, actualRange: &actual)
        guard screen.height > 0, screen.minX.isFinite, screen.minY.isFinite else { return nil }
        let mine = convert(w.convertFromScreen(screen), from: nil)
        return bounds.insetBy(dx: -4, dy: -4).intersects(mine.insetBy(dx: -1, dy: 0)) ? mine : nil
    }

    private func look(_ tv: NSTextView, _ loc: Int) -> (NSFont, NSColor) {
        var font = tv.font ?? .systemFont(ofSize: 14), color = tv.textColor ?? .white
        if let st = tv.textStorage, loc < st.length {
            if let f = st.attribute(.font, at: loc, effectiveRange: nil) as? NSFont { font = f }
            if let c = st.attribute(.foregroundColor, at: loc, effectiveRange: nil) as? NSColor { color = c }
        }
        return (font, color)
    }

    // MARK: 字慢慢显出来（只改显示用的颜色，不改字本身；结束时全部清掉）

    private func tick() {
        guard let tv = textView else { finishFades(); return }
        let now = CACurrentMediaTime()
        fades.removeAll { now - $0.start >= fadeTime }
        clearTint(tv)
        for f in fades {
            let k = (now - f.start) / fadeTime
            let color = look(tv, f.range.location).1
            tint(tv, f.range, color.withAlphaComponent(color.alphaComponent * CGFloat(k * k * (3 - 2 * k))))
        }
        tv.needsDisplay = true
        if fades.isEmpty { timer?.invalidate(); timer = nil }
    }

    private func finishFades() {
        fades = []
        timer?.invalidate()
        timer = nil
        if let tv = textView { clearTint(tv); tv.needsDisplay = true }
    }

    private func shiftFades(at loc: Int, removed: Int, added: Int) {
        fades = fades.compactMap { f in
            if f.range.location >= loc + removed {
                return Fade(range: NSRange(location: f.range.location - removed + added, length: f.range.length), start: f.start)
            }
            return NSMaxRange(f.range) <= loc ? f : nil
        }
    }

    private func tint(_ tv: NSTextView, _ r: NSRange, _ c: NSColor) {
        guard NSMaxRange(r) <= (tv.string as NSString).length else { return }
        if let tlm = tv.textLayoutManager, let cm = tlm.textContentManager {
            guard let a = cm.location(cm.documentRange.location, offsetBy: r.location),
                  let b = cm.location(a, offsetBy: r.length), let tr = NSTextRange(location: a, end: b) else { return }
            tlm.addRenderingAttribute(.foregroundColor, value: c, for: tr)
        } else if let lm = tv.layoutManager {
            lm.addTemporaryAttribute(.foregroundColor, value: c, forCharacterRange: r)
        }
    }

    private func clearTint(_ tv: NSTextView) {
        if let tlm = tv.textLayoutManager, let cm = tlm.textContentManager {
            tlm.removeRenderingAttribute(.foregroundColor, for: cm.documentRange)
        } else if let lm = tv.layoutManager {
            lm.removeTemporaryAttribute(.foregroundColor, forCharacterRange: NSRange(location: 0, length: (tv.string as NSString).length))
        }
    }

    // MARK: 画

    // 一个字的虚影：模糊的字，边缩放边淡掉
    private func ghost(_ s: String, _ box: NSRect, _ font: NSFont, _ color: NSColor, blur: CGFloat,
                       from: Float, scale: CGFloat, to: CGFloat = 1, time: Double) {
        let pad: CGFloat = 14
        let size = NSSize(width: box.width + pad * 2, height: box.height + pad * 2)
        let img = NSImage(size: size, flipped: false) { _ in
            // 把字画到画面外，只留下它的影子：影子就是一个模糊的字
            let sh = NSShadow()
            sh.shadowColor = color.withAlphaComponent(1)
            sh.shadowBlurRadius = blur
            sh.shadowOffset = NSSize(width: 1000, height: 0)
            (s as NSString).draw(at: NSPoint(x: pad - 1000, y: pad), withAttributes: [.font: font, .foregroundColor: NSColor.black, .shadow: sh])
            return true
        }
        let l = CALayer()
        l.contentsScale = window?.backingScaleFactor ?? 2
        l.contents = img.layerContents(forContentsScale: l.contentsScale)
        l.frame = NSRect(x: box.minX - pad, y: box.minY - pad, width: size.width, height: size.height)
        l.opacity = 0
        layer?.addSublayer(l)
        let o = CABasicAnimation(keyPath: "opacity")
        o.fromValue = from; o.toValue = 0
        let z = CABasicAnimation(keyPath: "transform.scale")
        z.fromValue = scale; z.toValue = to
        run(l, [o, z], time)
    }

    // 细雪：up 是从字的位置溅起来，否则是从上面落回字的位置
    private func spray(_ box: NSRect, count: Int, up: Bool) {
        for _ in 0..<count {
            let r = CGFloat.random(in: 0.8...1.9)
            let l = CALayer()
            l.bounds = CGRect(x: 0, y: 0, width: r * 2, height: r * 2)
            l.cornerRadius = r
            l.backgroundColor = NSColor.white.cgColor
            // 白雪粒落在白雪面上看不见，给它一点冷灰的影子
            l.shadowColor = NSColor(calibratedRed: 0.35, green: 0.40, blue: 0.46, alpha: 1).cgColor
            l.shadowOpacity = 0.75
            l.shadowRadius = 1
            l.shadowOffset = CGSize(width: 0, height: 0.8)
            l.opacity = 0
            let x0 = CGFloat.random(in: box.minX...max(box.minX + 1, box.maxX))
            let low = box.maxY - CGFloat.random(in: 2...6)
            let path = CGMutablePath()
            if up {
                let dx = CGFloat.random(in: -16...16)
                path.move(to: CGPoint(x: x0, y: low))
                path.addQuadCurve(to: CGPoint(x: x0 + dx, y: low + 2),
                                  control: CGPoint(x: x0 + dx * 0.5, y: low - CGFloat.random(in: 22...46)))
            } else {
                path.move(to: CGPoint(x: x0 + CGFloat.random(in: -4...4), y: box.minY - CGFloat.random(in: 2...8)))
                path.addLine(to: CGPoint(x: x0, y: low))
            }
            layer?.addSublayer(l)
            let m = CAKeyframeAnimation(keyPath: "position")
            m.path = path
            m.calculationMode = .paced
            let o = CAKeyframeAnimation(keyPath: "opacity")
            o.values = [0.95, 0.95, 0]
            o.keyTimes = [0, 0.6, 1]
            run(l, [m, o], Double.random(in: 0.3...0.46))
        }
    }

    private func run(_ l: CALayer, _ list: [CAAnimation], _ time: Double) {
        let g = CAAnimationGroup()
        g.animations = list
        g.duration = time
        g.timingFunction = CAMediaTimingFunction(name: .easeOut)
        l.add(g, forKey: "fx")
        DispatchQueue.main.asyncAfter(deadline: .now() + time) { l.removeFromSuperlayer() }
    }
}
