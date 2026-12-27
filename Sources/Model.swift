import Foundation
import SwiftUI

// 一张便签：两块各自独立的自由文本。
// text 是写在雪上的字（主要写当前要做的事）；sky 是写在雪上方玻璃上的字。
struct Note: Identifiable, Codable, Equatable {
    var id = UUID()
    var seq: Int
    var text: String
    var sky: String = ""
    var color: Int = 0
    var done = false          // 旧版本留下的字段，现在不用；留着是为了能读旧的 notes.json
    var created = Date()
    var small = false         // 是不是小便签（用 + 开出来的、整块磨砂透明、没有雪）；false 就是雪景便签
    var floating = false      // 小便签现在是否开着：开着时以一块磨砂透明小窗浮在最上层
    var fx: Double? = nil     // 浮着的小窗左上角在屏幕上的位置（x, y）；还没放过就是 nil
    var fy: Double? = nil
    var fw: Double? = nil     // 小便签被拖成的宽、高；没拖过就是 nil（宽 240，高度跟着字数变）
    var fh: Double? = nil
    var binned: Date? = nil   // 什么时候删的；没删就是 nil
    var slot: Int? = nil      // 删的时候排在第几张，放回去时用
    var wasOnGlass: Bool? = nil    // 删的时候正显示在雪景玻璃上，放回去时用；没删就是 nil
    var wasFloating: Bool? = nil   // 删的时候小便签正开着，放回去时用；没删就是 nil
    var tucked: Bool?        // 小便签开了自动隐藏
    var pics: [String]?      // 小便签里的图片：文件名，先贴的在前；没有就是 nil

    // 两块字都是空的，也没有图片
    var isBlank: Bool { (pics ?? []).isEmpty && (text + sky).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var title: String {
        text.components(separatedBy: "\n").first ?? ""
    }
}

// 读 notes.json：旧版本存的便签没有 sky 这一项，读的时候当作空。
extension Note {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        seq = try c.decode(Int.self, forKey: .seq)
        text = try c.decodeIfPresent(String.self, forKey: .text) ?? ""
        sky = try c.decodeIfPresent(String.self, forKey: .sky) ?? ""
        color = try c.decodeIfPresent(Int.self, forKey: .color) ?? 0
        done = try c.decodeIfPresent(Bool.self, forKey: .done) ?? false
        created = try c.decodeIfPresent(Date.self, forKey: .created) ?? Date()
        floating = try c.decodeIfPresent(Bool.self, forKey: .floating) ?? false
        small = try c.decodeIfPresent(Bool.self, forKey: .small) ?? floating   // 旧数据里开着的，就当作小便签
        fx = try c.decodeIfPresent(Double.self, forKey: .fx)
        fy = try c.decodeIfPresent(Double.self, forKey: .fy)
        fw = try c.decodeIfPresent(Double.self, forKey: .fw)
        fh = try c.decodeIfPresent(Double.self, forKey: .fh)
        binned = try c.decodeIfPresent(Date.self, forKey: .binned)
        slot = try c.decodeIfPresent(Int.self, forKey: .slot)
        wasOnGlass = try c.decodeIfPresent(Bool.self, forKey: .wasOnGlass)
        tucked = try c.decodeIfPresent(Bool.self, forKey: .tucked)
        pics = try c.decodeIfPresent([String].self, forKey: .pics)
        wasFloating = try c.decodeIfPresent(Bool.self, forKey: .wasFloating)
    }
}

