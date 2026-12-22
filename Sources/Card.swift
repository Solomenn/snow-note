import SwiftUI

// 弹出状态：pull 是落下来多少（0 = 全藏在菜单栏后面，1 = 全落下来），
// drag 是手往下拽 / 往上推的距离，cardHeight 是这块玻璃的高度，visible 为 false 时雪停下不动。
// editing：光标正在雪里的标题或某一条小项里。focusedRowEmpty：光标所在的那条小项是空的。
// deleteTick：在空的小项里按了删除键，每按一次加 1。focusTick：要把光标放进雪里的标题，每要一次加 1（⌥空格打开时）。
final class DropMotion: ObservableObject {
    @Published var pull: CGFloat = 0
    @Published var drag: CGFloat = 0
    @Published var cardHeight: CGFloat = 220
    @Published var visible = false
    @Published var editing = false
    var focusedRowEmpty = false
    @Published var deleteTick = 0
    @Published var focusTick = 0
    @Published var pinned = UserDefaults.standard.bool(forKey: "pinned")   // 钉在桌面上：不收回、浮在所有窗口上面、可拖到任意位置
}

// 从菜单栏下面落下来的那块玻璃，外面包一层裁切区，让它看起来是从菜单栏后面滑出来的。
struct DropView: View {
    @ObservedObject var store: Store
    @ObservedObject var motion: DropMotion
    var onRetract: () -> Void
    var onOpenMain: () -> Void
    var onTogglePin: () -> Void = {}
    var onMoveWindow: (_ ended: Bool) -> Void = { _ in }
    var glass = true
    var time: Double? = nil
    var covered: CGFloat? = nil

    static let margin: CGFloat = 20

    var body: some View {
        ZStack(alignment: .top) {
            CardView(store: store, motion: motion, onOpenMain: onOpenMain, onTogglePin: onTogglePin,
                     glass: glass, time: time, paused: !motion.visible, covered: covered)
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
                // 钉住时：拖动就是把整块玻璃挪到别处
                if motion.pinned { onMoveWindow(false); return }
                let dy = v.translation.height
                // 往下拽：像积雪一样发沉，最多拽出 24 点；往上推：跟手
                motion.drag = dy > 0 ? 24 * (1 - exp(-dy / 70)) : dy
            }
            .onEnded { v in
                if motion.pinned { onMoveWindow(true); return }
                if v.translation.height < -50 || v.predictedEndTranslation.height < -140 {
                    onRetract()
                } else {
                    withAnimation(.spring(response: 0.45, dampingFraction: 0.62)) { motion.drag = 0 }
                }
            }
    }
}

// 玻璃本身：上面是日期、编号、两个按钮和小项，下面一道积雪，标题写在雪里。
// 标题和每一条小项都是在原处直接改的：点哪里，光标就在哪里。
struct EditRow: Identifiable, Equatable {
    var id = UUID()
    var text: String
    var checked: Bool?     // nil 表示这一行没有方框
}

enum CardField: Hashable {
    case title
    case row(UUID)
}

struct CardView: View {
    @ObservedObject var store: Store
    @ObservedObject var motion: DropMotion
    var onOpenMain: () -> Void
    var onTogglePin: () -> Void
    var glass = true
    var time: Double? = nil
    var paused = false
    var covered: CGFloat? = nil

    @State private var title: String
    @State private var rows: [EditRow]
    @State private var noteID: UUID?
    @State private var pending: DispatchWorkItem?
    @FocusState private var focus: CardField?

    static let width: CGFloat = 300

    init(store: Store, motion: DropMotion, onOpenMain: @escaping () -> Void, onTogglePin: @escaping () -> Void = {},
         glass: Bool = true, time: Double? = nil, paused: Bool = false, covered: CGFloat? = nil) {
        self.store = store
        self.motion = motion
        self.onOpenMain = onOpenMain
        self.onTogglePin = onTogglePin
        self.glass = glass
        self.time = time
        self.paused = paused
        self.covered = covered
        let n = store.current
        _title = State(initialValue: n?.title ?? "")
        _rows = State(initialValue: Self.rows(of: n))
        _noteID = State(initialValue: n?.id)
    }

