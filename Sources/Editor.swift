import AppKit
import UniformTypeIdentifiers

/// One capture in the history: its picture with its marks and undo, and its thumbnail.
/// A capture brought back from disk makes its canvas (and reads its picture) only when it's first opened.
@MainActor
final class CaptureItem {
    let id: String
    let taken: Date
    let scale: CGFloat
    let pixelWidth: Int, pixelHeight: Int
    let thumb = ThumbButton()
    /// Runs once when the canvas is made, so the editor can hook it up.
    var onCanvas: ((CaptureItem) -> Void)?
    private(set) var loadedCanvas: CanvasView?
    private var savedMarks: [Mark] = []
    private var loadImage: (() -> CGImage?)?

    /// A new capture.
    init(canvas: CanvasView) {
        taken = Date()
        id = Self.makeID(taken)
        scale = canvas.scale
        pixelWidth = canvas.base.width
        pixelHeight = canvas.base.height
        loadedCanvas = canvas
        thumb.setPicture(canvas.base)
        setTip()
    }

    /// One brought back from disk.
    init(saved: SavedCapture, store: HistoryStore) {
        id = saved.id
        taken = saved.taken
        scale = CGFloat(saved.scale)
        pixelWidth = saved.width
        pixelHeight = saved.height
        savedMarks = saved.marks.compactMap(\.mark)
        let id = saved.id
        loadImage = { store.image(id) }
        if let small = store.thumbnail(id) {
            thumb.setImage(small)
        } else if let image = store.image(id) {
            thumb.setPicture(Output.render(image, scale: scale, marks: savedMarks))
        }
        setTip()
    }

    var canvas: CanvasView {
        if let c = loadedCanvas { return c }
        let image = loadImage?() ?? Self.blank(width: pixelWidth, height: pixelHeight)
        let c = CanvasView(image: image, scale: scale, marks: savedMarks)
        loadedCanvas = c
        loadImage = nil
        onCanvas?(self)
        return c
    }

    /// Size in points.
    var size: CGSize { CGSize(width: CGFloat(pixelWidth) / scale, height: CGFloat(pixelHeight) / scale) }
    var marks: [Mark] { loadedCanvas?.marks ?? savedMarks }

    var saved: SavedCapture {
        SavedCapture(id: id, taken: taken, scale: Double(scale), width: pixelWidth, height: pixelHeight,
                     marks: marks.map(SavedMark.init))
    }

    private func setTip() {
        let time = DateFormatter.localizedString(from: taken, dateStyle: .medium, timeStyle: .medium)
        thumb.toolTip = "\(time) · \(pixelWidth) × \(pixelHeight)"
    }

    /// e.g. 20261210-140322-517, plus a little randomness so two in the same millisecond don't clash.
    private static func makeID(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd-HHmmss-SSS"
        return "\(f.string(from: date))-\(UUID().uuidString.prefix(4))"
    }

