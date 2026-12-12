# Snapper5000 for Windows: handoff

This document is everything a new Claude Code session on Windows needs to rebuild **Snapper5000**, a screenshot tool
that already exists for the Mac, as a native Windows app. The Mac code isn't needed: section A to D below describe
every behavior and number. (They're copied from the Mac repo's `CLAUDE.md`, 2026-12-10. The Mac code is in
`~/Documents/repos/Snapper5000` on the Mac.)

## For you (the person): how to start it

1. On the Windows PC, install the **Claude desktop app**, sign in, and open the **Code** tab.
2. Pick a folder for the session to work in, e.g. `C:\Users\<you>\source\repos` (make it if needed).
3. Start a new session and paste the prompt below, with this whole file attached (drag it in) or pasted after it.
4. It will ask before installing the .NET 8 SDK and before turning on start-at-login. When it's done, press
   **Ctrl+Alt+Shift+1** and drag a box.

## The prompt to paste

```
Build Snapper5000 for Windows: a screenshot tool I already use on my Mac. The attached WINDOWS-HANDOFF.md is the
full spec: every behavior, color, size and file format. Read all of it before writing code, and match it exactly
unless it says Windows does something differently.

- C# on .NET 8 with WPF: one project, published as a single self-contained .exe (no installer, no .NET needed to
  run it). Ask me before installing anything (e.g. the .NET 8 SDK with winget).
- Make a new git repo, Snapper5000-Windows, in this folder. Commit as you go. Don't push it anywhere.
- This is my son's PC: keep everything in this Windows account (%LOCALAPPDATA%, HKCU), nothing machine-wide.
- Build it in stages, and make each one work before the next:
  1. Tray icon, the Ctrl+Alt+Shift+1 hotkey, freezing every monitor, the drag-a-box overlay, the crop on the
     clipboard (PNG + DIB).
  2. The editor window with arrows (shape, width from length, auto color).
  3. Text boxes (drag or click, wrap, grow, outline, re-edit).
  4. Undo/redo, the history strip, the history saved to disk (50 max).
  5. Settings (shortcut recorder, start at login), Save As, the app icon.
- Test it yourself, the way the Mac version was tested: a --selftest mode (the color-picking checks: red / yellow /
  green over the white, dark and red panels) and a --uitest mode that drives the editor with fake mouse and key
  input and saves screenshots of the window, which you look at. Also run the real app and check it by screenshot.
- At the end: publish the .exe to %LOCALAPPDATA%\Programs\Snapper5000, put a shortcut on the desktop, and (ask me
  first) turn on start at login. Tell me what you tested and what you couldn't.
```

## Decisions for Windows

These settle the choices the spec leaves open, so the session doesn't have to guess.

- **Language and UI:** C# / .NET 8 / WPF. One drawing routine (a WPF `DrawingContext`) draws the marks both on
  screen and into the final `RenderTargetBitmap` (rendered at 96 × scale DPI), so they always match (rule 2). Text
  is measured and drawn with the same `FormattedText` (`MaxTextWidth` = the box width), so it wraps identically.
- **Font:** Segoe UI Bold at 16 / 22 / 32 points (the Mac uses the system font, bold).
- **DPI:** the app manifest declares **PerMonitorV2** DPI awareness. Each capture stores its monitor's scale
  (DPI ÷ 96); marks are in image points (pixels ÷ scale), exactly as on the Mac.
- **Capture:** grab every monitor's full pixels *before* showing anything (GDI `BitBlt` from the screen DC per
  monitor is fine; no cursor). Then one borderless, topmost overlay window per monitor showing its still.
- **Hotkey:** `RegisterHotKey` on a hidden message-only window. Default **Ctrl+Alt+Shift+1**. Shown as
  "Ctrl+Alt+Shift+1" (Windows naming), not the Mac symbols. A new shortcut needs Ctrl, Alt or Win, or is an F-key.
- **Tray:** a notification-area icon (the app icon) with the same menu: Capture Area (shows the shortcut), Show
  Recent Captures, Settings…, Quit Snapper5000. No taskbar button except while the editor or Settings is open.
  Single instance (named mutex); starting it again opens Settings.