    var body: some View {
        let note = store.current
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text(Self.dateText(Date()) + " · " + (note.map { String(format: "No.%04d", $0.seq) } ?? "No.----"))
                    .font(Fonts.mono(9.5))
                    .foregroundColor(.white.opacity(0.5))
                    .lineLimit(1)
                    .fixedSize()
                Spacer()
                GlassIcon(name: note?.done == true ? "arrow.uturn.backward" : "checkmark") {
                    if let note {
                        commitNow()
                        withAnimation(.easeInOut(duration: 1.1)) { store.toggleDone(note.id) }
                    }
                }
                .disabled(note == nil)
                .opacity(note == nil ? 0.35 : 1)
                .help(note?.done == true ? "让字重新露出来" : "完成：让雪盖住它")
                GlassIcon(name: motion.pinned ? "pin.fill" : "pin", action: onTogglePin)
                    .help(motion.pinned ? "取消固定" : "固定在桌面上，一直浮在最上面")
                GlassIcon(name: "square.grid.2x2", action: onOpenMain)
                    .help("便签主页")
            }
            .padding(.horizontal, 16)
            .padding(.top, 13)

            if !rows.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(rows) { row in rowView(row) }
                }
                .padding(.horizontal, 16)
                .padding(.top, 14)
            }

            Color.clear.frame(height: 22)

            titleView(note)
                .padding(.horizontal, 18)
                .padding(.top, 20)
                .padding(.bottom, 18)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(SnowLedge(seed: Double(note?.seq ?? 3)))
                .contentShape(Rectangle())
                .onTapGesture { focus = .title }
        }
        .frame(width: Self.width)
        .background(background)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Color.white.opacity(0.12), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.35), radius: 12, y: 6)
        .onChange(of: store.current) { _, n in reload(n) }
        .onChange(of: title) { _, _ in commitSoon() }
        .onChange(of: rows) { _, _ in commitSoon(); updateRowEmpty() }
        .onChange(of: focus) { _, f in
            motion.editing = (f != nil)
            updateRowEmpty()
            if f == nil { commitNow(dropEmptyRows: true) }
        }
        .onChange(of: motion.editing) { _, now in if !now { focus = nil } }
        .onChange(of: motion.deleteTick) { _, _ in deleteFocusedEmptyRow() }
        .onChange(of: motion.focusTick) { _, _ in focus = .title }
    }

    // 雪里的标题：底下一直有一个输入框，字颜色是透明的；上面盖着按进雪里的字。
    // 点下去光标就落在点的那个字旁边；正在输入时，盖着的字拿掉，输入框的字显出来。
    @ViewBuilder
    private func titleView(_ note: Note?) -> some View {
        let editingTitle = focus == .title
        ZStack(alignment: .topLeading) {
            TextField("", text: $title, axis: .vertical)
                .textFieldStyle(.plain)
                .font(Fonts.round(20))
                .foregroundColor(editingTitle ? Palette.snowInk : .clear)
                .tint(Palette.snowInk)
                .lineLimit(1...3)
                .focused($focus, equals: .title)
                .onSubmit { addRow(at: rows.count) }
            if !editingTitle {
                if title.isEmpty {
                    Engraved(text: "在雪上写下现在要做的事", size: 15)
                        .opacity(0.55)
                        .allowsHitTesting(false)
                } else {
                    Engraved(text: title, size: 20, covered: covered ?? (note?.done == true ? 1 : 0))
                        .allowsHitTesting(false)
                }
            }
        }
    }

    // 玻璃上的一条小项：方框（或圆点）+ 直接可改的字。Enter 在下面新起一条；空的时候按删除键，这一条去掉。
    private func rowView(_ row: EditRow) -> some View {
        let checked = row.checked == true
        return HStack(alignment: .firstTextBaseline, spacing: 9) {
            if let c = row.checked {
                Button { toggle(row.id) } label: {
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
            TextField("", text: binding(row.id), axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .foregroundColor(.white.opacity(checked ? 0.38 : 0.86))
                .tint(.white)
                .lineLimit(1...3)
                .focused($focus, equals: .row(row.id))
                .onSubmit {
                    if let i = rows.firstIndex(where: { $0.id == row.id }) { addRow(at: i + 1) }
                }
        }
    }

    private func binding(_ id: UUID) -> Binding<String> {
        Binding(get: { rows.first { $0.id == id }?.text ?? "" },
                set: { v in if let i = rows.firstIndex(where: { $0.id == id }) { rows[i].text = v } })
    }

    // 在第 index 个位置插入一条空的方框小项，并把光标放进去。
    private func addRow(at index: Int) {
        let r = EditRow(text: "", checked: false)
        rows.insert(r, at: min(index, rows.count))
        commitNow()
        DispatchQueue.main.async { focus = .row(r.id) }
    }

    private func toggle(_ id: UUID) {
        guard let i = rows.firstIndex(where: { $0.id == id }), rows[i].checked != nil else { return }
        rows[i].checked?.toggle()
        commitNow()
    }

    // 在空的小项里按删除键：这一条去掉，光标回到上一条（没有上一条就回到雪里的标题）。
    private func deleteFocusedEmptyRow() {
        guard case .row(let id) = focus, let i = rows.firstIndex(where: { $0.id == id }), rows[i].text.isEmpty else { return }
        rows.remove(at: i)
        commitNow()
        let next: CardField = i > 0 ? .row(rows[i - 1].id) : .title
        DispatchQueue.main.async { focus = next }
    }

    private func updateRowEmpty() {
        if case .row(let id) = focus {
            motion.focusedRowEmpty = rows.first { $0.id == id }?.text.isEmpty ?? false
        } else {
            motion.focusedRowEmpty = false
        }
    }

    // 便签在别处被改了（主页、换了当前事项）：没在打字时，把新内容拿过来。
    private func reload(_ n: Note?) {
        if let n, noteID == nil, focus != nil {
            noteID = n.id          // 刚在空雪面上写出一张新便签，就是它
            return
        }
        if n?.id != noteID || focus == nil {
            noteID = n?.id
            let t = n?.title ?? ""
            let r = Self.rows(of: n)
            if t != title { title = t }
            if r.map(\.text) != rows.map(\.text) || r.map(\.checked) != rows.map(\.checked) { rows = r }
        }
    }

    // 打字时不马上存：停手 0.3 秒后才写回便签。
    private func commitSoon() {
        pending?.cancel()
        let w = DispatchWorkItem { commitNow() }
        pending = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: w)
    }

    private func commitNow(dropEmptyRows: Bool = false) {
        pending?.cancel()
        if dropEmptyRows && rows.contains(where: { $0.text.trimmingCharacters(in: .whitespaces).isEmpty }) {
            rows.removeAll { $0.text.trimmingCharacters(in: .whitespaces).isEmpty }
        }
        let text = Self.compose(title, rows)
        if store.current?.text != text { store.setCurrentText(text) }
    }

    static func rows(of n: Note?) -> [EditRow] {
        (n?.items ?? []).map { EditRow(text: $0.text, checked: $0.checked) }
    }

    // 标题 + 小项 → 便签的字：第一行标题，后面每行一条（方框写成 "- [ ] " 或 "- [x] "）。
    static func compose(_ title: String, _ rows: [EditRow]) -> String {
        ([title] + rows.map { r in
            switch r.checked {
            case .some(true): return "- [x] " + r.text
            case .some(false): return "- [ ] " + r.text
            case .none: return r.text
            }
        }).joined(separator: "\n")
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
