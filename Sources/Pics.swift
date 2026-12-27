import AppKit
import SwiftUI
import ImageIO
import UniformTypeIdentifiers

// 小便签里的图片。图片文件存在 ~/Library/Application Support/SnowNote/pics/ 里，便签只记文件名（Note.pics）。
// 图片排在字的下面，先贴的在上。
enum Pics {
    static let dir: URL = {
        let d = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SnowNote/pics", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()
    static let gap: CGFloat = 6      // 两张图片之间、字和图片之间隔多远
    static let most: CGFloat = 420   // 开着的小便签里，图片一共最多显示这么高，再多就在里面滚动

    private final class Shown { let image: NSImage; let size: NSSize; init(_ i: NSImage, _ s: NSSize) { image = i; size = s } }
    private static let cache = NSCache<NSString, Shown>()

    // 读一张图片，缩到最多 1800 像素给屏幕上看；size 是它原来在屏幕上该有多大。原图不动，拷贝出去的是原图
    private static func load(_ name: String) -> Shown? {
        if let s = cache.object(forKey: name as NSString) { return s }
        let url = dir.appendingPathComponent(name)
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,   // 手机拍的照片按正的方向显示
                kCGImageSourceThumbnailMaxPixelSize: 1800,
              ] as CFDictionary), cg.width > 0, cg.height > 0 else { return nil }
        let long = max(NSImage(contentsOf: url)?.size.width ?? 0, NSImage(contentsOf: url)?.size.height ?? 0)
        let k = (long > 0 ? long : CGFloat(max(cg.width, cg.height))) / CGFloat(max(cg.width, cg.height))
        let size = NSSize(width: CGFloat(cg.width) * k, height: CGFloat(cg.height) * k)
        let s = Shown(NSImage(cgImage: cg, size: size), size)
        cache.setObject(s, forKey: name as NSString)
        return s
    }

    static func image(_ name: String) -> NSImage? { load(name)?.image }

    // 在 width 这么宽的地方显示多大：放得下就按原来的大小，放不下就等比例缩小
    static func size(_ name: String, width: CGFloat) -> NSSize {
        guard let s = load(name)?.size else { return NSSize(width: width, height: 40) }
        let w = max(1, min(s.width, width))
        return NSSize(width: w, height: (w * s.height / s.width).rounded())
    }

    // 几张图片一共占多高（带上面的间隔）
    static func height(_ names: [String], width: CGFloat) -> CGFloat {
        names.reduce(0) { $0 + size($1, width: width).height + gap }
    }

    // 剪贴板里是不是图片？
    // 在访达里拷贝的图片文件 → 是，用那些文件，可以一次好几张
    // 有图片、没有文字（截图、网页里"拷贝图像"）→ 是
    // 有图片也有文字（从表格、文档里拷贝的字，会顺带一张图）→ 不是，照常粘贴文字；文字只是一个网址时才算图片
    static var onClipboard: Bool {
        let pb = NSPasteboard.general
        if !files(pb).isEmpty { return true }
        if pb.types?.contains(.fileURL) == true { return false }   // 别的文件：剪贴板里那张图只是文件图标
        guard pb.availableType(from: raw.map(\.0)) != nil else { return false }
        let s = (pb.string(forType: .string) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return s.isEmpty || (!s.contains(where: \.isWhitespace) && s.contains("://"))
    }

    private static let raw: [(NSPasteboard.PasteboardType, String)] = [
        (.png, "png"), (.init("public.jpeg"), "jpg"), (.init("public.heic"), "heic"), (.init("com.compuserve.gif"), "gif"), (.tiff, "tiff"),
    ]

    private static func files(_ pb: NSPasteboard) -> [URL] {
        pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true, .urlReadingContentsConformToTypes: [UTType.image.identifier]]) as? [URL] ?? []
    }

    // 把剪贴板里的图片存成文件，返回文件名
    static func saveClipboard() -> [String] {
        let pb = NSPasteboard.general
        let from = files(pb)
        if !from.isEmpty {
            return from.compactMap { u in (try? Data(contentsOf: u)).flatMap { save($0, u.pathExtension.lowercased()) } }
        }
        for (type, ext) in raw {
            guard var data = pb.data(forType: type) else { continue }
            var e = ext
            if type == .tiff, let png = png(data) { data = png; e = "png" }   // tiff 很占地方，换成一样清楚的 png
            if let n = save(data, e) { return [n] }
        }
        return []
    }

    private static func png(_ data: Data) -> Data? { NSBitmapImageRep(data: data)?.representation(using: .png, properties: [:]) }

    private static func save(_ data: Data, _ ext: String) -> String? {
        let name = UUID().uuidString + "." + (ext.isEmpty ? "png" : ext)
        let url = dir.appendingPathComponent(name)
        guard (try? data.write(to: url, options: .atomic)) != nil else { return nil }
        if load(name) == nil { try? FileManager.default.removeItem(at: url); return nil }   // 不是能看的图片：不留
        return name
    }

    // 右键"拷贝图片"：原图放进剪贴板，别的应用里能直接粘贴
    static func copy(_ name: String) {
        guard let data = try? Data(contentsOf: dir.appendingPathComponent(name)), let img = NSImage(data: data) else { return }
        let item = NSPasteboardItem()
        if let p = name.hasSuffix(".png") ? data : png(img.tiffRepresentation ?? Data()) { item.setData(p, forType: .png) }
        if let t = img.tiffRepresentation { item.setData(t, forType: .tiff) }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([item])
    }

    // 打开应用时：没有便签再用、又放了 30 天以上的图片文件删掉
    static func clean(keeping used: Set<String>) {
        let all = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        for u in all where !used.contains(u.lastPathComponent) {
            let d = (try? u.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? Date()
            if Date().timeIntervalSince(d) > 30 * 86400 { try? FileManager.default.removeItem(at: u) }
        }
    }
}

