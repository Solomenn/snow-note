import AppKit
import SwiftUI

// 拖边调整大小：雪景玻璃和小便签都用这一套。
// 能拖的地方：左边、右边、下边，和下面两个角（最上面那一条是用来挪位置的，不调大小）。
struct ResizeEdge: Equatable {
    var left = false, right = false, bottom = false

    static let side: CGFloat = 8      // 边往里这么宽的一条算"边"
    static let corner: CGFloat = 16   // 角往里这么大的一块算"角"

    // p：鼠标在窗口里的位置；card：便签在窗口里的外框（都以窗口左下角为原点）。不在边上就返回 nil
    static func at(_ p: NSPoint, card: NSRect) -> ResizeEdge? {
        guard card.insetBy(dx: -4, dy: -4).contains(p) else { return nil }
        let l = p.x - card.minX, r = card.maxX - p.x, b = p.y - card.minY
        if b < corner && l < corner { return ResizeEdge(left: true, bottom: true) }
        if b < corner && r < corner { return ResizeEdge(right: true, bottom: true) }
        if l < side { return ResizeEdge(left: true) }
        if r < side { return ResizeEdge(right: true) }
        if b < side { return ResizeEdge(bottom: true) }
        return nil
    }
}

extension NSRect {
    // 便签的外框还抓得到（最上面那一条至少有 40 点宽露在某个屏幕里）：返回 nil，不用动。
    // 抓不到（例如原来在外接屏上，外接屏拔掉了）：返回挪进主屏幕以后的外框，大小不变
    func movedOnScreen() -> NSRect? {
        let bar = NSRect(x: minX, y: maxY - 30, width: width, height: 30)   // 最上面用来拖动的那一条
        let ok = NSScreen.screens.contains { s in
            let r = s.visibleFrame.intersection(bar)
            return r.width >= 40 && r.height >= 15
        }
        guard !ok, let v = NSScreen.main?.visibleFrame else { return nil }
        return NSRect(x: Swift.max(v.minX, Swift.min(minX, v.maxX - width)),
                      y: Swift.min(v.maxY - height, Swift.max(minY, v.minY)), width: width, height: height)
    }
}

extension NSWindow {
    // 按下鼠标那一刻，鼠标在屏幕上的位置（要在窗口还没挪之前取）。
    // 不能用 NSEvent.mouseLocation：那是"现在"的位置，电脑忙的时候鼠标已经走远了，前面那一段就丢了
    func screenPoint(_ e: NSEvent) -> NSPoint { convertPoint(toScreen: e.locationInWindow) }

    // 从按下鼠标开始跟到松开：每次移动把"从按下的地方算起，往右、往上走了多远"交给 move；最多每秒 60 次，松手时一定再给一次。
    // 走了不到 3 点就松手：只是点了一下，不是拖，一次都不调用 move，返回 false；拖了就返回 true
    func trackResize(from down: NSEvent, _ move: (CGFloat, CGFloat) -> Void) -> Bool {
        let start = screenPoint(down)
        var dragged = false
        var last = 0.0
        trackEvents(matching: [.leftMouseDragged, .leftMouseUp], timeout: NSEvent.foreverDuration, mode: .eventTracking) { ev, stop in
            guard let ev else { return }
            let up = ev.type == .leftMouseUp
            let now = ProcessInfo.processInfo.systemUptime
            if up || now - last > 1.0 / 60 {
                last = now
                let p = NSEvent.mouseLocation
                if abs(p.x - start.x) >= 3 || abs(p.y - start.y) >= 3 { dragged = true }
                if dragged { move(p.x - start.x, p.y - start.y) }
            }
            if up { stop.pointee = true }
        }
        return dragged
    }

    // 只在便签的边上点了一下：光标放到离鼠标最近的那块字里、离鼠标最近的位置
    func putCaret(at e: NSEvent) {
        func far(_ tv: NSTextView) -> CGFloat {
            let v: NSView = tv.enclosingScrollView ?? tv, r = v.convert(v.bounds, to: nil)
            return max(r.minY - e.locationInWindow.y, e.locationInWindow.y - r.maxY, 0)
        }
        guard let tv = contentView?.textViews.min(by: { far($0) < far($1) }), makeFirstResponder(tv) else { return }
        tv.setSelectedRange(NSRange(location: tv.characterIndexForInsertion(at: tv.convert(e.locationInWindow, from: nil)), length: 0))
    }
}