- **Keys:** wherever the spec says ⌘, use Ctrl (Ctrl+Z, Ctrl+Y and Ctrl+Shift+Z for redo, Ctrl+C, Ctrl+S, Ctrl+W).
- **Clipboard:** PNG (registered format "PNG", with a pHYs chunk at 96 × scale DPI) **and** `CF_DIB`, set together.
  Encode off the UI thread with the generation number rule from section C.
- **Files:** settings in `%LOCALAPPDATA%\Snapper5000\settings.json`; history in `%LOCALAPPDATA%\Snapper5000\History\`
  with the same `index.json` / `<id>.png` / `<id>-thumb.png` layout and rules as section C.
- **Start at login:** `HKCU\Software\Microsoft\Windows\CurrentVersion\Run`, value `Snapper5000` = the .exe's path.
  A checkbox in Settings, as on the Mac.
- **No permission step:** Windows needs no screen-recording permission, so Settings has no "Screen access" row and
  there's no permission alert.
- **Focus:** when the editor closes and nothing of the app is visible, give focus back to the window that was in
  front before the capture (remember it with `GetForegroundWindow` when the hotkey fires).
- **Icon:** draw it in code from the description in section C ("App icon") and save it as a multi-size `.ico`.

---

## A. The rules that define the app

These are the product decisions. Keep them on any platform.

1. **Capture → clipboard with no extra steps.** When the box is drawn, the cropped picture goes onto the clipboard
   right away. It is copied *again* after every finished change: an arrow is let go, a text box is finished, undo,
   redo, or picking an older capture from the history. Never add a "Copy" step between capture and clipboard.
2. **What you see is what you paste.** Marks are stored in *image points* (pixels ÷ the screen's scale factor, origin
   top-left, y down). One drawing routine draws them both on screen and into the final picture, so the two match exactly.
   Text wraps on screen exactly as it will in the pasted picture.
3. **Retina captures paste at their on-screen size.** The picture keeps its full pixel resolution, but it's labeled
   with its size in points (pixels ÷ scale), so a 2× capture pastes at the size it was on screen.
4. **One editor window.** Every capture goes into the same window; it doesn't open a new one each time.
5. **Marks pick their own color** so they stand out from whatever is under them (red on light pages, yellow on dark
   ones, green on red, and so on).
6. **Arrows size themselves** from their length. S/M/L sizes are only for text.
7. **The history survives quitting and restarting.** The last 50 captures are kept on disk with their marks, which
   stay editable. Once there are 50, each new capture deletes the oldest.
8. It's a background utility: no Dock/taskbar icon, just a menu bar (tray) icon.

---

## B. What the user sees

### Menu bar icon
A template "viewfinder" symbol. Its menu:
- **Capture Area      ⌃⌥⇧1** (shows the current shortcut). Waits 0.25 s before starting so the menu has faded
  and isn't in the picture.
- **Show Recent Captures**: opens the editor. Disabled when the history is empty. After a restart, it opens on the
  newest capture.
- **Settings…**
- **Quit Snapper5000**

Opening the app again (double-clicking it in Applications) shows Settings.

### First launch
If the user hasn't been welcomed yet (a `welcomed` flag in settings), or the shortcut couldn't be registered, or
screen access isn't granted, Settings opens. If the shortcut couldn't be registered, Settings shows:
"⌃⌥⇧1 is taken by another app (Shottr?). Free it there, or pick another." If screen access isn't granted, it asks
macOS for it once; after that the user has to turn it on in System Settings.

### Capturing
1. The user presses the shortcut (default **Control-Option-Shift-1**).
2. **Every screen is frozen**: a full-resolution still of each display is taken *first*, before anything is shown,
   so menus, tooltips and hover states are captured as they were.
3. A borderless window covers each screen (above everything, menu bar and Dock included) showing that frozen still.
   Nothing on the real screen changes under it.
   - Before dragging: the still is dimmed slightly (black at 12% opacity) and a full-screen **crosshair** follows the
     mouse: one vertical and one horizontal 1 px line through the cursor, drawn as a dark line (black 35%) with a
     white dashed line on top (white 70%, dash 4 on / 4 off). The cursor is a crosshair.
   - While dragging: everything *outside* the box is dimmed (black 38%); inside is undimmed. The box has a 1 px
     dark border outside (black 50%) and a 1 px white border inside. A **size label** ("1280 × 720", in *pixels*,
     monospaced digits, 12 pt, white on a black 75% rounded pill, radius 5) sits under the box's bottom-right corner,
     or inside the box if there's no room below.
4. Letting go finishes it. **Esc, right-click, or a plain click** (a box under 3 × 3 points) cancels.
5. The box is cropped out of the frozen still at full pixel resolution. The crop is copied into its own buffer, so
   the whole frozen screen isn't kept in memory behind it.
6. The editor opens with it, and it's already on the clipboard.

### The editor window
```
┌──────────────────────────────────────────────────────────────┐
│ [↗ Arrow | Aa Text] [S M L] [↶] [↷]  ✓ Copied [⌨ ⌃⌥⇧1] [Save As…] │  toolbar, 44 pt tall
├──────────────────────────────────────────────────────────────┤
│                                                              │
│                 the picture, centered,                       │
│           actual size or smaller to fit (12 pt pad)          │
│                                                              │
├──────────────────────────────────────────────────────────────┤
│ [newest] [ ] [ ] [ ] [ ] …  ← scrolls sideways →   [oldest]   │  history strip, 80 pt tall
└──────────────────────────────────────────────────────────────┘
```
- Title: "Snapper5000 — 1280 × 720" (pixel size).
- Minimum content size 660 pt wide (the toolbar's width) and 260 pt tall (180 + the 80 pt strip). Resizable.
  The toolbar must never be wider than the window: if it is, the picture area gets resized, which finishes any
  text being typed. So the note label ("✓ Copied" etc.) truncates rather than pushing the window wider.
- **Placement for a new capture:** the window is sized so the picture shows at actual size, or smaller to fit 85%
  of the screen's usable area (toolbar and strip included), and never narrower than 660 pt. It's centered over the
  spot where the capture was taken, then pushed back inside the screen's visible area.
- Closing the window (Esc or ⌘W) only hides it; the history stays. When nothing of the app is visible any more,
  the app hides itself, so focus goes back to the app you were in.
- **"✓ Copied"** appears in the toolbar each time a copy lands on the clipboard (secondary text color, 12 pt medium),
  stays 1.4 s, then fades out over 0.4 s. A newer copy restarts the timer.

### Toolbar
- **Arrow / Text** (segmented). Tooltips: "Arrow (A): drag to draw", "Text (T): drag a box, or click, then type".
- **S / M / L** (segmented, 28 pt per segment): text size. **Only shown while the Text tool is selected.** Keys 1, 2, 3.
  The choice is remembered across launches.
- **Undo** (↶, ⌘Z) and **Redo** (↷, ⇧⌘Z).
- **Capture shortcut** (⌨ ⌃⌥⇧1), just left of Save As: shows the current shortcut. Click it and it says
  "Press a shortcut…" (with "Esc cancels" in the note spot); press the new combination and it's saved, the hotkey
  switches over, and the note says "Saved." (or "macOS wouldn't take X. Try another."). Click again or Esc to cancel.
  While it's listening the old hotkey is off, and keys go to it, not the picture. It's the same recorder as in
  Settings (`ShortcutRecorder`), and both always show the same shortcut.
- **Save As…** (⌘S): a save dialog for a PNG named `Snapper5000 2026-12-10 at 14.03.22.png`. It starts in the
  folder last saved to (remembered), or the Desktop.
- After clicking any toolbar control, keyboard focus goes back to the picture (unless text is being typed), so A, T,
  1/2/3 and Esc keep working.

### Keys in the editor
| Key | Does |
|---|---|
| A | Arrow tool |
| T | Text tool |
| 1 / 2 / 3 | Small / medium / large text |
| ⌘Z / ⇧⌘Z | Undo / redo (while typing: undo/redo the typing first) |
| ⌘C | Copy the picture again |
| ⌘S | Save As |
| Esc | While typing: finish the text. Otherwise: close the window. |
| ⌘W | Close the window |
| Shift while dragging an arrow | Snap to 0°, 45°, 90°… |

### Drawing arrows
- Drag anywhere with the Arrow tool. The arrow follows the mouse live and **picks its color live** as you drag.
- Released shorter than 4 points: thrown away.
- With Shift: the angle snaps to the nearest multiple of 45°, keeping the length.
- **Width from length:** `width = clamp(2.5 + length × 0.03, 3, 12)` points. About 5 pt at 100 pt long, capped at 12.
- On release, the arrow becomes a mark (undoable) and the picture is copied.

### Arrow shape
A single filled polygon, from the tail (`from`) to the tip (`to`), in image points:
```
u = unit vector from → to,   n = (-u.y, u.x)   (across the arrow)
w = width
headLength = min(max(w × 3.6, 12), length × 0.7)
headHalf   = headLength × 0.5
shaftHalf  = w × 0.5
tailHalf   = w × 0.22          (the shaft tapers: thinner at the tail)
b = to − u × headLength         (where the head starts)

