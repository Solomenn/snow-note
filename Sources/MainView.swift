import SwiftUI
import UniformTypeIdentifiers

// 主页面：整扇窗是透出桌面的磨砂玻璃，雪在后面飘；便签一张张排开，每张都是一片雪，字写在雪上。
// 主页窗口现在能不能被看见；看不见时雪停下不动。
final class WindowVisibility: ObservableObject {
    @Published var visible = true
}

struct MainView: View {
    @ObservedObject var store: Store
    @ObservedObject var visibility = WindowVisibility()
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

    private func addButton(_ name: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            KindIcon(name: name, plus: true, size: 13)
                .foregroundColor(Palette.deep)
                .frame(width: 30, height: 30)
                .background(Circle().fill(Palette.snowTop))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 10) {
                Text("便签")
                    .font(Fonts.round(26))
                    .foregroundColor(.white.opacity(0.92))
                Spacer()
                // 雪花加号：新建一张主便签，光标在它的雪上；小窗加号：新建一张小便签，开在桌面上
                addButton("snowflake") { withAnimation(.easeOut(duration: 0.2)) { store.newSnowNote() } }
                    .testSpot("main.plus")
                addButton("macwindow") { store.newFloatingNote() }
                    .testSpot("main.plusSmall")
            }
            .padding(.horizontal, 32)
            .padding(.top, 40)
            .padding(.bottom, 20)

            // 两段：上面是雪景便签（雪景玻璃上显示的那张排第一），下面是小便签（开在桌面上的排前面）。
            // 空白的小便签不显示，写了字才出现；雪景便签空着也显示（主页 + 新建的就是空的）。
            let snowNotes = store.notes.filter { !$0.small }
                .sorted { a, b in a.id == store.currentID && b.id != store.currentID }
            let smallNotes = store.notes.filter { $0.small && !$0.isBlank }
                .sorted { a, b in a.floating && !b.floating }
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    sectionIcon("snowflake")
                    LazyVGrid(columns: cols, alignment: .leading, spacing: 24) {
                        ForEach(snowNotes) { note in
                            NoteTile(
                                note: store.binding(note.id),
                                isCurrent: store.currentID == note.id,
                                setCurrent: {
                                    withAnimation(.easeInOut(duration: 0.3)) { store.currentID = note.id }
                                },
                                delete: { withAnimation { store.delete(note.id) } },
                                autoFocus: store.pendingFocus == note.id,
                                focused: { store.pendingFocus = nil }
                            )
                            .modifier(Reorder(id: note.id, store: store, dragging: $dragging))
                        }
                    }
                    if !smallNotes.isEmpty {
                        Rectangle().fill(Color.white.opacity(0.1)).frame(height: 1).padding(.vertical, 8)
                        sectionIcon("macwindow")
                        LazyVGrid(columns: cols, alignment: .leading, spacing: 24) {
                            ForEach(smallNotes) { note in
                                SmallTile(note: store.binding(note.id),
                                          delete: { withAnimation { store.delete(note.id) } })
                                    .modifier(Reorder(id: note.id, store: store, dragging: $dragging))
                            }
                        }
                    }
                }
                .padding(.horizontal, 32)
                .padding(.top, 4)
                .padding(.bottom, 36)
            }
            .scrollContentBackground(.hidden)
            // 拖到便签之外的空处松手：也算拖完
            .onDrop(of: [.snowNote], isTargeted: nil) { _ in dragging = nil; return true }
        }
        .background(
            ZStack {
                if glass { VisualEffect() } else { FakeWallpaper(time: time ?? 0) }
                Palette.deep.opacity(glass ? 0.5 : 0.45)
                SnowField(count: 80, time: time, paused: !visibility.visible)
                GrainOverlay(opacity: 0.03)
            }
            .ignoresSafeArea()
        )
        .frame(minWidth: 560, minHeight: 420)
    }
}

