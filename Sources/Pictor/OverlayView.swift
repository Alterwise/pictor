import AppKit
import PictorCore

/// 一块屏的遮罩：画暗色、选区、窗口高亮、放大镜、标注；处理框选、调整选区、标注、按键。
/// 左上原点（flipped），坐标就是这块屏的屏内坐标（点）。
@MainActor
final class OverlayView: NSView {
    let display: Display
    private let frozenImage: CGImage?
    private let windows: [CapturableWindow]
    private unowned let session: CaptureSession

    private enum Stage { case choosing, dragging(start: CGPoint), selected }
    private enum Adjust { case none, moving(start: CGPoint, original: CGRect), resizing(SelectionHandle) }

    private var stage: Stage = .choosing
    private var adjust: Adjust = .none
    private var mouse: CGPoint?
    private var hoverWindow: CapturableWindow?
    private var canvasInteraction = false
    /// 框选（或调整中）的选区；选窗口时是窗口在屏上的范围。
    private(set) var selectionRect: CGRect?
    private(set) var isAreaSelection = false
    private(set) var canvasController: CanvasController?
    /// 画布刚建好时左上角在屏内的位置；裁剪后画布的位置 = 它 + 裁剪偏移。
    private var canvasOrigin = CGPoint.zero
    /// 底图要不要自己画：区域截图时底图就是定格图，背景层已经显示了；选窗口、重新编辑时要画。
    private var drawsBase = false
    private var toolbar: ToolbarView?
    private var textEditor: InlineTextEditor?
    private var loadingWindow = false
    /// 点选的窗口在屏上的范围：从窗口截图转长截图时按它采集（框选和重新编辑时为空）。
    private var selectedWindowRect: CGRect?

