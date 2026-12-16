import AppKit
import ScreenCaptureKit
import PictorCore

/// 自测用：在没有鼠标键盘输入的情况下驱动一次截图会话，结果写到状态文件里。
/// 只有本机设置 debug.automation = YES 时才会被调用（见 AppDelegate）。
@MainActor
enum DebugAutomation {
    static var statusURL: URL {
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("Pictor", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent("debug-status.json")
    }

    static var lastSaved: URL?
    static var lastTrimmed: URL?
    static var scWindows: [[String: Any]] = []
    static var scWindowsTotal = 0
    static var lastTrimError: String?
    static weak var history: HistoryStore?
    static weak var hotkeys: HotkeyCenter?
    static var loginError: String?
    static var lastSearch: [String]?

    static func handle(path: String, value: (String) -> String?, coordinator: CaptureCoordinator, settings: AppSettings) {
        func number(_ name: String) -> CGFloat? { value(name).flatMap(Double.init).map { CGFloat($0) } }
        // display=primary / secondary：指定在哪块屏上操作，不依赖鼠标在哪。
        let pickedView: OverlayView? = value("display").flatMap { coordinator.session?.view(onDisplay: $0) }
        let view = pickedView ?? coordinator.session?.activeView ?? coordinator.session?.firstView
        switch path {
        case "/select":
            guard let view, let x = number("x"), let y = number("y"), let w = number("w"), let h = number("h") else { break }
            view.select(rect: CGRect(x: x, y: y, width: w, height: h))
        case "/selectWindow":
            guard let view, let owner = value("owner") else { break }
            view.selectWindow(owner: owner)
        case "/tool":
            view?.setTool(value("name").flatMap(AnnotationTool.init(rawValue:)))
        case "/drag":
            guard let controller = view?.canvasController, let x1 = number("x1"), let y1 = number("y1"),
                  let x2 = number("x2"), let y2 = number("y2") else { break }
            if controller.mouseDown(at: CGPoint(x: x1, y: y1), clickCount: 1, shift: false) {
                for step in 1...5 {
                    let t = CGFloat(step) / 5
                    controller.mouseDragged(to: CGPoint(x: x1 + (x2 - x1) * t, y: y1 + (y2 - y1) * t), shift: false)
                }
                controller.mouseUp(at: CGPoint(x: x2, y: y2), shift: false)
            }
        case "/click":
            guard let controller = view?.canvasController, let x = number("x"), let y = number("y") else { break }
            if controller.mouseDown(at: CGPoint(x: x, y: y), clickCount: 1, shift: false) {
                controller.mouseUp(at: CGPoint(x: x, y: y), shift: false)
            }
        case "/text":
            guard let controller = view?.canvasController, let x = number("x"), let y = number("y"), let s = value("s") else { break }
            controller.commitText(id: nil, origin: CGPoint(x: x, y: y), string: s, style: settings.style(for: .text))
        case "/pick":
            guard let view, let x = number("x"), let y = number("y") else { break }
            view.debugPick(at: CGPoint(x: x, y: y))
        case "/redact":
            view?.debugRedact()
        case "/recognizeSelection":
            coordinator.session?.finish(.recognize)
        case "/historySearch":
            lastSearch = history?.search(value("q") ?? "")
        case "/translateText":
            // 面板放在主屏正中间、放到最前面，直接翻译（第一次会弹系统的下载语言包窗口）。
            coordinator.recognitionPanel.show(text: value("s") ?? "", near: nil, translateNow: true, targetOverride: value("to"))
        case "/closePanel":
            coordinator.recognitionPanel.close()
        case "/quick":
            coordinator.debugQuickCapture(display: value("display") ?? "primary")
            return
        case "/setting":
            if let v = value("windowShadow") { settings.windowShadow = v == "1" }
            if let v = value("cornerStyle"), let style = CornerStyle(rawValue: v) { settings.cornerStyle = style }
            if let v = value("format"), let format = ImageFormat(rawValue: v) { settings.format = format }
            if let v = value("thumbnail") { settings.thumbnailEnabled = v == "1" }
            if let v = value("delay").flatMap(Double.init) { settings.delaySeconds = v }
            if let v = value("fps").flatMap(Int.init) { settings.recordFPS = v == 60 ? 60 : 30 }
            if let v = value("countdown").flatMap(Int.init) { settings.recordCountdown = min(10, max(0, v)) }
            if let v = value("hotkeysPaused") { settings.hotkeysPaused = v == "1" }
            if let v = value("login") {
                do { try LoginItem.setEnabled(v == "1"); loginError = nil } catch { loginError = error.localizedDescription }
            }
        case "/redo":
            view?.canvasController?.redo()
        case "/undo":
            view?.canvasController?.undo()
        case "/finish":
            switch value("action") {
            case "copy": coordinator.session?.finish(.copyOnly)
            case "pin": coordinator.session?.finish(.pin)
            case "beautify": coordinator.session?.finish(.beautify)
            case "frame": coordinator.session?.finish(.frame)
            default: coordinator.session?.finish(.done)
            }
        case "/cancel":
            coordinator.session?.cancel()
        case "/pins":
            if value("do") == "closeAll" { coordinator.pins.closeAll() }
        case "/record":
            // 录屏：do=start 时按 display、x、y、w、h（屏内坐标，点）选区域，或 window=<App 名> 选窗口；
            // format=mp4/gif，audio=1 系统声音，mic=1 麦克风，clicks=1 点击高亮，keys=1 显示按键。
            switch value("do") {
            case "start":
                let (layout, _) = ScreenCapturer.currentLayout()
                let name = value("display") ?? "primary"
                guard let display = name == "primary" ? layout.displays.first(where: { $0.frame.origin == .zero })
                                                      : layout.displays.first(where: { $0.frame.origin != .zero }) else { break }
                var options = RecordingOptions(format: RecordingFormat(rawValue: value("format") ?? "") ?? .mp4,
                                               clickHighlight: value("clicks") == "1", showKeys: value("keys") == "1")
                options.systemAudio = value("audio") == "1"
                options.microphone = value("mic") == "1"
                let target: RecordTarget
                if let owner = value("window") {
                    let ids = ScreenCapturer.windowIDs(ownedBy: owner)
                    guard let entry = ScreenCapturer.visibleWindows().first(where: { ids.contains($0.id) }) else { break }
                    target = .window(id: entry.id, display: display,
                                     frame: layout.localRect(fromGlobalTopLeft: entry.frame, on: display))
                } else {
                    guard let x = number("x"), let y = number("y"), let w = number("w"), let h = number("h") else { break }
                    target = .area(display: display, rect: CGRect(x: x, y: y, width: w, height: h))
                }
                coordinator.recording.debugStart(target, options: options)
            case "pause": coordinator.recording.togglePause()
            case "stop": coordinator.recording.stop()
            case "flash":
                if let x = number("x"), let y = number("y") { coordinator.recording.debugFlash(at: CGPoint(x: x, y: y)) }
            case "key":
                let code = value("code").flatMap(UInt16.init) ?? VirtualKey.a
                var modifiers: KeyModifiers = []
                if value("cmd") == "1" { modifiers.insert(.command) }
                if value("shift") == "1" { modifiers.insert(.shift) }
                coordinator.recording.keys.show(KeyCombo(keyCode: code, modifiers: modifiers))
            default: break
            }
        case "/audio":
            switch value("do") {
            case "start": coordinator.audio.debugStart(systemAudio: value("audio") == "1", microphone: value("mic") == "1")
            case "stop": coordinator.audio.stop()
            default: break
            }
        case "/annotate":
            switch value("do") {
            case "toggle": coordinator.annotator.toggle()
            case "tool":
                if let raw = value("name"), let tool = AnnotationTool(rawValue: raw) { coordinator.annotator.model.tool = tool }
            case "stroke":
                if let x1 = number("x1"), let y1 = number("y1"), let x2 = number("x2"), let y2 = number("y2") {
                    coordinator.annotator.debugStroke(from: CGPoint(x: x1, y: y1), to: CGPoint(x: x2, y: y2))
                }
            case "undo": coordinator.annotator.undo()
            default: break
            }
        case "/trim":
            // 把最近一次录屏剪成 [start, end) 另存一份。
            guard let url = coordinator.recording.lastRecording ?? coordinator.audio.lastRecording,
                  let start = value("start").flatMap(Double.init), let end = value("end").flatMap(Double.init) else { break }
            let output = MediaProcessing.trimmedURL(for: url)
            Task { @MainActor in
                do {
                    if url.pathExtension == "gif" {
                        try MediaProcessing.trimGIF(url, start: start, end: end, to: output)
                    } else {
                        try await MediaProcessing.trim(url, start: start, end: end, to: output)
                    }
                    lastTrimmed = output
                } catch {
                    lastTrimError = error.localizedDescription
                }
                writeStatus(coordinator: coordinator)
            }
            return
        case "/scroll":
            // 长截图：do=start 按 display、x、y、w、h（屏内坐标，点）开始采集；auto 自动滚动；finish 完成；cancel 取消。
            switch value("do") {
            case "start":
                let (layout, _) = ScreenCapturer.currentLayout()
                let name = value("display") ?? "primary"
                guard let display = name == "primary" ? layout.displays.first(where: { $0.frame.origin == .zero })
                                                      : layout.displays.first(where: { $0.frame.origin != .zero }),
                      let x = number("x"), let y = number("y"), let w = number("w"), let h = number("h") else { break }
                // window=<App 名>：按那个窗口采集（自测用），区域给窗口大小。
                var windowID: UInt32?
                if let owner = value("window") {
                    let ids = ScreenCapturer.windowIDs(ownedBy: owner)
                    windowID = ScreenCapturer.visibleWindows().first(where: { ids.contains($0.id) })?.id
                }
                coordinator.scroll.begin(display: display, rect: CGRect(x: x, y: y, width: w, height: h), debugWindowID: windowID)
            case "auto": coordinator.scroll.toggleAuto()
            case "finish": coordinator.scroll.finish()
            case "cancel": coordinator.scroll.cancel()
            default: break
            }
        case "/beautify":
            // 美化 / 带壳面板：frame=macWindow 等换外壳，preset=ocean 换背景，padding=数字，ratio=wide 等；do=done 完成。
            if let raw = value("frame"), let frame = DeviceFrame(rawValue: raw) { coordinator.beautify.model?.options.frame = frame }
            if let raw = value("preset"), let preset = BackgroundPreset(rawValue: raw) { coordinator.beautify.model?.options.preset = preset }
            if let padding = number("padding") { coordinator.beautify.model?.options.padding = padding }
            if let raw = value("ratio"), let ratio = AspectRatio(rawValue: raw) { coordinator.beautify.model?.options.ratio = ratio }
            if value("do") == "done" { coordinator.beautify.confirm() }
        case "/permission":
            // 自测时让系统弹出权限提示（开关由作者自己点）：kind=microphone / inputMonitoring / deviceControl。
            switch value("kind") {
            case "microphone": Task { @MainActor in _ = await MicrophonePermission.request(); writeStatus(coordinator: coordinator) }
            case "inputMonitoring": InputMonitoringPermission.request()
            case "deviceControl": AccessibilityPermission.request()
            default: break
            }
        case "/scwindows":
            // 自测排查：ScreenCaptureKit 看到的窗口（只记 App 名、编号、位置和在不在屏上，不记窗口标题）。
            Task { @MainActor in
                let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                let names = ["PictorTestWindow", "PictorScrollTestWindow", "Pictor", "Slack"]
                scWindows = (content?.windows ?? []).compactMap { window -> [String: Any]? in
                    let app = window.owningApplication?.applicationName ?? "?"
                    guard names.contains(app) else { return nil }
                    return ["app": app, "id": window.windowID, "onScreen": window.isOnScreen, "layer": window.windowLayer,
                            "frame": [window.frame.minX, window.frame.minY, window.frame.width, window.frame.height]]
                }
                scWindowsTotal = content?.windows.count ?? -1
                writeStatus(coordinator: coordinator)
            }
            return
        case "/compare":
            if let a = value("a"), let b = value("b") {
                coordinator.compare.open(URL(fileURLWithPath: a), URL(fileURLWithPath: b))
            }
        case "/openPreview":
            if let url = coordinator.recording.lastRecording ?? coordinator.audio.lastRecording {
                let kind: ThumbnailController.Kind = url.pathExtension == "gif" ? .gif : url.pathExtension == "m4a" ? .audio : .video
                coordinator.preview.open(url, kind: kind)
            }
        default:
            break
        }
        writeStatus(coordinator: coordinator)
    }

    /// 一个视图里所有按钮标题和文字（读得到的话）。
    private static func texts(in view: NSView?) -> [String] {
        guard let view else { return [] }
        var result: [String] = [String(describing: type(of: view))]
        if let button = view as? NSButton, !button.title.isEmpty { result.append("button:" + button.title) }
        if let field = view as? NSTextField, !field.stringValue.isEmpty { result.append("text:" + field.stringValue) }
        for sub in view.subviews { result += texts(in: sub) }
        return result
    }

    static func writeStatus(coordinator: CaptureCoordinator) {
        let view = coordinator.session?.activeView
        var status: [String: Any] = [
            "sessionActive": coordinator.session != nil,
            "pins": coordinator.pins.count,
            "thumbnailVisible": coordinator.thumbnail.isVisible,
        ]
        if let rect = view?.canvasRect {
            status["canvas"] = [rect.minX, rect.minY, rect.width, rect.height]
            status["items"] = view?.canvasController?.document.items.count ?? 0
            status["tool"] = view?.canvasController?.tool?.rawValue ?? ""
        }
        if let lastSaved { status["lastSaved"] = lastSaved.path }
        if let qr = view?.qrCodes, !qr.isEmpty { status["qrCodes"] = qr }
        if let model = coordinator.recognitionPanel.model {
            status["panelVisible"] = coordinator.recognitionPanel.isVisible
            status["recognizedText"] = model.text
            status["translated"] = model.translated
            if let stage = model.pack?.stage { status["packStage"] = String(describing: stage) }
            status["translating"] = model.translating
            if let error = model.error { status["translationError"] = error }
        }
        if let history {
            status["historyCount"] = history.index.names.count
            status["historyPending"] = history.pendingCount
            status["recentCount"] = history.recent(5).count
        }
        if let lastSearch { status["lastSearch"] = lastSearch }
        status["recordState"] = coordinator.recording.state.rawValue
        status["recordFilter"] = coordinator.recording.filterInfo
        if !scWindows.isEmpty || scWindowsTotal != 0 { status["scWindows"] = scWindows; status["scWindowsTotal"] = scWindowsTotal }
        status["recordPaused"] = coordinator.recording.isPaused
        status["recordElapsed"] = coordinator.recording.elapsed
        if let url = coordinator.recording.lastRecording { status["lastRecording"] = url.path }
        if let error = coordinator.recording.lastError { status["recordError"] = error }
        status["audioState"] = coordinator.audio.state.rawValue
        if let url = coordinator.audio.lastRecording { status["lastAudio"] = url.path }
        if let error = coordinator.audio.lastError { status["audioError"] = error }
        if let hotkeys {
            status["hotkeysRegistered"] = hotkeys.registered.map(\.rawValue).sorted()
            status["hotkeysFailed"] = hotkeys.failed.map(\.rawValue).sorted()
            status["hotkeysSuspended"] = hotkeys.isSuspended
        }
        status["loginItem"] = LoginItem.isEnabled ? "enabled" : (LoginItem.needsApproval ? "needsApproval" : "off")
        if let loginError { status["loginError"] = loginError }
        status["permissions"] = ["microphone": MicrophonePermission.isGranted, "inputMonitoring": InputMonitoringPermission.isGranted,
                                 "deviceControl": AccessibilityPermission.isGranted]
        status["scrollState"] = coordinator.scroll.state.rawValue
        status["scrollHeight"] = coordinator.scroll.height
        status["scrollStatus"] = String(describing: coordinator.scroll.model.status)
        status["scrollAuto"] = coordinator.scroll.isAutoScrolling
        status["beautifyOpen"] = coordinator.beautify.model != nil
        if let base = coordinator.session?.activeView?.canvasController?.model.baseImage {
            status["baseImageSize"] = [base.width, base.height]
        }
        status["annotating"] = coordinator.annotator.isActive
        status["annotationItems"] = coordinator.annotator.itemCount
        if let lastTrimmed { status["lastTrimmed"] = lastTrimmed.path }
        if let lastTrimError { status["trimError"] = lastTrimError }
        // 自己的窗口（不碰别的 App）：标题、位置，和附在面板上的窗口里能读到的文字。
        status["ownWindows"] = NSApp.windows.filter(\.isVisible).map { window -> [String: Any] in
            var info: [String: Any] = ["title": window.title, "class": String(describing: type(of: window)),
                                       "frame": [window.frame.minX, window.frame.minY, window.frame.width, window.frame.height]]
            if let sheet = window.attachedSheet {
                info["sheet"] = ["title": sheet.title, "frame": [sheet.frame.minX, sheet.frame.minY, sheet.frame.width, sheet.frame.height],
                                 "texts": texts(in: sheet.contentView)]
            }
            return info
        }
        status["pasteboard"] = NSPasteboard.general.string(forType: .string) ?? (NSPasteboard.general.data(forType: .png) != nil ? "<png>" : "")
        if let data = try? JSONSerialization.data(withJSONObject: status, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: statusURL)
        }
    }
}
