import Foundation
import SwiftUI

// 一张便签。text 的第一行是标题，后面每一行是一条小项：
//   "- [ ] 补上数字"  → 没勾的方框
//   "- [x] 列出本周"  → 勾上的方框
//   其他行            → 普通的一行字
struct Note: Identifiable, Codable, Equatable {
    var id = UUID()
    var seq: Int
    var text: String
    var color: Int = 0
    var done = false
    var created = Date()

    var title: String {
        text.components(separatedBy: "\n").first ?? ""
    }

    struct Item: Identifiable {
        let id: Int          // 这一行在 text 里是第几行（从 0 数）
        let text: String
        let checked: Bool?   // nil 表示这一行没有方框
    }

    var items: [Item] {
        var out: [Item] = []
        for (i, raw) in text.components(separatedBy: "\n").enumerated() where i > 0 {
            let t = raw.trimmingCharacters(in: .whitespaces)
            if t.isEmpty { continue }
            let low = t.lowercased()
            if t == "- [ ]" {
                out.append(Item(id: i, text: "", checked: false))
            } else if low == "- [x]" {
                out.append(Item(id: i, text: "", checked: true))
            } else if t.hasPrefix("- [ ] ") {
                out.append(Item(id: i, text: String(t.dropFirst(6)), checked: false))
            } else if low.hasPrefix("- [x] ") {
                out.append(Item(id: i, text: String(t.dropFirst(6)), checked: true))
            } else if t.hasPrefix("- ") || t.hasPrefix("· ") {
                out.append(Item(id: i, text: String(t.dropFirst(2)), checked: nil))
            } else {
                out.append(Item(id: i, text: t, checked: nil))
            }
        }
        return out
    }

    mutating func toggleItem(_ line: Int) {
        var lines = text.components(separatedBy: "\n")
        guard line < lines.count else { return }
        let l = lines[line]
        if let r = l.range(of: "- [ ] ") {
            lines[line] = l.replacingCharacters(in: r, with: "- [x] ")
        } else if let r = l.range(of: "- [x] ") ?? l.range(of: "- [X] ") {
            lines[line] = l.replacingCharacters(in: r, with: "- [ ] ")
        }
        text = lines.joined(separator: "\n")
    }
}

// 所有便签 + 哪一张是"当前事项"。存在 ~/Library/Application Support/SnowNote/notes.json
final class Store: ObservableObject {
    @Published var notes: [Note] = [] { didSet { scheduleSave() } }
    @Published var currentID: UUID? { didSet { scheduleSave() } }

    private let url: URL?
    private var pending: DispatchWorkItem?

    private struct Saved: Codable { var notes: [Note]; var currentID: UUID? }

    init(demo: Bool = false) {
        if demo {
            url = nil
            loadDemo()
            return
        }
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SnowNote", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        url = dir.appendingPathComponent("notes.json")
        if let data = try? Data(contentsOf: url!),
           let s = try? JSONDecoder().decode(Saved.self, from: data) {
            notes = s.notes
            currentID = s.currentID
        } else {
            let id = add(text: "点一下菜单栏的积雪，看看现在该做什么\n- [ ] 右键积雪图标，打开便签主页\n- [ ] 在主页点笔迹按钮，换一张当前事项", makeCurrent: true)
            _ = id
        }
    }

    private func loadDemo() {
        notes = [
            Note(seq: 7, text: "写完这周的周报\n- [x] 列出本周做了什么\n- [ ] 补上实验数字\n- [ ] 晚饭前发出去"),
            Note(seq: 6, text: "周五下午三点 组会\n- [ ] 准备三页图"),
            Note(seq: 5, text: "买牛奶、鸡蛋、一把新伞"),
            Note(seq: 4, text: "想读的书\n- 一本讲排版的\n- 一本讲概率的"),
            Note(seq: 3, text: "给家里打个电话", done: true),
        ]
        currentID = notes[0].id
    }

    private func scheduleSave() {
        guard let url else { return }
        pending?.cancel()
        let snapshot = Saved(notes: notes, currentID: currentID)
        let work = DispatchWorkItem {
            let enc = JSONEncoder()
            enc.outputFormatting = [.prettyPrinted]
            if let data = try? enc.encode(snapshot) { try? data.write(to: url, options: .atomic) }
        }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }

    var currentIndex: Int? { notes.firstIndex { $0.id == currentID } }
    var current: Note? { currentIndex.map { notes[$0] } }

    @discardableResult
    func add(text: String = "", makeCurrent: Bool = false) -> UUID {
        let seq = (notes.map(\.seq).max() ?? 0) + 1
        let n = Note(seq: seq, text: text)
        notes.insert(n, at: 0)
        if makeCurrent { currentID = n.id }
        return n.id
    }

    func delete(_ id: UUID) {
        notes.removeAll { $0.id == id }
        if currentID == id { currentID = nil }
    }

    func setCurrentText(_ s: String) {
        if let i = currentIndex {
            notes[i].text = s
        } else if !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            add(text: s, makeCurrent: true)
        }
    }

    func toggleDone(_ id: UUID) {
        if let i = notes.firstIndex(where: { $0.id == id }) { notes[i].done.toggle() }
    }

    func toggleItem(_ id: UUID, line: Int) {
        if let i = notes.firstIndex(where: { $0.id == id }) { notes[i].toggleItem(line) }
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
    static func mono(_ size: CGFloat) -> Font { .system(size: size, weight: .regular, design: .monospaced) }
}
