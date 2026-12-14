import AppKit
import PictorCore
import SwiftUI

/// ⌃B 屏幕标注：每块屏盖一层透明窗口直接在上面画（不截图），下面的 App 点不到；
/// 小工具条选工具（画笔、高亮笔、箭头、方框、文字）和颜色，⌘Z 撤销，Esc 或再按 ⌃B 退出并全部清掉。
/// 录区域时标注窗口会被录进去。
@MainActor
final class ScreenAnnotator {
    static let tools: [AnnotationTool] = [.pen, .highlighter, .arrow, .rectangle, .text]
    static let colors: [RGBA] = [.red, .yellow, .green, .blue, .white, .black]

    private var panels: [KeyablePanel] = []
    private var views: [ScreenAnnotationView] = []
    private var toolbar: NSPanel?
    private(set) var model = ScreenAnnotationModel()
    /// 加标注的顺序（哪块屏），⌘Z 按这个倒着撤。
    private var history: [ScreenAnnotationView] = []
    var onWindowsChanged: (() -> Void)?

    var isActive: Bool { !panels.isEmpty }
    var windowNumbers: [Int] { panels.map(\.windowNumber) }
    var itemCount: Int { views.reduce(0) { $0 + $1.model.document.items.count } }

    func toggle() {
        isActive ? stop() : start()
    }

    func start() {
        guard !isActive else { return }
        model = ScreenAnnotationModel()
        for screen in NSScreen.screens {
            let panel = KeyablePanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel],
                                     backing: .buffered, defer: false)
            panel.level = .screenSaver
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = false
            panel.isReleasedWhenClosed = false
            panel.hidesOnDeactivate = false
            // 明确设成不忽略鼠标：透明的地方也收点击，下面的 App 点不到。
            panel.ignoresMouseEvents = false
            panel.acceptsMouseMovedEvents = true
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            let view = ScreenAnnotationView(frame: NSRect(origin: .zero, size: screen.frame.size), annotator: self)
            panel.contentView = view
            panel.orderFrontRegardless()
            panels.append(panel)
            views.append(view)
        }
        showToolbar()
        NSApp.activate()
        let mouseScreenPanel = panels.first(where: { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) }) ?? panels.first
        mouseScreenPanel?.makeKeyAndOrderFront(nil)
        NSCursor.crosshair.set()
        onWindowsChanged?()
    }

    func stop() {
        guard isActive else { return }
        views.forEach { $0.endTextEditing(commit: false) }
        panels.forEach { $0.orderOut(nil) }
        panels = []
        views = []
        history = []
        toolbar?.orderOut(nil)
        toolbar = nil
        NSCursor.arrow.set()
        onWindowsChanged?()
    }

    private func showToolbar() {
        let view = ScreenAnnotationToolbar(model: model, onUndo: { [weak self] in self?.undo() },
                                           onClear: { [weak self] in self?.clear() },
                                           onClose: { [weak self] in self?.stop() })
        let host = NSHostingView(rootView: view)
        let size = host.fittingSize
        let panel = KeyablePanel(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel],
                                 backing: .buffered, defer: false)
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 1)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentView = host
        let screen = NSScreen.screens.first(where: { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) }) ?? NSScreen.main!
        let visible = screen.visibleFrame
        panel.setFrameOrigin(CGPoint(x: visible.midX - size.width / 2, y: visible.maxY - size.height - 12))
        panel.orderFrontRegardless()
        toolbar = panel
    }

    func added(on view: ScreenAnnotationView) { history.append(view) }

    func undo() {
        guard let view = history.popLast() else { return }
        view.undo()
    }

    func clear() {
        views.forEach { $0.clearAll() }
        history = []
    }

    /// 调试入口用：在主屏上画一笔（屏内坐标）。
    func debugStroke(from: CGPoint, to: CGPoint) {
        guard let view = views.first(where: { $0.window?.screen?.frame.origin == .zero }) ?? views.first else { return }
        view.addDebugShape(from: from, to: to)
    }
}

