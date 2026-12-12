import AppKit
import Carbon.HIToolbox

/// The capture shortcut: a key plus modifiers, saved in UserDefaults.
struct Shortcut: Codable, Equatable {
    var keyCode: UInt32
    var carbonModifiers: UInt32
    var keyName: String

    static let standard = Shortcut(keyCode: UInt32(kVK_ANSI_1), carbonModifiers: UInt32(controlKey | optionKey | shiftKey), keyName: "1")

    init(keyCode: UInt32, carbonModifiers: UInt32, keyName: String) {
        self.keyCode = keyCode
        self.carbonModifiers = carbonModifiers
        self.keyName = keyName
    }

    /// A shortcut from a key press. It needs ⌘, ⌃ or ⌥ (so it can't steal plain typing), unless it's an F-key.
    init?(event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        var mods: UInt32 = 0
        if flags.contains(.command) { mods |= UInt32(cmdKey) }
        if flags.contains(.option) { mods |= UInt32(optionKey) }
        if flags.contains(.control) { mods |= UInt32(controlKey) }
        if flags.contains(.shift) { mods |= UInt32(shiftKey) }
        let code = Int(event.keyCode)
        let isFKey = Shortcut.fKeys[code] != nil
        guard isFKey || mods & UInt32(cmdKey | optionKey | controlKey) != 0 else { return nil }
        let name = Shortcut.fKeys[code] ?? Shortcut.specialKeys[code]
            ?? event.characters(byApplyingModifiers: [])?.uppercased() ?? ""
        guard !name.isEmpty, !name.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else { return nil }
        self.init(keyCode: UInt32(code), carbonModifiers: mods, keyName: name)
    }

    static func load() -> Shortcut {
        guard let data = UserDefaults.standard.data(forKey: "shortcut"),
              let saved = try? JSONDecoder().decode(Shortcut.self, from: data) else { return .standard }
        return saved
    }

    func save() {
        UserDefaults.standard.set(try? JSONEncoder().encode(self), forKey: "shortcut")
    }

    /// "⇧⌘1"
    var display: String {
        var s = ""
        if carbonModifiers & UInt32(controlKey) != 0 { s += "⌃" }
        if carbonModifiers & UInt32(optionKey) != 0 { s += "⌥" }
        if carbonModifiers & UInt32(shiftKey) != 0 { s += "⇧" }
        if carbonModifiers & UInt32(cmdKey) != 0 { s += "⌘" }
        return s + keyName
    }

    var cocoaModifiers: NSEvent.ModifierFlags {
        var f: NSEvent.ModifierFlags = []
        if carbonModifiers & UInt32(controlKey) != 0 { f.insert(.control) }
        if carbonModifiers & UInt32(optionKey) != 0 { f.insert(.option) }
        if carbonModifiers & UInt32(shiftKey) != 0 { f.insert(.shift) }
        if carbonModifiers & UInt32(cmdKey) != 0 { f.insert(.command) }
        return f
    }

    private static let fKeys: [Int: String] = [
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6",
        kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12",
        kVK_F13: "F13", kVK_F14: "F14", kVK_F15: "F15", kVK_F16: "F16", kVK_F17: "F17", kVK_F18: "F18",
        kVK_F19: "F19", kVK_F20: "F20",
    ]
    private static let specialKeys: [Int: String] = [
        kVK_Space: "Space", kVK_Return: "↩", kVK_Tab: "⇥", kVK_Delete: "⌫", kVK_ForwardDelete: "⌦",
        kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
        kVK_Home: "↖", kVK_End: "↘", kVK_PageUp: "⇞", kVK_PageDown: "⇟",
    ]
}

/// A system-wide hotkey (Carbon's RegisterEventHotKey: no Accessibility permission needed).
@MainActor
final class HotKey {
    var action: (() -> Void)?
    private var ref: EventHotKeyRef?
    private var handler: EventHandlerRef?

    init() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, userData in
            guard let userData else { return noErr }
            let me = Unmanaged<HotKey>.fromOpaque(userData).takeUnretainedValue()
            MainActor.assumeIsolated { me.action?() }
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &handler)
    }

    /// Registers the shortcut (dropping the old one). False when macOS refuses it.
    @discardableResult
    func register(_ shortcut: Shortcut) -> Bool {
        unregister()
        let id = EventHotKeyID(signature: OSType(0x534E_5052), id: 1) // "SNPR"
        return RegisterEventHotKey(shortcut.keyCode, shortcut.carbonModifiers, id,
                                   GetApplicationEventTarget(), 0, &ref) == noErr
    }

    func unregister() {
        if let ref { UnregisterEventHotKey(ref) }
        ref = nil
    }
}

/// A button that shows the capture shortcut; click it, then type a new one. Used in Settings and the editor.
/// While it's listening, the current shortcut is switched off (`onRecording`) so it can be typed.
@MainActor
final class ShortcutRecorder: NSObject {
    let button: NSButton
    /// Tries a new shortcut; false if macOS won't take it.
    var onTry: ((Shortcut) -> Bool)?
    var onRecording: ((Bool) -> Void)?
    /// What happened, for a note next to the button: "" while listening, "Saved.", or why it didn't work.
    var onMessage: ((String) -> Void)?
    var shortcut: Shortcut { didSet { if monitor == nil { showShortcut() } } }
    var isRecording: Bool { monitor != nil }
    private var monitor: Any?
    private let prefix: String

    /// `prefix` goes before the shortcut on the button (e.g. "Shortcut: ").
    init(shortcut: Shortcut, prefix: String = "") {
        self.shortcut = shortcut
        self.prefix = prefix
        button = NSButton(title: "", target: nil, action: nil)
        super.init()
        button.target = self
        button.action = #selector(clicked)
        showShortcut()
    }

    private func showShortcut() { button.title = prefix + shortcut.display }

    @objc private func clicked() {
        if isRecording { stop() } else { start() }
    }

    func start() {
        guard monitor == nil else { return }
        onRecording?(true)
        button.title = Self.listeningTitle
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            if event.keyCode == 53, event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty {
                self.stop()
                return nil
            }
            guard let new = Shortcut(event: event) else { NSSound.beep(); return nil }
            if self.onTry?(new) == true {
                self.shortcut = new
                self.stop()
                self.onMessage?("Saved.")
            } else {
                self.stop()
                self.onMessage?("macOS wouldn't take \(new.display). Try another.")
            }
            return nil
        }
        onMessage?("Use ⌘, ⌃ or ⌥ with a key (or an F-key). Esc cancels.")
    }

    static let listeningTitle = "Press a shortcut…"

    func stop() {
        guard let monitor else { return }
        NSEvent.removeMonitor(monitor)
        self.monitor = nil
        onMessage?("")
        onRecording?(false)
        showShortcut()
    }
}
