import AppKit

MainActor.assumeIsolated {
    if let i = CommandLine.arguments.firstIndex(of: "--selftest") {
        let out = i + 1 < CommandLine.arguments.count ? CommandLine.arguments[i + 1] : "selftest.png"
        exit(SelfTest.run(writingTo: out) ? 0 : 1)
    }
    let app = NSApplication.shared
    if let i = CommandLine.arguments.firstIndex(of: "--uitest") {
        let out = i + 1 < CommandLine.arguments.count ? CommandLine.arguments[i + 1] : "uitest"
        app.setActivationPolicy(.accessory)
        exit(SelfTest.runEditor(writingTo: out) ? 0 : 1)
    }
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory) // no Dock icon: it lives in the menu bar
    app.run()
}