// 一张张往下排的图片。spot：报位置时用的名字，右键时按它判断点的是哪一张
struct PicStack: View {
    let names: [String]
    let width: CGFloat
    let spot: String
    var body: some View {
        VStack(alignment: .leading, spacing: Pics.gap) {
            ForEach(names, id: \.self) { n in
                let s = Pics.size(n, width: width)
                Group {
                    if let i = Pics.image(n) { Image(nsImage: i).resizable().interpolation(.high) } else { Color.white.opacity(0.08) }
                }
                .frame(width: s.width, height: s.height)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .spot("\(spot)\(n)")
            }
        }
        .frame(width: max(1, width), alignment: .topLeading)
    }
}

extension AppDelegate {
    // 键盘在哪张小便签里。在雪景玻璃、主便签里 → 没有，图片只能放进小便签
    func smallNoteWithKeys(_ w: NSWindow?) -> UUID? {
        guard let w else { return nil }
        if let f = floats?.windows.values.first(where: { $0.panel === w }) { return f.id }
        guard w === mainWindow, !store.binOpen, let tv = w.firstResponder as? NSTextView else { return nil }
        let v: NSView = tv.enclosingScrollView ?? tv
        let r = v.convert(v.bounds, to: nil), p = CGPoint(x: r.midX, y: w.frame.height - r.midY)
        return store.notes.first { n in n.small && Spots.rects["smalltext.\(n.id)"]?.contains(p) == true }?.id
    }

    // 粘贴图片。剪贴板里不是图片、或键盘不在小便签里 → 返回 false，照常粘贴文字
    func pastePicture(in w: NSWindow?) -> Bool {
        guard Pics.onClipboard, let id = smallNoteWithKeys(w) else { return false }
        let names = Pics.saveClipboard()
        guard !names.isEmpty else { return false }
        floats?.windows[id]?.lastKey = Date()
        store.addPics(id, names)
        return true
    }

    // 窗口 w 里、鼠标下面是哪张小便签的哪张图片
    func picture(in w: NSWindow, at p: NSPoint) -> (note: UUID, name: String)? {
        let here = CGPoint(x: p.x, y: w.frame.height - p.y)
        let float = floats?.windows.values.first { $0.panel === w }
        for n in store.notes where n.small && (float == nil ? w === mainWindow && !store.binOpen : float!.id == n.id) {
            let spot = float == nil ? "tilepic.\(n.id)." : "floatpic.\(n.id)."
            if float != nil, Spots.rects["floatpics.\(n.id)"]?.contains(here) != true { continue }   // 滚到外面看不见的不算
            if let name = n.pics?.first(where: { Spots.rects[spot + $0]?.contains(here) == true }) { return (n.id, name) }
        }
        return nil
    }
}
