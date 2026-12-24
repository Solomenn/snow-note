import AppKit
import SwiftUI
import Combine

// 开在最前面的小便签：每张 floating 为 true 的便签，各开一块浮在最上层的磨砂透明小窗。
// 小窗里只有一块字、一种字体，能直接改，和主页同步。
// 按住小窗最上面那一条可以拖到任何位置；右键菜单里选"收回"，floating 变成 false，小窗关掉。
// 右键是系统正常的菜单（拷贝、粘贴等），不做别的事。
final class FloatNotesManager {
    let store: Store
    private(set) var windows: [UUID: FloatNoteWindow] = [:]
    private var sub: AnyCancellable?
    private var mouseMonitor: Any?
    private var keyMonitor: Any?
    private var launching = true   // 正在把上次开着的小便签开出来

    init(store: Store) {
        self.store = store
        sync()
        launching = false
        // 便签每变一次，对一遍：该开的开，该关的关，开着的重新量高度
        sub = store.objectWillChange.sink { [weak self] _ in
            DispatchQueue.main.async { self?.sync() }
        }
        // 接上、拔掉外接屏时：落到屏幕外面的小窗挪回来
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            self?.keepOnScreen()
        }
        // 光标在小窗里按 Esc：收回这张。拼音还没选定时，Esc 是取消拼音，交给输入法
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard let self, e.keyCode == 53, NSApp.modalWindow == nil,
                  let win = self.windows.values.first(where: { $0.panel === e.window }) else { return e }
            if (win.panel.firstResponder as? NSTextView)?.hasMarkedText() == true { return e }
            self.store.retractSmall(win.id)
            return nil
        }
        // 小窗上的鼠标：按住最上面那一条就拖动
        mouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown]) { [weak self] e in
            guard let self, let win = self.windows.values.first(where: { $0.panel === e.window }) else { return e }
            if e.modifierFlags.contains(.control) { return e }   // 按住 Control 点 = 右键
            // 小窗四周留了 10 点给阴影，所以从窗口顶往下 10 点之后的那一条才是便签自己的最上面
            let p = e.locationInWindow
            if let edge = ResizeEdge.at(p, card: NSRect(origin: .zero, size: win.panel.frame.size).insetBy(dx: 10, dy: 10)) {
                win.resize(edge, e)
                return nil
            }
            if p.y >= win.panel.frame.height - 10 - FloatNoteView.handle {
                win.lift()
                win.panel.performDrag(with: e)
                return nil
            }
            return e
        }
    }

    private func keepOnScreen() { windows.values.forEach { $0.keepOnScreen() } }

    private func sync() {
        let want = Set(store.notes.filter(\.floating).map(\.id))
        for (id, w) in windows where !want.contains(id) {
            // 还在"最近删除"里 → 是刚删掉的，化成细雪；不在 → 只是收回
            w.close(deleted: store.trash.contains { $0.id == id })
            windows[id] = nil
        }
        for id in want.sorted(by: { $0.uuidString < $1.uuidString }) where windows[id] == nil {
            windows[id] = FloatNoteWindow(store: store, id: id, others: windows.values.map { $0.panel.frame }, launching: launching)
        }
        windows.values.forEach { $0.relayout() }
    }
}

// 一张小便签现在的宽、高。h 是 nil 时高度跟着字数变；拖过下边以后就是拖成的高，字多了在框里滚动
final class FloatSize: ObservableObject {
    @Published var w: CGFloat
    @Published var h: CGFloat?
    @Published var lifted = false   // 正被按住拖着
    init(_ n: Note?) {
        w = n?.fw.map { CGFloat($0) } ?? FloatNoteView.width
        h = n?.fh.map { CGFloat($0) }
    }
}

final class FloatNoteWindow {
    private let dims: FloatSize
    private var resizing = false
    let id: UUID
    let store: Store
    let panel: KeyPanel
    private let host: NSHostingView<AnyView>

