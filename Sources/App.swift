import AppKit
import SwiftUI
import Combine
import ServiceManagement
import Carbon

@main
enum Main {
    static var delegate: AppDelegate?

    static func main() {
        let app = NSApplication.shared
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--snapshot"), i + 1 < args.count {
            app.setActivationPolicy(.accessory)
            Snapshot.run(dir: args[i + 1])
            return
        }
        let d = AppDelegate()
        delegate = d
        app.delegate = d
        app.setActivationPolicy(.accessory)
        app.run()
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    let store = Store(demo: CommandLine.arguments.contains("--demo"))   // --demo：测试机上用示例便签
    var item: NSStatusItem!
    var drop: DropController!
    var mainWindow: NSWindow?
    var hotKey: HotKey?
    var floats: FloatNotesManager?
    let mainVisible = WindowVisibility()
    var sub: AnyCancellable?

    // 退出前：让每个正在打字的地方把字写回便签，再马上存盘，刚打的字不会丢
    func applicationWillTerminate(_ n: Notification) {
        NotificationCenter.default.post(name: .snowFlush, object: nil)
        store.saveNow()
    }

    func applicationDidFinishLaunching(_ n: Notification) {
        NSApp.mainMenu = Self.makeMainMenu()

        // 点到一个还没拿到键盘的窗口（玻璃、小便签、主页）：先让它拿到键盘，再处理这一下点击。
        // 不这样的话，文字框会把第一下点击只当成"叫醒窗口"，光标不进去，接着打的字就丢了
        firstClickMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] e in
            if let self, let w = e.window, !w.isKeyWindow, w is KeyPanel || w === self.mainWindow {
                if w === self.mainWindow { NSApp.activate(ignoringOtherApps: true) }
                w.makeKey()
            }
            return e
        }

        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let b = item.button {
            b.target = self
            b.action = #selector(clicked(_:))
            b.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        drop = DropController(store: store, openMain: { [weak self] in
            self?.showMain()   // 玻璃留在原处，不收
        }, newFloat: { [weak self] in self?.newSmallNote() })
        updateIcon(nudge: false)
        // 便签每变一次都会到这里；只有"有没有没做完的当前事项"真的变了，才重画图标
        sub = store.objectWillChange.sink { [weak self] _ in
            DispatchQueue.main.async {
                guard let self else { return }
                if self.isLit != self.shownLit { self.updateIcon(nudge: false) }
            }
        }

        // ⌥空格：在任何地方按一下，玻璃落下来、光标已经在雪里；再按一下收回去
        // 钉在桌面上的便签：按便签里记下的状态打开，之后跟着便签的变化开 / 关
        floats = FloatNotesManager(store: store)

        hotKey = HotKey(keyCode: UInt32(kVK_Space), modifiers: UInt32(optionKey)) { [weak self] in
            self?.toggleDrop(focusTitle: true)
        }

        // 上次钉在桌面上的玻璃，打开应用时直接出现在原来的位置
        if drop.motion.pinned {
            DispatchQueue.main.async { self.toggleDrop() }
        }

        // 第一次打开时，自动设成开机启动
        if !UserDefaults.standard.bool(forKey: "didSetupLogin") {
            UserDefaults.standard.set(true, forKey: "didSetupLogin")
            try? SMAppService.mainApp.register()
        }

        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--scenario"), i + 1 < args.count { runScenario(part: 1, dir: args[i + 1]) }
        if let i = args.firstIndex(of: "--scenario2"), i + 1 < args.count { runScenario(part: 2, dir: args[i + 1]) }
        if let i = args.firstIndex(of: "--scenario3"), i + 1 < args.count { runScenario(part: 3, dir: args[i + 1]) }
        if args.contains("--film") { runScenario(part: 5, dir: "/tmp/film") }
        if let i = args.firstIndex(of: "--scenario4"), i + 1 < args.count { runScenario(part: 4, dir: args[i + 1]) }

        if CommandLine.arguments.contains("--demo") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.toggleDrop() }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { self.drop.hoverHeaderForDemo() }  // 演示：鼠标移到玻璃顶上
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) { self.drop.clickPlusForDemo() }      // 演示：用鼠标真的点一次 +
            DispatchQueue.main.asyncAfter(deadline: .now() + 6) { self.showMain() }
        }
    }

    // 有当前便签、而且上面写了字，图标上方就飘着三粒雪
    var isLit: Bool { !(store.current?.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true) }
    var shownLit: Bool?

    // 雪景玻璃上的 +：新建一张空白便签钉到桌面上，光标放进去；没钉住的雪景玻璃先收回去
    private var firstClickMonitor: Any?

    func newSmallNote() {
        if !drop.motion.pinned { drop.retract() }
        store.newFloatingNote()
    }

    func updateIcon(nudge: Bool) {
        let lit = isLit
        shownLit = lit
        item.button?.image = Icon.make(lit: lit, nudge: nudge)
    }

    @objc func clicked(_ sender: Any?) {
        Store.trace("clicked type=\(NSApp.currentEvent?.type.rawValue ?? 0) shown=\(drop.isShown)")
        if NSApp.currentEvent?.type == .rightMouseUp {
            showMenu()
        } else {
            toggleDrop()
        }
    }

    // 点一下：图标上的三粒雪往下落一点，0.18 秒后回原位；玻璃落下来或升回去。
    func toggleDrop(focusTitle: Bool = false) {
        updateIcon(nudge: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { self.updateIcon(nudge: false) }
        if drop.isShown {
            drop.retract()
        } else if let b = item.button, let w = b.window {
            drop.show(below: w.convertToScreen(b.convert(b.bounds, to: nil)), focusTitle: focusTitle)
        }
    }

    func showMenu() {
        let m = NSMenu()
        let open = NSMenuItem(title: "打开便签主页", action: #selector(openMain), keyEquivalent: "")
        open.target = self
        m.addItem(open)
        let login = NSMenuItem(title: "开机时启动", action: #selector(toggleLogin), keyEquivalent: "")
        login.target = self
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        m.addItem(login)
        m.addItem(.separator())
        m.addItem(NSMenuItem(title: "退出", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        item.menu = m
        item.button?.performClick(nil)
        item.menu = nil
    }

    @objc func openMain() { showMain() }

    @objc func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            NSSound.beep()
        }
    }

    func showMain() {
        if mainWindow == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 820, height: 600),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                             backing: .buffered, defer: false)
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
            w.title = "便签"
            w.isReleasedWhenClosed = false
            w.backgroundColor = .clear
            w.isOpaque = false
            w.appearance = NSAppearance(named: .darkAqua)
            w.contentView = FirstClickHostingView(rootView: MainView(store: store, visibility: mainVisible)
                .environment(\.colorScheme, .dark))
            // 窗口被别的窗口完全挡住、缩进程序坞或关掉时，macOS 会把 occlusionState 里的 .visible 去掉，雪就停下
            NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification,
                                                   object: w, queue: .main) { [weak self, weak w] _ in
                self?.mainVisible.visible = w?.occlusionState.contains(.visible) ?? false
            }
            // 和雪景玻璃一样：离开主页时拿掉光标，回来点哪张就写哪张
            NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: w, queue: .main) { [weak w] _ in
                w?.makeFirstResponder(nil)
            }
            w.center()
            w.setFrameAutosaveName("SnowNoteMain")
            mainWindow = w
        }
        NSApp.activate(ignoringOtherApps: true)
        mainWindow?.makeKeyAndOrderFront(nil)
    }

    // 没有主菜单的话，⌘C / ⌘V / ⌘Z 在输入框里都不起作用，所以补一个看不见的主菜单。
    static func makeMainMenu() -> NSMenu {
        let main = NSMenu()
        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(NSMenuItem(title: "退出", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        appItem.submenu = appMenu
        main.addItem(appItem)

        let editItem = NSMenuItem()
        let edit = NSMenu(title: "编辑")
        edit.addItem(NSMenuItem(title: "撤销", action: Selector(("undo:")), keyEquivalent: "z"))
        let redo = NSMenuItem(title: "重做", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(redo)
        edit.addItem(.separator())
        edit.addItem(NSMenuItem(title: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x"))
        edit.addItem(NSMenuItem(title: "拷贝", action: #selector(NSText.copy(_:)), keyEquivalent: "c"))
        edit.addItem(NSMenuItem(title: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v"))
        edit.addItem(NSMenuItem(title: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"))
        editItem.submenu = edit
        main.addItem(editItem)

        let winItem = NSMenuItem()
        let win = NSMenu(title: "窗口")
        win.addItem(NSMenuItem(title: "关闭", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w"))
        winItem.submenu = win
        main.addItem(winItem)
        return main
    }
}

final class KeyPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

// 管那块落下来的玻璃所在的透明小窗：放在积雪图标正下方，落下来 / 升回去。
final class DropController {
    let store: Store
    let motion = DropMotion()
    let panel: KeyPanel
    var host: NSHostingView<AnyView>!
    private(set) var isShown = false
    private var clickMonitor: Any?
    private var keyMonitor: Any?
    private var anchor: NSRect = .zero
    private var subs: [AnyCancellable] = []
    private var pendingLayout: DispatchWorkItem?
    // 钉住时玻璃左上角在屏幕上的位置（存在 UserDefaults 里，下次打开还在那里）
    private var pinnedTopLeft: NSPoint?
    private var mouseMonitor: Any?
    // 没钉住时，窗口左边离积雪图标中线多远；没拖过左右边就是 nil（玻璃正对着图标居中）
    private var dropOffset: CGFloat? = (UserDefaults.standard.object(forKey: "glassOffset") as? Double).map { CGFloat($0) }

    init(store: Store, openMain: @escaping () -> Void, newFloat: @escaping () -> Void = {}) {
        self.store = store
        panel = KeyPanel(contentRect: NSRect(x: 0, y: 0, width: 340, height: 300),
                         styleMask: [.borderless, .nonactivatingPanel],
                         backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isMovable = true
        panel.hidesOnDeactivate = false

        // 钉住的玻璃被拖到新位置后，记下位置
        NotificationCenter.default.addObserver(forName: NSWindow.didMoveNotification, object: panel, queue: .main) { [weak self] _ in
            guard let self, self.motion.pinned else { return }
            self.pinnedTopLeft = NSPoint(x: self.panel.frame.minX, y: self.panel.frame.maxY)
            self.savePosition()
        }

        // 去别的窗口打字时，把光标从玻璃上拿掉（字当场存好）。
        // 不拿掉的话，回来点玻璃上的字，系统会先把光标放回原来的雪上，点的位置就不算数了
        NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: panel, queue: .main) { [weak self] _ in
            self?.motion.editing = false
            self?.panel.makeFirstResponder(nil)
        }

        let d = UserDefaults.standard
        if motion.pinned, d.object(forKey: "pinnedX") != nil {
            pinnedTopLeft = NSPoint(x: d.double(forKey: "pinnedX"), y: d.double(forKey: "pinnedY"))
        }
        panel.level = motion.pinned ? .floating : .statusBar

        let root = DropView(store: store, motion: motion,
                            onRetract: { [weak self] in self?.retract() },
                            onOpenMain: openMain,
                            onTogglePin: { [weak self] in self?.togglePin() },
                            onNewFloat: newFloat)
            .environment(\.colorScheme, .dark)
        host = FirstClickHostingView(rootView: AnyView(root))
        panel.contentView = host

        // 便签变了时重新量玻璃的高度；只在玻璃显示时量，连续变化只量最后一次
        subs.append(store.objectWillChange.sink { [weak self] _ in self?.scheduleRelayout() })
    }

    private func scheduleRelayout() {
        guard isShown else { return }
        pendingLayout?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.relayout() }
        pendingLayout = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05, execute: w)
    }

    static func measureCard(_ store: Store, _ motion: DropMotion) -> CGFloat {
        let v = NSHostingView(rootView: CardView(store: store, motion: motion, onOpenMain: {}, glass: false, time: 0)
            .environment(\.colorScheme, .dark))
        return ceil(v.fittingSize.height)
    }

    // 没钉住：玻璃挂在积雪图标正下方。钉住：玻璃左上角留在钉住的位置。
    func relayout() {
        let h = motion.fixedHeight ?? Self.measureCard(store, motion)   // 高度拖过就用拖成的，不用量
        if abs(h - motion.cardHeight) > 0.5 { motion.cardHeight = h }
        host.layoutSubtreeIfNeeded()
        let size = NSSize(width: motion.width + DropView.margin * 2, height: h + 6 + DropView.margin * 2)
        if motion.pinned, let tl = pinnedTopLeft {
            panel.setFrame(NSRect(x: tl.x, y: tl.y - size.height, width: size.width, height: size.height), display: true)
            return
        }
        var x = anchor.midX + (dropOffset ?? -size.width / 2)
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(anchor.origin) }) ?? NSScreen.main {
            let f = screen.frame
            x = min(max(x, f.minX + 4), f.maxX - size.width - 4)
        }
        panel.setFrame(NSRect(x: x, y: anchor.minY - size.height, width: size.width, height: size.height),
                       display: true)
    }

    // 玻璃在窗口里的外框（窗口左下角为原点）
    var cardInWindow: NSRect {
        NSRect(x: DropView.margin, y: DropView.margin * 2, width: motion.width, height: panel.frame.height - 6 - DropView.margin * 2)
    }

    // 拖边：拖哪条边，哪条边跟着鼠标走，对面那条边不动；最上面一直不动。松手后记住
    private func resize(_ edge: ResizeEdge, _ down: NSEvent) {
        let w0 = motion.width, h0 = motion.cardHeight, f0 = panel.frame
        let screen = (panel.screen ?? NSScreen.main)?.visibleFrame ?? f0
        // 没钉住时不让它拖出屏幕（留 4 点）
        let maxW = motion.pinned ? 900 : w0 + (edge.left ? f0.minX - screen.minX - 4 : screen.maxX - 4 - f0.maxX)
        let maxH = max(CardView.minHeight, f0.maxY - screen.minY - 6)
        panel.trackResize(from: down) { dx, dy in
            if edge.left || edge.right {
                let w = min(max(w0 + (edge.left ? -dx : dx), CardView.minWidth), max(maxW, CardView.minWidth))
                self.motion.width = w.rounded()
                let x = edge.left ? f0.maxX - self.motion.width - DropView.margin * 2 : f0.minX
                if self.motion.pinned { self.pinnedTopLeft = NSPoint(x: x, y: f0.maxY) } else { self.dropOffset = x - self.anchor.midX }
            }
            if edge.bottom { self.motion.fixedHeight = min(max(h0 - dy, CardView.minHeight), maxH).rounded() }
            self.relayout()
        }
        motion.saveSize()
        if motion.pinned { savePosition() } else if let o = dropOffset { UserDefaults.standard.set(Double(o), forKey: "glassOffset") }
    }

    func show(below rect: NSRect, focusTitle: Bool = false) {
        Store.trace("show")
        anchor = rect
        motion.pull = 0
        motion.drag = 0
        motion.visible = true
        relayout()
        NSApp.activate(ignoringOtherApps: true)   // 切到前台：鼠标悬停、键盘都只认这块玻璃
        panel.orderFrontRegardless()
        panel.makeKey()
        isShown = true
        DispatchQueue.main.async {
            withAnimation(.spring(response: 0.6, dampingFraction: 0.78)) { self.motion.pull = 1 }
            // 快停住时，雪面鼓一下，再晃两下停稳
            if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.26) {
                    withAnimation(.easeOut(duration: 0.12)) { self.motion.settle = 0.07 }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                        withAnimation(.spring(response: 0.38, dampingFraction: 0.38)) { self.motion.settle = 0 }
                    }
                }
            }
            if focusTitle { self.motion.focusTick += 1 }
        }
        if !motion.pinned { addClickMonitor() }
        if mouseMonitor == nil {
            // 按住玻璃顶上日期那一行拖：整块玻璃跟着走，放到哪里都行。没钉住时，一拖就钉住。
            mouseMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown, handler: { [weak self] e in
                guard let self, e.window === self.panel else { return e }
                let p = e.locationInWindow
                if let edge = ResizeEdge.at(p, card: self.cardInWindow) { self.resize(edge, e); return nil }
                let cardTop = self.panel.frame.height - 6
                let left = DropView.margin
                let inHeader = p.y <= cardTop && p.y >= cardTop - 44
                    && p.x >= left && p.x <= left + self.motion.width - CardView.buttonsWidth   // 右边那几个按钮不算
                guard inHeader, !self.motion.adjusting else { return e }   // 滑杆出现时，这一条先让给滑杆
                // 自己跟着鼠标挪玻璃（系统的 performDrag 不等松手就返回，没法知道最后往哪推了）
                let wasPinned = self.motion.pinned
                let start = self.panel.screenPoint(e), origin = self.panel.frame.origin
                self.panel.trackEvents(matching: [.leftMouseDragged, .leftMouseUp], timeout: NSEvent.foreverDuration,
                                       mode: .eventTracking) { ev, stop in
                    guard let ev else { return }
                    if ev.type == .leftMouseUp { stop.pointee = true; return }
                    let p = NSEvent.mouseLocation
                    self.panel.setFrameOrigin(NSPoint(x: origin.x + p.x - start.x, y: origin.y + p.y - start.y))
                }
                let end = NSEvent.mouseLocation
                let dx = end.x - start.x, dy = end.y - start.y
                if !wasPinned {
                    if dy > 30 && abs(dx) < 120 {
                        // 没钉住时往上推（推向菜单栏）：放回原处，收回去
                        self.panel.setFrameOrigin(origin)
                        self.retract()
                    } else if abs(dx) + abs(dy) > 4 {
                        self.togglePin()   // 拖到了别处：就钉在那里
                    }
                } else {
                    self.savePosition()
                }
                return nil
            })
        }
        if keyMonitor == nil {
            keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { [weak self] e in
                guard let self else { return e }
                if e.keyCode == 53 {   // Esc：没钉住 → 直接把玻璃收回去（字已经存好）；钉住了 → 只把光标移出来
                    if !self.motion.pinned { self.retract() } else { self.motion.editing = false; self.panel.makeFirstResponder(nil) }
                    return nil
                }
                return e
            })
        }
    }

    // 演示用：把鼠标移到玻璃顶上那一条（三个按钮所在的地方）
    func hoverHeaderForDemo() {
        let x = panel.frame.minX + DropView.margin + motion.width - 60
        let y = panel.frame.maxY - 6 - 25
        let screenH = NSScreen.screens.first?.frame.height ?? 0
        CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: CGPoint(x: x, y: screenH - y),
                mouseButton: .left)?.post(tap: .cghidEventTap)
    }

    // 演示用：算出 + 按钮在屏幕上的位置，用系统鼠标事件真的点一下（按下、松开）
    func clickPlusForDemo() {
        let left = panel.frame.minX + DropView.margin
        let top = panel.frame.maxY - 6
        // + 是右上角三个按钮里最左边那个：右边距 16，按钮 24 宽、间隔 8
        let x = left + motion.width - 16 - 24 * 3 - 8 * 2 + 12
        let y = top - 13 - 12
        // 系统鼠标事件的坐标原点在主屏幕左上角，y 向下
        let screenH = NSScreen.screens.first?.frame.height ?? 0
        let pt = CGPoint(x: x, y: screenH - y)
        for type in [CGEventType.mouseMoved, .leftMouseDown, .leftMouseUp] {
            CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: pt, mouseButton: .left)?.post(tap: .cghidEventTap)
            usleep(60_000)
        }
    }

    // 点到玻璃外面的地方就收回去（钉住时不加）
    private func addClickMonitor() {
        guard clickMonitor == nil else { return }
        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            self?.retract()
        }
    }

    private func removeClickMonitor() {
        if let m = clickMonitor { NSEvent.removeMonitor(m) }
        clickMonitor = nil
    }

    func retract() {
        Store.trace("retract isShown=\(isShown)")
        guard isShown else { return }
        motion.adjusting = false
        motion.editing = false
        panel.makeFirstResponder(nil)   // 交出键盘：收回去以后，打的字不会再进这块看不见的玻璃
        panel.resignKey()
        isShown = false
        removeClickMonitor()
        if let m = keyMonitor { NSEvent.removeMonitor(m) }
        keyMonitor = nil
        if let m = mouseMonitor { NSEvent.removeMonitor(m) }
        mouseMonitor = nil
        withAnimation(.easeIn(duration: 0.26)) {
            motion.pull = 0
            motion.drag = 0
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            if !self.isShown {
                self.panel.orderOut(nil)
                self.motion.visible = false
            }
        }
    }

    // 图钉：钉住时记下玻璃现在的位置，浮到所有窗口上面，不再因为点别处而收回；取消时回到积雪图标下方。
    func togglePin() {
        motion.pinned.toggle()
        let d = UserDefaults.standard
        d.set(motion.pinned, forKey: "pinned")
        if motion.pinned {
            pinnedTopLeft = NSPoint(x: panel.frame.minX, y: panel.frame.maxY)
            savePosition()
            panel.level = .floating
            removeClickMonitor()
        } else {
            pinnedTopLeft = nil
            panel.level = .statusBar
            relayout()
            if isShown { addClickMonitor() }
        }
    }

    private func savePosition() {
        guard let tl = pinnedTopLeft else { return }
        UserDefaults.standard.set(Double(tl.x), forKey: "pinnedX")
        UserDefaults.standard.set(Double(tl.y), forKey: "pinnedY")
    }
}

