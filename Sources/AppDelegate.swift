import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private var captureItem: NSMenuItem!
    private let hotKey = HotKey()
    private var shortcut = Shortcut.load()
    private let capturer = Capturer()
    private let editor = EditorController(store: .standard) // the one window; its history is kept on disk
    private var settings: SettingsController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        buildMainMenu()
        buildStatusItem()

        hotKey.action = { [weak self] in self?.capturer.start() }
        let registered = hotKey.register(shortcut)
        editor.shortcutRecorder.shortcut = shortcut
        editor.shortcutRecorder.onTry = { [weak self] new in self?.tryShortcut(new) ?? false }
        editor.shortcutRecorder.onRecording = { [weak self] on in self?.setRecording(on) }
        capturer.onCapture = { [weak self] image, scale, rect, screen in
            self?.openEditor(image: image, scale: scale, near: rect, screen: screen)
        }
        capturer.onCancel = { [weak self] in self?.hideIfIdle() }
        editor.onClose = { [weak self] in self?.hideIfIdle() }

        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--edit"), i + 1 < args.count { // for testing the editor without capturing
            openFile(args[i + 1])
        } else if !UserDefaults.standard.bool(forKey: "welcomed") || !registered || !CGPreflightScreenCaptureAccess() {
            UserDefaults.standard.set(true, forKey: "welcomed")
            showSettings(nil)
            if !registered {
                settings?.show(note: "\(shortcut.display) is taken by another app (Shottr?). Free it there, or pick another.")
            }
        }

        if CGPreflightScreenCaptureAccess() {
            capturer.warmUp()
        } else {
            CGRequestScreenCaptureAccess() // macOS asks once; after that it's in System Settings
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        editor.finishWriting()
    }

    /// Opening the app again (from Applications or the Dock) shows Settings.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showSettings(nil)
        return false
    }

    // MARK: editors

    private func openEditor(image: CGImage, scale: CGFloat, near: CGRect?, screen: NSScreen?) {
        editor.add(image: image, scale: scale, near: near, screen: screen)
    }

    @objc private func showCaptures() { editor.show() }

    private func openFile(_ path: String) {
        guard let data = FileManager.default.contents(atPath: path), let rep = NSBitmapImageRep(data: data),
              let image = rep.cgImage else { return }
        let scale = rep.size.width > 0 ? CGFloat(rep.pixelsWide) / rep.size.width : 1
        openEditor(image: image, scale: scale, near: nil, screen: nil)
    }

    /// With nothing left open, hand the focus back to the app you were in.
    private func hideIfIdle() {
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.editor.window.isVisible, self.settings?.window.isVisible != true else { return }
            NSApp.hide(nil)
        }
    }

    // MARK: menus

    private func buildStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let icon = NSImage(systemSymbolName: "viewfinder", accessibilityDescription: "Snapper5000")
        icon?.isTemplate = true
        statusItem.button?.image = icon

        let menu = NSMenu()
        captureItem = NSMenuItem(title: "Capture Area", action: #selector(captureFromMenu), keyEquivalent: "")
        captureItem.target = self
        menu.addItem(captureItem)
        let historyItem = NSMenuItem(title: "Show Recent Captures", action: #selector(showCaptures), keyEquivalent: "")
        historyItem.target = self
        menu.addItem(historyItem)
        menu.addItem(.separator())
        let settingsItem = NSMenuItem(title: "Settings…", action: #selector(showSettings(_:)), keyEquivalent: "")
        settingsItem.target = self
        menu.addItem(settingsItem)
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit Snapper5000", action: #selector(NSApplication.terminate(_:)), keyEquivalent: ""))
        statusItem.menu = menu
        updateCaptureItem()
    }

    private func updateCaptureItem() {
        captureItem.title = "Capture Area        \(shortcut.display)"
    }

    @objc private func captureFromMenu() {
        // Let the menu fade away first, so it isn't in the picture.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in self?.capturer.start() }
    }

    /// The menu bar while an editor is open, and the keys (⌘Z, ⌘S, ⌘W, ⌘C…) that go with it.
    private func buildMainMenu() {
        let main = NSMenu()
        func submenu(_ title: String) -> NSMenu {
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            let menu = NSMenu(title: title)
            item.submenu = menu
            main.addItem(item)
            return menu
        }
        let app = submenu("Snapper5000")
        app.addItem(withTitle: "Settings…", action: #selector(showSettings(_:)), keyEquivalent: ",").target = self
        app.addItem(.separator())
        app.addItem(withTitle: "Hide Snapper5000", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        app.addItem(withTitle: "Quit Snapper5000", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

        let file = submenu("File")
        file.addItem(withTitle: "Save As…", action: #selector(CanvasView.saveImageAs(_:)), keyEquivalent: "s")
        file.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")

        let edit = submenu("Edit")
        edit.addItem(withTitle: "Undo", action: #selector(CanvasView.undo(_:)), keyEquivalent: "z")
        edit.addItem(withTitle: "Redo", action: #selector(CanvasView.redo(_:)), keyEquivalent: "z")
            .keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")

        NSApp.mainMenu = main
    }

    // MARK: settings

    @objc func showSettings(_ sender: Any?) {
        if settings == nil {
            let s = SettingsController(shortcut: shortcut)
            s.onShortcut = { [weak self] new in self?.tryShortcut(new) ?? false }
            s.onRecording = { [weak self] on in self?.setRecording(on) }
            s.onClose = { [weak self] in self?.hideIfIdle() }
            settings = s
        }
        NSApp.activate(ignoringOtherApps: true)
        settings?.show()
    }
}

extension AppDelegate {
    /// A new capture shortcut, from Settings or the editor's button. False if macOS won't take it.
    func tryShortcut(_ new: Shortcut) -> Bool {
        guard hotKey.register(new) else { return false }
        shortcut = new
        new.save()
        updateCaptureItem()
        editor.shortcutRecorder.shortcut = new
        settings?.shortcutChanged(new)
        return true
    }

    /// While a new shortcut is being typed, the current one is off (so it can be typed in).
    func setRecording(_ on: Bool) {
        if on { hotKey.unregister() } else { hotKey.register(shortcut) }
    }
}

extension AppDelegate: NSMenuItemValidation {
    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        item.action == #selector(showCaptures) ? !editor.captures.isEmpty : true
    }
}
