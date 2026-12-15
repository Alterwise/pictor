import AppKit
import PictorCore

/// 截图工具条上的操作按钮。
enum ToolbarAction {
    case undo, redo, pin, saveAs, copy, cancel, done, recognize, redact, qr, scroll, beautify, frame
}

/// 选区旁边的工具条：上面一行是工具和操作，选了工具后下面多一行样式栏（颜色、粗细、填充、方式）。
@MainActor
final class ToolbarView: NSView {
    var onTool: ((AnnotationTool?) -> Void)?
    var onAction: ((ToolbarAction) -> Void)?
    /// 点了一个现在不能用的按钮（比如画了标注后的「长截图」）：说明为什么。
    var onDisabledAction: ((ToolbarAction) -> Void)?
    var onStyle: ((AnnotationStyle) -> Void)?
    var onBrushMode: ((Bool) -> Void)?
    var onMeasureRectMode: ((Bool) -> Void)?

    private let mainBar = NSVisualEffectView()
    private let styleBar = NSVisualEffectView()
    private var toolButtons: [AnnotationTool: ToolButton] = [:]
    private var actionButtons: [ToolbarAction: ToolButton] = [:]
    private let styleStack = NSStackView()
    private var currentStyle = AnnotationStyle(color: .red, lineWidth: 3, fontSize: 16)
    private var currentStyleTool: AnnotationTool?

