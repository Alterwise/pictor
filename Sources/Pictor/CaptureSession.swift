import AppKit
import PictorCore

/// 一次截图会话：每块屏一个铺满的遮罩窗口，底下是定格的整屏图；框选、选窗口、原地标注都在遮罩上做。
@MainActor
final class CaptureSession {
    enum Mode {
        /// 拖动框选、单击选窗口、⌘A 整屏。
        case area
        /// 直接选中鼠标下面的窗口。
        case windowUnderCursor
        /// 按上次的区域选好。
        case lastRegion
        /// 固定尺寸的框跟着鼠标。
        case preset
        /// 重新编辑一张已经截好的图（从角落缩略图点开）：没有定格的屏幕，图放在屏幕中间。
        case reedit(CanvasModel)
        /// 取色：只有放大镜，单击复制颜色。
        case colorPicker
    }

    /// 这次框选是为了什么：标注，框完直接识别文字 / 翻译，选录屏范围，选长截图区域，还是框完直接带壳。
    enum Purpose { case edit, recognize, translate, record, scroll, frame }

    enum Finish { case done, copyOnly, saveAs, pin, recognize, beautify, frame }

    /// 会话结果。
    struct Result {
        let model: CanvasModel
        let action: Finish
        let screen: NSScreen
        /// 选区在屏幕上的位置（AppKit 全局坐标），钉图放在这里。
        let screenRect: CGRect
        /// 区域截图时记下来，⌃X 用。
        let lastRegion: LastRegion?
        let purpose: Purpose
        /// 这张图从哪来（截图边角按它处理）。
        let source: ShotSource
    }

    let settings: AppSettings
    let mode: Mode
    let purpose: Purpose
    /// 重新编辑时这张图算哪种来源：一般是 reedit；长截图拼好的图算区域（「圆角」时切圆角）。
    var reeditSource: ShotSource = .reedit
    let frozen: FrozenScreens?
    var onComplete: ((Result?) -> Void)?
    /// 录屏选好范围时调（之后还会调一次 onComplete(nil) 收尾）。
    var onRecordTarget: ((RecordTarget) -> Void)?
    /// 长截图选好区域时调（屏、屏内坐标），之后还会调一次 onComplete(nil)。
    var onScrollTarget: ((Display, CGRect) -> Void)?

    private var windows: [OverlayWindow] = []
    /// 选区所在的那块屏。
    private(set) var activeView: OverlayView?
    var presetIndex = 0
    private var finished = false

    init(settings: AppSettings, mode: Mode, purpose: Purpose = .edit, frozen: FrozenScreens?) {
        self.settings = settings
        self.mode = mode
        self.purpose = purpose
        self.frozen = frozen
    }

    var isColorPicker: Bool { if case .colorPicker = mode { return true } else { return false } }

    /// 取色时单击了：复制颜色、关掉遮罩，在鼠标旁边提示一下。
    func pickedColor(_ text: String, color: NSColor) {
        guard !finished else { return }
        finished = true
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        close()
        ColorToast.show(text: text, color: color)
        onComplete?(nil)
    }

