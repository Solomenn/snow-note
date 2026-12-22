import SwiftUI

// 弹出状态：pull 是落下来多少（0 = 全藏在菜单栏后面，1 = 全落下来），
// drag 是手往下拽 / 往上推的距离，cardHeight 是这块玻璃的高度，visible 为 false 时雪停下不动。
final class DropMotion: ObservableObject {
    @Published var pull: CGFloat = 0
    @Published var drag: CGFloat = 0
    @Published var cardHeight: CGFloat = 220
    @Published var visible = false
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
            CardView(store: store, onOpenMain: onOpenMain, glass: glass, time: time,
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
    var onOpenMain: () -> Void
    var glass = true
    var time: Double? = nil
    var paused = false
    var covered: CGFloat? = nil

    @State private var editing = false
    @FocusState private var focused: Bool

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

            if let note, !note.items.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(note.items) { item in
                        GlassItemRow(item: item) { store.toggleItem(note.id, line: item.id) }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 14)
            }

            Color.clear.frame(height: 22)

            ZStack(alignment: .topLeading) {
                SnowLedge(seed: Double(note?.seq ?? 3))
                title(note)
                    .padding(.horizontal, 18)
                    .padding(.top, 20)
                    .padding(.bottom, 20)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(width: Self.width)
        .background(background)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Color.white.opacity(0.12), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.35), radius: 12, y: 6)
    }

    @ViewBuilder
    private func title(_ note: Note?) -> some View {
        if editing {
            TextField("", text: titleBinding, axis: .vertical)
                .textFieldStyle(.plain)
                .font(Fonts.round(20))
                .foregroundColor(Palette.snowInk)
                .tint(Palette.snowInk)
                .lineLimit(1...3)
                .focused($focused)
                .onSubmit { editing = false }
                .onAppear { focused = true }
                .onChange(of: focused) { _, now in if !now { editing = false } }
        } else if let note, !note.title.isEmpty {
            Engraved(text: note.title, size: 20, covered: covered ?? (note.done ? 1 : 0))
                .contentShape(Rectangle())
                .onTapGesture { editing = true }
        } else {
            Engraved(text: "在雪上写下现在要做的事", size: 15)
                .opacity(0.55)
                .contentShape(Rectangle())
                .onTapGesture { editing = true }
        }
    }

    private var background: some View {
        ZStack {
            if glass { VisualEffect() }
            Palette.deep.opacity(glass ? 0.55 : 0.72)
            SnowField(count: 36, time: time, paused: paused)
            GrainOverlay(opacity: 0.08)
        }
    }

    private var titleBinding: Binding<String> {
        Binding(get: { store.current?.title ?? "" },
                set: { store.setCurrentTitle($0) })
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