    static let rowHeight: CGFloat = 38
    static let rowGap: CGFloat = 6

    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        for bar in [mainBar, styleBar] {
            bar.material = .hudWindow
            bar.blendingMode = .withinWindow
            bar.state = .active
            bar.wantsLayer = true
            bar.layer?.cornerRadius = 9
            bar.layer?.masksToBounds = true
            bar.layer?.borderWidth = 0.5
            bar.layer?.borderColor = NSColor.white.withAlphaComponent(0.18).cgColor
            addSubview(bar)
        }
        appearance = NSAppearance(named: .darkAqua)
        buildMainBar()
        styleStack.orientation = .horizontal
        styleStack.spacing = 8
        styleStack.edgeInsets = NSEdgeInsets(top: 0, left: 10, bottom: 0, right: 10)
        styleStack.alignment = .centerY
        styleBar.addSubview(styleStack)
        styleBar.isHidden = true
        layoutBars()
    }

    required init?(coder: NSCoder) { nil }

    private func buildMainBar() {
        let stack = NSStackView()
        stack.orientation = .horizontal
        stack.spacing = 2
        stack.edgeInsets = NSEdgeInsets(top: 0, left: 6, bottom: 0, right: 6)
        stack.alignment = .centerY
        for tool in AnnotationTool.allCases {
            let button = ToolButton(symbol: Self.symbol(for: tool),
                                    tip: "\(L10n.text("tool.\(tool.rawValue)"))  \(String(tool.letter).uppercased())")
            button.onClick = { [weak self] in
                guard let self else { return }
                onTool?(button.isSelected ? nil : tool)
            }
            toolButtons[tool] = button
            stack.addArrangedSubview(button)
        }
        stack.addArrangedSubview(Separator())
        let actions: [(ToolbarAction, String, String)] = [
            (.undo, "arrow.uturn.backward", "toolbar.undo"), (.redo, "arrow.uturn.forward", "toolbar.redo"),
        ]
        for (action, symbol, key) in actions { add(action, symbol: symbol, key: key, to: stack) }
        stack.addArrangedSubview(Separator())
        add(.recognize, symbol: "text.viewfinder", key: "toolbar.recognize", to: stack)
        add(.redact, symbol: "eye.slash", key: "toolbar.redact", to: stack)
        add(.qr, symbol: "qrcode", key: "toolbar.qr", to: stack, tint: .systemYellow)
        actionButtons[.qr]?.isHidden = true
        stack.addArrangedSubview(Separator())
        add(.scroll, symbol: Self.scrollSymbol, key: "toolbar.scroll", to: stack)
        add(.beautify, symbol: "sparkles", key: "toolbar.beautify", to: stack)
        add(.frame, symbol: "laptopcomputer", key: "toolbar.frame", to: stack)
        stack.addArrangedSubview(Separator())
        add(.pin, symbol: "pin", key: "toolbar.pin", to: stack)
        add(.saveAs, symbol: "square.and.arrow.down", key: "toolbar.saveAs", to: stack)
        add(.copy, symbol: "doc.on.doc", key: "toolbar.copy", to: stack)
        stack.addArrangedSubview(Separator())
        add(.cancel, symbol: "xmark", key: "toolbar.cancel", to: stack)
        add(.done, symbol: "checkmark", key: "toolbar.done", to: stack, tint: .systemGreen)
        mainBar.addSubview(stack)
        stack.frame = NSRect(x: 0, y: 0, width: stack.fittingSize.width, height: Self.rowHeight)
        mainBar.frame.size = NSSize(width: stack.fittingSize.width, height: Self.rowHeight)
    }

    private func add(_ action: ToolbarAction, symbol: String, key: String, to stack: NSStackView, tint: NSColor? = nil) {
        let button = ToolButton(symbol: symbol, tip: L10n.text(key), tint: tint)
        button.onClick = { [weak self] in self?.onAction?(action) }
        button.onDisabledClick = { [weak self] in self?.onDisabledAction?(action) }
        actionButtons[action] = button
        stack.addArrangedSubview(button)
    }

    /// 整个工具条（含样式栏）的大小。
    var totalSize: NSSize {
        let width = max(mainBar.frame.width, styleBar.isHidden ? 0 : styleBar.frame.width)
        let height = Self.rowHeight + (styleBar.isHidden ? 0 : Self.rowGap + Self.rowHeight)
        return NSSize(width: width, height: height)
    }

    private func layoutBars() {
        mainBar.frame.origin = NSPoint(x: totalSize.width - mainBar.frame.width, y: 0)
        styleBar.frame.origin = NSPoint(x: totalSize.width - styleBar.frame.width, y: Self.rowHeight + Self.rowGap)
    }

    func setSelectedTool(_ tool: AnnotationTool?) {
        for (t, button) in toolButtons { button.isSelected = (t == tool) }
    }

    /// 长截图的图标：一个框上下拉长（和旁边「存储」的下箭头区分开）。菜单、长截图面板也用它。
    nonisolated static let scrollSymbol = "rectangle.expand.vertical"

    /// 图里认出了二维码时亮出二维码按钮。
    func setHasQRCode(_ has: Bool) {
        setHidden(.qr, !has)
    }

    /// 「长截图」按钮：能不能用、悬停说明（见 ScrollConversion）。
    func setScrollConversion(_ state: ScrollConversion, tip: String) {
        guard let button = actionButtons[.scroll] else { return }
        button.isEnabled = state == .enabled
        button.toolTip = tip
        button.setAccessibilityHelp(tip)
        setHidden(.scroll, state == .hidden)
    }

    private func setHidden(_ action: ToolbarAction, _ hidden: Bool) {
        guard let button = actionButtons[action], button.isHidden != hidden else { return }
        button.isHidden = hidden
        if let stack = mainBar.subviews.first as? NSStackView {
            stack.frame.size.width = stack.fittingSize.width
            mainBar.frame.size.width = stack.fittingSize.width
        }
        frame.size = totalSize
        layoutBars()
    }

    /// 某个按钮现在的状态（自测核对用）：没有这个按钮时为空。
    func buttonState(_ action: ToolbarAction) -> (hidden: Bool, enabled: Bool, tip: String?)? {
        actionButtons[action].map { ($0.isHidden, $0.isEnabled, $0.toolTip) }
    }

    /// 某个按钮在工具条里的位置（弹出二维码结果时用）。
    func frame(of action: ToolbarAction) -> NSRect? {
        guard let button = actionButtons[action] else { return nil }
        return button.convert(button.bounds, to: self)
    }

    func setUndoState(canUndo: Bool, canRedo: Bool) {
        actionButtons[.undo]?.isEnabled = canUndo
        actionButtons[.redo]?.isEnabled = canRedo
    }

    /// 刷新样式栏：tool 为 nil 时收起。
    func showStyle(for tool: AnnotationTool?, style: AnnotationStyle, brushMode: Bool, measureRectMode: Bool) {
        currentStyle = style
        currentStyleTool = tool
        styleStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        guard let tool, tool != .crop else {
            styleBar.isHidden = true
            frame.size = totalSize
            layoutBars()
            return
        }
        if tool.usesColor {
            for color in RGBA.presets {
                let swatch = Swatch(color: AnnotationRenderer.nsColor(color), selected: color == style.color)
                swatch.onClick = { [weak self] in self?.change { $0.color = color } }
                styleStack.addArrangedSubview(swatch)
            }
            let custom = ColorPickerButton(isCustom: !RGBA.presets.contains(style.color),
                                           color: AnnotationRenderer.nsColor(style.color))
            custom.toolTip = L10n.text("toolbar.customColor")
            custom.onClick = { [weak self] in self?.openColorPanel() }
            styleStack.addArrangedSubview(custom)
            styleStack.addArrangedSubview(Separator())
        }
        if let sizes = SizeOption.values(for: tool) {
            // 圆点从小到大：三档 5/9/13，箭头五档 4/7/10/13/16。
            let step: CGFloat = sizes.count > 3 ? 3 : 4, smallest: CGFloat = sizes.count > 3 ? 4 : 5
            let control = NSSegmentedControl(images: sizes.indices.map { Self.dot(size: smallest + CGFloat($0) * step) },
                                             trackingMode: .selectOne, target: self, action: #selector(sizeChanged(_:)))
            control.selectedSegment = SizeOption.index(of: style, tool: tool)
            control.toolTip = L10n.text(tool == .text || tool == .counter ? "toolbar.fontSize" : "toolbar.lineWidth")
            styleStack.addArrangedSubview(control)
        }
        if tool == .rectangle || tool == .ellipse {
            let fill = ToolButton(symbol: tool == .rectangle ? "square.fill" : "circle.fill", tip: L10n.text("toolbar.fill"))
            fill.isSelected = style.filled
            fill.onClick = { [weak self] in self?.change { $0.filled.toggle() } }
            styleStack.addArrangedSubview(fill)
        }
        if tool == .mosaic || tool == .blur {
            let mode = NSSegmentedControl(labels: [L10n.text("toolbar.box"), L10n.text("toolbar.brush")],
                                          trackingMode: .selectOne, target: self, action: #selector(brushModeChanged(_:)))
            mode.selectedSegment = brushMode ? 1 : 0
            styleStack.addArrangedSubview(mode)
        }
        if tool == .measure {
            let mode = NSSegmentedControl(labels: [L10n.text("toolbar.measureLine"), L10n.text("toolbar.measureRect")],
                                          trackingMode: .selectOne, target: self, action: #selector(measureModeChanged(_:)))
            mode.selectedSegment = measureRectMode ? 1 : 0
            styleStack.addArrangedSubview(mode)
        }
        if styleStack.arrangedSubviews.isEmpty {
            styleBar.isHidden = true
        } else {
            styleBar.isHidden = false
            let width = styleStack.fittingSize.width
            styleStack.frame = NSRect(x: 0, y: 0, width: width, height: Self.rowHeight)
            styleBar.frame.size = NSSize(width: width, height: Self.rowHeight)
        }
        frame.size = totalSize
        layoutBars()
    }

    private func change(_ body: (inout AnnotationStyle) -> Void) {
        var style = currentStyle
        body(&style)
        onStyle?(style)
    }

    /// 系统调色板。截图遮罩在很高的层级上，调色板要放到它上面才看得见。
    private func openColorPanel() {
        let panel = NSColorPanel.shared
        panel.showsAlpha = false
        panel.color = AnnotationRenderer.nsColor(currentStyle.color)
        panel.setTarget(self)
        panel.setAction(#selector(colorPanelChanged(_:)))
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 1)
        panel.orderFront(nil)
    }

    @objc private func colorPanelChanged(_ sender: NSColorPanel) {
        guard let c = sender.color.usingColorSpace(.sRGB) else { return }
        change { $0.color = RGBA(r: c.redComponent, g: c.greenComponent, b: c.blueComponent, a: 1) }
    }

    @objc private func sizeChanged(_ sender: NSSegmentedControl) {
        guard let tool = currentStyleTool else { return }
        change { SizeOption.apply(index: sender.selectedSegment, tool: tool, to: &$0) }
    }

    @objc private func brushModeChanged(_ sender: NSSegmentedControl) {
        onBrushMode?(sender.selectedSegment == 1)
    }

    @objc private func measureModeChanged(_ sender: NSSegmentedControl) {
        onMeasureRectMode?(sender.selectedSegment == 1)
    }

    static func symbol(for tool: AnnotationTool) -> String {
        switch tool {
        case .rectangle: return "rectangle"
        case .ellipse: return "circle"
        case .arrow: return "arrow.up.right"
        case .line: return "line.diagonal"
        case .pen: return "scribble"
        case .highlighter: return "highlighter"
        case .text: return "t.square"
        case .counter: return "1.circle"
        case .mosaic: return "checkerboard.rectangle"
        case .blur: return "drop.halffull"
        case .magnifier: return "plus.magnifyingglass"
        case .spotlight: return "flashlight.on.fill"
        case .crop: return "crop"
        case .measure: return "ruler"
        }
    }

    private static func dot(size: CGFloat) -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            NSColor.white.setFill()
            NSBezierPath(ovalIn: NSRect(x: 9 - size / 2, y: 9 - size / 2, width: size, height: size)).fill()
            return true
        }
        image.isTemplate = true
        return image
    }
}

