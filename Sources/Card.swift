import SwiftUI

// 弹出状态：pull 是落下来多少（0 = 全藏在菜单栏后面，1 = 全落下来），
// drag 是手往下拽 / 往上推的距离，cardHeight 是这块玻璃的高度。
// editing：光标正在雪里。focusTick：要把光标放进雪里，每要一次加 1（⌥空格打开时）。
// pinned：固定在最前面——不收回、浮在所有窗口上面、按住最上面那一条可以拖到任意位置。
final class DropMotion: ObservableObject {
    @Published var pull: CGFloat = 0
    @Published var drag: CGFloat = 0
    @Published var cardHeight: CGFloat = 220
    @Published var editing = false
    @Published var focusTick = 0
    @Published var lifted = false        // 正被按住拖着
    @Published var settle: CGFloat = 0   // 玻璃落下来停住时，雪面晃一下：0 = 平时，正数 = 雪面鼓起来一点
    let gusts = Gusts()
    var onSwap: (() -> Void)?   // 玻璃上的字换成了另一张便签的，或者被主页改了
    @Published var pinned = UserDefaults.standard.bool(forKey: "pinned")
    // 玻璃的宽，和被拖成的高；高没拖过就是 nil（跟着字数变）。存在 UserDefaults 里
    @Published var width: CGFloat = max(CardView.minWidth, CGFloat(UserDefaults.standard.object(forKey: "glassW") as? Double ?? Double(CardView.width)))
    @Published var fixedHeight: CGFloat? = (UserDefaults.standard.object(forKey: "glassH") as? Double).map { CGFloat($0) }

    func saveSize() {
        UserDefaults.standard.set(Double(width), forKey: "glassW")
        // 高度没固定 → 不留记录，下次打开也跟着字数变
        if let h = fixedHeight { UserDefaults.standard.set(Double(h), forKey: "glassH") } else { UserDefaults.standard.removeObject(forKey: "glassH") }
    }
}

// 从菜单栏下面落下来的那块玻璃，外面包一层裁切区，让它看起来是从菜单栏后面滑出来的。
struct DropView: View {
    @ObservedObject var store: Store
    @ObservedObject var motion: DropMotion
    var onRetract: () -> Void
    var glass = true
    var time: Double? = nil

    static let margin: CGFloat = 20

