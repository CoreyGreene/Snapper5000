import AppKit

enum Tool { case arrow, text }

/// Shows the capture and its marks; drag to draw arrows, drag (or click) a box to type text.
/// Every finished change hands the new picture to `onChange` (the editor copies it).
@MainActor
final class CanvasView: NSView, NSTextViewDelegate {
    static let pad: CGFloat = 12

    let base: CGImage
    let scale: CGFloat // pixels per point
    let size: CGSize // in points
    /// What's shown: the same render that's copied (so text wraps on screen exactly as it pastes), less any text
    /// being retyped. Made when needed; let go while the capture isn't showing.
    private var cachedShown: NSImage?
    private var shown: NSImage {
        if let s = cachedShown { return s }
        var visible = marks
        if let i = editingIndex, visible.indices.contains(i) { visible.remove(at: i) }
        let s = NSImage(cgImage: Output.render(base, scale: scale, marks: visible), size: size)
        cachedShown = s
        return s
    }
    private var cachedSampler: PixelSampler?
    /// The picture's pixels for picking colors: made when first needed, let go while the capture isn't showing.
    private var sampler: PixelSampler {
        if let s = cachedSampler { return s }
        let s = PixelSampler(image: base, scale: scale)
        cachedSampler = s
        return s
    }

    func releaseCaches() { cachedSampler = nil; cachedShown = nil }

    private(set) var marks: [Mark] = []
    private var history: [[Mark]] = []
    private var future: [[Mark]] = []

    var onChange: ((CGImage) -> Void)?
    var onToolChange: ((Tool) -> Void)?
    var onSizeChange: ((MarkSize) -> Void)?
    var onSave: (() -> Void)?

    var tool: Tool = .arrow {
        didSet {
            guard tool != oldValue else { return }
            commitText()
            window?.invalidateCursorRects(for: self)
            onToolChange?(tool)
        }
    }

    var markSize: MarkSize = .saved {
        didSet {
            guard markSize != oldValue else { return }
            MarkSize.saved = markSize
            if editor != nil { editingFontSize = markSize.fontSize; styleEditor() }
            onSizeChange?(markSize)
        }
    }

    // a drag in progress
    private var dragArrow: ArrowMark?
    private var dragBox: (start: CGPoint, end: CGPoint)?

    // the text box being typed in
    private var editor: EditingTextView?
    private var editingRect = CGRect.zero
    private var editingFontSize: CGFloat = 22
    private var editingStyle = Style.fallback
    private var editingIndex: Int? // which mark, when re-editing one
    private let textUndo = UndoManager()

    init(image: CGImage, scale: CGFloat, marks: [Mark] = []) {
        base = image
        self.scale = scale
        self.marks = marks
        size = CGSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)
        super.init(frame: NSRect(origin: .zero, size: size))
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // MARK: geometry

    /// Where the picture sits in the view: actual size, or smaller to fit; centered.
    var imageRect: CGRect {
        let zoom = max(0.02, min(1, (bounds.width - 2 * Self.pad) / size.width, (bounds.height - 2 * Self.pad) / size.height))
        let w = (size.width * zoom).rounded(), h = (size.height * zoom).rounded()
        return CGRect(x: ((bounds.width - w) / 2).rounded(), y: ((bounds.height - h) / 2).rounded(), width: w, height: h)
    }

    private var zoom: CGFloat { imageRect.width / size.width }

    private func toImage(_ p: NSPoint) -> CGPoint {
        let r = imageRect
        return CGPoint(x: (p.x - r.minX) * size.width / r.width, y: (p.y - r.minY) * size.height / r.height)
    }

    private func toView(_ rect: CGRect) -> CGRect {
        let r = imageRect, zx = r.width / size.width, zy = r.height / size.height
        return CGRect(x: r.minX + rect.minX * zx, y: r.minY + rect.minY * zy, width: rect.width * zx, height: rect.height * zy)
    }

    private func point(_ e: NSEvent) -> CGPoint { toImage(convert(e.locationInWindow, from: nil)) }

    override func setFrameSize(_ newSize: NSSize) {
        if editor != nil, newSize != frame.size { commitText() }
        super.setFrameSize(newSize)
        window?.invalidateCursorRects(for: self)
    }

    override func resetCursorRects() {
        addCursorRect(imageRect, cursor: tool == .arrow ? .crosshair : .iBeam)
    }

    // MARK: drawing

    override func draw(_ dirtyRect: NSRect) {
        NSColor.underPageBackgroundColor.setFill()
        dirtyRect.fill()
        let r = imageRect
        NSGraphicsContext.current?.imageInterpolation = .high
        shown.draw(in: r, from: .zero, operation: .copy, fraction: 1, respectFlipped: true, hints: nil)

        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.saveGState()
        ctx.clip(to: r)
        ctx.translateBy(x: r.minX, y: r.minY)
        ctx.scaleBy(x: r.width / size.width, y: r.height / size.height)
        if let a = dragArrow { Drawing.drawArrow(a) }
        ctx.restoreGState()

        if let box = dragBox { dashed(toView(Self.rect(box.start, box.end))) }
        if let ed = editor { dashed(ed.frame.insetBy(dx: -5, dy: -4)) }
    }

