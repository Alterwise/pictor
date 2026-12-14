import AppKit
import PictorCore

/// 截完后浮在屏幕右下角的缩略图：能直接拖进别的 App，点一下重新编辑，悬停出复制、钉图、在 Finder 显示、关闭；
/// 过几秒自动消失，鼠标放在上面时不消失。
@MainActor
final class ThumbnailController {
    /// 缩略图对应的文件是什么：截图点开重新编辑；录屏、GIF、录音点开预览和剪头尾。
    enum Kind { case image, video, gif, audio }

    struct Item {
        let image: CGImage
        let scale: CGFloat
        let fileURL: URL
        let screen: NSScreen
        var kind: Kind = .image
    }

    var onReedit: ((Item) -> Void)?
    /// 点开录屏、GIF、录音。
    var onOpenMedia: ((Item) -> Void)?
    var onPin: ((Item) -> Void)?
    private var panel: ThumbnailPanel?
    var isVisible: Bool { panel?.isVisible ?? false }

    func show(_ item: Item, seconds: Double) {
        dismiss()
        let panel = ThumbnailPanel(item: item, seconds: seconds)
        panel.onClose = { [weak self, weak panel] in
            guard let panel, self?.panel === panel else { return }
            self?.dismiss()
        }
        panel.onReedit = { [weak self] in
            self?.dismiss()
            if item.kind == .image { self?.onReedit?(item) } else { self?.onOpenMedia?(item) }
        }
        panel.onPin = { [weak self] in
            self?.dismiss()
            self?.onPin?(item)
        }
        panel.orderFrontRegardless()
        self.panel = panel
    }

    func dismiss() {
        panel?.stopTimer()
        panel?.orderOut(nil)
        panel = nil
    }
}

@MainActor
final class ThumbnailPanel: NSPanel {
    var onClose: (() -> Void)?
    var onReedit: (() -> Void)?
    var onPin: (() -> Void)?
    private let item: ThumbnailController.Item
    private let seconds: Double
    private var timer: Timer?

    init(item: ThumbnailController.Item, seconds: Double) {
        self.item = item
        self.seconds = seconds
        let maxSide: CGFloat = 220
        let w = CGFloat(item.image.width), h = CGFloat(item.image.height)
        let fit = min(maxSide / w, maxSide / h, 1 / item.scale)
        let size = NSSize(width: max(90, (w * fit).rounded()), height: max(60, (h * fit).rounded()))
        let visible = item.screen.visibleFrame
        let origin = NSPoint(x: visible.maxX - size.width - 20, y: visible.minY + 20)
        super.init(contentRect: NSRect(origin: origin, size: size), styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        let view = ThumbnailView(frame: NSRect(origin: .zero, size: size), item: item)
        view.onHover = { [weak self] inside in inside ? self?.stopTimer() : self?.startTimer() }
        view.onClick = { [weak self] in self?.onReedit?() }
        view.onDragEnded = { [weak self] in self?.onClose?() }
        view.onButton = { [weak self] button in self?.handle(button) }
        contentView = view
        startTimer()
    }

    private func handle(_ button: ThumbnailView.Button) {
        switch button {
        case .copy:
            if item.kind == .image {
                ImageOutput.copy(item.image)
            } else {
                // 录屏、录音复制的是文件本身，能直接粘到聊天窗口和 Finder。
                NSPasteboard.general.clearContents()
                NSPasteboard.general.writeObjects([item.fileURL as NSURL])
            }
            onClose?()
        case .pin:
            onPin?()
        case .finder:
            NSWorkspace.shared.activateFileViewerSelecting([item.fileURL])
            onClose?()
        case .close:
            onClose?()
        }
    }

    func startTimer() {
        stopTimer()
        timer = Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.onClose?() }
        }
    }

    func stopTimer() {
        timer?.invalidate()
        timer = nil
    }
}

/// 缩略图本身：圆角图片，悬停时出四个小按钮；拖出去就是那个文件。
@MainActor
final class ThumbnailView: NSView, NSDraggingSource {
    enum Button: CaseIterable { case copy, pin, finder, close }

    var onHover: ((Bool) -> Void)?
    var onClick: (() -> Void)?
    var onDragEnded: (() -> Void)?
    var onButton: ((Button) -> Void)?
    private let item: ThumbnailController.Item
    private var hovering = false { didSet { needsDisplay = true } }
    private var downPoint: NSPoint?
    private var dragged = false

