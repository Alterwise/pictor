<p align="center">
  <img src="docs/images/icon.png" width="128" height="128" alt="Pictor icon">
</p>

<h1 align="center">Pictor</h1>

<p align="center">A macOS menu bar tool to capture, annotate in place and pin screenshots, one shortcut away.</p>

<p align="center">
  <a href="https://github.com/Alterwise/pictor/releases/latest"><b>Download ›</b></a>
  &nbsp;&nbsp;&nbsp;&nbsp;
  <a href="#install">How to install ›</a>
  &nbsp;&nbsp;&nbsp;&nbsp;
  <a href="README.md">中文 ›</a>
</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/hero-dark.png">
    <img src="docs/images/hero-light.png" width="100%" alt="An area of a window selected and marked up in place with a rectangle, an arrow, numbered markers and a highlight, with the capture toolbar below">
  </picture>
</p>

<p align="center">
  <sub>Free and open source · About 3 MB · Online only to check for updates, no data collection · Apple silicon and Intel · macOS 15 or later</sub>
</p>

<br>

## Features

Pictor only uses Apple frameworks (ScreenCaptureKit, Vision, AppKit, SwiftUI and friends), with no third-party dependencies. The interface comes in English and Chinese, follows your system language, and can be switched in Settings.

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

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/capture-dark.png">
    <img src="docs/images/capture-light.png" width="100%" alt="Selecting an area of a window: handles around the selection, its pixel size at the top left, and a magnifier next to the pointer showing the pixel grid and color value">
  </picture>
</p>

### Annotate

Once an area is selected, the toolbar appears next to it and you annotate right there:

Rectangle (R), Ellipse (O), Arrow (A), Line (L), Pen (P), Highlighter (H), Text (T), Counter (N), Pixelate (M), Blur (B), Magnifier (Z), Spotlight (S), Crop (X), Measure (D)

- The letter switches to that tool (not while you’re typing text).
- Each tool remembers its color and width or font size. Rectangles and ellipses can be filled. Pixelate and blur work as a box or a brush.
- Arrows taper from a thin tail to a bold head, with five widths that scale the whole arrow (head, thickest and thinnest parts together). Very short arrows shrink as a whole.
- Counters number themselves; delete one and the rest renumber.
- Click an annotation to select it, drag to move, drag a handle to resize, press Delete to remove it, double-click text to edit it.
- Hold ⇧ for squares and circles, or to snap lines and arrows to 45°.
- ⌘Z undoes and ⇧⌘Z redoes, including crops.

<p align="center">
  <img src="docs/images/annotate.jpg" width="100%" alt="All 14 annotation tools on one image: rectangle, ellipse, arrow, line, pen, highlighter, text, counter, mosaic, blur, magnifier, spotlight and measure">
</p>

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

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/pin-dark.png">
    <img src="docs/images/pin-light.png" width="100%" alt="An annotated capture pinned on top of other windows">
  </picture>
</p>

### Screen and audio recording

- ⌃W picks what to record the same way as a capture: drag an area, click a window, or press ⌘A for the whole display. A control bar then offers:
  - MP4 or GIF;
  - system audio and microphone (both off by default);
  - click highlights (a fading circle at each click) and Show Keys (the keys you press, at the bottom of the recording).
- Click Start Recording and a countdown runs (3 seconds by default, 0–10 in Settings). While recording, the menu bar icon turns into a red dot with a timer, and a dashed frame marks the area (it isn’t recorded).
- ⌃P pauses and resumes (Pictor takes this key only while recording); ⌃W or the menu bar stops. Paused time isn’t in the video.
- Recordings go to “Pictures/Pictor/Recordings” with a corner thumbnail. Click it to preview and trim the start and end into a new copy; the original stays. GIFs can be trimmed too.
- MP4 is 30 frames per second by default (60 in Settings) at the display’s native resolution; GIF is 15 frames per second, at most 1280 pixels on the long side.
- A window recording follows that window even when it’s covered or moved (click circles and keys aren’t included then).
- ⌃E records audio: system audio and/or microphone (microphone only by default), saved as m4a in “Pictures/Pictor/Audio”. Press ⌃E again to stop.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/record-dark-en.png">
    <img src="docs/images/record-light-en.png" width="100%" alt="A dashed frame around the recording area with a click highlight and the last keys pressed inside it, and the recording bar below">
  </picture>
</p>

### Drawing on screen

⌃B lets you draw right on the screen without capturing: pen, highlighter, arrow, box and text, picked with a small toolbar along with the color. ⌘Z undoes. Esc or ⌃B again exits and clears everything. Apps underneath can’t be clicked while you draw, and anything you draw shows up in a screen recording.

