import AppKit
import PictorCore
import UniformTypeIdentifiers

/// 把快捷键、菜单里的截图功能接到截图会话上，处理截完之后的复制、保存、缩略图、钉图。
@MainActor
final class CaptureCoordinator {
    private let settings: AppSettings
    let pins = PinManager()
    let thumbnail = ThumbnailController()
    let recognitionPanel = RecognitionPanelController()
    let preview = MediaPreviewController()
    private(set) lazy var recording = RecordingController(settings: settings, thumbnail: thumbnail)
    private(set) lazy var audio = AudioRecordingController(settings: settings, thumbnail: thumbnail)
    let annotator = ScreenAnnotator()
    private(set) lazy var scroll = ScrollCaptureController(settings: settings)
    let beautify = BeautifyWindowController()
    let compare = CompareWindowController()
    private let countdown = CountdownHUD()
    private(set) var session: CaptureSession?
    private var starting = false
    /// 截图开始、结束时通知（App 用来暂停快捷键）。
    var onBusyChanged: ((Bool) -> Void)?
    /// 截完一张（文件已存好）时通知。
    var onSaved: ((URL) -> Void)?

    init(settings: AppSettings) {
        self.settings = settings
        thumbnail.onReedit = { [weak self] item in
            self?.reedit(image: item.image, scale: item.scale, overwrite: item.fileURL)
        }
        thumbnail.onPin = { [weak self] item in
            guard let self else { return }
            let size = CGSize(width: CGFloat(item.image.width) / item.scale, height: CGFloat(item.image.height) / item.scale)
            let visible = item.screen.visibleFrame
            pins.pin(item.image, scale: item.scale, at: CGRect(x: visible.midX - size.width / 2, y: visible.midY - size.height / 2,
                                                              width: size.width, height: size.height))
        }
        thumbnail.onOpenMedia = { [weak self] item in self?.preview.open(item.fileURL, kind: item.kind) }
        pins.onReedit = { [weak self] image, scale in self?.reedit(image: image, scale: scale, overwrite: nil) }
        pins.onRecognize = { [weak self] image, frame in self?.recognize(image, near: frame, translate: false) }
        // 长截图拼好后进入标注工具条，和普通截图一样复制、保存、钉图。
        scroll.onFinished = { [weak self] image, scale in self?.reedit(image: image, scale: scale, overwrite: nil, source: .area) }
        // 屏幕标注的窗口要录进视频；录制中开关标注时更新录屏的过滤器。
        recording.extraIncludedWindows = { [weak self] in self?.annotator.windowNumbers ?? [] }
        annotator.onWindowsChanged = { [weak self] in self?.recording.refreshIncludedWindows() }
    }

    var isBusy: Bool { session != nil || starting }

    /// 现在退出会不会打断用户、丢掉没存的东西。安装更新前要等它变成 false。
    var isInUse: Bool {
        if isBusy || countdown.isRunning || recording.isActive || audio.isActive || scroll.state != .idle || annotator.isActive { return true }
        if beautify.model != nil || preview.isOpen { return true }
        // 贴图退出后就没了。用户自己点「更新」时窗口里说明过；不问就装的话，要等他关掉。
        return Updates.options.installsWithoutAsking && pins.count > 0
    }

    func perform(_ action: HotkeyAction) {
        switch action {
        case .areaCapture: start(.area)
        case .windowCapture: start(.windowUnderCursor)
        case .lastRegionCapture: start(settings.lastRegion == nil ? .area : .lastRegion)
        case .presetCapture: start(.preset)
        case .quickCapture: quickCapture()
        case .pinClipboard: if !pins.pinClipboard() { NSSound.beep() }
        case .togglePins: pins.toggleHidden()
        case .recognizeText: start(.area, purpose: .recognize)
        case .translate: start(.area, purpose: .translate)
        case .colorPicker: start(.colorPicker)
        case .delayedCapture:
            if countdown.isRunning {
                countdown.cancel()
            } else {
                countdown.start(seconds: Int(settings.delaySeconds)) { [weak self] in self?.start(.area) }
            }
        case .recordScreen:
            // 没在录：选范围；控制条开着：开始；正在录或倒数：停止。
            switch recording.state {
            case .idle:
                guard !audio.isActive else { return NSSound.beep() }
                start(.area, purpose: .record)
            case .setup: recording.confirmSetup()
            case .countdown, .recording: recording.stop()
            case .finishing: break
            }
        case .pauseRecording: recording.togglePause()
        case .recordAudio:
            guard !recording.isActive else { return NSSound.beep() }
            audio.toggle()
        case .screenAnnotate: annotator.toggle()
        case .scrollCapture:
            if scroll.state == .capturing { scroll.finish() } else { start(.area, purpose: .scroll) }
        case .frameCapture: start(.area, purpose: .frame)
        default: NSSound.beep()
        }
    }

