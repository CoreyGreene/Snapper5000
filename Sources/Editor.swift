import AppKit
import UniformTypeIdentifiers

/// One capture in the history: its picture with its marks and undo, and its thumbnail.
@MainActor
final class CaptureItem {
    let canvas: CanvasView
    let thumb: ThumbButton
    let taken = Date()

    init(canvas: CanvasView) {
        self.canvas = canvas
        thumb = ThumbButton()
        thumb.setPicture(canvas.base)
        let time = DateFormatter.localizedString(from: taken, dateStyle: .none, timeStyle: .medium)
        thumb.toolTip = "\(time) · \(canvas.base.width) × \(canvas.base.height)"
    }
}

/// The one editor window: tools on top, the picture in the middle, the last captures along the bottom.
/// The history lives only while the app runs (newest first, at most `historyLimit`).
@MainActor
final class EditorController: NSObject, NSWindowDelegate {
    static let historyLimit = 20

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
    private var flashToken = 0
    private let holder = NSView() // the current canvas goes in here
    private let strip = NSStackView()
    private let stripScroll = NSScrollView()

    private static let barHeight: CGFloat = 44
    private static let stripHeight: CGFloat = 80
    private static let minWidth: CGFloat = 560

    override init() {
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
    }

    // MARK: history

    /// A new capture: on the clipboard right away, at the front of the history, and shown.
    func add(image: CGImage, scale: CGFloat, near: CGRect?, screen: NSScreen?) {
        current?.canvas.commitText()
        let item = CaptureItem(canvas: CanvasView(image: image, scale: scale))
        wire(item)
        captures.insert(item, at: 0)
        strip.insertArrangedSubview(item.thumb, at: 0)
        while captures.count > Self.historyLimit {
            captures.removeLast().thumb.removeFromSuperview()
        }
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
        let canvas = item.canvas
        canvas.onChange = { [weak self, weak item] image in
            item?.thumb.setPicture(image)
            Clipboard.copy(image, scale: canvas.scale) { self?.flashCopied() }
        }
        canvas.onSave = { [weak self] in self?.saveAs() }
        canvas.onToolChange = { [weak self] tool in
            self?.toolControl.selectedSegment = tool == .arrow ? 0 : 1
            self?.sizeControl.isHidden = tool == .arrow // S/M/L is for text; arrows size themselves
        }
        canvas.onSizeChange = { [weak self] size in self?.sizeControl.selectedSegment = size.rawValue }
        item.thumb.onClick = { [weak self, weak item] in
            guard let self, let item else { return }
            self.select(item, copying: true)
        }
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

        copiedLabel.textColor = .secondaryLabelColor
        copiedLabel.font = .systemFont(ofSize: 12, weight: .medium)
        copiedLabel.alphaValue = 0

        let bar = NSStackView()
        bar.orientation = .horizontal
        bar.alignment = .centerY
        bar.spacing = 8
        bar.edgeInsets = NSEdgeInsets(top: 0, left: 12, bottom: 0, right: 12)
        for v in [toolControl, sizeControl, undo, redo] as [NSView] { bar.addView(v, in: .leading) }
        bar.addView(copiedLabel, in: .trailing)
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
        flashToken += 1
        let token = flashToken
        copiedLabel.alphaValue = 1
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { [weak self] in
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
