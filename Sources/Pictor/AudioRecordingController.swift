import AppKit
import PictorCore
import ScreenCaptureKit
import SwiftUI

/// ⌃E 录音：控制条选系统声音、麦克风（默认只开麦克风，至少开一个），点开始；菜单栏红点加计时，再按 ⌃E 停止，
/// 存成 m4a 放到「图片/Pictor/录音」。
@MainActor
final class AudioRecordingController {
    enum State: String { case idle, setup, recording, finishing }

    private(set) var state = State.idle {
        didSet { if oldValue != state { onStateChanged?() } }
    }
    private let settings: AppSettings
    private let thumbnail: ThumbnailController
    private var model: AudioSetupModel?
    private var panel: NSPanel?
    private var hud: RecordingHUD?
    private var recorder: ScreenRecorder?
    private var rawURL: URL?
    private var finalURL: URL?
    private var startedAt = 0.0
    private var tick: Timer?
    private var screen: NSScreen?

    var onStateChanged: (() -> Void)?
    var onIndicator: ((RecordingIndicator?) -> Void)?
    var onSaved: ((URL) -> Void)?
    private(set) var lastRecording: URL?
    private(set) var lastError: String?

    init(settings: AppSettings, thumbnail: ThumbnailController) {
        self.settings = settings
        self.thumbnail = thumbnail
    }

    var isActive: Bool { state != .idle }
    var elapsed: Double { state == .recording ? max(0, ScreenRecorder.hostNow - startedAt) : 0 }

    /// ⌃E：没在录就出控制条；控制条开着就开始；正在录就停止。
    func toggle() {
        switch state {
        case .idle: showSetup()
        case .setup: start()
        case .recording: stop()
        case .finishing: break
        }
    }

    private func showSetup() {
        lastError = nil
        let model = AudioSetupModel()
        self.model = model
        let view = AudioSetupView(model: model, onStart: { [weak self] in self?.start() },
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
        let screen = NSScreen.screens.first(where: { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) }) ?? NSScreen.main!
        self.screen = screen
        let visible = screen.visibleFrame
        panel.setFrameOrigin(CGPoint(x: visible.midX - size.width / 2, y: visible.maxY - size.height - 80))
        NSApp.activate()
        panel.makeKeyAndOrderFront(nil)
        self.panel = panel
        state = .setup
        // 默认只开麦克风：第一次用时让系统问权限。
        Task { @MainActor in
            if !(await MicrophonePermission.request()) {
                model.microphone = false
                model.micDenied = true
                if !model.systemAudio { model.systemAudio = true }
            }
        }
    }

    func cancel() {
        guard state == .setup else { return }
        panel?.orderOut(nil)
        panel = nil
        state = .idle
    }

    /// 调试入口用：不出控制条，直接开始。
    func debugStart(systemAudio: Bool, microphone: Bool) {
        guard state == .idle else { return }
        let model = AudioSetupModel()
        model.systemAudio = systemAudio
        model.microphone = microphone
        self.model = model
        screen = NSScreen.main
        state = .setup
        start()
    }

    private func start() {
        guard state == .setup, let model else { return }
        var system = model.systemAudio
        let microphone = model.microphone && MicrophonePermission.isGranted
        if !system && !microphone { system = true }
        panel?.orderOut(nil)
        panel = nil
        state = .recording
        Task { await begin(systemAudio: system, microphone: microphone) }
    }