// 所有便签 + 哪一张是"当前便签"（落下来的玻璃上显示的那张）。存在 ~/Library/Application Support/SnowNote/notes.json
final class Store: ObservableObject {
    @Published var binOpen = false   // 主页正在看"最近删除"
    @Published var trash: [Note] = [] { didSet { scheduleSave(); if trash.isEmpty && binOpen { binOpen = false } } }   // 删掉的便签，新删的在前
    @Published var notes: [Note] = [] { didSet { scheduleSave(); traceChange(oldValue) } }
    // 测试用：设了 traceFile 时，每次有便签的字变了，就把变化和调用栈写进这个文件
    static var traceFile: String?
    static func trace(_ msg: String) {
        guard let f = traceFile else { return }
        let out = "## \(msg)\n" + Thread.callStackSymbols.dropFirst().prefix(8).map { "    " + $0 }.joined(separator: "\n") + "\n"
        let url = URL(fileURLWithPath: f)
        if let h = try? FileHandle(forWritingTo: url) { h.seekToEndOfFile(); h.write(out.data(using: .utf8)!); h.closeFile() }
        else { try? out.write(to: url, atomically: true, encoding: .utf8) }
    }
    private func traceChange(_ old: [Note]) {
        guard let f = Store.traceFile else { return }
        var out = ""
        for n in notes {
            let o = old.first { $0.id == n.id }
            if o?.text != n.text || o?.sky != n.sky {
                out += "No.\(n.seq) 「\(o?.text ?? "-")」→「\(n.text)」 sky「\(o?.sky ?? "-")」→「\(n.sky)」\n"
                out += Thread.callStackSymbols.prefix(14).map { "    " + $0 }.joined(separator: "\n") + "\n"
            }
        }
        guard !out.isEmpty else { return }
        let url = URL(fileURLWithPath: f)
        if let h = try? FileHandle(forWritingTo: url) { h.seekToEndOfFile(); h.write(out.data(using: .utf8)!); h.closeFile() }
        else { try? out.write(to: url, atomically: true, encoding: .utf8) }
    }
    @Published var currentID: UUID? { didSet { scheduleSave() } }

    private let url: URL?
    private var pending: DispatchWorkItem?

    private struct Saved: Codable { var notes: [Note]; var currentID: UUID?; var trash: [Note]? }

    init(demo: Bool = false) {
        if demo {
            url = nil
            loadDemo()
            return
        }
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SnowNote", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent("notes.json")
        url = file
        let (loaded, trouble) = Store.load(file)
        problem = trouble
        if let s = loaded {
            // 删掉超过 30 天的，不再留着
            trash = (s.trash ?? []).filter { Date().timeIntervalSince($0.binned ?? Date()) < 30 * 86400 }
            // 旧版本第一次打开时自动塞进去的那张说明便签：删掉
            notes = s.notes.filter { !$0.text.hasPrefix("点一下菜单栏的积雪，看看现在该做什么") }
            // 小便签只有一块字：旧版本里分成两块写的，合成一块（原来上面那块排在前面）
            for i in notes.indices where notes[i].small && !notes[i].sky.isEmpty {
                notes[i].text = notes[i].text.isEmpty ? notes[i].sky : notes[i].sky + "\n" + notes[i].text
                notes[i].sky = ""
            }
            currentID = notes.contains { $0.id == s.currentID } ? s.currentID : nil
        }
        if trouble == nil { Pics.clean(keeping: Set((notes + trash).flatMap { $0.pics ?? [] })) }
        if trouble != nil { saveNow() }   // 坏文件已经挪开，马上把备份里的便签存成新的 notes.json
    }

    // 便签文件读不出来时，要告诉用户的话；一切正常就是 nil
    private(set) var problem: (title: String, detail: String)?

    private static func backup(of file: URL) -> URL { file.deletingLastPathComponent().appendingPathComponent("notes.backup.json") }

    // 读便签文件 file（notes.json）。
    // 没有这个文件 → 第一次用，从空的开始
    // 读得出来 → 就用它，同时抄一份到 notes.backup.json
    // 读不出来 → 坏文件改个名字留着，不盖掉它；改用 notes.backup.json。备份也没有，就从空的开始
    private static func load(_ file: URL) -> (Saved?, (title: String, detail: String)?) {
        let fm = FileManager.default, spare = backup(of: file)
        guard fm.fileExists(atPath: file.path) else { return (nil, nil) }
        if let data = try? Data(contentsOf: file), let s = try? JSONDecoder().decode(Saved.self, from: data) {
            try? data.write(to: spare, options: .atomic)
            return (s, nil)
        }
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let name = "notes 坏了 \(f.string(from: Date())).json"
        try? fm.moveItem(at: file, to: file.deletingLastPathComponent().appendingPathComponent(name))
        let kept = "坏了的文件还留着，在“资源库/Application Support/SnowNote”里，名字是“\(name)”。"
        if let data = try? Data(contentsOf: spare), let s = try? JSONDecoder().decode(Saved.self, from: data) {
            f.dateFormat = "M月d日 HH:mm"
            let when = (try? fm.attributesOfItem(atPath: spare.path)[.modificationDate]) as? Date
            return (s, ("便签文件坏了，已经换成备份", "备份是\(when.map { f.string(from: $0) } ?? "之前")存的，那以后写的字可能不在里面。\n\n" + kept))
        }
        return (nil, ("便签文件坏了，读不出来", "也没有能用的备份，所以现在是空的。\n\n" + kept))
    }