    var body: some View {
        ZStack(alignment: .top) {
            CardView(store: store, motion: motion,
                     glass: glass, time: time)
                .scaleEffect(motion.lifted ? 1.02 : 1)
                .animation(FX.on ? .spring(response: 0.28, dampingFraction: 0.65) : nil, value: motion.lifted)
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

// 玻璃本身：最上面空着一条，按住它可以拖动玻璃；下面两块各自独立的自由文本——
// 玻璃上一块（白字），雪上一块（深灰字，主要写当前要做的事）。两块都可以随便写、Enter 换行，互不影响。
enum CardField: Hashable {
    case sky
    case snow
}

struct CardView: View {
    @ObservedObject var store: Store
    @ObservedObject var motion: DropMotion
    var glass = true
    var time: Double? = nil

    @State private var snowText: String
    @State private var skyText: String
    @State private var noteID: UUID?
    @State private var pending: DispatchWorkItem?
    @State private var veil: CGFloat = 0   // 刚换了一张便签：1 是字还藏着，慢慢变到 0，字浮出来
    @State private var dirty = false   // 这块玻璃上打了还没存的字
    @AppStorage("skyAlpha") private var skyAlpha = 0.88       // 玻璃上的字有多实：1 是全白，越小越透明；主页上的便签也用它
    @FocusState private var focus: CardField?

    static let width: CGFloat = 300        // 没拖过时的宽
    static let minWidth: CGFloat = 160     // 最窄
    static let minHeight: CGFloat = 150    // 最矮：玻璃一行字、雪上一行字

    init(store: Store, motion: DropMotion,
         glass: Bool = true, time: Double? = nil) {
        self.store = store
        self.motion = motion
        self.glass = glass
        self.time = time
        _snowText = State(initialValue: store.current?.text ?? "")
        _skyText = State(initialValue: store.current?.sky ?? "")
        _noteID = State(initialValue: store.current?.id)
    }

    var body: some View {
        let note = store.current
        VStack(alignment: .leading, spacing: 0) {
            // 顶上空着的一条：按住它可以拖动玻璃。功能都在右键菜单里
            Color.clear.frame(height: 37).contentShape(Rectangle()).modifier(GrabCursor())

            // 玻璃上的字
            FreeText(text: $skyText, font: .system(size: 14), color: .white.opacity(skyAlpha),
                     lineHeight: 19, measure: .systemFont(ofSize: 14), width: motion.width - 22, minLines: 1, maxLines: skyMaxLines,
                     fx: .sky, gusts: motion.gusts)
                .focused($focus, equals: .sky)
                .opacity(1 - veil).offset(y: -5 * veil)
                .padding(.horizontal, 11)
                .padding(.top, 10)
                .padding(.bottom, 14)
                .contentShape(Rectangle())
                .onTapGesture { focus = .sky }

            // 雪上的字
            FreeText(text: $snowText, font: Fonts.round(17, .medium), color: Palette.snowInk,
                     lineHeight: 23, measure: Fonts.nsRound(17, .medium), width: motion.width - 26, minLines: 2, maxLines: 12,
                     fill: motion.fixedHeight != nil, fx: .snow)
                .focused($focus, equals: .snow)
                .opacity(1 - veil).offset(y: 7 * veil)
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
        .shadow(color: .black.opacity(motion.lifted ? 0.5 : 0.35), radius: motion.lifted ? 14 : 12, y: motion.lifted ? 9 : 6)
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

    // 便签在别处被改了（主页、换了挂在菜单栏的便签）：没在打字时，把新内容拿过来。
    private func reload(_ n: Note?) {
        // 玻璃上的字和这张便签一样，才是刚写出来的；不一样就是放回来的旧便签，要把它的字拿过来
        if let n, noteID == nil, focus != nil, dirty || (n.text == snowText && n.sky == skyText) {
            noteID = n.id          // 刚在空玻璃上写出一张新便签，就是它
            return
        }
        // 换了一张，或者这里没有还没存的字（光标停着但没在打）：把便签里的字拿过来
        if n?.id != noteID || focus == nil || !dirty {
            let other = n?.id != noteID
            noteID = n?.id
            dirty = false
            let t = n?.text ?? "", k = n?.sky ?? ""
            let swapped = t != snowText || k != skyText
            if t != snowText { snowText = t }
            if k != skyText { skyText = k }
            if swapped { motion.onSwap?() }
            if other && swapped { surface() }
        }
    }

    // 玻璃上换了一张便签：雪面鼓一下再晃平，字从下面浮出来
    private func surface() {
        guard FX.on, motion.pull > 0.5 else { return }
        veil = 1
        DispatchQueue.main.async {
            withAnimation(.easeOut(duration: 0.4)) { veil = 0 }
            withAnimation(.easeOut(duration: 0.12)) { motion.settle = 0.05 }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                withAnimation(.spring(response: 0.42, dampingFraction: 0.4)) { motion.settle = 0 }
            }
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
            SnowField(count: 36, time: time, gusts: motion.gusts)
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

// 一段字在这么宽的文字框里会排成几行：真的排一遍再数，汉字、英文、长单词折行都算得对。
enum Lines {
    private static var known: [String: Int] = [:]   // 刚算过的，同样的字不用再排一遍

    // width：文字框的宽。最多数到 limit 行，再多的不用排
    static func count(_ text: String, _ font: NSFont, width: CGFloat, limit: Int) -> Int {
        let key = "\(font.fontName) \(font.pointSize) \(width) \(limit) \(text)"
        if let n = known[key] { return n }
        let storage = NSTextStorage(string: text, attributes: [.font: font])
        let manager = NSLayoutManager()
        // 文字框里左右各空 5 点（系统默认）。少算 1 点：宁可多一行，不让最后一行被挡住
        let box = NSTextContainer(size: NSSize(width: max(20, width - 1), height: CGFloat(limit + 1) * font.pointSize * 2))
        box.lineFragmentPadding = 5
        manager.addTextContainer(box)
        storage.addLayoutManager(manager)
        manager.ensureLayout(for: box)
        var n = 0
        manager.enumerateLineFragments(forGlyphRange: manager.glyphRange(for: box)) { _, _, _, _, _ in n += 1 }
        if text.isEmpty || manager.extraLineFragmentTextContainer != nil { n += 1 }   // 最后是回车：下面还有一个空行
        n = min(max(n, 1), limit)
        if known.count > 60 { known = [:] }
        known[key] = n
        return n
    }
}

// 一块自由文本：多行编辑框。高度跟着行数走：
// 每行 lineHeight 点高；用 measure 这个字体、width 这么宽排出来有几行，就多高；最少 minLines 行，最多 maxLines 行，再多就在框里滚动。
struct FreeText: View {
    @Binding var text: String
    let font: Font
    let color: Color
    let lineHeight: CGFloat
    let measure: NSFont
    let width: CGFloat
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
            .overlay(ThinScroller(dark: fx == .snow).allowsHitTesting(false))
            .overlay { if let fx { TypeFX(style: fx, text: text, gusts: gusts).allowsHitTesting(false) } }
            // 里面的文字框马上变到新高度（不然会先滚上去再滚回来），外框再慢慢跟上
            .frame(height: fill ? nil : height)
            .frame(height: fill ? nil : (shown ?? height), alignment: .top)
            .frame(maxHeight: fill ? .infinity : nil)
            .onAppear { shown = height }
            .onChange(of: height) { _, h in withAnimation(.easeOut(duration: 0.2)) { shown = h } }
    }

    private var height: CGFloat {
        CGFloat(max(Lines.count(text, measure, width: width, limit: maxLines), minLines)) * lineHeight + 4
    }
}