    init(frame: NSRect, display: Display, frozenImage: CGImage?, windows: [CapturableWindow], session: CaptureSession) {
        self.display = display
        self.frozenImage = frozenImage
        self.windows = windows
        self.session = session
        super.init(frame: frame)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeAlways, .inVisibleRect, .cursorUpdate],
                                       owner: self, userInfo: nil))
    }

    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    var hasSelection: Bool { selectionRect != nil || draggingRect != nil }

    /// 画布现在在屏上的范围。
    var canvasRect: CGRect? {
        guard let canvasController else { return nil }
        let doc = canvasController.document
        return CGRect(x: canvasOrigin.x + doc.cropOrigin.x, y: canvasOrigin.y + doc.cropOrigin.y,
                      width: doc.canvasSize.width, height: doc.canvasSize.height)
    }

    private var draggingRect: CGRect? {
        guard case let .dragging(start) = stage, let mouse else { return nil }
        return SelectionGeometry.rect(from: start, to: mouse, within: bounds)
    }

    private var isPresetMode: Bool { if case .preset = session.mode { return true } else { return false } }

    /// 还能调整选区：框选的、还没画标注、没选工具。
    private var canAdjustSelection: Bool {
        guard isAreaSelection, let canvasController else { return false }
        return canvasController.document.items.isEmpty && canvasController.document.cropOrigin == .zero
            && canvasController.tool == nil
    }

    private var presetBox: CGRect? {
        guard isPresetMode, case .choosing = stage, let mouse, !session.settings.presetSizes.isEmpty else { return nil }
        let sizes = session.settings.presetSizes
        let size = sizes[session.presetIndex % sizes.count]
        return SelectionGeometry.presetBox(pixelSize: size, scale: display.scale, centeredAt: mouse, within: bounds)
    }

    // MARK: - 选区

    func refreshHover() {
        guard let window else { return }
        let point = convert(window.mouseLocationOutsideOfEventStream, from: nil)
        mouse = bounds.contains(point) ? point : nil
        updateHover()
        needsDisplay = true
    }

    private func updateHover() {
        guard case .choosing = stage, !isPresetMode, !session.isColorPicker, let mouse,
              !session.hasSelection(elsewhere: self) else {
            hoverWindow = nil
            return
        }
        hoverWindow = SelectionGeometry.window(at: mouse, in: windows)
    }

    /// 选定一块区域（框选、⌘A、上次区域、预设尺寸）。
    func select(rect: CGRect) {
        guard let frozenImage, rect.width >= 2, rect.height >= 2 else { return }
        session.becameActive(self)
        let pixels = SelectionGeometry.pixelRect(rect, scale: display.scale)
        guard let cropped = frozenImage.cropping(to: pixels) else { return }
        let snapped = CGRect(x: pixels.minX / display.scale, y: pixels.minY / display.scale,
                             width: pixels.width / display.scale, height: pixels.height / display.scale)
        selectionRect = snapped
        isAreaSelection = true
        selectedWindowRect = nil
        drawsBase = false
        stage = .selected
        hoverWindow = nil
        installCanvas(CanvasModel(baseImage: cropped, scale: display.scale), origin: snapped.origin)
    }

    func selectWindowUnderMouse() {
        refreshHover()
        guard let mouse, let window = SelectionGeometry.window(at: mouse, in: windows) else { return }
        selectWindow(window)
    }

    /// 调试入口用：按所属 App 的名字找这块屏上最前面的窗口并选中。
    func selectWindow(owner: String) {
        let ids = ScreenCapturer.windowIDs(ownedBy: owner)
        guard let window = windows.first(where: { ids.contains($0.id) }) else { return }
        selectWindow(window)
    }

    private func selectWindow(_ window: CapturableWindow) {
        if session.purpose == .record {
            // 录屏只要知道是哪个窗口，不用先截一张。
            session.finishRecord(.window(id: window.id, display: display, frame: window.frame))
            return
        }
        if session.purpose == .scroll {
            // 长截图按窗口在屏上的范围采集。
            session.finishScroll(display: display, rect: SelectionGeometry.highlight(for: window, within: bounds))
            return
        }
        guard let frozen = session.frozen, !loadingWindow else { return }
        session.becameActive(self)
        loadingWindow = true
        stage = .selected
        hoverWindow = nil
        selectionRect = window.frame
        selectedWindowRect = SelectionGeometry.highlight(for: window, within: bounds)
        needsDisplay = true
        Task { @MainActor in
            defer { loadingWindow = false }
            do {
                let (image, scale, offset) = try await ScreenCapturer.captureWindow(id: window.id, in: frozen.content,
                                                                                     shadow: session.settings.windowShadow,
                                                                                     square: session.settings.cornerStyle.action(for: .window) == .squareWindow)
                let size = CGSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)
                // 让图里的窗口本体和屏幕上的窗口对齐，阴影露在四周。
                let origin = CGPoint(x: (window.frame.minX - offset.x / scale).rounded(),
                                     y: (window.frame.minY - offset.y / scale).rounded())
                selectionRect = CGRect(origin: origin, size: size)
                isAreaSelection = false
                drawsBase = true
                installCanvas(CanvasModel(baseImage: image, scale: scale), origin: origin)
            } catch {
                // 截不到窗口本身（比如窗口刚关了），就按窗口范围从定格图里裁。
                select(rect: SelectionGeometry.highlight(for: window, within: bounds))
            }
        }
    }

    /// 重新编辑一张截好的图（标注已经画进图里）：放在屏幕中间，太大就缩到屏幕的八成以内。
    /// 缩小显示时换一个更大的倍数包一层，导出的像素尺寸不变。
    func beginReedit(_ model: CanvasModel) {
        let size = model.document.canvasSize
        let fit = min(1, bounds.width * 0.8 / size.width, bounds.height * 0.8 / size.height)
        let shownModel = fit < 1 ? CanvasModel(baseImage: model.baseImage, scale: model.scale / fit) : model
        let shown = shownModel.document.canvasSize
        let origin = CGPoint(x: ((bounds.width - shown.width) / 2).rounded(), y: ((bounds.height - shown.height) / 2).rounded())
        selectionRect = CGRect(origin: origin, size: shown)
        isAreaSelection = false
        selectedWindowRect = nil
        drawsBase = true
        stage = .selected
        installCanvas(shownModel, origin: origin)
    }

    func clearSelection() {
        endTextEditing(commit: true)
        selectionRect = nil
        selectedWindowRect = nil
        canvasController = nil
        toolbar?.removeFromSuperview()
        toolbar = nil
        stage = .choosing
        adjust = .none
        canvasInteraction = false
        needsDisplay = true
    }

    func teardown() {
        endTextEditing(commit: false)
        toolbar?.removeFromSuperview()
        toolbar = nil
    }

    private func installCanvas(_ model: CanvasModel, origin: CGPoint) {
        let controller = CanvasController(model: model, settings: session.settings)
        controller.onChange = { [weak self] in self?.canvasChanged() }
        controller.onSelectionChanged = { [weak self] in self?.updateToolbarState() }
        controller.onCanvasResized = { [weak self] in self?.layoutToolbar() }
        controller.onEditText = { [weak self] id, origin, string, style in
            self?.beginTextEditing(id: id, origin: origin, string: string, style: style)
        }
        if let previousTool = canvasController?.tool { controller.tool = previousTool }
        canvasController = controller
        canvasOrigin = origin
        if session.purpose == .record, let rect = selectionRect {
            // ⌃W：框好区域（或 ⌘A 整屏）就交给录屏控制条。
            let display = self.display
            DispatchQueue.main.async { [weak self] in self?.session.finishRecord(.area(display: display, rect: rect)) }
            needsDisplay = true
            return
        }
        if session.purpose == .scroll, let rect = selectionRect {
            let display = self.display
            DispatchQueue.main.async { [weak self] in self?.session.finishScroll(display: display, rect: rect) }
            needsDisplay = true
            return
        }
        if session.purpose == .frame {
            // ⌃R：框好就打开带壳面板。
            DispatchQueue.main.async { [weak self] in self?.session.finish(.frame) }
            needsDisplay = true
            return
        }
        if session.purpose != .edit {
            // ⌃O / ⌃T：框好就识别，不出工具条。
            DispatchQueue.main.async { [weak self] in self?.session.finish(.recognize) }
            needsDisplay = true
            return
        }
        if toolbar == nil { installToolbar() }
        updateToolbarState()
        layoutToolbar()
        needsDisplay = true
        detectQRCodes(in: model)
    }

    private(set) var qrCodes: [String] = []

    /// 调试入口用：在某点取色（取色模式下会结束会话）。
    func debugPick(at point: CGPoint) {
        mouse = point
        copyColorUnderMouse(alternate: false, finishing: session.isColorPicker)
    }

    /// 调试入口用：点「自动打码」。
    func debugRedact() { autoRedact() }
    private var qrPopover: QRPopover?

    private func detectQRCodes(in model: CanvasModel) {
        qrCodes = []
        toolbar?.setHasQRCode(false)
        let image = model.baseImage
        Task { @MainActor [weak self] in
            let codes = await TextRecognizer.barcodes(in: image)
            guard let self, canvasController?.model === model else { return }
            qrCodes = codes
            toolbar?.setHasQRCode(!codes.isEmpty)
            layoutToolbar()
        }
    }

    private func showQRCodes() {
        if let qrPopover {
            qrPopover.removeFromSuperview()
            self.qrPopover = nil
            return
        }
        guard !qrCodes.isEmpty, let toolbar, let buttonFrame = toolbar.frame(of: .qr) else { return }
        let popover = QRPopover(codes: qrCodes)
        popover.onDone = { [weak self] in
            self?.qrPopover?.removeFromSuperview()
            self?.qrPopover = nil
            self?.notice(L10n.text("qr.done"))
        }
        let anchor = toolbar.convert(buttonFrame, to: self)
        var origin = CGPoint(x: anchor.midX - popover.frame.width / 2, y: toolbar.frame.maxY + 6)
        if origin.y + popover.frame.height > bounds.maxY { origin.y = toolbar.frame.minY - popover.frame.height - 6 }
        origin.x = min(max(origin.x, 4), bounds.maxX - popover.frame.width - 4)
        popover.frame.origin = origin
        addSubview(popover)
        qrPopover = popover
    }

    private func notice(_ text: String) {
        guard let toolbar else { return }
        NoticeView(text: text).show(in: self, below: toolbar.frame)
    }

    /// 一键自动打码：识别文字，按六类规则找出敏感信息，每处盖一个马赛克（一步撤销）。
    private func autoRedact() {
        guard let controller = canvasController else { return }
        let model = controller.model
        guard let crop = model.baseImage.cropping(to: model.cropPixelRect) else { return }
        let kinds = session.settings.redactKinds
        notice(L10n.text("redact.working"))
        Task { @MainActor [weak self] in
            let lines = await TextRecognizer.recognize(crop)
            guard let self, canvasController === controller else { return }
            let size = CGSize(width: crop.width, height: crop.height)
            var rects: [CGRect] = []
            for line in lines {
                for match in SensitiveDetector.matches(in: line.text, kinds: kinds) {
                    guard let box = TextRecognizer.box(of: match.range, in: line, imageSize: size) else { continue }
                    let points = CGRect(x: box.minX / model.scale, y: box.minY / model.scale,
                                        width: box.width / model.scale, height: box.height / model.scale)
                    rects.append(points.insetBy(dx: -2, dy: -2))
                }
            }
            let style = session.settings.style(for: .mosaic)
            controller.model.document.add(contentsOf: rects.map { AnnotationShape.mosaic($0) }, style: style)
            canvasChanged()
            notice(rects.isEmpty ? L10n.text("redact.none") : L10n.format("redact.done", rects.count))
        }
    }

    private func canvasChanged() {
        updateToolbarState()
        needsDisplay = true
    }

    // MARK: - 工具条

    private func installToolbar() {
        let toolbar = ToolbarView(frame: .zero)
        toolbar.onTool = { [weak self] tool in self?.setTool(tool) }
        toolbar.onAction = { [weak self] action in self?.perform(action) }
        toolbar.onDisabledAction = { [weak self] action in
            if action == .scroll { self?.notice(L10n.text("toolbar.scroll.disabled")) }
        }
        toolbar.onStyle = { [weak self] style in
            self?.canvasController?.applyStyle(style)
            self?.updateToolbarState()
        }
        toolbar.onBrushMode = { [weak self] on in
            self?.canvasController?.brushMode = on
            self?.updateToolbarState()
        }
        toolbar.onMeasureRectMode = { [weak self] on in
            self?.canvasController?.measureRectMode = on
            self?.updateToolbarState()
        }
        addSubview(toolbar)
        self.toolbar = toolbar
    }

    func setTool(_ tool: AnnotationTool?) {
        endTextEditing(commit: true)
        canvasController?.tool = tool
        updateToolbarState()
        window?.makeFirstResponder(self)
    }

    private func updateToolbarState() {
        guard let toolbar, let controller = canvasController else { return }
        toolbar.setSelectedTool(controller.tool)
        toolbar.setUndoState(canUndo: controller.document.canUndo, canRedo: controller.document.canRedo)
        let conversion = scrollConversion
        let shortcut = session.settings.shortcuts[.scrollCapture].map(KeyComboFormatter.string(for:))
        toolbar.setScrollConversion(conversion, tip: ScrollConversion.tip(
            title: L10n.text("toolbar.scroll"), shortcut: shortcut,
            line: L10n.text(conversion == .disabled ? "toolbar.scroll.disabled" : "toolbar.scroll.detail")))
        toolbar.showStyle(for: controller.styleTool, style: controller.currentStyle,
                          brushMode: controller.brushMode, measureRectMode: controller.measureRectMode)
        layoutToolbar()
    }

    private func layoutToolbar() {
        guard let toolbar, let rect = canvasRect ?? selectionRect else { return }
        let visible = rect.intersection(bounds)
        let frame = ToolbarPlacement.frame(size: toolbar.totalSize, selection: visible.isNull ? rect : visible,
                                           within: bounds, gap: 8)
        toolbar.frame = frame
        needsDisplay = true
    }

    /// 「长截图」按钮现在的状态：框选的区域、点选的窗口能转；画了标注或裁剪过先禁用；重新编辑的图不显示。
    var scrollConversion: ScrollConversion {
        let source: ScrollConversion.Source = isAreaSelection ? .area : (selectedWindowRect != nil ? .window : .reedit)
        return ScrollConversion.state(source: source, hasEdits: canvasController?.document.hasEdits ?? false)
    }

    /// 这张图从哪来（截图边角按它处理）：框选的区域、点选的窗口，或重新编辑的图（长截图拼好的图算区域）。
    var shotSource: ShotSource {
        isAreaSelection ? .area : (selectedWindowRect != nil ? .window : session.reeditSource)
    }

    /// 转长截图用哪块屏幕：框选的区域，或点选的窗口在屏上的范围。
    var scrollConversionRect: CGRect? { isAreaSelection ? selectionRect : selectedWindowRect }

    private func perform(_ action: ToolbarAction) {
        endTextEditing(commit: true)
        switch action {
        case .undo: canvasController?.undo()
        case .redo: canvasController?.redo()
        case .pin: session.finish(.pin)
        case .saveAs: session.finish(.saveAs)
        case .copy: session.finish(.copyOnly)
        case .cancel: session.cancel()
        case .done: session.finish(.done)
        case .recognize: session.finish(.recognize)
        case .redact: autoRedact()
        case .qr: showQRCodes()
        case .scroll:
            // 用当前选区直接开始长截图，和 ⌃⇧L 框选后一样（标注会丢，所以画了标注时按钮是禁用的）。
            guard scrollConversion == .enabled, let rect = scrollConversionRect else { return NSSound.beep() }
            session.finishScroll(display: display, rect: rect)
        case .beautify: session.finish(.beautify)
        case .frame: session.finish(.frame)
        }
    }

    // MARK: - 文字

    private func beginTextEditing(id: UUID?, origin: CGPoint, string: String, style: AnnotationStyle) {
        endTextEditing(commit: true)
        guard let canvas = canvasRect else { return }
        let editor = InlineTextEditor(style: style, initial: string)
        editor.frame.origin = CGPoint(x: canvas.minX + origin.x, y: canvas.minY + origin.y)
        editor.onFinish = { [weak self] commit in self?.endTextEditing(commit: commit) }
        editor.annotationID = id
        editor.canvasOrigin = origin
        canvasController?.hiddenWhileEditing = id
        addSubview(editor)
        textEditor = editor
        editor.fitToText()
        window?.makeFirstResponder(editor)
    }

    private func endTextEditing(commit: Bool) {
        guard let editor = textEditor else { return }
        textEditor = nil
        let string = commit ? editor.string : (editor.originalString)
        canvasController?.commitText(id: editor.annotationID, origin: editor.canvasOrigin, string: string, style: editor.style)
        editor.removeFromSuperview()
        window?.makeFirstResponder(self)
    }

    // MARK: - 画

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        if session.isColorPicker {
            // 取色时不压暗，颜色才看得准；只画放大镜。
            if let mouse { drawMagnifier(at: mouse, ctx: ctx) }
            return
        }
        let elsewhere = session.hasSelection(elsewhere: self)
        let clear: CGRect? = elsewhere ? nil : (draggingRect ?? canvasRect ?? selectionRect
            ?? presetBox ?? hoverWindow.map { SelectionGeometry.highlight(for: $0, within: bounds) })

        // 暗色遮罩，选区（或高亮的窗口）那块留亮。
        ctx.saveGState()
        let dim = CGMutablePath()
        dim.addRect(bounds)
        if let clear { dim.addRect(clear) }
        ctx.addPath(dim)
        ctx.setFillColor(NSColor.black.withAlphaComponent(drawsBase ? 0.5 : 0.38).cgColor)
        ctx.fillPath(using: .evenOdd)
        ctx.restoreGState()

        if let canvas = canvasRect, let controller = canvasController {
            ctx.saveGState()
            ctx.translateBy(x: canvas.minX, y: canvas.minY)
            ctx.clip(to: CGRect(origin: .zero, size: canvas.size))
            if drawsBase { AnnotationRenderer.drawBase(controller.model, in: ctx) }
            controller.draw(in: ctx)
            ctx.restoreGState()
        }

        if !elsewhere {
            if let rect = draggingRect ?? canvasRect ?? selectionRect {
                drawSelectionFrame(rect, ctx: ctx, knobs: canAdjustSelection || draggingRect != nil)
                drawSizeLabel(for: rect, ctx: ctx)
            } else if let box = presetBox {
                drawSelectionFrame(box, ctx: ctx, knobs: false)
                drawSizeLabel(for: box, ctx: ctx)
            } else if let hoverWindow {
                let rect = SelectionGeometry.highlight(for: hoverWindow, within: bounds)
                ctx.setStrokeColor(NSColor.controlAccentColor.cgColor)
                ctx.setLineWidth(3)
                ctx.stroke(rect.insetBy(dx: 1.5, dy: 1.5))
            }
        }
        if loadingWindow, let rect = selectionRect {
            let text = NSAttributedString(string: "…", attributes: [.font: NSFont.systemFont(ofSize: 28, weight: .bold),
                                                                    .foregroundColor: NSColor.white])
            text.draw(at: CGPoint(x: rect.midX - 10, y: rect.midY - 18))
        }
        if showsMagnifier, let mouse { drawMagnifier(at: mouse, ctx: ctx) }
    }

    private var showsMagnifier: Bool {
        guard session.settings.magnifier, frozenImage != nil, textEditor == nil else { return false }
        switch stage {
        case .choosing, .dragging: return !session.hasSelection(elsewhere: self) || draggingRect != nil
        case .selected: if case .resizing = adjust { return true } else { return false }
        }
    }

    private func drawSelectionFrame(_ rect: CGRect, ctx: CGContext, knobs: Bool) {
        ctx.saveGState()
        ctx.setStrokeColor(NSColor.controlAccentColor.cgColor)
        ctx.setLineWidth(1.5)
        ctx.stroke(rect.insetBy(dx: -0.75, dy: -0.75))
        if knobs {
            for handle in SelectionHandle.allCases {
                let p = Self.point(of: handle, in: rect)
                let knob = CGRect(x: p.x - 4, y: p.y - 4, width: 8, height: 8)
                ctx.setFillColor(NSColor.white.cgColor)
                ctx.fillEllipse(in: knob)
                ctx.setStrokeColor(NSColor.controlAccentColor.cgColor)
                ctx.setLineWidth(1.5)
                ctx.strokeEllipse(in: knob)
            }
        }
        ctx.restoreGState()
    }

    private func drawSizeLabel(for rect: CGRect, ctx: CGContext) {
        let pixels = SelectionGeometry.pixelRect(rect, scale: canvasController?.model.scale ?? display.scale)
        let text = NSAttributedString(string: "\(Int(pixels.width)) × \(Int(pixels.height))", attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium),
            .foregroundColor: NSColor.white,
        ])
        let size = text.size()
        var origin = CGPoint(x: rect.minX, y: rect.minY - size.height - 10)
        if origin.y < bounds.minY + 2 { origin.y = rect.minY + 6; origin.x += 6 }
        let box = CGRect(x: origin.x, y: origin.y, width: size.width + 12, height: size.height + 4)
        ctx.setFillColor(NSColor.black.withAlphaComponent(0.7).cgColor)
        ctx.addPath(CGPath(roundedRect: box, cornerWidth: 4, cornerHeight: 4, transform: nil))
        ctx.fillPath()
        text.draw(at: CGPoint(x: box.minX + 6, y: box.minY + 2))
    }

    private func drawMagnifier(at point: CGPoint, ctx: CGContext) {
        guard let frozenImage else { return }
        let zoomBox: CGFloat = 120, cells = 15
        let px = Int((point.x * display.scale).rounded(.down)), py = Int((point.y * display.scale).rounded(.down))
        let half = cells / 2
        let source = CGRect(x: px - half, y: py - half, width: cells, height: cells)
        var origin = CGPoint(x: point.x + 22, y: point.y + 22)
        let totalHeight = zoomBox + 40
        if origin.x + zoomBox > bounds.maxX { origin.x = point.x - 22 - zoomBox }
        if origin.y + totalHeight > bounds.maxY { origin.y = point.y - 22 - totalHeight }
        let box = CGRect(origin: origin, size: CGSize(width: zoomBox, height: zoomBox))

        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: 2), blur: 8, color: NSColor.black.withAlphaComponent(0.4).cgColor)
        ctx.setFillColor(NSColor.black.cgColor)
        ctx.fill(box)
        ctx.restoreGState()
        if let cropped = frozenImage.cropping(to: source) {
            ctx.saveGState()
            ctx.interpolationQuality = .none
            // 裁出来的块在屏幕边上时会小于 15×15，按实际大小放。
            let cell = zoomBox / CGFloat(cells)
            let dx = CGFloat(max(0, -(px - half))) * cell, dy = CGFloat(max(0, -(py - half))) * cell
            AnnotationRenderer.drawImage(cropped, in: CGRect(x: box.minX + dx, y: box.minY + dy,
                                                             width: CGFloat(cropped.width) * cell,
                                                             height: CGFloat(cropped.height) * cell), ctx: ctx)
            ctx.restoreGState()
            ctx.setStrokeColor(NSColor.controlAccentColor.withAlphaComponent(0.9).cgColor)
            ctx.setLineWidth(1)
            ctx.stroke(CGRect(x: box.minX + CGFloat(half) * cell, y: box.minY + CGFloat(half) * cell, width: cell, height: cell))
        }
        ctx.setStrokeColor(NSColor.white.cgColor)
        ctx.setLineWidth(1.5)
        ctx.stroke(box)

        let color = PixelSampler.color(in: frozenImage, x: px, y: py)
        let colorText = color.map { session.settings.colorFormat == .hsl ? ColorFormat.hsl.string(PixelSampler.rgb8($0)) : PixelSampler.hex($0) } ?? "—"
        let info = NSAttributedString(string: "\(px), \(py)\n\(colorText)",
                                      attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium),
                                                   .foregroundColor: NSColor.white])
        let infoBox = CGRect(x: box.minX, y: box.maxY + 4, width: zoomBox, height: 36)
        ctx.setFillColor(NSColor.black.withAlphaComponent(0.75).cgColor)
        ctx.addPath(CGPath(roundedRect: infoBox, cornerWidth: 4, cornerHeight: 4, transform: nil))
        ctx.fillPath()
        if let color {
            ctx.setFillColor(color.cgColor)
            ctx.fill(CGRect(x: infoBox.maxX - 22, y: infoBox.minY + 8, width: 14, height: 14))
        }
        info.draw(at: CGPoint(x: infoBox.minX + 6, y: infoBox.minY + 3))
    }

    private static func point(of handle: SelectionHandle, in r: CGRect) -> CGPoint {
        switch handle {
        case .topLeft: return CGPoint(x: r.minX, y: r.minY)
        case .top: return CGPoint(x: r.midX, y: r.minY)
        case .topRight: return CGPoint(x: r.maxX, y: r.minY)
        case .right: return CGPoint(x: r.maxX, y: r.midY)
        case .bottomRight: return CGPoint(x: r.maxX, y: r.maxY)
        case .bottom: return CGPoint(x: r.midX, y: r.maxY)
        case .bottomLeft: return CGPoint(x: r.minX, y: r.maxY)
        case .left: return CGPoint(x: r.minX, y: r.midY)
        }
    }

    // MARK: - 鼠标

    private func location(_ event: NSEvent) -> CGPoint { convert(event.locationInWindow, from: nil) }

    override func mouseMoved(with event: NSEvent) {
        mouse = location(event)
        updateHover()
        updateCursor()
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        mouse = nil
        hoverWindow = nil
        needsDisplay = true
    }

    override func cursorUpdate(with event: NSEvent) { updateCursor() }

    private func updateCursor() {
        guard let mouse else { return }
        if case .selected = stage, let controller = canvasController, let canvas = canvasRect {
            if controller.tool == .text, canvas.contains(mouse) { NSCursor.iBeam.set(); return }
            if controller.tool != nil, canvas.contains(mouse) { NSCursor.crosshair.set(); return }
            if canAdjustSelection, let rect = selectionRect, let hit = SelectionGeometry.hit(mouse, on: rect, tolerance: 6) {
                switch hit {
                case .inside: NSCursor.openHand.set()
                case let .handle(h): (h == .left || h == .right ? NSCursor.resizeLeftRight
                    : h == .top || h == .bottom ? NSCursor.resizeUpDown : NSCursor.crosshair).set()
                }
                return
            }
            NSCursor.arrow.set()
            return
        }
        NSCursor.crosshair.set()
    }

    override func mouseDown(with event: NSEvent) {
        if textEditor != nil { endTextEditing(commit: true) }
        let p = location(event)
        mouse = p
        if session.isColorPicker {
            copyColorUnderMouse(alternate: event.modifierFlags.contains(.shift), finishing: true)
            return
        }
        if let qrPopover, !qrPopover.frame.contains(p) {
            qrPopover.removeFromSuperview()
            self.qrPopover = nil
        }
        if session.hasSelection(elsewhere: self) {
            // 别的屏已经有选区：那边还没画标注，就改到这块屏重新框；画过了就不动。
            guard let other = session.activeView, other.canvasController?.document.items.isEmpty ?? true else { return }
        }
        switch stage {
        case .choosing:
            if let box = presetBox {
                select(rect: box)
                return
            }
            session.becameActive(self)
            stage = .dragging(start: p)
        case .dragging:
            break
        case .selected:
            guard let controller = canvasController, let canvas = canvasRect else { return }
            let local = CGPoint(x: p.x - canvas.minX, y: p.y - canvas.minY)
            let shift = event.modifierFlags.contains(.shift)
            if canvas.insetBy(dx: -8, dy: -8).contains(p) || controller.tool == nil {
                if canAdjustSelection, let rect = selectionRect,
                   case let .handle(handle)? = SelectionGeometry.hit(p, on: rect, tolerance: 6) {
                    adjust = .resizing(handle)
                    return
                }
                if canvas.contains(p) || controller.tool == nil, controller.mouseDown(at: local, clickCount: event.clickCount, shift: shift) {
                    canvasInteraction = true
                    return
                }
            }
            if event.clickCount == 2, canvas.contains(p), controller.tool == nil {
                session.finish(.done)
                return
            }
            if canAdjustSelection, let rect = selectionRect {
                if rect.contains(p) {
                    adjust = .moving(start: p, original: rect)
                } else {
                    clearSelection()
                    session.becameActive(self)
                    stage = .dragging(start: p)
                }
            }
        }
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        let p = location(event)
        mouse = p
        if canvasInteraction, let canvas = canvasRect {
            canvasController?.mouseDragged(to: CGPoint(x: p.x - canvas.minX, y: p.y - canvas.minY),
                                           shift: event.modifierFlags.contains(.shift))
            return
        }
        switch adjust {
        case let .moving(start, original):
            selectionRect = SelectionGeometry.move(original, by: CGVector(dx: p.x - start.x, dy: p.y - start.y), within: bounds)
            canvasController = nil
        case let .resizing(handle):
            if let rect = selectionRect { selectionRect = SelectionGeometry.resize(rect, handle: handle, to: p, within: bounds) }
            canvasController = nil
        case .none:
            break
        }
        if canvasController == nil, case .selected = stage { layoutToolbarForSelection() }
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        let p = location(event)
        mouse = p
        if canvasInteraction, let canvas = canvasRect {
            canvasInteraction = false
            canvasController?.mouseUp(at: CGPoint(x: p.x - canvas.minX, y: p.y - canvas.minY),
                                      shift: event.modifierFlags.contains(.shift))
            return
        }
        switch adjust {
        case .moving, .resizing:
            adjust = .none
            if let rect = selectionRect { select(rect: rect) }
            return
        case .none:
            break
        }
        if case let .dragging(start) = stage {
            if hypot(p.x - start.x, p.y - start.y) < 4 {
                stage = .choosing
                if let window = SelectionGeometry.window(at: p, in: windows) {
                    selectWindow(window)
                } else {
                    select(rect: bounds)
                }
            } else {
                select(rect: SelectionGeometry.rect(from: start, to: p, within: bounds))
            }
        }
        needsDisplay = true
    }

    /// 调整选区过程中，工具条先跟着选区走。
    private func layoutToolbarForSelection() {
        guard let toolbar, let rect = selectionRect else { return }
        toolbar.frame = ToolbarPlacement.frame(size: toolbar.totalSize, selection: rect, within: bounds, gap: 8)
    }

    override func rightMouseDown(with event: NSEvent) {
        session.cancel()
    }

    // MARK: - 按键

    override func keyDown(with event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
        let target = session.activeView ?? self
        switch Int(event.keyCode) {
        case 53: // Esc
            if target.canvasController?.cancelInteraction() == true { return }
            session.cancel()
            return
        case 36, 76: // 回车
            if target.canvasRect != nil { session.finish(.done) }
            return
        case 51, 117: // 删除
            target.canvasController?.deleteSelected()
            return
        case 123, 124, 125, 126: // 方向键
            target.nudge(keyCode: Int(event.keyCode), big: flags.contains(.shift))
            return
        case 48: // Tab：预设尺寸换下一个
            if isPresetMode {
                session.presetIndex += 1
                needsDisplay = true
            }
            return
        default:
            break
        }
        if flags.contains(.command) {
            switch key {
            case "c": if target.canvasRect != nil { session.finish(.copyOnly) }
            case "s": if target.canvasRect != nil { session.finish(.saveAs) }
            case "p": if target.canvasRect != nil { session.finish(.pin) }
            case "z": flags.contains(.shift) ? target.canvasController?.redo() : target.canvasController?.undo()
            case "a": target.selectWholeDisplayUnderMouse()
            default: break
            }
            return
        }
        guard let char = key.first else { return }
        if target.canvasController == nil {
            if char == "c" { copyColorUnderMouse(alternate: flags.contains(.shift), finishing: session.isColorPicker) }
            if isPresetMode, let digit = Int(String(char)), digit >= 1, digit <= 9 {
                session.presetIndex = digit - 1
                needsDisplay = true
            }
            return
        }
        if let tool = AnnotationTool.forLetter(char) {
            target.setTool(target.canvasController?.tool == tool ? nil : tool)
        }
    }

    private func nudge(keyCode: Int, big: Bool) {
        guard canAdjustSelection, let rect = selectionRect else { return }
        let step: CGFloat = big ? 10 : 1
        let delta: CGVector
        switch keyCode {
        case 123: delta = CGVector(dx: -step, dy: 0)
        case 124: delta = CGVector(dx: step, dy: 0)
        case 125: delta = CGVector(dx: 0, dy: step)
        default: delta = CGVector(dx: 0, dy: -step)
        }
        select(rect: SelectionGeometry.move(rect, by: delta, within: bounds))
    }

    private func selectWholeDisplayUnderMouse() {
        guard canvasController?.document.items.isEmpty ?? true else { return }
        clearSelection()
        select(rect: bounds)
    }

    /// 复制鼠标下面的颜色：默认按设置的格式，按着 ⇧ 用另一种。取色模式下复制完就结束。
    private func copyColorUnderMouse(alternate: Bool, finishing: Bool) {
        guard let frozenImage, let mouse else { return }
        let px = Int((mouse.x * display.scale).rounded(.down)), py = Int((mouse.y * display.scale).rounded(.down))
        guard let color = PixelSampler.color(in: frozenImage, x: px, y: py) else { return }
        let format = alternate ? session.settings.colorFormat.alternate : session.settings.colorFormat
        let text = format.string(PixelSampler.rgb8(color))
        if finishing {
            session.pickedColor(text, color: color)
            return
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        NSSound(named: "Tink")?.play()
    }
}