points, in order:
  from + n×tailHalf → b + n×shaftHalf → b + n×headHalf → to
  → b − n×headHalf → b − n×shaftHalf → from − n×tailHalf → close
```
Drawn as: stroke the outline first with the style's outline color, line width `max(2, w × 0.45)`, round joins (half of
that stroke shows outside the fill); then fill with the style's fill color on top.

### Typing text
- With the Text tool, **drag a box** to set where the text goes and how wide it wraps; or **click** (a box under
  16 pt wide). A click makes a one-line box starting at the click, vertically centered on it,
  `clamp(picture width − x − 4, 120, 320)` pt wide.
- A typing box appears: no background, plain text, no smart quotes/dashes. A dashed rectangle is drawn around it
  (white 90% under a black 85% dash, 4 on / 3 off, 5 × 4 pt outside the box). The box **grows downward** as the text
  needs more lines, measured exactly the way the final picture measures text.
- While typing, the text shows in its fill color with a soft glow (2 pt blur, in the outline color) standing in for
  the outline. The caret is the fill color.
- **Finish** by clicking outside the box, pressing Esc, switching tools, changing the window size, saving or closing.
  Trailing whitespace is trimmed. Empty text is discarded. Otherwise it becomes a text mark (undoable) and the
  picture is copied.
- **Edit existing text:** double-click it (with either tool), or single-click it with the Text tool. It's hidden
  from the picture while it's retyped. Finishing with no change does nothing; clearing it deletes the mark.
- The color for text is picked once, from what's under the box, when the box is made.

### Text look
- Font: system font, **bold**. Sizes: S = 16, M = 22 (default), L = 32 points.
- Word-wrapped inside the box's width. The box's height is set to the text's measured height (at least one line).
- Drawn twice: first with a stroke in the outline color, stroke width `max(1.5, fontSize × 0.1)` points (half of it
  falls outside each letter), then filled letters in the fill color on top.

### Undo
- The canvas keeps a stack of previous mark lists. Every change (add arrow, add/edit/delete text) pushes the old list
  and clears redo. Undo/redo swap whole lists and copy the picture again. Undo with nothing left beeps.
- While typing, undo/redo act on the typing first; if there's nothing to undo in the typing, the text is finished and
  then the last change is undone.
- Undo history is per capture and lasts while the app runs. It is **not** saved to disk; the marks are.

### History strip
- Thumbnails 96 × 60 pt, 8 pt apart, 10 pt side margins, **newest on the left**, scrolling sideways when there are
  more than fit. Each thumbnail: corner radius 5, background black 25%, picture inset 3 pt and scaled down to fit,
  border 1 pt in the separator color; the current one has a 2.5 pt border in the accent color. Pointing-hand cursor.
- Tooltip: date and time taken · pixel size.
- **Click one** to go back to it: it opens with its marks as left, and it's copied again. You can keep drawing on it.
- The thumbnail updates to show the marks after each change.
- When a new capture comes in, the strip scrolls back to the start (newest).
- The thumbnail is a small copy (2× its displayed size, for Retina), so the history doesn't hold a second full-size
  picture.

### Settings window
"Snapper5000 Settings", not resizable:
- **Capture shortcut:** a button showing the shortcut (e.g. ⌃⌥⇧1), the same recorder as the editor's. Click it,
  then type the new one. While
  recording, the current shortcut is switched off so it can be typed. It needs ⌘, ⌃ or ⌥ with a key (so it can't
  steal plain typing), unless it's an F-key (F1–F20). Esc cancels. If the system refuses it: "macOS wouldn't take X.
  Try another." On success: "Saved."
- **Screen access:** "Allowed ✓", or "Not allowed yet" in red with an **Open Privacy Settings…** button.
  Re-checked each time the window comes to the front.
- **Open Snapper5000 when I log in** checkbox (uses the system login-items service). If the system wants approval
  first, a note says where.
- A short help text explaining capture, arrows, text, ⌘Z, ⌘S and Esc.

### Errors
If the screen can't be captured: if permission is the problem, an alert says how to turn it on in System Settings →
Privacy & Security → Screen & System Audio Recording, with a button that opens that page; otherwise the error is shown.

---

## C. How it works inside

### Units and coordinates
- The captured picture is stored at **full pixel resolution** (`base`), with its **scale** (pixels per point; 2 on
  Retina, 1 on a normal display).
- `size` (in points) = pixels ÷ scale.
- **Marks are in image points, origin top-left, y down.** On screen they're mapped through the current zoom; in the
  final picture they're drawn into a context scaled by `scale`. Same drawing code both ways.

### Final picture (`Output.render`)
Make a 32-bit bitmap the size of `base` (in its color space if RGB, else sRGB), draw `base`, then flip to y-down,
scale by `scale`, and draw every mark in order. With no marks, `base` itself is the result.

### Clipboard (`Clipboard.copy`)
- Writes **PNG and TIFF** (LZW) of the final picture, with the bitmap's size set to points so it pastes at
  on-screen size.
- Encoding runs off the main thread. Each copy gets a generation number; if a newer copy starts before an older one
  finishes, the older one is dropped. Once on the clipboard, it calls back to flash "✓ Copied".
- The UI self-test turns the real clipboard off but still counts copies.

### What's on screen in the editor
- The canvas draws the window background, then the **same render that gets copied** (cached, so text wraps on screen
  exactly as it pastes), scaled into `imageRect` (actual size, or smaller to fit; centered; `zoom` never above 1).
- The arrow being dragged is drawn on top live. The text being retyped is left out of the cached render.
- Caches (the rendered picture and the pixel sampler) are let go when a capture isn't the one showing, to save memory.

### Picking colors (`Contrast`)
1. **Sample what's under the mark** from the captured pixels (never the marks):
   - Arrow: walk along it in steps of `max(1.5, length / 150)` points; at each step take 5 samples across it, at
     −2w, −w, 0, +w, +2w from the center line (w = arrow width).
   - Text: a 25 × 11 grid over the box (24 × 10 divisions, edges included).
2. Convert each sample from sRGB to **CIE Lab** (D65 white; linearize with the standard sRGB curve, then XYZ, then Lab).
3. For each candidate color, compute its distance to every sample. Distance is Euclidean in Lab **with lightness
   counted double**: `sqrt((2ΔL)² + Δa² + Δb²)`, because lightness is what makes a line readable.
4. Score = `0.6 × (the distance at the 20th percentile, i.e. the worst-off fifth) + 0.4 × (mean distance) + bonus`.
   Highest score wins.

| Candidate | sRGB (0–1) | Bonus |
|---|---|---|
| red | 1.00, 0.23, 0.19 | +10 |
| yellow | 1.00, 0.84, 0.04 | +3 |
| cyan | 0.00, 0.87, 1.00 | 0 |
| magenta | 1.00, 0.18, 0.85 | 0 |
| green | 0.20, 0.86, 0.35 | 0 |
| blue | 0.04, 0.50, 1.00 | 0 |

5. **Outline:** if the samples' mean lightness L > 50 (a light background), black at 40%; otherwise white at 85%.
6. With no samples, the fallback style is red with a black 55% outline.

The self-test checks: over white → red; over dark mode (≈ #1F1F21) → not red and not blue (yellow); over a red
button → not red (green).

### Screen capture (`Capturer`)
- Uses ScreenCaptureKit. The list of displays is looked up ahead of time at launch (`warmUp`) so the first capture
  is quick, and looked up again if the displays change.
- On the shortcut: for every screen, capture a full still at `screen size × backing scale factor`, best resolution,
  **no cursor**. Then show one overlay per screen. The overlay under the mouse gets keyboard focus.
- Ignores the shortcut while a capture is already in progress.

### The global hotkey (`HotKey`)
- Registered with Carbon's `RegisterEventHotKey`, which needs **no Accessibility permission**. One hotkey at a time;
  registering a new one drops the old one. Registration can fail if another app holds the same combination.
- The shortcut is saved as JSON in UserDefaults under `shortcut`: `{keyCode, carbonModifiers, keyName}`. Displayed
  in macOS order ⌃⌥⇧⌘ + key name. Special key names: Space, ↩, ⇥, ⌫, ⌦, arrows, ↖ ↘ ⇞ ⇟, F1–F20.

### History on disk (`HistoryStore`)
- Folder: `~/Library/Application Support/Snapper5000/History/`.
  - `index.json`: the list, **newest first**. Each entry:
    ```json
    {"id": "20261210-140322-517-1A2B", "taken": "2026-12-10T14:03:22Z", "scale": 2,
     "width": 1280, "height": 720,
     "marks": [
       {"kind": "arrow", "from": [x, y], "to": [x, y], "width": 6.1,
        "fill": [1, 0.23, 0.19, 1], "outline": [0, 0, 0, 0.4], "styleName": "red"},
       {"kind": "text", "rect": [[x, y], [w, h]], "text": "Look here", "fontSize": 22,
        "fill": [...], "outline": [...], "styleName": "yellow"}
     ]}
    ```
    (Points and rects are in image points. Colors are sRGB components 0–1, RGBA.)
  - `<id>.png`: the picture **as captured, without marks**, full resolution, written once when it's taken.
  - `<id>-thumb.png`: the strip thumbnail **with marks**, rewritten after each change.
- **When things are written:** on a new capture (picture, thumbnail, index); after each change to marks (thumbnail,
  index). Past 50, the oldest entry's two files are deleted. All writes go through **one serial background queue**,
  in order, each written atomically, so the index never names a picture that isn't written yet. On quit, any text
  being typed is finished and the queue is waited on.
- **On launch:** read `index.json`, skip entries whose picture file is missing, keep at most 50. Each entry becomes a
  history item showing its saved thumbnail. **Its full picture isn't read yet**: the canvas is made, and the PNG read,
  the first time that capture is opened. The PNG is read without keeping a decoded copy cached, so 50 restored
  captures don't fill memory. If a picture file has gone missing, a grey stand-in is shown.
- With no thumbnail file, the thumbnail is rendered from the picture and its marks.

### Memory
- New captures in this session are held in memory (picture + marks + undo stack).
- Captures restored from disk hold only their thumbnail and marks until they're opened.
- Only the capture being shown keeps its rendered picture and pixel sampler cached.

### Self-tests
- `--selftest out.png`: no screen access needed. Makes a 900 × 300 picture with white, dark and red panels, picks
  arrow and text colors over each, checks them, and writes the rendered result.
- `--uitest prefix`: drives the real editor with synthetic mouse and key events: two arrows (colors, the longer one
  thicker), the S/M/L control showing only for text, typing and wrapping, undo/redo, double-click to re-edit,
  a second capture in the same window, going back to the first one, the 50 limit, and the history surviving a
  "restart" (a second editor reading the same folder: same ids in the same order, not loaded until opened, old files
  deleted, an arrow coming back and the picture opening at full size). Uses a temporary folder, never the real
  history, and leaves the real clipboard alone. Writes `prefix-1/2/3.png` and `prefix-restored.png`.

### App icon
A rounded tile (macOS icon grid: 824 pt square on 1024, corner 185) with a diagonal gradient from #3A3F9E (top
left) to #15173A (bottom right) and a soft shadow; white viewfinder corners (42 pt rounded strokes, 130 pt arms,
inside a 544 pt square); and the app's arrow shape pointing to the top right.

---

## D. Building the same app for Windows

The behavior above is the spec. Here's how each piece maps onto Windows. Use C# with WPF on .NET 8 (decided above, in
"Decisions for Windows"). Keep the same rules (section A), the same numbers, and the same file layout for the history.

| Mac piece | Windows equivalent |
|---|---|
| Menu bar icon (`NSStatusItem`), no Dock icon | Notification-area (tray) icon (`NotifyIcon`) with a context menu; no taskbar button for the app itself (`ShowInTaskbar = false` on hidden windows). Single instance (a named mutex); starting it again shows Settings. |
| Global hotkey (Carbon `RegisterEventHotKey`) | Win32 `RegisterHotKey` on a hidden message window, handle `WM_HOTKEY`. Same rules: needs Ctrl, Alt or Win, unless it's an F-key. It fails if another app holds the combination, so show the same "taken by another app" note. Pick a default that's free on Windows, e.g. Ctrl+Alt+Shift+1. |
| ScreenCaptureKit freeze of every screen | Capture each monitor first: `Graphics.CopyFromScreen` per monitor, or Windows.Graphics.Capture / DXGI Desktop Duplication for speed and HDR. Make the process **per-monitor DPI aware (v2)** so you get real pixels. Scale = the monitor's DPI ÷ 96. Don't capture the cursor. |
| Overlay panel over each screen | A borderless, topmost window per monitor covering its full bounds (taskbar included), showing the frozen still. Same dim / crosshair / size-label drawing. Esc, right-click or a tiny box cancels. |
| `NSPasteboard` PNG + TIFF | Put **PNG** (`"PNG"` registered format) **and** `CF_DIB`/`CF_DIBV5` on the clipboard so every app can paste it. Encode off the UI thread and drop stale copies (generation number), as here. To paste at on-screen size, write the PNG's DPI (pHYs chunk) as 96 × scale. |
| `CanvasView` (AppKit drawing) | A custom control rendered with Direct2D, WPF `DrawingContext`, or GDI+ / SkiaSharp. Keep one drawing routine for both screen and final bitmap (rule 2). Text: bold Segoe UI at 16/22/32 pt; measure with the same text layout used to render, so wrapping matches. |
| `NSTextView` for typing | A borderless, transparent multi-line `TextBox` over the canvas, sized and styled from the zoom; finish on click outside or Esc. |
| Undo (`UndoManager`) | Same model: a stack of mark lists per capture; the TextBox's own undo while typing. |
| `NSSavePanel` | `SaveFileDialog`, PNG, same default name and remembered folder. |
| UserDefaults | A small JSON settings file in `%LOCALAPPDATA%\Snapper5000\settings.json` (shortcut, text size, last save folder, welcomed flag). |
| History in Application Support | `%LOCALAPPDATA%\Snapper5000\History\` with the same `index.json`, `<id>.png`, `<id>-thumb.png`, same rules (50 max, oldest deleted, writes on one background queue in order, atomic writes (write to a temp file then `File.Replace`/`Move`), flush on exit, pictures loaded only when opened). |
| Open at login (`SMAppService`) | A value under `HKCU\Software\Microsoft\Windows\CurrentVersion\Run`, or a Startup-folder shortcut. |
| Screen Recording permission | None needed on Windows. Drop the permission row from Settings. |
| `--selftest` / `--uitest` | Keep both as command-line modes, or as an xUnit test project that drives the canvas with synthetic input and checks the same things. The color-picking numbers must give the same results (red / yellow / green over the three panels). |

Things to watch on Windows:
- **Mixed-DPI monitors:** every monitor can have its own scale. Store the scale per capture, as the Mac app does.
- **Coordinates:** Windows is already y-down, top-left origin, which matches how marks are stored here.
- **Topmost overlay:** it must cover the taskbar and appear over full-screen apps; capture *before* showing it.
- **Focus:** after closing the editor, give focus back to the app the user was in (the Mac app hides itself to do this).
