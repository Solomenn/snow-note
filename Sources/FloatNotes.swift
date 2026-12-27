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
            guard let self, let win = self.windows.values.first(where: { $0.panel === e.window }) else { return e }
            win.writing = true
            guard e.keyCode == 53, NSApp.modalWindow == nil else { return e }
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
            // 自动隐藏的便签还藏着、或正在滑：先滑出来，光标放进字里。这时候不拖、不调大小
            if win.catchClick(e) { return nil }
            if let edge = ResizeEdge.at(p, card: NSRect(origin: .zero, size: win.panel.frame.size).insetBy(dx: 10, dy: 10)) {
                win.resize(edge, e)
                return nil
            }
            if p.y >= win.panel.frame.height - 10 - FloatNoteView.handle {
                win.lift()
                win.panel.performDrag(with: e)
                return nil
            }
            win.writing = true   // 点在字上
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
            let w = FloatNoteWindow(store: store, id: id, others: windows.values.map { $0.panel.frame }, launching: launching)
            windows[id] = w
            w.siblings = { [weak self, weak w] in self?.windows.values.filter { $0 !== w } ?? [] }
            w.startAutoHide(launching: launching)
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
    private var picCount = 0   // 上次量高度时有几张图片
    let id: UUID
    let store: Store
    let panel: KeyPanel
    private let host: NSHostingView<AnyView>

    // 自动隐藏（右键菜单里开、关）
    var siblings: () -> [FloatNoteWindow] = { [] }       // 其他开着的小便签
    private(set) var hidden = false {                    // 现在是不是藏着、只露一条边
        didSet { panel.takesKeys = !hidden }
    }
    private var sliding = false                          // 正在滑进、滑出
    private var slides = 0                               // 滑过几次：上一次没滑完又滑了，上一次的收尾就不做
    private var slot: Slot?                              // 贴着哪块屏幕的哪条边、滑出来时在哪里
    var writing = false                                  // 点过这张的字、或在这张里打过字，之后还没点别处。只拖动、只右键不算
    private var whole = NSRect.zero                      // 滑的时候、藏着的时候：整张便签本该在哪里（一部分在边外面，看不见）
    private let clip = ClipView()                        // 窗口的内容：便签放在它里面，超出窗口的部分不画
    private var clicks: [Any] = []                       // 听鼠标在哪里点
    private var watch: Timer?                            // 滑出来以后，看鼠标有没有离开
    private var outSince: Date?                          // 鼠标从什么时候起不在便签上
    private let sensor = EdgeSensor()
    static let peek: CGFloat = 8                         // 藏着时露出来多宽

    // others：已经开着的小便签在屏幕上的外框。launching：是不是正在把上次开着的开出来
    init(store: Store, id: UUID, others: [NSRect], launching: Bool) {
        self.store = store
        self.id = id
        dims = FloatSize(store.notes.first { $0.id == id })
        picCount = store.notes.first { $0.id == id }?.pics?.count ?? 0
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
        clip.host = host
        clip.addSubview(host)
        panel.contentView = clip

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

        sensor.enter = { [weak self] in self?.mouseEntered() }
        clip.addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: sensor))

        // 拖到新位置后，记下左上角。自动隐藏在滑的时候、藏着的时候不记，记的一直是滑出来的位置
        NotificationCenter.default.addObserver(forName: NSWindow.didMoveNotification, object: panel, queue: .main) { [weak self] _ in
            guard let self, !self.resizing, !self.sliding, !self.hidden else { return }   // 拖边时位置也会变，等松手再一起记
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
        if autoHide {
            guard !sliding, let s = findSlot() else { return }
            slot = s
            if hidden { put(Self.tucked(s), s) } else { panel.setFrame(s.shown, display: true) }
            remember(s.shown)
            return
        }
        if let f = panel.frame.movedOnScreen() { panel.setFrame(f, display: true) }
    }

    // 按在边上：
    // 拖 → 拖哪条边，哪条边跟着鼠标走，对面那条边不动；最上面一直不动。松手后记住
    // 双击最下面的边 → 高度不再固定，重新跟着字数变
    // 只点一下 → 大小不变，光标放到最近的字那里
    func resize(_ edge: ResizeEdge, _ down: NSEvent) {
        if edge.bottom && down.clickCount == 2 {
            dims.h = nil
            store.setFloatFrame(id, w: Double(dims.w), h: nil, x: Double(panel.frame.minX), y: Double(panel.frame.maxY))
            relayout()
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
        guard dragged else { writing = true; panel.putCaret(at: down); return }
        store.setFloatFrame(id, w: Double(dims.w), h: dims.h.map { Double($0) },
                            x: Double(panel.frame.minX), y: Double(panel.frame.maxY))
    }

    // 字变多变少时，左上角不动，高度跟着变
    func relayout() {
        if sliding { return }   // 正在滑：滑完会再量一次
        let n = store.notes.first { $0.id == id }
        let more = (n?.pics?.count ?? 0) > picCount   // 刚贴了图片
        picCount = n?.pics?.count ?? 0
        if !resizing, let n {   // 贴图片、删图片会改便签的高
            let h = n.fh.map { CGFloat($0) }
            if dims.h != h { dims.h = h }
        }
        host.layoutSubtreeIfNeeded()
        let size = host.fittingSize
        // 藏着：露出来的那条跟着变高，滑出来时的大小记好
        if hidden, var s = slot {
            guard abs(size.height - s.shown.height) > 0.5 || abs(size.width - s.shown.width) > 0.5 else { return }
            s.shown = NSRect(x: s.left ? s.edge : s.edge - size.width, y: s.shown.maxY - size.height, width: size.width, height: size.height)
            slot = s
            put(Self.tucked(s), s)
            return
        }
        let top = panel.frame.maxY
        if abs(size.height - panel.frame.height) > 0.5 || abs(size.width - panel.frame.width) > 0.5 {
            var y = top - size.height
            // 刚贴了图片、下面伸到屏幕外了：整张往上挪，让图片看得见
            if more, let v = panel.screen?.visibleFrame, y < v.minY { y = min(v.minY, v.maxY - size.height) }
            panel.setFrame(NSRect(x: panel.frame.minX, y: y, width: size.width, height: size.height), display: true)
        }
    }

    // MARK: 自动隐藏
    // 开着时：便签滑到最近的屏幕左边或右边，只露 8 点。鼠标移到露出来的地方 → 滑出来；鼠标离开半秒 → 滑回去
    // 点过便签里的字、打过字 → 鼠标离开也不滑回去，点了便签以外的任何地方才滑

    var autoHide: Bool { store.notes.first { $0.id == id }?.tucked == true }

    // 右键菜单里点"自动隐藏" → 马上滑到边上；点"取消自动隐藏" → 停在滑出来的位置，不再动
    func setAutoHide(_ on: Bool) {
        store.setTucked(id, on)
        if on { hide() } else {
            stopWatching()
            if hidden { hidden = false; if let s = slot { slide(to: s.shown) } }
        }
    }

    // 便签刚开出来。正在重新打开应用 → 直接藏在边上，和退出前一样；从主页单独开这一张 → 先露出来，让人看见在哪
    func startAutoHide(launching: Bool) {
        guard autoHide, let s = findSlot() else { return }
        slot = s
        hidden = launching
        if launching { put(Self.tucked(s), s) } else { panel.setFrame(s.shown, display: true) }
        DispatchQueue.main.async { [weak self] in self?.remember(s.shown) }
        if !launching { startWatching(grace: 1.5) }
    }

    private func remember(_ r: NSRect) { store.setFloatPosition(id, x: Double(r.minX), y: Double(r.maxY)) }

    private func hide() {
        guard autoHide, !hidden, let s = findSlot() else { return }
        stopWatching()
        slot = s
        hidden = true
        writing = false
        remember(s.shown)
        let hadKeys = panel.isKeyWindow
        if hadKeys { panel.makeFirstResponder(nil) }
        slide(to: Self.tucked(s)) { [weak self] in
            // 滑回去的半路上鼠标又移了过来：系统不一定再报一次，自己看一眼
            if self?.mouseInside == true { self?.mouseEntered() }
            // 藏好以后不再接键盘，免得按 Esc、打字都进了看不见的便签
            guard hadKeys, let p = self?.panel, p.isKeyWindow else { return }
            p.orderOut(nil)
            p.orderFrontRegardless()
        }
    }

    private func reveal() {
        guard hidden, let s = slot else { return }
        hidden = false
        slide(to: s.shown)
        startWatching(grace: 0)
    }

    // 停够 0.15 秒才滑出来：鼠标只是路过屏幕边、去点滚动条时不打扰
    private func mouseEntered() {
        guard hidden else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            guard let self, self.hidden, self.mouseInside else { return }
            // 鼠标按着（正拖着别的东西）：等松开再看
            if NSEvent.pressedMouseButtons != 0 { self.mouseEntered() } else { self.reveal() }
        }
    }

    private var mouseInside: Bool { panel.frame.insetBy(dx: -2, dy: 0).contains(NSEvent.mouseLocation) }

    // 藏着或正在滑的时候被点了一下
    func catchClick(_ e: NSEvent) -> Bool {
        guard hidden || (sliding && autoHide) else { return false }
        reveal()
        writing = true
        panel.makeKey()
        panel.putCaret(at: e)
        return true
    }

    private func startWatching(grace: Double) {
        stopWatching()
        outSince = grace > 0 ? Date().addingTimeInterval(grace) : nil
        let down: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown]
        if let m = NSEvent.addGlobalMonitorForEvents(matching: down, handler: { [weak self] _ in self?.clickedElsewhere() }) { clicks.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: down, handler: { [weak self] e in
            if let self, e.window !== self.panel { DispatchQueue.main.async { self.clickedElsewhere() } }
            return e
        }) { clicks.append(m) }
        // 只在滑出来以后才看；右键菜单开着、拖动、调大小时这个计时器自己会停
        watch = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] t in
            guard let self else { t.invalidate(); return }
            if !self.panel.isKeyWindow { self.writing = false }
            if self.mouseInside || self.writing || NSEvent.pressedMouseButtons != 0 { self.outSince = nil; return }
            let since = self.outSince ?? Date()
            self.outSince = since
            if Date().timeIntervalSince(since) >= 0.5 { self.hide() }
        }
    }

    private func stopWatching() {
        watch?.invalidate(); watch = nil; outSince = nil
        clicks.forEach(NSEvent.removeMonitor); clicks = []
    }

    // 点了便签以外的地方（别的应用、桌面、菜单栏、主页、别的便签）：马上藏
    private func clickedElsewhere() {
        guard autoHide, !hidden, !mouseInside else { return }
        writing = false
        hide()
    }

    // 滑到 r（整张便签的位置），0.24 秒，先快后慢
    private func slide(to r: NSRect, _ done: (() -> Void)? = nil) {
        guard let s = slot else { return }
        slides += 1
        let n = slides
        if clip.full == nil { whole = panel.frame }   // 现在整张都在屏幕上
        let from = whole
        sliding = true
        let finish = { [weak self] in
            guard let self else { return }
            self.put(r, s)
            if !self.hidden { self.clip.full = nil }   // 整张都在屏幕上了
            self.sliding = false
            self.relayout()
            done?()
        }
        guard FX.on else { finish(); return }
        let began = ProcessInfo.processInfo.systemUptime
        let t = Timer(timeInterval: 1.0 / 120, repeats: true) { [weak self] t in
            guard let self, self.slides == n else { t.invalidate(); return }
            let p = (ProcessInfo.processInfo.systemUptime - began) / 0.24
            if p >= 1 { t.invalidate(); finish(); return }
            let k = CGFloat(1 - pow(1 - p, 3))
            self.put(NSRect(x: from.minX + (r.minX - from.minX) * k, y: from.minY + (r.minY - from.minY) * k, width: r.width, height: r.height), s)
        }
        RunLoop.main.add(t, forMode: .common)
    }

    // 便签整张在 r。伸到边外面的部分：窗口收窄，不越过那条边——边外面接着另一块屏幕时，不会跑到那块屏幕上去
    private func put(_ r: NSRect, _ s: Slot) {
        whole = r
        clip.full = r.width
        clip.left = s.left
        var f = r
        if s.left, r.minX < s.edge { f.origin.x = s.edge; f.size.width = r.maxX - s.edge }
        if !s.left, r.maxX > s.edge { f.size.width = s.edge - r.minX }
        panel.setFrame(f, display: true)
        clip.arrange()
    }

    // 贴着的那条边
    struct Slot {
        let screen: NSRect
        let left: Bool
        let edge: CGFloat    // 那条边在哪里（x）。程序坞在那一边时，是程序坞旁边
        var shown: NSRect    // 滑出来时整张便签在哪里
    }

    // 藏着时整张便签的位置：往边外面挪，只留 8 点（四周另有 10 点是阴影）
    private static func tucked(_ s: Slot) -> NSRect {
        var r = s.shown
        r.origin.x = s.left ? s.edge - r.width + 10 + peek : s.edge - 10 - peek
        return r
    }

    // 贴到哪里：从记下的位置出发，看它在哪块屏幕，左右哪边近就贴哪边。
    // 高度不变；同一条边上已经有别的自动隐藏便签占着 → 挪到最近的空处，不然后面那张露不出来、碰不到
    private func findSlot() -> Slot? {
        let size = clip.full != nil ? (slot?.shown.size ?? panel.frame.size) : panel.frame.size
        var r = panel.frame
        if let n = store.notes.first(where: { $0.id == id }), let x = n.fx, let y = n.fy {
            r = NSRect(x: x, y: y - size.height, width: size.width, height: size.height)
        }
        let screens = NSScreen.screens
        func common(_ s: NSScreen) -> CGFloat { let i = s.frame.intersection(r); return i.width * i.height }
        guard let near = screens.max(by: { common($0) < common($1) }) else { return nil }
        let home = common(near) > 0 ? near : (NSScreen.main ?? near)
        let left = r.midX < home.frame.midX
        let f = home.frame, v = home.visibleFrame
        var edge = left ? f.minX : f.maxX
        if abs((left ? v.minX : v.maxX) - edge) > 8 { edge = left ? v.minX : v.maxX }

        func fit(_ y: CGFloat) -> CGFloat { min(max(y, v.minY), v.maxY - size.height) }
        let taken: [NSRect] = siblings().filter(\.autoHide).compactMap { $0.slot }.filter { $0.screen == f && $0.left == left }.map { $0.shown }
        let h = size.height
        func clear(_ y: CGFloat) -> Bool {
            !taken.contains { (o: NSRect) -> Bool in y < o.maxY - 14.5 && o.minY + 14.5 < y + h }
        }
        let y0 = fit(r.minY)
        var beside: [CGFloat] = []   // 紧挨着别的便签的上面、下面
        for o in taken { beside.append(o.maxY - 14); beside.append(o.minY - h + 14) }
        beside = beside.filter { (y: CGFloat) -> Bool in fit(y) == y }
        beside.sort { (a: CGFloat, b: CGFloat) -> Bool in abs(a - y0) < abs(b - y0) }
        let tries: [CGFloat] = [y0] + beside
        let y = tries.first(where: clear) ?? y0
        return Slot(screen: f, left: left, edge: edge, shown: NSRect(x: left ? edge : edge - size.width, y: y, width: size.width, height: size.height))
    }

    func close(deleted: Bool) {
        stopWatching()
        NotificationCenter.default.removeObserver(self)
        if deleted, !hidden { SnowDust.fall(from: Self.card(panel.frame), above: panel.level) }
        panel.popOut(deleted: deleted)
    }
}

