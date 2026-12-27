import AppKit
import SwiftUI
import Combine
import ServiceManagement
import Carbon

@main
enum Main {
    static var delegate: AppDelegate?

    static func main() {
        // 只在这个应用里：滚动条都用细的，滚动时才出现（不管系统设置里选的是哪一种）。要在应用启动之前设好
        UserDefaults.standard.set("WhenScrolling", forKey: "AppleShowScrollBars")
        let app = NSApplication.shared
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--snapshot"), i + 1 < args.count {
            app.setActivationPolicy(.accessory)
            Snapshot.run(dir: args[i + 1])
            return
        }
        OnlyOne.quitOthers()   // 要在读便签之前：先开的那份退出时会把刚打的字存好
        let d = AppDelegate()
        delegate = d
        app.delegate = d
        app.setActivationPolicy(.accessory)
        app.run()
    }
}

// 同时只开一份应用。两份各存各的，后存的会盖掉先存的，便签就丢了。
// 例子：旧版还开着，又打开刚下载的新版 → 新版让旧版存好、退出，等它退完再去读便签。
enum OnlyOne {
    static func quitOthers() {
        guard let id = Bundle.main.bundleIdentifier else { return }
        let me = getpid()
        for app in NSRunningApplication.runningApplications(withBundleIdentifier: id) where app.processIdentifier != me {
            let pid = app.processIdentifier
            // 比我后打开的：不用管，它会来让我退出
            if started(pid) > started(me) || (started(pid) == started(me) && pid > me) { continue }
            app.terminate()
            // 最多等 5 秒；还不退就强行关掉（打的字停手 0.7 秒就已经存过了）
            for _ in 0..<100 where kill(pid, 0) == 0 { usleep(50_000) }
            if kill(pid, 0) == 0 { app.forceTerminate(); usleep(300_000) }
        }
    }

