import AVKit
import AppKit
import PictorCore
import SwiftUI

/// 点录屏、录音的缩略图打开的预览窗口：能播放、剪掉开头和结尾另存一份（原文件保留）。
/// MP4 和 m4a 用系统播放器自带的剪辑条；GIF 用两个滑块选开始和结束。
@MainActor
final class MediaPreviewController: NSObject, NSWindowDelegate {
    private var windows: [NSWindow] = []
    var isOpen: Bool { !windows.isEmpty }
    var onSaved: ((URL) -> Void)?

    func open(_ url: URL, kind: ThumbnailController.Kind) {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 720, height: 480),
                              styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        window.title = url.lastPathComponent
        window.isReleasedWhenClosed = false
        window.delegate = self
        let onSaved: (URL) -> Void = { [weak self] saved in self?.onSaved?(saved) }
        if kind == .gif {
            window.contentView = NSHostingView(rootView: GifTrimView(model: GifTrimModel(url: url), onSaved: onSaved))
        } else {
            window.contentView = NSHostingView(rootView: VideoTrimView(url: url, onSaved: onSaved))
        }
        window.setContentSize(NSSize(width: 720, height: kind == .audio ? 220 : 520))
        window.center()
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        windows.append(window)
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        (window.contentView as? NSHostingView<VideoTrimView>)?.rootView.model.player.pause()
        windows.removeAll { $0 === window }
    }
}

// MARK: - 视频、录音

@MainActor
@Observable
final class VideoTrimModel {
    let url: URL
    let player: AVPlayer
    var message: String?
    var saving = false

    init(url: URL) {
        self.url = url
        player = AVPlayer(url: url)
    }

    /// 剪辑条点「剪辑」后：按播放器记下的开头、结尾另存一份。
    func saveTrimmed(onSaved: @escaping (URL) -> Void) {
        guard let item = player.currentItem else { return }
        let duration = item.duration.seconds
        let start = item.reversePlaybackEndTime.isValid ? item.reversePlaybackEndTime.seconds : 0
        let end = item.forwardPlaybackEndTime.isValid ? item.forwardPlaybackEndTime.seconds : duration
        guard end - start > 0.05 else { return }
        saving = true
        let output = MediaProcessing.trimmedURL(for: url)
        Task {
            do {
                try await MediaProcessing.trim(url, start: start, end: end, to: output)
                message = L10n.format("preview.saved", output.lastPathComponent)
                onSaved(output)
            } catch {
                message = L10n.format("preview.saveFailed", error.localizedDescription)
            }
            saving = false
        }
    }
}

struct VideoTrimView: View {
    let model: VideoTrimModel
    let onSaved: (URL) -> Void

    init(url: URL, onSaved: @escaping (URL) -> Void) {
        model = VideoTrimModel(url: url)
        self.onSaved = onSaved
    }

    var body: some View {
        VStack(spacing: 10) {
            PlayerViewRepresentable(model: model, onSaved: onSaved)
            HStack {
                Text(model.message ?? L10n.text("preview.trimHint"))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Spacer()
                Button(L10n.text("preview.showInFinder")) {
                    NSWorkspace.shared.activateFileViewerSelecting([model.url])
                }
            }
            .padding([.horizontal, .bottom], 12)
        }
    }
}

/// 系统播放器视图，工具栏里放一个「剪辑」按钮，点了出系统的剪辑条。
private struct PlayerViewRepresentable: NSViewRepresentable {
    let model: VideoTrimModel
    let onSaved: (URL) -> Void