    func start(_ mode: CaptureSession.Mode, purpose: CaptureSession.Purpose = .edit) {
        guard !isBusy else { return }
        starting = true
        onBusyChanged?(true)
        thumbnail.dismiss()
        Task { @MainActor in
            do {
                let frozen = try await ScreenCapturer.freeze()
                starting = false
                present(CaptureSession(settings: settings, mode: mode, purpose: purpose, frozen: frozen))
                if settings.automationEnabled { DebugAutomation.writeStatus(coordinator: self) }
            } catch {
                starting = false
                onBusyChanged?(false)
                NSSound.beep()
            }
        }
    }

    func reedit(image: CGImage, scale: CGFloat, overwrite: URL?, source: ShotSource = .reedit) {
        guard !isBusy else { return }
        onBusyChanged?(true)
        thumbnail.dismiss()
        let session = CaptureSession(settings: settings, mode: .reedit(CanvasModel(baseImage: image, scale: scale)), frozen: nil)
        session.reeditSource = source
        present(session, overwrite: overwrite)
    }

    private func present(_ session: CaptureSession, overwrite: URL? = nil) {
        self.session = session
        // 长截图进行中又开了截图：遮罩会被录进长截图，开着时让长截图暂停收帧。
        scroll.pauseIntake()
        session.onRecordTarget = { [weak self] target in self?.recording.begin(target) }
        session.onScrollTarget = { [weak self] display, rect in self?.scroll.begin(display: display, rect: rect) }
        session.onComplete = { [weak self] result in
            guard let self else { return }
            self.session = nil
            scroll.resumeIntake()
            onBusyChanged?(false)
            if let result { handle(result, overwrite: overwrite) }
            if settings.automationEnabled { DebugAutomation.writeStatus(coordinator: self) }
        }
        session.start()
    }

    /// 调试入口用：在指定的屏上做快速截图。
    func debugQuickCapture(display name: String) {
        let (layout, _) = ScreenCapturer.currentLayout()
        let target = name == "primary" ? layout.displays.first(where: { $0.frame.origin == .zero })
                                       : layout.displays.first(where: { $0.frame.origin != .zero })
        quickCapture(on: target?.id)
    }

    /// ⌃Q：截鼠标所在的整块屏，不出工具条，直接复制并保存。
    private func quickCapture(on display: UInt32? = nil) {
        guard !isBusy else { return }
        starting = true
        thumbnail.dismiss()
        let (layout, _) = ScreenCapturer.currentLayout()
        let target = display ?? layout.display(atAppKit: NSEvent.mouseLocation)?.id
        Task { @MainActor in
            defer { starting = false }
            guard let frozen = try? await ScreenCapturer.freeze(onlyDisplay: target), let item = frozen.displays.first else {
                NSSound.beep()
                return
            }
            deliver(shaped(item.image, source: .area, scale: item.display.scale), scale: item.display.scale, screen: item.screen, overwrite: nil)
            if settings.automationEnabled { DebugAutomation.writeStatus(coordinator: self) }
        }
    }

    private func handle(_ result: CaptureSession.Result, overwrite: URL?) {
        guard let exported = CanvasExporter.image(of: result.model, includeMeasure: settings.measureInExport) else {
            NSSound.beep()
            return
        }
        // 识别文字用原图；其余（复制、保存、钉图、美化）按「截图边角」处理。
        let image = result.action == .recognize ? exported : shaped(exported, source: result.source, scale: result.model.scale)
        if let last = result.lastRegion { settings.lastRegion = last }
        switch result.action {
        case .done:
            deliver(image, scale: result.model.scale, screen: result.screen, overwrite: overwrite)
        case .copyOnly:
            ImageOutput.copy(image)
            if settings.shutterSound { ImageOutput.playShutter() }
        case .pin:
            pins.pin(image, scale: result.model.scale, at: result.screenRect)
        case .saveAs:
            saveAs(image)
        case .recognize:
            recognize(image, near: result.screenRect, translate: result.purpose == .translate)
        case .beautify, .frame:
            openBeautify(image, scale: result.model.scale, deviceFrame: result.action == .frame)
        }
    }

