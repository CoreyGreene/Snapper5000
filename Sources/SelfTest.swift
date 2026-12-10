import AppKit

/// `Snapper5000 --selftest out.png`: checks the arrow colors over a light, a dark and a red background,
/// and draws a sample with arrows and text (open out.png to look at it). Needs no screen access.
@MainActor
enum SelfTest {
    static func run(writingTo path: String) -> Bool {
        let scale: CGFloat = 2
        let w = 900, h = 300 // pixels: three 150 × 150 pt panels
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
        let panels: [(String, CGColor)] = [
            ("white page", CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)),
            ("dark mode", CGColor(srgbRed: 0.12, green: 0.12, blue: 0.13, alpha: 1)),
            ("red button", CGColor(srgbRed: 0.95, green: 0.22, blue: 0.2, alpha: 1)),
        ]
        for (i, panel) in panels.enumerated() {
            ctx.setFillColor(panel.1)
            ctx.fill(CGRect(x: i * 300, y: 0, width: 300, height: h))
        }
        guard let image = ctx.makeImage() else { return false }
        let sampler = PixelSampler(image: image, scale: scale)

        var marks: [Mark] = []
        var picked: [String] = []
        for i in 0..<3 {
            let x = CGFloat(i) * 150
            var a = ArrowMark(from: CGPoint(x: x + 20, y: 125), to: CGPoint(x: x + 125, y: 30), width: 6, style: .fallback)
            a.style = Contrast.forArrow(a, in: sampler)
            picked.append(a.style.name)
            print("arrow over \(panels[i].0): \(a.style.name)")
            marks.append(.arrow(a))
        }
        let rect = CGRect(x: 160, y: 80, width: 120, height: Drawing.textHeight("Look here", fontSize: 22, width: 120))
        let text = TextMark(rect: rect, text: "Look here", fontSize: 22, style: Contrast.forRect(rect, in: sampler))
        print("text over dark mode: \(text.style.name)")
        marks.append(.text(text))

        let result = Output.render(image, scale: scale, marks: marks)
        guard let png = Output.png(result, scale: scale) else { return false }
        do { try png.write(to: URL(fileURLWithPath: path)) } catch { print(error); return false }
        print("wrote \(path)")

