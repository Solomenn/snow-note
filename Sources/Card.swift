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
    var onNewFloat: () -> Void = {}
    var glass = true
    var time: Double? = nil

    static let margin: CGFloat = 20

    var body: some View {
        ZStack(alignment: .top) {
            CardView(store: store, motion: motion, onOpenMain: onOpenMain, onTogglePin: onTogglePin, onNewFloat: onNewFloat,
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

// 玻璃本身：最上面一行右边是图钉、主页两个图标（这一行左边空着，按住它可以拖动玻璃）；下面两块各自独立的自由文本——
// 玻璃上一块（白字），雪上一块（深灰字，主要写当前要做的事）。两块都可以随便写、Enter 换行，互不影响。
enum CardField: Hashable {
    case sky
    case snow
}

struct CardView: View {
    @ObservedObject var store: Store
    @ObservedObject var motion: DropMotion
    var onOpenMain: () -> Void
    var onTogglePin: () -> Void
    var onNewFloat: () -> Void
    var glass = true
    var time: Double? = nil
    var paused = false

    @State private var snowText: String
    @State private var skyText: String
    @State private var noteID: UUID?
    @State private var pending: DispatchWorkItem?
    @State private var dirty = false   // 这块玻璃上打了还没存的字
    @State private var headerHover = false
    @FocusState private var focus: CardField?

    static let width: CGFloat = 300
    // 右上角四个按钮（雪花加号、小窗加号、📌、四方格）连同右边距一共占的宽度：右边距 16 + 4 个 24 宽的按钮 + 3 个 8 的间隔 = 136，再多留 12。
    // 最上面那一条里，这块宽度以内是按钮，不算"按住拖动玻璃"的地方
    static let buttonsWidth: CGFloat = 148

    init(store: Store, motion: DropMotion, onOpenMain: @escaping () -> Void, onTogglePin: @escaping () -> Void = {},
         onNewFloat: @escaping () -> Void = {},
         glass: Bool = true, time: Double? = nil, paused: Bool = false) {
        self.store = store
        self.motion = motion
        self.onOpenMain = onOpenMain
        self.onTogglePin = onTogglePin
        self.onNewFloat = onNewFloat
        self.glass = glass
        self.time = time
        self.paused = paused
        _snowText = State(initialValue: store.current?.text ?? "")
        _skyText = State(initialValue: store.current?.sky ?? "")
        _noteID = State(initialValue: store.current?.id)
    }

    var body: some View {
        let note = store.current
        VStack(alignment: .leading, spacing: 0) {
            // 顶上四个按钮平时藏着；鼠标移到玻璃顶上这一条时才浮出来，移开又淡出
            HStack(spacing: 8) {
                Spacer()
                GlassIcon(name: "snowflake", plus: true, action: newSnow)      // 新建一张主便签，直接换到这块玻璃上
                GlassIcon(name: "macwindow", plus: true, action: onNewFloat)   // 新建一张小便签，开在桌面上
                GlassIcon(name: motion.pinned ? "pin.fill" : "pin", action: onTogglePin)
                GlassIcon(name: "square.grid.2x2", action: onOpenMain)
            }
            .opacity(headerHover ? 1 : 0.011)   // 藏着时几乎透明，但照样能点
            .padding(.horizontal, 16)
            .padding(.top, 13)
            .contentShape(Rectangle())
            .onHover { h in withAnimation(.easeOut(duration: h ? 0.15 : 0.35)) { headerHover = h } }

            // 玻璃上的字
            FreeText(text: $skyText, font: .system(size: 14), color: .white.opacity(0.88),
                     lineHeight: 19, charsPerLine: 19, minLines: 1, maxLines: 10)
                .focused($focus, equals: .sky)
                .padding(.horizontal, 11)
                .padding(.top, 10)
                .padding(.bottom, 14)
                .contentShape(Rectangle())
                .onTapGesture { focus = .sky }

            // 雪上的字
            FreeText(text: $snowText, font: Fonts.round(17, .medium), color: Palette.snowInk,
                     lineHeight: 23, charsPerLine: 15, minLines: 2, maxLines: 12)
                .focused($focus, equals: .snow)
                .padding(.horizontal, 13)
                .padding(.top, 18)
                .padding(.bottom, 16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(SnowLedge(seed: Double(note?.seq ?? 3)))
                .contentShape(Rectangle())
                .onTapGesture { focus = .snow }
        }
        .frame(width: Self.width)
        .background(background)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Color.white.opacity(0.12), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.35), radius: 12, y: 6)
        .onChange(of: store.current) { _, n in reload(n) }
        .onReceive(NotificationCenter.default.publisher(for: .snowFlush)) { _ in commitNow() }
        .onChange(of: snowText) { _, t in if t != store.current?.text ?? "" { dirty = true; commitSoon() } }
        .onChange(of: skyText) { _, t in if t != store.current?.sky ?? "" { dirty = true; commitSoon() } }
        .onChange(of: focus) { _, f in
            motion.editing = (f != nil)
            if f == nil { commitNow() }
        }
        .onChange(of: motion.editing) { _, now in if !now { focus = nil } }
        .onChange(of: motion.focusTick) { _, _ in focus = .snow }
    }

    // 雪花加号：先把正在写的这张存好（它留在主页里），玻璃换成空白的，光标放在雪上；写了字才真的多出一张便签。
    private func newSnow() {
        commitNow()
        store.currentID = nil
        focus = .snow
    }

    // 便签在别处被改了（主页、换了挂在菜单栏的便签）：没在打字时，把新内容拿过来。
    private func reload(_ n: Note?) {
        if let n, noteID == nil, focus != nil {
            noteID = n.id          // 刚在空玻璃上写出一张新便签，就是它
            return
        }
        // 换了一张，或者这里没有还没存的字（光标停着但没在打）：把便签里的字拿过来
        if n?.id != noteID || focus == nil || !dirty {
            noteID = n?.id
            dirty = false
            let t = n?.text ?? "", k = n?.sky ?? ""
            if t != snowText { snowText = t }
            if k != skyText { skyText = k }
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
        guard dirty else { return }   // 这块玻璃上没打过新字：不写回去，免得把别处（主页）刚改的字盖掉
        dirty = false
        let n = store.current
        if n?.text != snowText || n?.sky != skyText {
            store.setCurrent(snow: snowText, sky: skyText)
        }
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

// 一块自由文本：多行编辑框。高度按行数估算：
// 每行 lineHeight 点高，一行大约 charsPerLine 个字会折行；最少 minLines 行，最多 maxLines 行，再多就在框里滚动。
struct FreeText: View {
    @Binding var text: String
    let font: Font
    let color: Color
    let lineHeight: CGFloat
    let charsPerLine: Int
    let minLines: Int
    let maxLines: Int

    var body: some View {
        TextEditor(text: $text)
            .font(font)
            .foregroundColor(color)
            .tint(color)
            .scrollContentBackground(.hidden)
            .scrollIndicators(.never)
            .frame(height: height)
    }

    private var height: CGFloat {
        let lines = text.components(separatedBy: "\n")
            .reduce(0) { $0 + max(1, Int(ceil(Double($1.count) / Double(charsPerLine)))) }
        return CGFloat(min(max(lines, minLines), maxLines)) * lineHeight + 4
    }
}

// 图标；plus 为 true 时右下角带一个小加号，表示"新建一张这种便签"：雪花 = 主便签，小窗 = 小便签
struct KindIcon: View {
    let name: String
    var plus = false
    var size: CGFloat
    var body: some View {
        Image(systemName: name)
            .font(.system(size: plus ? size * 0.92 : size, weight: .semibold))
            .offset(x: plus ? -size * 0.2 : 0, y: plus ? -size * 0.12 : 0)
            .overlay(alignment: .bottomTrailing) {
                if plus {
                    Image(systemName: "plus")
                        .font(.system(size: size * 0.62, weight: .heavy))
                        .offset(x: size * 0.42, y: size * 0.3)
                }
            }
    }
}

struct GlassIcon: View {
    let name: String
    var plus = false
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            KindIcon(name: name, plus: plus, size: 10.5)
                .foregroundColor(.white.opacity(0.78))
                .frame(width: 24, height: 24)
                .background(Circle().fill(Color.white.opacity(0.08)))
                .overlay(Circle().stroke(Color.white.opacity(0.12), lineWidth: 0.5))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
    }
}
