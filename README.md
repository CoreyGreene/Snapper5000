# Snapper5000

A screenshot tool for the Mac that lives in the menu bar.

1. Press **⌃⌥⇧1** (Control-Option-Shift-1; change it in Settings) and drag a box over the screen.
2. The capture is **on the clipboard right away**. Paste it anywhere.
3. A small editor opens in case you want to mark it up:
   - **Arrow (A):** drag to draw. The arrow picks a color that stands out from what's under it (red on light
     pages, yellow on dark ones, green on red, and so on). When you let go, the marked-up picture is copied again.
   - **Text (T):** drag a box (or just click) and type; the text wraps inside the box. Click outside or press Esc
     to finish, and it's copied again. Double-click text to change it.
   - Arrows size themselves: the longer you drag, the bolder. Shift-drag keeps them straight or at 45°.
   - **S / M / L** (or 1, 2, 3), shown with the Text tool: text size.
   - **⌘Z / ⇧⌘Z** undo and redo, **⌘S** saves a PNG, **Esc** closes.
   - The **⌨ ⌃⌥⇧1** button next to Save As changes the capture shortcut: click it, then press the new one.

4. Every capture goes into the same window. The last 50 line up along its bottom, newest on the left (scroll
   sideways for older ones): click one to go back to it (its arrows and text are kept, and it's copied again). The
   menu bar icon's **Show Recent Captures** reopens the window. The history is saved in
   `~/Library/Application Support/Snapper5000/History`, so it's still there after quitting or restarting the Mac;
   once there are 50, each new capture deletes the oldest.

Esc or a plain click while choosing the area cancels it. Retina captures paste at their on-screen size.

## Build

```bash
./build.sh --install   # builds, puts Snapper5000.app in /Applications, and opens it
./build.sh --test      # builds and runs the self-tests (pictures in build/)
```

Needs Xcode's command line tools. No Xcode project: `build.sh` compiles `Sources/*.swift` with `swiftc`.

To open it at login: tick **Open at login** in Settings, or run `/Applications/Snapper5000.app/Contents/MacOS/Snapper5000 --open-at-login on` (or `off`).

The first time, macOS asks to let Snapper5000 record the screen (System Settings → Privacy & Security →
Screen & System Audio Recording). The app is signed with your Apple Development certificate, so that permission
survives rebuilds. **Open at login** is in Settings (click the menu bar icon, or open the app again).

## Code

| File | What |
|---|---|
| `Sources/AppDelegate.swift` | Menu bar icon, menus, the hotkey, opening editors and Settings |
| `Sources/HotKey.swift` | The shortcut (saved in UserDefaults) and the system-wide hotkey (Carbon, no Accessibility permission) |
| `Sources/Capture.swift` | Freezes every screen (ScreenCaptureKit), the drag-a-box overlay, cropping |
| `Sources/Editor.swift` | The one editor window: toolbar, the history strip, copy on every change, Save As |
| `Sources/History.swift` | Saves the history to disk (pictures, thumbnails, `index.json` with the marks) and reads it back |
| `Sources/Canvas.swift` | Drawing arrows, text boxes, undo |
| `Sources/Marks.swift` | Arrow and text marks and how they're drawn (same code on screen and in the copy) |
| `Sources/Contrast.swift` | Picks the color that stands out from the pixels under a mark |
| `Sources/Output.swift` | Renders the final picture; the clipboard (PNG + TIFF) |
| `Sources/Settings.swift` | Settings window: shortcut recorder, open at login, screen permission |
| `Sources/SelfTest.swift` | `--selftest` (colors, rendering) and `--uitest` (drives the editor with fake mouse and typing) |
| `MakeIcon.swift` | Draws the app icon |
