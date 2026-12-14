import AppKit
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
    static weak var history: HistoryStore?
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
            if let v = value("format"), let format = ImageFormat(rawValue: v) { settings.format = format }
            if let v = value("thumbnail") { settings.thumbnailEnabled = v == "1" }
            if let v = value("delay").flatMap(Double.init) { settings.delaySeconds = v }
        case "/redo":
            view?.canvasController?.redo()
        case "/undo":
            view?.canvasController?.undo()
        case "/finish":
            switch value("action") {
            case "copy": coordinator.session?.finish(.copyOnly)
            case "pin": coordinator.session?.finish(.pin)
            default: coordinator.session?.finish(.done)
            }
        case "/cancel":
            coordinator.session?.cancel()
        case "/pins":
            if value("do") == "closeAll" { coordinator.pins.closeAll() }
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
