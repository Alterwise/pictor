<p align="center"><img src="docs/images/icon.png" width="128" alt="Pictor icon"></p>

<h1 align="center">Pictor</h1>

<p align="center">A macOS menu bar tool to capture, annotate in place and pin screenshots, one shortcut away.</p>

<p align="center"><a href="README.md">中文</a> · English</p>

---

Pictor is an original tool inspired by common macOS screenshot apps. Its name, icon and interface are its own, and it only uses Apple frameworks (ScreenCaptureKit, Vision, AppKit, SwiftUI and friends), with no third-party dependencies. The interface comes in English and Chinese, follows your system language, and can be switched in Settings.

## Features

Pictor is built in four stages. This version finishes **stage 2**. Features from later stages are dimmed in the menu with a “Stage N” badge and don’t take any shortcut.

| Stage | Features | Status |
|---|---|---|
| 1 | Area, window and full screen capture; previous area, preset size, quick capture; in-place annotation (14 tools); pins; corner thumbnail | Done |
| 2 | Text recognition, Chinese ↔ English translation, QR codes, auto redact; color picker, delayed capture; capture history with text search | Done |
| 3 | Screen recording (MP4 / GIF, system audio and microphone), click highlights, key display, trimming; audio recording; drawing on screen | In progress |
| 4 | Scrolling capture; beautify; device frames; compare and measure | Not started |

### Capture

- Press ⌃A and every screen freezes right away, so menus and tooltips that vanish on the next move can be captured too.
  - Drag to select an area. Windows light up under the pointer; click to pick one. Press ⌘A for the whole screen.
  - A magnifier next to the pointer shows pixels and the color value. Press C to copy it, ⇧C for the other format.
  - After selecting, drag the edges or corners to resize, drag inside to move, or use the arrow keys (⇧ for 10 points).
- ⌃Z picks the window under the pointer: only the window itself, complete even where it’s covered, with the system shadow and a transparent background by default.
- ⌃X captures the previous area again.
- ⌃G shows a fixed-size box that follows the pointer; click to place it. Press Tab for the next size or 1–9 to pick one. Sizes are in image pixels and can be changed in Settings.
- ⌃Q captures the whole screen under the pointer without the toolbar, then copies and saves it.
- Right-click or press Esc to cancel at any time.

### Annotate

Once an area is selected, the toolbar appears next to it and you annotate right there:

Rectangle (R), Ellipse (O), Arrow (A), Line (L), Pen (P), Highlighter (H), Text (T), Counter (N), Pixelate (M), Blur (B), Magnifier (Z), Spotlight (S), Crop (X), Measure (D)

- The letter switches to that tool (not while you’re typing text).
- Each tool remembers its color and width or font size. Rectangles and ellipses can be filled. Pixelate and blur work as a box or a brush.
- Counters number themselves; delete one and the rest renumber.
- Click an annotation to select it, drag to move, drag a handle to resize, press Delete to remove it, double-click text to edit it.
- Hold ⇧ for squares and circles, or to snap lines and arrows to 45°.
- ⌘Z undoes and ⇧⌘Z redoes, including crops.

### When you’re done

| Action | Result |
|---|---|
| Return, or double-click the selection | Copy to the clipboard and save a copy to Pictures/Pictor |
| ⌘C | Copy only, don’t save |
| ⌘S | Save As (pick a place and format) |
| ⌘P | Pin to the screen |

A thumbnail then floats in the bottom-right corner. Drag it into Slack, Finder or Mail, click it to edit again, or hover for Copy, Pin, Show in Finder and Close. It goes away after 5 seconds, but stays while the pointer is over it.

Files are named like “Pictor 2026-12-13 19.30.12.png”. PNG is the default; JPG and HEIC are available in Settings.

### Pins

Pins keep a capture above all windows, handy for comparing:

- Click Pin in the toolbar or press ⌘P. ⌃S pins the image on the clipboard at the pointer (text on the clipboard is turned into an image first).
- Drag to move, scroll to zoom, ⌥-scroll to change opacity, double-click to close. Right-click for Copy, Save As, Edit, Opacity, Actual Size, Close and Close All.
- ⌃H hides every pin; press it again to show them. Pins follow you across Spaces.

