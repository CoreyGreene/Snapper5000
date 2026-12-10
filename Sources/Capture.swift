import AppKit
import ScreenCaptureKit

extension NSScreen {
    var displayID: CGDirectDisplayID? {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }
}

/// One screen, frozen the moment the shortcut was pressed.
struct FrozenScreen {
    let screen: NSScreen
    let image: CGImage
    var pixelsPerPoint: CGFloat { CGFloat(image.width) / screen.frame.width }
}

/// Freezes every screen, lets you drag a box on one, and hands back that part of the picture.
@MainActor
final class Capturer {
    /// The cropped picture, its pixels per point, where it was (global screen coordinates) and on which screen.
    var onCapture: ((CGImage, CGFloat, CGRect, NSScreen) -> Void)?
    var onCancel: (() -> Void)?

    private var content: SCShareableContent?
    private var overlays: [OverlayPanel] = []
    private var busy = false

    init() {
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.content = nil }
        }
    }

    /// Looks up the displays ahead of time, so the first capture is quick too.
    func warmUp() {
        Task { content = try? await Self.fetchContent() }
    }

    func start() {
        guard !busy else { return }
        busy = true
        Task {
            do {
                let shots = try await freeze()
                guard !shots.isEmpty else { throw CaptureError.noScreens }
                show(shots)
            } catch {
                busy = false
                Permission.explain(error)
            }
        }
    }

    private enum CaptureError: LocalizedError {
        case noScreens
        var errorDescription: String? { "No screen could be captured." }
    }

    private static func fetchContent() async throws -> SCShareableContent {
        try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
    }

    private func freeze() async throws -> [FrozenScreen] {
        var content: SCShareableContent
        if let cached = self.content { content = cached } else { content = try await Self.fetchContent() }
        var shots: [FrozenScreen] = []
        for screen in NSScreen.screens {
            guard let id = screen.displayID else { continue }
            var display = content.displays.first { $0.displayID == id }
            if display == nil { // the displays changed since we last looked
                content = try await Self.fetchContent()
                display = content.displays.first { $0.displayID == id }
            }
            guard let display else { continue }
            let config = SCStreamConfiguration()
            config.width = Int(screen.frame.width * screen.backingScaleFactor)
            config.height = Int(screen.frame.height * screen.backingScaleFactor)
            config.showsCursor = false
            config.captureResolution = .best
            let filter = SCContentFilter(display: display, excludingWindows: [])
            let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
            shots.append(FrozenScreen(screen: screen, image: image))
        }
        self.content = content
        return shots
    }

    private func show(_ shots: [FrozenScreen]) {
        NSApp.activate(ignoringOtherApps: true)
        let mouse = NSEvent.mouseLocation
        for shot in shots {
            let panel = OverlayPanel(screen: shot.screen)
            let root = NSView(frame: NSRect(origin: .zero, size: shot.screen.frame.size))
            root.wantsLayer = true
            root.layer?.contents = shot.image
            root.layer?.contentsGravity = .resize
            let selection = SelectionView(frame: root.bounds, pixelsPerPoint: shot.pixelsPerPoint)
            selection.autoresizingMask = [.width, .height]
            selection.onFinish = { [weak self] rect in self?.finish(shot, rect) }
            root.addSubview(selection)
            panel.contentView = root
            panel.orderFrontRegardless()
            if shot.screen.frame.contains(mouse) {
                panel.makeKey()
                panel.makeFirstResponder(selection)
                selection.mouse = selection.convert(panel.mouseLocationOutsideOfEventStream, from: nil)
            }
            overlays.append(panel)
        }
        NSCursor.crosshair.set()
    }

    /// `rect` is in the overlay's points, y down; nil means cancelled.
    private func finish(_ shot: FrozenScreen, _ rect: CGRect?) {
        for panel in overlays { panel.orderOut(nil); panel.close() }
        overlays.removeAll()
        busy = false
        guard let rect, let cropped = crop(shot, rect) else { onCancel?(); return }
        let frame = shot.screen.frame
        let global = CGRect(x: frame.minX + rect.minX, y: frame.maxY - rect.maxY, width: rect.width, height: rect.height)
        onCapture?(cropped, shot.pixelsPerPoint, global, shot.screen)
    }

    private func crop(_ shot: FrozenScreen, _ rect: CGRect) -> CGImage? {
        let s = shot.pixelsPerPoint
        let pixels = CGRect(x: rect.minX * s, y: rect.minY * s, width: rect.width * s, height: rect.height * s)
            .integral
            .intersection(CGRect(x: 0, y: 0, width: shot.image.width, height: shot.image.height))
        guard pixels.width >= 1, pixels.height >= 1 else { return nil }
        // Its own copy: a plain crop would keep the whole frozen screen in memory behind it.
        guard let cropped = shot.image.cropping(to: pixels) else { return nil }
        let space = cropped.colorSpace.flatMap { $0.model == .rgb ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)!
        guard let ctx = CGContext(data: nil, width: cropped.width, height: cropped.height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: space, bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return cropped }
        ctx.draw(cropped, in: CGRect(x: 0, y: 0, width: cropped.width, height: cropped.height))
        return ctx.makeImage() ?? cropped
    }
}

/// A borderless panel over a whole screen (menu bar and Dock too) that takes keys without stealing focus.
final class OverlayPanel: NSPanel {
    init(screen: NSScreen) {
        super.init(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = .screenSaver
        isOpaque = true
        backgroundColor = .black
        hasShadow = false
        isMovable = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        acceptsMouseMovedEvents = true
        animationBehavior = .none
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        setFrame(screen.frame, display: false)
    }

    override var canBecomeKey: Bool { true }
}

/// Draws the dimmed screen, the crosshair, and the box being dragged.
final class SelectionView: NSView {
    var onFinish: ((CGRect?) -> Void)?
    var mouse: CGPoint? { didSet { needsDisplay = true } }
    private let pixelsPerPoint: CGFloat
    private var start: CGPoint?
    private var current: CGPoint?

