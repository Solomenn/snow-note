import AppKit
import SwiftUI

// 右键菜单：雪景玻璃、小便签、主页，三处的功能都在这里，界面上不放按钮。
// 在字上右键时，菜单最下面还有剪切、拷贝、粘贴、全选。按住 Control 点左键也算右键。
final class ActionItem: NSMenuItem {
    private let run: () -> Void
    init(_ title: String, _ icon: String, on: Bool = false, _ run: @escaping () -> Void) {
        self.run = run
        super.init(title: title, action: #selector(fire), keyEquivalent: "")
        target = self
        image = NSImage(systemSymbolName: icon, accessibilityDescription: nil)
        state = on ? .on : .off
    }
    required init(coder: NSCoder) { fatalError() }
    @objc private func fire() { run() }
}

// 菜单里的一行滑杆：雪景玻璃和主页上，天空里的字有多透明。左头写着"透明"，右头写着"清楚"，拖的时候字当场变
final class AlphaRow: NSView {
    let slider = NSSlider(value: 0.88, minValue: 0.15, maxValue: 1, target: nil, action: nil)
    init() {
        let width: CGFloat = 290
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: 30))
        func label(_ s: String, _ size: CGFloat, _ color: NSColor) -> NSTextField {
            let l = NSTextField(labelWithString: s)
            l.font = .menuFont(ofSize: size)
            l.textColor = color
            l.sizeToFit()
            l.setFrameOrigin(NSPoint(x: 14, y: (30 - l.frame.height) / 2))
            addSubview(l)
            return l
        }
        let name = label("天空的字", 0, .labelColor)
        let low = label("透明", 11, .secondaryLabelColor)
        let high = label("清楚", 11, .secondaryLabelColor)
        low.frame.origin.x = name.frame.maxX + 12
        high.frame.origin.x = width - 14 - high.frame.width
        slider.controlSize = .small
        slider.frame = NSRect(x: low.frame.maxX + 4, y: 5, width: high.frame.minX - low.frame.maxX - 8, height: 20)
        slider.setAccessibilityLabel("天空的字有多清楚")
        slider.doubleValue = UserDefaults.standard.object(forKey: "skyAlpha") as? Double ?? 0.88
        slider.isContinuous = true
        slider.target = self
        slider.action = #selector(moved)
        addSubview(slider)
    }
    required init?(coder: NSCoder) { fatalError() }
    @objc private func moved() { UserDefaults.standard.set(slider.doubleValue, forKey: "skyAlpha") }
}

// 主页上每张便签现在在窗口里的位置（左上角为原点），由便签自己报上来；右键时按它判断点的是哪一张
enum Spots {
    static var rects: [String: CGRect] = [:]
    static var owner: [String: UUID] = [:]   // 这个位置是哪个视图报的
}
extension View {
    func spot(_ key: String) -> some View { modifier(SpotReader(key: key)) }
}
struct SpotReader: ViewModifier {
    let key: String
    @State private var me = UUID()
    func body(content: Content) -> some View {
        content.background(GeometryReader { g in
            Color.clear
                .onAppear { Spots.rects[key] = g.frame(in: .global); Spots.owner[key] = me }
                .onChange(of: g.frame(in: .global)) { _, r in if Spots.owner[key] == me { Spots.rects[key] = r } }
                // 同一张便签从"最近删除"回到主页时，旧的那块要等动画放完才走：别把新的那块报的位置抹掉
                .onDisappear { if Spots.owner[key] == me { Spots.rects[key] = nil; Spots.owner[key] = nil } }
        })
    }
}

extension AppDelegate {
    static var openMenu: NSMenu?   // 正弹着的菜单（测试用来找要点哪一项）

