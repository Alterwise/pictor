import AppKit
import PictorCore
import ScreenCaptureKit
import SwiftUI

/// 录制中菜单栏显示的东西：录了多久、是否暂停、录的是屏幕还是声音。
struct RecordingIndicator {
    enum Kind { case screen, audio }
    let kind: Kind
    let elapsed: Double
    let paused: Bool
}

/// 能当键盘焦点的无边框面板（控制条、屏幕标注要收按键）。
@MainActor
final class KeyablePanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

/// ⌃W 录屏：选好范围后出控制条（格式、声音、点击高亮、显示按键），点开始后倒数、录制；
/// 录的时候菜单栏红点加计时、范围外一圈虚线框，⌃P 暂停，⌃W 停止，存到「图片/Pictor/录屏」并出角落缩略图。
@MainActor
final class RecordingController {
    enum State: String { case idle, setup, countdown, recording, finishing }

    private(set) var state = State.idle {
        didSet { if oldValue != state { onStateChanged?() } }
    }
    private let settings: AppSettings
    private let thumbnail: ThumbnailController
    private let countdown = CountdownHUD()
    private var target: RecordTarget?
    private var setupModel: RecordingSetupModel?
    private var setupPanel: NSPanel?
    private var frameWindow: RecordingFrameWindow?
    private var hud: RecordingHUD?
    private let clicks = ClickHighlighter()
    let keys = KeystrokeOverlay()
    private var recorder: ScreenRecorder?
    private var options: RecordingOptions?
    private var rawURL: URL?
    private var finalURL: URL?
    private var startedAt = 0.0
    private var timeline = PauseTimeline()
    private var tick: Timer?

    var onStateChanged: (() -> Void)?
    var onIndicator: ((RecordingIndicator?) -> Void)?
    var onSaved: ((URL) -> Void)?
    /// 屏幕标注的窗口（录区域时要录进去）。
    var extraIncludedWindows: (() -> [Int])?
    private(set) var lastRecording: URL?
    private(set) var lastError: String?

    init(settings: AppSettings, thumbnail: ThumbnailController) {
        self.settings = settings
        self.thumbnail = thumbnail
    }

    var isActive: Bool { state != .idle }
    var isRecording: Bool { state == .recording }
    var isPaused: Bool { timeline.isPaused }
    var elapsed: Double { state == .recording ? timeline.recordedDuration(start: startedAt, now: ScreenRecorder.hostNow) : 0 }

    // MARK: - 控制条

