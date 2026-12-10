# AGENTS.md

Snapper5000: a Shottr-style screenshot tool for one person's Mac. See README.md for what it does and where the
code is.

- Swift + AppKit, no Xcode project and no packages: `./build.sh` compiles `Sources/*.swift` with `swiftc`
  (`-swift-version 5`, macOS 14+). `./build.sh --test` must pass after a change; `./build.sh --install` replaces
  /Applications/Snapper5000.app and opens it.
- The point of the app: the capture is on the clipboard the moment the box is drawn, and again after every finished
  change (arrow let go, text box finished, undo). Don't add steps between capture and clipboard.
- Marks are stored in image points (pixels ÷ scale, y down) and drawn by `Drawing` both in the editor and in the
  final picture, so the two match. Keep it that way.
- It's an accessory app (`LSUIElement`): no Dock icon, a menu bar icon. Opening it again shows Settings.
- Signed with the Apple Development certificate so the Screen Recording permission survives rebuilds.
- Commit only when the user says so; don't push.
