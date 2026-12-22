import SwiftUI
import UniformTypeIdentifiers

// 主页面：整扇窗是透出桌面的磨砂玻璃，雪在后面飘；便签一张张排开，每张底边一道积雪。
// 当前那张的标题写在它的雪里；点笔迹按钮换一张。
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

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("便签")
                    .font(Fonts.round(26))
                    .foregroundColor(.white.opacity(0.92))
                Text("\(store.notes.count)")
                    .font(Fonts.mono(12))
                    .foregroundColor(.white.opacity(0.45))
                Spacer()
                Button { withAnimation(.easeOut(duration: 0.2)) { _ = store.add() } } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(Palette.deep)
                        .frame(width: 30, height: 30)
                        .background(Circle().fill(Palette.snowTop))
                }
                .buttonStyle(.plain)
                .help("新便签")
            }
            .padding(.horizontal, 32)
            .padding(.top, 40)
            .padding(.bottom, 20)

            ScrollView {
                LazyVGrid(columns: cols, alignment: .leading, spacing: 24) {
                    ForEach(store.notes) { note in
                        NoteTile(
                            note: store.binding(note.id),
                            isCurrent: store.currentID == note.id,
                            setCurrent: {
                                withAnimation(.easeInOut(duration: 0.5)) {
                                    store.currentID = (store.currentID == note.id) ? nil : note.id
                                }
                            },
                            delete: { withAnimation { store.delete(note.id) } }
                        )
                        // 按住便签（编号那一行或空白边缘）拖到别的便签上，两张换位置
                        .opacity(dragging == note.id ? 0.4 : 1)
                        .onDrag {
                            dragging = note.id
                            return NSItemProvider(object: note.id.uuidString as NSString)
                        }
                        .onDrop(of: [.text], delegate: ReorderDrop(target: note.id, store: store, dragging: $dragging))
                    }
                }
                .padding(.horizontal, 32)
                .padding(.top, 4)
                .padding(.bottom, 36)
            }
            .scrollContentBackground(.hidden)
            // 拖到便签之外的空处松手：也算拖完
            .onDrop(of: [.text], isTargeted: nil) { _ in dragging = nil; return true }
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

struct NoteTile: View {
    @Binding var note: Note
    let isCurrent: Bool
    let setCurrent: () -> Void
    let delete: () -> Void
    @State private var hover = false
    @State private var draft = ""
    @State private var pending: DispatchWorkItem?
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 10) {
                    Text(String(format: "No.%04d", note.seq))
                        .font(Fonts.mono(9))
                        .foregroundColor(.white.opacity(0.45))
                    Spacer()
                    Button(action: setCurrent) {
                        Image(systemName: "scribble.variable")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(.white.opacity(isCurrent ? 0.9 : 0.55))
                    }
                    .buttonStyle(.plain)
                    .opacity(isCurrent || hover ? 1 : 0)
                    .help(isCurrent ? "从雪上抹掉" : "写到雪上，设为当前")

                    Menu {
                        Button(note.done ? "标为未完成" : "标为完成") { note.done.toggle() }
                        Button("删除", role: .destructive, action: delete)
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 12))
                            .foregroundColor(.white.opacity(0.55))
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .opacity(hover ? 1 : 0)
                }

                // 打字只改这张便签自己的 draft；停手 0.3 秒后才写回便签，整个主页不会每打一个字就重画一遍
                TextEditor(text: $draft)
                    .font(.system(size: 13.5))
                    .foregroundColor(.white.opacity(0.88))
                    .tint(.white)
                    .scrollContentBackground(.hidden)
                    .scrollIndicators(.never)
                    .frame(height: 128)
                    .opacity(note.done ? 0.45 : 1)
                    .focused($focused)
                    .onAppear { draft = note.text }
                    .onChange(of: draft) { _, v in
                        pending?.cancel()
                        let w = DispatchWorkItem { if note.text != v { note.text = v } }
                        pending = w
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: w)
                    }
                    .onChange(of: note.text) { _, v in
                        // 别处改了这张便签（比如在雪上编辑了它），而这里没在打字时，把新字拿过来
                        if !focused && v != draft { draft = v }
                    }
            }
            .padding(14)

            ZStack(alignment: .topLeading) {
                SnowLedge(seed: Double(note.seq))
                if isCurrent {
                    Engraved(text: note.title, size: 15, covered: note.done ? 1 : 0, lines: 1)
                        .padding(.horizontal, 14)
                        .padding(.top, 13)
                        .transition(.opacity)
                }
            }
            .frame(height: isCurrent ? 44 : 16)
        }
        .background(Color.white.opacity(hover ? 0.09 : 0.06))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.white.opacity(0.1), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.28), radius: 8, y: 4)
        .onHover { h in withAnimation(.easeOut(duration: 0.15)) { hover = h } }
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
