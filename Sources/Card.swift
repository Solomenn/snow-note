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
    @Published var settle: CGFloat = 0   // 玻璃落下来停住时，雪面晃一下：0 = 平时，正数 = 雪面鼓起来一点
    let gusts = Gusts()
    @Published var adjusting = false   // 顶上那一条左边正显示着"玻璃上的字有多透明"的滑杆
    @Published var pinned = UserDefaults.standard.bool(forKey: "pinned")
    // 玻璃的宽，和被拖成的高；高没拖过就是 nil（跟着字数变）。存在 UserDefaults 里
    @Published var width: CGFloat = max(CardView.minWidth, CGFloat(UserDefaults.standard.object(forKey: "glassW") as? Double ?? Double(CardView.width)))
    @Published var fixedHeight: CGFloat? = (UserDefaults.standard.object(forKey: "glassH") as? Double).map { CGFloat($0) }

    func saveSize() {
        UserDefaults.standard.set(Double(width), forKey: "glassW")
        if let h = fixedHeight { UserDefaults.standard.set(Double(h), forKey: "glassH") }
    }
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
        .frame(width: motion.width + Self.margin * 2,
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
    @State private var sliding = false                        // 正按着滑杆拖
    @AppStorage("skyAlpha") private var skyAlpha = 0.88       // 玻璃上的字有多实：1 是全白，越小越透明；主页上的便签也用它
    @FocusState private var focus: CardField?

    static let width: CGFloat = 300        // 没拖过时的宽
    static let minWidth: CGFloat = 232     // 最窄：放得下五个按钮，左边还留一截能按住拖动
    static let minHeight: CGFloat = 150    // 最矮：玻璃一行字、雪上一行字
    // 右上角五个按钮（半圆、雪花加号、小窗加号、📌、四方格）连同右边距一共占的宽度：右边距 16 + 5 个 24 宽的按钮 + 4 个 8 的间隔 = 168，再多留 12。
    // 最上面那一条里，这块宽度以内是按钮，不算"按住拖动玻璃"的地方
    static let buttonsWidth: CGFloat = 180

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
            // 顶上五个按钮平时藏着；鼠标移到玻璃顶上这一条时才浮出来，移开又淡出
            HStack(spacing: 8) {
                if motion.adjusting {
                    Slider(value: $skyAlpha, in: 0.15...1, onEditingChanged: { on in
                        sliding = on
                        if !on && !headerHover { motion.adjusting = false }
                    })
                    .controlSize(.mini)
                    .tint(.white.opacity(0.7))
                }
                Spacer(minLength: 0)
                GlassIcon(name: "circle.lefthalf.filled") { motion.adjusting.toggle() }   // 显示 / 藏起左边的滑杆
                GlassIcon(name: "snowflake", plus: true, action: newSnow)      // 新建一张主便签，直接换到这块玻璃上
                GlassIcon(name: "macwindow", plus: true, action: onNewFloat)   // 新建一张小便签，开在桌面上
                GlassIcon(name: motion.pinned ? "pin.fill" : "pin", action: onTogglePin)
                GlassIcon(name: "square.grid.2x2", action: onOpenMain)
            }
            .opacity(headerHover ? 1 : 0.011)   // 藏着时几乎透明，但照样能点
            .padding(.horizontal, 16)
            .padding(.top, 13)
            .contentShape(Rectangle())
            .onHover { h in withAnimation(.easeOut(duration: h ? 0.15 : 0.35)) { headerHover = h }
                if !h && !sliding { motion.adjusting = false }   // 鼠标离开这一条，滑杆就藏起来
            }

            // 玻璃上的字
            FreeText(text: $skyText, font: .system(size: 14), color: .white.opacity(skyAlpha),
                     lineHeight: 19, charsPerLine: max(1, Int((motion.width - 32) / 14)), minLines: 1, maxLines: skyMaxLines,
                     fx: .sky, gusts: motion.gusts)
                .focused($focus, equals: .sky)
                .padding(.horizontal, 11)
                .padding(.top, 10)
                .padding(.bottom, 14)
                .contentShape(Rectangle())
                .onTapGesture { focus = .sky }

            // 雪上的字
            FreeText(text: $snowText, font: Fonts.round(17, .medium), color: Palette.snowInk,
                     lineHeight: 23, charsPerLine: max(1, Int((motion.width - 36) / 17)), minLines: 2, maxLines: 12,
                     fill: motion.fixedHeight != nil, fx: .snow)
                .focused($focus, equals: .snow)
                .padding(.horizontal, 13)
                .padding(.top, 18)
                .padding(.bottom, 16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(SnowLedge(seed: Double(note?.seq ?? (store.notes.map(\.seq).max() ?? 0) + 1)).scaleEffect(x: 1, y: 1 + motion.settle, anchor: .bottom))
                .contentShape(Rectangle())
                .onTapGesture { focus = .snow }
        }
        .frame(width: motion.width, height: motion.fixedHeight, alignment: .top)
        .background(background)
        .overlay(ResizeCursors())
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

    // 玻璃上的字最多显示几行：高度拖过以后，给雪至少留一行字的地方，剩下的才给玻璃；多出来的在框里滚动
    private var skyMaxLines: Int {
        guard let h = motion.fixedHeight else { return 10 }
        return min(10, max(1, Int((h - 126) / 19)))
    }

    private var background: some View {
        ZStack {
            if glass { VisualEffect() }
            Palette.deep.opacity(glass ? 0.55 : 0.72)
            SnowField(count: 36, time: time, paused: paused, gusts: motion.gusts)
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
    var fill = false   // true：不按字数算高度，占满剩下的地方（便签的高度被拖过以后）
    var fx: TypeStyle? = nil   // 写字时画面的反应；nil 就是没有
    var gusts: Gusts? = nil
    @State private var shown: CGFloat?   // 外框现在的高：字变多变少时，慢慢变到新的高度

    var body: some View {
        TextEditor(text: $text)
            .font(font)
            .foregroundColor(color)
            .tint(color)
            .scrollContentBackground(.hidden)
            .scrollIndicators(.never)
            .overlay { if let fx { TypeFX(style: fx, text: text, gusts: gusts).allowsHitTesting(false) } }
            // 里面的文字框马上变到新高度（不然会先滚上去再滚回来），外框再慢慢跟上
            .frame(height: fill ? nil : height)
            .frame(height: fill ? nil : (shown ?? height), alignment: .top)
            .frame(maxHeight: fill ? .infinity : nil)
            .onAppear { shown = height }
            .onChange(of: height) { _, h in withAnimation(.easeOut(duration: 0.2)) { shown = h } }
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
