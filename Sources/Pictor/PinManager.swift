import AppKit
import PictorCore

/// 管理钉在屏幕上的贴图：新建、全部隐藏 / 显示、全部关闭。
@MainActor
final class PinManager {
    private var pins: [PinWindow] = []
    private var hidden = false
    var onReedit: ((CGImage, CGFloat) -> Void)?
    var onRecognize: ((CGImage, CGRect) -> Void)?

    var count: Int { pins.count }

    /// 钉一张图，放在 rect（AppKit 全局坐标，点）的位置。
    func pin(_ image: CGImage, scale: CGFloat, at rect: CGRect) {
        let window = PinWindow(image: image, scale: scale, frame: rect)
        window.onClose = { [weak self, weak window] in
            guard let window else { return }
            self?.remove(window)
        }
        window.onCloseAll = { [weak self] in self?.closeAll() }
        window.onReedit = { [weak self, weak window] in
            guard let self, let window else { return }
            remove(window)
            onReedit?(image, scale)
        }
        window.onRecognize = { [weak self, weak window] in
            guard let window else { return }
            self?.onRecognize?(image, window.frame)
        }
        pins.append(window)
        if hidden { setHidden(false) }
        window.orderFrontRegardless()
    }

    /// 把剪贴板里的图钉到鼠标位置；剪贴板是文字时，把文字排成图再钉。返回有没有钉上。
    @discardableResult
    func pinClipboard() -> Bool {
        let pasteboard = NSPasteboard.general
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }) ?? NSScreen.main!
        let scale = screen.backingScaleFactor
        var image: CGImage?
        if let nsImage = NSImage(pasteboard: pasteboard) {
            var rect = CGRect(origin: .zero, size: nsImage.size)
            image = nsImage.cgImage(forProposedRect: &rect, context: nil, hints: nil)
        } else if let text = pasteboard.string(forType: .string), !text.isEmpty {
            image = TextImage.render(text, scale: scale)
        }
        guard let image else { return false }
        let size = CGSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)
        let rect = CGRect(x: mouse.x - size.width / 2, y: mouse.y - size.height / 2, width: size.width, height: size.height)
        pin(image, scale: scale, at: rect)
        return true
    }

    func toggleHidden() {
        setHidden(!hidden)
    }

    private func setHidden(_ value: Bool) {
        hidden = value
        for pin in pins { value ? pin.orderOut(nil) : pin.orderFrontRegardless() }
    }

    func closeAll() {
        for pin in pins { pin.orderOut(nil) }
        pins.removeAll()
    }

    private func remove(_ window: PinWindow) {
        window.orderOut(nil)
        pins.removeAll { $0 === window }
    }
}

/// 一张贴图：浮在所有窗口上面、所有桌面空间都能看到；拖着挪，滚轮缩放，⌥滚轮调透明度，双击关闭，右键出菜单。
@MainActor
final class PinWindow: NSPanel {
    var onClose: (() -> Void)?
    var onCloseAll: (() -> Void)?
    var onReedit: (() -> Void)?
    var onRecognize: (() -> Void)?
    let image: CGImage
    private let baseSize: CGSize
    private var zoom: CGFloat = 1

    init(image: CGImage, scale: CGFloat, frame: CGRect) {
        self.image = image
        baseSize = CGSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)
        super.init(contentRect: CGRect(origin: frame.origin, size: baseSize),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isMovableByWindowBackground = true
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        let view = PinView(frame: NSRect(origin: .zero, size: baseSize), image: image)
        view.autoresizingMask = [.width, .height]
        view.onDoubleClick = { [weak self] in self?.onClose?() }
        view.onScroll = { [weak self] event in self?.scrolled(event) }
        view.menuProvider = { [weak self] in self?.contextMenu() }
        contentView = view
    }

    override var canBecomeKey: Bool { true }

    private func scrolled(_ event: NSEvent) {
        let delta = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY / 100 : event.scrollingDeltaY / 10
        if event.modifierFlags.contains(.option) {
            alphaValue = min(1, max(0.2, alphaValue + delta))
            return
        }
        let newZoom = min(5, max(0.2, zoom * (1 + delta)))
        guard newZoom != zoom else { return }
        zoom = newZoom
        let size = CGSize(width: baseSize.width * zoom, height: baseSize.height * zoom)
        let mouse = NSEvent.mouseLocation
        let old = frame
        // 以鼠标为中心缩放。
        let fx = (mouse.x - old.minX) / old.width, fy = (mouse.y - old.minY) / old.height
        setFrame(CGRect(x: mouse.x - size.width * fx, y: mouse.y - size.height * fy, width: size.width, height: size.height),
                 display: true)
    }