    init(frame: NSRect, item: ThumbnailController.Item) {
        self.item = item
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.masksToBounds = true
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: nil))
        setAccessibilityLabel(L10n.text("thumbnail.label"))
    }

    required init?(coder: NSCoder) { nil }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// 录屏、录音不能钉到屏幕上，少一个钉图按钮。
    private var buttons: [Button] { item.kind == .image ? Button.allCases : [.copy, .finder, .close] }

    private func buttonRects() -> [(Button, NSRect)] {
        let size: CGFloat = 26, gap: CGFloat = 6
        let total = CGFloat(buttons.count) * size + CGFloat(buttons.count - 1) * gap
        var x = (bounds.width - total) / 2
        return buttons.map { button in
            defer { x += size + gap }
            return (button, NSRect(x: x, y: 8, width: size, height: size))
        }
    }

    private static func symbol(_ button: Button) -> String {
        switch button {
        case .copy: return "doc.on.doc"
        case .pin: return "pin"
        case .finder: return "folder"
        case .close: return "xmark"
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        bounds.fill()
        NSImage(cgImage: item.image, size: bounds.size).draw(in: bounds)
        NSColor.white.withAlphaComponent(0.35).setStroke()
        let border = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 10, yRadius: 10)
        border.lineWidth = 1
        border.stroke()
        if item.kind == .video || item.kind == .gif, !hovering { drawPlayBadge() }
        guard hovering else { return }
        NSColor.black.withAlphaComponent(0.25).setFill()
        bounds.fill()
        for (button, rect) in buttonRects() {
            NSColor.black.withAlphaComponent(0.65).setFill()
            NSBezierPath(ovalIn: rect).fill()
            let config = NSImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
            if let image = NSImage(systemSymbolName: Self.symbol(button), accessibilityDescription: nil)?
                .withSymbolConfiguration(config) {
                let tinted = image.copy() as! NSImage
                tinted.lockFocus()
                NSColor.white.set()
                NSRect(origin: .zero, size: tinted.size).fill(using: .sourceAtop)
                tinted.unlockFocus()
                tinted.draw(in: NSRect(x: rect.midX - tinted.size.width / 2, y: rect.midY - tinted.size.height / 2,
                                       width: tinted.size.width, height: tinted.size.height))
            }
        }
    }

    /// 录屏、GIF 的缩略图中间画一个播放标记。
    private func drawPlayBadge() {
        let rect = NSRect(x: bounds.midX - 18, y: bounds.midY - 18, width: 36, height: 36)
        NSColor.black.withAlphaComponent(0.55).setFill()
        NSBezierPath(ovalIn: rect).fill()
        let triangle = NSBezierPath()
        triangle.move(to: NSPoint(x: rect.minX + 14, y: rect.minY + 10))
        triangle.line(to: NSPoint(x: rect.minX + 14, y: rect.maxY - 10))
        triangle.line(to: NSPoint(x: rect.maxX - 9, y: rect.midY))
        triangle.close()
        NSColor.white.setFill()
        triangle.fill()
    }

    override func mouseEntered(with event: NSEvent) {
        hovering = true
        onHover?(true)
    }

    override func mouseExited(with event: NSEvent) {
        hovering = false
        onHover?(false)
    }

    override func mouseDown(with event: NSEvent) {
        downPoint = convert(event.locationInWindow, from: nil)
        dragged = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard let downPoint, !dragged else { return }
        let p = convert(event.locationInWindow, from: nil)
        guard hypot(p.x - downPoint.x, p.y - downPoint.y) > 4 else { return }
        dragged = true
        let dragItem = NSDraggingItem(pasteboardWriter: item.fileURL as NSURL)
        dragItem.setDraggingFrame(bounds, contents: NSImage(cgImage: item.image, size: bounds.size))
        beginDraggingSession(with: [dragItem], event: event, source: self)
    }

    override func mouseUp(with event: NSEvent) {
        defer { downPoint = nil }
        guard !dragged else { return }
        let p = convert(event.locationInWindow, from: nil)
        if hovering, let button = buttonRects().first(where: { $0.1.contains(p) })?.0 {
            onButton?(button)
        } else {
            onClick?()
        }
    }

    nonisolated func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        [.copy]
    }

    nonisolated func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        guard operation != [] else { return }
        MainActor.assumeIsolated { onDragEnded?() }
    }
}
