import SwiftUI
import UniformTypeIdentifiers

// 主页面：整扇窗是透出桌面的磨砂玻璃，雪在后面飘；便签一张张排开，每张都是一片雪，字写在雪上。

struct MainView: View {
    @ObservedObject var store: Store
    var glass = true
    var time: Double? = nil
    @State private var dragging: UUID?
    private let cols = [GridItem(.adaptive(minimum: 220, maximum: 300), spacing: 22, alignment: .top)]

    // 段头：只有一个图标
    private func sectionIcon(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: 13, weight: .medium))
            .foregroundColor(.white.opacity(0.55))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 10) {
                if store.binOpen {
                    Button { withAnimation(.easeInOut(duration: 0.25)) { store.binOpen = false } } label: {
                        Image(systemName: "chevron.left").font(.system(size: 16, weight: .semibold)).foregroundColor(.white.opacity(0.7))
                            .frame(width: 24, height: 30).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .spot("main.back")
                }
                Text(store.binOpen ? "最近删除" : "便签")
                    .font(Fonts.round(26))
                    .foregroundColor(.white.opacity(0.92))
                Spacer()
            }
            .padding(.horizontal, 32)
            .padding(.top, 40)
            .padding(.bottom, 20)

            // 两段：上面是雪景便签（雪景玻璃上显示的那张排第一），下面是小便签（开着的排前面）。
            // 空白的小便签不显示，写了字才出现；雪景便签空着也显示（主页 + 新建的就是空的）。
            let snowNotes = store.shown(small: false)
            let smallNotes = store.shown(small: true)
            ScrollViewReader { proxy in
            ScrollView {
                ZStack(alignment: .topLeading) {   // 来回换的时候两页叠在一起，不会一上一下
                if store.binOpen {
                    LazyVGrid(columns: cols, alignment: .leading, spacing: 24) {
                        ForEach(store.trash) { n in
                            BinTile(note: n).transition(Motion.tile)
                        }
                    }
                    .padding(.horizontal, 32)
                    .padding(.top, 4)
                    .padding(.bottom, 36)
                    .animation(Motion.spring, value: store.trash.map(\.id))
                    .transition(Motion.page(46))
                } else {
                VStack(alignment: .leading, spacing: 18) {
                    sectionIcon("snowflake")
                    LazyVGrid(columns: cols, alignment: .leading, spacing: 24) {
                        ForEach(snowNotes) { note in
                            NoteTile(
                                note: store.binding(note.id),
                                isCurrent: store.currentID == note.id,
                                autoFocus: store.pendingFocus == note.id,
                                focused: { store.pendingFocus = nil }
                            )
                            .modifier(Reorder(id: note.id, store: store, dragging: $dragging))
                            .transition(Motion.tile)
                        }
                    }
                    if !smallNotes.isEmpty {
                        Rectangle().fill(Color.white.opacity(0.1)).frame(height: 1).padding(.vertical, 8)
                        sectionIcon("macwindow")
                        LazyVGrid(columns: cols, alignment: .leading, spacing: 24) {
                            ForEach(smallNotes) { note in
                                SmallTile(note: store.binding(note.id))
                                    .modifier(Reorder(id: note.id, store: store, dragging: $dragging))
                                    .transition(Motion.tile)
                            }
                        }
                    }
                }
                .padding(.horizontal, 32)
                .padding(.top, 4)
                .padding(.bottom, 36)
                .animation(Motion.spring, value: snowNotes.map(\.id))
                .animation(Motion.spring, value: smallNotes.map(\.id))
                .transition(Motion.page(-46))
                }
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .scrollContentBackground(.hidden)
            // 拖到便签之外的空处松手：也算拖完
            .onDrop(of: [.snowNote], isTargeted: nil) { _ in dragging = nil; return true }
            // 光标要放进去的那张可能在下面看不见的地方：先滚到它那里
            .onChange(of: store.pendingFocus) { _, id in
                if let id { withAnimation(.easeInOut(duration: 0.2)) { proxy.scrollTo(id) } }
            }
            }
        }
        .background(
            ZStack {
                if glass { VisualEffect() } else { FakeWallpaper(time: time ?? 0) }
                Palette.deep.opacity(glass ? 0.5 : 0.45)
                SnowField(count: 80, time: time)
                GrainOverlay(opacity: 0.03)
            }
            .ignoresSafeArea()
        )
        .frame(minWidth: 560, minHeight: 420)
    }
}

// 主页上的一张便签：和菜单栏落下来的那块玻璃一样——最上面空着一条，按住可以拖动排序；
// 下面两块各自独立的自由文本：玻璃上一块（白字），雪上一块（深灰字）。
// 放到雪景玻璃上、删除，都在右键菜单里（Menus.swift）。显示在雪景玻璃上的那张，边框更亮。
struct NoteTile: View {
    @AppStorage("skyAlpha") private var skyAlpha = 0.88   // 和雪景玻璃上的字一样透明
    @Binding var note: Note
    let isCurrent: Bool
    var autoFocus = false          // 主页 + 刚新建的这张：出现时光标直接放进它的雪上
    var focused: () -> Void = {}   // 光标放进去以后调用一次（清掉 Store 里记的那张）
    @State private var hover = false
    @State private var snowDraft = ""
    @State private var skyDraft = ""
    @State private var pending: DispatchWorkItem?
    @FocusState private var focus: CardField?

