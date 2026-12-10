import AppKit

/// The colors picked for one mark: a fill that stands out, and a thin outline that parts it from the picture.
struct Style {
    var fill: NSColor
    var outline: NSColor
    var name: String

    static let fallback = Style(fill: NSColor(srgbRed: 1, green: 0.23, blue: 0.19, alpha: 1),
                                outline: NSColor(white: 0, alpha: 0.55), name: "red")
}

/// Marks live in image points (pixels ÷ the screen's scale), top-left origin.
struct ArrowMark {
    var from: CGPoint
    var to: CGPoint
    var width: CGFloat
    var style: Style
}

struct TextMark {
    var rect: CGRect // origin and wrap width; height is the text's
    var text: String
    var fontSize: CGFloat
    var style: Style
}

enum Mark {
    case arrow(ArrowMark)
    case text(TextMark)
}

/// Text size (S, M, L). Arrows size themselves from their length.
enum MarkSize: Int {
    case small, medium, large

    var fontSize: CGFloat { [16, 22, 32][rawValue] }

    static var saved: MarkSize {
        get { MarkSize(rawValue: UserDefaults.standard.object(forKey: "markSize") as? Int ?? 1) ?? .medium }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "markSize") }
    }
}

/// Draws marks into the current NSGraphicsContext, which must be flipped (y down) and in image points.
/// The editor and the final picture both use it, so what you see is what's copied.
enum Drawing {
    static func draw(_ mark: Mark) {
        switch mark {
        case .arrow(let a): drawArrow(a)
        case .text(let t): drawText(t)
        }
    }

    // MARK: arrows

    /// Short arrows are thin, long ones bolder: about 5 pt wide at 100 pt long, up to 12 pt.
    static func arrowWidth(length: CGFloat) -> CGFloat {
        min(12, max(3, 2.5 + length * 0.03))
    }

    static func arrowPath(_ a: ArrowMark) -> NSBezierPath? {
        let dx = a.to.x - a.from.x, dy = a.to.y - a.from.y
        let length = hypot(dx, dy)
        guard length >= 2 else { return nil }
        let ux = dx / length, uy = dy / length // along the arrow
        let nx = -uy, ny = ux // across it
        let w = a.width
        let headLength = min(max(w * 3.6, 12), length * 0.7)
        let headHalf = headLength * 0.5
        let shaftHalf = w * 0.5, tailHalf = w * 0.22
        let bx = a.to.x - ux * headLength, by = a.to.y - uy * headLength // where the head starts

        let path = NSBezierPath()
        path.move(to: NSPoint(x: a.from.x + nx * tailHalf, y: a.from.y + ny * tailHalf))
        path.line(to: NSPoint(x: bx + nx * shaftHalf, y: by + ny * shaftHalf))
        path.line(to: NSPoint(x: bx + nx * headHalf, y: by + ny * headHalf))
        path.line(to: a.to)
        path.line(to: NSPoint(x: bx - nx * headHalf, y: by - ny * headHalf))
        path.line(to: NSPoint(x: bx - nx * shaftHalf, y: by - ny * shaftHalf))
        path.line(to: NSPoint(x: a.from.x - nx * tailHalf, y: a.from.y - ny * tailHalf))
        path.close()
        path.lineJoinStyle = .round
        return path
    }

    static func drawArrow(_ a: ArrowMark) {
        guard let path = arrowPath(a) else { return }
        path.lineWidth = max(2, a.width * 0.45) // half of it shows outside the fill
        a.style.outline.setStroke()
        path.stroke()
        a.style.fill.setFill()
        path.fill()
    }

    // MARK: text

    static func font(_ size: CGFloat) -> NSFont { .systemFont(ofSize: size, weight: .bold) }

    static var paragraph: NSParagraphStyle {
        let p = NSMutableParagraphStyle()
        p.lineBreakMode = .byWordWrapping
        return p
    }

    static func lineHeight(_ size: CGFloat) -> CGFloat {
        ceil(NSLayoutManager().defaultLineHeight(for: font(size)))
    }

    static func textHeight(_ text: String, fontSize: CGFloat, width: CGFloat) -> CGFloat {
        let s = NSAttributedString(string: text.isEmpty ? " " : text,
                                   attributes: [.font: font(fontSize), .paragraphStyle: paragraph])
        let r = s.boundingRect(with: CGSize(width: width, height: .greatestFiniteMagnitude),
                               options: [.usesLineFragmentOrigin, .usesFontLeading])
        return max(ceil(r.height), lineHeight(fontSize))
    }

    static func drawText(_ t: TextMark) {
        let font = font(t.fontSize)
        let box = CGRect(x: t.rect.minX, y: t.rect.minY, width: t.rect.width, height: 100_000)
        // An outline first (a stroke, half of it outside each letter), then the letters on top.
        let outlineWidth = max(1.5, t.fontSize * 0.1)
        let outline: [NSAttributedString.Key: Any] = [
            .font: font, .paragraphStyle: paragraph, .foregroundColor: t.style.outline,
            .strokeColor: t.style.outline, .strokeWidth: outlineWidth / t.fontSize * 100,
        ]
        let fill: [NSAttributedString.Key: Any] = [.font: font, .paragraphStyle: paragraph, .foregroundColor: t.style.fill]
        NSAttributedString(string: t.text, attributes: outline)
            .draw(with: box, options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
        NSAttributedString(string: t.text, attributes: fill)
            .draw(with: box, options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
    }

    /// How text looks while it's being typed (a soft glow stands in for the outline).
    static func editingAttributes(fontSize: CGFloat, style: Style) -> [NSAttributedString.Key: Any] {
        let glow = NSShadow()
        glow.shadowColor = style.outline
        glow.shadowBlurRadius = 2
        glow.shadowOffset = .zero
        return [.font: font(fontSize), .foregroundColor: style.fill, .paragraphStyle: paragraph, .shadow: glow]
    }
}