<p align="center">
  <img src="docs/images/screen-annotate.png" width="60%" alt="The drawing-on-screen toolbar">
</p>

### Scrolling capture

- ⌃⇧L: select an area that scrolls, then scroll down slowly yourself. Pictor adds each newly revealed part to the bottom.
- Already selected an area with ⌃A? Click Scrolling Capture in the toolbar (a frame stretching up and down) to start from that selection; a selected window uses its area on screen. The button is dimmed once you’ve annotated or cropped, since scrolling capture records the screen again and the edits would be lost; undo and it comes back.
- The preview shows the whole long image, shrinking as it grows. Once it would be too small to read, it keeps its width and scrolls along with the newest part, which flashes briefly. Scroll up in the preview to look back; it follows again when new content arrives or you return to the bottom.
- Bars that stay put at the top or bottom (sticky headers, input boxes) appear only once.
- When you scroll too fast to line up, Pictor says so instead of stitching it wrong. Images stop at 30,000 pixels.
- Auto Scroll has Pictor scroll one screen at a time and stop at the end; you can stop it any time. The first time it needs “Device Control and Data Access” (called Accessibility on older macOS).
- Done opens the long image in the annotation toolbar, ready to mark up, copy, save or pin.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/scroll-dark-en.png">
    <img src="docs/images/scroll-light-en.png" width="100%" alt="A scrolling list selected, with the scrolling capture panel next to it showing the whole long image as it grows">
  </picture>
</p>

### Beautify and device frames

- Beautify in the toolbar: background (four gradients, two solid colors, or your own color), padding from 0 to 200 pixels, corner radius, shadow, and ratio (auto, 16:9, 4:3, 1:1), with a live preview. Your settings are remembered.
- ⌃R (or Device Frame in the toolbar) puts the capture in a frame: Mac window, browser, laptop or phone. The frames are generic shapes drawn in lines and blocks of color, and share the background and padding with Beautify.
- Done goes back to the toolbar so you can copy or save.

<p align="center">
  <img src="docs/images/beautify.jpg" width="49%" alt="A capture with a gradient background, rounded corners and a shadow">
  <img src="docs/images/frame-laptop.jpg" width="49%" alt="A capture inside a laptop frame">
</p>

### Compare and measure

In the history window, ⌘-click two images and click Compare: side by side, overlaid with an opacity slider, or a difference view that marks changed pixels in red and shows how much changed. Different sizes line up at the top-left corner. Turn on Measure and drag a box to see its width, height and diagonal in pixels.

<p align="center">
  <img src="docs/images/compare-en.png" width="100%" alt="The compare window showing two captures side by side">
</p>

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

<p align="center">
  <img src="docs/images/shortcuts-en.png" width="60%" alt="The Shortcuts pane in Settings">
</p>

## Install

Requires macOS 15 or later. Works on Apple silicon and Intel (Intel hasn’t been tested on real hardware).

