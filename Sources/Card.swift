import SwiftUI

// 弹出状态：pull 是落下来多少（0 = 全藏在菜单栏后面，1 = 全落下来），
// drag 是手往下拽 / 往上推的距离，cardHeight 是这块玻璃的高度，visible 为 false 时雪停下不动。
// editing：光标正在雪里。focusTick：要把光标放进雪里，每要一次加 1（⌥空格打开时）。
// pinned：钉在桌面上——不收回、浮在所有窗口上面、按住日期那一行可以拖到任意位置。
final class DropMotion: ObservableObject {
    @Published var pull: CGFloat = 0
    @Published var drag: CGFloat = 0
    @Published var cardHeight: CGFloat = 220
    @Published var visible = false
    @Published var editing = false
    @Published var focusTick = 0
    @Published var pinned = UserDefaults.standard.bool(forKey: "pinned")
}

// 从菜单栏下面落下来的那块玻璃，外面包一层裁切区，让它看起来是从菜单栏后面滑出来的。
struct DropView: View {
    @ObservedObject var store: Store
    @ObservedObject var motion: DropMotion
    var onRetract: () -> Void
    var onOpenMain: () -> Void
    var onTogglePin: () -> Void = {}
    var glass = true
    var time: Double? = nil

    static let margin: CGFloat = 20

    var body: some View {
        ZStack(alignment: .top) {
            CardView(store: store, motion: motion, onOpenMain: onOpenMain, onTogglePin: onTogglePin,
                     glass: glass, time: time, paused: !motion.visible)
                .offset(y: -(1 - motion.pull) * (motion.cardHeight + 30) + motion.drag)
                .gesture(dragGesture)
                .padding(.top, 6)
        }
        .frame(width: CardView.width + Self.margin * 2,
               height: motion.cardHeight + 6 + Self.margin * 2,
               alignment: .top)
        .clipped()
    }

    // 没钉住时：往下拽发沉、松手回弹；往上推就收回去。钉住时不收回。
    private var dragGesture: some Gesture {
        DragGesture(minimumDistance: 3)
            .onChanged { v in
                if motion.pinned { return }
                let dy = v.translation.height
                motion.drag = dy > 0 ? 24 * (1 - exp(-dy / 70)) : dy
            }
            .onEnded { v in
                if motion.pinned { return }
                if v.translation.height < -50 || v.predictedEndTranslation.height < -140 {
                    onRetract()
                } else {
                    withAnimation(.spring(response: 0.45, dampingFraction: 0.62)) { motion.drag = 0 }
                }
            }
    }
}

// 玻璃本身：顶上一行是日期、编号、图钉、主页；下面一整片雪就是一张纸，想写什么就写什么，Enter 换行。
struct CardView: View {
    @ObservedObject var store: Store
    @ObservedObject var motion: DropMotion
    var onOpenMain: () -> Void
    var onTogglePin: () -> Void
    var glass = true
    var time: Double? = nil
    var paused = false

    @State private var text: String
    @State private var noteID: UUID?
    @State private var pending: DispatchWorkItem?
    @FocusState private var focused: Bool

    static let width: CGFloat = 300

    init(store: Store, motion: DropMotion, onOpenMain: @escaping () -> Void, onTogglePin: @escaping () -> Void = {},
         glass: Bool = true, time: Double? = nil, paused: Bool = false) {
        self.store = store
        self.motion = motion
        self.onOpenMain = onOpenMain
        self.onTogglePin = onTogglePin
        self.glass = glass
        self.time = time
        self.paused = paused
        _text = State(initialValue: store.current?.text ?? "")
        _noteID = State(initialValue: store.current?.id)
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
                GlassIcon(name: motion.pinned ? "pin.fill" : "pin", action: onTogglePin)
                    .help(motion.pinned ? "取消固定" : "固定在桌面上，一直浮在最上面")
                GlassIcon(name: "square.grid.2x2", action: onOpenMain)
                    .help("便签主页")
            }
            .padding(.horizontal, 16)
            .padding(.top, 13)
            .padding(.bottom, 18)

            // 雪：一整片都是写字的地方
            ZStack(alignment: .topLeading) {
                if text.isEmpty {
                    Text("写点什么")
                        .font(Fonts.round(17, .medium))
                        .foregroundColor(Palette.snowInk.opacity(0.4))
                        .padding(.leading, 5)
                        .allowsHitTesting(false)
                }
                TextEditor(text: $text)
                    .font(Fonts.round(17, .medium))
                    .foregroundColor(Palette.snowInk)
                    .tint(Palette.snowInk)
                    .scrollContentBackground(.hidden)
                    .scrollIndicators(.never)
                    .focused($focused)
                    .frame(height: Self.textHeight(text))
            }
            .padding(.horizontal, 13)
            .padding(.top, 18)
            .padding(.bottom, 16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(SnowLedge(seed: Double(note?.seq ?? 3)))
            .contentShape(Rectangle())
            .onTapGesture { focused = true }
        }
        .frame(width: Self.width)
        .background(background)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Color.white.opacity(0.12), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.35), radius: 12, y: 6)
        .onChange(of: store.current) { _, n in reload(n) }
        .onChange(of: text) { _, _ in commitSoon() }
        .onChange(of: focused) { _, f in
            motion.editing = f
            if !f { commitNow() }
        }
        .onChange(of: motion.editing) { _, now in if !now { focused = false } }
        .onChange(of: motion.focusTick) { _, _ in focused = true }
    }

    // 便签在别处被改了（主页、换了当前便签）：没在打字时，把新内容拿过来。
    private func reload(_ n: Note?) {
        if let n, noteID == nil, focused {
            noteID = n.id          // 刚在空雪面上写出一张新便签，就是它
            return
        }
        if n?.id != noteID || !focused {
            noteID = n?.id
            let t = n?.text ?? ""
            if t != text { text = t }
        }
    }

    // 打字时不马上存：停手 0.3 秒后才写回便签。
    private func commitSoon() {
        pending?.cancel()
        let w = DispatchWorkItem { commitNow() }
        pending = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: w)
    }

    private func commitNow() {
        pending?.cancel()
        if store.current?.text != text { store.setCurrentText(text) }
    }

    // 雪里编辑框的高度：按行数估算，17 号字一行约 15 个字会折行；最少 2 行，最多 12 行，再多就在框里滚动。
    static func textHeight(_ s: String) -> CGFloat {
        let lines = s.components(separatedBy: "\n").reduce(0) { $0 + max(1, Int(ceil(Double($1.count) / 15))) }
        return CGFloat(min(max(lines, 2), 12)) * 23 + 4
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