    // others：已经开着的小便签在屏幕上的外框。launching：是不是正在把上次开着的开出来
    init(store: Store, id: UUID, others: [NSRect], launching: Bool) {
        self.store = store
        self.id = id
        dims = FloatSize(store.notes.first { $0.id == id })
        panel = KeyPanel(contentRect: NSRect(x: 0, y: 0, width: 260, height: 120),
                         styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isMovable = true
        panel.hidesOnDeactivate = false
        host = FirstClickHostingView(rootView: AnyView(FloatNoteView(store: store, id: id, dims: dims).environment(\.colorScheme, .dark)))
        panel.contentView = host

        panel.onClose = { [weak store] in store?.retractSmall(id) }   // ⌘W：收回这张

        // 位置：
        // 便签里记过位置吗？没记过 → 从屏幕中间开始，找一处不压着别的小便签的空地
        // 记过，正在重新打开应用 → 放回原处，和退出前一样
        // 记过，单独重新开这一张 → 放回原处；那里已经被别的小便签占了一半以上，就在旁边找空地
        let size = host.fittingSize
        if let n = store.notes.first(where: { $0.id == id }), let x = n.fx, let y = n.fy {
            let saved = NSRect(x: x, y: y - size.height, width: size.width, height: size.height)
            panel.setFrame(saved, display: true)
            if !launching, Self.covered(saved, by: others), let f = (panel.screen ?? NSScreen.main)?.visibleFrame {
                place(Self.freeSpot(from: saved, in: f, others: others))
            }
        } else if let screen = NSScreen.main {
            let f = screen.visibleFrame
            let start = NSRect(x: f.midX - size.width / 2, y: f.midY + 120 - size.height, width: size.width, height: size.height)
            place(Self.freeSpot(from: start, in: f, others: others))
        }
        panel.popIn()
        panel.orderFrontRegardless()
        // 刚用 + 开出来的：切到前台、接管键盘（等雪景玻璃收完，0.35 秒后再接一次，免得被它抢回去）
        if store.pendingFocus == id {
            NSApp.activate(ignoringOtherApps: true)
            panel.makeKey()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                NSApp.activate(ignoringOtherApps: true)
                self?.panel.makeKeyAndOrderFront(nil)
            }
        }

        // 拖到新位置后，记下左上角
        NotificationCenter.default.addObserver(forName: NSWindow.didMoveNotification, object: panel, queue: .main) { [weak self] _ in
            guard let self, !self.resizing else { return }   // 拖边时位置也会变，等松手再一起记
            self.store.setFloatPosition(self.id, x: Double(self.panel.frame.minX), y: Double(self.panel.frame.maxY))
        }
        DispatchQueue.main.async { [weak self] in self?.keepOnScreen() }   // 等这个窗口登记好再改数据
    }

    // 放到 r，并记下来：以后关掉再打开、或重开应用，都回到这里
    private func place(_ r: NSRect) {
        panel.setFrame(r, display: true)
        let (s, i, px, py) = (store, id, Double(r.minX), Double(r.maxY))
        DispatchQueue.main.async { s.setFloatPosition(i, x: px, y: py) }   // 等这个窗口登记好再改数据
    }

    // 便签自己的外框：窗口四周各有 10 点是留给阴影的
    private static func card(_ window: NSRect) -> NSRect { window.insetBy(dx: 10, dy: 10) }

    // r 和某一张开着的小便签重叠，重叠的地方超过较小那张的一半
    static func covered(_ r: NSRect, by others: [NSRect]) -> Bool {
        let a = card(r)
        return others.contains { o in
            let b = card(o), x = a.intersection(b)
            return x.width * x.height > min(a.width * a.height, b.width * b.height) / 2
        }
    }

