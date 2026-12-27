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
                ("01 第一次打开应用，什么都不点：玻璃应该自己落下来，光标在雪上", {}),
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
                ("12 点积雪图标收回玻璃，主页右键新建主便签，打字", { self.click(self.menuIcon); usleep(700_000); self.pick(self.mainBlank, "新建主便签"); usleep(800_000); self.type("新的雪景便签") }),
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
                ("01 按 Esc 收回第一次打开时落下来的玻璃；按 ⌥空格，不点任何地方直接打字", { self.key(53); usleep(700_000); self.key(49, flags: .maskAlternate); usleep(900_000); self.type("先打的字") }),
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
                    self.click(NSPoint(x: t.minX + 30, y: t.maxY - 118)); usleep(500_000); self.type("己")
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
            steps = [
                ("61 按 Esc 收回玻璃，在访达里再打开一次应用：玻璃应该落下来", {
                    self.key(53); usleep(700_000)
                    let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/open"); p.arguments = [Bundle.main.bundlePath]
                    try? p.run(); p.waitUntilExit()
                }),
                ("62 主页右键新建小便签 A、B：应该不重叠", {
                    self.key(53); usleep(500_000); DispatchQueue.main.sync { self.showMain() }; usleep(700_000)
                    for s in ["小便签A", "小便签B"] { self.pick(self.mainBlank, "新建小便签"); usleep(1_000_000); self.type(s) }
                }),
                ("63 收回 A，新建 C，再把 A 开出来：应该都不重叠", {
                    guard let a = self.smallWindow(text: "小便签A") else { return }
                    let id = a.id
                    self.pick(self.smallText(a), "收回"); usleep(500_000)
                    self.pick(self.mainBlank, "新建小便签"); usleep(1_000_000); self.type("小便签C"); usleep(500_000)
                    DispatchQueue.main.sync { self.store.setFloating(id, true) }
                }),
                ("64 光标在 C 里按 ⌘W，光标在 A 里按 Esc：应该只剩 B 开着", {
                    self.key(13, flags: .maskCommand); usleep(500_000)
                    if let w = self.smallWindow(text: "小便签A") { self.click(self.smallText(w)); usleep(400_000); self.key(53) }
                }),
                ("65 在 B 上右键删除，按 ⌘Z：B 应该重新开出来", {
                    guard let w = self.smallWindow(text: "小便签B") else { return }
                    self.pick(self.smallText(w), "删除"); usleep(700_000); self.shoot2(dir: dir, name: "65a")
                    self.key(6, flags: .maskCommand)
                }),
                ("66 收回 B，主页右键新建主便签三次：应该只有一张空白的，光标在里面", {
                    if let w = self.smallWindow(text: "小便签B") { self.pick(self.smallText(w), "收回"); usleep(500_000) }
                    for _ in 0..<3 { self.pick(self.mainBlank, "新建主便签"); usleep(700_000) }
                }),
                ("67 写 13 行，点图标打开玻璃：主页上的字应该回到第一行", {
                    self.type("买牛奶和鸡蛋"); for i in 1...12 { self.key(36); self.type("第\(i)行") }
                    usleep(500_000); self.shoot2(dir: dir, name: "67a"); self.click(self.menuIcon)
                }),
                ("68 在主页的字上滚动：应该看见细滚动条", { self.move(self.firstTileText); usleep(200_000); self.wheel(-30); usleep(150_000); self.shoot2(dir: dir, name: "68a"); self.wheel(60); usleep(2_000_000) }),
                ("69 玻璃开着，点主页的字，按 Esc：玻璃应该还在", { self.click(self.firstTileText); usleep(500_000); self.key(53) }),
                ("70 右键第一行的词：应该先选中它，选拷贝", {
                    self.click(self.menuIcon); usleep(500_000)
                    self.rightClick(self.firstTileText); usleep(800_000); self.shoot2(dir: dir, name: "70a"); self.key(53); usleep(400_000)
                    self.click(self.firstTileText); usleep(400_000); self.pick(self.firstTileText, "拷贝")
                }),
                ("71 玻璃上写「要留住的字」，右键删除，按 ⌘Z，接着打字：原来的字应该都在", {
                    self.click(self.menuIcon); usleep(900_000); self.type("要留住的字"); usleep(600_000)
                    self.pick(self.snowPoint, "删除"); usleep(700_000); self.shoot2(dir: dir, name: "71a")
                    self.key(6, flags: .maskCommand); usleep(700_000); self.shoot2(dir: dir, name: "71b")
                    self.click(self.snowPoint); usleep(400_000); self.key(125, flags: .maskCommand); self.type("后来的")
                }),
                ("72 打完字按 ⌘Z：应该是撤销刚打的字", { self.key(6, flags: .maskCommand) }),
                ("73 鼠标移到玻璃最上面那一条：指针应该是小手", {
                    self.move(NSPoint(x: self.headerDragPoint.x + 40, y: self.headerDragPoint.y)); usleep(300_000)
                    self.move(self.headerDragPoint); usleep(600_000)
                    let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture"); p.arguments = ["-x", "-C", "\(dir)/scenario_73a.png"]
                    try? p.run(); p.waitUntilExit()
                }),
                ("74 光标在玻璃里按 ⌘W：玻璃应该收回", { self.click(self.snowPoint); usleep(400_000); self.key(13, flags: .maskCommand) }),
                ("75 新建小便签写一行，点一下最下面的边，再写三行：应该变高", {
                    self.pick(self.mainBlank, "新建小便签"); usleep(1_000_000); self.type("子"); usleep(500_000)
                    if let w = self.smallWindow(text: "子") { self.click(self.smallBottom(w)) }
                    usleep(400_000); for s in ["丑", "寅", "卯"] { self.key(36); self.type(s) }
                }),
                ("76 把小便签的下边往上拖 40", {
                    if let w = self.smallWindow(text: "子") { let p = self.smallBottom(w); self.drag(p, NSPoint(x: p.x, y: p.y + 40)) }
                }),
                ("77 双击小便签最下面的边：应该恢复成四行高", { if let w = self.smallWindow(text: "子") { self.doubleClick(self.smallBottom(w)) } }),
                ("78 玻璃的下边往下拖 60", {
                    self.click(self.menuIcon); usleep(900_000)
                    let p = self.glassEdge(bottom: true); self.drag(p, NSPoint(x: p.x, y: p.y - 60))
                }),
                ("79 双击玻璃最下面的边：应该恢复成拖之前的高", { self.doubleClick(self.glassEdge(bottom: true)) }),
                ("80 点一下玻璃最下面的边，再写三行：应该变高", {
                    usleep(700_000); self.click(self.glassEdge(bottom: true)); usleep(400_000)
                    for s in ["辰", "巳", "午"] { self.key(36); self.type(s) }
                }),
                ("81 主页打开最近删除，按 Esc：应该回到便签", {
                    self.click(self.menuIcon); usleep(500_000)
                    if let w = self.smallWindow(text: "子") { self.pick(self.smallText(w), "删除"); usleep(600_000) }
                    self.pick(self.mainBlank, "最近删除"); usleep(800_000); self.shoot2(dir: dir, name: "81a"); self.key(53)
                }),
                ("82 主页写「甲甲甲」「乙乙」两张，删掉乙再 ⌘Z 放回来，点甲打「丙」，连按 5 次 ⌘Z：乙乙应该还在、还看得见", {
                    for t in ["甲甲甲", "乙乙"] { self.pick(self.mainBlank, "新建主便签"); usleep(800_000); self.type(t); usleep(600_000) }
                    guard let b = self.onMain({ self.store.notes.first { $0.text == "乙乙" }?.id }),
                          let j = self.onMain({ self.store.notes.first { $0.text == "甲甲甲" }?.id }) else { return }
                    let t = self.mainSpot("tile.\(b)"); self.pick(NSPoint(x: t.midX, y: t.maxY - 14), "删除"); usleep(900_000)
                    self.key(6, flags: .maskCommand); usleep(900_000)
                    let r = self.mainSpot("tile.\(j)"); self.click(NSPoint(x: r.minX + 30, y: r.maxY - 118)); usleep(500_000)
                    self.key(125, flags: .maskCommand); self.type("丙"); usleep(600_000)
                    for _ in 0..<5 { self.key(6, flags: .maskCommand); usleep(200_000) }
                }),
                ("83 点乙乙那张，到末尾打「稳」，点主页空白，按 ⌘Z；再点回乙乙按 ⌘Z：应该剩「乙乙」", {
                    guard let b = self.onMain({ self.store.notes.first { $0.text == "乙乙" }?.id }) else { return }
                    let r = self.mainSpot("tile.\(b)"), p = NSPoint(x: r.minX + 30, y: r.maxY - 118)
                    self.click(p); usleep(500_000); self.key(125, flags: .maskCommand); self.type("稳"); usleep(600_000)
                    self.shoot(dir: dir, name: "83a 打完稳")
                    DispatchQueue.main.sync { _ = self.mainWindow?.makeFirstResponder(nil) }; usleep(200_000)
                    self.key(6, flags: .maskCommand); usleep(500_000); self.shoot(dir: dir, name: "83b 光标不在字里按 ⌘Z：应该还是乙乙稳")
                    self.click(p); usleep(500_000); self.key(6, flags: .maskCommand)
                }),
                ("84 玻璃上面写「天」，雪上写「地」，连按 3 次 ⌘Z：天应该还在", {
                    self.click(self.menuIcon); usleep(900_000); self.pick(self.snowPoint, "新建主便签"); usleep(900_000)
                    self.click(self.glassPoint); usleep(400_000); self.type("天"); usleep(500_000)
                    self.click(self.snowPoint); usleep(400_000); self.type("地"); usleep(600_000)
                    for _ in 0..<3 { self.key(6, flags: .maskCommand); usleep(200_000) }
                }),
                ("85 小便签写一段英文：应该是 3 行高（121），下面不空", {
                    self.click(self.menuIcon); usleep(500_000)
                    self.pick(self.mainBlank, "新建小便签"); usleep(1_000_000)
                    self.type("Remember to send the weekly report before dinner and attach the three charts from last week")
                }),
                ("86 接着写到 32 个汉字：应该是 6 行高，最后一行看得见", { self.type("一二三四五六七八九十一二三四五六七八九十一二三四五六七八九十一二") }),
            ]
        } else if part == 7 {
            // 小便签的自动隐藏。每一步都量窗口位置，写进 trace7.txt
            let mid = onMain { NSPoint(x: NSScreen.main!.frame.midX, y: NSScreen.main!.frame.midY + 40) }
            func slideLog(_ t: String, _ name: String) {   // 连着量 12 次位置，每次隔 40 毫秒
                for _ in 0..<12 { if let w = self.smallWindow(text: t) { Store.trace("滑动\(name) x=\(self.onMain { Int(w.panel.frame.minX) })") }; usleep(40_000) }
            }
            func strip(_ t: String) -> NSPoint? {
                self.smallWindow(text: t).map { w in self.onMain {
                    let s = NSScreen.main!.frame, f = w.panel.frame
                    return NSPoint(x: f.midX < s.midX ? s.minX + 3 : s.maxX - 3, y: f.midY)
                } }
            }
            steps = [
                ("01 收回玻璃，打开主页，新建小便签写「买牛奶」，拖到右边", {
                    self.key(53); usleep(700_000)
                    DispatchQueue.main.sync { self.showMain() }; usleep(700_000)
                    self.pick(self.mainBlank, "新建小便签"); usleep(1_000_000); self.type("买牛奶"); usleep(500_000)
                    if let w = self.smallWindow(text: "买牛奶") { let h = self.smallHeader(w); self.drag(h, NSPoint(x: mid.x + 200, y: h.y)) }
                }),
                ("02 在它上面右键，看菜单", { if let w = self.smallWindow(text: "买牛奶") { self.rightClick(self.smallText(w)); usleep(700_000); self.shoot2(dir: dir, name: "02a"); self.key(53) } }),
                ("03 选自动隐藏：马上滑到右边，只露一条", { if let w = self.smallWindow(text: "买牛奶") { self.pick(self.smallText(w), "自动隐藏"); slideLog("买牛奶", "藏") } }),
                ("04 藏着时打字「不该出现」，不能进便签", { self.move(mid); self.type("不该出现") }),
                ("05 鼠标快速路过露出来的地方：不滑出来", { if let p = strip("买牛奶") { self.move(p); usleep(60_000); self.move(mid) } }),
                ("06 鼠标停在露出来的地方：滑出来", { if let p = strip("买牛奶") { self.move(p); slideLog("买牛奶", "出") } }),
                ("07 鼠标移开：滑回去", { self.move(mid); usleep(900_000) }),
                ("08 点一下字，移开：不藏；点桌面：藏。连着 3 次", {
                    guard let w = self.smallWindow(text: "买牛奶") else { return }
                    func at(_ what: String) { Store.trace("\(what) x=\(self.onMain { Int(w.panel.frame.minX) })") }
                    for k in 1...3 {
                        if let p = strip("买牛奶") { self.move(p); usleep(900_000) }
                        self.click(self.smallText(w)); usleep(300_000); self.key(125, flags: .maskCommand); self.type("好"); self.move(mid); usleep(2_500_000); at("第\(k)次写完移开（应该是 764）")
                        self.click(k == 2 ? self.mainBlank : NSPoint(x: 40, y: 400)); usleep(700_000); at("第\(k)次点\(k == 2 ? "主页" : "桌面")（应该是 1006）")
                    }
                    if let p = strip("买牛奶") {
                        self.move(p); usleep(900_000); self.move(mid); usleep(650_000); self.move(p); usleep(1_000_000); at("藏的半路又移回来（应该是 764）")
                        self.move(mid); usleep(1_200_000); at("再移开（应该是 1006）")
                    }
                }),
                ("10 再开一张「第二张」，拖到同样高度，也自动隐藏：两条边不叠在一起", {
                    self.pick(self.mainBlank, "新建小便签"); usleep(1_000_000); self.type("第二张"); usleep(500_000)
                    guard let a = self.smallWindow(text: "买牛奶"), let w = self.smallWindow(text: "第二张") else { return }
                    self.drag(self.smallHeader(w), NSPoint(x: mid.x + 150, y: self.smallHeader(a).y)); usleep(400_000)
                    self.pick(self.smallText(w), "自动隐藏"); usleep(600_000); self.move(mid)
                }),
                ("11 第二张滑出来，拖到屏幕左半边，鼠标移开：藏到左边", {
                    if let p = strip("第二张") { self.move(p); usleep(900_000) }
                    if let w = self.smallWindow(text: "第二张") { let h = self.smallHeader(w); self.drag(h, NSPoint(x: 150, y: h.y - 60)) }
                    self.move(mid); usleep(1_300_000)
                }),
                ("12 第一张滑出来，右键取消自动隐藏，鼠标移开：一直在", {
                    if let p = strip("买牛奶") { self.move(p); usleep(900_000) }
                    if let w = self.smallWindow(text: "买牛奶") { self.rightClick(self.smallText(w)); usleep(700_000); self.shoot2(dir: dir, name: "12a"); self.key(53); usleep(300_000)
                        self.move(mid); usleep(1_300_000); Store.trace("只右键看了菜单，移开后 x=\(self.onMain { Int(w.panel.frame.minX) })（应该是 1006）")
                        if let p = strip("买牛奶") { self.move(p); usleep(900_000) }
                        // 键盘在便签上、但没点过字：拖一下，移开也要藏
                        self.onMain { w.panel.makeKey() }; let h = self.smallHeader(w); self.drag(h, NSPoint(x: h.x - 60, y: h.y)); self.move(mid); usleep(1_300_000)
                        Store.trace("只拖了一下，移开后 x=\(self.onMain { Int(w.panel.frame.minX) })（应该是 1006）")
                        if let p = strip("买牛奶") { self.move(p); usleep(900_000) }
                        self.pick(self.smallText(w), "取消自动隐藏") }
                    self.move(mid); usleep(1_500_000)
                }),
                ("13 第一张再开自动隐藏，按右键菜单收回第二张，从主页重新开：先露出来再藏", {
                    if let w = self.smallWindow(text: "买牛奶") { self.pick(self.smallText(w), "自动隐藏"); usleep(500_000) }
                    if let p = strip("第二张") { self.move(p); usleep(900_000) }
                    if let w = self.smallWindow(text: "第二张") { self.pick(self.smallText(w), "收回"); usleep(700_000) }
                    guard let id = self.onMain({ self.store.notes.first { $0.text == "第二张" }?.id }) else { return }
                    self.pick(self.center(self.mainSpot("tile.\(id)")), "开在最前面"); usleep(500_000)
                    self.shoot2(dir: dir, name: "13a"); self.move(mid); usleep(2_500_000)
                }),
            ]
        } else if part == 8 {
            steps = [
                ("81 重新打开应用：两张还藏在原来的边上", { usleep(800_000) }),
                ("82 鼠标停到左边那条上：滑出来", {
                    if let w = self.smallWindow(text: "第二张") { self.move(self.onMain { NSPoint(x: NSScreen.main!.frame.minX + 2, y: w.panel.frame.midY) }); usleep(900_000) }
                }),
                ("83 鼠标移开：滑回去；按 Esc：两张都还在", {
                    self.move(self.onMain { NSPoint(x: NSScreen.main!.frame.midX, y: NSScreen.main!.frame.midY) }); usleep(1_200_000); self.key(53); usleep(500_000)
                }),
            ]
        } else if part == 9 {
            // 小便签里的图片
            func put(_ w: Int, _ h: Int, _ c: NSColor, text: String? = nil) {   // 往剪贴板里放一张带对角线的图片
                self.onMain {
                    let r = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
                    NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: r)
                    c.setFill(); NSRect(x: 0, y: 0, width: w, height: h).fill()
                    NSColor.white.setStroke(); let b = NSBezierPath(); b.lineWidth = 8; b.move(to: .zero); b.line(to: NSPoint(x: w, y: h)); b.stroke()
                    NSGraphicsContext.restoreGraphicsState()
                    let pb = NSPasteboard.general; pb.clearContents()
                    pb.setData(r.representation(using: .png, properties: [:])!, forType: .png)
                    if let text { pb.setString(text, forType: .string) }
                }
            }
            func pic(_ i: Int, _ where_: String) -> NSPoint? {
                self.onMain {
                    guard let n = self.store.notes.first(where: { ($0.pics?.count ?? 0) > i }), let r = Spots.rects["\(where_).\(n.id).\(n.pics![i])"] else { return nil }
                    guard let w = where_ == "tilepic" ? self.mainWindow : self.floats?.windows[n.id]?.panel else { return nil }
                    return NSPoint(x: w.frame.minX + r.midX, y: w.frame.maxY - r.midY)
                }
            }
            steps = [
                ("01 新建小便签写「看图」，剪贴板放 800x500 的图，按 ⌘V", {
                    self.key(53); usleep(700_000); DispatchQueue.main.sync { self.showMain() }; usleep(700_000)
                    self.pick(self.mainBlank, "新建小便签"); usleep(1_000_000); self.type("看图"); usleep(500_000)
                    put(800, 500, .systemBlue); self.key(9, flags: .maskCommand)
                }),
                ("02 接着打字，字还在进便签", { self.type("一二"); usleep(500_000) }),
                ("03 再按 ⌘V 贴一张小图，马上按 ⌘Z：应该只剩 1 张", { put(60, 40, .systemRed); self.key(9, flags: .maskCommand); usleep(700_000); self.shoot2(dir: dir, name: "03a"); self.key(6, flags: .maskCommand) }),
                ("04 剪贴板里有图也有字：贴的是字「表格」", { put(60, 40, .systemRed, text: "表格"); self.key(9, flags: .maskCommand); usleep(500_000) }),
                ("05 右键图片，看菜单；选拷贝图片", {
                    self.onMain { NSPasteboard.general.clearContents() }
                    guard let p = pic(0, "floatpic") else { Store.trace("没找到图片的位置"); return }
                    self.rightClick(p); usleep(700_000); self.shoot2(dir: dir, name: "05a"); self.key(53); usleep(300_000)
                    self.pick(p, "拷贝图片"); usleep(400_000)
                    let s = self.onMain { NSPasteboard.general.data(forType: .png).flatMap { NSBitmapImageRep(data: $0) }.map { "\($0.pixelsWide)x\($0.pixelsHigh)" } ?? "没有" }
                    Store.trace("拷贝出来的图片 \(s)（应该是 800x500）")
                }),
                ("06 字上右键选粘贴，把刚拷贝的图片贴进来：2 张", { if let w = self.smallWindow(text: "看图") { self.pick(self.smallText(w), "粘贴") } }),
                ("07 拖矮便签，看字和图片", { if let w = self.smallWindow(text: "看图") { let b = self.smallBottom(w); self.drag(b, NSPoint(x: b.x, y: b.y + 120)) } }),
                ("08 高度拖过以后再贴一张：便签变高，图片看得见", { if let w = self.smallWindow(text: "看图") { self.click(self.smallText(w)); put(300, 300, .systemGreen); self.key(9, flags: .maskCommand) } }),
                ("09 主页里右键第一张图，删除图片：2 张；便签放到最左边好看清", {
                    if let w = self.smallWindow(text: "看图") { let h = self.smallHeader(w); self.drag(h, NSPoint(x: 700, y: 690)) }; usleep(500_000)
                    self.click(self.mainBlank); usleep(400_000)
                    if let p = pic(0, "tilepic") { self.pick(p, "删除图片") } else { Store.trace("主页没找到图片的位置") }
                }),
                ("10 雪景玻璃里按 ⌘V：不进去图片", { self.click(self.menuIcon); usleep(900_000); self.click(self.snowPoint); self.key(9, flags: .maskCommand); usleep(500_000); self.key(53) }),
                ("11 新建一张小便签只贴图、不写字，按 Esc 收回：主页里还在", {
                    self.pick(self.mainBlank, "新建小便签"); usleep(1_000_000); self.key(9, flags: .maskCommand); usleep(700_000); self.key(53)
                }),
            ]
        } else if part == 14 {
            // 两块屏幕：便签藏在两块屏幕相接的那条边上
            func both(_ n: String) {
                let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
                p.arguments = ["-x", "\(dir)/two_\(n)_a.png", "\(dir)/two_\(n)_b.png"]; try? p.run(); p.waitUntilExit()
            }
            func at(_ t: String, _ what: String) { if let w = self.smallWindow(text: t) { Store.trace("\(what) \(self.onMain { w.panel.frame.integral })") } }
            let a = onMain { NSScreen.screens[0].frame }, b = onMain { NSScreen.screens.count > 1 ? NSScreen.screens[1].frame : .zero }
            Store.trace("屏幕 \(onMain { NSScreen.screens.map(\.frame) })")
            let line = b.minX > a.minX ? b.minX : a.minX     // 两块屏幕相接的那条线
            let inA: CGFloat = b.minX > a.minX ? -1 : 1      // 第一块屏幕在线的哪边
            let y = max(a.minY, b.minY) + 420
            func run(_ t: String, _ side: CGFloat, _ start: NSPoint) {   // side：便签在线的哪边
                self.pick(self.mainBlank, "新建小便签"); usleep(1_000_000); self.type(t); usleep(500_000)
                guard let w = self.smallWindow(text: t) else { return }
                self.drag(self.smallHeader(w), start, slow: true); usleep(500_000); at(t, "\(t) 拖好")
                self.pick(self.smallText(w), "自动隐藏"); usleep(800_000); at(t, "\(t) 藏好"); both("\(t)1")
                self.move(NSPoint(x: line + side * 4, y: self.onMain { w.panel.frame.midY })); usleep(900_000); at(t, "\(t) 滑出来"); both("\(t)2")
                self.move(NSPoint(x: line - side * 60, y: y)); usleep(1_200_000); at(t, "\(t) 鼠标去了另一块屏幕")
            }
            steps = [
                ("01 打开主页", { self.key(53); usleep(700_000); DispatchQueue.main.sync { self.showMain() } }),
                ("02 第一块屏幕上的便签", { run("一", inA, NSPoint(x: line + inA * 230 - 100, y: y)) }),
                ("03 第二块屏幕上的便签", { run("二", -inA, NSPoint(x: line - inA * 230 - 100, y: y + 150)) }),
            ]
        } else if part == 13 {
            // 环境变量 WORD 是这次写的字，LIVE 是写完再开多少秒才退出
            let env = ProcessInfo.processInfo.environment
            steps = [("13 新建主便签写一段，过一会儿退出", {
                if self.onMain({ NSApp.modalWindow != nil }) { self.shoot2(dir: dir, name: "13提示"); self.key(36); usleep(700_000) }
                self.onMain { if !self.drop.isShown { self.toggleDrop() } }; usleep(900_000)
                self.onMain { NSApp.activate(ignoringOtherApps: true); self.newSnowOnGlass() }; usleep(700_000)
                self.type(env["WORD"] ?? "字"); usleep(900_000)
                usleep(UInt32((Double(env["LIVE"] ?? "1") ?? 1) * 1_000_000))
                DispatchQueue.main.async { NSApp.terminate(nil) }
            })]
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
                ("42 打开主页，把小便签「最后一句」拖到右下角", {
                    DispatchQueue.main.sync { self.showMain() }; usleep(700_000)
                    if let w = self.smallWindow(text: "最后一句") { self.drag(self.smallHeader(w), NSPoint(x: 820, y: 170)) }
                }),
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
                    // 关掉旧版本在这台测试机上打开的开机时启动：下一条轨迹里应该一直是关着的
                    try? SMAppService.mainApp.unregister()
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
            guard i < steps.count else { if part == 2 || part == 4 || part == 5 || (6...9).contains(part) || part == 14 { NSApp.terminate(nil) }; return }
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
        lines.append("  在看最近删除=\(store.binOpen)")
        lines.append("  剪贴板:「\(NSPasteboard.general.string(forType: .string) ?? "")」 开机时启动=\(SMAppService.mainApp.status == .enabled) 键盘在\(NSApp.keyWindow === mainWindow ? "主页" : NSApp.keyWindow === drop.panel ? "雪景玻璃" : NSApp.keyWindow == nil ? "别处" : "小便签")")
        lines.append("  主页窗口: \(mainWindow?.isVisible == true ? "开着" : "关着")")
        lines.append("  垃圾桶: " + store.trash.map { "「\($0.sky)|\($0.text)」" }.joined(separator: " "))
        // 框里看见的字：应该和下面存着的一样
        for (name, w) in [("主页", mainWindow), ("雪景玻璃", drop.panel as NSWindow)] {
            lines.append("  \(name)框里: " + (w?.contentView?.textViews.map { "「\($0.string.replacingOccurrences(of: "\n", with: "⏎"))」" }.joined() ?? ""))
        }
        for n in store.notes {
            let tag = n.small ? "小便签" : "雪景"
            let cur = n.id == store.currentID ? " [挂在雪景玻璃上]" : ""
            let fl = n.floating ? " [开在最前面]" : ""
            let one = { (s: String) in s.replacingOccurrences(of: "\n", with: "⏎") }
            lines.append("  No.\(n.seq) \(tag)\(cur)\(fl) 图片=\(n.pics?.count ?? 0) 雪/字=「\(one(n.text))」 玻璃=「\(one(n.sky))」")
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
    // 主页第一张主便签，雪上第一行的第一个词
    var firstTileText: NSPoint {
        guard let id = onMain({ store.shown(small: false).first?.id }) else { return .zero }
        let t = mainSpot("tile.\(id)")
        return NSPoint(x: t.minX + 22, y: t.maxY - 122)
    }
    func wheel(_ dy: Int32) { CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: dy, wheel2: 0, wheel3: 0)?.post(tap: .cghidEventTap) }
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
    func smallBottom(_ w: FloatNoteWindow) -> NSPoint { onMain { NSPoint(x: w.panel.frame.midX, y: w.panel.frame.minY + 14) } }
    func doubleClick(_ p: NSPoint) {
        post(.mouseMoved, p); usleep(120_000)
        for n in 1...2 {
            for t in [CGEventType.leftMouseDown, .leftMouseUp] {
                let e = CGEvent(mouseEventSource: nil, mouseType: t, mouseCursorPosition: cg(p), mouseButton: .left)
                e?.flags = []; e?.setIntegerValueField(.mouseEventClickState, value: Int64(n)); e?.post(tap: .cghidEventTap); usleep(50_000)
            }
        }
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
