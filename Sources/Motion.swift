import AppKit
import SwiftUI

// 便签出现、收起、删除、拿起时的动作。都是放完就停，停下以后不占 CPU。
// 系统打开了"减弱动态效果"时，这里的动作全部不出。
enum Motion {
    // 主页上便签进出、换位置用的弹簧；减弱动态效果时是 nil（直接变）
    static var spring: Animation? { FX.on ? .spring(response: 0.38, dampingFraction: 0.82) : nil }
    // 主页上一张便签进来、出去：从小一点的样子长出来，边长边显出来；出去时反过来
    static var tile: AnyTransition { FX.on ? .scale(scale: 0.9).combined(with: .opacity) : .opacity }
    // 主页和"最近删除"来回换：主页从左边进出，"最近删除"从右边进出
    static func page(_ x: CGFloat) -> AnyTransition { FX.on ? .offset(x: x).combined(with: .opacity) : .opacity }
}

extension NSWindow {
    // 小便签开出来：从 0.88 倍弹到原来大小，同时显出来
    func popIn() {
        guard FX.on, let v = contentView else { return }
        v.wantsLayer = true
        alphaValue = 0
        fade(to: 1, 0.16)
        guard let l = v.layer else { return }
        let s = CASpringAnimation(keyPath: "transform")
        s.fromValue = l.scaled(0.88)
        s.toValue = CATransform3DIdentity
        s.mass = 1; s.stiffness = 420; s.damping = 25
        s.duration = s.settlingDuration
        l.add(s, forKey: "pop")
    }

    // 小便签关掉：缩小一点、淡掉，再真的关窗口。deleted：是删除，缩得少一点、慢一点，让细雪接上
    func popOut(deleted: Bool) {
        guard FX.on, let l = contentView?.layer else { orderOut(nil); return }
        ignoresMouseEvents = true
        makeFirstResponder(nil)   // 正在关的便签不再收打的字
        let time = deleted ? 0.26 : 0.17
        let s = CABasicAnimation(keyPath: "transform")
        s.toValue = l.scaled(deleted ? 0.97 : 0.9)
        s.duration = time
        s.timingFunction = CAMediaTimingFunction(name: .easeIn)
        s.fillMode = .forwards
        s.isRemovedOnCompletion = false
        l.add(s, forKey: "pop")
        fade(to: 0, time)
        DispatchQueue.main.asyncAfter(deadline: .now() + time + 0.02) { self.orderOut(nil) }
    }

    private func fade(to a: CGFloat, _ time: Double) {
        NSAnimationContext.runAnimationGroup { c in
            c.duration = time
            c.timingFunction = CAMediaTimingFunction(name: a > 0 ? .easeOut : .easeIn)
            animator().alphaValue = a
        }
    }
}

private extension CALayer {
    // 以自己正中间为中心缩放 k 倍
    func scaled(_ k: CGFloat) -> CATransform3D {
        let x = (0.5 - anchorPoint.x) * bounds.width, y = (0.5 - anchorPoint.y) * bounds.height
        return CATransform3DTranslate(CATransform3DScale(CATransform3DMakeTranslation(x, y, 0), k, k, 1), -x, -y, 0)
    }
}

// 细雪：在屏幕上临时盖一块不接鼠标的透明窗口，画完就关掉。
enum SnowDust {
    // 删掉一张便签：r（屏幕坐标）是便签的外框，整块化成细雪，边飘边落下去
    static func fall(from r: NSRect, above level: NSWindow.Level) {
        guard FX.on, r.width > 1, r.height > 1 else { return }
        let side: CGFloat = 40, drop: CGFloat = 110
        let win = canvas(NSRect(x: r.minX - side, y: r.minY - drop, width: r.width + side * 2, height: r.height + drop + 10), level)
        let count = min(150, max(60, Int(r.width * r.height / 260)))
        var longest = 0.0
        for _ in 0..<count {
            let u = CGFloat.random(in: 0...1), v = CGFloat.random(in: 0...1)   // 在便签上的位置：u 从左到右，v 从下到上
            let from = CGPoint(x: side + u * r.width, y: drop + v * r.height)
            let sway = CGFloat.random(in: -22...22)
            let to = CGPoint(x: from.x + sway, y: from.y - CGFloat.random(in: 45...105))
            let path = CGMutablePath()
            path.move(to: from)
            path.addCurve(to: to, control1: CGPoint(x: from.x - sway * 0.5, y: from.y + 4),
                          control2: CGPoint(x: to.x + sway * 0.4, y: (from.y + to.y) / 2))
            // 下面的先散，上面的后散
            longest = max(longest, grain(in: win, path, size: .random(in: 0.5...1.9), wait: Double(v) * 0.16 + .random(in: 0...0.08),
                                         time: .random(in: 0.7...1.15), ease: .easeIn))
        }
        close(win, after: longest)
    }