    // 从 start 开始找一处空地：先看同一排的右边、左边，再看下一排，最后看上面几排，相邻两张隔 10 点。
    // 整个屏幕都占满时，就放在 start 往右下错开一点的地方
    static func freeSpot(from start: NSRect, in f: NSRect, others: [NSRect]) -> NSRect {
        let taken = others.map(card)
        let dx = start.width - 10, dy = start.height - 10
        let down = Array(0...max(0, Int((start.minY - f.minY) / dy)))
        let up = (1...max(1, Int((f.maxY - start.maxY) / dy))).map { -$0 }
        for row in down + up {
            for col in [0, 1, -1, 2, -2, 3, -3, 4, -4] {
                let r = start.offsetBy(dx: CGFloat(col) * dx, dy: -CGFloat(row) * dy)
                let c = card(r)
                if f.contains(c), !taken.contains(where: { $0.intersects(c) }) { return r }
            }
        }
        let k = CGFloat(others.count % 8) * 28
        return start.offsetBy(dx: k, dy: -k)
    }

    // 按住拖动时微微浮起来，松开鼠标落回去
    func lift() {
        dims.lifted = true
        let t = Timer(timeInterval: 0.03, repeats: true) { [weak self] t in
            if NSEvent.pressedMouseButtons & 1 == 0 { t.invalidate(); self?.dims.lifted = false }
        }
        RunLoop.main.add(t, forMode: .common)
    }

    // 原来的位置已经不在任何屏幕上（例如拔掉了外接屏）：挪回现在的屏幕。挪完由上面那段"拖到新位置后"记下来
    func keepOnScreen() {
        if let f = panel.frame.movedOnScreen() { panel.setFrame(f, display: true) }
    }

    // 按在边上：
    // 拖 → 拖哪条边，哪条边跟着鼠标走，对面那条边不动；最上面一直不动。松手后记住
    // 双击最下面的边 → 高度不再固定，重新跟着字数变
    // 只点一下 → 大小不变，光标放到最近的字那里
    func resize(_ edge: ResizeEdge, _ down: NSEvent) {
        if edge.bottom && down.clickCount == 2 {
            dims.h = nil
            relayout()
            store.setFloatFrame(id, w: Double(dims.w), h: nil, x: Double(panel.frame.minX), y: Double(panel.frame.maxY))
            return
        }
        resizing = true
        let f0 = panel.frame
        let w0 = dims.w, h0 = f0.height - 20
        let dragged = panel.trackResize(from: down) { dx, dy in
            if edge.left || edge.right {
                self.dims.w = min(max(w0 + (edge.left ? -dx : dx), FloatNoteView.minWidth), 900).rounded()
            }
            if edge.bottom { self.dims.h = min(max(h0 - dy, FloatNoteView.minHeight), 900).rounded() }
            self.host.layoutSubtreeIfNeeded()
            let w = self.dims.w + 20, h = self.dims.h.map { $0 + 20 } ?? self.host.fittingSize.height
            self.panel.setFrame(NSRect(x: edge.left ? f0.maxX - w : f0.minX, y: f0.maxY - h, width: w, height: h), display: true)
        }
        resizing = false
        guard dragged else { panel.putCaret(at: down); return }
        store.setFloatFrame(id, w: Double(dims.w), h: dims.h.map { Double($0) },
                            x: Double(panel.frame.minX), y: Double(panel.frame.maxY))
    }

    // 字变多变少时，左上角不动，高度跟着变
    func relayout() {
        host.layoutSubtreeIfNeeded()
        let size = host.fittingSize
        let top = panel.frame.maxY
        if abs(size.height - panel.frame.height) > 0.5 || abs(size.width - panel.frame.width) > 0.5 {
            panel.setFrame(NSRect(x: panel.frame.minX, y: top - size.height, width: size.width, height: size.height), display: true)
        }
    }

    func close(deleted: Bool) {
        NotificationCenter.default.removeObserver(self)
        if deleted { SnowDust.fall(from: Self.card(panel.frame), above: panel.level) }
        panel.popOut(deleted: deleted)
    }
}