/// 粗细 / 字号的档位：一般三档；箭头五档，调的是整根箭头的比例（见 ArrowGeometry）。
enum SizeOption {
    static func values(for tool: AnnotationTool) -> [CGFloat]? {
        switch tool {
        case .arrow: return ArrowGeometry.levels
        case .rectangle, .ellipse, .line, .pen: return [2, 4, 7]
        case .highlighter: return [10, 16, 26]
        case .text: return [14, 20, 30]
        case .counter: return [12, 16, 22]
        case .mosaic, .blur: return [16, 28, 44]
        default: return nil
        }
    }

    private static func usesFont(_ tool: AnnotationTool) -> Bool { tool == .text || tool == .counter }

    static func index(of style: AnnotationStyle, tool: AnnotationTool) -> Int {
        guard let values = values(for: tool) else { return 0 }
        let current = usesFont(tool) ? style.fontSize : style.lineWidth
        return values.indices.min(by: { abs(values[$0] - current) < abs(values[$1] - current) }) ?? 0
    }

    static func apply(index: Int, tool: AnnotationTool, to style: inout AnnotationStyle) {
        guard let values = values(for: tool), values.indices.contains(index) else { return }
        if usesFont(tool) { style.fontSize = values[index] } else { style.lineWidth = values[index] }
    }
}