    var body: some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: 26).contentShape(Rectangle()).modifier(GrabCursor())

            // 玻璃上的字
            editor($skyDraft, font: .system(size: 13), color: .white.opacity(skyAlpha), height: 56, fx: .sky)
                .focused($focus, equals: .sky)
                .padding(.horizontal, 9)
                .padding(.top, 8)
                .padding(.bottom, 12)

            // 雪上的字
            editor($snowDraft, font: Fonts.round(14, .medium), color: Palette.snowInk, height: 96, fx: .snow)
                .focused($focus, equals: .snow)
                .padding(.horizontal, 9)
                .padding(.top, 14)
                .padding(.bottom, 10)
                .background(SnowLedge(seed: Double(note.seq)))
        }
        .background(Color.white.opacity(hover ? 0.09 : 0.06))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
            .stroke(Color.white.opacity(isCurrent ? 0.35 : 0.1), lineWidth: isCurrent ? 1 : 0.5))
        .shadow(color: .black.opacity(hover ? 0.4 : 0.28), radius: hover ? 12 : 8, y: hover ? 7 : 4)
        .spot("tile.\(note.id)")
        .onHover { h in withAnimation(.easeOut(duration: 0.18)) { hover = h } }
        .onAppear {
            snowDraft = note.text
            skyDraft = note.sky
            // 主页 + 刚新建的这张：光标直接放进它的雪上
            if autoFocus {
                DispatchQueue.main.async { focus = .snow; focused() }
            }
        }
        // 已经在主页上的空白便签，右键"新建主便签"时光标放进它
        .onChange(of: autoFocus) { _, on in
            if on { DispatchQueue.main.async { focus = .snow; focused() } }
        }
        // 打字只改这张便签自己的草稿，停手 0.3 秒后才写回便签
        .onReceive(NotificationCenter.default.publisher(for: .snowFlush)) { _ in
            if let p = pending { p.perform(); p.cancel(); pending = nil }
        }
        .onChange(of: snowDraft) { _, _ in commitSoon() }
        .onChange(of: skyDraft) { _, _ in commitSoon() }
        // 在菜单栏的玻璃里改了这张，而这里没在打字时，把新字拿过来
        // 这里没有还没存的字时（光标停着也算），把别处改的新字拿过来
        .onChange(of: note) { _, n in
            if pending == nil {
                if n.text != snowDraft { snowDraft = n.text }
                if n.sky != skyDraft { skyDraft = n.sky }
            }
        }
    }

    private func editor(_ text: Binding<String>, font: Font, color: Color, height: CGFloat, fx: TypeStyle) -> some View {
        ZStack(alignment: .topLeading) {
            TextEditor(text: text)
                .font(font)
                .foregroundColor(color)
                .tint(color)
                .scrollContentBackground(.hidden)
                .overlay(ThinScroller(dark: fx == .snow).allowsHitTesting(false))
                .frame(height: height)
                .overlay(TypeFX(style: fx, text: text.wrappedValue).allowsHitTesting(false))
        }
    }

    private func commitSoon() {
        pending?.cancel()
        let s = snowDraft, k = skyDraft
        let w = DispatchWorkItem {
            pending = nil   // 跑过了就清掉：退出前不能再拿这份旧字重跑一遍
            if note.text != s || note.sky != k {
                note.text = s
                note.sky = k
            }
        }
        pending = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: w)
    }
}

// 拖动排序：拖着的便签经过哪一张，就挪到那一张的位置；松手时结束。
struct ReorderDrop: DropDelegate {
    let target: UUID
    let store: Store
    @Binding var dragging: UUID?

    func dropEntered(info: DropInfo) {
        guard let d = dragging, d != target else { return }
        withAnimation(.easeInOut(duration: 0.2)) { store.reorder(d, over: target) }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }

    func performDrop(info: DropInfo) -> Bool {
        dragging = nil
        return true
    }
}

extension UTType { static let snowNote = UTType(exportedAs: "com.solomenn.snownote.note") }