@MainActor
@Observable
final class ScreenAnnotationModel {
    var tool: AnnotationTool = .pen
    var color: RGBA = .red

    func style(for tool: AnnotationTool) -> AnnotationStyle {
        var style = tool.defaultStyle
        style.color = color
        if tool == .text { style.fontSize = max(style.fontSize, 28) }
        return style
    }
}

/// 一块屏上的标注层：左上原点，坐标是屏内的点。
@MainActor
final class ScreenAnnotationView: NSView, NSTextFieldDelegate {
    private unowned let annotator: ScreenAnnotator
    let model: CanvasModel
    private var drawing: AnnotationShape?
    private var start: CGPoint?
    private var editor: NSTextField?
    private var editorOrigin: CGPoint = .zero

    init(frame: NSRect, annotator: ScreenAnnotator) {
        self.annotator = annotator
        // 屏幕标注没有底图：给一张 1×1 的透明图，画笔、箭头这些不会用到它。
        let blank = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        model = CanvasModel(baseImage: blank.makeImage()!, scale: 1, document: AnnotationDocument(canvasSize: frame.size))
        super.init(frame: frame)
    }

    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        AnnotationRenderer.drawAnnotations(model, in: ctx)
        if let drawing {
            let tool = annotator.model.tool
            AnnotationRenderer.draw(Annotation(shape: drawing, style: annotator.model.style(for: tool)), model: model, in: ctx)
        }
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: annotator.model.tool == .text ? .iBeam : .crosshair)
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeKey()
        let point = convert(event.locationInWindow, from: nil)
        if editor != nil {
            endTextEditing(commit: true)
            return
        }
        start = point
        switch annotator.model.tool {
        case .pen: drawing = .pen([point])
        case .highlighter: drawing = .highlighter([point])
        case .arrow: drawing = .arrow(from: point, to: point)
        case .rectangle: drawing = .rectangle(CGRect(origin: point, size: .zero))
        case .text:
            beginTextEditing(at: point)
            start = nil
        default: break
        }
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start, let current = drawing else { return }
        let point = convert(event.locationInWindow, from: nil)
        switch current {
        case let .pen(points): drawing = .pen(points + [point])
        case let .highlighter(points): drawing = .highlighter(points + [point])
        case .arrow: drawing = .arrow(from: start, to: point)
        case .rectangle: drawing = .rectangle(SelectionGeometry.rect(from: start, to: point, within: bounds))
        default: break
        }
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        defer {
            drawing = nil
            start = nil
            needsDisplay = true
        }
        guard let shape = drawing, isWorthKeeping(shape) else { return }
        _ = model.document.add(shape, style: annotator.model.style(for: annotator.model.tool))
        annotator.added(on: self)
    }

    private func isWorthKeeping(_ shape: AnnotationShape) -> Bool {
        switch shape {
        case let .pen(points), let .highlighter(points): return points.count > 1
        case let .arrow(a, b): return hypot(b.x - a.x, b.y - a.y) > 4
        case let .rectangle(rect): return rect.width > 3 && rect.height > 3
        default: return true
        }
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == VirtualKey.escape {
            annotator.stop()
            return
        }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags == .command, event.charactersIgnoringModifiers?.lowercased() == "z" {
            annotator.undo()
            return
        }
        super.keyDown(with: event)
    }

    func undo() {
        model.document.undo()
        needsDisplay = true
    }

    func clearAll() {
        endTextEditing(commit: false)
        model.document = AnnotationDocument(canvasSize: bounds.size)
        needsDisplay = true
    }

    // MARK: - 文字

    private func beginTextEditing(at point: CGPoint) {
        let style = annotator.model.style(for: .text)
        let field = NSTextField(string: "")
        field.font = .systemFont(ofSize: style.fontSize, weight: .semibold)
        field.textColor = AnnotationRenderer.nsColor(style.color)
        field.backgroundColor = NSColor.black.withAlphaComponent(0.15)
        field.drawsBackground = true
        field.isBordered = false
        field.focusRingType = .none
        field.delegate = self
        field.placeholderString = L10n.text("annotate.textPlaceholder")
        let height = ceil(style.fontSize * 1.4)
        field.frame = NSRect(x: point.x, y: point.y - height / 2, width: 320, height: height)
        addSubview(field)
        window?.makeKey()
        window?.makeFirstResponder(field)
        editor = field
        editorOrigin = CGPoint(x: point.x + 2, y: point.y - height / 2)
    }

    func endTextEditing(commit: Bool) {
        guard let field = editor else { return }
        editor = nil
        let text = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        field.removeFromSuperview()
        window?.makeFirstResponder(self)
        guard commit, !text.isEmpty else { return }
        let style = annotator.model.style(for: .text)
        let size = AnnotationRenderer.textSize(text, style: style)
        _ = model.document.add(.text(origin: editorOrigin, string: text, size: size), style: style)
        annotator.added(on: self)
        needsDisplay = true
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        if selector == #selector(NSResponder.insertNewline(_:)) {
            endTextEditing(commit: true)
            return true
        }
        if selector == #selector(NSResponder.cancelOperation(_:)) {
            endTextEditing(commit: false)
            return true
        }
        return false
    }

    func addDebugShape(from: CGPoint, to: CGPoint) {
        let tool = annotator.model.tool
        let shape: AnnotationShape
        switch tool {
        case .rectangle: shape = .rectangle(SelectionGeometry.rect(from: from, to: to, within: bounds))
        case .arrow: shape = .arrow(from: from, to: to)
        case .highlighter: shape = .highlighter([from, CGPoint(x: (from.x + to.x) / 2, y: from.y), to])
        default: shape = .pen([from, CGPoint(x: (from.x + to.x) / 2, y: to.y), to])
        }
        _ = model.document.add(shape, style: annotator.model.style(for: tool))
        annotator.added(on: self)
        needsDisplay = true
    }
}