/// 工具条上的一个图标按钮，选中时底下有一块高亮。
@MainActor
final class ToolButton: NSView {
    var onClick: (() -> Void)?
    var onDisabledClick: (() -> Void)?
    var isSelected = false { didSet { needsDisplay = true } }
    var isEnabled = true { didSet { alphaValue = isEnabled ? 1 : 0.35 } }
    private let image: NSImage?
    private let tint: NSColor?
    private var hovering = false { didSet { needsDisplay = true } }

    init(symbol: String, tip: String, tint: NSColor? = nil) {
        let config = NSImage.SymbolConfiguration(pointSize: 14, weight: .regular)
        image = NSImage(systemSymbolName: symbol, accessibilityDescription: tip)?.withSymbolConfiguration(config)
        self.tint = tint
        super.init(frame: NSRect(x: 0, y: 0, width: 30, height: 30))
        toolTip = tip
        setAccessibilityLabel(tip)
        setAccessibilityRole(.button)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    required init?(coder: NSCoder) { nil }

    override var intrinsicContentSize: NSSize { NSSize(width: 30, height: 30) }

    override func draw(_ dirtyRect: NSRect) {
        if isSelected || hovering {
            (isSelected ? NSColor.controlAccentColor : NSColor.white.withAlphaComponent(0.12)).setFill()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 6, yRadius: 6).fill()
        }
        guard let image else { return }
        let tinted = image.copy() as! NSImage
        tinted.lockFocus()
        (tint ?? .white).set()
        NSRect(origin: .zero, size: tinted.size).fill(using: .sourceAtop)
        tinted.unlockFocus()
        let size = tinted.size
        tinted.draw(in: NSRect(x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2,
                               width: size.width, height: size.height))
    }