// 拖动排序：按住便签最上面那一条拖到同一段里的别的便签上，两张换位置
struct Reorder: ViewModifier {
    let id: UUID
    let store: Store
    @Binding var dragging: UUID?
    func body(content: Content) -> some View {
        content
            .opacity(dragging == id ? 0.4 : 1)
            .onChange(of: dragging) { _, d in TestSpots.dragging = d != nil }
            .onDrag {
                dragging = id
                // 不管松手时落在哪里（便签的字上、空白处、窗口外），鼠标一松开就算拖完，便签恢复原样
                let t = Timer(timeInterval: 0.1, repeats: true) { t in
                    if NSEvent.pressedMouseButtons & 1 == 0 { t.invalidate(); dragging = nil }
                }
                RunLoop.main.add(t, forMode: .common)
                // 拖的是应用自己的一种数据（不是文字）：松手落在便签的字上时，不会把一串编号塞进字里
                let p = NSItemProvider()
                p.registerDataRepresentation(forTypeIdentifier: UTType.snowNote.identifier, visibility: .ownProcess) { done in
                    done(Data(id.uuidString.utf8), nil); return nil
                }
                return p
            }
            .onDrop(of: [.snowNote], delegate: ReorderDrop(target: id, store: store, dragging: $dragging))
    }
}

// 主页上的一张小便签：和开在最前面的小便签一个样子——整块磨砂透明，没有雪；
// 只有一块字、一种字体，能直接改。
// 开在最前面、删除，都在右键菜单里（Menus.swift）。开着的那张，边框更亮。
struct SmallTile: View {
    @Binding var note: Note
    @State private var hover = false
    @State private var width: CGFloat = 220   // 字那一块现在多宽：跟着主页窗口的宽变
    @State private var snowDraft = ""
    @State private var pending: DispatchWorkItem?
    @FocusState private var focus: CardField?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Color.clear.frame(height: 24).contentShape(Rectangle()).modifier(GrabCursor())
            FreeText(text: $snowDraft, font: .system(size: 14), color: .white.opacity(0.92),
                     lineHeight: 19, measure: .systemFont(ofSize: 14), width: width, minLines: 1, maxLines: 10)
                .spot("smalltext.\(note.id)")
                .background(GeometryReader { g in
                    Color.clear.onAppear { width = g.size.width }.onChange(of: g.size.width) { _, w in width = w }
                })
                .focused($focus, equals: .snow)
            if let pics = note.pics { PicStack(names: pics, width: width, spot: "tilepic.\(note.id).") }
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 12)
        .background(
            ZStack {
                Color.white.opacity(hover ? 0.1 : 0.07)
                LinearGradient(colors: [.white.opacity(0.06), .clear], startPoint: .top, endPoint: .center)
            }
        )
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
            .stroke(LinearGradient(colors: [.white.opacity(note.floating ? 0.5 : 0.3), .white.opacity(0.06)],
                                   startPoint: .top, endPoint: .bottom), lineWidth: 0.8))
        .shadow(color: .black.opacity(hover ? 0.36 : 0.25), radius: hover ? 12 : 8, y: hover ? 7 : 4)
        .spot("tile.\(note.id)")
        .onHover { h in withAnimation(.easeOut(duration: 0.18)) { hover = h } }
        .onAppear { snowDraft = note.text }
        .onReceive(NotificationCenter.default.publisher(for: .snowFlush)) { _ in
            if let p = pending { p.perform(); p.cancel(); pending = nil }
        }
        .onChange(of: snowDraft) { _, _ in commitSoon() }
        .onChange(of: note) { _, n in
            guard pending == nil else { return }   // 这里没有还没存的字时，把别处改的新字拿过来
            if n.text != snowDraft { snowDraft = n.text }
        }
    }

    private func commitSoon() {
        pending?.cancel()
        let s = snowDraft
        let w = DispatchWorkItem {
            pending = nil   // 跑过了就清掉：退出前不能再拿这份旧字重跑一遍
            if note.text != s { note.text = s }
        }
        pending = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: w)
    }
}

// "最近删除"里的一张便签：只能看，不能改。放回去、彻底删掉在右键菜单里。
struct BinTile: View {
    let note: Note
    @State private var hover = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            words(note.small ? note.text : note.sky, Font.system(size: 13), .white.opacity(0.88))
                .padding(.horizontal, 15)
                .padding(.top, 20)
                .padding(.bottom, 14)
            if let pics = note.pics {
                GeometryReader { g in PicStack(names: pics, width: g.size.width, spot: "binpic.\(note.id).") }
                    .frame(height: min(180, Pics.height(pics, width: 200)))
                    .clipped()
                    .padding(.horizontal, 15)
                    .padding(.bottom, 14)
            }
            if !note.small {
                words(note.text, Fonts.round(14, .medium), Palette.snowInk)
                    .padding(.horizontal, 15)
                    .padding(.top, 16)
                    .padding(.bottom, 16)
                    .background(SnowLedge(seed: Double(note.seq)))
            }
        }
        .background(Color.white.opacity(hover ? 0.1 : 0.07))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.white.opacity(0.14), lineWidth: 0.8))
        .spot("tile.\(note.id)")
        .onHover { h in withAnimation(.easeOut(duration: 0.18)) { hover = h } }
    }

    private func words(_ s: String, _ font: Font, _ color: Color) -> some View {
        Text(s.isEmpty ? " " : s)
            .font(font)
            .foregroundColor(color)
            .lineLimit(6)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}