    init(frame: NSRect, pixelsPerPoint: CGFloat) {
        self.pixelsPerPoint = pixelsPerPoint
        super.init(frame: frame)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .cursorUpdate,
                                                               .activeAlways, .inVisibleRect], owner: self))
    }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }
    override func cursorUpdate(with event: NSEvent) { NSCursor.crosshair.set() }

    private func location(_ e: NSEvent) -> CGPoint {
        let p = convert(e.locationInWindow, from: nil)
        return CGPoint(x: min(max(p.x, 0), bounds.width), y: min(max(p.y, 0), bounds.height))
    }

    override func mouseMoved(with e: NSEvent) {
        mouse = location(e)
        NSCursor.crosshair.set()
    }

    override func mouseEntered(with e: NSEvent) { mouse = location(e) }
    override func mouseExited(with e: NSEvent) { if start == nil { mouse = nil } }

    override func mouseDown(with e: NSEvent) {
        window?.makeKey()
        start = location(e)
        current = start
        needsDisplay = true
    }

    override func mouseDragged(with e: NSEvent) {
        current = location(e)
        mouse = current
    }

    override func mouseUp(with e: NSEvent) {
        guard start != nil else { return }
        current = location(e)
        let r = selection
        start = nil
        onFinish?(r.flatMap { $0.width >= 3 && $0.height >= 3 ? $0 : nil }) // a plain click cancels
    }

    override func rightMouseDown(with e: NSEvent) { onFinish?(nil) }

    override func keyDown(with e: NSEvent) {
        if e.keyCode == 53 { onFinish?(nil) } // Esc
    }

    override func cancelOperation(_ sender: Any?) { onFinish?(nil) }

    private var selection: CGRect? {
        guard let s = start, let c = current else { return nil }
        return CGRect(x: min(s.x, c.x), y: min(s.y, c.y), width: abs(s.x - c.x), height: abs(s.y - c.y))
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let r = selection else {
            NSColor(white: 0, alpha: 0.12).setFill()
            bounds.fill()
            if let m = mouse { drawCrosshair(at: m) }
            return
        }
        let dim = NSBezierPath(rect: bounds)
        dim.append(NSBezierPath(rect: r))
        dim.windingRule = .evenOdd
        NSColor(white: 0, alpha: 0.38).setFill()
        dim.fill()

        let border = NSBezierPath(rect: r.insetBy(dx: -0.5, dy: -0.5))
        border.lineWidth = 1
        NSColor(white: 0, alpha: 0.5).setStroke()
        border.stroke()
        let inner = NSBezierPath(rect: r.insetBy(dx: 0.5, dy: 0.5))
        inner.lineWidth = 1
        NSColor.white.setStroke()
        inner.stroke()

        drawSizeLabel(for: r)
    }

    private func drawCrosshair(at m: CGPoint) {
        let x = m.x.rounded(.down) + 0.5, y = m.y.rounded(.down) + 0.5
        let lines = NSBezierPath()
        lines.move(to: NSPoint(x: x, y: 0)); lines.line(to: NSPoint(x: x, y: bounds.height))
        lines.move(to: NSPoint(x: 0, y: y)); lines.line(to: NSPoint(x: bounds.width, y: y))
        lines.lineWidth = 1
        NSColor(white: 0, alpha: 0.35).setStroke()
        lines.stroke()
        lines.setLineDash([4, 4], count: 2, phase: 0)
        NSColor(white: 1, alpha: 0.7).setStroke()
        lines.stroke()
    }

    private func drawSizeLabel(for r: CGRect) {
        let text = "\(Int((r.width * pixelsPerPoint).rounded())) × \(Int((r.height * pixelsPerPoint).rounded()))"
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium), .foregroundColor: NSColor.white,
        ]
        let s = NSAttributedString(string: text, attributes: attrs)
        let size = s.size()
        var pill = CGRect(x: r.maxX - size.width - 12, y: r.maxY + 6, width: size.width + 12, height: size.height + 6)
        if pill.maxY > bounds.height - 4 { pill.origin.y = r.maxY - pill.height - 6 } // no room below: inside
        pill.origin.x = max(4, min(pill.minX, bounds.width - pill.width - 4))
        NSColor(white: 0, alpha: 0.75).setFill()
        NSBezierPath(roundedRect: pill, xRadius: 5, yRadius: 5).fill()
        s.draw(at: CGPoint(x: pill.minX + 6, y: pill.minY + 3))
    }
}

enum Permission {
    @MainActor
    static func explain(_ error: Error) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        if CGPreflightScreenCaptureAccess() {
            alert.messageText = "Snapper5000 couldn't capture the screen"
            alert.informativeText = error.localizedDescription
            alert.addButton(withTitle: "OK")
            alert.runModal()
            return
        }
        alert.messageText = "Snapper5000 needs to see the screen"
        alert.informativeText = """
        Turn on Snapper5000 in System Settings → Privacy & Security → Screen & System Audio Recording.

        If it's already on, quit Snapper5000 (menu bar icon → Quit) and open it again.
        """
        alert.addButton(withTitle: "Open System Settings")
        alert.addButton(withTitle: "Not Now")
        if alert.runModal() == .alertFirstButtonReturn { openSettings() }
    }

    static func openSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }
}