    // 把便签写进 file。应用一直开着不关时，备份会越来越旧：离上次备份满 1 小时，就顺便也写一份备份
    private static func write(_ s: Saved, to file: URL) {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted]
        guard let data = try? enc.encode(s) else { return }
        try? data.write(to: file, options: .atomic)
        let spare = backup(of: file)
        let last = (try? FileManager.default.attributesOfItem(atPath: spare.path)[.modificationDate]) as? Date
        if last.map({ Date().timeIntervalSince($0) > 3600 }) ?? true { try? data.write(to: spare, options: .atomic) }
    }

    private func loadDemo() {
        notes = [
            Note(seq: 7, text: "写完这周的周报\n晚饭前发出去", sky: "实验数字在 results 文件夹\n图用上周那三张"),
            Note(seq: 6, text: "周五下午三点 组会\n带上电脑和转接头", small: true, floating: true),
            Note(seq: 5, text: "买牛奶、鸡蛋、一把新伞"),
            Note(seq: 4, text: "想读的书\n一本讲排版的，一本讲概率的"),
            Note(seq: 3, text: "给家里打个电话"),
        ]
        currentID = notes[0].id
    }

    private func scheduleSave() {
        guard let url else { return }
        pending?.cancel()
        let snapshot = Saved(notes: notes, currentID: currentID, trash: trash)
        let work = DispatchWorkItem { Store.write(snapshot, to: url) }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }

    // 马上存盘（退出前用）：不等 0.4 秒
    func saveNow() {
        guard let url else { return }
        pending?.cancel()
        Store.write(Saved(notes: notes, currentID: currentID, trash: trash), to: url)
    }

    var currentIndex: Int? { notes.firstIndex { $0.id == currentID } }
    var current: Note? { currentIndex.map { notes[$0] } }

    @discardableResult
    func add(text: String = "", makeCurrent: Bool = false) -> UUID {
        let seq = ((notes + trash).map(\.seq).max() ?? 0) + 1
        let n = Note(seq: seq, text: text)
        notes.insert(n, at: 0)
        if makeCurrent { currentID = n.id }
        return n.id
    }

    // 刚删掉的几张，最后删的在最后面：按 ⌘Z 时从最后一张开始放回去。接着打了别的字就清空，⌘Z 又变回撤销打字
    var undoDeletes: [UUID] = []

    // 刚贴进来、刚删掉的图片怎么变回去：马上按 ⌘Z 时用。接着按了别的键就清空，⌘Z 又变回撤销打字
    var undoPics: [() -> Void] = []

    // 往小便签里加图片，排在最下面
    func addPics(_ id: UUID, _ names: [String]) {
        setPics(id, (notes.first { $0.id == id }?.pics ?? []) + names)
    }

    func removePic(_ id: UUID, _ name: String) {
        setPics(id, (notes.first { $0.id == id }?.pics ?? []).filter { $0 != name })
    }

    // 高度被拖过的小便签：图片多了多高，便签就跟着高多少，免得图片看不见；图片少了就矮回来
    private func setPics(_ id: UUID, _ new: [String]) {
        guard let i = notes.firstIndex(where: { $0.id == id }) else { return }
        let old = (notes[i].pics, notes[i].fh)
        let w = CGFloat(notes[i].fw ?? 240) - 20
        var n = notes[i]
        n.pics = new.isEmpty ? nil : new
        if let h = n.fh {
            let grow = min(Pics.height(new, width: w), Pics.most) - min(Pics.height(old.0 ?? [], width: w), Pics.most)
            n.fh = min(max(h + Double(grow), 63), 900)
        }
        notes[i] = n
        undoDeletes = []
        undoPics.append { [weak self] in
            guard let self, let i = self.notes.firstIndex(where: { $0.id == id }) else { return }
            var n = self.notes[i]
            (n.pics, n.fh) = old
            self.notes[i] = n
        }
    }

    // 删一张：写了字的放进 trash（主页右键"最近删除"），能放回去；一个字都没有的直接没了
    func delete(_ id: UUID) {
        NotificationCenter.default.post(name: .snowFlush, object: nil)   // 刚打的、还没存的字先存好
        guard let i = notes.firstIndex(where: { $0.id == id }) else { return }
        var n = notes.remove(at: i)
        let onGlass = currentID == id
        if onGlass { currentID = nil }
        guard !n.isBlank else { return }
        n.binned = Date()
        n.slot = i
        n.wasOnGlass = onGlass
        n.wasFloating = n.floating
        n.floating = false
        trash.insert(n, at: 0)
        undoDeletes.append(id)
        undoPics = []
    }

    // 从垃圾桶放回主页原来的位置。删的时候开着的小便签，重新开出来；
    // 删的时候在雪景玻璃上的便签，雪景玻璃现在空着就回到玻璃上，玻璃上已经写了别的便签就只回主页
    func restore(_ id: UUID) {
        NotificationCenter.default.post(name: .snowFlush, object: nil)   // 玻璃上刚打的、还没存的字先存好，再看玻璃是不是空着
        undoDeletes.removeAll { $0 == id }
        guard let i = trash.firstIndex(where: { $0.id == id }) else { return }
        var n = trash.remove(at: i)
        let at = min(max(n.slot ?? 0, 0), notes.count)
        n.binned = nil
        n.slot = nil
        let toGlass = n.wasOnGlass == true && (current?.isBlank ?? true)
        n.floating = n.wasFloating == true
        n.wasOnGlass = nil
        n.wasFloating = nil
        notes.insert(n, at: at)
        if toGlass { currentID = n.id }
    }

    // 主页上一段便签的显示顺序：雪景玻璃上那张排主便签的第一张；开着的小便签排在小便签的前面
    func goesFirst(_ n: Note) -> Bool { n.small ? n.floating : n.id == currentID }
    func shown(small: Bool) -> [Note] {
        let a = notes.filter { $0.small == small && !(small && $0.isBlank) }
        return a.filter(goesFirst) + a.filter { !goesFirst($0) }
    }

    // 主页拖动排序：把 d 挪到 t 现在的位置。
    // t 是固定排在前面的（例如雪景玻璃上那张）而 d 不是：d 排到紧跟在它们后面的那一位
    func reorder(_ d: UUID, over t: UUID) {
        guard let a = notes.first(where: { $0.id == d }), let b = notes.first(where: { $0.id == t }), a.small == b.small else { return }
        let first = goesFirst(a)
        var peers = shown(small: a.small).filter { goesFirst($0) == first }.map(\.id)
        let slots = notes.indices.filter { peers.contains(notes[$0].id) }   // 这几张在 notes 里占的位置，排好以后还放回这些位置
        guard let from = peers.firstIndex(of: d) else { return }
        let to = peers.firstIndex(of: t) ?? (first ? peers.count - 1 : 0)
        guard from != to else { return }
        peers.remove(at: from)
        peers.insert(d, at: to)
        let sorted = peers.compactMap { id in notes.first { $0.id == id } }
        var all = notes
        for (i, n) in zip(slots, sorted) { all[i] = n }
        notes = all
    }

    // 从垃圾桶里彻底删掉
    func erase(_ id: UUID) {
        undoDeletes.removeAll { $0 == id }
        trash.removeAll { $0.id == id }
    }

    // 改菜单栏玻璃上那张便签：snow 是雪上的字，sky 是玻璃上的字；传 nil 的那块不动。
    // 还没有这张便签、又写了字时，新建一张并挂到菜单栏。
    func setCurrent(snow: String? = nil, sky: String? = nil) {
        if let i = currentIndex {
            if let snow { notes[i].text = snow }
            if let sky { notes[i].sky = sky }
        } else if !((snow ?? "") + (sky ?? "")).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let id = add(text: snow ?? "", makeCurrent: true)
            if let sky, let i = notes.firstIndex(where: { $0.id == id }) { notes[i].sky = sky }
        }
    }

    // 要把光标放进去的那张便签（光标放进去以后就清掉）
    @Published var pendingFocus: UUID?

    // 新建一张空白小便签，直接开在最前面（不挂到菜单栏）
    func newFloatingNote() {
        let id = add()
        if let i = notes.firstIndex(where: { $0.id == id }) {
            notes[i].small = true
            notes[i].floating = true
        }
        pendingFocus = id
    }

    // 收回一张小便签：写了字的留在主页里；一个字都没写的空白便签直接删掉
    func retractSmall(_ id: UUID) {
        NotificationCenter.default.post(name: .snowFlush, object: nil)
        guard let n = notes.first(where: { $0.id == id }) else { return }
        if n.isBlank { delete(id) } else { setFloating(id, false) }
    }

    // 主页右键"新建主便签"。主页上有没有空白的主便签？
    // 有 → 光标直接放进那张空白的，不再多建一张
    // 没有 → 新建一张，光标放进它的雪上
    func newSnowNote() {
        NotificationCenter.default.post(name: .snowFlush, object: nil)   // 刚打的、还没存的字先存好，再看哪张是空白的
        binOpen = false
        pendingFocus = shown(small: false).first(where: \.isBlank)?.id ?? add()
    }

    // 开在最前面 / 收回
    func setFloating(_ id: UUID, _ on: Bool) {
        if let i = notes.firstIndex(where: { $0.id == id }), notes[i].floating != on { notes[i].floating = on }
    }

    // 小便签的自动隐藏：开、关
    func setTucked(_ id: UUID, _ on: Bool) {
        if let i = notes.firstIndex(where: { $0.id == id }) { notes[i].tucked = on ? true : nil }
    }

    // 记下浮着的小窗左上角的位置
    func setFloatPosition(_ id: UUID, x: Double, y: Double) {
        if let i = notes.firstIndex(where: { $0.id == id }), notes[i].fx != x || notes[i].fy != y {
            notes[i].fx = x
            notes[i].fy = y
        }
    }

    // 记下小便签被拖成的大小和左上角的位置
    func setFloatFrame(_ id: UUID, w: Double?, h: Double?, x: Double, y: Double) {
        guard let i = notes.firstIndex(where: { $0.id == id }) else { return }
        var n = notes[i]
        n.fw = w; n.fh = h; n.fx = x; n.fy = y
        if n != notes[i] { notes[i] = n }
    }

    // 直接改一张便签的字；传 nil 的那块不动
    func write(_ id: UUID, text: String? = nil, sky: String? = nil) {
        guard let i = notes.firstIndex(where: { $0.id == id }) else { return }
        if let text, notes[i].text != text { notes[i].text = text }
        if let sky, notes[i].sky != sky { notes[i].sky = sky }
    }

    func binding(_ id: UUID) -> Binding<Note> {
        Binding(
            get: { self.notes.first { $0.id == id } ?? Note(seq: 0, text: "") },
            set: { v in
                if let i = self.notes.firstIndex(where: { $0.id == id }) { self.notes[i] = v }
            })
    }
}

