import AppKit
import SwiftUI

// SnowNote --snapshot 目录：不放菜单栏图标，把图标、玻璃落下来的每一帧、字被雪盖住的每一帧、主页面画成 PNG，
// 背景用一张和桌面同色调的假桌面，用来在 GitHub Actions 的 Mac 上检查长相。
enum Snapshot {
    static func run(dir: String) {
        let out = URL(fileURLWithPath: dir, isDirectory: true)
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

        for (name, lit, nudge) in [("icon_off", false, false), ("icon_on", true, false), ("icon_nudge", true, true)] {
            saveIcon(Icon.make(lit: lit, nudge: nudge), to: out.appendingPathComponent("\(name).png"))
        }

        let store = Store(demo: true)
        let motion = DropMotion()
        motion.cardHeight = DropController.measureCard(store, motion)

        func drop(_ name: String, time: Double) {
            let v = ZStack(alignment: .top) {
                FakeWallpaper(time: time)
                VStack(spacing: 0) {
                    Rectangle().fill(Color.black.opacity(0.35)).frame(height: 24)
                    DropView(store: store, motion: motion, onRetract: {}, onOpenMain: {},
                             glass: false, time: time)
                }
            }
            .frame(width: CardView.width + 160)
            .environment(\.colorScheme, .dark)
            render(v, size: nil, to: out.appendingPathComponent(name))
        }

        let steps: [CGFloat] = [0, 0.2, 0.45, 0.7, 0.9, 1.02, 1]
        for (i, p) in steps.enumerated() {
            motion.pull = p
            drop(String(format: "drop_%02d.png", i), time: Double(i) * 0.4)
        }
        motion.pull = 1
        motion.drag = 20
        drop("drop_drag.png", time: 3)
        motion.drag = 0

        store.currentID = nil
        motion.cardHeight = DropController.measureCard(store, motion)
        drop("drop_empty.png", time: 6)
        store.currentID = store.notes[0].id

        // 测试机的桌面图：一张同色调的假雪松背景，启动测试前设成桌面，好看到玻璃真正透出来的样子
        render(FakeWallpaper(time: 1), size: NSSize(width: 1440, height: 900),
               to: out.appendingPathComponent("wallpaper.png"))
        // 检查玻璃透不透：深色底上画粗白斜条纹，透过来的条纹应当看得见、而且是糊的
        let stripes = Canvas { g, size in
            g.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color(hex: 0x222622)))
            var x: CGFloat = -size.height
            while x < size.width {
                var p = Path()
                p.move(to: CGPoint(x: x, y: size.height))
                p.addLine(to: CGPoint(x: x + 40, y: size.height))
                p.addLine(to: CGPoint(x: x + 40 + size.height, y: 0))
                p.addLine(to: CGPoint(x: x + size.height, y: 0))
                p.closeSubpath()
                g.fill(p, with: .color(.white))
                x += 120
            }
        }
        render(stripes, size: NSSize(width: 1440, height: 900), to: out.appendingPathComponent("stripes.png"))

        render(MainView(store: store, glass: false, time: 2).environment(\.colorScheme, .dark),
               size: NSSize(width: 880, height: 620),
               to: out.appendingPathComponent("main.png"))
        exit(0)
    }

    static func render<V: View>(_ view: V, size: NSSize?, to url: URL) {
        let host = NSHostingView(rootView: view)
        let s = size ?? host.fittingSize
        host.frame = NSRect(origin: .zero, size: s)
        let win = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
        win.contentView = host
        win.setFrameOrigin(NSPoint(x: -30000, y: -30000))
        win.orderFrontRegardless()
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        host.display()
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
        win.orderOut(nil)
    }

    // 图标放大 10 倍，左边画在浅色菜单栏上，右边画在深色菜单栏上。
    static func saveIcon(_ img: NSImage, to url: URL) {
        let scale: CGFloat = 10
        let w = img.size.width * scale, h = img.size.height * scale
        let W = Int(w * 2 + 120), H = Int(h + 40)
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: W, pixelsHigh: H,
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor(white: 0.92, alpha: 1).setFill()
        NSRect(x: 0, y: 0, width: CGFloat(W) / 2, height: CGFloat(H)).fill()
        NSColor(white: 0.16, alpha: 1).setFill()
        NSRect(x: CGFloat(W) / 2, y: 0, width: CGFloat(W) / 2, height: CGFloat(H)).fill()
        img.isTemplate = false
        img.draw(in: NSRect(x: 30, y: 20, width: w, height: h))
        let white = NSImage(size: img.size, flipped: false) { r in
            img.draw(in: r)
            NSColor.white.set()
            r.fill(using: .sourceAtop)
            return true
        }
        white.draw(in: NSRect(x: CGFloat(W) / 2 + 30, y: 20, width: w, height: h))
        img.isTemplate = true
        NSGraphicsContext.restoreGraphicsState()
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }
}
