import SwiftUI

// 弹出状态：pull 是落下来多少（0 = 全藏在菜单栏后面，1 = 全落下来），
// drag 是手往下拽 / 往上推的距离，cardHeight 是这块玻璃的高度，visible 为 false 时雪停下不动。
// editing 为 true 时雪上是多行编辑框；draft 是编辑框里正在写的整张便签（第一行标题，后面每行一条小项）。
final class DropMotion: ObservableObject {
    @Published var pull: CGFloat = 0
    @Published var drag: CGFloat = 0
    @Published var cardHeight: CGFloat = 220
    @Published var visible = false
    @Published var editing = false
    @Published var draft = ""
}

// 从菜单栏下面落下来的那块玻璃，外面包一层裁切区，让它看起来是从菜单栏后面滑出来的。
struct DropView: View {
    @ObservedObject var store: Store
    @ObservedObject var motion: DropMotion
    var onRetract: () -> Void
    var onOpenMain: () -> Void
    var glass = true
    var time: Double? = nil
    var covered: CGFloat? = nil

    static let margin: CGFloat = 20

    var body: some View {
        ZStack(alignment: .top) {
            CardView(store: store, motion: motion, onOpenMain: onOpenMain, glass: glass, time: time,
                     paused: !motion.visible, covered: covered)
                .offset(y: -(1 - motion.pull) * (motion.cardHeight + 30) + motion.drag)
                .gesture(dragGesture)
                .padding(.top, 6)
        }
        .frame(width: CardView.width + Self.margin * 2,
               height: motion.cardHeight + 6 + Self.margin * 2,
               alignment: .top)
        .clipped()
    }

    private var dragGesture: some Gesture {
        DragGesture(minimumDistance: 3)
            .onChanged { v in
                let dy = v.translation.height
                // 往下拽：像积雪一样发沉，最多拽出 24 点；往上推：跟手
                motion.drag = dy > 0 ? 24 * (1 - exp(-dy / 70)) : dy
            }
            .onEnded { v in
                if v.translation.height < -50 || v.predictedEndTranslation.height < -140 {
                    onRetract()
                } else {
                    withAnimation(.spring(response: 0.45, dampingFraction: 0.62)) { motion.drag = 0 }
                }
            }
    }
}

// 玻璃本身：上面是日期、编号、两个按钮和小项，下面一道积雪，标题写在雪里。
struct CardView: View {
    @ObservedObject var store: Store
    @ObservedObject var motion: DropMotion
    var onOpenMain: () -> Void
    var glass = true
    var time: Double? = nil
    var paused = false
    var covered: CGFloat? = nil

    @FocusState private var focused: Bool
    @State private var pending: DispatchWorkItem?

    static let width: CGFloat = 300

    var body: some View {
        let note = store.current
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text(Self.dateText(Date()) + "  ·  " + (note.map { String(format: "No.%04d", $0.seq) } ?? "No.----"))
                    .font(Fonts.mono(9.5))
                    .foregroundColor(.white.opacity(0.5))
                Spacer()
                GlassIcon(name: note?.done == true ? "arrow.uturn.backward" : "checkmark") {
                    if let note {
                        withAnimation(.easeInOut(duration: 1.1)) { store.toggleDone(note.id) }
                    }
                }
                .disabled(note == nil)
                .opacity(note == nil ? 0.35 : 1)
                .help(note?.done == true ? "让字重新露出来" : "完成：让雪盖住它")
                GlassIcon(name: "square.grid.2x2", action: onOpenMain)
                    .help("便签主页")
            }
            .padding(.horizontal, 16)
            .padding(.top, 13)

