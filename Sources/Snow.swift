import AppKit
import SwiftUI

// 飘雪：远处的雪点小、慢、淡；近处的大、快、亮；最近的几颗是虚化的大光斑。
// time 不为 nil 时画固定的一帧（截图用）；paused 时不再动。
struct SnowField: View {
    var count: Int = 40
    var time: Double? = nil
    var paused: Bool = false
    var gusts: Gusts? = nil   // 玻璃上写字时吹开雪片；不用就是 nil

    var body: some View {
        if let time {
            canvas(time, .zero)
        } else {
            TimelineView(.animation(minimumInterval: 1.0 / 60, paused: paused)) { ctx in
                GeometryReader { geo in
                    canvas(ctx.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 100_000), geo.frame(in: .global).origin)
                }
            }
        }
    }

    // origin：这片雪的左上角在窗口里的位置（吹开雪片的位置是按窗口记的）
    private func canvas(_ t: Double, _ origin: CGPoint) -> some View {
        Canvas { g, size in
            var s: UInt64 = 0x9E37_79B9_7F4A_7C15
            func rnd() -> Double {
                s = s &* 6364136223846793005 &+ 1442695040888963407
                return Double(s >> 11) / Double(UInt64(1) << 53)
            }
            for _ in 0..<count {
                let x0 = rnd() * size.width
                let y0 = rnd() * size.height
                let depth = rnd()
                let wobble = 0.3 + rnd() * 0.5
                let phase = rnd() * 6.28
                let bokeh = depth > 0.93
                let r = bokeh ? 3.5 + depth * 3 : 0.5 + depth * 1.5
                let speed = 5 + depth * 20
                let span = size.height + 20
                var y = (y0 + t * speed).truncatingRemainder(dividingBy: span) - 10
                var x = x0 + sin(t * wobble + phase) * (3 + depth * 8)
                if let gusts, !gusts.list.isEmpty {
                    let o = gusts.push(x: x + Double(origin.x), y: y + Double(origin.y), t: t)
                    x += o.0; y += o.1
                }
                let rect = CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r)
                if bokeh {
                    g.fill(Path(ellipseIn: rect),
                           with: .radialGradient(Gradient(colors: [.white.opacity(0.28), .white.opacity(0)]),
                                                 center: CGPoint(x: x, y: y), startRadius: 0, endRadius: r))
                } else {
                    g.fill(Path(ellipseIn: rect), with: .color(.white.opacity(0.3 + depth * 0.6)))
                }
            }
        }
        .allowsHitTesting(false)
    }
}

// 胶片颗粒：一张 128×128 的随机灰点图，平铺在上面。
enum Grain {
    static let image: NSImage = {
        let n = 128
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: n, pixelsHigh: n, bitsPerSample: 8,
                                   samplesPerPixel: 2, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceWhite, bytesPerRow: 0, bitsPerPixel: 0)!
        var s: UInt32 = 12345
        let p = rep.bitmapData!
        for i in 0..<(n * n) {
            s = s &* 1664525 &+ 1013904223
            p[i * 2] = UInt8(128 + Int(s >> 24) % 61 - 30)
            p[i * 2 + 1] = 255
        }
        let img = NSImage(size: NSSize(width: n, height: n))
        img.addRepresentation(rep)
        return img
    }()
}

struct GrainOverlay: View {
    var opacity: Double
    var body: some View {
        Image(nsImage: Grain.image)
            .resizable(resizingMode: .tile)
            .opacity(opacity)
            .allowsHitTesting(false)
    }
}

// 积雪的轮廓：顶边微微鼓起几个包，像栏杆上的雪。
struct SnowLedgeShape: Shape {
    var seed: Double = 1
    var bump: CGFloat = 5
    func path(in r: CGRect) -> Path {
        var p = Path()
        let n = 6
        let w = r.width / CGFloat(n)
        func top(_ i: Int) -> CGFloat {
            r.minY + bump * (0.35 + 0.45 * CGFloat(sin(Double(i) * 1.9 + seed)))
        }
        p.move(to: CGPoint(x: r.minX, y: top(0)))
        for i in 1...n {
            let x = r.minX + w * CGFloat(i)
            let cy = r.minY + bump * (0.05 + 0.2 * CGFloat(cos(Double(i) * 2.3 + seed)))
            p.addQuadCurve(to: CGPoint(x: x, y: top(i)), control: CGPoint(x: x - w / 2, y: cy))
        }
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
        p.addLine(to: CGPoint(x: r.minX, y: r.maxY))
        p.closeSubpath()
        return p
    }
}

