import AppKit
import SwiftUI

// 测试用：SnowNote --scenario 目录（第一次打开）/ --scenario2 目录（退出后重新打开）。
// 用系统的鼠标、键盘事件，按真实用户的顺序把应用用一遍；每一步之后截一张全屏图，
// 并把那一刻的便签数据和窗口位置写进 目录/scenario.txt，用来对着截图找问题。
extension AppDelegate {
    func runScenario(part: Int, dir: String) {
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        var steps: [(String, () -> Void)] = []
        if part == 1 {
            steps = [
                ("01 点菜单栏积雪图标", { self.click(self.menuIcon) }),
                ("02 点雪上，打字、Enter、再打字", { self.click(self.snowPoint); self.type("写完周报"); self.key(36); self.type("晚饭前发出去") }),
                ("03 点玻璃上，打字", { self.click(self.glassPoint); self.type("results 文件夹") }),
                ("04 鼠标移到玻璃顶上", { self.move(self.headerPoint) }),
                ("05 点 +，在新的小便签里打字", { self.click(self.plusPoint); usleep(800_000); self.type("买牛奶") }),
                ("06 再点积雪图标、移到顶上、点 +，打字", {
                    self.click(self.menuIcon); usleep(900_000); self.move(self.headerPoint); usleep(400_000)
                    self.click(self.plusPoint); usleep(800_000); self.type("组会 3点")
                }),
                ("07 拖动第二张小便签到左下", {
                    if let w = self.smallWindow(text: "组会") {
                        self.drag(self.smallHeader(w), NSPoint(x: 200, y: 260))
                    }
                }),
                ("08 在第二张小便签的字上右键", { if let w = self.smallWindow(text: "组会") { self.rightClick(self.smallText(w)) } }),
                ("09 按 Esc 关掉右键菜单", { self.key(53) }),
                ("10 鼠标移到第一张小便签上，点 ×", {
                    if let w = self.smallWindow(text: "买牛奶") {
                        self.move(self.smallText(w)); usleep(500_000); self.click(self.smallClose(w))
                    }
                }),
                ("11 点积雪图标、移到顶上、点四方格打开主页", {
                    self.click(self.menuIcon); usleep(900_000); self.move(self.headerPoint); usleep(400_000)
                    self.click(self.gridPoint)
                }),
                ("12 主页点 +，打字", { self.click(self.mainPlus); usleep(800_000); self.type("新的雪景便签") }),
                ("13 主页第 2 张雪景便签：移上去，点雪花", {
                    let t = self.snowTile(1); self.move(NSPoint(x: t.midX, y: t.midY)); usleep(500_000)
                    self.click(NSPoint(x: t.maxX - 44, y: t.maxY - 19))
                }),
                ("14 点积雪图标，看雪景玻璃显示哪张", { self.click(self.menuIcon) }),
                ("15 按 Esc 收回雪景玻璃", { self.key(53) }),
                ("16 主页小便签那段第 2 张：移上去，点小窗图标重新打开", {
                    let t = self.smallTile(1); self.move(NSPoint(x: t.midX, y: t.midY)); usleep(500_000)
                    self.click(NSPoint(x: t.maxX - 44, y: t.maxY - 17))
                }),
                ("17 点积雪图标、移到顶上、点 📌，再点桌面别处", {
                    self.click(self.menuIcon); usleep(900_000); self.move(self.headerPoint); usleep(400_000)
                    self.click(self.pinPoint); usleep(500_000); self.click(NSPoint(x: 60, y: 120))
                }),
                ("18 按住雪景玻璃顶上那一条拖到左边", { self.drag(self.headerDragPoint, NSPoint(x: 260, y: 600)) }),
                ("19 按 ⌥空格", { self.key(49, flags: .maskAlternate) }),
                ("20 再按 ⌥空格，打字", { self.key(49, flags: .maskAlternate); usleep(900_000); self.type("!") }),
                ("21 等 0.2 秒就退出应用", { usleep(200_000); NSApp.terminate(nil) }),
            ]
        } else {
            steps = [
                ("31 重新打开应用后的样子", {}),
                ("32 打开主页", { self.showMain() }),
            ]
        }
        var i = 0
        func next() {
            guard i < steps.count else { if part == 2 { NSApp.terminate(nil) }; return }
            let (name, act) = steps[i]
            i += 1
            act()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
                self.shoot(dir: dir, name: name)
                next()
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { next() }
    }

    // 截全屏，并把这一刻的状态写进 scenario.txt
    private func shoot(dir: String, name: String) {
        let file = "\(dir)/scenario_\(name.prefix(2)).png"
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        p.arguments = ["-x", file]
        try? p.run(); p.waitUntilExit()
        var lines = ["== \(name)"]
        lines.append("  雪景玻璃: 显示=\(drop.isShown) 固定=\(drop.motion.pinned) 位置=\(Int(drop.panel.frame.minX)),\(Int(drop.panel.frame.maxY))")
        lines.append("  主页窗口: \(mainWindow?.isVisible == true ? "开着" : "关着")")
        for n in store.notes {
            let tag = n.small ? "小便签" : "雪景"
            let cur = n.id == store.currentID ? " [挂在雪景玻璃上]" : ""
            let fl = n.floating ? " [开在桌面上]" : ""
            let one = { (s: String) in s.replacingOccurrences(of: "\n", with: "⏎") }
            lines.append("  No.\(n.seq) \(tag)\(cur)\(fl) 雪/字=「\(one(n.text))」 玻璃=「\(one(n.sky))」")
        }
        for w in floats?.windows.values.map({ $0 }) ?? [] {
            lines.append("  小窗 \(w.panel.frame.integral) 可见=\(w.panel.isVisible)")
        }
        let text = lines.joined(separator: "\n") + "\n"
        let url = URL(fileURLWithPath: "\(dir)/scenario.txt")
        if let h = try? FileHandle(forWritingTo: url) { h.seekToEndOfFile(); h.write(text.data(using: .utf8)!); h.closeFile() }
        else { try? text.write(to: url, atomically: true, encoding: .utf8) }
    }

    // ---- 位置（AppKit 坐标：原点在主屏幕左下角）----
    var menuIcon: NSPoint { let f = item.button!.window!.frame; return NSPoint(x: f.midX, y: f.midY) }
    private var cardTop: CGFloat { drop.panel.frame.maxY - 6 }
    private var cardLeft: CGFloat { drop.panel.frame.minX + DropView.margin }
    var headerPoint: NSPoint { NSPoint(x: cardLeft + CardView.width - 60, y: cardTop - 25) }
    var headerDragPoint: NSPoint { NSPoint(x: cardLeft + 60, y: cardTop - 20) }
    var plusPoint: NSPoint { NSPoint(x: cardLeft + CardView.width - 92, y: cardTop - 25) }
    var pinPoint: NSPoint { NSPoint(x: cardLeft + CardView.width - 60, y: cardTop - 25) }
    var gridPoint: NSPoint { NSPoint(x: cardLeft + CardView.width - 28, y: cardTop - 25) }
    var glassPoint: NSPoint { NSPoint(x: cardLeft + 60, y: cardTop - 58) }
    var snowPoint: NSPoint { NSPoint(x: cardLeft + 60, y: cardTop - drop.motion.cardHeight + 40) }

    func smallWindow(text: String) -> FloatNoteWindow? {
        floats?.windows.values.first { w in store.notes.first { $0.id == w.id }?.text.contains(text) == true }
    }
    func smallHeader(_ w: FloatNoteWindow) -> NSPoint { NSPoint(x: w.panel.frame.minX + 50, y: w.panel.frame.maxY - 10 - 10) }
    func smallText(_ w: FloatNoteWindow) -> NSPoint { NSPoint(x: w.panel.frame.minX + 50, y: w.panel.frame.maxY - 10 - 34) }
    func smallClose(_ w: FloatNoteWindow) -> NSPoint { NSPoint(x: w.panel.frame.maxX - 10 - 14, y: w.panel.frame.maxY - 10 - 15) }

    // 主页：+ 按钮，和两段里第 i 张便签的外框（按网格排法估算）
    var mainPlus: NSPoint { let f = mainWindow!.frame; return NSPoint(x: f.maxX - 32 - 15, y: f.maxY - 40 - 15) }
    private var mainCols: (n: Int, w: CGFloat) {
        let cw = mainWindow!.frame.width - 64
        let n = max(1, Int((cw + 22) / (220 + 22)))
        return (n, (cw - 22 * CGFloat(n - 1)) / CGFloat(n))
    }
    func snowTile(_ i: Int) -> NSRect {
        let f = mainWindow!.frame, (n, w) = mainCols
        let top = f.maxY - 133 - CGFloat(i / n) * (223 + 24)
        return NSRect(x: f.minX + 32 + CGFloat(i % n) * (w + 22), y: top - 223, width: w, height: 223)
    }
    func smallTile(_ i: Int) -> NSRect {
        let f = mainWindow!.frame, (n, w) = mainCols
        let snowCount = store.notes.filter { !$0.small }.count
        let rows = (snowCount + n - 1) / n
        let top = f.maxY - 133 - CGFloat(rows) * 223 - CGFloat(max(rows - 1, 0)) * 24 - 86 - CGFloat(i / n) * (100 + 24)
        return NSRect(x: f.minX + 32 + CGFloat(i % n) * (w + 22), y: top - 90, width: w, height: 90)
    }

    // ---- 鼠标、键盘（系统事件坐标原点在主屏幕左上角）----
    private func cg(_ p: NSPoint) -> CGPoint { CGPoint(x: p.x, y: (NSScreen.screens.first?.frame.height ?? 0) - p.y) }
    private func post(_ t: CGEventType, _ p: NSPoint, _ b: CGMouseButton = .left) {
        CGEvent(mouseEventSource: nil, mouseType: t, mouseCursorPosition: cg(p), mouseButton: b)?.post(tap: .cghidEventTap)
    }
    func move(_ p: NSPoint) { post(.mouseMoved, p) }
    func click(_ p: NSPoint) { post(.mouseMoved, p); usleep(120_000); post(.leftMouseDown, p); usleep(70_000); post(.leftMouseUp, p) }
    func rightClick(_ p: NSPoint) { post(.mouseMoved, p); usleep(120_000); post(.rightMouseDown, p, .right); usleep(70_000); post(.rightMouseUp, p, .right) }
    func drag(_ a: NSPoint, _ b: NSPoint) {
        post(.mouseMoved, a); usleep(120_000); post(.leftMouseDown, a); usleep(120_000)
        for k in 1...12 {
            let t = CGFloat(k) / 12
            post(.leftMouseDragged, NSPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)); usleep(40_000)
        }
        post(.leftMouseUp, b)
    }
    func key(_ code: CGKeyCode, flags: CGEventFlags = []) {
        for down in [true, false] {
            let e = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down)
            e?.flags = flags
            e?.post(tap: .cghidEventTap)
            usleep(40_000)
        }
    }
    func type(_ s: String) {
        for ch in s {
            var u = Array(String(ch).utf16)
            for down in [true, false] {
                let e = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: down)
                e?.keyboardSetUnicodeString(stringLength: u.count, unicodeString: &u)
                e?.post(tap: .cghidEventTap)
            }
            usleep(50_000)
        }
    }
}