    // 一个进程是什么时候打开的（1970 年到那时的秒数）；查不到返回 0
    private static func started(_ pid: pid_t) -> Double {
        var info = kinfo_proc(), size = MemoryLayout<kinfo_proc>.stride
        var mib = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0 else { return 0 }
        let t = info.kp_proc.p_starttime
        return Double(t.tv_sec) + Double(t.tv_usec) / 1_000_000
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    let store = Store(demo: CommandLine.arguments.contains("--demo"))   // --demo：测试机上用示例便签
    var item: NSStatusItem!
    var drop: DropController!
    var mainWindow: NSWindow?
    var hotKey: HotKey?
    var floats: FloatNotesManager?
    var sub: AnyCancellable?

    // 退出前：让每个正在打字的地方把字写回便签，再马上存盘，刚打的字不会丢
    func applicationWillTerminate(_ n: Notification) {
        NotificationCenter.default.post(name: .snowFlush, object: nil)
        saveTyping()
        store.saveNow()
    }

    // 光标正在哪个文字框里，就把那个框里现在的字直接写回它的便签。
    // 刚打完字就退出时，界面可能还没来得及把最后几个字交给便签，所以不等界面，自己去框里取
    private func saveTyping() {
        guard let w = NSApp.keyWindow, let tv = w.firstResponder as? NSTextView else { return }
        var s = tv.string
        // 还没选定的拼音不算字，去掉
        if tv.hasMarkedText(), let r = Range(tv.markedRange(), in: s) { s.removeSubrange(r) }
        let box: NSView = tv.enclosingScrollView ?? tv
        let mid = NSPoint(x: box.convert(box.bounds, to: nil).midX, y: box.convert(box.bounds, to: nil).midY)

        if let f = floats?.windows.values.first(where: { $0.panel === w }) {          // 小便签
            store.write(f.id, text: s)
        } else if w === drop.panel {                                                  // 雪景玻璃：下面那块是雪，上面那块是玻璃
            let lowest = w.contentView?.textViews.map { v in (v.enclosingScrollView ?? v).convert((v.enclosingScrollView ?? v).bounds, to: nil).midY }.min() ?? 0
            if mid.y <= lowest + 1 { store.setCurrent(snow: s) } else { store.setCurrent(sky: s) }
        } else if w === mainWindow {                                                  // 主页：看这块字在哪张便签里
            let p = CGPoint(x: mid.x, y: w.frame.height - mid.y)
            guard let spot = Spots.rects.first(where: { $0.key.hasPrefix("tile.") && $0.value.contains(p) }),
                  let n = store.notes.first(where: { $0.id.uuidString == spot.key.dropFirst(5) }) else { return }
            // 主便签上半截是玻璃上的字，下半截是雪上的字
            if n.small || p.y > spot.value.minY + 100 { store.write(n.id, text: s) } else { store.write(n.id, sky: s) }
        }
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

        // 刚删完便签按 ⌘Z：放回来（连着删了几张，就一张一张放回来）。
        // 删完又按了别的键（Esc 除外）：⌘Z 变回撤销打字
        undoMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard let self, NSApp.modalWindow == nil else { return e }
            let mods = e.modifierFlags.intersection([.command, .shift, .option, .control])
            // 在小便签里按 ⌘V，剪贴板里是图片：放进这张小便签
            if mods == .command, e.charactersIgnoringModifiers == "v", !e.isARepeat, self.pastePicture(in: e.window) { return nil }
            // 刚贴、刚删图片就按 ⌘Z：变回去
            if mods == .command, e.charactersIgnoringModifiers == "z", let back = self.store.undoPics.popLast() { back(); return nil }
            if e.keyCode != 53 { self.store.undoPics = [] }
            guard let last = self.store.undoDeletes.last else { return e }
            if mods == .command && e.charactersIgnoringModifiers == "z" {
                withAnimation(.easeInOut(duration: 0.25)) { self.store.restore(last) }
                return nil
            }
            if e.keyCode != 53 { self.store.undoDeletes = [] }
            return e
        }

        // 主页正在看"最近删除"时按 Esc：回到便签
        binMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard let self, e.keyCode == 53, NSApp.modalWindow == nil, self.store.binOpen, e.window === self.mainWindow else { return e }
            withAnimation(.easeInOut(duration: 0.25)) { self.store.binOpen = false }
            return nil
        }

        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let b = item.button {
            b.target = self
            b.action = #selector(clicked(_:))
            b.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        drop = DropController(store: store)
        installRightClick()
        updateIcon(nudge: false)
        // 便签每变一次都会到这里；只有"有没有没做完的当前事项"真的变了，才重画图标
        sub = store.objectWillChange.sink { [weak self] _ in
            DispatchQueue.main.async {
                guard let self else { return }
                if self.isLit != self.shownLit { self.updateIcon(nudge: false) }
            }
        }

        // 开在最前面的小便签：按便签里记下的状态打开，之后跟着便签的变化开 / 关
        floats = FloatNotesManager(store: store)

        // 在任何地方按 ⌥空格：
        // 玻璃收着 → 落下来，光标在雪上
        // 玻璃开着、光标不在玻璃里（例如固定着玻璃、正在别的应用里）→ 光标放到雪上，不收回
        // 玻璃开着、光标在玻璃里 → 收回去
        hotKey = HotKey(keyCode: UInt32(kVK_Space), modifiers: UInt32(optionKey)) { [weak self] in
            guard let self else { return }
            if self.drop.isShown && !self.drop.hasCaret { self.drop.focusSnow() } else { self.toggleDrop() }
        }

        // 上次固定在最前面的玻璃，打开应用时直接出现在原来的位置
        if drop.motion.pinned {
            DispatchQueue.main.async { self.toggleDrop() }
        }

        CaretRest.start()

        // 便签文件坏了：告诉用户现在看到的是哪来的、坏文件在哪
        if let p = store.problem {
            // 用 RunLoop 而不是 DispatchQueue：提示开着的时候，应用里别的事照样能做，不用排队等它关掉
            RunLoop.main.perform {
                NSApp.activate(ignoringOtherApps: true)
                let a = NSAlert()
                a.window.appearance = NSAppearance(named: .darkAqua)
                a.messageText = p.title
                a.informativeText = p.detail
                a.addButton(withTitle: "好")
                a.runModal()
            }
        }

        let args = CommandLine.arguments
        // 第一次打开应用：玻璃自己落下来，让人看见它在哪。以后再打开就不自动落了。
        // didSetupLogin 是旧版本留下的记号：有它就说明以前打开过
        let d = UserDefaults.standard
        let first = !d.bool(forKey: "openedBefore") && !d.bool(forKey: "didSetupLogin")
        d.set(true, forKey: "openedBefore")
        if first && !args.contains("--demo") { dropWhenIconReady() }

        if let i = args.firstIndex(of: "--scenario"), i + 1 < args.count { runScenario(part: 1, dir: args[i + 1]) }
        if let i = args.firstIndex(of: "--scenario2"), i + 1 < args.count { runScenario(part: 2, dir: args[i + 1]) }
        if let i = args.firstIndex(of: "--scenario3"), i + 1 < args.count { runScenario(part: 3, dir: args[i + 1]) }
        if let i = args.firstIndex(of: "--scenario6"), i + 1 < args.count { runScenario(part: 6, dir: args[i + 1]) }
        if let i = args.firstIndex(of: "--scenario7"), i + 1 < args.count { runScenario(part: 7, dir: args[i + 1]) }
        if let i = args.firstIndex(of: "--scenario14"), i + 1 < args.count { runScenario(part: 14, dir: args[i + 1]) }
        if let i = args.firstIndex(of: "--scenario9"), i + 1 < args.count { runScenario(part: 9, dir: args[i + 1]) }
        if let i = args.firstIndex(of: "--scenario8"), i + 1 < args.count { runScenario(part: 8, dir: args[i + 1]) }
        if let i = args.firstIndex(of: "--scenario13"), i + 1 < args.count { runScenario(part: 13, dir: args[i + 1]) }
        if args.contains("--film") { FX.force = true; runScenario(part: 5, dir: "/tmp/film") }
        if let i = args.firstIndex(of: "--scenario4"), i + 1 < args.count { runScenario(part: 4, dir: args[i + 1]) }

        if CommandLine.arguments.contains("--demo") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.toggleDrop() }
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) { self.newSmallNote() }
            DispatchQueue.main.asyncAfter(deadline: .now() + 6) { self.showMain() }
        }
    }

    // 有当前便签、而且上面写了字，图标上方就飘着三粒雪
    var isLit: Bool { !(store.current?.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true) }
    var shownLit: Bool?

    private var firstClickMonitor: Any?
    private var undoMonitor: Any?
    private var binMonitor: Any?
    var rightClickMonitor: Any?

    // 雪景玻璃右键"新建小便签"：开一张空白的在最前面，光标放进去；没固定的雪景玻璃先收回去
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

    // 应用已经开着，又在访达、启动台里打开一次：玻璃落下来，光标在雪上
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if drop.isShown { drop.focusSnow() } else { toggleDrop() }
        return false
    }

    // 刚打开应用时，菜单栏图标要过一会儿才放到位；玻璃挂在图标下面，所以等图标到了屏幕顶上再落，最多等 3 秒
    private func dropWhenIconReady(_ tries: Int = 30) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            guard !self.drop.isShown else { return }
            let ready = self.item.button?.window.map { w in
                NSScreen.screens.contains { $0.frame.contains(w.frame.origin) && w.frame.maxY > $0.frame.maxY - 60 }
            } ?? false
            if ready || tries == 0 { self.toggleDrop() } else { self.dropWhenIconReady(tries - 1) }
        }
    }

    // 点一下：图标上的三粒雪往下落一点，0.18 秒后回原位；玻璃落下来或升回去。
    func toggleDrop() {
        updateIcon(nudge: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { self.updateIcon(nudge: false) }
        if drop.isShown {
            drop.retract()
        } else if let b = item.button, let w = b.window {
            drop.show(below: w.convertToScreen(b.convert(b.bounds, to: nil)))
        }
    }

    func showMenu() {
        let m = NSMenu()
        let open = NSMenuItem(title: "打开主页", action: #selector(openMain), keyEquivalent: "")
        open.target = self
        open.image = NSImage(systemSymbolName: "square.grid.2x2", accessibilityDescription: nil)
        m.addItem(open)
        m.addItem(ActionItem("新建主便签", "snowflake") {
            if !self.drop.isShown { self.toggleDrop() }
            self.newSnowOnGlass()
        })
        m.addItem(ActionItem("新建小便签", "macwindow") { self.newSmallNote() })
        m.addItem(.separator())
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
            let w = HomeWindow(contentRect: NSRect(x: 0, y: 0, width: 820, height: 600),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                             backing: .buffered, defer: false)
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
            w.title = "便签"
            w.isReleasedWhenClosed = false
            w.backgroundColor = .clear
            w.isOpaque = false
            w.appearance = NSAppearance(named: .darkAqua)
            w.contentView = FirstClickHostingView(rootView: MainView(store: store)
                .environment(\.colorScheme, .dark))
            // 和雪景玻璃一样：离开主页时拿掉光标，回来点哪张就写哪张
            NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: w, queue: .main) { [weak w] _ in
                w?.makeFirstResponder(nil)
            }
            w.center()
            w.setFrameAutosaveName("SnowNoteMain")
            w.animationBehavior = .documentWindow   // 打开时用系统的放大动画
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

// 光标离开一块字时，这块字回到第一行
extension NSWindow {
    func leave(_ old: NSResponder?) {
        if let tv = old as? NSTextView, tv !== firstResponder { tv.scrollToFirstLine() }
    }
}

// ⌘Z 只撤销光标所在的这块字。
// 一个窗口里所有的字共用一份撤销记录，不管的话，在这张便签里连按 ⌘Z，会撤到别的便签里去：
// 那张便签看着变空了，存着的还是原来的字，这时在里面打字，原来的字就真的没了。
final class UndoGuard {
    private weak var last: NSTextView?   // 撤销记录是哪块字的
    private var text = ""                // 光标离开那块字时，里面写着什么

    // 光标换了地方以后调用。old：光标原来在哪
    // 光标到了另一块字里 → 清掉撤销记录
    // 光标回到同一块字里，字没在别处改过 → 记录留着，还能接着撤销
    // 光标回到同一块字里，字在别处改过了 → 清掉，旧记录对不上现在的字
    func moved(in w: NSWindow, from old: NSResponder?) {
        if let tv = old as? NSTextView, tv !== w.firstResponder { last = tv; text = tv.string }
        guard let now = w.firstResponder as? NSTextView, now !== old else { return }
        if now !== last || now.string != text {
            now.breakUndoCoalescing()
            now.undoManager?.removeAllActions()
            w.undoManager?.removeAllActions()
        }
        last = now
    }

    // 光标不在任何一块字里时，⌘Z、⇧⌘Z 什么都不做。返回 true 就是这一下按键到此为止
    func blocks(_ e: NSEvent, in w: NSWindow) -> Bool {
        let mods = e.modifierFlags.intersection([.command, .shift, .option, .control])
        return (mods == .command || mods == [.command, .shift]) && e.charactersIgnoringModifiers?.lowercased() == "z"
            && !(w.firstResponder is NSTextView)
    }
}

// 主页的窗口
final class HomeWindow: NSWindow {
    private let undoGuard = UndoGuard()

    override func makeFirstResponder(_ r: NSResponder?) -> Bool {
        let old = firstResponder
        defer { leave(old); undoGuard.moved(in: self, from: old) }
        return super.makeFirstResponder(r)
    }

    override func performKeyEquivalent(with e: NSEvent) -> Bool {
        undoGuard.blocks(e, in: self) || super.performKeyEquivalent(with: e)
    }
}

// 雪景玻璃、小便签的窗口
final class KeyPanel: NSPanel {
    var onClose: (() -> Void)?   // 按 ⌘W 时做什么：收回
    private let undoGuard = UndoGuard()
    var takesKeys = true        // 小便签自动隐藏、藏着的时候是 false：键盘不会进到看不见的便签里
    override var canBecomeKey: Bool { takesKeys }

    override func makeFirstResponder(_ r: NSResponder?) -> Bool {
        let old = firstResponder
        defer { leave(old); undoGuard.moved(in: self, from: old) }
        return super.makeFirstResponder(r)
    }

    // 去了别的窗口：小便签里的光标还留着，字先回到第一行
    override func resignKey() {
        super.resignKey()
        (firstResponder as? NSTextView)?.scrollToFirstLine()
    }

    // 这两种窗口没有红色关闭按钮，系统不理 ⌘W，所以自己接
    override func performKeyEquivalent(with e: NSEvent) -> Bool {
        let mods = e.modifierFlags.intersection([.command, .shift, .option, .control])
        if mods == .command, e.charactersIgnoringModifiers == "w", let onClose { onClose(); return true }
        if undoGuard.blocks(e, in: self) { return true }
        return super.performKeyEquivalent(with: e)
    }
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

    init(store: Store) {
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

        // 接上、拔掉外接屏时：固定着的玻璃如果落到了屏幕外面，挪回来
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self, self.isShown else { return }
            self.keepOnScreen()
        }

        let d = UserDefaults.standard
        if motion.pinned, d.object(forKey: "pinnedX") != nil {
            pinnedTopLeft = NSPoint(x: d.double(forKey: "pinnedX"), y: d.double(forKey: "pinnedY"))
        }
        panel.level = motion.pinned ? .floating : .statusBar
        panel.onClose = { [weak self] in self?.retract() }
        // 玻璃上换了一张便签：以前打字的撤销记录是另一张的，清掉。
        // 不清的话，在这张上按 ⌘Z，会把整张的字都撤掉
        motion.onSwap = { [weak self] in
            DispatchQueue.main.async {
                guard let self else { return }
                for tv in self.host.textViews {
                    tv.breakUndoCoalescing()
                    tv.undoManager?.removeAllActions()
                }
                self.panel.undoManager?.removeAllActions()
            }
        }

        let root = DropView(store: store, motion: motion,
                            onRetract: { [weak self] in self?.retract() })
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
        let v = NSHostingView(rootView: CardView(store: store, motion: motion, glass: false, time: 0)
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

    // 按在边上：
    // 拖 → 拖哪条边，哪条边跟着鼠标走，对面那条边不动；最上面一直不动。松手后记住
    // 双击最下面的边 → 高度不再固定，重新跟着字数变
    // 只点一下 → 大小不变，光标放到最近的字那里
    private func resize(_ edge: ResizeEdge, _ down: NSEvent) {
        if edge.bottom && down.clickCount == 2 {
            motion.fixedHeight = nil
            motion.saveSize()
            relayout()
            return
        }
        let w0 = motion.width, h0 = motion.cardHeight, f0 = panel.frame
        let screen = (panel.screen ?? NSScreen.main)?.visibleFrame ?? f0
        // 没钉住时不让它拖出屏幕（留 4 点）
        let maxW = motion.pinned ? 900 : w0 + (edge.left ? f0.minX - screen.minX - 4 : screen.maxX - 4 - f0.maxX)
        let maxH = max(CardView.minHeight, f0.maxY - screen.minY - 6)
        let dragged = panel.trackResize(from: down) { dx, dy in
            if edge.left || edge.right {
                let w = min(max(w0 + (edge.left ? -dx : dx), CardView.minWidth), max(maxW, CardView.minWidth))
                self.motion.width = w.rounded()
                let x = edge.left ? f0.maxX - self.motion.width - DropView.margin * 2 : f0.minX
                if self.motion.pinned { self.pinnedTopLeft = NSPoint(x: x, y: f0.maxY) } else { self.dropOffset = x - self.anchor.midX }
            }
            if edge.bottom { self.motion.fixedHeight = min(max(h0 - dy, CardView.minHeight), maxH).rounded() }
            self.relayout()
        }
        guard dragged else { panel.putCaret(at: down); return }
        motion.saveSize()
        if motion.pinned { savePosition() } else if let o = dropOffset { UserDefaults.standard.set(Double(o), forKey: "glassOffset") }
    }

    // 玻璃落下来停住时，雪面扬起一点细雪。雪面在哪：雪上那块字的文字框顶边往上 18 点
    private func puff() {
        guard isShown, let box = host.textViews.compactMap(\.enclosingScrollView).map({ $0.convert($0.bounds, to: nil) })
            .min(by: { $0.midY < $1.midY }) else { return }
        let p = panel.frame
        SnowDust.puff(x0: p.minX + DropView.margin, x1: p.minX + DropView.margin + motion.width, y: p.minY + box.maxY + 16, above: panel.level)
    }

    // 光标在不在玻璃里（玻璃上的字、雪上的字都算）
    var hasCaret: Bool { panel.isKeyWindow && panel.firstResponder is NSTextView }

    // 玻璃已经开着：把键盘接过来，光标放到雪上
    func focusSnow() {
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        DispatchQueue.main.async { self.motion.focusTick += 1 }
    }

    // 固定的玻璃，原来的位置已经不在任何屏幕上（例如拔掉了外接屏）：挪回现在的屏幕
    private func keepOnScreen() {
        guard motion.pinned, let f = panel.frame.movedOnScreen() else { return }
        pinnedTopLeft = NSPoint(x: f.minX, y: f.maxY)
        savePosition()
        relayout()
    }

    func show(below rect: NSRect) {
        Store.trace("show")
        anchor = rect
        motion.pull = 0
        motion.drag = 0
        relayout()
        keepOnScreen()
        NSApp.activate(ignoringOtherApps: true)   // 切到前台：鼠标悬停、键盘都只认这块玻璃
        panel.orderFrontRegardless()
        panel.makeKey()
        isShown = true
        // 先把光标放到雪上（不管点图标还是按 ⌥空格），再开始落：放光标要花一点时间，边落边放会卡一下
        DispatchQueue.main.async { self.motion.focusTick += 1 }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) {
            guard self.isShown else { return }
            withAnimation(.spring(response: 0.6, dampingFraction: 0.78)) { self.motion.pull = 1 }
            // 快停住时，雪面鼓一下，再晃两下停稳
            if FX.on {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.26) {
                    withAnimation(.easeOut(duration: 0.12)) { self.motion.settle = 0.07 }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) { self.puff() }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                        withAnimation(.spring(response: 0.38, dampingFraction: 0.38)) { self.motion.settle = 0 }
                    }
                }
            }
        }
        if !motion.pinned { addClickMonitor() }
        if mouseMonitor == nil {
            // 按住玻璃最上面那一条拖：整块玻璃跟着走，放到哪里都行。没钉住时，一拖就钉住。
            mouseMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown, handler: { [weak self] e in
                guard let self, e.window === self.panel, !e.modifierFlags.contains(.control) else { return e }
                let p = e.locationInWindow
                if let edge = ResizeEdge.at(p, card: self.cardInWindow) { self.resize(edge, e); return nil }
                let cardTop = self.panel.frame.height - 6
                let left = DropView.margin
                let inHeader = p.y <= cardTop && p.y >= cardTop - 44
                    && p.x >= left && p.x <= left + self.motion.width
                guard inHeader else { return e }
                // 自己跟着鼠标挪玻璃（系统的 performDrag 不等松手就返回，没法知道最后往哪推了）
                let wasPinned = self.motion.pinned
                let start = self.panel.screenPoint(e), origin = self.panel.frame.origin
                self.motion.lifted = true
                defer { self.motion.lifted = false }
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
                        self.togglePin()   // 拖到了别处：就固定在那里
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
                // 正弹着"彻底删掉"的确认：Esc 是取消那个确认，不动玻璃
                if NSApp.modalWindow != nil { return e }
                // 光标在主页或小便签里：按键和玻璃没关系
                guard e.window === self.panel else { return e }
                // 拼音还没选定：Esc 是取消拼音，交给输入法，不动玻璃
                if (e.window?.firstResponder as? NSTextView)?.hasMarkedText() == true { return e }
                if e.keyCode == 53 {   // Esc：没钉住 → 直接把玻璃收回去（字已经存好）；钉住了 → 只把光标移出来
                    if !self.motion.pinned { self.retract() } else { self.motion.editing = false; self.panel.makeFirstResponder(nil) }
                    return nil
                }
                return e
            })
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