    override func mouseEntered(with event: NSEvent) { hovering = isEnabled }
    override func mouseExited(with event: NSEvent) { hovering = false }
    override func mouseDown(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) {
        guard bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        guard isEnabled else { return onDisabledClick?() ?? () }
        onClick?()
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// 颜色圆点。
@MainActor
final class Swatch: NSView {
    var onClick: (() -> Void)?
    private let color: NSColor
    private let selected: Bool

    init(color: NSColor, selected: Bool) {
        self.color = color
        self.selected = selected
        super.init(frame: NSRect(x: 0, y: 0, width: 20, height: 20))
    }

    required init?(coder: NSCoder) { nil }

    override var intrinsicContentSize: NSSize { NSSize(width: 20, height: 20) }

    override func draw(_ dirtyRect: NSRect) {
        color.setFill()
        let dot = NSBezierPath(ovalIn: bounds.insetBy(dx: 3, dy: 3))
        dot.fill()
        NSColor.white.withAlphaComponent(0.6).setStroke()
        dot.lineWidth = 1
        dot.stroke()
        if selected {
            NSColor.white.setStroke()
            let ring = NSBezierPath(ovalIn: bounds.insetBy(dx: 0.75, dy: 0.75))
            ring.lineWidth = 1.5
            ring.stroke()
        }
    }

    override func mouseUp(with event: NSEvent) { onClick?() }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// 自选颜色：彩虹色圆圈，选了自定义颜色时中间显示那个颜色。
@MainActor
final class ColorPickerButton: NSView {
    var onClick: (() -> Void)?
    private let isCustom: Bool
    private let color: NSColor

    init(isCustom: Bool, color: NSColor) {
        self.isCustom = isCustom
        self.color = color
        super.init(frame: NSRect(x: 0, y: 0, width: 20, height: 20))
    }

    required init?(coder: NSCoder) { nil }

    override var intrinsicContentSize: NSSize { NSSize(width: 20, height: 20) }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let ring = bounds.insetBy(dx: 2, dy: 2)
        let colors: [NSColor] = [.systemRed, .systemOrange, .systemYellow, .systemGreen, .systemTeal, .systemBlue, .systemPurple]
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let radius = ring.width / 2 - 1.75
        ctx.setLineWidth(3.5)
        for (index, color) in colors.enumerated() {
            let start = CGFloat(index) / CGFloat(colors.count) * 2 * .pi
            let end = CGFloat(index + 1) / CGFloat(colors.count) * 2 * .pi
            ctx.setStrokeColor(color.cgColor)
            ctx.addArc(center: center, radius: radius, startAngle: start, endAngle: end + 0.02, clockwise: false)
            ctx.strokePath()
        }
        if isCustom {
            color.setFill()
            NSBezierPath(ovalIn: ring.insetBy(dx: 5, dy: 5)).fill()
            NSColor.white.setStroke()
            let outer = NSBezierPath(ovalIn: bounds.insetBy(dx: 0.75, dy: 0.75))
            outer.lineWidth = 1.5
            outer.stroke()
        }
    }

    override func mouseUp(with event: NSEvent) { onClick?() }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// 竖分隔线。
final class Separator: NSView {
    init() { super.init(frame: NSRect(x: 0, y: 0, width: 9, height: 20)) }
    required init?(coder: NSCoder) { nil }
    override var intrinsicContentSize: NSSize { NSSize(width: 9, height: 20) }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.white.withAlphaComponent(0.22).setFill()
        NSRect(x: 4, y: 2, width: 1, height: 16).fill()
    }
}