/// 读定格图里某个像素的颜色。
enum PixelSampler {
    static func color(in image: CGImage, x: Int, y: Int) -> NSColor? {
        guard x >= 0, y >= 0, x < image.width, y < image.height,
              let pixel = image.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)) else { return nil }
        var data = [UInt8](repeating: 0, count: 4)
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let ctx = CGContext(data: &data, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.draw(pixel, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return NSColor(srgbRed: CGFloat(data[0]) / 255, green: CGFloat(data[1]) / 255, blue: CGFloat(data[2]) / 255, alpha: 1)
    }

    static func rgb8(_ color: NSColor) -> RGB8 {
        let c = color.usingColorSpace(.sRGB) ?? color
        return RGB8(r: Int((c.redComponent * 255).rounded()), g: Int((c.greenComponent * 255).rounded()),
                    b: Int((c.blueComponent * 255).rounded()))
    }

    static func hex(_ color: NSColor) -> String {
        let c = color.usingColorSpace(.sRGB) ?? color
        return String(format: "#%02X%02X%02X", Int((c.redComponent * 255).rounded()), Int((c.greenComponent * 255).rounded()),
                      Int((c.blueComponent * 255).rounded()))
    }

    static func rgb(_ color: NSColor) -> String {
        let c = color.usingColorSpace(.sRGB) ?? color
        return "rgb(\(Int((c.redComponent * 255).rounded())), \(Int((c.greenComponent * 255).rounded())), \(Int((c.blueComponent * 255).rounded())))"
    }
}