    /// Stands in for a picture that's gone missing from disk.
    private static func blank(width: Int, height: Int) -> CGImage {
        let ctx = CGContext(data: nil, width: max(1, width), height: max(1, height), bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        ctx.setFillColor(gray: 0.5, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return ctx.makeImage()!
    }
}

/// The one editor window: tools on top, the picture in the middle, the last captures along the bottom.
/// The history (newest first, at most `historyLimit`) is kept on disk by `store`, so it's still there after
/// quitting or restarting; past the limit the oldest is deleted as each new one comes in.
@MainActor
final class EditorController: NSObject, NSWindowDelegate {
    static let historyLimit = 50

    private let store: HistoryStore?

    let window: NSWindow
    var onClose: (() -> Void)?
    private(set) var captures: [CaptureItem] = []
    private(set) var current: CaptureItem?
    /// The picture being edited (there is one once a capture has been added).
    var canvas: CanvasView { current!.canvas }

    private let toolControl = NSSegmentedControl()
    private let sizeControl = NSSegmentedControl()
    var sizeControlHidden: Bool { sizeControl.isHidden }
    private let copiedLabel = NSTextField(labelWithString: "✓ Copied")
    /// The capture shortcut, left of Save As: click it, then type a new one. The app delegate hooks it up.
    let shortcutRecorder = ShortcutRecorder(shortcut: .load())
    private var flashToken = 0
    private let holder = NSView() // the current canvas goes in here
    private let strip = NSStackView()
    private let stripScroll = NSScrollView()

    private static let barHeight: CGFloat = 44
    private static let stripHeight: CGFloat = 80
    private static let minWidth: CGFloat = 660 // the toolbar's width, with a little room for the note

    /// `store` nil keeps the history in memory only (the UI self-test without one).
    init(store: HistoryStore? = nil) {
        self.store = store
        let size = NSSize(width: 700, height: 500)
        window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        super.init()
        window.title = "Snapper5000"
        window.isReleasedWhenClosed = false // closing hides it; the history stays
        window.tabbingMode = .disallowed
        window.contentMinSize = NSSize(width: Self.minWidth, height: 180 + Self.stripHeight)
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        window.delegate = self
        window.contentView = buildContent(size: size)
        restore()
    }

    // MARK: history

    /// Puts back the history saved last time (thumbnails only; each picture is read when it's opened).
    private func restore() {
        guard let store else { return }
        for saved in store.load().prefix(Self.historyLimit) {
            let item = CaptureItem(saved: saved, store: store)
            wire(item)
            captures.append(item)
            strip.addArrangedSubview(item.thumb)
        }
    }

    /// A new capture: on the clipboard right away, at the front of the history, and shown.
    func add(image: CGImage, scale: CGFloat, near: CGRect?, screen: NSScreen?) {
        current?.canvas.commitText()
        let item = CaptureItem(canvas: CanvasView(image: image, scale: scale))
        wire(item)
        captures.insert(item, at: 0)
        strip.insertArrangedSubview(item.thumb, at: 0)
        while captures.count > Self.historyLimit {
            let old = captures.removeLast()
            old.thumb.removeFromSuperview()
            store?.remove(old.id)
        }
        store?.writeImage(image, scale: scale, id: item.id)
        if let small = item.thumb.small { store?.writeThumb(small, id: item.id) }
        saveIndex()
        select(item, copying: false)
        fit(to: item.canvas.size, near: near, screen: screen)
        stripScroll.contentView.scroll(to: .zero)
        Clipboard.copy(image, scale: scale) { [weak self] in self?.flashCopied() }
        show()
    }

    /// Goes back to an earlier capture (as it was left, marks and all) and copies it.
    func select(index: Int) {
        guard captures.indices.contains(index) else { return }
        select(captures[index], copying: true)
    }

    private func select(_ item: CaptureItem, copying: Bool) {
        if item !== current {
            if let old = current {
                old.canvas.commitText()
                old.canvas.releaseCaches()
                old.canvas.removeFromSuperview()
            }
            current = item
            item.canvas.frame = holder.bounds
            item.canvas.autoresizingMask = [.width, .height]
            holder.addSubview(item.canvas)
            window.title = "Snapper5000 — \(item.canvas.base.width) × \(item.canvas.base.height)"
            toolControl.selectedSegment = item.canvas.tool == .arrow ? 0 : 1
            sizeControl.isHidden = item.canvas.tool == .arrow
            sizeControl.selectedSegment = item.canvas.markSize.rawValue
            for c in captures { c.thumb.isChosen = c === item }
            window.makeFirstResponder(item.canvas)
        }
        if copying {
            Clipboard.copy(item.canvas.finalImage(), scale: item.canvas.scale) { [weak self] in self?.flashCopied() }
        }
    }

    private func wire(_ item: CaptureItem) {
        item.thumb.onClick = { [weak self, weak item] in
            guard let self, let item else { return }
            self.select(item, copying: true)
        }
        if item.loadedCanvas != nil {
            wireCanvas(item)
        } else {
            item.onCanvas = { [weak self] item in self?.wireCanvas(item) }
        }
    }

    private func wireCanvas(_ item: CaptureItem) {
        guard let canvas = item.loadedCanvas else { return }
        canvas.onChange = { [weak self, weak item] image in
            guard let item else { return }
            item.thumb.setPicture(image)
            Clipboard.copy(image, scale: canvas.scale) { self?.flashCopied() }
            if let small = item.thumb.small { self?.store?.writeThumb(small, id: item.id) }
            self?.saveIndex()
        }
        canvas.onSave = { [weak self] in self?.saveAs() }
        canvas.onToolChange = { [weak self] tool in
            self?.toolControl.selectedSegment = tool == .arrow ? 0 : 1
            self?.sizeControl.isHidden = tool == .arrow // S/M/L is for text; arrows size themselves
        }
        canvas.onSizeChange = { [weak self] size in self?.sizeControl.selectedSegment = size.rawValue }
    }

    /// Writes the list and every capture's marks (small; the pictures are written once, when taken).
    private func saveIndex() {
        store?.writeIndex(captures.map(\.saved))
    }

    /// On quit: finishes any text being typed and waits for the files to be written.
    func finishWriting() {
        current?.canvas.commitText()
        store?.flush()
    }

    /// Sizes the window for a new capture (actual size, or smaller to fit) and puts it over where it was taken.
    private func fit(to s: CGSize, near: CGRect?, screen: NSScreen?) {
        let pad = CanvasView.pad
        let visible = (screen ?? NSScreen.main ?? NSScreen.screens[0]).visibleFrame
        let chrome = Self.barHeight + Self.stripHeight
        let fit = min(1, (visible.width * 0.85 - 2 * pad) / s.width, (visible.height * 0.85 - chrome - 2 * pad) / s.height)
        let content = NSSize(width: max(Self.minWidth, ceil(s.width * fit) + 2 * pad),
                             height: max(180, ceil(s.height * fit) + 2 * pad) + chrome)
        var frame = window.frameRect(forContentRect: NSRect(origin: .zero, size: content))
        let center = near.map { CGPoint(x: $0.midX, y: $0.midY) } ?? CGPoint(x: visible.midX, y: visible.midY)
        frame.origin = CGPoint(x: center.x - frame.width / 2, y: center.y - frame.height / 2)
        frame.origin.x = min(max(frame.minX, visible.minX), visible.maxX - frame.width)
        frame.origin.y = min(max(frame.minY, visible.minY), visible.maxY - frame.height)
        window.setFrame(frame, display: true)
    }

    func show() {
        if current == nil, let newest = captures.first { // after a restart: open on the newest
            select(newest, copying: false)
            fit(to: newest.size, near: nil, screen: nil)
        }
        guard current != nil else { return }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(canvas)
    }

    // MARK: layout

    private func buildContent(size: NSSize) -> NSView {
        let root = NSView(frame: NSRect(origin: .zero, size: size))

        toolControl.segmentCount = 2
        toolControl.trackingMode = .selectOne
        toolControl.setImage(NSImage(systemSymbolName: "arrow.up.right", accessibilityDescription: "Arrow"), forSegment: 0)
        toolControl.setLabel("Arrow", forSegment: 0)
        toolControl.setToolTip("Arrow (A): drag to draw", forSegment: 0)
        toolControl.setImage(NSImage(systemSymbolName: "textformat", accessibilityDescription: "Text"), forSegment: 1)
        toolControl.setLabel("Text", forSegment: 1)
        toolControl.setToolTip("Text (T): drag a box, or click, then type", forSegment: 1)
        toolControl.selectedSegment = 0
        toolControl.target = self
        toolControl.action = #selector(toolPicked)

        sizeControl.segmentCount = 3
        sizeControl.trackingMode = .selectOne
        for (i, label) in ["S", "M", "L"].enumerated() {
            sizeControl.setLabel(label, forSegment: i)
            sizeControl.setWidth(28, forSegment: i)
        }
        sizeControl.setToolTip("Small text (1)", forSegment: 0)
        sizeControl.setToolTip("Medium text (2)", forSegment: 1)
        sizeControl.setToolTip("Large text (3)", forSegment: 2)
        sizeControl.isHidden = true // shown with the Text tool
        sizeControl.selectedSegment = MarkSize.saved.rawValue
        sizeControl.target = self
        sizeControl.action = #selector(sizePicked)

        let undo = symbolButton("arrow.uturn.backward", tip: "Undo (⌘Z)", action: #selector(undoPressed))
        let redo = symbolButton("arrow.uturn.forward", tip: "Redo (⇧⌘Z)", action: #selector(redoPressed))

        let save = NSButton(title: "Save As…", image: NSImage(systemSymbolName: "square.and.arrow.down",
                                                             accessibilityDescription: nil) ?? NSImage(),
                            target: self, action: #selector(savePressed))
        save.imagePosition = .imageLeading
        save.toolTip = "Save as a PNG file (⌘S)"

        let shortcut = shortcutRecorder.button
        shortcut.image = NSImage(systemSymbolName: "keyboard", accessibilityDescription: "Capture shortcut")
        shortcut.imagePosition = .imageLeading
        shortcut.toolTip = "The capture shortcut. Click, then press a new one (Esc cancels)."
        shortcutRecorder.onMessage = { [weak self] text in self?.note(text) }

        copiedLabel.textColor = .secondaryLabelColor
        copiedLabel.font = .systemFont(ofSize: 12, weight: .medium)
        copiedLabel.alphaValue = 0
        copiedLabel.lineBreakMode = .byTruncatingTail // a long note gets cut short; it never widens the window
        copiedLabel.setContentCompressionResistancePriority(.init(1), for: .horizontal)

        let bar = NSStackView()
        bar.orientation = .horizontal
        bar.alignment = .centerY
        bar.spacing = 8
        bar.edgeInsets = NSEdgeInsets(top: 0, left: 12, bottom: 0, right: 12)
        for v in [toolControl, sizeControl, undo, redo] as [NSView] { bar.addView(v, in: .leading) }
        bar.addView(copiedLabel, in: .trailing)
        bar.addView(shortcut, in: .trailing)
        bar.addView(save, in: .trailing)
        bar.frame = NSRect(x: 0, y: size.height - Self.barHeight, width: size.width, height: Self.barHeight)
        bar.autoresizingMask = [.width, .minYMargin]

        let topLine = NSBox(frame: NSRect(x: 0, y: size.height - Self.barHeight, width: size.width, height: 1))
        topLine.boxType = .separator
        topLine.autoresizingMask = [.width, .minYMargin]

        holder.frame = NSRect(x: 0, y: Self.stripHeight, width: size.width,
                              height: size.height - Self.barHeight - Self.stripHeight)
        holder.autoresizingMask = [.width, .height]

        // The history: thumbnails in a row, newest on the left, scrolling sideways when there are many.
        strip.orientation = .horizontal
        strip.alignment = .centerY
        strip.spacing = 8
        strip.edgeInsets = NSEdgeInsets(top: 0, left: 10, bottom: 0, right: 10)
        strip.translatesAutoresizingMaskIntoConstraints = false
        stripScroll.frame = NSRect(x: 0, y: 0, width: size.width, height: Self.stripHeight)
        stripScroll.autoresizingMask = [.width, .maxYMargin]
        stripScroll.hasHorizontalScroller = true
        stripScroll.autohidesScrollers = true
        stripScroll.drawsBackground = false
        stripScroll.verticalScrollElasticity = .none
        stripScroll.documentView = strip
        let clip = stripScroll.contentView
        NSLayoutConstraint.activate([
            strip.leadingAnchor.constraint(equalTo: clip.leadingAnchor),
            strip.topAnchor.constraint(equalTo: clip.topAnchor),
            strip.bottomAnchor.constraint(equalTo: clip.bottomAnchor),
        ])

        let bottomLine = NSBox(frame: NSRect(x: 0, y: Self.stripHeight - 1, width: size.width, height: 1))
        bottomLine.boxType = .separator
        bottomLine.autoresizingMask = [.width, .maxYMargin]

        for v in [holder, stripScroll, bottomLine, bar, topLine] as [NSView] { root.addSubview(v) }
        return root
    }

    private func symbolButton(_ symbol: String, tip: String, action: Selector) -> NSButton {
        let b = NSButton(image: NSImage(systemSymbolName: symbol, accessibilityDescription: tip) ?? NSImage(),
                         target: self, action: action)
        b.toolTip = tip
        return b
    }

    @objc private func toolPicked() { current?.canvas.tool = toolControl.selectedSegment == 0 ? .arrow : .text; refocus() }
    @objc private func sizePicked() {
        current?.canvas.markSize = MarkSize(rawValue: sizeControl.selectedSegment) ?? .medium
        refocus()
    }
    @objc private func undoPressed() { current?.canvas.undo(nil) }
    @objc private func redoPressed() { current?.canvas.redo(nil) }
    @objc private func savePressed() { current?.canvas.saveImageAs(nil) }

    /// Keeps the keys (A, T, Esc…) going to the picture after a toolbar click, unless text is being typed.
    private func refocus() {
        if let canvas = current?.canvas, !(window.firstResponder is NSTextView) { window.makeFirstResponder(canvas) }
    }

    // MARK: clipboard and files

    private func flashCopied() {
        guard !shortcutRecorder.isRecording else { return } // the "type the new shortcut" hint stays put
        flash("✓ Copied", for: 1.4)
    }

    /// The shortcut button's notes, in the same spot: the hint stays while it listens; the result fades.
    private func note(_ text: String) {
        flashToken += 1
        if text.isEmpty {
            copiedLabel.alphaValue = 0
        } else if shortcutRecorder.isRecording {
            copiedLabel.stringValue = "Esc cancels" // the button itself says "Press a shortcut…"
            copiedLabel.alphaValue = 1
        } else {
            flash(text, for: 2.5)
        }
    }

    private func flash(_ text: String, for seconds: Double) {
        flashToken += 1
        let token = flashToken
        copiedLabel.stringValue = text
        copiedLabel.alphaValue = 1
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
            guard let self, token == self.flashToken else { return }
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.4
                self.copiedLabel.animator().alphaValue = 0
            }
        }
    }

    private func saveAs() {
        guard let canvas = current?.canvas else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        let stamp = DateFormatter()
        stamp.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        panel.nameFieldStringValue = "Snapper5000 \(stamp.string(from: Date())).png"
        if let dir = UserDefaults.standard.url(forKey: "saveFolder") {
            panel.directoryURL = dir
        } else {
            panel.directoryURL = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
        }
        let image = canvas.finalImage(), scale = canvas.scale
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            UserDefaults.standard.set(url.deletingLastPathComponent(), forKey: "saveFolder")
            do {
                guard let data = Output.png(image, scale: scale) else { throw CocoaError(.fileWriteUnknown) }
                try data.write(to: url)
            } catch {
                guard let self else { return }
                NSAlert(error: error).beginSheetModal(for: self.window)
            }
        }
    }

    // MARK: window

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        current?.canvas.commitText() // typed text still makes it onto the clipboard
        return true
    }

    func windowWillClose(_ notification: Notification) {
        shortcutRecorder.stop()
        onClose?()
    }
}

/// A capture's thumbnail in the history strip. Click to go back to it.
final class ThumbButton: NSView {
    var onClick: (() -> Void)?
    var isChosen = false { didSet { updateBorder() } }
    private let imageView = NSImageView()
    static let size = NSSize(width: 96, height: 60)