    func installRightClick() {
        rightClickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.rightMouseDown, .leftMouseDown]) { [weak self] e in
            guard let self, let w = e.window else { return e }
            if e.type == .leftMouseDown && !e.modifierFlags.contains(.control) { return e }
            guard let m = self.menu(for: w, at: e.locationInWindow), let content = w.contentView else { return e }
            if w === self.mainWindow { NSApp.activate(ignoringOtherApps: true) }
            if !w.isKeyWindow { w.makeKey() }
            // 点在字上：光标先进这块字，再加上剪切、拷贝、粘贴
            let p = content.superview?.convert(e.locationInWindow, from: nil) ?? e.locationInWindow
            if let tv = content.hitTest(p) as? NSTextView {
                if w.firstResponder !== tv { w.makeFirstResponder(tv) }
                // 没选中字：先选中鼠标指着的那个词，和 Mac 自带的应用一样，接着就能剪切、拷贝
                if tv.selectedRange().length == 0, !tv.hasMarkedText(), let r = tv.word(at: w.convertPoint(toScreen: e.locationInWindow)) {
                    tv.setSelectedRange(r)
                }
                if !m.items.isEmpty { m.addItem(.separator()) }
                let picked = tv.selectedRange().length > 0
                for (title, icon, on, act) in [
                    ("剪切", "scissors", picked, { self.store.undoDeletes = []; self.store.undoPics = []; tv.cut(nil) }),
                    ("拷贝", "doc.on.doc", picked, { tv.copy(nil) }),
                    ("粘贴", "doc.on.clipboard", NSPasteboard.general.string(forType: .string) != nil || (Pics.onClipboard && self.smallNoteWithKeys(w) != nil), {
                        if self.pastePicture(in: w) { return }
                        self.store.undoDeletes = []; self.store.undoPics = []; tv.pasteAsPlainText(nil)
                    }),
                    ("全选", "character.textbox", !tv.string.isEmpty, { tv.selectAll(nil) }),
                ] as [(String, String, Bool, () -> Void)] {
                    let item = ActionItem(title, icon, act)
                    item.isEnabled = on   // 没选中字就不能剪切、拷贝
                    m.addItem(item)
                }
            }
            m.autoenablesItems = false
            m.allowsContextMenuPlugIns = false
            m.appearance = NSAppearance(named: .darkAqua)   // 和玻璃一样是深色
            Self.openMenu = m
            NSMenu.popUpContextMenu(m, with: e, for: content)
            Self.openMenu = nil
            return nil
        }
    }

    private func menu(for w: NSWindow, at p: NSPoint) -> NSMenu? {
        let m = NSMenu()
        // 点在小便签的图片上：最上面多两项
        if let pic = picture(in: w, at: p) {
            m.addItem(ActionItem("拷贝图片", "photo.on.rectangle") { Pics.copy(pic.name) })
            m.addItem(ActionItem("删除图片", "trash") { self.store.removePic(pic.note, pic.name) })
            m.addItem(.separator())
        }
        if w === drop.panel {
            m.addItem(ActionItem("新建主便签", "snowflake") { self.newSnowOnGlass() })
            m.addItem(ActionItem("新建小便签", "macwindow") { self.newSmallNote() })
            m.addItem(.separator())
            m.addItem(ActionItem("固定在最前面", "pin", on: drop.motion.pinned) { self.drop.togglePin() })
            m.addItem(ActionItem("打开主页", "square.grid.2x2") { self.showMain() })
            m.addItem(alphaRow())
            m.addItem(.separator())
            m.addItem(ActionItem("收回", "xmark") { self.drop.retract() })
            if let n = store.current, !n.isBlank {
                m.addItem(.separator())   // 收回和删除隔开，免得手滑点错
                m.addItem(ActionItem("删除", "trash") { self.deleteHere(n.id) })
            }
            return m
        }
        if let f = floats?.windows.values.first(where: { $0.panel === w }) {
            let id = f.id
            m.addItem(ActionItem("新建小便签", "macwindow") { self.store.newFloatingNote() })
            m.addItem(ActionItem("打开主页", "square.grid.2x2") { self.showMain() })
            m.addItem(.separator())
            let auto = f.autoHide
            m.addItem(ActionItem(auto ? "取消自动隐藏" : "自动隐藏", auto ? "eye" : "eye.slash") { f.setAutoHide(!auto) })
            m.addItem(ActionItem("收回", "xmark") { self.store.retractSmall(id) })
            m.addItem(.separator())
            m.addItem(ActionItem("删除", "trash") { self.deleteHere(id) })
            return m
        }
        guard w === mainWindow else { return nil }
        func close(_ f: @escaping () -> Void) -> () -> Void { { withAnimation(.easeInOut(duration: 0.25)) { f() } } }
        let here = CGPoint(x: p.x, y: w.frame.height - p.y)
        let hit = here.y < 90 ? nil : Spots.rects.first { $0.key.hasPrefix("tile.") && $0.value.contains(here) }?.key.dropFirst(5)
        if store.binOpen {
            if let hit, let n = store.trash.first(where: { $0.id.uuidString == hit }) {
                m.addItem(ActionItem("放回去", "arrow.uturn.backward", close { self.store.restore(n.id) }))
                m.addItem(.separator())
                m.addItem(ActionItem("彻底删掉", "trash") {
                    if self.confirmErase() { self.dustTile(n.id); withAnimation(.easeInOut(duration: 0.25)) { self.store.erase(n.id) } }
                })
            } else {
                m.addItem(ActionItem("回到便签", "chevron.left", close { self.store.binOpen = false }))
            }
            return m
        }
        if let hit, let n = store.notes.first(where: { $0.id.uuidString == hit }) {
            if n.small {
                m.addItem(ActionItem("开在最前面", "macwindow", on: n.floating) { self.store.setFloating(n.id, !n.floating) })
            } else {
                m.addItem(ActionItem("放到雪景玻璃上", "snowflake", on: store.currentID == n.id) { self.putOnGlass(n.id) })
            }
            m.addItem(ActionItem("删除", "trash", close { self.dustTile(n.id); self.store.delete(n.id) }))
        } else {
            m.addItem(ActionItem("新建主便签", "snowflake", close { self.store.newSnowNote() }))
            m.addItem(ActionItem("新建小便签", "macwindow") { self.store.newFloatingNote() })
            m.addItem(alphaRow())
            if !store.trash.isEmpty {
                m.addItem(.separator())
                m.addItem(ActionItem("最近删除", "trash", close { self.store.binOpen = true }))
            }
        }
        return m
    }

    private func alphaRow() -> NSMenuItem {
        let i = NSMenuItem()
        i.view = AlphaRow()
        return i
    }

    // 主页右键"放到雪景玻璃上"：玻璃上刚打的字先存好，换成这一张；玻璃收着就落下来，让人看见
    func putOnGlass(_ id: UUID) {
        NotificationCenter.default.post(name: .snowFlush, object: nil)
        withAnimation(.easeInOut(duration: 0.25)) { store.currentID = id }
        if !drop.isShown { toggleDrop() }
    }

    // 在雪景玻璃、小便签上右键删除：先切到前台。
    // 不切的话，小便签一关，键盘就回到别的应用，紧接着按的 ⌘Z 会撤销别的应用里的东西
    private func deleteHere(_ id: UUID) {
        NSApp.activate(ignoringOtherApps: true)
        if id == store.currentID && drop.isShown {
            let c = drop.cardInWindow.offsetBy(dx: drop.panel.frame.minX, dy: drop.panel.frame.minY)
            SnowDust.fall(from: c, above: drop.panel.level)
        }
        store.delete(id)
    }

    // 主页上的一张便签化成细雪。写了字的才出；空白的直接没了
    private func dustTile(_ id: UUID) {
        guard let w = mainWindow, let r = Spots.rects["tile.\(id)"],
              !((store.notes + store.trash).first { $0.id == id }?.isBlank ?? true) else { return }
        let onScreen = NSRect(x: w.frame.minX + r.minX, y: w.frame.maxY - r.maxY, width: r.width, height: r.height)
        SnowDust.fall(from: onScreen.intersection(w.frame), above: w.level)   // 滚到窗口外面的那一截不出
    }

    // 彻底删掉找不回来，所以先问一次。选"彻底删掉"返回 true；选"取消"或按 Esc 返回 false
    private func confirmErase() -> Bool {
        let a = NSAlert()
        a.messageText = "彻底删掉这张便签？"
        a.informativeText = "删掉以后找不回来。"
        a.window.appearance = NSAppearance(named: .darkAqua)
        let erase = a.addButton(withTitle: "彻底删掉")
        erase.hasDestructiveAction = true
        erase.keyEquivalent = ""          // 按回车不会删
        a.addButton(withTitle: "取消").keyEquivalent = "\u{1b}"
        return a.runModal() == .alertFirstButtonReturn
    }

    // 玻璃上新建主便签：正在写的这张先存好（留在主页里），玻璃换成空白的，光标放在雪上；写了字才真的多出一张
    func newSnowOnGlass() {
        NotificationCenter.default.post(name: .snowFlush, object: nil)
        store.currentID = nil
        DispatchQueue.main.async { self.drop.motion.focusTick += 1 }
    }
}