    // 玻璃落下来停住：雪面（屏幕坐标，从 x0 到 x1，高 y）上扬起一点细雪，马上落回去
    static func puff(x0: CGFloat, x1: CGFloat, y: CGFloat, above level: NSWindow.Level) {
        guard FX.on, x1 > x0 else { return }
        let win = canvas(NSRect(x: x0 - 10, y: y - 10, width: x1 - x0 + 20, height: 60), level)
        var longest = 0.0
        for _ in 0..<26 {
            let x = CGFloat.random(in: 14...(x1 - x0 + 6)), dx = CGFloat.random(in: -12...12)
            let path = CGMutablePath()
            path.move(to: CGPoint(x: x, y: 8))
            path.addQuadCurve(to: CGPoint(x: x + dx, y: 7), control: CGPoint(x: x + dx * 0.5, y: 8 + .random(in: 14...52)))
            longest = max(longest, grain(in: win, path, size: .random(in: 0.45...1.2), wait: .random(in: 0...0.07),
                                         time: .random(in: 0.38...0.62), ease: .easeOut))
        }
        close(win, after: longest)
    }

    private static func canvas(_ frame: NSRect, _ level: NSWindow.Level) -> NSWindow {
        let w = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.isOpaque = false
        w.backgroundColor = .clear
        w.hasShadow = false
        w.ignoresMouseEvents = true
        w.level = NSWindow.Level(rawValue: level.rawValue + 1)
        w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        w.contentView?.wantsLayer = true
        w.orderFrontRegardless()
        return w
    }

    // 一粒雪沿着 path 走一遍。返回它走完的时间
    private static func grain(in w: NSWindow, _ path: CGPath, size r: CGFloat, wait: Double, time: Double,
                              ease: CAMediaTimingFunctionName) -> Double {
        let l = CALayer()
        l.bounds = CGRect(x: 0, y: 0, width: r * 2, height: r * 2)
        l.cornerRadius = r
        l.backgroundColor = NSColor(white: 0.97, alpha: 1).cgColor
        // 底下是白的时候也看得见：带一点冷灰的影子
        l.shadowColor = NSColor(calibratedRed: 0.35, green: 0.40, blue: 0.46, alpha: 1).cgColor
        l.shadowOpacity = 0.45
        l.shadowRadius = 0.8
        l.shadowOffset = .zero
        l.opacity = 0
        w.contentView?.layer?.addSublayer(l)
        let m = CAKeyframeAnimation(keyPath: "position")
        m.path = path
        m.timingFunction = CAMediaTimingFunction(name: ease)
        let o = CAKeyframeAnimation(keyPath: "opacity")
        let top = Double.random(in: 0.55...0.95)
        o.values = [0, top, top * 0.8, 0]
        o.keyTimes = [0, 0.12, 0.55, 1]
        let g = CAAnimationGroup()
        g.animations = [m, o]
        g.duration = time
        g.beginTime = CACurrentMediaTime() + wait
        l.add(g, forKey: "dust")
        return wait + time
    }

    private static func close(_ w: NSWindow, after t: Double) {
        DispatchQueue.main.asyncAfter(deadline: .now() + t + 0.1) { w.orderOut(nil) }
    }
}
