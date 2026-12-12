import AppKit
import ServiceManagement

/// The one settings window: the shortcut, open at login, and whether macOS lets us see the screen.
@MainActor
final class SettingsController: NSObject, NSWindowDelegate {
    let window: NSWindow
    /// Tries a new shortcut; false if macOS won't take it.
    var onShortcut: ((Shortcut) -> Bool)?
    /// While true, the current shortcut is switched off so it can be typed into the recorder.
    var onRecording: ((Bool) -> Void)?
    var onClose: (() -> Void)?

    private let recorder: ShortcutRecorder
    private let shortcutNote = NSTextField(labelWithString: "")
    private let loginBox = NSButton(checkboxWithTitle: "Open Snapper5000 when I log in", target: nil, action: nil)
    private let loginNote = NSTextField(labelWithString: "")
    private let permissionLabel = NSTextField(labelWithString: "")
    private let permissionButton = NSButton(title: "Open Privacy Settings…", target: nil, action: nil)

    init(shortcut: Shortcut) {
        recorder = ShortcutRecorder(shortcut: shortcut)
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 460, height: 300),
                          styleMask: [.titled, .closable], backing: .buffered, defer: false)
        super.init()
        window.title = "Snapper5000 Settings"
        window.isReleasedWhenClosed = false
        window.delegate = self
        build()
        window.center()
    }

    func show(note: String? = nil) {
        refresh()
        if let note { shortcutNote.stringValue = note }
        window.makeKeyAndOrderFront(nil)
    }

    private func build() {
        recorder.onTry = { [weak self] new in self?.onShortcut?(new) ?? false }
        recorder.onRecording = { [weak self] on in self?.onRecording?(on) }
        recorder.onMessage = { [weak self] text in self?.shortcutNote.stringValue = text }
        let shortcutButton = recorder.button
        shortcutButton.bezelStyle = .rounded
        shortcutButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 200).isActive = true
        shortcutNote.textColor = .secondaryLabelColor
        shortcutNote.font = .systemFont(ofSize: 11)

        loginBox.target = self
        loginBox.action = #selector(toggleLogin)
        loginNote.textColor = .secondaryLabelColor
        loginNote.font = .systemFont(ofSize: 11)

        permissionButton.target = self
        permissionButton.action = #selector(openPrivacy)

        let grid = NSGridView(views: [
            [label("Capture shortcut:"), shortcutButton],
            [NSGridCell.emptyContentView, shortcutNote],
            [label("Screen access:"), stack([permissionLabel, permissionButton])],
            [NSGridCell.emptyContentView, loginBox],
            [NSGridCell.emptyContentView, loginNote],
        ])
        grid.column(at: 0).xPlacement = .trailing
        grid.rowAlignment = .firstBaseline
        grid.rowSpacing = 8
        grid.columnSpacing = 10

        let help = NSTextField(wrappingLabelWithString: """
        Press the shortcut, then drag over any part of the screen. It's copied right away, and a small editor opens:
        • Arrow (A): drag to draw one. It picks a color that stands out, and copies again when you let go.
        • Text (T): drag a box (or click) and type. Click outside or press Esc to finish; it copies again.
        • ⌘Z undoes, ⌘S saves a file, Esc closes the editor.
        """)
        help.textColor = .secondaryLabelColor
        help.font = .systemFont(ofSize: 12)
        help.preferredMaxLayoutWidth = 420

        let all = NSStackView(views: [grid, help])
        all.orientation = .vertical
        all.alignment = .leading
        all.spacing = 18
        all.edgeInsets = NSEdgeInsets(top: 20, left: 20, bottom: 20, right: 20)
        window.contentView = all
        window.setContentSize(all.fittingSize)
    }

    private func label(_ text: String) -> NSTextField { NSTextField(labelWithString: text) }

    private func stack(_ views: [NSView]) -> NSStackView {
        let s = NSStackView(views: views)
        s.orientation = .horizontal
        s.spacing = 8
        return s
    }

    private func refresh() {
        let allowed = CGPreflightScreenCaptureAccess()
        permissionLabel.stringValue = allowed ? "Allowed ✓" : "Not allowed yet"
        permissionLabel.textColor = allowed ? .labelColor : .systemRed
        permissionButton.isHidden = allowed
        let status = SMAppService.mainApp.status
        loginBox.state = status == .enabled ? .on : .off
        loginNote.stringValue = status == .requiresApproval
            ? "Approve it in System Settings → General → Login Items." : ""
    }

    func windowDidBecomeKey(_ notification: Notification) { refresh() }

    func windowWillClose(_ notification: Notification) {
        recorder.stop()
        onClose?()
    }

    // MARK: shortcut

    /// The shortcut was changed somewhere else (the editor's button).
    func shortcutChanged(_ new: Shortcut) { recorder.shortcut = new }

    // MARK: login and privacy

    @objc private func toggleLogin() {
        do {
            if loginBox.state == .on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            loginNote.stringValue = error.localizedDescription
            loginBox.state = SMAppService.mainApp.status == .enabled ? .on : .off
            return
        }
        refresh()
    }

    @objc private func openPrivacy() {
        if !CGPreflightScreenCaptureAccess() { CGRequestScreenCaptureAccess() }
        Permission.openSettings()
    }
}
