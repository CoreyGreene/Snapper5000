import AppKit
import UniformTypeIdentifiers

/// The small window that opens after a capture: tools on top, the picture below.
@MainActor
final class EditorController: NSObject, NSWindowDelegate {
    let window: NSWindow
    let canvas: CanvasView
    var onClose: ((EditorController) -> Void)?

    private let toolControl = NSSegmentedControl()
    private let sizeControl = NSSegmentedControl()
    var sizeControlHidden: Bool { sizeControl.isHidden }
    private let copiedLabel = NSTextField(labelWithString: "✓ Copied")
    private var flashToken = 0

    private static let barHeight: CGFloat = 44
    private static let minWidth: CGFloat = 560

    init(image: CGImage, scale: CGFloat, near: CGRect?, screen: NSScreen?) {
        canvas = CanvasView(image: image, scale: scale)
        let s = canvas.size, pad = CanvasView.pad
        let visible = (screen ?? NSScreen.main ?? NSScreen.screens[0]).visibleFrame
        let fit = min(1, (visible.width * 0.85 - 2 * pad) / s.width,
                      (visible.height * 0.85 - Self.barHeight - 2 * pad) / s.height)
        let content = NSSize(width: max(Self.minWidth, ceil(s.width * fit) + 2 * pad),
                             height: max(180, ceil(s.height * fit) + 2 * pad + Self.barHeight))
        window = NSWindow(contentRect: NSRect(origin: .zero, size: content),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        super.init()

        window.title = "Snapper5000 — \(image.width) × \(image.height)"
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed
        window.contentMinSize = NSSize(width: Self.minWidth, height: 180)
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        window.delegate = self
        window.contentView = buildContent(size: content)

        // Over the spot that was captured, kept on screen.
        var origin = CGPoint(x: visible.midX - window.frame.width / 2, y: visible.midY - window.frame.height / 2)
        if let near { origin = CGPoint(x: near.midX - window.frame.width / 2, y: near.midY - window.frame.height / 2) }
        origin.x = min(max(origin.x, visible.minX), visible.maxX - window.frame.width)
        origin.y = min(max(origin.y, visible.minY), visible.maxY - window.frame.height)
        window.setFrameOrigin(origin)

        canvas.onChange = { [weak self] image in self?.copy(image) }
        canvas.onSave = { [weak self] in self?.saveAs() }
        canvas.onToolChange = { [weak self] tool in
            self?.toolControl.selectedSegment = tool == .arrow ? 0 : 1
            self?.sizeControl.isHidden = tool == .arrow // S/M/L is for text; arrows size themselves
        }
        canvas.onSizeChange = { [weak self] size in self?.sizeControl.selectedSegment = size.rawValue }

        copy(image) // on the clipboard right away
    }

    func show() {
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(canvas)
    }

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
        sizeControl.selectedSegment = canvas.markSize.rawValue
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

        let line = NSBox(frame: NSRect(x: 0, y: size.height - Self.barHeight, width: size.width, height: 1))
        line.boxType = .separator
        line.autoresizingMask = [.width, .minYMargin]

        canvas.frame = NSRect(x: 0, y: 0, width: size.width, height: size.height - Self.barHeight)
        canvas.autoresizingMask = [.width, .height]

        root.addSubview(canvas)
        root.addSubview(bar)
        root.addSubview(line)
        return root
    }

    private func symbolButton(_ symbol: String, tip: String, action: Selector) -> NSButton {
        let b = NSButton(image: NSImage(systemSymbolName: symbol, accessibilityDescription: tip) ?? NSImage(),
                         target: self, action: action)
        b.toolTip = tip
        return b
    }

    @objc private func toolPicked() { canvas.tool = toolControl.selectedSegment == 0 ? .arrow : .text; refocus() }
    @objc private func sizePicked() { canvas.markSize = MarkSize(rawValue: sizeControl.selectedSegment) ?? .medium; refocus() }
    @objc private func undoPressed() { canvas.undo(nil) }
    @objc private func redoPressed() { canvas.redo(nil) }
    @objc private func savePressed() { canvas.saveImageAs(nil) }

    /// Keeps the keys (A, T, Esc…) going to the picture after a toolbar click, unless text is being typed.
    private func refocus() {
        if !(window.firstResponder is NSTextView) { window.makeFirstResponder(canvas) }
    }

    // MARK: clipboard and files

    private func copy(_ image: CGImage) {
        Clipboard.copy(image, scale: canvas.scale) { [weak self] in self?.flashCopied() }
    }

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
        canvas.commitText() // typed text still makes it onto the clipboard
        return true
    }

    func windowWillClose(_ notification: Notification) {
        onClose?(self)
    }
}
