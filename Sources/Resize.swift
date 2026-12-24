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

    // 从按下鼠标开始跟到松开：每次移动把"从按下的地方算起，往右、往上走了多远"交给 move；最多每秒 60 次，松手时一定再给一次
    func trackResize(from down: NSEvent, _ move: (CGFloat, CGFloat) -> Void) {
        let start = screenPoint(down)
        var last = 0.0
        trackEvents(matching: [.leftMouseDragged, .leftMouseUp], timeout: NSEvent.foreverDuration, mode: .eventTracking) { ev, stop in
            guard let ev else { return }
            let up = ev.type == .leftMouseUp
            let now = ProcessInfo.processInfo.systemUptime
            if up || now - last > 1.0 / 60 {
                last = now
                let p = NSEvent.mouseLocation
                move(p.x - start.x, p.y - start.y)
            }
            if up { stop.pointee = true }
        }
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
