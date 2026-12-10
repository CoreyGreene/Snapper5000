import AppKit

struct Lab {
    var l: Double, a: Double, b: Double

    init(l: Double, a: Double, b: Double) { self.l = l; self.a = a; self.b = b }

    /// From sRGB components 0…1.
    init(r: Double, g: Double, b: Double) {
        func linear(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        let R = linear(r), G = linear(g), B = linear(b)
        let x = (0.4124 * R + 0.3576 * G + 0.1805 * B) / 0.95047
        let y = 0.2126 * R + 0.7152 * G + 0.0722 * B
        let z = (0.0193 * R + 0.1192 * G + 0.9505 * B) / 1.08883
        func f(_ t: Double) -> Double { t > 0.008856 ? cbrt(t) : 7.787 * t + 16.0 / 116 }
        let fx = f(x), fy = f(y), fz = f(z)
        self.init(l: 116 * fy - 16, a: 500 * (fx - fy), b: 200 * (fy - fz))
    }

    /// How far apart two colors look; lightness counts double, since that's what makes a line readable.
    func distance(to o: Lab) -> Double {
        let dl = (l - o.l) * 2, da = a - o.a, db = b - o.b
        return (dl * dl + da * da + db * db).squareRoot()
    }
}

/// The captured picture's pixels, for looking at what's under a mark.
final class PixelSampler {
    let width: Int, height: Int
    let scale: CGFloat
    private var pixels: [UInt8]

    init(image: CGImage, scale: CGFloat) {
        width = image.width
        height = image.height
        self.scale = scale
        pixels = [UInt8](repeating: 0, count: width * height * 4)
        let w = width, h = height
        pixels.withUnsafeMutableBytes { buffer in
            guard let ctx = CGContext(data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return }
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
    }

    /// The color at a point (image points, top-left origin), or nil off the picture.
    func lab(at p: CGPoint) -> Lab? {
        let x = Int(p.x * scale), y = Int(p.y * scale)
        guard x >= 0, y >= 0, x < width, y < height else { return nil }
        let i = (y * width + x) * 4
        return Lab(r: Double(pixels[i]) / 255, g: Double(pixels[i + 1]) / 255, b: Double(pixels[i + 2]) / 255)
    }
}

/// Picks a mark color that stands out from what's under it.
enum Contrast {
    private struct Candidate {
        let name: String
        let color: NSColor
        let lab: Lab
        let bonus: Double // a small lean towards the classic colors when it's close

        init(_ name: String, _ r: Double, _ g: Double, _ b: Double, bonus: Double = 0) {
            self.name = name
            color = NSColor(srgbRed: r, green: g, blue: b, alpha: 1)
            lab = Lab(r: r, g: g, b: b)
            self.bonus = bonus
        }
    }

    private static let candidates = [
        Candidate("red", 1.00, 0.23, 0.19, bonus: 10),
        Candidate("yellow", 1.00, 0.84, 0.04, bonus: 3),
        Candidate("cyan", 0.00, 0.87, 1.00),
        Candidate("magenta", 1.00, 0.18, 0.85),
        Candidate("green", 0.20, 0.86, 0.35),
        Candidate("blue", 0.04, 0.50, 1.00),
    ]

    static func pick(_ samples: [Lab]) -> Style {
        guard !samples.isEmpty else { return .fallback }
        var best = candidates[0], bestScore = -Double.infinity
        for c in candidates {
            let d = samples.map { c.lab.distance(to: $0) }.sorted()
            let weakest = d[d.count / 5] // the worst-off fifth matters most: that's where an arrow gets lost
            let mean = d.reduce(0, +) / Double(d.count)
            let score = 0.6 * weakest + 0.4 * mean + c.bonus
            if score > bestScore { best = c; bestScore = score }
        }
        let meanL = samples.reduce(0) { $0 + $1.l } / Double(samples.count)
        let outline = meanL > 50 ? NSColor(white: 0, alpha: 0.4) : NSColor(white: 1, alpha: 0.85)
        return Style(fill: best.color, outline: outline, name: best.name)
    }

    /// What's under and right around an arrow.
    static func forArrow(_ a: ArrowMark, in sampler: PixelSampler) -> Style {
        let dx = a.to.x - a.from.x, dy = a.to.y - a.from.y
        let length = hypot(dx, dy)
        guard length > 0 else { return pick([]) }
        let ux = dx / length, uy = dy / length, nx = -uy, ny = ux
        let step = max(1.5, length / 150)
        var samples: [Lab] = []
        var t: CGFloat = 0
        while t <= length {
            for k in [-2.0, -1.0, 0.0, 1.0, 2.0] as [CGFloat] {
                let off = k * a.width
                let p = CGPoint(x: a.from.x + ux * t + nx * off, y: a.from.y + uy * t + ny * off)
                if let c = sampler.lab(at: p) { samples.append(c) }
            }
            t += step
        }
        return pick(samples)
    }

    /// What's under a box of text.
    static func forRect(_ r: CGRect, in sampler: PixelSampler) -> Style {
        var samples: [Lab] = []
        let cols = 24, rows = 10
        for i in 0...cols {
            for j in 0...rows {
                let p = CGPoint(x: r.minX + r.width * CGFloat(i) / CGFloat(cols),
                                y: r.minY + r.height * CGFloat(j) / CGFloat(rows))
                if let c = sampler.lab(at: p) { samples.append(c) }
            }
        }
        return pick(samples)
    }
}
