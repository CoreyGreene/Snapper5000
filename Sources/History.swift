import AppKit
import ImageIO

/// One capture as it's kept on disk: which files, when, its size, and its marks (so they stay editable).
struct SavedCapture: Codable {
    var id: String
    var taken: Date
    var scale: Double
    var width: Int // pixels
    var height: Int
    var marks: [SavedMark]
}

/// A mark in a form JSON can hold. Colors are sRGB components.
struct SavedMark: Codable {
    var kind: String // "arrow" or "text"
    var from: CGPoint?
    var to: CGPoint?
    var width: Double?
    var rect: CGRect?
    var text: String?
    var fontSize: Double?
    var fill: [Double]
    var outline: [Double]
    var styleName: String

    init(_ mark: Mark) {
        let style: Style
        switch mark {
        case .arrow(let a):
            kind = "arrow"; from = a.from; to = a.to; width = a.width; style = a.style
        case .text(let t):
            kind = "text"; rect = t.rect; text = t.text; fontSize = t.fontSize; style = t.style
        }
        fill = Self.components(style.fill)
        outline = Self.components(style.outline)
        styleName = style.name
    }

    var mark: Mark? {
        let style = Style(fill: Self.color(fill), outline: Self.color(outline), name: styleName)
        switch kind {
        case "arrow":
            guard let from, let to, let width else { return nil }
            return .arrow(ArrowMark(from: from, to: to, width: width, style: style))
        case "text":
            guard let rect, let text, let fontSize else { return nil }
            return .text(TextMark(rect: rect, text: text, fontSize: fontSize, style: style))
        default:
            return nil
        }
    }

    private static func components(_ c: NSColor) -> [Double] {
        let s = c.usingColorSpace(.sRGB) ?? c
        return [s.redComponent, s.greenComponent, s.blueComponent, s.alphaComponent].map(Double.init)
    }

    private static func color(_ v: [Double]) -> NSColor {
        guard v.count == 4 else { return Style.fallback.fill }
        return NSColor(srgbRed: v[0], green: v[1], blue: v[2], alpha: v[3])
    }
}

/// Keeps the capture history on disk, so it survives quitting and restarting the Mac.
/// In its folder: `index.json` (the list, newest first, with each capture's marks), and for each capture
/// `<id>.png` (the picture as captured, no marks) and `<id>-thumb.png` (the strip thumbnail, marks included).
/// Files are written in order on one background queue, so the index never names a picture that isn't written yet.
final class HistoryStore: @unchecked Sendable {
    let folder: URL
    private let queue = DispatchQueue(label: "Snapper5000.history", qos: .utility)

    /// ~/Library/Application Support/Snapper5000/History
    static var standard: HistoryStore {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return HistoryStore(folder: support.appendingPathComponent("Snapper5000/History", isDirectory: true))
    }

    init(folder: URL) {
        self.folder = folder
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    private var indexURL: URL { folder.appendingPathComponent("index.json") }
    func imageURL(_ id: String) -> URL { folder.appendingPathComponent("\(id).png") }
    func thumbURL(_ id: String) -> URL { folder.appendingPathComponent("\(id)-thumb.png") }

    /// The saved list, newest first; entries whose picture is missing are left out.
    func load() -> [SavedCapture] {
        guard let data = try? Data(contentsOf: indexURL) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let list = (try? decoder.decode([SavedCapture].self, from: data)) ?? []
        return list.filter { FileManager.default.fileExists(atPath: imageURL($0.id).path) }
    }

    /// The picture, read from disk only when it's drawn (not kept decoded in memory).
    func image(_ id: String) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(imageURL(id) as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCache: false] as CFDictionary)
    }

    func thumbnail(_ id: String) -> NSImage? {
        guard let rep = NSImageRep(contentsOf: thumbURL(id)) else { return nil }
        let image = NSImage(size: NSSize(width: rep.pixelsWide / 2, height: rep.pixelsHigh / 2)) // made at 2×
        image.addRepresentation(rep)
        return image
    }

    func writeImage(_ image: CGImage, scale: CGFloat, id: String) {
        let url = imageURL(id)
        queue.async { try? Output.png(image, scale: scale)?.write(to: url, options: .atomic) }
    }

    func writeThumb(_ image: CGImage, id: String) {
        let url = thumbURL(id)
        queue.async { try? Output.png(image, scale: 2)?.write(to: url, options: .atomic) }
    }

    func writeIndex(_ list: [SavedCapture]) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(list) else { return }
        let url = indexURL
        queue.async { try? data.write(to: url, options: .atomic) }
    }

    func remove(_ id: String) {
        let urls = [imageURL(id), thumbURL(id)]
        queue.async { for u in urls { try? FileManager.default.removeItem(at: u) } }
    }

    /// Waits for every pending write (on quit).
    func flush() { queue.sync {} }
}