    /// 选好范围了：出虚线框和控制条。
    func begin(_ target: RecordTarget, options preset: RecordingOptions? = nil) {
        guard state == .idle else { return }
        self.target = target
        lastError = nil
        let rect = target.appKitRect
        let frame = RecordingFrameWindow(rect: rect)
        frame.show()
        if case let .window(id, _, _) = target { frame.follow(windowID: id) }
        frameWindow = frame

        var isWindow = false
        if case .window = target { isWindow = true }
        let model = RecordingSetupModel(options: preset ?? RecordingOptions(format: settings.recordFormat,
                                                                             clickHighlight: settings.clickHighlight,
                                                                             showKeys: settings.showKeys),
                                        isWindow: isWindow)
        setupModel = model
        state = .setup
        guard preset == nil else { return }
        let view = RecordingSetupView(model: model, onStart: { [weak self] in self?.confirmSetup() },
                                      onCancel: { [weak self] in self?.cancel() })
        let host = NSHostingView(rootView: view)
        let size = host.fittingSize
        let panel = KeyablePanel(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel],
                                 backing: .buffered, defer: false)
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentView = host
        place(panel, below: rect)
        NSApp.activate()
        panel.makeKeyAndOrderFront(nil)
        setupPanel = panel
    }

    /// 控制条放在录制范围下面居中；下面放不下放上面，还放不下放在范围里面靠下。
    private func place(_ panel: NSPanel, below rect: CGRect) {
        let size = panel.frame.size
        let screen = NSScreen.screens.first(where: { $0.frame.intersects(rect) }) ?? NSScreen.main!
        let visible = screen.visibleFrame
        var origin = CGPoint(x: rect.midX - size.width / 2, y: rect.minY - size.height - 14)
        if origin.y < visible.minY { origin.y = rect.maxY + 14 }
        if origin.y + size.height > visible.maxY { origin.y = rect.minY + 20 }
        origin.x = min(max(origin.x, visible.minX + 8), visible.maxX - size.width - 8)
        panel.setFrameOrigin(origin)
    }

    func confirmSetup() {
        guard state == .setup, let model = setupModel else { return }
        var options = model.options
        if case .window = target {
            options.clickHighlight = false
            options.showKeys = false
        }
        if options.format == .gif {
            options.systemAudio = false
            options.microphone = false
        }
        if options.microphone, !MicrophonePermission.isGranted { options.microphone = false }
        settings.recordFormat = options.format
        settings.clickHighlight = model.options.clickHighlight
        settings.showKeys = model.options.showKeys
        self.options = options
        setupPanel?.orderOut(nil)
        setupPanel = nil
        state = .countdown
        let seconds = settings.recordCountdown
        if seconds > 0 {
            countdown.start(seconds: seconds) { [weak self] in Task { await self?.startCapture() } }
        } else {
            Task { await startCapture() }
        }
    }

    /// 调试入口用：不出控制条，直接按给定选项开始。
    func debugStart(_ target: RecordTarget, options: RecordingOptions) {
        begin(target, options: options)
        confirmSetup()
    }

    func cancel() {
        switch state {
        case .setup, .countdown:
            countdown.cancel()
            setupPanel?.orderOut(nil)
            setupPanel = nil
            tearDownOverlays()
            state = .idle
        case .recording:
            stop()
        default:
            break
        }
    }

    // MARK: - 录制

    private func startCapture() async {
        guard state == .countdown, let target, let options else { return }
        do {
            if options.clickHighlight { clicks.start { [weak self] point in self?.recordClick(at: point) } }
            if options.showKeys { keys.start(in: target.appKitRect) }
            // 小控制条先显示出来，取窗口名单时它已经在屏上，才排除得掉。
            let hud = RecordingHUD(near: target.appKitRect, showsPause: true)
            hud.onPause = { [weak self] in self?.togglePause() }
            hud.onStop = { [weak self] in self?.stop() }
            hud.show()
            self.hud = hud
            // 等刚建好的窗口在屏上登记好，再去取窗口名单。
            try? await Task.sleep(for: .milliseconds(300))
            let setup = try await makeSetup(target: target, options: options)
            let recorder = ScreenRecorder()
            recorder.onStreamStopped = { [weak self] _ in
                // 流断了（比如录的窗口关了）：把已经录到的存下来。
                guard self?.state == .recording else { return }
                self?.stop()
            }
            try await recorder.start(setup)
            self.recorder = recorder
            startedAt = ScreenRecorder.hostNow
            timeline = PauseTimeline()
            state = .recording
            frameWindow?.setRecording(true)
            tick = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.publish() }
            }
            publish()
            // 保险：开录后再按最新的窗口名单换一次过滤器。
            if options.clickHighlight || options.showKeys {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in self?.refreshIncludedWindows() }
            }
        } catch {
            lastError = error.localizedDescription
            tearDownOverlays()
            state = .idle
            NSSound.beep()
        }
    }

    private func makeSetup(target: RecordTarget, options: RecordingOptions) async throws -> ScreenRecorder.Setup {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        let both = options.systemAudio && options.microphone
        let final = try RecordingFiles.newURL(in: settings.folder(.recordings), extension: options.format.rawValue)
        let raw = options.format == .gif || both ? RecordingFiles.temporaryURL(extension: "mp4") : final
        finalURL = final
        rawURL = raw
        clickArea = nil
        switch target {
        case let .area(display, rect):
            guard let scDisplay = content.displays.first(where: { $0.displayID == display.id }),
                  let frame = RecordingGeometry.frame(for: rect, displaySize: display.frame.size, scale: display.scale) else {
                throw ScreenRecorder.RecorderError.cannotWrite(L10n.text("record.tooSmall"))
            }
            let filter = areaFilter(content: content, display: scDisplay)
            clickArea = (display.frame, frame.sourceRect, display.scale)
            var setup = ScreenRecorder.Setup(filter: filter, sourceRect: frame.sourceRect, pixelWidth: frame.pixelWidth,
                                             pixelHeight: frame.pixelHeight, fps: settings.recordFPS, writesVideo: true,
                                             systemAudio: options.systemAudio, microphone: options.microphone,
                                             microphoneID: settings.microphoneID, ignoresWindowShadow: false, output: raw)
            setup.scale = display.scale
            return setup
        case let .window(id, display, frame):
            guard let window = content.windows.first(where: { $0.windowID == id }) else {
                throw ScreenRecorder.RecorderError.cannotWrite(L10n.text("record.windowGone"))
            }
            let filter = SCContentFilter(desktopIndependentWindow: window)
            let scale = display.scale
            let size = window.frame.size == .zero ? frame.size : window.frame.size
            let width = max(2, Int((size.width * scale).rounded()) / 2 * 2)
            let height = max(2, Int((size.height * scale).rounded()) / 2 * 2)
            return ScreenRecorder.Setup(filter: filter, sourceRect: nil, pixelWidth: width, pixelHeight: height,
                                        fps: settings.recordFPS, writesVideo: true,
                                        systemAudio: options.systemAudio, microphone: options.microphone,
                                        microphoneID: settings.microphoneID, ignoresWindowShadow: true, output: raw)
        }
    }

    /// 屏幕标注的窗口出现或消失了：录区域时换一个过滤器，把新的标注窗口也录进去。
    func refreshIncludedWindows() {
        guard state == .recording, let recorder, let target, case let .area(display, _) = target else { return }
        Task {
            guard let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true),
                  let scDisplay = content.displays.first(where: { $0.displayID == display.id }) else { return }
            await recorder.update(filter: areaFilter(content: content, display: scDisplay))
        }
    }

    /// 录区域的过滤器：不录 Pictor 自己的窗口（虚线框、小控制条、缩略图），但点击圆圈、按键浮层、屏幕标注要录进去。
    /// 这几个浮层都在 ScreenCaptureKit 的窗口名单里时，排除整个 Pictor、把它们列为例外（之后新开的 Pictor 窗口也自动排除）；
    /// 有的不在名单里（全透明、还没画东西的窗口可能不列出来），就改成只排除名单里 Pictor 的其余窗口，浮层自然会被录进去。
    private func areaFilter(content: SCShareableContent, display: SCDisplay) -> SCContentFilter {
        let bundle = Bundle.main.bundleIdentifier
        let wanted = Set([keys.windowNumber].compactMap { $0 } + (extraIncludedWindows?() ?? []))
        let found = content.windows.filter { wanted.contains(Int($0.windowID)) }
        if found.count == wanted.count, let app = content.applications.first(where: { $0.bundleIdentifier == bundle }) {
            filterInfo = "excludeApp wanted=\(wanted.count) found=\(found.count)"
            return SCContentFilter(display: display, excludingApplications: [app], exceptingWindows: found)
        }
        let others = content.windows.filter { $0.owningApplication?.bundleIdentifier == bundle && !wanted.contains(Int($0.windowID)) }
        filterInfo = "excludeWindows wanted=\(wanted.count) found=\(found.count) excluded=\(others.count)"
        return SCContentFilter(display: display, excludingWindows: others)
    }

    /// 最近一次录区域用的过滤方式（调试入口看）。
    private(set) var filterInfo = ""

    func togglePause() {
        guard state == .recording, let recorder else { return }
        let now = ScreenRecorder.hostNow
        if timeline.isPaused {
            timeline.resume(at: now)
            recorder.resume()
        } else {
            timeline.pause(at: now)
            recorder.pause()
        }
        publish()
    }

    func stop() {
        if state == .setup || state == .countdown {
            cancel()
            return
        }
        guard state == .recording, let recorder, let options else { return }
        state = .finishing
        tick?.invalidate()
        tick = nil
        tearDownOverlays()
        onIndicator?(nil)
        let raw = rawURL, final = finalURL
        Task {
            defer {
                self.recorder = nil
                self.state = .idle
            }
            do {
                try await recorder.stop()
                guard let raw, let final else { return }
                if options.format == .gif {
                    try await MediaProcessing.makeGIF(from: raw, to: final)
                    try? FileManager.default.removeItem(at: raw)
                } else if raw != final {
                    try await MediaProcessing.mixAudioTracks(raw, to: final)
                    try? FileManager.default.removeItem(at: raw)
                }
                lastRecording = final
                await showThumbnail(for: final, kind: options.format == .gif ? .gif : .video)
                onSaved?(final)
            } catch {
                lastError = error.localizedDescription
                if let raw, raw != final { try? FileManager.default.removeItem(at: raw) }
                NSSound.beep()
            }
        }
    }

    private func showThumbnail(for url: URL, kind: ThumbnailController.Kind) async {
        guard settings.thumbnailEnabled else { return }
        let image = kind == .gif ? RecordingFiles.firstGifFrame(url) : await RecordingFiles.posterImage(for: url)
        guard let image, let target else { return }
        let screen = NSScreen.screens.first(where: { $0.frame.intersects(target.appKitRect) }) ?? NSScreen.main!
        thumbnail.show(.init(image: image, scale: screen.backingScaleFactor, fileURL: url, screen: screen, kind: kind),
                       seconds: settings.thumbnailSeconds)
    }

    private func publish() {
        guard state == .recording else { return }
        let elapsed = self.elapsed
        hud?.update(elapsed: elapsed, paused: timeline.isPaused)
        onIndicator?(RecordingIndicator(kind: .screen, elapsed: elapsed, paused: timeline.isPaused))
    }

    private func tearDownOverlays() {
        frameWindow?.close()
        frameWindow = nil
        hud?.close()
        hud = nil
        clicks.stop()
        keys.stop()
    }

    /// 录区域时点击圈换算位置用：屏的 AppKit 全局范围、区域（屏内左上坐标，点）、每点几像素。
    private var clickArea: (display: CGRect, area: CGRect, scale: CGFloat)?

    /// 一次点击：在录制区域里就交给录屏引擎画进视频。
    private func recordClick(at point: CGPoint) {
        guard state == .recording, let recorder, let clickArea,
              let pixel = ClickRing.pixelPoint(appKit: point, display: clickArea.display, area: clickArea.area, scale: clickArea.scale)
        else { return }
        recorder.addClick(at: pixel)
    }

    /// 调试入口用：当作在某点（AppKit 全局坐标）点了一下。
    func debugFlash(at point: CGPoint) { recordClick(at: point) }
}