    init() {
        super.init(frame: NSRect(origin: .zero, size: Self.size))
        wantsLayer = true
        layer?.cornerRadius = 5
        layer?.masksToBounds = true
        layer?.backgroundColor = NSColor.black.withAlphaComponent(0.25).cgColor
        imageView.imageScaling = .scaleProportionallyDown
        imageView.frame = bounds.insetBy(dx: 3, dy: 3)
        imageView.autoresizingMask = [.width, .height]
        addSubview(imageView)
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: Self.size.width).isActive = true
        heightAnchor.constraint(equalToConstant: Self.size.height).isActive = true
        updateBorder()
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// The small picture last made by `setPicture` (what's saved as the thumbnail file).
    private(set) var small: CGImage?

    /// A thumbnail read back from disk.
    func setImage(_ image: NSImage) { imageView.image = image }

    /// A small copy of the picture (so the history doesn't hold a second full-size one).
    func setPicture(_ image: CGImage) {
        let maxW = (Self.size.width - 6) * 2, maxH = (Self.size.height - 6) * 2 // pixels, for Retina
        let k = min(1, maxW / CGFloat(image.width), maxH / CGFloat(image.height))
        let w = max(1, Int(CGFloat(image.width) * k)), h = max(1, Int(CGFloat(image.height) * k))
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let small = ctx.makeImage() else { return }
        self.small = small
        imageView.image = NSImage(cgImage: small, size: NSSize(width: CGFloat(w) / 2, height: CGFloat(h) / 2))
    }

    private func updateBorder() {
        layer?.borderWidth = isChosen ? 2.5 : 1
        layer?.borderColor = (isChosen ? NSColor.controlAccentColor : NSColor.separatorColor).cgColor
    }

    override func mouseDown(with event: NSEvent) { onClick?() }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
}