    func makeNSView(context: Context) -> NSView {
        let container = NSView()
        let player = AVPlayerView()
        player.player = model.player
        player.controlsStyle = .inline
        player.showsFullScreenToggleButton = true
        player.translatesAutoresizingMaskIntoConstraints = false
        let trim = NSButton(title: L10n.text("preview.trim"), target: context.coordinator, action: #selector(Coordinator.trim))
        trim.bezelStyle = .rounded
        trim.image = NSImage(systemSymbolName: "timeline.selection", accessibilityDescription: nil)
        trim.imagePosition = .imageLeading
        trim.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(player)
        container.addSubview(trim)
        NSLayoutConstraint.activate([
            player.topAnchor.constraint(equalTo: container.topAnchor),
            player.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            player.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            trim.topAnchor.constraint(equalTo: player.bottomAnchor, constant: 8),
            trim.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -12),
            trim.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
        context.coordinator.playerView = player
        return container
    }

    func updateNSView(_ nsView: NSView, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(model: model, onSaved: onSaved) }

    @MainActor
    final class Coordinator: NSObject {
        let model: VideoTrimModel
        let onSaved: (URL) -> Void
        weak var playerView: AVPlayerView?

        init(model: VideoTrimModel, onSaved: @escaping (URL) -> Void) {
            self.model = model
            self.onSaved = onSaved
        }

        @objc func trim() {
            guard let playerView, playerView.canBeginTrimming else { return }
            playerView.beginTrimming { [weak self] result in
                guard result == .okButton else { return }
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.model.saveTrimmed(onSaved: self.onSaved)
                }
            }
        }
    }
}

// MARK: - GIF

@MainActor
@Observable
final class GifTrimModel {
    let url: URL
    let delays: [Double]
    let duration: Double
    var start = 0.0
    var end: Double
    var message: String?

    init(url: URL) {
        self.url = url
        delays = MediaProcessing.gifDelays(url)
        duration = max(0.1, delays.reduce(0, +))
        end = duration
    }

    /// 开始滑块所在那一帧（预览用）。
    var startFrame: CGImage? { frame(at: start) }
    var endFrame: CGImage? { frame(at: max(0, end - 0.001)) }

    private func frame(at time: Double) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let index = GifTrim.frames(delays: delays, start: time, end: time + 0.0001).lowerBound
        return CGImageSourceCreateImageAtIndex(source, index, nil)
    }

    func save(onSaved: (URL) -> Void) {
        let output = MediaProcessing.trimmedURL(for: url)
        do {
            try MediaProcessing.trimGIF(url, start: start, end: end, to: output)
            message = L10n.format("preview.saved", output.lastPathComponent)
            onSaved(output)
        } catch {
            message = L10n.format("preview.saveFailed", error.localizedDescription)
        }
    }
}

struct GifTrimView: View {
    @Bindable var model: GifTrimModel
    let onSaved: (URL) -> Void

    var body: some View {
        VStack(spacing: 12) {
            AnimatedGifView(url: model.url)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            HStack(spacing: 12) {
                framePreview(model.startFrame, label: L10n.text("preview.start"))
                VStack(alignment: .leading, spacing: 6) {
                    LabeledContent(L10n.text("preview.start")) {
                        Slider(value: Binding(get: { model.start }, set: { model.start = min($0, model.end - 0.05) }),
                               in: 0...model.duration)
                        Text(String(format: "%.2f s", model.start)).monospacedDigit().frame(width: 64, alignment: .trailing)
                    }
                    LabeledContent(L10n.text("preview.end")) {
                        Slider(value: Binding(get: { model.end }, set: { model.end = max($0, model.start + 0.05) }),
                               in: 0...model.duration)
                        Text(String(format: "%.2f s", model.end)).monospacedDigit().frame(width: 64, alignment: .trailing)
                    }
                }
                framePreview(model.endFrame, label: L10n.text("preview.end"))
            }
            HStack {
                Text(model.message ?? L10n.text("preview.gifTrimHint"))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Spacer()
                Button(L10n.text("preview.showInFinder")) {
                    NSWorkspace.shared.activateFileViewerSelecting([model.url])
                }
                Button(L10n.text("preview.saveTrimmed")) { model.save(onSaved: onSaved) }
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(14)
    }

    private func framePreview(_ image: CGImage?, label: String) -> some View {
        VStack(spacing: 4) {
            if let image {
                Image(decorative: image, scale: 1).resizable().scaledToFit().frame(width: 96, height: 64)
            } else {
                Color.secondary.opacity(0.1).frame(width: 96, height: 64)
            }
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
    }
}

/// 会动的 GIF。
private struct AnimatedGifView: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> NSImageView {
        let view = NSImageView()
        view.image = NSImage(contentsOf: url)
        view.animates = true
        view.imageScaling = .scaleProportionallyUpOrDown
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        return view
    }

    func updateNSView(_ nsView: NSImageView, context: Context) {}
}
