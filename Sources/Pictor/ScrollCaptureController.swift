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
/// 按行指纹对齐拼接，旁边显示变长的预览；点「完成」后长图进入标注工具条。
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
    private var firstFrame: CGImage?
    private var firstIndex = 0
    private var strips: [Int: CGImage] = [:]
    private var latestFrame: CGImage?
    private var pixelWidth = 0
    private var autoTask: Task<Void, Never>?
    private var lastPreview = 0.0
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
        stitcher = ScrollStitcher(frameHeight: frame.pixelHeight)
        firstFrame = nil
        strips = [:]
        latestFrame = nil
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
            let output = ScrollFrameOutput(ignoreRight: ignore) { [weak self] rows, buffer in
                self?.received(rows: rows, buffer: buffer)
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

    private func received(rows: [UInt64], buffer: CVPixelBuffer) {
        guard state == .capturing else { return }
        if settings.automationEnabled, debugDumped < 16, rows != lastDumpedRows { dumpForDebug(buffer); lastDumpedRows = rows }
        let result = stitcher.add(rows)
        switch result {
        case .first:
            firstIndex = stitcher.referenceIndex
            firstFrame = ScrollFrameOutput.image(of: buffer, rows: 0..<rows.count)
            latestFrame = firstFrame
            model.status = .scrollPlease
        case let .appended(added):
            // 新接上的是底栏上面那几行。
            let bottom = stitcher.frameHeight - stitcher.footer
            strips[stitcher.referenceIndex] = ScrollFrameOutput.image(of: buffer, rows: (bottom - added)..<bottom)
            latestFrame = ScrollFrameOutput.image(of: buffer, rows: 0..<rows.count)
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
        let now = ProcessInfo.processInfo.systemUptime
        if result != .unchanged, now - lastPreview > 0.3 {
            lastPreview = now
            model.preview = compose(maxWidth: 220)
        }
    }

    private var debugDumped = 0
    private var lastDumpedRows: [UInt64] = []

    /// 自测用：把前几帧存下来，离线分析为什么对不上（只在打开 debug.automation 时）。
    private func dumpForDebug(_ buffer: CVPixelBuffer) {
        let folder = DebugAutomation.statusURL.deletingLastPathComponent().appendingPathComponent("scroll-debug", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        guard let image = ScrollFrameOutput.image(of: buffer, rows: 0..<CVPixelBufferGetHeight(buffer)),
              let data = ImageOutput.pngData(image) else { return }
        try? data.write(to: folder.appendingPathComponent(String(format: "frame-%02d.png", debugDumped)))
        debugDumped += 1
    }

    /// 按拼接方案把各段接起来。maxWidth 不为空时缩小（预览用）。
    func compose(maxWidth: CGFloat? = nil) -> CGImage? {
        let plan = stitcher.plan
        guard plan.height > 0, let firstFrame else { return nil }
        let factor = maxWidth.map { min(1, $0 / CGFloat(pixelWidth)) } ?? 1
        let width = max(1, Int(CGFloat(pixelWidth) * factor)), height = max(1, Int(CGFloat(plan.height) * factor))
        guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        ctx.interpolationQuality = factor < 1 ? .medium : .none
        var y = 0
        for segment in plan.segments {
            let source: CGImage?
            var rows = segment.rows
            if segment.frame == firstIndex {
                source = firstFrame
            } else if segment.frame == stitcher.referenceIndex, rows.upperBound == stitcher.frameHeight, stitcher.footer > 0,
                      segment.rows.count == stitcher.footer {
                source = latestFrame
            } else {
                source = strips[segment.frame]
                rows = 0..<segment.rows.count
            }
            guard let source, let piece = source.cropping(to: CGRect(x: 0, y: rows.lowerBound, width: pixelWidth, height: rows.count))
            else { y += segment.rows.count; continue }
            // CGContext 原点在左下：从上往下排。
            let top = CGFloat(y) * factor, h = CGFloat(segment.rows.count) * factor
            ctx.draw(piece, in: CGRect(x: 0, y: CGFloat(height) - top - h, width: CGFloat(width), height: h))
            y += segment.rows.count
        }
        return ctx.makeImage()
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
        let image = compose()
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
    private let handler: @MainActor ([UInt64], CVPixelBuffer) -> Void

    init(ignoreRight: Int, handler: @escaping @MainActor ([UInt64], CVPixelBuffer) -> Void) {
        self.ignoreRight = ignoreRight
        self.handler = handler
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, let buffer = sampleBuffer.imageBuffer,
              let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false)
                as? [[SCStreamFrameInfo: Any]],
              let raw = attachments.first?[.status] as? Int, SCFrameStatus(rawValue: raw) == .complete else { return }
        let rows = Self.rowFingerprints(buffer, ignoreRight: ignoreRight)
        let handler = self.handler
        DispatchQueue.main.async { MainActor.assumeIsolated { handler(rows, buffer) } }
    }

    /// 每行一个指纹（FNV-1a）；整行一个颜色的记 0（没内容，不参与比对）。
    static func rowFingerprints(_ buffer: CVPixelBuffer, ignoreRight: Int) -> [UInt64] {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return [] }
        let width = CVPixelBufferGetWidth(buffer), height = CVPixelBufferGetHeight(buffer)
        let bytesPerRow = CVPixelBufferGetBytesPerRow(buffer)
        let used = max(1, width - ignoreRight)
        var result = [UInt64](repeating: 0, count: height)
        for y in 0..<height {
            let row = base.advanced(by: y * bytesPerRow).assumingMemoryBound(to: UInt32.self)
            let first = row[0]
            var hash: UInt64 = 0xcbf2_9ce4_8422_2325
            var uniform = true
            for x in 0..<used {
                let pixel = row[x] | 0xFF00_0000
                if pixel != (first | 0xFF00_0000) { uniform = false }
                hash = (hash ^ UInt64(pixel)) &* 0x0000_0100_0000_01B3
            }
            result[y] = uniform ? 0 : (hash == 0 ? 1 : hash)
        }
        return result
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
    var preview: CGImage?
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
            Label(L10n.text("scroll.title"), systemImage: "arrow.down.to.line.compact").font(.headline)
            ZStack(alignment: .top) {
                RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.08))
                if let preview = model.preview {
                    ScrollView {
                        Image(decorative: preview, scale: 1).resizable().scaledToFit()
                    }
                    // 图还短时靠上；变长后一直显示最下面新接上的部分。
                    .defaultScrollAnchor(.top, for: .alignment)
                    .defaultScrollAnchor(.bottom, for: .sizeChanges)
                }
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
