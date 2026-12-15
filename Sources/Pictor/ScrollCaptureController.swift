import AppKit
import ApplicationServices
import CoreMedia
import PictorCore
import ScreenCaptureKit
import SwiftUI

/// 「设备控制和数据访问」权限（旧版系统叫「辅助功能」）：自动滚动要发滚动事件。
@MainActor
enum AccessibilityPermission {
    static var isGranted: Bool { AXIsProcessTrusted() }

    /// 让系统把 Pictor 加进列表并弹提示；开关要用户自己打开。
    static func request() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    static func openSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    /// 系统设置里这一项叫什么：macOS 27 起叫「设备控制和数据访问」，以前叫「辅助功能」。
    static var settingName: String {
        L10n.text(ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 27 ? "permission.deviceControl" : "permission.accessibility")
    }
}

/// ⌃⇧L 滚动长截图：选好区域后遮罩让出鼠标，用户自己滚（或点「自动滚动」），后台每秒约 10 帧采集这块区域，
/// 按行指纹对齐拼接，旁边预览整张长图（越长缩得越小，跟着最新接上的内容滚）；点「完成」后长图进入标注工具条。
@MainActor
final class ScrollCaptureController {
    enum State: String { case idle, capturing }

    private(set) var state = State.idle
    private let settings: AppSettings
    private var display: Display?
    private var rect: CGRect = .zero
    private var frameWindow: RecordingFrameWindow?
    private var panel: NSPanel?
    private(set) var model = ScrollCaptureModel()
    private var stream: SCStream?
    private var output: ScrollFrameOutput?
    private var stitcher = ScrollStitcher(frameHeight: 1)
    /// 同一行两帧之间每块亮度允许差多少（截图常有 1～2 级抖动）。
    static let tolerance = 6
    private var pieces = ScrollPieces(width: 1)
    private var pixelWidth = 0
    private var autoTask: Task<Void, Never>?
    /// 预览最多每 0.3 秒刷一次；间隔没到就约到点再刷，最后接上的那段不会漏掉。
    private var previewThrottle = RefreshThrottle(interval: 0.3)
    /// 第几次长截图：上一次约好的预览刷新到点时，已经换成新的一次就不刷。
    private var session = 0
    private var appendCount = 0
    /// Pictor 又开了截图遮罩时不收帧（见 FrameGate）。
    private var gate = FrameGate(grace: 0.3)
    /// 拼好了：长图和每点几像素（交给标注工具条）。
    var onFinished: ((CGImage, CGFloat) -> Void)?

    init(settings: AppSettings) {
        self.settings = settings
    }

    var height: Int { stitcher.height }
    var isAutoScrolling: Bool { autoTask != nil }

    /// 调试用：按窗口采集（不经屏幕合成），其余流程和正式的一样。
    private var debugWindowID: UInt32?

    func begin(display: Display, rect: CGRect, debugWindowID: UInt32? = nil) {
        self.debugWindowID = debugWindowID
        guard state == .idle,
              let frame = RecordingGeometry.frame(for: rect, displaySize: display.frame.size, scale: display.scale) else {
            NSSound.beep()
            return
        }
        self.display = display
        self.rect = frame.sourceRect
        pixelWidth = frame.pixelWidth
        stitcher = ScrollStitcher(frameHeight: frame.pixelHeight, tolerance: Self.tolerance)
        pieces = ScrollPieces(width: frame.pixelWidth)
        appendCount = 0
        previewThrottle.reset()
        gate.reset()
        session += 1
        debugDumped = 0
        lastDumpedRows = []
        model = ScrollCaptureModel()
        state = .capturing
        let appKitRect = CGRect(x: display.frame.minX + frame.sourceRect.minX, y: display.frame.maxY - frame.sourceRect.maxY,
                                width: frame.sourceRect.width, height: frame.sourceRect.height)
        let window = RecordingFrameWindow(rect: appKitRect)
        window.show()
        frameWindow = window
        showPanel(beside: appKitRect)
        Task { await startStream(frame: frame) }
    }