// 小窗的样子：整块磨砂透明玻璃，没有雪景；最上面一条空白是拖动用的。
struct FloatNoteView: View {
    @ObservedObject var store: Store
    let id: UUID
    @ObservedObject var dims: FloatSize
    @State private var snow: String
    @State private var pending: DispatchWorkItem?
    @FocusState private var focus: CardField?

    static let width: CGFloat = 240      // 没拖过时的宽
    static let minWidth: CGFloat = 120
    static let minHeight: CGFloat = 63   // 一行字
    static let handle: CGFloat = 20   // 最上面这么高的一条用来拖动

    init(store: Store, id: UUID, dims: FloatSize) {
        self.dims = dims
        self.store = store
        self.id = id
        let n = store.notes.first { $0.id == id }
        _snow = State(initialValue: n?.text ?? "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            // 最上面空着的一条：按住拖动。收回在右键菜单里
            Color.clear.frame(height: FloatNoteView.handle + 4).contentShape(Rectangle()).modifier(GrabCursor())
            FreeText(text: $snow, font: .system(size: 14), color: .white.opacity(0.92),
                     lineHeight: 19, measure: .systemFont(ofSize: 14), width: dims.w - 20, minLines: 1, maxLines: 14,
                     fill: dims.h != nil)
                .spot("floattext.\(id)")
                .focused($focus, equals: .snow)
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 12)
        .frame(width: dims.w, height: dims.h, alignment: .topLeading)
        .background(
            ZStack {
                FrostedGlass(cornerRadius: 14)
                LinearGradient(colors: [.white.opacity(0.06), .clear], startPoint: .top, endPoint: .center)
            }
        )
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
            .stroke(LinearGradient(colors: [.white.opacity(0.3), .white.opacity(0.06)], startPoint: .top, endPoint: .bottom),
                    lineWidth: 0.8))
        .overlay(ResizeCursors())
        .scaleEffect(dims.lifted ? 1.02 : 1)
        .padding(10)   // 给阴影留地方
        .shadow(color: .black.opacity(dims.lifted ? 0.45 : 0.3), radius: dims.lifted ? 9 : 8, y: dims.lifted ? 5 : 3)
        .animation(FX.on ? .spring(response: 0.28, dampingFraction: 0.65) : nil, value: dims.lifted)
        .onAppear {
            // 刚用 + 开出来的这张：光标直接放进下面那块字里
            if store.pendingFocus == id {
                DispatchQueue.main.async {
                    focus = .snow
                    store.pendingFocus = nil
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .snowFlush)) { _ in
            if let p = pending { p.perform(); p.cancel(); pending = nil }
        }
        .onChange(of: snow) { _, _ in commitSoon() }
        // 别处（主页、菜单栏）改了这张，而这里没在打字时，把新字拿过来
        .onChange(of: store.notes.first { $0.id == id }) { _, n in
            guard let n, pending == nil else { return }   // 这里没有还没存的字时，把新字拿过来
            if n.text != snow { snow = n.text }
        }
    }

    private func commitSoon() {
        pending?.cancel()
        let s = snow, id = id, store = store
        let w = DispatchWorkItem {
            pending = nil   // 跑过了就清掉：退出前不能再拿这份旧字重跑一遍
            if let i = store.notes.firstIndex(where: { $0.id == id }), store.notes[i].text != s {
                store.notes[i].text = s
            }
        }
        pending = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: w)
    }
}

// 全透明的磨砂玻璃：macOS 26 起用系统的新玻璃（NSGlassEffectView）；更老的系统退回 NSVisualEffectView。
struct FrostedGlass: NSViewRepresentable {
    var cornerRadius: CGFloat = 0

    func makeNSView(context: Context) -> NSView {
        if #available(macOS 26.0, *) {
            let g = NSGlassEffectView()
            g.style = .regular
            g.cornerRadius = cornerRadius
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