    private func begin(systemAudio: Bool, microphone: Bool) async {
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            guard let display = content.displays.first else { throw ScreenRecorder.RecorderError.nothingRecorded }
            let final = try RecordingFiles.newURL(in: settings.folder(.audio), extension: "m4a")
            let raw = systemAudio && microphone ? RecordingFiles.temporaryURL(extension: "m4a") : final
            rawURL = raw
            finalURL = final
            let recorder = ScreenRecorder()
            recorder.onStreamStopped = { [weak self] _ in
                guard self?.state == .recording else { return }
                self?.stop()
            }
            try await recorder.start(.init(filter: SCContentFilter(display: display, excludingWindows: []), sourceRect: nil,
                                           pixelWidth: 16, pixelHeight: 16, fps: 1, writesVideo: false,
                                           systemAudio: systemAudio, microphone: microphone,
                                           microphoneID: settings.microphoneID, ignoresWindowShadow: false, output: raw))
            self.recorder = recorder
            startedAt = ScreenRecorder.hostNow
            let visible = (screen ?? NSScreen.main!).visibleFrame
            let hud = RecordingHUD(near: CGRect(x: visible.midX + 60, y: visible.maxY - 60, width: 0, height: 0), showsPause: false)
            hud.onStop = { [weak self] in self?.stop() }
            hud.show()
            self.hud = hud
            tick = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.publish() }
            }
            publish()
        } catch {
            lastError = error.localizedDescription
            state = .idle
            NSSound.beep()
        }
    }

    func stop() {
        guard state == .recording, let recorder else {
            if state == .recording { state = .idle }
            return
        }
        state = .finishing
        tick?.invalidate()
        tick = nil
        hud?.close()
        hud = nil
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
                if raw != final {
                    try await MediaProcessing.mixAudioTracks(raw, to: final)
                    try? FileManager.default.removeItem(at: raw)
                }
                lastRecording = final
                if settings.thumbnailEnabled, let icon = RecordingFiles.audioIcon() {
                    let screen = self.screen ?? NSScreen.main!
                    thumbnail.show(.init(image: icon, scale: 2, fileURL: final, screen: screen, kind: .audio),
                                   seconds: settings.thumbnailSeconds)
                }
                onSaved?(final)
            } catch {
                lastError = error.localizedDescription
                if let raw, raw != final { try? FileManager.default.removeItem(at: raw) }
                NSSound.beep()
            }
        }
    }

    private func publish() {
        guard state == .recording else { return }
        hud?.update(elapsed: elapsed, paused: false)
        onIndicator?(RecordingIndicator(kind: .audio, elapsed: elapsed, paused: false))
    }
}

@MainActor
@Observable
final class AudioSetupModel {
    var systemAudio = false
    var microphone = true
    var micDenied = false
}

struct AudioSetupView: View {
    @Bindable var model: AudioSetupModel
    let onStart: () -> Void
    let onCancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: "waveform").foregroundStyle(.secondary)
                Text(L10n.text("audio.title")).font(.headline)
                Divider().frame(height: 20)
                Toggle(isOn: Binding(get: { model.systemAudio }, set: { on in
                    model.systemAudio = on
                    if !on && !model.microphone { model.microphone = true }
                })) {
                    Label(L10n.text("record.systemAudio"), systemImage: "speaker.wave.2")
                }
                .fixedSize()
                Toggle(isOn: Binding(get: { model.microphone }, set: { on in
                    model.microphone = on
                    if !on && !model.systemAudio { model.systemAudio = true }
                    guard on else { return }
                    Task { @MainActor in
                        if !(await MicrophonePermission.request()) {
                            model.microphone = false
                            model.micDenied = true
                            if !model.systemAudio { model.systemAudio = true }
                        }
                    }
                })) {
                    Label(L10n.text("record.microphone"), systemImage: "mic")
                }
                .fixedSize()
                Divider().frame(height: 20)
                Button(L10n.text("record.cancel"), action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Button(action: onStart) {
                    Label(L10n.text("audio.start"), systemImage: "record.circle")
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
                .keyboardShortcut(.defaultAction)
            }
            .toggleStyle(.button)
            if model.micDenied {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    Text(L10n.text("record.micDenied")).font(.callout)
                    Spacer(minLength: 8)
                    Button(L10n.text("permission.open")) { MicrophonePermission.openSettings() }
                }
            }
        }
        .padding(12)
        .fixedSize()
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
    }
}
