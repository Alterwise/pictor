import AppKit

/// 把一个不显示出来的窗口（连标题栏、工具栏）渲染成 PNG，调试截图用，不需要录屏权限。
@MainActor
enum WindowCapture {
    static func png(of window: NSWindow) -> Data? {
        RunLoop.current.run(until: Date().addingTimeInterval(0.8))
        window.contentView?.layoutSubtreeIfNeeded()
        guard let frameView = window.contentView?.superview,
              let rep = frameView.bitmapImageRepForCachingDisplay(in: frameView.bounds) else { return nil }
        frameView.cacheDisplay(in: frameView.bounds, to: rep)
        return rep.representation(using: .png, properties: [:])
    }
}

/// 截图用的窗口：不显示出来，但按活动窗口的样子画（开关、红绿灯是彩色的）。
final class ScreenshotWindow: NSWindow {
    override var isKeyWindow: Bool { true }
    override var isMainWindow: Bool { true }
}