    func start() {
        if case let .reedit(model) = mode {
            let screen = NSScreen.screens.first(where: { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) }) ?? NSScreen.main!
            let (layout, _) = ScreenCapturer.currentLayout()
            let id = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
            let display = layout.display(withID: id) ?? Display(id: id, frame: screen.frame, scale: screen.backingScaleFactor)
            let window = OverlayWindow(screen: screen, display: display, frozenImage: nil, windows: [], session: self)
            windows = [window]
            window.overlay.beginReedit(model)
            activeView = window.overlay
        } else if let frozen {
            for item in frozen.displays {
                let window = OverlayWindow(screen: item.screen, display: item.display, frozenImage: item.image,
                                           windows: frozen.windows(on: item.display), session: self)
                windows.append(window)
            }
        }
        NSApp.activate()
        for window in windows { window.orderFrontRegardless() }
        let mouseWindow = windows.first(where: { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) }) ?? windows.first
        mouseWindow?.makeKeyAndOrderFront(nil)
        mouseWindow?.makeFirstResponder(mouseWindow?.overlay)
        NSCursor.crosshair.set()
        applyInitialSelection(in: mouseWindow)
        for window in windows { window.overlay.refreshHover() }
    }

    private func applyInitialSelection(in window: OverlayWindow?) {
        switch mode {
        case .windowUnderCursor:
            window?.overlay.selectWindowUnderMouse()
        case .lastRegion:
            guard let frozen, let last = settings.lastRegion, let resolved = last.resolve(in: frozen.layout),
                  let target = windows.first(where: { $0.overlay.display.id == resolved.display.id }) else { return }
            target.makeKeyAndOrderFront(nil)
            target.makeFirstResponder(target.overlay)
            target.overlay.select(rect: resolved.rect)
        default:
            break
        }
    }

    /// 鼠标所在那块屏的遮罩（还没有选区时，调试入口用它来选）。
    var firstView: OverlayView? {
        (windows.first(where: { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) }) ?? windows.first)?.overlay
    }

    /// 调试入口用：primary 是主屏（AppKit 原点所在那块），secondary 是另一块。
    func view(onDisplay name: String) -> OverlayView? {
        let views = windows.map(\.overlay)
        return name == "primary" ? views.first(where: { $0.display.frame.origin == .zero })
                                 : views.first(where: { $0.display.frame.origin != .zero })
    }

    /// 某块屏开始有了选区，别的屏的选区清掉。
    func becameActive(_ view: OverlayView) {
        guard activeView !== view else { return }
        activeView?.clearSelection()
        activeView = view
        for window in windows where window.overlay !== view { window.overlay.needsDisplay = true }
    }

    /// 别的屏在有选区时只显示暗色。
    func hasSelection(elsewhere view: OverlayView) -> Bool {
        guard let activeView, activeView !== view else { return false }
        return activeView.hasSelection
    }

    /// 录屏：范围选好了，关掉遮罩，交给录屏控制条。
    func finishRecord(_ target: RecordTarget) {
        guard !finished else { return }
        finished = true
        close()
        onRecordTarget?(target)
        onComplete?(nil)
    }

    /// 长截图：区域选好了（或工具条上点了「长截图」），关掉遮罩，开始采集。
    func finishScroll(display: Display, rect: CGRect) {
        guard !finished else { return }
        finished = true
        close()
        onScrollTarget?(display, rect)
        onComplete?(nil)
    }

    func cancel() {
        guard !finished else { return }
        finished = true
        close()
        onComplete?(nil)
    }

    func finish(_ action: Finish) {
        guard !finished, let view = activeView, let model = view.canvasController?.model, let rect = view.canvasRect else { return }
        finished = true
        let display = view.display
        let screenRect = CGRect(x: display.frame.minX + rect.minX, y: display.frame.maxY - rect.maxY,
                                width: rect.width, height: rect.height)
        var last: LastRegion?
        if view.isAreaSelection { last = LastRegion(displayID: display.id, rect: rect) }
        let screen = view.window?.screen ?? NSScreen.main!
        close()
        onComplete?(Result(model: model, action: action, screen: screen, screenRect: screenRect, lastRegion: last, purpose: purpose,
                           source: view.shotSource))
    }

    private func close() {
        for window in windows {
            window.overlay.teardown()
            window.orderOut(nil)
        }
        windows = []
        activeView = nil
        NSCursor.arrow.set()
    }
}

/// 遮罩窗口：无边框、铺满一块屏、在菜单栏和 Dock 之上。
/// 用不激活 App 的面板：菜单栏 App 按快捷键时系统不一定让它变成前台，面板照样能收到按键。
@MainActor
final class OverlayWindow: NSPanel {
    let overlay: OverlayView

    init(screen: NSScreen, display: Display, frozenImage: CGImage?, windows: [CapturableWindow], session: CaptureSession) {
        let container = NSView(frame: NSRect(origin: .zero, size: screen.frame.size))
        container.wantsLayer = true
        overlay = OverlayView(frame: container.bounds, display: display, frozenImage: frozenImage, windows: windows,
                              session: session)
        super.init(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isFloatingPanel = true
        becomesKeyOnlyIfNeeded = false
        hidesOnDeactivate = false
        setFrame(screen.frame, display: false)
        level = .screenSaver
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isReleasedWhenClosed = false
        acceptsMouseMovedEvents = true
        animationBehavior = .none

        let background = NSView(frame: container.bounds)
        background.wantsLayer = true
        background.autoresizingMask = [.width, .height]
        if let frozenImage {
            background.layer?.contents = frozenImage
            background.layer?.contentsGravity = .resize
        } else {
            background.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.35).cgColor
        }
        container.addSubview(background)
        overlay.autoresizingMask = [.width, .height]
        container.addSubview(overlay)
        contentView = container
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}