// 盖在便签边上的几条看不见的细条：鼠标移上去时，指针变成系统调整窗口大小的样子
struct ResizeCursors: View {
    var body: some View {
        ZStack {
            strip(.leading, w: ResizeEdge.side, h: nil)
            strip(.trailing, w: ResizeEdge.side, h: nil)
            strip(.bottom, w: nil, h: ResizeEdge.side)
            strip(.bottomLeading, w: ResizeEdge.corner, h: ResizeEdge.corner)
            strip(.bottomTrailing, w: ResizeEdge.corner, h: ResizeEdge.corner)
        }
    }

    private func strip(_ a: Alignment, w: CGFloat?, h: CGFloat?) -> some View {
        Color.clear
            .frame(width: w, height: h)
            .contentShape(Rectangle())
            .modifier(ResizeCursor(alignment: a))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: a)
    }
}

private struct ResizeCursor: ViewModifier {
    let alignment: Alignment

    func body(content: Content) -> some View {
        if #available(macOS 15.0, *) {
            content.pointerStyle(.frameResize(position: position))
        } else {
            content.onHover { h in
                if h { (alignment == .bottom ? NSCursor.resizeUpDown : NSCursor.resizeLeftRight).set() } else { NSCursor.arrow.set() }
            }
        }
    }

    @available(macOS 15.0, *)
    private var position: FrameResizePosition {
        switch alignment {
        case .leading: return .leading
        case .trailing: return .trailing
        case .bottomLeading: return .bottomLeading
        case .bottomTrailing: return .bottomTrailing
        default: return .bottom
        }
    }
}

// 便签最上面那一条能拖：鼠标移上去时，指针变成小手
struct GrabCursor: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 15.0, *) {
            content.pointerStyle(.grabIdle)
        } else {
            content.onHover { h in (h ? NSCursor.openHand : NSCursor.arrow).set() }
        }
    }
}

// 盖在文字框上、看不见的一层：给文字框的滚动条选颜色。
// dark：滚动条是深色（雪上用）；不是就用浅色
struct ThinScroller: NSViewRepresentable {
    let dark: Bool
    func makeNSView(context: Context) -> ThinScrollerView { ThinScrollerView(dark: dark) }
    func updateNSView(_ v: ThinScrollerView, context: Context) { v.apply() }
}

final class ThinScrollerView: NSView {
    private let dark: Bool
    private weak var scroll: NSScrollView?

    init(dark: Bool) {
        self.dark = dark
        super.init(frame: .zero)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func layout() { super.layout(); DispatchQueue.main.async { [weak self] in self?.apply() } }

    func apply() {
        if scroll?.window == nil { scroll = find() }
        let knob: NSScroller.KnobStyle = dark ? .dark : .light
        if let s = scroll, s.scrollerKnobStyle != knob { s.scrollerKnobStyle = knob }
    }

    // 正好在我下面的那个文字框
    private func find() -> NSScrollView? {
        guard let root = window?.contentView, bounds.width > 0 else { return nil }
        let mine = convert(bounds, to: nil)
        return root.textViews.compactMap(\.enclosingScrollView).first { s in
            let r = s.convert(s.bounds, to: nil)
            return mine.contains(NSPoint(x: r.midX, y: r.midY)) && abs(r.width - mine.width) < 30
        }
    }
}

extension NSView {
    // 我里面所有的文字框
    var textViews: [NSTextView] { subviews.flatMap { v in (v as? NSTextView).map { [$0] } ?? v.textViews } }
}

extension NSTextView {
    // 字比框多时，离开以后回到第一行，下次看到的是开头
    func scrollToFirstLine() { scroll(.zero) }

    // 鼠标（屏幕坐标 p）正指着的那个词；指着空白就返回 nil
    func word(at p: NSPoint) -> NSRange? {
        guard let w = window, !string.isEmpty else { return nil }
        let text = string as NSString
        let i = characterIndexForInsertion(at: convert(w.convertPoint(fromScreen: p), from: nil))
        for k in [i, i - 1] where k >= 0 && k < text.length {
            let one = text.rangeOfComposedCharacterSequence(at: k)
            guard firstRect(forCharacterRange: one, actualRange: nil).contains(p) else { continue }
            let r = selectionRange(forProposedRange: NSRange(location: k, length: 0), granularity: .selectByWord)
            let blank = text.substring(with: r).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            return blank ? nil : r
        }
        return nil
    }
}
