import AppKit
import PictorCore
import UniformTypeIdentifiers

/// 把快捷键、菜单里的截图功能接到截图会话上，处理截完之后的复制、保存、缩略图、钉图。
@MainActor
final class CaptureCoordinator {
    private let settings: AppSettings
    let pins = PinManager()
    let thumbnail = ThumbnailController()
    private let recognitionPanel = RecognitionPanelController()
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
        pins.onReedit = { [weak self] image, scale in self?.reedit(image: image, scale: scale, overwrite: nil) }
        pins.onRecognize = { [weak self] image, frame in self?.recognize(image, near: frame, translate: false) }
    }

    var isBusy: Bool { session != nil || starting }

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

    func reedit(image: CGImage, scale: CGFloat, overwrite: URL?) {
        guard !isBusy else { return }
        onBusyChanged?(true)
        thumbnail.dismiss()
        let session = CaptureSession(settings: settings, mode: .reedit(CanvasModel(baseImage: image, scale: scale)), frozen: nil)
        present(session, overwrite: overwrite)
    }

    private func present(_ session: CaptureSession, overwrite: URL? = nil) {
        self.session = session
        session.onComplete = { [weak self] result in
            guard let self else { return }
            self.session = nil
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
            deliver(item.image, scale: item.display.scale, screen: item.screen, overwrite: nil)
            if settings.automationEnabled { DebugAutomation.writeStatus(coordinator: self) }
        }
    }

    private func handle(_ result: CaptureSession.Result, overwrite: URL?) {
        guard let image = CanvasExporter.image(of: result.model, includeMeasure: settings.measureInExport) else {
            NSSound.beep()
            return
        }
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
