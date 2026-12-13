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
        case "/quick":
            coordinator.debugQuickCapture(display: value("display") ?? "primary")
            return
        case "/setting":
            if let v = value("windowShadow") { settings.windowShadow = v == "1" }
            if let v = value("format"), let format = ImageFormat(rawValue: v) { settings.format = format }
            if let v = value("thumbnail") { settings.thumbnailEnabled = v == "1" }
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
        if let data = try? JSONSerialization.data(withJSONObject: status, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: statusURL)
        }
    }
}