/// 截图里输文字的小编辑框：透明底，跟着内容变宽；回车完成（⇧回车换行），Esc 取消。
@MainActor
final class InlineTextEditor: NSTextView {
    var onFinish: ((Bool) -> Void)?
    var annotationID: UUID?
    var canvasOrigin = CGPoint.zero
    let style: AnnotationStyle
    let originalString: String

    init(style: AnnotationStyle, initial: String) {
        self.style = style
        originalString = initial
        let container = NSTextContainer(size: NSSize(width: 10_000, height: 10_000))
        container.widthTracksTextView = false
        container.lineFragmentPadding = 0
        let layout = NSLayoutManager()
        layout.addTextContainer(container)
        let storage = NSTextStorage()
        storage.addLayoutManager(layout)
        super.init(frame: NSRect(x: 0, y: 0, width: 40, height: style.fontSize * 1.4), textContainer: container)
        drawsBackground = false
        isRichText = false
        isHorizontallyResizable = true
        isVerticallyResizable = true
        textContainerInset = .zero
        font = NSFont.systemFont(ofSize: style.fontSize, weight: .semibold)
        textColor = AnnotationRenderer.nsColor(style.color)
        insertionPointColor = AnnotationRenderer.nsColor(style.color)
        typingAttributes = [.font: font!, .foregroundColor: textColor!]
        string = initial
        selectAll(nil)
    }

    required init?(coder: NSCoder) { nil }
    override init(frame frameRect: NSRect, textContainer container: NSTextContainer?) {
        style = AnnotationTool.text.defaultStyle
        originalString = ""
        super.init(frame: frameRect, textContainer: container)
    }

    func fitToText() {
        let size = AnnotationRenderer.textSize(string.isEmpty ? " " : string, style: style)
        setFrameSize(NSSize(width: max(40, size.width + 12), height: max(style.fontSize * 1.3, size.height)))
    }

    override func didChangeText() {
        super.didChangeText()
        fitToText()
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.controlAccentColor.withAlphaComponent(0.8).setStroke()
        let border = NSBezierPath(rect: bounds.insetBy(dx: -3, dy: -2))
        border.setLineDash([3, 2], count: 2, phase: 0)
        border.lineWidth = 1
        border.stroke()
        super.draw(dirtyRect)
    }

    override func keyDown(with event: NSEvent) {
        switch Int(event.keyCode) {
        case 36, 76 where !event.modifierFlags.contains(.shift):
            onFinish?(true)
        case 53:
            onFinish?(false)
        default:
            super.keyDown(with: event)
        }
    }
}