    private func showPanel(beside rect: CGRect) {
        let view = ScrollCaptureView(model: model, onAuto: { [weak self] in self?.toggleAuto() },
                                     onDone: { [weak self] in self?.finish() },
                                     onCancel: { [weak self] in self?.cancel() })
        let host = NSHostingView(rootView: view)
        // 面板大小由这里定：不让 SwiftUI 按内容的最小尺寸撑大窗口（文字在极窄宽度下折很多行，算出来的最小高度会超过屏幕）。
        host.sizingOptions = []
        let size = NSSize(width: 250, height: min(560, max(380, rect.height)))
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
        // 放在区域右边，放不下放左边，再放不下放在区域里面靠右（面板不会被截进去）。
        let screen = NSScreen.screens.first(where: { $0.frame.intersects(rect) }) ?? NSScreen.main!
        let visible = screen.visibleFrame
        var origin = CGPoint(x: rect.maxX + 14, y: rect.maxY - size.height)
        if origin.x + size.width > visible.maxX { origin.x = rect.minX - size.width - 14 }
        if origin.x < visible.minX { origin.x = rect.maxX - size.width - 10 }
        origin.y = min(max(origin.y, visible.minY + 8), visible.maxY - size.height - 8)
        panel.setFrameOrigin(origin)
        // 不抢焦点：用户要在下面的 App 里滚动。
        panel.orderFrontRegardless()
        self.panel = panel
    }