    private func contextMenu() -> NSMenu {
        let menu = NSMenu()
        func add(_ key: String, _ symbol: String, _ action: @escaping () -> Void) {
            let item = ClosureMenuItem(title: L10n.text(key), action: action)
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            menu.addItem(item)
        }
        add("pin.copy", "doc.on.doc") { [weak self] in
            guard let self else { return }
            ImageOutput.copy(image)
        }
        add("pin.save", "square.and.arrow.down") { [weak self] in self?.saveAs() }
        add("pin.edit", "pencil") { [weak self] in self?.onReedit?() }
        add("pin.recognize", "text.viewfinder") { [weak self] in self?.onRecognize?() }
        menu.addItem(.separator())
        let opacity = NSMenuItem(title: L10n.text("pin.opacity"), action: nil, keyEquivalent: "")
        opacity.image = NSImage(systemSymbolName: "circle.lefthalf.filled", accessibilityDescription: nil)
        let sub = NSMenu()
        for value in [100, 80, 60, 40] {
            let item = ClosureMenuItem(title: "\(value)%") { [weak self] in self?.alphaValue = CGFloat(value) / 100 }
            item.state = abs(alphaValue * 100 - CGFloat(value)) < 1 ? .on : .off
            sub.addItem(item)
        }
        opacity.submenu = sub
        menu.addItem(opacity)
        add("pin.actualSize", "1.magnifyingglass") { [weak self] in self?.resetZoom() }
        menu.addItem(.separator())
        add("pin.close", "xmark") { [weak self] in self?.onClose?() }
        add("pin.closeAll", "xmark.square") { [weak self] in self?.onCloseAll?() }
        return menu
    }

    private func resetZoom() {
        zoom = 1
        setFrame(CGRect(origin: CGPoint(x: frame.minX, y: frame.maxY - baseSize.height), size: baseSize), display: true)
    }

    private func saveAs() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = FileNamer.name(for: Date(), extension: "png", existing: [])
        NSApp.activate()
        guard panel.runModal() == .OK, let url = panel.url else { return }
        try? ImageOutput.write(image, to: url, format: .png, jpegQuality: 0.9)
    }
}

/// 贴图里显示图片的视图：圆角，四周一圈细边。
@MainActor
final class PinView: NSView {
    var onDoubleClick: (() -> Void)?
    var onScroll: ((NSEvent) -> Void)?
    var menuProvider: (() -> NSMenu?)?
    private let image: CGImage

    init(frame: NSRect, image: CGImage) {
        self.image = image
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 6
        layer?.masksToBounds = true
        layer?.borderWidth = 1
        layer?.borderColor = NSColor.white.withAlphaComponent(0.4).cgColor
        layer?.contents = image
        layer?.contentsGravity = .resize
        setAccessibilityLabel(L10n.text("pin.label"))
    }

    required init?(coder: NSCoder) { nil }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { true }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 { onDoubleClick?(); return }
        super.mouseDown(with: event)
    }

    override func scrollWheel(with event: NSEvent) { onScroll?(event) }

    override func menu(for event: NSEvent) -> NSMenu? { menuProvider?() }
}

/// 带闭包的菜单项。
final class ClosureMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(title: String, action handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(run), keyEquivalent: "")
        target = self
    }

    required init(coder: NSCoder) { fatalError() }

    @objc private func run() { handler() }
}

/// 把一段文字排成一张图（剪贴板是文字时钉图用）。
enum TextImage {
    @MainActor
    static func render(_ text: String, scale: CGFloat) -> CGImage? {
        let string = NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: 14), .foregroundColor: NSColor.black,
        ])
        let bounds = string.boundingRect(with: CGSize(width: 520, height: 4000), options: [.usesLineFragmentOrigin, .usesFontLeading])
        let size = CGSize(width: ceil(bounds.width) + 28, height: ceil(bounds.height) + 24)
        let width = Int(size.width * scale), height = Int(size.height * scale)
        guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.scaleBy(x: scale, y: scale)
        ctx.setFillColor(NSColor(srgbRed: 1, green: 0.99, blue: 0.94, alpha: 1).cgColor)
        ctx.fill(CGRect(origin: .zero, size: size))
        let previous = NSGraphicsContext.current
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        string.draw(with: CGRect(x: 14, y: 12, width: size.width - 28, height: size.height - 24),
                    options: [.usesLineFragmentOrigin, .usesFontLeading])
        NSGraphicsContext.current = previous
        return ctx.makeImage()
    }
}