// 一道积雪，照桌面底部那道真雪的样子画：
// 底色上亮下暗；顶边柔、略虚；顶边下面一条更亮的受光带；表面撒满细雪粒和零星亮点。
struct SnowLedge: View {
    var seed: Double = 1
    var body: some View {
        let shape = SnowLedgeShape(seed: seed, bump: 3.5)
        ZStack {
            shape.fill(LinearGradient(stops: [
                .init(color: Color(hex: 0xEDECE8), location: 0),
                .init(color: Color(hex: 0xE2E1DC), location: 0.35),
                .init(color: Color(hex: 0xCFD0CA), location: 1),
            ], startPoint: .top, endPoint: .bottom))
            SnowSpeckles(seed: UInt64(seed * 1000) &+ 17)
                .clipShape(shape)
            shape.stroke(Color.white.opacity(0.9), lineWidth: 3)
                .blur(radius: 2)
                .clipShape(shape)
        }
        .compositingGroup()
        .blur(radius: 0.35)
        .overlay(
            shape.stroke(Color(hex: 0xEDECE8).opacity(0.6), lineWidth: 1.2)
                .blur(radius: 1.2)
        )
    }
}

// 雪面上的颗粒：大量很小的白点和灰点，外加几颗稍亮的雪粒。位置由 seed 决定，每次画都一样。
struct SnowSpeckles: View {
    let seed: UInt64
    var body: some View {
        Canvas { g, size in
            var s = seed | 1
            func rnd() -> CGFloat {
                s = s &* 6364136223846793005 &+ 1442695040888963407
                return CGFloat(Double(s >> 11) / Double(UInt64(1) << 53))
            }
            let n = Int(size.width * size.height / 9)
            for _ in 0..<n {
                let x = rnd() * size.width, y = rnd() * size.height
                let r = 0.25 + rnd() * 0.45
                let light = rnd() < 0.55
                let a = 0.25 + rnd() * 0.45
                g.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r)),
                       with: .color(light ? Color.white.opacity(a) : Color(hex: 0x9C9E97).opacity(a * 0.6)))
            }
            for _ in 0..<Int(size.width / 14) {
                let x = rnd() * size.width, y = rnd() * size.height * 0.7
                let r = 0.7 + rnd() * 0.6
                g.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r)),
                       with: .color(.white))
            }
        }
        .allowsHitTesting(false)
    }
}

// 按进雪里的字：凹槽底部只比雪面暗一点；光从上面来，凹槽上沿落下内阴影，下沿翻起一道亮边。
// covered 从 0 到 1：新雪落进笔画，字慢慢被抹平。
struct Engraved: View {
    let text: String
    var size: CGFloat
    var covered: CGFloat = 0
    var lines: Int = 3

    var body: some View {
        Text(text)
            .font(Fonts.round(size))
            .lineLimit(lines)
            .foregroundStyle(Palette.snowDim.shadow(.inner(color: Color(hex: 0x3A3D38).opacity(0.55), radius: 1.3, x: 0.3, y: 1.6)))
            .shadow(color: .white, radius: 0.4, x: 0, y: 1.1)
            .blur(radius: covered * 2.2)
            .opacity(1 - 0.94 * covered)
    }
}

// 磨砂玻璃：透出桌面，再压暗成桌面那种炭灰绿。
struct VisualEffect: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = .hudWindow
        v.blendingMode = .behindWindow
        v.state = .active
        v.appearance = NSAppearance(named: .darkAqua)
        return v
    }
    func updateNSView(_ v: NSVisualEffectView, context: Context) {}
}

// 截图时没有真的桌面可透，用一张同色调的假桌面代替：虚焦的雪松影子 + 飘雪。
struct FakeWallpaper: View {
    var time: Double = 0
    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color(hex: 0x222622)
                ForEach(0..<7, id: \.self) { i in
                    let fx = [0.15, 0.55, 0.8, 0.35, 0.65, 0.9, 0.25][i]
                    let fy = [0.3, 0.15, 0.45, 0.7, 0.75, 0.2, 0.95][i]
                    let d = max(geo.size.width, geo.size.height) * 0.45
                    Ellipse()
                        .fill(RadialGradient(colors: [Palette.moss.opacity(0.55), Palette.moss.opacity(0)],
                                             center: .center, startRadius: 0, endRadius: d / 2))
                        .frame(width: d * 0.8, height: d)
                        .position(x: geo.size.width * fx, y: geo.size.height * fy)
                }
                SnowField(count: 140, time: time)
                GrainOverlay(opacity: 0.05)
            }
        }
    }
}