    private func startStream(frame: RecordingFrame) async {
        guard let display else { return }
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            guard let scDisplay = content.displays.first(where: { $0.displayID == display.id }) else { throw CaptureError.noDisplays }
            let own = content.applications.filter { $0.bundleIdentifier == Bundle.main.bundleIdentifier }
            var filter = SCContentFilter(display: scDisplay, excludingApplications: own, exceptingWindows: [])
            let config = SCStreamConfiguration()
            config.sourceRect = frame.sourceRect
            if let id = debugWindowID, let window = content.windows.first(where: { $0.windowID == id }) {
                filter = SCContentFilter(desktopIndependentWindow: window)
                config.sourceRect = .zero
                config.ignoreShadowsSingleWindow = true
            }
            config.width = frame.pixelWidth
            config.height = frame.pixelHeight
            config.minimumFrameInterval = CMTime(value: 1, timescale: 10)
            config.showsCursor = false
            config.pixelFormat = kCVPixelFormatType_32BGRA
            config.queueDepth = 4
            // 右边一条滚动条会跟着动（浮动滚动条展开时连边距有 20 点左右），不参与比对。
            let ignore = Int((24 * display.scale).rounded())
            let output = ScrollFrameOutput(ignoreRight: ignore) { [weak self] rows, buffer, time in
                self?.received(rows: rows, buffer: buffer, time: time)
            }
            let stream = SCStream(filter: filter, configuration: config, delegate: nil)
            try stream.addStreamOutput(output, type: .screen, sampleHandlerQueue: output.queue)
            try await stream.startCapture()
            self.stream = stream
            self.output = output
            model.status = .scrollPlease
        } catch {
            model.status = .failed
            NSSound.beep()
        }
    }

    /// 长截图进行中又开了区域截图（遮罩会被录进来）：遮罩开着时暂停收帧，关掉后恢复。
    func pauseIntake() {
        guard state == .capturing else { return }
        gate.pause(at: ScreenRecorder.hostNow)
    }

    func resumeIntake() {
        gate.resume(at: ScreenRecorder.hostNow)
    }

    private func received(rows: [RowSignature], buffer: CVPixelBuffer, time: Double) {
        guard state == .capturing, gate.accepts(frameAt: time) else { return }
        if settings.automationEnabled, debugDumped < 16, rows != lastDumpedRows { dumpForDebug(buffer); lastDumpedRows = rows }
        let previousReference = stitcher.referenceIndex
        let result = stitcher.add(rows)
        let changed = pieces.record(result, stitcher: stitcher, previousReference: previousReference, rowCount: rows.count) {
            ScrollFrameOutput.image(of: buffer, rows: $0)
        }
        switch result {
        case .first:
            model.status = .scrollPlease
        case .appended:
            appendCount += 1
            model.status = .growing
        case .unchanged:
            break
        case .mismatch:
            model.status = .mismatch
        case .reachedLimit:
            model.status = .limit
            stopAuto()
        }
        model.height = stitcher.height
        if changed { requestPreview() }
    }

    private func requestPreview() {
        switch previewThrottle.request(at: ProcessInfo.processInfo.systemUptime) {
        case .now:
            updatePreview()
        case let .after(wait):
            let session = self.session
            DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
                guard let self, self.session == session, self.state == .capturing else { return }
                self.previewThrottle.fire(at: ProcessInfo.processInfo.systemUptime)
                self.updatePreview()
            }
        case .pending:
            break
        }
    }

    private func updatePreview() {
        let size = CGSize(width: pixelWidth, height: stitcher.height)
        let scale = display?.scale ?? 2
        // 缩略图按预览里实际显示的宽度画（乘上预览所在屏幕的倍数），不多画也不糊。
        let viewport = model.previewViewport.width > 0 ? model.previewViewport : CGSize(width: 214, height: 300)
        let layout = ScrollPreviewLayout(viewport: viewport, minWidth: ScrollPreviewScrollView.minWidth, maxScale: 1 / scale)
        let width = (layout.displaySize(forImage: size).width * (panel?.backingScaleFactor ?? 2)).rounded(.up)
        guard let image = pieces.compose(stitcher, maxWidth: max(1, width)) else { return }
        model.preview = ScrollPreviewFrame(image: image, imageSize: size, pixelsPerPoint: scale,
                                           latest: stitcher.latestAdded, appendCount: appendCount)
    }

    private var debugDumped = 0
    private var lastDumpedRows: [RowSignature] = []

    /// 自测用：把前几帧存下来，离线分析为什么对不上（只在打开 debug.automation 时）。
    private func dumpForDebug(_ buffer: CVPixelBuffer) {
        let folder = DebugAutomation.statusURL.deletingLastPathComponent().appendingPathComponent("scroll-debug", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        guard let image = ScrollFrameOutput.image(of: buffer, rows: 0..<CVPixelBufferGetHeight(buffer)),
              let data = ImageOutput.pngData(image) else { return }
        try? data.write(to: folder.appendingPathComponent(String(format: "frame-%02d.png", debugDumped)))
        debugDumped += 1
    }

    // MARK: - 自动滚动

    func toggleAuto() {
        if autoTask != nil {
            stopAuto()
            return
        }
        guard AccessibilityPermission.isGranted else {
            AccessibilityPermission.request()
            model.needsAccessibility = true
            return
        }
        model.needsAccessibility = false
        guard let display else { return }
        // 把指针挪到区域中间，滚动事件才会送到这块内容。
        let (layout, _) = ScreenCapturer.currentLayout()
        let topLeft = layout.topLeftFrame(of: display)
        let center = CGPoint(x: topLeft.minX + rect.midX, y: topLeft.minY + rect.midY)
        CGWarpMouseCursorPosition(center)
        let step = Int32(max(40, rect.height * 0.6))
        model.autoScrolling = true
        autoTask = Task { [weak self] in
            var idle = 0
            while !Task.isCancelled {
                guard let self else { return }
                let before = self.stitcher.height
                CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: -step, wheel2: 0, wheel3: 0)?
                    .post(tap: .cghidEventTap)
                try? await Task.sleep(for: .milliseconds(450))
                if self.model.status == .limit { break }
                idle = self.stitcher.height == before ? idle + 1 : 0
                // 连续两次没有新内容：到底了。
                if idle >= 2 { break }
            }
            self?.autoTask = nil
            self?.model.autoScrolling = false
        }
    }

    private func stopAuto() {
        autoTask?.cancel()
        autoTask = nil
        model.autoScrolling = false
    }

    // MARK: - 结束

    func finish() {
        guard state == .capturing else { return }
        let image = pieces.compose(stitcher)
        let scale = display?.scale ?? 2
        tearDown()
        if let image { onFinished?(image, scale) } else { NSSound.beep() }
    }

    func cancel() {
        guard state == .capturing else { return }
        tearDown()
    }

    private func tearDown() {
        stopAuto()
        state = .idle
        if let stream { Task { try? await stream.stopCapture() } }
        stream = nil
        output = nil
        frameWindow?.close()
        frameWindow = nil
        panel?.orderOut(nil)
        panel = nil
    }
}

/// 采集到的每一帧：在自己的队列上算行指纹，再把指纹和像素交回主线程。
final class ScrollFrameOutput: NSObject, SCStreamOutput, @unchecked Sendable {
    let queue = DispatchQueue(label: "io.github.maxiaoyancn.pictor.scroll")
    private let ignoreRight: Int
    private let handler: @MainActor ([RowSignature], CVPixelBuffer, Double) -> Void