// 小便签窗口的内容。平时便签和窗口一样大；自动隐藏时窗口比便签窄，便签露出靠里的那一边，其余的不画
final class ClipView: NSView {
    var host: NSView?
    var full: CGFloat?      // 便签整张有多宽；nil 就是和窗口一样宽
    var left = false        // 贴着左边：露出来的是便签的右边
    override init(frame: NSRect) { super.init(frame: frame); clipsToBounds = true }
    required init?(coder: NSCoder) { fatalError() }
    override func setFrameSize(_ s: NSSize) { super.setFrameSize(s); arrange() }
    func arrange() {
        let w = full ?? bounds.width
        let r = NSRect(x: left && full != nil ? bounds.width - w : 0, y: 0, width: w, height: bounds.height)
        if let host, host.frame != r { host.frame = r }
    }
}

// 鼠标移到窗口上时告诉便签
final class EdgeSensor: NSObject {
    var enter: () -> Void = {}
    @objc(mouseEntered:) func mouseEntered(with e: NSEvent) { enter() }
    @objc(mouseExited:) func mouseExited(with e: NSEvent) {}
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
                     lineHeight: 19, measure: .systemFont(ofSize: 14), width: dims.w - 20, minLines: 1, maxLines: textLines,
                     fill: dims.h != nil && pics.isEmpty)
                .spot("floattext.\(id)")
                .focused($focus, equals: .snow)
            if !pics.isEmpty {
                // 图片在字的下面。放不下时在这一块里滚动
                ScrollViewReader { proxy in
                    ScrollView(.vertical, showsIndicators: false) {
                        PicStack(names: pics, width: dims.w - 20, spot: "floatpic.\(id).")
                    }
                    // 新贴了一张：滚到它那里。等便签的高度先变好
                    .onChange(of: pics) { old, now in
                        guard now.count > old.count, let last = now.last else { return }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(last, anchor: .bottom) } }
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(height: dims.h == nil ? min(picsHeight, Pics.most) : nil)
                .frame(maxHeight: dims.h == nil ? nil : .infinity)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .spot("floatpics.\(id)")
            }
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

    private var pics: [String] { store.notes.first { $0.id == id }?.pics ?? [] }
    private var picsHeight: CGFloat { max(0, Pics.height(pics, width: dims.w - 20) - Pics.gap) }

    // 字最多显示几行。高度拖过、又有图片时：先给图片留地方（最多留六成），剩下的给字，至少一行
    private var textLines: Int {
        guard let h = dims.h, !pics.isEmpty else { return 14 }
        let room = h - 48
        return max(1, min(14, Int((room - min(picsHeight, room * 0.6)) / 19)))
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