// 颜色全部取自桌面：炭灰绿的树林、苔灰的虚影、带一点暖的雪白。
enum Palette {
    static let deep = Color(hex: 0x252925)
    static let moss = Color(hex: 0x5D685D)
    static let snowTop = Color(hex: 0xEDECE7)
    static let snowBottom = Color(hex: 0xC9CAC4)
    static let snowDim = Color(hex: 0xB4B6AF)   // 按进雪里的字（凹槽底部）的颜色，只比雪面暗一点
    static let snowInk = Color(hex: 0x6E726B)   // 正在雪上改字时的颜色
}

extension Color {
    init(hex: UInt32, alpha: Double = 1) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255,
                  opacity: alpha)
    }
}

enum Fonts {
    static func round(_ size: CGFloat, _ w: Font.Weight = .semibold) -> Font { .system(size: size, weight: w, design: .rounded) }
    // 和 round 一样的字体，给量行数用
    static func nsRound(_ size: CGFloat, _ w: NSFont.Weight) -> NSFont {
        let f = NSFont.systemFont(ofSize: size, weight: w)
        return f.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: size) } ?? f
    }
    static func mono(_ size: CGFloat) -> Font { .system(size: size, weight: .regular, design: .monospaced) }
}

extension Notification.Name {
    // 退出前发出：每个正在打字的地方立刻把还没写回的字写回便签
    static let snowFlush = Notification.Name("SnowNoteFlush")
}
