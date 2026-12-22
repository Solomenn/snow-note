import AppKit
import SwiftUI
import Combine
import ServiceManagement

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
    let store = Store()
    var item: NSStatusItem!
    var drop: DropController!
    var mainWindow: NSWindow?
    var sub: AnyCancellable?

    func applicationDidFinishLaunching(_ n: Notification) {
        NSApp.mainMenu = Self.makeMainMenu()

        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let b = item.button {
            b.target = self
            b.action = #selector(clicked(_:))
            b.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        drop = DropController(store: store, openMain: { [weak self] in
            self?.drop.retract()
            self?.showMain()
        })
        updateIcon(nudge: false)
        sub = store.objectWillChange.sink { [weak self] _ in
            DispatchQueue.main.async { self?.updateIcon(nudge: false) }
        }

        if CommandLine.arguments.contains("--demo") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                self.showMain()
                self.toggleDrop()
            }
        }
    }

    func updateIcon(nudge: Bool) {
        let lit = store.current.map { !$0.done } ?? false
        item.button?.image = Icon.make(lit: lit, nudge: nudge)
    }

    @objc func clicked(_ sender: Any?) {
        if NSApp.currentEvent?.type == .rightMouseUp {
            showMenu()
        } else {
            toggleDrop()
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
            w.contentView = NSHostingView(rootView: MainView(store: store).environment(\.colorScheme, .dark))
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
    private var monitors: [Any] = []
    private var anchor: NSRect = .zero
    private var sub: AnyCancellable?

    init(store: Store, openMain: @escaping () -> Void) {
        self.store = store
        panel = KeyPanel(contentRect: NSRect(x: 0, y: 0, width: 340, height: 300),
                         styleMask: [.borderless, .nonactivatingPanel],
                         backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isMovable = false
        panel.hidesOnDeactivate = false

        let root = DropView(store: store, motion: motion,
                            onRetract: { [weak self] in self?.retract() },
                            onOpenMain: openMain)
            .environment(\.colorScheme, .dark)
        host = NSHostingView(rootView: AnyView(root))
        panel.contentView = host

        sub = store.objectWillChange.sink { [weak self] _ in
            DispatchQueue.main.async { self?.relayout() }
        }
    }

    static func measureCard(_ store: Store) -> CGFloat {
        let v = NSHostingView(rootView: CardView(store: store, onOpenMain: {}, glass: false, time: 0)
            .environment(\.colorScheme, .dark))
        return ceil(v.fittingSize.height)
    }

    func relayout() {
        let h = Self.measureCard(store)
        if abs(h - motion.cardHeight) > 0.5 { motion.cardHeight = h }
        host.layoutSubtreeIfNeeded()
        let size = host.fittingSize
        var x = anchor.midX - size.width / 2
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(anchor.origin) }) ?? NSScreen.main {
            let f = screen.frame
            x = min(max(x, f.minX + 4), f.maxX - size.width - 4)
        }
        panel.setFrame(NSRect(x: x, y: anchor.minY - size.height, width: size.width, height: size.height),
                       display: true)
    }

    func show(below rect: NSRect) {
        anchor = rect
        motion.pull = 0
        motion.drag = 0
        motion.visible = true
        relayout()
        panel.orderFrontRegardless()
        panel.makeKey()
        isShown = true
        DispatchQueue.main.async {
            withAnimation(.spring(response: 0.6, dampingFraction: 0.78)) { self.motion.pull = 1 }
        }
        if let m = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { [weak self] _ in
            self?.retract()
        }) { monitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { [weak self] e in
            if e.keyCode == 53 { self?.retract(); return nil }   // Esc
            return e
        }) { monitors.append(m) }
    }

    func retract() {
        guard isShown else { return }
        isShown = false
        monitors.forEach { NSEvent.removeMonitor($0) }
        monitors.removeAll()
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
}

// 菜单栏图标：一块厚台面，上面铺着一层雪，头顶飘着三粒雪。
// lit = 有没做完的当前事项时，雪面上有一道写字的划痕；nudge = 刚被点了一下，三粒雪往下落一点。
enum Icon {
    static func make(lit: Bool, nudge: Bool) -> NSImage {
        let img = NSImage(size: NSSize(width: 18, height: 16), flipped: true) { _ in
            NSColor.black.setFill()
            NSColor.black.setStroke()

            let d: CGFloat = nudge ? 1.6 : 0
            NSBezierPath(ovalIn: NSRect(x: 3, y: 1.2 + d, width: 1.8, height: 1.8)).fill()
            NSBezierPath(ovalIn: NSRect(x: 9.6, y: 0.2 + d, width: 1.4, height: 1.4)).fill()
            NSBezierPath(ovalIn: NSRect(x: 14.2, y: 2.4 + d, width: 1.6, height: 1.6)).fill()

            // 台面：一块厚木板
            NSBezierPath(roundedRect: NSRect(x: 1.6, y: 12, width: 14.8, height: 3.2), xRadius: 0.6, yRadius: 0.6).fill()

            // 雪：铺在台面上，顶边高低不平，两头比台面宽一点、往下垂
            let snow = NSBezierPath()
            snow.move(to: NSPoint(x: 0.6, y: 11.4))
            snow.curve(to: NSPoint(x: 2.6, y: 8.0), controlPoint1: NSPoint(x: 0.3, y: 9.6), controlPoint2: NSPoint(x: 1.2, y: 8.2))
            snow.curve(to: NSPoint(x: 7.0, y: 7.2), controlPoint1: NSPoint(x: 4.0, y: 7.6), controlPoint2: NSPoint(x: 5.4, y: 7.0))
            snow.curve(to: NSPoint(x: 11.6, y: 7.6), controlPoint1: NSPoint(x: 8.8, y: 7.5), controlPoint2: NSPoint(x: 10.0, y: 7.9))
            snow.curve(to: NSPoint(x: 15.6, y: 8.1), controlPoint1: NSPoint(x: 13.2, y: 7.2), controlPoint2: NSPoint(x: 14.6, y: 7.6))
            snow.curve(to: NSPoint(x: 17.4, y: 11.4), controlPoint1: NSPoint(x: 16.8, y: 8.6), controlPoint2: NSPoint(x: 17.7, y: 9.8))
            snow.line(to: NSPoint(x: 0.6, y: 11.4))
            snow.close()
            snow.fill()

            if lit {
                NSGraphicsContext.current?.compositingOperation = .clear
                let scratch = NSBezierPath()
                scratch.move(to: NSPoint(x: 4.4, y: 9.8))
                scratch.curve(to: NSPoint(x: 13.4, y: 9.5), controlPoint1: NSPoint(x: 7.0, y: 8.6), controlPoint2: NSPoint(x: 10.6, y: 10.7))
                scratch.lineWidth = 0.9
                scratch.lineCapStyle = .round
                scratch.stroke()
                NSGraphicsContext.current?.compositingOperation = .sourceOver
            }
            return true
        }
        img.isTemplate = true
        return img
    }
}