    private func dashed(_ r: CGRect) {
        let p = NSBezierPath(rect: r.insetBy(dx: 0.5, dy: 0.5))
        p.lineWidth = 1
        NSColor(white: 1, alpha: 0.9).setStroke()
        p.stroke()
        p.setLineDash([4, 3], count: 2, phase: 0)
        NSColor(white: 0, alpha: 0.85).setStroke()
        p.stroke()
    }

    private static func rect(_ a: CGPoint, _ b: CGPoint) -> CGRect {
        CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
    }

    // MARK: mouse

    override func mouseDown(with e: NSEvent) {
        let p = point(e)
        if editor != nil {
            commitText() // a click outside the box finishes it
            if tool == .text { return }
        }
        if e.clickCount == 2, let i = textIndex(at: p) { dragArrow = nil; beginEditing(existing: i); return }
        switch tool {
        case .arrow:
            dragArrow = ArrowMark(from: p, to: p, width: Drawing.arrowWidth(length: 0), style: .fallback)
        case .text:
            if let i = textIndex(at: p) { beginEditing(existing: i) } else { dragBox = (p, p) }
        }
    }

    override func mouseDragged(with e: NSEvent) {
        var p = point(e)
        if var a = dragArrow {
            if e.modifierFlags.contains(.shift) { p = Self.snap(from: a.from, to: p) }
            a.to = p
            a.width = Drawing.arrowWidth(length: hypot(p.x - a.from.x, p.y - a.from.y))
            a.style = Contrast.forArrow(a, in: sampler)
            dragArrow = a
            needsDisplay = true
        } else if let box = dragBox {
            dragBox = (box.start, p)
            needsDisplay = true
        }
    }

    override func mouseUp(with e: NSEvent) {
        if let a = dragArrow {
            dragArrow = nil
            if hypot(a.to.x - a.from.x, a.to.y - a.from.y) >= 4 {
                var done = a
                done.style = Contrast.forArrow(a, in: sampler)
                apply { $0.append(.arrow(done)) }
            } else {
                needsDisplay = true
            }
        } else if let box = dragBox {
            dragBox = nil
            var r = Self.rect(box.start, box.end)
            if r.width < 16 { // a click: a box from there, one line tall, centered on the click
                let line = Drawing.lineHeight(markSize.fontSize)
                r = CGRect(x: box.start.x, y: box.start.y - line / 2, width: max(120, min(320, size.width - box.start.x - 4)), height: line)
            }
            beginEditing(rect: r)
        }
    }

    /// Shift: straight across, up and down, or at 45°.
    private static func snap(from a: CGPoint, to b: CGPoint) -> CGPoint {
        let length = hypot(b.x - a.x, b.y - a.y)
        let angle = (atan2(b.y - a.y, b.x - a.x) / (.pi / 4)).rounded() * (.pi / 4)
        return CGPoint(x: a.x + cos(angle) * length, y: a.y + sin(angle) * length)
    }

    // MARK: keys

    override func keyDown(with e: NSEvent) {
        if e.keyCode == 53 { window?.performClose(nil); return } // Esc
        let mods = e.modifierFlags.intersection([.command, .control, .option])
        guard mods.isEmpty, let c = e.charactersIgnoringModifiers?.lowercased() else { super.keyDown(with: e); return }
        switch c {
        case "a": tool = .arrow
        case "t": tool = .text
        case "1": markSize = .small
        case "2": markSize = .medium
        case "3": markSize = .large
        default: super.keyDown(with: e)
        }
    }

    // MARK: changes

    private func apply(_ change: (inout [Mark]) -> Void) {
        history.append(marks)
        future.removeAll()
        change(&marks)
        needsDisplay = true
        publish()
    }

    private func publish() {
        let image = finalImage()
        cachedShown = NSImage(cgImage: image, size: size)
        onChange?(image)
    }

    func finalImage() -> CGImage { Output.render(base, scale: scale, marks: marks) }

    @objc func undo(_ sender: Any?) {
        if editor != nil {
            if textUndo.canUndo { textUndo.undo(); return }
            commitText()
        }
        guard let previous = history.popLast() else { NSSound.beep(); return }
        future.append(marks)
        marks = previous
        needsDisplay = true
        publish()
    }

    @objc func redo(_ sender: Any?) {
        if editor != nil {
            if textUndo.canRedo { textUndo.redo() }
            return
        }
        guard let next = future.popLast() else { NSSound.beep(); return }
        history.append(marks)
        marks = next
        needsDisplay = true
        publish()
    }

    @objc func copy(_ sender: Any?) {
        commitText()
        publish()
    }

    @objc func saveImageAs(_ sender: Any?) {
        commitText()
        onSave?()
    }

    // MARK: text