## Shortcuts

The defaults follow the ⌃ + letter keys used by common screenshot tools. Each one can be changed, cleared or restored in Settings › Shortcuts.

| Feature | Default | Stage |
|---|---|---|
| Capture Area | ⌃A | 1 |
| Capture Window | ⌃Z | 1 |
| Capture Previous Area | ⌃X | 1 |
| Capture Preset Size | ⌃G | 1 |
| Quick Capture | ⌃Q | 1 |
| Pin Clipboard to Screen | ⌃S | 1 |
| Hide / Show All Pins | ⌃H | 1 |
| Recognize Text | ⌃O | 2 |
| Translate | ⌃T | 2 |
| Pick Color | ⌃⇧C | 2 |
| Capture with Delay | ⌃D | 2 |
| Capture History | ⌃F | 2 |
| Record Screen | ⌃W | 3 |
| Pause / Resume Recording | ⌃P | 3 |
| Record Audio | ⌃E | 3 |
| Draw on Screen | ⌃B | 3 |
| Scrolling Capture | ⌃⇧L | 4 |
| Capture with Frame | ⌃R | 4 |

Note: Pictor takes these ⌃ keys system-wide, so the matching editing keys in Terminal and text fields (⌃A start of line, ⌃E end of line, ⌃R history search, ⌃W delete word and so on) stop working. Pick other keys in Settings if you’d rather keep them.

## Install

Requires macOS 15 or later. Works on Apple silicon and Intel (Intel hasn’t been tested on real hardware).

Build and install locally (needs Xcode):

```bash
./scripts/install.sh
```

This builds a universal binary, signs it and copies it to Applications. It doesn’t launch Pictor afterwards; add `--launch` to open it right away.

The app is ad-hoc signed, and its designated requirement only checks the bundle ID (`io.github.maxiaoyancn.pictor`), so permissions survive updates.

## Permission

The first time you open Pictor, a welcome window appears:

1. Click “Open System Settings”.
2. In Privacy & Security › Screen & System Audio Recording, turn on Pictor.
3. Come back to the welcome window. When it says “Ready”, you’re set. If the switch is on but the window still waits, click “Reopen Pictor”.

Without the permission Pictor doesn’t register shortcuts, so it never takes keys away from other apps for nothing. If the permission gets stuck, reset it in Terminal:

```bash
tccutil reset ScreenCapture io.github.maxiaoyancn.pictor
```

## FAQ

**What if I also run another screenshot tool?**
If both use the same shortcuts, one key press triggers both. Quit the other tool, or check “Pause Shortcuts” in Pictor’s menu.

**Where are captures saved?**
In Pictures/Pictor by default. Change it in Settings › Saving, where you can also move old files to the Trash or turn on automatic cleanup.

**Does Pictor upload my captures?**
No. Pictor doesn’t use the network; images stay on your Mac.

## Development

```bash
# Unit tests (pure logic: selection and coordinates, annotation document, shortcuts, file names, retention and more)
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test --scratch-path .build-xcode

# Build for this Mac only, for quick runs
PICTOR_NATIVE=1 ./scripts/build-app.sh

# Render the interface to PNG files (no screen recording permission needed)
build/app.noindex/Pictor.app/Contents/MacOS/Pictor --snapshot /tmp/pictor-shots
```

The code has two parts: `Sources/PictorCore` holds the pure logic, which doesn’t depend on AppKit and is written test-first; `Sources/Pictor` is the menu bar app with the interface and system calls. Requirements and the task breakdown are in `docs/spec.md` and `docs/tickets/` (Chinese); self-test notes are in `docs/self-test.md`.

## License

[MIT](LICENSE)

## Contact

Questions, ideas, or just want to say hi? Find me on X: [@neo_yanxiao](https://x.com/neo_yanxiao)

You can also find this in the app: menu bar icon › About Pictor.