1. Download `Pictor-<version>.zip` from [Releases](https://github.com/Alterwise/pictor/releases/latest), unzip it and move `Pictor.app` to Applications. The `.sha256` file next to it lets you check the download: `shasum -a 256 -c Pictor-<version>.zip.sha256`.
2. macOS blocks it the first time, because the app isn't notarized by Apple (the author has no paid developer account). Click “Open Anyway” near the bottom of System Settings › Privacy & Security, or run this in Terminal:
   ```bash
   xattr -dr com.apple.quarantine /Applications/Pictor.app
   ```
3. On your first capture, follow the welcome window and turn on Pictor under Privacy & Security › Screen & System Audio Recording (other permissions are listed under Permission below).

**Updating**: Pictor tells you when there’s a new version. Click Update and it downloads, checks and installs it, then reopens; no new permission is needed. You can also choose Check for Updates… from the menu at any time. Versions up to 0.1.7 can’t do this, so update once by hand: quit Pictor, replace it in Applications with the new version and open it.

You can also build and install locally (needs Xcode):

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

Other permissions are asked for only when a feature needs them. They’re all in System Settings › Privacy & Security, and Settings › Permissions shows which ones are on:

| Permission | When | Without it |
|---|---|---|
| Microphone | The first time you turn on the microphone for a recording (click Allow) | Only system audio is recorded |
| Input Monitoring | The first time you turn on Show Keys; reopen Pictor afterwards | Keys don’t appear in recordings |
| Device Control and Data Access (Accessibility on older macOS) | The first time you click Auto Scroll | You scroll scrolling captures yourself |

## FAQ

**What if I also run another screenshot tool?**
If both use the same shortcuts, one key press triggers both. Quit the other tool, or check “Pause Shortcuts” in Pictor’s menu.

**Where are captures saved?**
In Pictures/Pictor by default. Change it in Settings › Saving, where you can also move old files to the Trash or turn on automatic cleanup.

**Does Pictor upload my captures?**
No. Images stay on your Mac.

**Does Pictor go online?**
For one thing only: updates. At most once a day Pictor asks GitHub whether there’s a new version, and it downloads the new version from there when you click Update. It sends no device or personal information and has no analytics, and captures and recordings never leave your Mac. To stop it, turn off “Check for updates automatically” in Settings › General; after that Pictor goes online only when you choose Check for Updates…. What exactly is sent is described in [docs/updates.md](docs/updates.md) (Chinese).

## How it works

### Architecture

```mermaid
%%{init: {"flowchart": {"nodeSpacing": 24, "rankSpacing": 36}}}%%
flowchart TB
    subgraph ENTRY["Entry points"]
        direction LR
        HK["Global shortcuts<br/>Carbon hot keys"] ~~~ MENU["Menu bar icon<br/>NSStatusItem"] ~~~ DBG["pictor:// debug URLs<br/>self-test only"]
    end

    subgraph APP["Pictor: menu bar app (UI and system calls)"]
        direction LR
        CAP["Capture<br/>ScreenCapturer"] --> OVL["Overlay, annotation<br/>OverlayWindow<br/>CanvasController"] --> OUT["Export, output<br/>AnnotationRenderer<br/>ImageOutput"] --> AFTER["After capture<br/>thumbnail, pins<br/>history window"]
        REC["Recognition panel<br/>text, QR codes<br/>translation"] ~~~ RECORD["Screen, audio recording<br/>RecordingController<br/>ScreenRecorder"] ~~~ SCROLL["Scrolling capture<br/>ScrollCapture<br/>Controller"] ~~~ BEAU["Beautify, frames<br/>BeautifyRenderer"]
        ANNO["Drawing on screen<br/>ScreenAnnotator"] ~~~ COMP["Compare, measure<br/>CompareWindow"] ~~~ UI["Settings, welcome<br/>SwiftUI"]
    end

    subgraph CORE["PictorCore: pure logic (no AppKit, unit tested)"]
        direction LR
        C1["ScreenLayout<br/>coordinate spaces"] ~~~ C2["SelectionGeometry<br/>selection, handles<br/>window hits"] ~~~ C3["AnnotationDocument<br/>annotations<br/>undo and redo"] ~~~ C4["ShortcutMap<br/>defaults, conflicts<br/>reserved keys"]
        C5["SensitiveDetector<br/>sensitive text"] ~~~ C6["HistoryIndex<br/>Retention, FileNamer<br/>history, retention, names"] ~~~ C7["TextLayout<br/>TranslationDirection<br/>ColorFormat"] ~~~ C8["ScrollStitcher<br/>stitching"]
        C9["RecordingGeometry<br/>PauseTimeline<br/>GifPlan, GifTrim"] ~~~ C10["BeautifyLayout<br/>DeviceFrameLayout<br/>PixelDiff"]
    end

    subgraph SYS["Apple frameworks and system services"]
        direction LR
        F1["ScreenCaptureKit<br/>CoreGraphics"] ~~~ F2["Vision<br/>Translation"] ~~~ F3["AVFoundation, AVKit<br/>Core Image, ImageIO"] ~~~ F4["AppKit, SwiftUI<br/>NSPasteboard<br/>SMAppService"]
    end

    ENTRY --> APP
    APP -- calls --> CORE
    CORE ~~~ SYS
    APP -- calls --> SYS
```

### One area capture, start to finish

```mermaid
%%{init: {"sequence": {"actorMargin": 20, "messageMargin": 28, "width": 120}}}%%
sequenceDiagram
    autonumber
    actor U as You
    participant H as Shortcut
    participant C as Coordinator
    participant S as Capture
    participant O as Overlay
    participant E as Output
    participant A as Thumbnail, history

    U->>H: Press ⌃A
    H->>C: Area capture
    C->>S: Freeze
    S->>S: Read window list first
    S->>S: Capture displays in parallel
    S-->>C: Images, layout, windows
    C->>O: One overlay per display
    U->>O: Drag, or click a window
    opt Clicked a window
        O->>S: Single-window capture
        S-->>O: Complete window image
    end
    U->>O: Annotate, press Return
    O-->>C: Selection, annotations
    C->>E: Crop pixels, draw annotations
    E->>E: Clipboard and file
    E->>A: Show thumbnail
    A->>A: Recognize text, update index
```

### Key ideas

- **Freeze first, then select.** The moment you press the shortcut, ScreenCaptureKit captures every display in parallel at full resolution, and the overlay shows that image edge to edge. Selecting and annotating happen on this still image, so menus and tooltips that vanish on the next mouse move can still be captured. Export crops pixels straight from it; the screen is never captured twice.
- **The overlay doesn't steal focus.** Each display gets an NSPanel with the `.nonactivatingPanel` style at the `.screenSaver` level. It receives keys and clicks without making Pictor the active app, so the app you were using keeps its menus and focus.
- **Three coordinate spaces.** AppKit's global origin is the bottom-left of the main display, CoreGraphics and ScreenCaptureKit use its top-left, and overlay views use each display's own top-left; on Retina, 1 point is 2 pixels. All conversions live in ScreenLayout and SelectionGeometry in Core, with unit tests, so mixed displays with different scale factors line up.
- **Window capture.** The window under the pointer is found with CGWindowList, front to back, using a list read before the overlays appear. The image itself comes from ScreenCaptureKit's single-window filter, `SCContentFilter(desktopIndependentWindow:)`, so parts hidden behind other windows are intact. With the shadow on, Pictor captures a margin around the window and trims it back to the non-transparent pixels, leaving a transparent background around the shadow.
- **Annotations are data, not pixels.** Each annotation is a record in AnnotationDocument; undo and redo store whole snapshots, and deleting a numbered step renumbers the rest. The screen and the export are drawn by the same AnnotationRenderer, so what you see is what you get. Pixelate and blur run once over the whole frozen image with Core Image and are cached; an annotation just reveals that layer through a rectangle or brush path, which keeps dragging smooth.
- **Global shortcuts without Accessibility permission.** Shortcuts are registered with Carbon's RegisterEventHotKey: the system delivers only the registered combinations, so Pictor never listens to all keyboard input. Nothing is registered without Screen Recording permission, for features that haven't shipped, or while Pause Shortcuts is on. When you change a shortcut, ShortcutMap checks for conflicts and reserved system keys (input source switching, Spotlight, system screenshots, common editing keys).
- **Recognition and translation stay on your Mac.** Text comes from Vision's `VNRecognizeTextRequest` (accurate mode; Simplified and Traditional Chinese, English, Japanese, Korean), and TextLayout in Core joins fragments of the same line by position. QR codes come from `VNDetectBarcodesRequest`. Translation uses the system Translation framework on device, Chinese ↔ English only, so macOS needs just those two language packs.
- **Auto redact.** After text recognition, SensitiveDetector finds email addresses, phone numbers, IP addresses and keys with regular expressions, checks the check digit of ID numbers and runs the Luhn check on card numbers to cut false positives, and resolves overlapping matches by priority. Every match becomes a pixelate annotation, undone in one step.
- **History search.** Pictor watches the save folder (DispatchSource); new images get their text recognized in the background with Vision and written to `~/Library/Application Support/Pictor/history-index.json`. Search matches both the text in the image and the date in the file name.
- **Output.** ImageIO encodes PNG, JPG and HEIC (JPG has no alpha channel, so it gets a white background). The clipboard carries both PNG and TIFF so any app can paste it. The thumbnail is a drag source that hands over the real file.
- **Recordings are written as they happen.** The ScreenCaptureKit stream delivers frames, system audio and microphone, and AVAssetWriter writes the MP4 directly (switching to HEVC for very large frames). Pausing drops those frames and shifts later timestamps back (PauseTimeline in Core), so the video shows no gap; when nothing on screen changes there are no new frames, so on stop the last frame is extended to the stop time. System audio and microphone are written as two tracks and mixed into one afterwards, because many players only play the first track.
- **GIFs and trimming.** A GIF is recorded as MP4 first, then GifPlan in Core picks 15 frames per second and shrinks the long side to 1280 pixels, and ImageIO writes it. Frame delays are rounded on the running total (7, 6, 7 hundredths of a second in turn), so the GIF is exactly as long as the video. Trimming an MP4 copies that stretch with AVAssetExportSession without re-encoding; trimming a GIF just keeps a range of frames.
- **Click circles and keys are recorded; the dashed frame isn’t.** An area recording excludes Pictor’s own windows except the click circle, key display and drawing windows, and the filter is updated live when drawing starts or stops mid-recording. Show Keys uses a listen-only keyboard tap (Input Monitoring); clicks come from a global mouse monitor, which needs no permission.
- **Scrolling capture lines up rows.** The area is captured about 10 times a second and each row gets a fingerprint (the moving scroll bar on the right is skipped, and single-color rows count as 0 and are ignored). ScrollStitcher in Core first finds the rows at the top and bottom that stay identical — the fixed bars — then finds how far the middle moved, and adds only the newly revealed rows. If no shift lines up, it reports a mismatch instead of forcing it. Auto Scroll posts pixel-precise scroll events with CGEvent and stops after two steps with nothing new.
- **Beautify, frames and compare do their layout in Core.** Canvas size, image position and the screen area of each frame come from BeautifyLayout and DeviceFrameLayout, which have hand-checked unit tests; the app just draws to that layout, with the same drawing code for preview and export (the preview uses a smaller copy so it stays quick). Compare turns both images into RGBA pixels, and PixelDiff compares them aligned at the top-left, marking a pixel red when any channel differs by more than the tolerance.
- **Updates keep the permission.** The app is ad-hoc signed with a designated requirement that only checks the bundle ID. macOS ties privacy permissions to the designated requirement, so Screen Recording permission survives a rebuild and reinstall.
- **Updates must be signed.** Each release comes with a manifest signed with Ed25519 that lists the version, download size and SHA-256; the public key is built into the app and checked with CryptoKit. Only higher versions install, and the download address and every redirect must be on GitHub. After unpacking, the bundle ID and code signature are checked too; only then do the old and new versions swap places (a single step on APFS), and if the new version doesn't open, the old one comes back. Details, releasing and key handling are in [docs/updates.md](docs/updates.md) (Chinese).
- **Apple frameworks only.** No third-party dependencies and no Xcode project: the whole thing is one Swift package, and a script assembles the executable into an .app, builds it as a universal binary and signs it.

### Code layout

| Path | What's there |
|---|---|
| `Sources/PictorCore` | Pure logic (Swift 6 language mode): shortcut table, screen coordinates and selection geometry, annotation document, toolbar placement, file names, retention, sensitive text detection, line joining, translation direction and language pack progress, color formats, history index, recording area and pause timeline, GIF frame plan and trimming, key display, scroll stitching, beautify and frame layout, pixel compare |
| `Sources/Pictor` | The menu bar app (AppKit + SwiftUI): capture, overlay and toolbar, annotation drawing, output, pins, thumbnail, recognition panel, history window, screen and audio recording, preview and trimming, drawing on screen, scrolling capture, beautify and frames, compare window, settings, welcome window |
| `Sources/AppUpdater` | Checking for and installing updates (the same code as in Tessera); switches and the public key are in `Sources/Pictor/Updates.swift` |
| `Sources/UpdateSigner` | Release tool, not part of the app: creates the signing key and signs the update manifest |
| `Tests/PictorCoreTests` | Unit tests for Core (Swift Testing) |
| `Tests/PictorTests` | Pixel tests for drawn annotations (redaction, magnifier) |
| `Tests/AppUpdaterTests` | Updates: signatures, version comparison, unpacking, downloads, replacing and rolling back |
| `Resources` | Info.plist, icon, Chinese and English strings |
| `scripts` | Build and bundle, install, the update signing key and end-to-end update test, privacy check, package check before a release, icon generation |
| `docs` | Spec, tickets, self-test notes, updates and key handling (in Chinese) |

## Development

```bash
# Unit tests (pure logic: selection and coordinates, annotation document, shortcuts, file names, retention and more)
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test --scratch-path .build-xcode

# Test updating end to end (a real update in a temporary folder; the installed app isn't touched)
./scripts/test-update.sh

# Build for this Mac only, for quick runs
PICTOR_NATIVE=1 ./scripts/build-app.sh

# Render the interface to PNG files (no screen recording permission needed)
build/app.noindex/Pictor.app/Contents/MacOS/Pictor --snapshot /tmp/pictor-shots
```

The README images are rendered the same way: their file names start with `readme-`, with a drawn mock window behind Pictor's real interface. Add `-AppleLanguages '(en)'` for English and `-AppleLanguages '(zh-Hans)'` for Chinese.

The code has two parts: `Sources/PictorCore` holds the pure logic, which doesn’t depend on AppKit and is written test-first; `Sources/Pictor` is the menu bar app with the interface and system calls. Requirements and the task breakdown are in `docs/spec.md` and `docs/tickets/` (Chinese); self-test notes are in `docs/self-test.md`.

## License

[MIT](LICENSE)

## Contact

Questions, ideas, or just want to say hi? Find me on X: [@neo_yanxiao](https://x.com/neo_yanxiao)

You can also find this in the app: menu bar icon › About Pictor.

## More apps

- [Tessera](https://github.com/Alterwise/tessera): snap windows into halves, thirds and sixths with a shortcut or a drag.

See everything at [Alterwise](https://github.com/Alterwise).
