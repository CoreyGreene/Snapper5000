import AppKit

enum Output {
    /// The picture with its marks drawn in, at full resolution.
    static func render(_ base: CGImage, scale: CGFloat, marks: [Mark]) -> CGImage {
        guard !marks.isEmpty else { return base }
        let w = base.width, h = base.height
        let info = CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
        let space = base.colorSpace.flatMap { $0.model == .rgb ? $0 : nil } ?? srgb
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: info)
            ?? CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: srgb, bitmapInfo: info)
        else { return base }
        ctx.draw(base, in: CGRect(x: 0, y: 0, width: w, height: h))
        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: scale, y: -scale) // image points, y down
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        marks.forEach(Drawing.draw)
        NSGraphicsContext.restoreGraphicsState()
        return ctx.makeImage() ?? base
    }

    /// A bitmap that knows its size in points, so a Retina capture pastes at the size it was on screen.
    static func bitmap(_ image: CGImage, scale: CGFloat) -> NSBitmapImageRep {
        let rep = NSBitmapImageRep(cgImage: image)
        rep.size = NSSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)
        return rep
    }

    static func png(_ image: CGImage, scale: CGFloat) -> Data? {
        bitmap(image, scale: scale).representation(using: .png, properties: [:])
    }
}

@MainActor
enum Clipboard {
    private static var generation = 0
    static var enabled = true // off in the UI self-test, so it leaves your clipboard alone
    private(set) static var copies = 0

    /// Puts the picture on the clipboard (PNG and TIFF). Encoding runs off the main thread; if a newer copy
    /// starts meanwhile, this one is dropped. `done` runs once it's on the clipboard.
    static func copy(_ image: CGImage, scale: CGFloat, done: (() -> Void)? = nil) {
        copies += 1
        guard enabled else { return }
        generation += 1
        let mine = generation
        DispatchQueue.global(qos: .userInitiated).async {
            let rep = Output.bitmap(image, scale: scale)
            let png = rep.representation(using: .png, properties: [:])
            let tiff = rep.tiffRepresentation(using: .lzw, factor: 0)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard mine == generation, let png else { return }
                    let item = NSPasteboardItem()
                    item.setData(png, forType: .png)
                    if let tiff { item.setData(tiff, forType: .tiff) }
                    let board = NSPasteboard.general
                    board.clearContents()
                    board.writeObjects([item])
                    done?()
                }
            }
        }
    }
}