    /// 按「截图边角」处理出去的图：「圆角」时区域截图切成圆角。窗口截图的「直角」在截下来时已经处理好了（见 ScreenCapturer）。
    private func shaped(_ image: CGImage, source: ShotSource, scale: CGFloat) -> CGImage {
        switch settings.cornerStyle.action(for: source) {
        case .round: return CornerShaping.rounded(image, radius: CornerShaping.roundedRadius(scale: scale)) ?? image
        case .none, .squareWindow: return image
        }
    }

    /// 美化 / 带壳面板：完成后带着新图回到标注工具条；取消也回到工具条，图不变。
    func openBeautify(_ image: CGImage, scale: CGFloat, deviceFrame: Bool) {
        beautify.open(image: image, scale: scale, deviceFrame: deviceFrame, settings: settings) { [weak self] result in
            self?.reedit(image: result ?? image, scale: scale, overwrite: nil)
        }
    }

    /// 识别文字，弹结果面板（⌃T 时直接翻译）。
    func recognize(_ image: CGImage, near rect: CGRect?, translate: Bool) {
        Task { @MainActor in
            let lines = await TextRecognizer.recognize(image)
            recognitionPanel.show(text: TextRecognizer.text(of: lines), near: rect, translateNow: translate,
                                  targetOverride: settings.translationTarget)
        }
    }

    /// 完成：复制、保存、出缩略图。重新编辑时覆盖原来那个文件。
    private func deliver(_ image: CGImage, scale: CGFloat, screen: NSScreen, overwrite: URL?) {
        ImageOutput.copy(image)
        if settings.shutterSound { ImageOutput.playShutter() }
        do {
            let url: URL
            if let overwrite {
                let format = ImageFormat(rawValue: overwrite.pathExtension.lowercased()) ?? settings.format
                try ImageOutput.write(image, to: overwrite, format: format, jpegQuality: settings.jpegQuality)
                url = overwrite
            } else {
                url = try ImageOutput.save(image, to: settings.saveFolder, format: settings.format,
                                           jpegQuality: settings.jpegQuality)
            }
            onSaved?(url)
            DebugAutomation.lastSaved = url
            if settings.thumbnailEnabled {
                thumbnail.show(.init(image: image, scale: scale, fileURL: url, screen: screen), seconds: settings.thumbnailSeconds)
            }
        } catch {
            let alert = NSAlert()
            alert.messageText = L10n.text("error.saveFailed")
            alert.informativeText = error.localizedDescription
            alert.runModal()
        }
    }

    private func saveAs(_ image: CGImage) {
        let panel = NSSavePanel()
        let popup = NSPopUpButton(frame: .zero, pullsDown: false)
        popup.addItems(withTitles: ImageFormat.allCases.map { $0.rawValue.uppercased() })
        popup.selectItem(at: ImageFormat.allCases.firstIndex(of: settings.format) ?? 0)
        let label = NSTextField(labelWithString: L10n.text("saveAs.format"))
        let accessory = NSStackView(views: [label, popup])
        accessory.edgeInsets = NSEdgeInsets(top: 8, left: 8, bottom: 8, right: 8)
        panel.accessoryView = accessory
        panel.nameFieldStringValue = FileNamer.name(for: Date(), extension: settings.format.fileExtension, existing: [])
        panel.directoryURL = settings.saveFolder
        NSApp.activate()
        guard panel.runModal() == .OK, var url = panel.url else { return }
        let format = ImageFormat.allCases[max(0, popup.indexOfSelectedItem)]
        if url.pathExtension.lowercased() != format.fileExtension {
            url = url.deletingPathExtension().appendingPathExtension(format.fileExtension)
        }
        do {
            try ImageOutput.write(image, to: url, format: format, jpegQuality: settings.jpegQuality)
        } catch {
            NSSound.beep()
        }
    }
}