            if !motion.editing, let note, !note.items.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(note.items) { item in
                        GlassItemRow(item: item) { store.toggleItem(note.id, line: item.id) }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 14)
            }

            Color.clear.frame(height: 22)

            title(note)
                .padding(.horizontal, 18)
                .padding(.top, 20)
                .padding(.bottom, 18)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(SnowLedge(seed: Double(note?.seq ?? 3)))
        }
        .frame(width: Self.width)
        .background(background)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Color.white.opacity(0.12), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.35), radius: 12, y: 6)
    }

    @ViewBuilder
    private func title(_ note: Note?) -> some View {
        if motion.editing {
            ZStack(alignment: .topLeading) {
                if motion.draft.isEmpty {
                    Text("第一行写现在要做的事\n下面每行一条小项")
                        .font(Fonts.round(15, .medium))
                        .foregroundColor(Palette.snowInk.opacity(0.45))
                        .padding(.leading, 5)
                        .allowsHitTesting(false)
                }
                TextEditor(text: $motion.draft)
                    .font(Fonts.round(15, .medium))
                    .foregroundColor(Palette.snowInk)
                    .tint(Palette.snowInk)
                    .scrollContentBackground(.hidden)
                    .scrollIndicators(.never)
                    .focused($focused)
                    .frame(height: Self.editorHeight(motion.draft))
                    .onAppear { focused = true }
                    .onChange(of: motion.draft) { _, v in scheduleCommit(v) }
                    .onChange(of: focused) { _, now in if !now { motion.editing = false } }
            }
            .onChange(of: motion.editing) { _, now in
                if !now { pending?.cancel(); commit(motion.draft) }
            }
        } else if let note, !note.title.isEmpty {
            Engraved(text: note.title, size: 20, covered: covered ?? (note.done ? 1 : 0))
                .contentShape(Rectangle())
                .onTapGesture { beginEditing() }
        } else {
            Engraved(text: "在雪上写下现在要做的事", size: 15)
                .opacity(0.55)
                .contentShape(Rectangle())
                .onTapGesture { beginEditing() }
        }
    }

    // 点雪：把整张便签的字放进编辑框，开始编辑。
    private func beginEditing() {
        motion.draft = store.current?.text ?? ""
        motion.editing = true
    }

    // 打字时不马上存：停手 0.3 秒后才把编辑框里的字写回便签。
    private func scheduleCommit(_ v: String) {
        pending?.cancel()
        let w = DispatchWorkItem { commit(v) }
        pending = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: w)
    }

    private func commit(_ v: String) {
        if store.current?.text != v { store.setCurrentText(v) }
    }

    // 编辑框的高度：按行数估算，一行中文约 17 个字会折行；最矮 2 行，最高 11 行，超过就在框里滚动。
    static func editorHeight(_ s: String) -> CGFloat {
        let lines = s.components(separatedBy: "\n").reduce(0) { $0 + max(1, Int(ceil(Double($1.count) / 17))) }
        return CGFloat(min(max(lines, 2), 11)) * 21 + 10
    }

    private var background: some View {
        ZStack {
            if glass { VisualEffect() }
            Palette.deep.opacity(glass ? 0.55 : 0.72)
            SnowField(count: 36, time: time, paused: paused)
            GrainOverlay(opacity: 0.035)
        }
    }

    static func dateText(_ d: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "MM/dd EEE HH:mm"
        return f.string(from: d)
    }
}

// 玻璃上的一行小项：方框 + 淡白色的字；勾上后变暗、划掉。
struct GlassItemRow: View {
    let item: Note.Item
    let toggle: () -> Void

    var body: some View {
        let checked = item.checked == true
        HStack(alignment: .firstTextBaseline, spacing: 9) {
            if let c = item.checked {
                Button(action: toggle) {
                    Image(systemName: c ? "checkmark.square.fill" : "square")
                        .font(.system(size: 11))
                        .foregroundColor(.white.opacity(c ? 0.5 : 0.65))
                }
                .buttonStyle(.plain)
            } else {
                Text("·")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(.white.opacity(0.5))
                    .frame(width: 11)
            }
            Text(item.text)
                .font(.system(size: 13))
                .foregroundColor(.white.opacity(checked ? 0.38 : 0.86))
                .strikethrough(checked, color: .white.opacity(0.35))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
    }
}

struct GlassIcon: View {
    let name: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: name)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundColor(.white.opacity(0.78))
                .frame(width: 24, height: 24)
                .background(Circle().fill(Color.white.opacity(0.08)))
                .overlay(Circle().stroke(Color.white.opacity(0.12), lineWidth: 0.5))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
    }
}
