import AppKit
import SwiftUI

// 飘雪：远处的雪点小、慢、淡；近处的大、快、亮；最近的几颗是虚化的大光斑。
// time 不为 nil 时画固定的一帧（截图用）；paused 时不再动。
struct SnowField: View {
    var count: Int = 40
    var time: Double? = nil
    var paused: Bool = false

    var body: some View {
        if let time {
            canvas(time)
        } else {
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: paused)) { ctx in
                canvas(ctx.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 100_000))
            }
        }
    }

    private func canvas(_ t: Double) -> some View {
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
                let y = (y0 + t * speed).truncatingRemainder(dividingBy: span) - 10
                let x = x0 + sin(t * wobble + phase) * (3 + depth * 8)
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

// 一道积雪：直接用参考照片底部那道真雪（Resources/snow.png，1000×150 像素，雪沿以上已经抠成透明，雪沿虚化过）。
// 照片按雪区的高度（或宽度）铺满；横向从 seed 决定的位置截一段，所以每张便签的雪纹不一样。
// 找不到这张图时，退回一层灰白渐变。
struct SnowLedge: View {
    var seed: Double = 1
    static let photo: NSImage? = Bundle.main.image(forResource: "snow")

    var body: some View {
        GeometryReader { geo in
            if let img = Self.photo {
                let scale = max(geo.size.height / img.size.height, geo.size.width / img.size.width)
                let w = img.size.width * scale
                let off = max(0, w - geo.size.width) * CGFloat(seed.truncatingRemainder(dividingBy: 7) / 7)
                Image(nsImage: img)
                    .resizable()
                    .frame(width: w, height: img.size.height * scale)
                    .offset(x: -off)
            } else {
                LinearGradient(colors: [Color(hex: 0xE2E2DF), Color(hex: 0xC9CAC6)], startPoint: .top, endPoint: .bottom)
            }
        }
        .clipped()
        // 雪沿正上方一层很淡的微光：雪把光反到玻璃上，雪和玻璃之间是过渡而不是一刀切
        .background(alignment: .top) {
            LinearGradient(colors: [.clear, Color.white.opacity(0.09)], startPoint: .top, endPoint: .bottom)
                .frame(height: 36)
                .offset(y: -30)
                .allowsHitTesting(false)
        }
    }
}

// 雪面上的颗粒：很多很小、很淡的亮点和暗点，混在一起像雪的质地。位置由 seed 决定，每次画都一样。
struct SnowSpeckles: View {
    let seed: UInt64
    var body: some View {
        Canvas { g, size in
            var s = seed | 1
            func rnd() -> CGFloat {
                s = s &* 6364136223846793005 &+ 1442695040888963407
                return CGFloat(Double(s >> 11) / Double(UInt64(1) << 53))
            }
            let n = Int(size.width * size.height / 4)
            for _ in 0..<n {
                let x = rnd() * size.width, y = rnd() * size.height
                let r = 0.3 + rnd() * 0.35
                let light = rnd() < 0.5
                let a = 0.12 + rnd() * 0.22
                g.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r)),
                       with: .color(light ? Color.white.opacity(a) : Color(hex: 0x8F918B).opacity(a)))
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

// 磨砂玻璃：后面的桌面被模糊后透过来。
// macOS 26 起用系统的新玻璃（NSGlassEffectView，真正透明的磨砂）；更老的系统退回 NSVisualEffectView。
struct VisualEffect: NSViewRepresentable {
    var cornerRadius: CGFloat = 0

    func makeNSView(context: Context) -> NSView {
        if #available(macOS 26.0, *) {
            let g = NSGlassEffectView()
            g.style = .regular
            g.cornerRadius = cornerRadius
            g.tintColor = NSColor(red: 0.13, green: 0.15, blue: 0.13, alpha: 0.18)   // 一点点炭灰绿
            return g
        }
        let v = NSVisualEffectView()
        v.material = .underWindowBackground
        v.blendingMode = .behindWindow
        v.state = .active
        v.appearance = NSAppearance(named: .darkAqua)
        return v
    }

    func updateNSView(_ v: NSView, context: Context) {}
}

// 截图时没有真的桌面可透，用一张同色调的假桌面代替：虚焦的雪松影子 + 飘雪。
struct FakeWallpaper: View {
    var time: Double = 0
    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color(hex: 0x1F231F)
                ForEach(0..<9, id: \.self) { i in
                    let fx = [0.15, 0.55, 0.8, 0.35, 0.65, 0.9, 0.25, 0.5, 0.72][i]
                    let fy = [0.3, 0.15, 0.45, 0.7, 0.75, 0.2, 0.95, 0.55, 0.9][i]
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