// 菜单栏图标：一道又宽又薄的积雪台面。
// lit = 有没做完的当前事项时，台面上方飘着三粒雪；没有时只剩台面。nudge = 刚被点了一下，三粒雪往下落一点。
enum Icon {
    static func make(lit: Bool, nudge: Bool) -> NSImage {
        let img = NSImage(size: NSSize(width: 22, height: 16), flipped: true) { _ in
            NSColor.black.setFill()

            if lit {
                let d: CGFloat = nudge ? 1.8 : 0
                NSBezierPath(ovalIn: NSRect(x: 4.2, y: 1.6 + d, width: 1.9, height: 1.9)).fill()
                NSBezierPath(ovalIn: NSRect(x: 10.8, y: 0.4 + d, width: 1.5, height: 1.5)).fill()
                NSBezierPath(ovalIn: NSRect(x: 16.4, y: 3.0 + d, width: 1.7, height: 1.7)).fill()
            }

            // 雪：薄薄一层，顶边轻轻起伏，两头圆
            let snow = NSBezierPath()
            snow.move(to: NSPoint(x: 1.2, y: 12.3))
            snow.curve(to: NSPoint(x: 3.4, y: 9.2), controlPoint1: NSPoint(x: 0.6, y: 10.6), controlPoint2: NSPoint(x: 1.8, y: 9.3))
            snow.curve(to: NSPoint(x: 10.0, y: 8.7), controlPoint1: NSPoint(x: 5.6, y: 9.0), controlPoint2: NSPoint(x: 7.8, y: 8.5))
            snow.curve(to: NSPoint(x: 16.2, y: 9.0), controlPoint1: NSPoint(x: 12.2, y: 8.9), controlPoint2: NSPoint(x: 14.2, y: 9.3))
            snow.curve(to: NSPoint(x: 18.6, y: 9.1), controlPoint1: NSPoint(x: 17.0, y: 8.9), controlPoint2: NSPoint(x: 17.8, y: 8.9))
            snow.curve(to: NSPoint(x: 20.8, y: 12.3), controlPoint1: NSPoint(x: 20.2, y: 9.3), controlPoint2: NSPoint(x: 21.4, y: 10.6))
            snow.close()
            snow.fill()

            // 台面：雪下面一条细木板
            NSRect(x: 2.4, y: 13.0, width: 17.2, height: 1.6).fill()
            return true
        }
        img.isTemplate = true
        return img
    }
}

// 全局快捷键（不需要辅助功能权限）：按下时调用 handler。
final class HotKey {
    private var ref: EventHotKeyRef?
    private static var handler: (() -> Void)?

    init(keyCode: UInt32, modifiers: UInt32, handler: @escaping () -> Void) {
        HotKey.handler = handler
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            DispatchQueue.main.async { HotKey.handler?() }
            return noErr
        }, 1, &spec, nil, nil)
        let id = EventHotKeyID(signature: OSType(0x534E_4F57), id: 1)
        RegisterEventHotKey(keyCode, modifiers, id, GetApplicationEventTarget(), 0, &ref)
    }
}

// 应用平时挂在菜单栏、不在前台。macOS 对不在前台的窗口，默认把第一下点击只当成"叫醒窗口"，按钮不会被按到。
// 这个视图让第一下点击就直接生效：点 +、雪花、×、主页的 + 都是一下就行。
final class FirstClickHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