        let ok = picked[0] == "red" && picked[1] != "red" && picked[1] != "blue" && picked[2] != "red"
            && text.style.name != "red" && text.style.name != "blue"
            && result.width == w && result.height == h
        print(ok ? "PASS" : "FAIL")
        return ok
    }

    /// `Snapper5000 --uitest prefix`: opens the editor on a made-up capture, drags an arrow and types into a
    /// text box with synthetic events, and saves snapshots of the window (prefix-1.png, prefix-2.png).
    static func runEditor(writingTo prefix: String) -> Bool {
        Clipboard.enabled = false
        let w = 1000, h = 560
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
        ctx.setFillColor(CGColor(srgbRed: 0.97, green: 0.97, blue: 0.98, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.setFillColor(CGColor(srgbRed: 0.12, green: 0.12, blue: 0.14, alpha: 1))
        ctx.fill(CGRect(x: 500, y: 0, width: 500, height: h))
        guard let image = ctx.makeImage() else { return false }

        let editor = EditorController(image: image, scale: 2, near: nil, screen: nil)
        let window = editor.window, canvas = editor.canvas
        window.orderFrontRegardless()
        func event(_ type: NSEvent.EventType, _ p: CGPoint, clicks: Int = 1) -> NSEvent {
            // p is in picture points; turn it into window coordinates
            let r = canvas.imageRect
            let inView = CGPoint(x: r.minX + p.x * r.width / canvas.size.width, y: r.minY + p.y * r.height / canvas.size.height)
            return NSEvent.mouseEvent(with: type, location: canvas.convert(inView, to: nil), modifierFlags: [], timestamp: 0,
                                      windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                                      clickCount: clicks, pressure: 1)!
        }
        var ok = true
        func check(_ what: String, _ pass: Bool) { print("\(pass ? "ok  " : "FAIL") \(what)"); ok = ok && pass }

        check("copied when the editor opened", Clipboard.copies == 1)

        // An arrow on the light half, and one on the dark half.
        canvas.mouseDown(with: event(.leftMouseDown, CGPoint(x: 60, y: 220)))
        canvas.mouseDragged(with: event(.leftMouseDragged, CGPoint(x: 120, y: 160)))
        canvas.mouseDragged(with: event(.leftMouseDragged, CGPoint(x: 200, y: 90)))
        canvas.mouseUp(with: event(.leftMouseUp, CGPoint(x: 200, y: 90)))
        canvas.mouseDown(with: event(.leftMouseDown, CGPoint(x: 300, y: 220)))
        canvas.mouseDragged(with: event(.leftMouseDragged, CGPoint(x: 420, y: 120)))
        canvas.mouseUp(with: event(.leftMouseUp, CGPoint(x: 420, y: 120)))
        check("two arrows", canvas.marks.count == 2)
        check("copied after each arrow", Clipboard.copies == 3)
        if case .arrow(let a) = canvas.marks[0], case .arrow(let b) = canvas.marks[1] {
            check("light-side arrow is red (\(a.style.name))", a.style.name == "red")
            check("dark-side arrow isn't red (\(b.style.name))", b.style.name != "red")
            check("longer arrow is thicker (\(a.width) > \(b.width))", a.width > b.width)
        }

        // A text box: drag one, type, then snapshot while typing.
        check("S/M/L hidden for arrows", editor.sizeControlHidden)
        canvas.tool = .text
        check("S/M/L shown for text", !editor.sizeControlHidden)
        canvas.mouseDown(with: event(.leftMouseDown, CGPoint(x: 280, y: 30)))
        canvas.mouseDragged(with: event(.leftMouseDragged, CGPoint(x: 470, y: 60)))
        canvas.mouseUp(with: event(.leftMouseUp, CGPoint(x: 470, y: 60)))
        guard let typing = window.firstResponder as? NSTextView else { check("text box opens for typing", false); return false }
        typing.insertText("This button is broken, click here instead", replacementRange: NSRange(location: NSNotFound, length: 0))
        check("box grows to fit the text", typing.frame.height > Drawing.lineHeight(22) * 1.5 * canvas.imageRect.width / canvas.size.width)
        snapshot(window, "\(prefix)-1.png")

        // A click outside finishes it.
        canvas.mouseDown(with: event(.leftMouseDown, CGPoint(x: 100, y: 260)))
        canvas.mouseUp(with: event(.leftMouseUp, CGPoint(x: 100, y: 260)))
        check("text became a mark", canvas.marks.count == 3)
        check("copied after the text", Clipboard.copies == 4)
        check("typing box is gone", !(window.firstResponder is NSTextView))

        // Undo, redo.
        canvas.undo(nil)
        check("undo removes the text", canvas.marks.count == 2)
        canvas.redo(nil)
        check("redo brings it back", canvas.marks.count == 3)

        // Double-click the text to edit it again; clearing it removes it.
        canvas.tool = .arrow
        canvas.mouseDown(with: event(.leftMouseDown, CGPoint(x: 300, y: 40), clicks: 2))
        if let again = window.firstResponder as? NSTextView {
            check("double-click reopens the text", again.string.hasPrefix("This button"))
            again.selectAll(nil)
            again.insertText("Fixed!", replacementRange: NSRange(location: NSNotFound, length: 0))
            canvas.commitText()
            if case .text(let t) = canvas.marks[2] { check("edited text saved", t.text == "Fixed!") }
        } else {
            check("double-click reopens the text", false)
        }
        canvas.undo(nil)
        if case .text(let t) = canvas.marks[2] { check("undo restores the old text", t.text.hasPrefix("This button")) }

        snapshot(window, "\(prefix)-2.png")
        let final = canvas.finalImage()
        check("final picture keeps full resolution", final.width == w && final.height == h)
        print(ok ? "PASS" : "FAIL")
        window.close()
        return ok
    }

    private static func snapshot(_ window: NSWindow, _ path: String) {
        guard let view = window.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
        print("wrote \(path)")
    }
}