/// 屏幕标注的小工具条。
struct ScreenAnnotationToolbar: View {
    @Bindable var model: ScreenAnnotationModel
    let onUndo: () -> Void
    let onClear: () -> Void
    let onClose: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            ForEach(ScreenAnnotator.tools, id: \.self) { tool in
                Button { model.tool = tool } label: {
                    Image(systemName: Self.symbol(tool)).frame(width: 22, height: 22)
                }
                .buttonStyle(.borderless)
                .padding(3)
                .background(RoundedRectangle(cornerRadius: 6).fill(model.tool == tool ? Color.accentColor.opacity(0.25) : .clear))
                .help(L10n.text("tool.\(tool.rawValue)"))
            }
            Divider().frame(height: 22)
            ForEach(ScreenAnnotator.colors, id: \.self) { color in
                Button { model.color = color } label: {
                    Circle()
                        .fill(Color(nsColor: AnnotationRenderer.nsColor(color)))
                        .frame(width: 16, height: 16)
                        .overlay(Circle().strokeBorder(Color.primary.opacity(model.color == color ? 0.9 : 0.25),
                                                       lineWidth: model.color == color ? 2 : 1))
                }
                .buttonStyle(.borderless)
            }
            Divider().frame(height: 22)
            Button(action: onUndo) { Image(systemName: "arrow.uturn.backward") }
                .buttonStyle(.borderless)
                .help(L10n.text("annotate.undo"))
            Button(action: onClear) { Image(systemName: "trash") }
                .buttonStyle(.borderless)
                .help(L10n.text("annotate.clear"))
            Button(action: onClose) { Image(systemName: "xmark.circle.fill") }
                .buttonStyle(.borderless)
                .help(L10n.text("annotate.close"))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(.regularMaterial, in: Capsule())
        .fixedSize()
    }

    static func symbol(_ tool: AnnotationTool) -> String {
        switch tool {
        case .pen: return "pencil.tip"
        case .highlighter: return "highlighter"
        case .arrow: return "arrow.up.right"
        case .rectangle: return "rectangle"
        case .text: return "t.square"
        default: return "circle"
        }
    }
}
