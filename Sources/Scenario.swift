import AppKit
import SwiftUI
import ServiceManagement

// 测试用：SnowNote --scenario 目录（第一次打开）/ --scenario2 目录（退出后重新打开）。
// 用系统的鼠标、键盘事件，按真实用户的顺序把应用用一遍；每一步之后截一张全屏图，
// 并把那一刻的便签数据和窗口位置写进 目录/scenario.txt，用来对着截图找问题。
extension AppDelegate {
    func runScenario(part: Int, dir: String) {
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        FX.force = true   // 测试机开着"减弱动态效果"；强制打开，写字、删字都带着效果测
        Store.traceFile = "\(dir)/trace\(part).txt"
        // 记下应用收到的每一次点击和按键：落在哪个窗口、应用当时在不在前台
        _ = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown]) { e in
            Store.trace("event \(e.type.rawValue) win=\(e.window.map { String(describing: Swift.type(of: $0)) } ?? "nil") key=\(NSApp.keyWindow.map { String(describing: Swift.type(of: $0)) } ?? "nil") active=\(NSApp.isActive) chars=\(e.type == .keyDown ? (e.characters ?? "") : "")")
            return e
        }
        var steps: [(String, () -> Void)] = []
        if part == 1 {
            steps = [
                ("01 点菜单栏积雪图标，光标应该在雪上", { self.click(self.menuIcon) }),
                ("02 点雪上，打字、Enter、再打字", { self.click(self.snowPoint); self.type("写完周报"); self.key(36); self.type("晚饭前发出去") }),
                ("03 点玻璃上，打字", { self.click(self.glassPoint); self.type("results 文件夹") }),
                ("04 在玻璃上右键，看菜单；Esc 关掉", { self.rightClick(self.glassPoint); usleep(700_000); self.shoot2(dir: dir, name: "04a"); self.key(53) }),
                ("05 右键新建，在新的小便签里打字", { self.pick(self.snowPoint, "新建小便签"); usleep(800_000); self.type("买牛奶") }),
                ("06 再点积雪图标、右键新建，打字", {
                    self.click(self.menuIcon); usleep(900_000)
                    self.pick(self.snowPoint, "新建小便签"); usleep(800_000); self.type("组会 3点")
                }),
                ("07 拖动第二张小便签到左下", {
                    if let w = self.smallWindow(text: "组会") {
                        self.drag(self.smallHeader(w), NSPoint(x: 200, y: 260))
                    }
                }),
                ("08 在第二张小便签的字上右键", { if let w = self.smallWindow(text: "组会") { self.rightClick(self.smallText(w)) } }),
                ("09 按 Esc 关掉右键菜单", { self.key(53) }),
                ("10 鼠标移到第一张小便签上，右键收回", {
                    if let w = self.smallWindow(text: "买牛奶") {
                        self.pick(self.smallText(w), "收回")
                    }
                }),
                ("11 点积雪图标、右键打开主页", {
                    self.click(self.menuIcon); usleep(900_000)
                    self.pick(self.snowPoint, "打开主页")
                }),
                ("12 按 Esc 收回玻璃，主页右键新建主便签，打字", { self.key(53); usleep(700_000); self.pick(self.mainBlank, "新建主便签"); usleep(800_000); self.type("新的雪景便签") }),
                ("13 主页上没挂在玻璃上的那张雪景便签：右键放到玻璃上", {
                    guard let id = self.onMain({ self.store.notes.first { !$0.small && $0.id != self.store.currentID }?.id }) else { return }
                    self.pick(self.center(self.mainSpot("tile.\(id)")), "放到雪景玻璃上")
                }),
                ("14 什么都不点：雪景玻璃应该已经落下来，显示刚选的那张", {}),
                ("15 右键收回雪景玻璃", { self.pick(self.snowPoint, "收回") }),
                ("16 主页小便签那段第 2 张：右键重新打开", {
                    guard let id = self.smallID(1) else { return }
                    self.pick(self.center(self.mainSpot("tile.\(id)")), "开在最前面")
                }),
                ("17 点积雪图标、右键固定，再点桌面别处", {
                    self.click(self.menuIcon); usleep(900_000)
                    self.pick(self.snowPoint, "固定在最前面"); usleep(500_000); self.click(NSPoint(x: 60, y: 120))
                }),
                ("18 按住雪景玻璃顶上那一条拖到左边", { self.drag(self.headerDragPoint, NSPoint(x: 260, y: 600)) }),
                ("19 点主页空白处，按 ⌥空格：玻璃不收，光标到雪上；打字", {
                    self.click(self.mainBlank); usleep(400_000); self.key(49, flags: .maskAlternate); usleep(900_000); self.type("?")
                }),
                ("20 再按 ⌥空格收回，又按一次打开，打字", {
                    self.key(49, flags: .maskAlternate); usleep(900_000); self.shoot2(dir: dir, name: "20a")
                    self.key(49, flags: .maskAlternate); usleep(900_000); self.type("!")
                }),
                ("21 等 0.2 秒就退出应用", { usleep(200_000); DispatchQueue.main.async { NSApp.terminate(nil) } }),
            ]
        } else if part == 3 {
            // 第二条轨迹：空白开始，用 ⌥空格；删光字、往上推收回；空的小便签关掉；主页和桌面小窗互相改字；
            // 删掉挂在玻璃上的那张；主页新建、拖动排序；关主页再从右键菜单打开；取消钉住；打完字马上退出
            steps = [
                ("01 按 ⌥空格，不点任何地方直接打字", { self.key(49, flags: .maskAlternate); usleep(900_000); self.type("先打的字") }),
                ("02 Enter 三次，再打一行", { for _ in 0..<3 { self.key(36) }; self.type("第五行") }),
                ("03 点玻璃上，打字", { self.click(self.glassPoint); usleep(500_000); self.type("天空") }),
                ("37 雪上有没选定的拼音时按 Esc：玻璃应该还在", {
                    self.click(self.snowPoint); usleep(500_000)
                    self.onMain {
                        (self.drop.panel.firstResponder as? NSTextView)?
                            .setMarkedText("pin", selectedRange: NSRange(location: 3, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
                    }
                    usleep(300_000); self.shoot2(dir: dir, name: "37a"); self.key(53)
                }),
                ("04 点雪上，⌘A 全选，删掉", { self.click(self.snowPoint); usleep(500_000); self.key(0, flags: .maskCommand); self.key(51) }),
                ("05 按住玻璃顶上那一条往上推", { let p = self.headerDragPoint; self.drag(p, NSPoint(x: p.x, y: p.y + 80)) }),
                ("06 点积雪图标，看玻璃上剩下什么", { self.click(self.menuIcon) }),
                ("07 移到顶上右键新建，什么都不打，右键收回", {
                    self.pick(self.snowPoint, "新建小便签"); usleep(900_000)
                    if let w = self.onMain({ self.floats?.windows.values.first }) {
                        self.pick(self.smallText(w), "收回")
                    }
                }),
                ("08 再开玻璃，右键新建，打字", {
                    self.click(self.menuIcon); usleep(900_000)
                    self.pick(self.snowPoint, "新建小便签"); usleep(900_000); self.type("小A")
                }),
                ("09 右键积雪图标", { self.rightClick(self.menuIcon) }),
                ("10 按 Esc 关掉菜单", { self.key(53) }),
                ("11 点积雪图标、右键打开主页", {
                    self.click(self.menuIcon); usleep(900_000)
                    self.pick(self.snowPoint, "打开主页")
                }),
                ("12 在主页的小便签上改字（点进去，⌘↓ 到末尾，打字）", {
                    guard let id = self.smallID(0) else { return }
                    self.click(self.center(self.mainSpot("smalltext.\(id)"))); usleep(500_000)
                    self.key(125, flags: .maskCommand); self.type("改")
                }),
                ("13 在开着的小便签里打字（点进去，⌘↓ 到末尾）", {
                    if let w = self.onMain({ self.floats?.windows.values.first }) {
                        let p = self.onMain { () -> NSPoint in
                            guard let r = Spots.rects["floattext.\(w.id)"] else { return .zero }
                            return NSPoint(x: w.panel.frame.minX + r.midX, y: w.panel.frame.maxY - r.midY)
                        }
                        self.click(p); usleep(500_000); self.key(125, flags: .maskCommand); self.type("B")
                    }
                }),
                ("14 主页小便签：右键关掉桌面上的小窗", {
                    guard let id = self.smallID(0) else { return }
                    self.pick(self.center(self.mainSpot("tile.\(id)")), "开在最前面")
                }),
                ("15 主页里挂在玻璃上的那张雪景便签：右键删除", {
                    guard let id = self.onMain({ self.store.currentID }) else { return }
                    self.pick(self.center(self.mainSpot("tile.\(id)")), "删除")
                }),
                ("16 什么都不点：玻璃应该一直还在", {}),
                ("17 在玻璃的雪上打字", { self.click(self.snowPoint); usleep(500_000); self.type("删了以后新写的") }),
                ("18 按 Esc", { self.key(53) }),
                ("19 主页右键新建两次，各打一段字", {
                    self.pick(self.mainBlank, "新建主便签"); usleep(800_000); self.type("甲")
                    self.pick(self.mainBlank, "新建主便签"); usleep(800_000); self.type("乙")
                }),
                ("20 主页把最后一张雪景便签拖到第一张的位置", {
                    let ids = self.onMain { self.store.notes.filter { !$0.small }.map(\.id) }
                    let shown = self.onMain { () -> [UUID] in
                        let cur = self.store.currentID
                        return ids.filter { $0 == cur } + ids.filter { $0 != cur }
                    }
                    guard shown.count >= 2 else { return }
                    let a = self.mainSpot("tile.\(shown.last!)"), b = self.mainSpot("tile.\(shown.first!)")
                    self.drag(NSPoint(x: a.minX + 40, y: a.maxY - 14), NSPoint(x: b.midX, y: b.maxY - 40), slow: true)
                }),
                ("21 点主页左上角红色按钮关掉主页", {
                    let p = self.onMain { () -> NSPoint in
                        guard let w = self.mainWindow, let b = w.standardWindowButton(.closeButton) else { return .zero }
                        let r = w.convertToScreen(b.convert(b.bounds, to: nil)); return NSPoint(x: r.midX, y: r.midY)
                    }
                    self.click(p)
                }),
                ("22 右键积雪图标，选第一项（打开主页）", { self.rightClick(self.menuIcon); usleep(700_000); self.key(125); self.key(36) }),
                ("23 点积雪图标、右键固定 钉住，再右键固定 取消", {
                    self.click(self.menuIcon); usleep(900_000)
                    self.pick(self.snowPoint, "固定在最前面"); usleep(600_000); self.pick(self.snowPoint, "固定在最前面")
                }),
                ("24 玻璃上右键新建主便签，打字", {
                    self.click(self.snowPoint); usleep(300_000); self.type("旧")
                    self.pick(self.snowPoint, "新建主便签"); usleep(500_000); self.type("丙")
                }),
                ("25 按 Esc 收回玻璃，主页右键新建小便签，打字", { self.key(53); usleep(700_000); self.pick(self.mainBlank, "新建小便签"); usleep(900_000); self.type("丁") }),
                ("26 主页把第一张雪景便签拖到空白处松手", {
                    guard let id = self.onMain({ self.store.currentID }) else { return }
                    let a = self.mainSpot("tile.\(id)"), f = self.onMain { self.mainWindow!.frame }
                    self.drag(NSPoint(x: a.minX + 40, y: a.maxY - 14), NSPoint(x: f.maxX - 60, y: f.minY + 40), slow: true)
                }),
                ("27 点积雪图标，拖雪景玻璃右下角：左 60、下 90", {
                    self.click(self.menuIcon); usleep(900_000)
                    let p = self.glassEdge(right: true, bottom: true); self.drag(p, NSPoint(x: p.x - 60, y: p.y - 90))
                }),
                ("28 拖雪景玻璃左边：往左 100", { let p = self.glassEdge(left: true); self.drag(p, NSPoint(x: p.x - 100, y: p.y)) }),
                ("29 在拖大的玻璃上打字", { self.click(self.snowPoint); usleep(400_000); self.type("拖大以后写的") }),
                ("30 拖小便签「丁」右下角：右 80、下 70", {
                    guard let w = self.smallWindow(text: "丁") else { return }
                    let p = self.onMain { NSPoint(x: w.panel.frame.maxX - 15, y: w.panel.frame.minY + 15) }
                    self.drag(p, NSPoint(x: p.x + 80, y: p.y - 70))
                }),
                ("31 拖小便签「丁」左边：往右 60；再点进去打字", {
                    guard let w = self.smallWindow(text: "丁") else { return }
                    let p = self.onMain { NSPoint(x: w.panel.frame.minX + 13, y: w.panel.frame.midY) }
                    self.drag(p, NSPoint(x: p.x + 60, y: p.y)); usleep(400_000)
                    self.click(self.smallText(w)); usleep(400_000); self.type("戊")
                }),
                ("32 把小便签「丁」的下边一直往上推", {
                    guard let w = self.smallWindow(text: "丁") else { return }
                    let p = self.onMain { NSPoint(x: w.panel.frame.midX, y: w.panel.frame.minY + 13) }
                    self.drag(p, NSPoint(x: p.x, y: p.y + 60))
                }),
                ("33 在玻璃上打字，右键，把滑杆从右拖到左", {
                    self.click(self.glassPoint); usleep(400_000); self.type("天空的字")
                    self.rightClick(self.snowPoint); usleep(800_000)
                    self.shoot2(dir: dir, name: "33a")
                    let r = self.onMain { () -> NSRect in
                        guard let v = Self.openMenu?.items.compactMap({ $0.view as? AlphaRow }).first, let w = v.window else { return .zero }
                        return w.convertToScreen(v.slider.convert(v.slider.bounds, to: nil))
                    }
                    self.drag(NSPoint(x: r.minX + 8 + (r.width - 16) * 0.86, y: r.midY), NSPoint(x: r.minX + 8 + (r.width - 16) * 0.3, y: r.midY))
                    self.shoot2(dir: dir, name: "33b"); self.key(53)
                }),
                ("36 点主页上第二张主便签「甲」，打字；再点玻璃上的字，打字", {
                    guard let id = self.onMain({ self.store.notes.first { $0.text == "甲" }?.id }) else { return }
                    let t = self.mainSpot("tile.\(id)")
                    self.click(NSPoint(x: t.minX + 60, y: t.maxY - 118)); usleep(500_000); self.type("己")
                    self.click(self.glassPoint); usleep(500_000); self.type("庚")
                }),
                ("34 鼠标移开，字保持新的透明度", { self.move(self.snowPoint) }),
                ("35 玻璃上右键新建小便签，打字，0.1 秒后就退出", {
                    self.pick(self.snowPoint, "新建小便签"); usleep(900_000)
                    self.type("最后一句"); usleep(100_000)
                    DispatchQueue.main.async { NSApp.terminate(nil) }
                }),
            ]
        } else if part == 6 {
            // 第二轮检查：只看现在是什么样，不改软件
            steps = [
                ("60 第一次打开应用，什么都不点", {}),
                ("61 在访达里再打开一次应用", { self.sh("open \(Bundle.main.bundlePath)") }),
                ("62 空的主页", { DispatchQueue.main.sync { self.showMain() } }),
                ("63 点图标，雪上写「第一张的字」", { self.click(self.menuIcon); usleep(900_000); self.type("第一张的字") }),
                ("64 玻璃上右键新建主便签，写「二」", { self.pick(self.snowPoint, "新建主便签"); usleep(900_000); self.type("二") }),
                ("65 按一次 ⌘Z", { self.key(6, flags: .maskCommand) }),
                ("66 再按两次 ⌘Z", { self.key(6, flags: .maskCommand); usleep(300_000); self.key(6, flags: .maskCommand) }),
                ("67 玻璃上右键删除，再按 ⌘Z", { self.pick(self.snowPoint, "删除"); usleep(700_000); self.key(6, flags: .maskCommand) }),
                ("68 点主页空白，主页右键新建主便签三次，都不写字", {
                    self.key(53); usleep(500_000)
                    for _ in 0..<3 { self.pick(self.mainBlank, "新建主便签"); usleep(700_000) }
                }),
                ("69 新建小便签 A、B", {
                    self.pick(self.mainBlank, "新建小便签"); usleep(1_000_000); self.type("小便签A")
                    self.pick(self.mainBlank, "新建小便签"); usleep(1_000_000); self.type("小便签B")
                }),
                ("70 收回 A，再新建 C", {
                    if let w = self.smallWindow(text: "小便签A") { self.pick(self.smallText(w), "收回") }
                    usleep(500_000)
                    self.pick(self.mainBlank, "新建小便签"); usleep(1_000_000); self.type("小便签C")
                }),
                ("71 光标在 C 里按 Esc", { self.key(53) }),
                ("72 光标在 C 里按 ⌘W", { self.key(53); usleep(200_000); self.key(13, flags: .maskCommand) }),
                ("73 光标在 C 里打字", { self.type("x") }),
                ("74 打开玻璃，再点主页的主便签打字，按 Esc", {
                    self.click(self.menuIcon); usleep(900_000)
                    guard let id = self.onMain({ self.store.shown(small: false).first?.id }) else { return }
                    let t = self.mainSpot("tile.\(id)")
                    self.click(NSPoint(x: t.minX + 60, y: t.maxY - 118)); usleep(500_000); self.type("主页字"); usleep(500_000)
                    self.key(53)
                }),
                ("75 接着打字，看光标还在不在", { self.type("后") }),
                ("76 主页第一张的雪上写 12 行", { for i in 1...12 { self.key(36); self.type("第\(i)行") } }),
                ("77 点图标，雪上写很多行，点到玻璃上的字", {
                    self.click(self.menuIcon); usleep(900_000); for i in 1...16 { self.type("行\(i)"); self.key(36) }
                    self.click(self.glassPoint)
                }),
                ("78 主页打着字时右键一个没选中的词", {
                    self.key(53); usleep(500_000)
                    guard let id = self.onMain({ self.store.shown(small: false).first?.id }) else { return }
                    let t = self.mainSpot("tile.\(id)")
                    self.rightClick(NSPoint(x: t.minX + 30, y: t.maxY - 124)); usleep(800_000); self.shoot2(dir: dir, name: "78a"); self.key(53)
                }),
                ("79 主页第一张删掉，看最近删除里显示几行", {
                    guard let id = self.onMain({ self.store.shown(small: false).first?.id }) else { return }
                    let t = self.mainSpot("tile.\(id)")
                    self.pick(NSPoint(x: t.midX, y: t.maxY - 14), "删除"); usleep(600_000)
                    self.pick(self.mainBlank, "最近删除")
                }),
            ]
        } else if part == 5 {
            // 录屏用：打开玻璃，雪上写字、换行、删字；玻璃上写字、删字；收回再打开
            func slow(_ s: String) { for c in s { self.type(String(c)); usleep(230_000) } }
            steps = [
                ("01 打开", { usleep(1_200_000); self.click(self.menuIcon) }),
                ("02 雪上写", { self.click(self.snowPoint); usleep(400_000); slow("把论文第三章改完") }),
                ("03 换行再写", { self.key(36); usleep(300_000); self.key(36); usleep(300_000); slow("晚上跑步") }),
                ("04 删", { for _ in 0..<4 { self.key(51); usleep(260_000) } }),
                ("05 玻璃上写", { self.click(self.glassPoint); usleep(400_000); slow("今天慢慢来不着急") }),
                ("06 删", { for _ in 0..<3 { self.key(51); usleep(260_000) } }),
                ("07 收回再打开", {
                    try? ("系统减弱动态效果=\(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)\n" + FX.log.joined(separator: "\n")).write(toFile: "/tmp/film/fx.txt", atomically: true, encoding: .utf8)
                    self.key(53); usleep(900_000); self.click(self.menuIcon) }),
            ]
        } else if part == 4 {
            steps = [
                ("41 重新打开应用后的样子", {}),
                ("42 打开主页", { DispatchQueue.main.sync { self.showMain() } }),
                ("43 点积雪图标，看玻璃的大小", { self.click(self.menuIcon) }),
                ("44 按 Esc；主页第一张：右键删除", {
                    self.key(53); usleep(700_000)
                    guard let id = self.onMain({ self.store.currentID }) else { return }
                    self.pick(self.center(self.mainSpot("tile.\(id)")), "删除")
                }),
                ("45 主页空白处右键，最近删除", { self.pick(self.mainBlank, "最近删除") }),
                ("46 第一张右键放回去", {
                    guard let id = self.onMain({ self.store.trash.first?.id }) else { return }
                    self.pick(self.center(self.mainSpot("tile.\(id)")), "放回去")
                }),
                ("47 点左上角的返回", { self.click(self.center(self.mainSpot("main.back"))) }),
                ("48 小便签「丁戊」：右键全选、右键拷贝；主页第一张的雪上右键粘贴", {
                    guard let w = self.smallWindow(text: "丁戊"),
                          let id = self.onMain({ self.store.shown(small: false).first?.id }) else { return }
                    self.click(self.smallText(w)); usleep(300_000)
                    self.pick(self.smallText(w), "全选"); usleep(300_000); self.pick(self.smallText(w), "拷贝"); usleep(300_000)
                    let t = self.mainSpot("tile.\(id)")
                    self.pick(NSPoint(x: t.minX + 60, y: t.maxY - 118), "粘贴"); usleep(300_000)
                    self.rightClick(self.mainBlank); usleep(700_000); self.shoot2(dir: dir, name: "48a"); self.key(53)
                }),
                ("49 主页上右键删除「乙」，最近删除里右键彻底删掉：先按 Esc 取消，再确认", {
                    guard let id = self.onMain({ self.store.notes.first { $0.text == "乙" }?.id }) else { return }
                    let t = self.mainSpot("tile.\(id)")
                    self.pick(NSPoint(x: t.midX, y: t.maxY - 14), "删除"); usleep(600_000)
                    self.pick(self.mainBlank, "最近删除"); usleep(600_000)
                    self.pick(self.center(self.mainSpot("tile.\(id)")), "彻底删掉"); usleep(900_000)
                    self.shoot2(dir: dir, name: "49a"); self.key(53); usleep(700_000)
                    self.shoot2(dir: dir, name: "49b")
                    Store.trace("取消以后「乙」还在=\(self.onMain { self.store.trash.contains { $0.id == id } })")
                    self.pick(self.center(self.mainSpot("tile.\(id)")), "彻底删掉"); usleep(900_000)
                    let p = self.onMain { () -> NSPoint in
                        func find(_ v: NSView) -> NSButton? {
                            if let b = v as? NSButton, b.title == "彻底删掉" { return b }
                            for s in v.subviews { if let b = find(s) { return b } }
                            return nil
                        }
                        guard let w = NSApp.modalWindow, let c = w.contentView, let b = find(c) else { return .zero }
                        let r = w.convertToScreen(b.convert(b.bounds, to: nil)); return NSPoint(x: r.midX, y: r.midY)
                    }
                    self.click(p)
                }),
                ("51 小便签「丁戊」：右键删除，最近删除里放回去，应该重新开出来", {
                    guard let w = self.smallWindow(text: "丁戊") else { return }
                    let id = w.id
                    self.pick(self.smallText(w), "删除"); usleep(700_000); self.shoot2(dir: dir, name: "51a")
                    self.pick(self.center(self.mainSpot("tile.\(id)")), "放回去")
                }),
                ("50 打开玻璃放 12 秒（雪还在飘），鼠标动一下，再打字", {
                    self.click(self.menuIcon); usleep(900_000); self.click(self.snowPoint)
                    usleep(12_000_000)
                    self.shoot2(dir: dir, name: "50a"); usleep(1_200_000); self.shoot2(dir: dir, name: "50b")
                    self.move(self.glassPoint); usleep(200_000); self.move(self.snowPoint); usleep(500_000)
                    self.shoot2(dir: dir, name: "50c"); usleep(1_200_000); self.shoot2(dir: dir, name: "50d")
                    self.type("歇完接着写")
                }),
            ]
        } else {
            steps = [
                ("31 重新打开应用后的样子", {}),
                ("32 打开主页", { DispatchQueue.main.sync { self.showMain() } }),
            ]
        }
        var i = 0
        func next() {
            guard i < steps.count else { if part == 2 || part == 4 || part == 5 || part == 6 { NSApp.terminate(nil) }; return }
            let (name, act) = steps[i]
            i += 1
            // 步骤在后台线程里发鼠标键盘事件、等待；主线程照常处理事件，和真人用的时候一样
            DispatchQueue.global().async {
                act()
                usleep(1_600_000)
                DispatchQueue.main.async {
                    self.shoot(dir: dir, name: name)
                    next()
                }
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { next() }
    }

    // 截全屏，并把这一刻的状态写进 scenario.txt
    private func sh(_ c: String) {
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/bin/bash"); p.arguments = ["-c", c]
        try? p.run(); p.waitUntilExit()
    }

    // 一步中间多拍一张
    private func shoot2(dir: String, name: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        p.arguments = ["-x", "\(dir)/scenario_\(name).png"]
        try? p.run(); p.waitUntilExit()
    }

    private func shoot(dir: String, name: String) {
        let file = "\(dir)/scenario_\(name.prefix(2)).png"
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        p.arguments = ["-x", file]
        try? p.run(); p.waitUntilExit()
        var lines = ["== \(name)"]
        lines.append("  雪景玻璃: 显示=\(drop.isShown) 固定=\(drop.motion.pinned) 位置=\(Int(drop.panel.frame.minX)),\(Int(drop.panel.frame.maxY)) 字的透明度=\(UserDefaults.standard.object(forKey: "skyAlpha") ?? "默认") 大小=\(Int(drop.motion.width))x\(Int(drop.motion.cardHeight))")
        lines.append("  正在拖的便签: \(TestSpots.dragging ? "有" : "无")")
        lines.append("  键盘在: \(NSApp.keyWindow === mainWindow ? "主页" : NSApp.keyWindow === drop.panel ? "雪景玻璃" : NSApp.keyWindow == nil ? "没有" : "小便签") 光标=\(NSApp.keyWindow?.firstResponder is NSTextView) 开机启动=\(SMAppService.mainApp.status == .enabled)")
        lines.append("  主页窗口: \(mainWindow?.isVisible == true ? "开着" : "关着")")
        lines.append("  垃圾桶: " + store.trash.map { "「\($0.sky)|\($0.text)」" }.joined(separator: " "))
        for n in store.notes {
            let tag = n.small ? "小便签" : "雪景"
            let cur = n.id == store.currentID ? " [挂在雪景玻璃上]" : ""
            let fl = n.floating ? " [开在最前面]" : ""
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

    // ---- 位置（AppKit 坐标：原点在主屏幕左下角）。从后台线程读窗口位置时，切到主线程读 ----
    func onMain<T>(_ f: () -> T) -> T { Thread.isMainThread ? f() : DispatchQueue.main.sync(execute: f) }
    var menuIcon: NSPoint { onMain { let f = item.button!.window!.frame; return NSPoint(x: f.midX, y: f.midY) } }
    private var cardTop: CGFloat { onMain { drop.panel.frame.maxY - 6 } }
    private var cardLeft: CGFloat { onMain { drop.panel.frame.minX + DropView.margin } }
    var headerDragPoint: NSPoint { NSPoint(x: cardLeft + 60, y: cardTop - 20) }
    // 雪景玻璃边上的一点（离边 4 点）；左右边取雪那一段的高度
    func glassEdge(left: Bool = false, right: Bool = false, bottom: Bool = false) -> NSPoint {
        onMain {
            let c = drop.cardInWindow.offsetBy(dx: drop.panel.frame.minX, dy: drop.panel.frame.minY)
            return NSPoint(x: left ? c.minX + 4 : right ? c.maxX - 6 : c.midX, y: bottom ? c.minY + 6 : c.minY + 40)
        }
    }
    var glassPoint: NSPoint { NSPoint(x: cardLeft + 60, y: cardTop - 58) }
    var snowPoint: NSPoint { NSPoint(x: cardLeft + 60, y: cardTop - onMain { drop.motion.cardHeight } + 40) }

    func smallWindow(text: String) -> FloatNoteWindow? {
        onMain { floats?.windows.values.first { w in store.notes.first { $0.id == w.id }?.text.contains(text) == true } }
    }
    func smallHeader(_ w: FloatNoteWindow) -> NSPoint { onMain { NSPoint(x: w.panel.frame.minX + 50, y: w.panel.frame.maxY - 10 - 10) } }
    func smallText(_ w: FloatNoteWindow) -> NSPoint { onMain { NSPoint(x: w.panel.frame.minX + 50, y: w.panel.frame.maxY - 10 - 34) } }

    // 主页：按钮和便签的真实位置——由各个视图自己报上来（Spots），换算成屏幕坐标
    func mainSpot(_ key: String) -> NSRect {
        onMain {
            guard let w = mainWindow, let r = Spots.rects[key] else { return .zero }
            return NSRect(x: w.frame.minX + r.minX, y: w.frame.maxY - r.maxY, width: r.width, height: r.height)
        }
    }
    func center(_ r: NSRect) -> NSPoint { NSPoint(x: r.midX, y: r.midY) }
    // 第 i 张雪景便签 / 小便签（按主页上的顺序）的 id
    func snowID(_ i: Int) -> UUID? { onMain { let a = store.notes.filter { !$0.small }; return i < a.count ? a[i].id : nil } }
    func smallID(_ i: Int) -> UUID? { onMain { let a = store.notes.filter { $0.small && !$0.isBlank }; return i < a.count ? a[i].id : nil } }

    // ---- 鼠标、键盘（系统事件坐标原点在主屏幕左上角）----
    private func cg(_ p: NSPoint) -> CGPoint { CGPoint(x: p.x, y: (NSScreen.screens.first?.frame.height ?? 0) - p.y) }
    private func post(_ t: CGEventType, _ p: NSPoint, _ b: CGMouseButton = .left) {
        let e = CGEvent(mouseEventSource: nil, mouseType: t, mouseCursorPosition: cg(p), mouseButton: b)
        e?.flags = []   // 不带 ⌘ 等：否则发过 ⌘ 快捷键之后，系统会当成 ⌘ 还按着
        e?.post(tap: .cghidEventTap)
    }
    func move(_ p: NSPoint) { post(.mouseMoved, p) }
    func click(_ p: NSPoint) { post(.mouseMoved, p); usleep(120_000); post(.leftMouseDown, p); usleep(70_000); post(.leftMouseUp, p) }
    var mainBlank: NSPoint { onMain { NSPoint(x: (mainWindow?.frame.minX ?? 0) + 300, y: (mainWindow?.frame.maxY ?? 0) - 60) } }
    // 在 p 右键，用方向键走到叫 title 的那一项，回车
    func pick(_ p: NSPoint, _ title: String) {
        rightClick(p); usleep(700_000)
        let n = onMain { Self.openMenu?.items.filter { !$0.isSeparatorItem && $0.isEnabled }.firstIndex { $0.title == title } }
        guard let n else { Store.trace("菜单里没有「\(title)」 菜单=\(onMain { Self.openMenu?.items.map(\.title) ?? [] })"); key(53); return }
        for _ in 0...n { key(125); usleep(60_000) }
        key(36); usleep(200_000)
    }
    func rightClick(_ p: NSPoint) { post(.mouseMoved, p); usleep(120_000); post(.rightMouseDown, p, .right); usleep(70_000); post(.rightMouseUp, p, .right) }
    func drag(_ a: NSPoint, _ b: NSPoint, slow: Bool = false) {
        post(.mouseMoved, a); usleep(120_000); post(.leftMouseDown, a); usleep(slow ? 400_000 : 120_000)
        let n = slow ? 40 : 12
        for k in 1...n {
            let t = CGFloat(k) / CGFloat(n)
            post(.leftMouseDragged, NSPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)); usleep(slow ? 50_000 : 40_000)
        }
        if slow { usleep(400_000) }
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
                e?.flags = []
                e?.keyboardSetUnicodeString(stringLength: u.count, unicodeString: &u)
                e?.post(tap: .cghidEventTap)
            }
            usleep(50_000)
        }
    }
}

// 测试用：视图把自己在窗口里的位置（左上角为原点）记在这里，场景测试按这个位置去点
enum TestSpots {
    static var dragging = false   // 主页上有没有便签还停在"正在拖"的半透明样子
}