// 主页上的一张便签：和菜单栏落下来的那块玻璃一样——最上面一行右边是按钮（这一行按住可以拖动排序）；
// 下面两块各自独立的自由文本：玻璃上一块（白字），雪上一块（深灰字）。
// 右上角两个按钮：把这张挂到菜单栏（挂上去的那张按钮是亮的）、删除。
struct NoteTile: View {
    @AppStorage("skyAlpha") private var skyAlpha = 0.88   // 和雪景玻璃上的字一样透明
    @Binding var note: Note
    let isCurrent: Bool
    let setCurrent: () -> Void
    let delete: () -> Void
    var autoFocus = false          // 主页 + 刚新建的这张：出现时光标直接放进它的雪上
    var focused: () -> Void = {}   // 光标放进去以后调用一次（清掉 Store 里记的那张）
    @State private var hover = false
    @State private var snowDraft = ""
    @State private var skyDraft = ""
    @State private var pending: DispatchWorkItem?
    @FocusState private var focus: CardField?

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Spacer()
                Button(action: setCurrent) {
                    Image(systemName: "snowflake")   // 雪花：让这张显示在雪景玻璃上
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(.white.opacity(isCurrent ? 0.95 : 0.5))
                }
                .buttonStyle(.plain)
                .opacity(isCurrent || hover ? 1 : 0.011)
                .testSpot("snowflake.\(note.id)")

                Button(action: delete) {
                    Image(systemName: "trash")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(.white.opacity(0.5))
                }
                .buttonStyle(.plain)
                .opacity(hover ? 1 : 0.011)
                .testSpot("trash.\(note.id)")
            }
            .padding(.horizontal, 14)
            .padding(.top, 12)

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
        .shadow(color: .black.opacity(0.28), radius: 8, y: 4)
        .testSpot("tile.\(note.id)")
        .onHover { h in withAnimation(.easeOut(duration: 0.15)) { hover = h } }
        .onAppear {
            snowDraft = note.text
            skyDraft = note.sky
            // 主页 + 刚新建的这张：光标直接放进它的雪上
            if autoFocus {
                DispatchQueue.main.async { focus = .snow; focused() }
            }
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
                .scrollIndicators(.never)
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
        guard let d = dragging, d != target,
              let from = store.notes.firstIndex(where: { $0.id == d }),
              let to = store.notes.firstIndex(where: { $0.id == target }) else { return }
        withAnimation(.easeInOut(duration: 0.2)) {
            store.notes.move(fromOffsets: IndexSet(integer: from), toOffset: to > from ? to + 1 : to)
        }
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

// 主页上的一张小便签：和桌面上的小便签一个样子——整块磨砂透明，没有雪；
// 只有一块字、一种字体，能直接改。
// 右上角两个图标：小窗（在桌面上打开 / 收回，开着时是亮的）、垃圾桶（删除）。
struct SmallTile: View {
    @Binding var note: Note
    let delete: () -> Void
    @State private var hover = false
    @State private var snowDraft = ""
    @State private var pending: DispatchWorkItem?
    @FocusState private var focus: CardField?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 12) {
                Spacer()
                Button { note.floating.toggle() } label: {
                    Image(systemName: "macwindow")   // 亮 = 开在桌面上，暗 = 没开
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(.white.opacity(note.floating ? 0.95 : 0.5))
                }
                .buttonStyle(.plain)
                .opacity(note.floating || hover ? 1 : 0.011)
                .testSpot("window.\(note.id)")
                Button(action: delete) {
                    Image(systemName: "trash")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(.white.opacity(0.5))
                }
                .buttonStyle(.plain)
                .opacity(hover ? 1 : 0.011)
                .testSpot("trash.\(note.id)")
            }
            .padding(.horizontal, 4)
            FreeText(text: $snowDraft, font: .system(size: 14), color: .white.opacity(0.92),
                     lineHeight: 19, charsPerLine: 17, minLines: 1, maxLines: 10)
                .testSpot("smalltext.\(note.id)")
                .focused($focus, equals: .snow)
        }
        .padding(.horizontal, 10)
        .padding(.top, 10)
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
        .shadow(color: .black.opacity(0.25), radius: 8, y: 4)
        .testSpot("tile.\(note.id)")
        .onHover { h in withAnimation(.easeOut(duration: 0.15)) { hover = h } }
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