// MARK: - 控制条界面

@MainActor
@Observable
final class RecordingSetupModel {
    enum Note { case micDenied, needsInputMonitoring }
    var options: RecordingOptions
    let isWindow: Bool
    var note: Note?

    init(options: RecordingOptions, isWindow: Bool) {
        self.options = options
        self.isWindow = isWindow
        if options.showKeys, !isWindow, !InputMonitoringPermission.isGranted { note = .needsInputMonitoring }
    }
}

struct RecordingSetupView: View {
    @Bindable var model: RecordingSetupModel
    let onStart: () -> Void
    let onCancel: () -> Void

    private var isGIF: Bool { model.options.format == .gif }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Picker("", selection: $model.options.format) {
                    Text("MP4").tag(RecordingFormat.mp4)
                    Text("GIF").tag(RecordingFormat.gif)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 110)
                .help(L10n.text("record.formatHint"))
                Divider().frame(height: 20)
                Toggle(isOn: $model.options.systemAudio) {
                    Label(L10n.text("record.systemAudio"), systemImage: "speaker.wave.2")
                }
                .fixedSize()
                .disabled(isGIF)
                .help(L10n.text(isGIF ? "record.gifNoAudio" : "record.systemAudioHint"))
                Toggle(isOn: microphone) {
                    Label(L10n.text("record.microphone"), systemImage: "mic")
                }
                .fixedSize()
                .disabled(isGIF)
                .help(L10n.text(isGIF ? "record.gifNoAudio" : "record.microphoneHint"))
                Toggle(isOn: $model.options.clickHighlight) {
                    Label(L10n.text("record.clickHighlight"), systemImage: "cursorarrow.click.2")
                }
                .fixedSize()
                .disabled(model.isWindow)
                .help(L10n.text(model.isWindow ? "record.windowNoOverlay" : "record.clickHighlightHint"))
                Toggle(isOn: showKeys) {
                    Label(L10n.text("record.showKeys"), systemImage: "keyboard")
                }
                .fixedSize()
                .disabled(model.isWindow)
                .help(L10n.text(model.isWindow ? "record.windowNoOverlay" : "record.showKeysHint"))
                Divider().frame(height: 20)
                Button(L10n.text("record.cancel"), action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Button(action: onStart) {
                    Label(L10n.text("record.start"), systemImage: "record.circle")
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
                .keyboardShortcut(.defaultAction)
            }
            .toggleStyle(.button)
            .controlSize(.regular)
            if let note = model.note {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    Text(L10n.text(note == .micDenied ? "record.micDenied" : "record.needsInputMonitoring"))
                        .font(.callout)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    Button(L10n.text("permission.open")) {
                        if note == .micDenied { MicrophonePermission.openSettings() } else { InputMonitoringPermission.openSettings() }
                    }
                }
            }
        }
        .padding(12)
        .fixedSize()
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
    }

    /// 打开麦克风开关时先要权限：没问过就让系统弹窗，拒绝过就提示去设置。
    private var microphone: Binding<Bool> {
        Binding(get: { model.options.microphone }, set: { on in
            model.options.microphone = on
            guard on else { return }
            Task { @MainActor in
                if await MicrophonePermission.request() {
                    if model.note == .micDenied { model.note = nil }
                } else {
                    model.options.microphone = false
                    model.note = .micDenied
                }
            }
        })
    }

    /// 打开「显示按键」时没有「输入监控」权限：让系统加进列表，并提示去设置里打开。
    private var showKeys: Binding<Bool> {
        Binding(get: { model.options.showKeys }, set: { on in
            model.options.showKeys = on
            if on, !InputMonitoringPermission.isGranted {
                InputMonitoringPermission.request()
                model.note = .needsInputMonitoring
            } else if model.note == .needsInputMonitoring {
                model.note = nil
            }
        })
    }
}