    private func textIndex(at p: CGPoint) -> Int? {
        for (i, mark) in marks.enumerated().reversed() {
            if case .text(let t) = mark, t.rect.insetBy(dx: -4, dy: -4).contains(p) { return i }
        }
        return nil
    }

    private func beginEditing(existing i: Int) {
        guard case .text(let t) = marks[i] else { return }
        editingIndex = i
        cachedShown = nil // shown without it while it's retyped
        startEditor(rect: t.rect, text: t.text, fontSize: t.fontSize, style: t.style)
    }

    private func beginEditing(rect: CGRect) {
        editingIndex = nil
        startEditor(rect: rect, text: "", fontSize: markSize.fontSize, style: Contrast.forRect(rect, in: sampler))
    }

    private func startEditor(rect: CGRect, text: String, fontSize: CGFloat, style: Style) {
        editingRect = rect
        editingFontSize = fontSize
        editingStyle = style
        let tv = EditingTextView(frame: toView(rect))
        tv.delegate = self
        tv.drawsBackground = false
        tv.isRichText = false
        tv.importsGraphics = false
        tv.allowsUndo = true
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticDashSubstitutionEnabled = false
        tv.textContainerInset = .zero
        tv.textContainer?.lineFragmentPadding = 0
        tv.textContainer?.widthTracksTextView = true
        tv.isHorizontallyResizable = false
        tv.isVerticallyResizable = false // fitEditor sizes it, the same way the final picture measures text
        tv.focusRingType = .none
        tv.string = text
        tv.onEscape = { [weak self] in self?.commitText() }
        tv.onResize = { [weak self] in self?.needsDisplay = true }
        editor = tv
        addSubview(tv)
        styleEditor()
        window?.makeFirstResponder(tv)
        tv.setSelectedRange(NSRange(location: (text as NSString).length, length: 0))
        needsDisplay = true
    }

    /// Sizes the typing box and its font to the current zoom.
    private func styleEditor() {
        guard let tv = editor else { return }
        let z = zoom
        let attrs = Drawing.editingAttributes(fontSize: editingFontSize * z, style: editingStyle)
        tv.typingAttributes = attrs
        if let storage = tv.textStorage { storage.setAttributes(attrs, range: NSRange(location: 0, length: storage.length)) }
        tv.insertionPointColor = editingStyle.fill
        fitEditor()
    }

    /// The typing box: the box you dragged, taller when the text needs it.
    private func fitEditor() {
        guard let tv = editor else { return }
        let z = zoom, f = toView(editingRect)
        var textHeight = Drawing.textHeight(tv.string, fontSize: editingFontSize, width: editingRect.width) * z
        if tv.string.hasSuffix("\n") { textHeight += Drawing.lineHeight(editingFontSize) * z } // the new empty line
        let height = ceil(max(f.height, textHeight, Drawing.lineHeight(editingFontSize) * z))
        tv.textContainer?.containerSize = NSSize(width: f.width, height: .greatestFiniteMagnitude)
        tv.frame = NSRect(x: f.minX, y: f.minY, width: f.width, height: height)
        needsDisplay = true
    }

    /// Ends typing: the text becomes a mark (and the picture is copied), or goes away if it's empty.
    func commitText() {
        guard let tv = editor else { return }
        editor = nil
        let index = editingIndex
        editingIndex = nil
        cachedShown = nil
        var text = tv.string
        while let last = text.last, last.isWhitespace { text.removeLast() }
        tv.removeFromSuperview()
        textUndo.removeAllActions()
        window?.makeFirstResponder(self)

        guard !text.isEmpty else {
            if let index { apply { $0.remove(at: index) } } else { needsDisplay = true }
            return
        }
        var rect = editingRect
        rect.size.height = Drawing.textHeight(text, fontSize: editingFontSize, width: rect.width)
        let mark = TextMark(rect: rect, text: text, fontSize: editingFontSize, style: Contrast.forRect(rect, in: sampler))
        if let index {
            if case .text(let old) = marks[index], old.text == text, old.fontSize == editingFontSize {
                needsDisplay = true // nothing changed
                return
            }
            apply { $0[index] = .text(mark) }
        } else {
            apply { $0.append(.text(mark)) }
        }
    }

    func textDidChange(_ notification: Notification) {
        fitEditor() // grow the box with the text right away
    }

    func undoManager(for view: NSTextView) -> UndoManager? { textUndo }
}

extension CanvasView: NSMenuItemValidation {
    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(undo(_:)): return editor != nil || !history.isEmpty
        case #selector(redo(_:)): return editor != nil ? textUndo.canRedo : !future.isEmpty
        default: return true
        }
    }
}

/// The box you type in. Esc finishes it.
final class EditingTextView: NSTextView {
    var onEscape: (() -> Void)?
    var onResize: (() -> Void)?

    override func cancelOperation(_ sender: Any?) { onEscape?() }

    override func keyDown(with e: NSEvent) {
        if e.keyCode == 53 { onEscape?(); return }
        super.keyDown(with: e)
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        onResize?()
    }
}