    /// handler 收到：行特征、像素、这一帧的拍摄时间（主机时钟，秒）。
    init(ignoreRight: Int, handler: @escaping @MainActor ([RowSignature], CVPixelBuffer, Double) -> Void) {
        self.ignoreRight = ignoreRight
        self.handler = handler
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, let buffer = sampleBuffer.imageBuffer,
              let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false)
                as? [[SCStreamFrameInfo: Any]],
              let raw = attachments.first?[.status] as? Int, SCFrameStatus(rawValue: raw) == .complete else { return }
        let rows = Self.rowSignatures(buffer, ignoreRight: ignoreRight)
        let time = sampleBuffer.presentationTimeStamp.seconds
        let handler = self.handler
        DispatchQueue.main.async { MainActor.assumeIsolated { handler(rows, buffer, time) } }
    }

    /// 每行的特征（见 RowSignatures）。
    static func rowSignatures(_ buffer: CVPixelBuffer, ignoreRight: Int) -> [RowSignature] {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return [] }
        return RowSignatures.make(base: base, width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer),
                                  bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), ignoreRight: ignoreRight)
    }

    /// 把一帧里的几行拷成一张独立的图（不再引用采集用的缓冲）。
    static func image(of buffer: CVPixelBuffer, rows: Range<Int>) -> CGImage? {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer), !rows.isEmpty else { return nil }
        let width = CVPixelBufferGetWidth(buffer)
        let bytesPerRow = CVPixelBufferGetBytesPerRow(buffer)
        let data = Data(bytes: base.advanced(by: rows.lowerBound * bytesPerRow), count: rows.count * bytesPerRow)
        guard let provider = CGDataProvider(data: data as CFData) else { return nil }
        return CGImage(width: width, height: rows.count, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: bytesPerRow,
                       space: CGColorSpace(name: CGColorSpace.sRGB)!,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }
}

@MainActor
@Observable
final class ScrollCaptureModel {
    enum Status { case starting, scrollPlease, growing, mismatch, limit, failed }
    var status: Status = .starting
    var height = 0
    var preview: ScrollPreviewFrame?
    /// 预览区多大（点）：控制器按它决定缩略图画多宽。只给控制器读，变了不用重画面板。
    @ObservationIgnored var previewViewport: CGSize = .zero
    var autoScrolling = false
    var needsAccessibility = false
}

struct ScrollCaptureView: View {
    @Bindable var model: ScrollCaptureModel
    let onAuto: () -> Void
    let onDone: () -> Void
    let onCancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(L10n.text("scroll.title"), systemImage: ToolbarView.scrollSymbol).font(.headline)
            ZStack(alignment: .top) {
                RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.08))
                // 整张长图缩小显示，越长缩得越小；太长时在里面跟着最新接上的内容往下滚，往上翻看时暂停跟随。
                ScrollPreview(frame: model.preview) { [model] size in model.previewViewport = size }
                    .padding(6)
            }
            .frame(maxHeight: .infinity)
            Text(statusText)
                .font(.callout)
                .foregroundStyle(model.status == .mismatch || model.status == .failed ? Color.orange : Color.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Text(L10n.format("scroll.height", model.height)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            if model.needsAccessibility {
                VStack(alignment: .leading, spacing: 6) {
                    Text(L10n.format("scroll.needsAccessibility", AccessibilityPermission.settingName))
                        .font(.caption)
                        .fixedSize(horizontal: false, vertical: true)
                    Button(L10n.text("permission.open")) { AccessibilityPermission.openSettings() }.controlSize(.small)
                }
            }
            Button(action: onAuto) {
                Label(L10n.text(model.autoScrolling ? "scroll.stopAuto" : "scroll.auto"),
                      systemImage: model.autoScrolling ? "stop.fill" : "arrow.down.circle")
                    .frame(maxWidth: .infinity)
            }
            HStack {
                Button(L10n.text("record.cancel"), action: onCancel).keyboardShortcut(.cancelAction)
                Spacer()
                Button(L10n.text("scroll.done"), action: onDone)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(model.height == 0)
            }
        }
        .padding(12)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
    }

    private var statusText: String {
        switch model.status {
        case .starting: return L10n.text("scroll.starting")
        case .scrollPlease: return L10n.text("scroll.scrollPlease")
        case .growing: return L10n.text("scroll.growing")
        case .mismatch: return L10n.text("scroll.mismatch")
        case .limit: return L10n.text("scroll.limit")
        case .failed: return L10n.text("scroll.failed")
        }
    }
}
