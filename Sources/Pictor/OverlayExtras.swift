import AppKit
import PictorCore

/// 遮罩里的提示条：几秒后自己消失。（遮罩在很高的层级上，系统菜单、提示框会被盖住，所以这些都画在遮罩里。）
@MainActor
final class NoticeView: NSView {
    private let label: NSTextField

    init(text: String) {
        label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: 12, weight: .medium)
        label.textColor = .white
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 7
        layer?.backgroundColor = NSColor.black.withAlphaComponent(0.78).cgColor
        addSubview(label)
        let size = label.fittingSize
        frame.size = NSSize(width: size.width + 20, height: size.height + 10)
        label.frame = NSRect(x: 10, y: 5, width: size.width, height: size.height)
    }

    required init?(coder: NSCoder) { nil }

    func show(in parent: NSView, below rect: NSRect, seconds: Double = 2.2) {
        frame.origin = NSPoint(x: min(max(rect.maxX - frame.width, 4), parent.bounds.maxX - frame.width - 4), y: rect.maxY + 6)
        if frame.maxY > parent.bounds.maxY { frame.origin.y = rect.minY - frame.height - 6 }
        parent.addSubview(self)
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in self?.removeFromSuperview() }
    }
}

/// 二维码结果：每个码一行，网址有「打开链接」，都有「复制内容」。
@MainActor
final class QRPopover: NSView {
    var onDone: (() -> Void)?

    init(codes: [String]) {
        super.init(frame: .zero)
        appearance = NSAppearance(named: .darkAqua)
        wantsLayer = true
        layer?.cornerRadius = 9
        layer?.backgroundColor = NSColor(white: 0.12, alpha: 0.95).cgColor
        layer?.borderWidth = 0.5
        layer?.borderColor = NSColor.white.withAlphaComponent(0.2).cgColor
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 10, left: 12, bottom: 10, right: 12)
        for code in codes.prefix(4) {
            let content = QRContent.classify(code)
            let shown: String
            switch content {
            case let .link(url): shown = url.absoluteString
            case let .text(text): shown = text
            }
            let label = NSTextField(labelWithString: shown.count > 60 ? String(shown.prefix(60)) + "…" : shown)
            label.textColor = .white
            label.font = .systemFont(ofSize: 12)
            label.lineBreakMode = .byTruncatingMiddle
            let row = NSStackView()
            row.spacing = 6
            if case let .link(url) = content {
                row.addArrangedSubview(ActionButton(title: L10n.text("qr.open")) { [weak self] in
                    NSWorkspace.shared.open(url)
                    self?.onDone?()
                })
            }
            row.addArrangedSubview(ActionButton(title: L10n.text("qr.copy")) { [weak self] in
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(shown, forType: .string)
                self?.onDone?()
            })
            stack.addArrangedSubview(label)
            stack.addArrangedSubview(row)
        }
        addSubview(stack)
        let size = stack.fittingSize
        frame.size = NSSize(width: min(max(size.width, 220), 420), height: size.height)
        stack.frame = bounds
    }

    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }
}

/// 带闭包的小按钮。
@MainActor
final class ActionButton: NSButton {
    private let handler: () -> Void

    init(title: String, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(frame: .zero)
        self.title = title
        bezelStyle = .rounded
        controlSize = .small
        target = self
        action = #selector(run)
    }

    required init?(coder: NSCoder) { nil }

    @objc private func run() { handler() }
}

/// 取色后在鼠标旁边出现一下的小提示：色块加颜色值。
@MainActor
enum ColorToast {
    private static var window: NSPanel?

    static func show(text: String, color: NSColor) {
        window?.orderOut(nil)
        let label = NSTextField(labelWithString: L10n.format("picker.copied", text))
        label.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        label.textColor = .white
        let swatch = NSView(frame: NSRect(x: 10, y: 8, width: 16, height: 16))
        swatch.wantsLayer = true
        swatch.layer?.backgroundColor = color.cgColor
        swatch.layer?.cornerRadius = 4
        swatch.layer?.borderWidth = 1
        swatch.layer?.borderColor = NSColor.white.withAlphaComponent(0.6).cgColor
        let size = label.fittingSize
        let content = NSView(frame: NSRect(x: 0, y: 0, width: size.width + 46, height: 32))
        content.wantsLayer = true
        content.layer?.cornerRadius = 8
        content.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.8).cgColor
        label.frame = NSRect(x: 34, y: (32 - size.height) / 2, width: size.width, height: size.height)
        content.addSubview(swatch)
        content.addSubview(label)
        let mouse = NSEvent.mouseLocation
        let panel = NSPanel(contentRect: NSRect(x: mouse.x + 16, y: mouse.y - 44, width: content.frame.width, height: 32),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.level = .statusBar
        panel.ignoresMouseEvents = true
        panel.contentView = content
        panel.orderFrontRegardless()
        window = panel
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
            if window === panel {
                panel.orderOut(nil)
                window = nil
            }
        }
    }
}
