import AppKit
import ServiceManagement

MainActor.assumeIsolated {
    if let i = CommandLine.arguments.firstIndex(of: "--selftest") {
        let out = i + 1 < CommandLine.arguments.count ? CommandLine.arguments[i + 1] : "selftest.png"
        exit(SelfTest.run(writingTo: out) ? 0 : 1)
    }
    if let i = CommandLine.arguments.firstIndex(of: "--open-at-login") { // on (default) or off; same as the Settings checkbox
        let on = !(i + 1 < CommandLine.arguments.count && CommandLine.arguments[i + 1] == "off")
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            print("Couldn't change it: \(error.localizedDescription)")
            exit(1)
        }
        let status = SMAppService.mainApp.status
        print(status == .enabled ? "Opens at login: yes"
              : status == .requiresApproval ? "Needs approval in System Settings → General → Login Items"
              : "Opens at login: no")
        exit(0)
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
