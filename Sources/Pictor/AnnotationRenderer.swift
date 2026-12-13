import AppKit
import PictorCore

/// 画底图和标注。屏幕上显示和导出图片用同一份代码，保证两边一样。
/// 调用时 NSGraphicsContext.current 必须是左上原点、y 向下（flipped）的，单位是画布的点。
@MainActor
enum AnnotationRenderer {
    /// 画底图（裁剪后的那一块）铺满画布。
    static func drawBase(_ model: CanvasModel, in ctx: CGContext) {
        guard let base = model.baseImage.cropping(to: model.cropPixelRect) else { return }
        drawImage(base, in: CGRect(origin: .zero, size: model.document.canvasSize), ctx: ctx)
    }

    /// 按顺序画所有标注。hiding 里的不画（正在拖动或编辑的那个由界面另外画）。
    static func drawAnnotations(_ model: CanvasModel, in ctx: CGContext, hiding: Set<UUID> = [],
                                includeMeasure: Bool = true) {
        let items = model.document.items.filter { !hiding.contains($0.id) }
        var spotlightDrawn = false
        for item in items {
            if case .spotlight = item.shape {
                guard !spotlightDrawn else { continue }
                spotlightDrawn = true
                let holes = items.compactMap { item -> CGRect? in
                    if case let .spotlight(rect) = item.shape { return rect }
                    return nil
                }
                drawSpotlights(holes, canvas: model.document.canvasSize, ctx: ctx)
                continue
            }
            draw(item, model: model, in: ctx, includeMeasure: includeMeasure)
        }
    }

    static func draw(_ item: Annotation, model: CanvasModel, in ctx: CGContext, includeMeasure: Bool = true) {
        let style = item.style
        let color = nsColor(style.color)
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        switch item.shape {
        case let .rectangle(rect):
            if style.filled {
                ctx.setFillColor(color.cgColor)
                ctx.fill(rect)
            } else {
                ctx.setStrokeColor(color.cgColor)
                ctx.setLineWidth(style.lineWidth)
                ctx.setLineJoin(.miter)
                ctx.stroke(rect)
            }
        case let .ellipse(rect):
            if style.filled {
                ctx.setFillColor(color.cgColor)
                ctx.fillEllipse(in: rect)
            } else {
                ctx.setStrokeColor(color.cgColor)
                ctx.setLineWidth(style.lineWidth)
                ctx.strokeEllipse(in: rect)
            }
        case let .arrow(from, to):
            drawArrow(from: from, to: to, width: style.lineWidth, color: color.cgColor, ctx: ctx)
        case let .line(from, to):
            ctx.setStrokeColor(color.cgColor)
            ctx.setLineWidth(style.lineWidth)
            ctx.strokeLineSegments(between: [from, to])
        case let .pen(points):
            strokePolyline(points, width: style.lineWidth, color: color.cgColor, ctx: ctx)
        case let .highlighter(points):
            ctx.setBlendMode(.multiply)
            strokePolyline(points, width: style.lineWidth, color: color.withAlphaComponent(0.45).cgColor, ctx: ctx)
        case let .text(origin, string, _):
            attributedText(string, style: style).draw(at: origin)
        case let .counter(center, number):
            drawCounter(center: center, number: number, style: style, color: color, ctx: ctx)
        case let .mosaic(rect):
            ctx.clip(to: rect)
            drawEffect(model.pixelated, model: model, ctx: ctx)
        case let .blur(rect):
            ctx.clip(to: rect)
            drawEffect(model.blurred, model: model, ctx: ctx)
        case let .mosaicBrush(points, width):
            clipToStroke(points, width: width, ctx: ctx)
            drawEffect(model.pixelated, model: model, ctx: ctx)
        case let .blurBrush(points, width):
            clipToStroke(points, width: width, ctx: ctx)
            drawEffect(model.blurred, model: model, ctx: ctx)
        case let .magnifier(source, center, zoom):
            drawMagnifier(source: source, center: center, zoom: zoom, model: model, ctx: ctx)
        case let .spotlight(rect):
            drawSpotlights([rect], canvas: model.document.canvasSize, ctx: ctx)
        case let .measureLine(from, to):
            guard includeMeasure else { return }
            drawMeasureLine(from: from, to: to, style: style, scale: model.scale, ctx: ctx)
        case let .measureRect(rect):
            guard includeMeasure else { return }
            drawMeasureRect(rect, style: style, scale: model.scale, ctx: ctx)
        }
    }

    // MARK: - 各种标注

    static func attributedText(_ string: String, style: AnnotationStyle) -> NSAttributedString {
        NSAttributedString(string: string, attributes: [
            .font: NSFont.systemFont(ofSize: style.fontSize, weight: .semibold),
            .foregroundColor: nsColor(style.color),
        ])
    }

    /// 文字排好后占多大。
    static func textSize(_ string: String, style: AnnotationStyle) -> CGSize {
        let size = attributedText(string, style: style).boundingRect(
            with: CGSize(width: 10_000, height: 10_000), options: [.usesLineFragmentOrigin, .usesFontLeading]).size
        return CGSize(width: ceil(size.width), height: ceil(size.height))
    }

    private static func drawArrow(from: CGPoint, to: CGPoint, width: CGFloat, color: CGColor, ctx: CGContext) {
        let dx = to.x - from.x, dy = to.y - from.y
        let length = hypot(dx, dy)
        guard length > 0.5 else { return }
        let ux = dx / length, uy = dy / length
        let head = min(max(12, width * 4.5), length * 0.6)
        let halfWidth = head * 0.55
        let base = CGPoint(x: to.x - ux * head, y: to.y - uy * head)
        ctx.setStrokeColor(color)
        ctx.setLineWidth(width)
        ctx.strokeLineSegments(between: [from, CGPoint(x: to.x - ux * head * 0.7, y: to.y - uy * head * 0.7)])
        ctx.setFillColor(color)
        ctx.move(to: to)
        ctx.addLine(to: CGPoint(x: base.x - uy * halfWidth, y: base.y + ux * halfWidth))
        ctx.addLine(to: CGPoint(x: base.x + uy * halfWidth, y: base.y - ux * halfWidth))
        ctx.closePath()
        ctx.fillPath()
    }

    private static func strokePolyline(_ points: [CGPoint], width: CGFloat, color: CGColor, ctx: CGContext) {
        guard let first = points.first else { return }
        ctx.setStrokeColor(color)
        ctx.setLineWidth(width)
        if points.count == 1 {
            ctx.setFillColor(color)
            ctx.fillEllipse(in: CGRect(x: first.x - width / 2, y: first.y - width / 2, width: width, height: width))
            return
        }
        ctx.addLines(between: points)
        ctx.strokePath()
    }

    private static func drawCounter(center: CGPoint, number: Int, style: AnnotationStyle, color: NSColor, ctx: CGContext) {
        let radius = AnnotationGeometry.counterRadius(for: style)
        let circle = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
        ctx.setFillColor(color.cgColor)
        ctx.fillEllipse(in: circle)
        ctx.setStrokeColor(NSColor.white.cgColor)
        ctx.setLineWidth(max(1.5, radius * 0.12))
        ctx.strokeEllipse(in: circle.insetBy(dx: 0.75, dy: 0.75))
        let text = NSAttributedString(string: "\(number)", attributes: [
            .font: NSFont.systemFont(ofSize: radius * 1.05, weight: .bold),
            .foregroundColor: NSColor.white,
        ])
        let size = text.size()
        text.draw(at: CGPoint(x: center.x - size.width / 2, y: center.y - size.height / 2))
    }

    private static func clipToStroke(_ points: [CGPoint], width: CGFloat, ctx: CGContext) {
        let path = CGMutablePath()
        if points.count == 1, let p = points.first {
            path.addEllipse(in: CGRect(x: p.x - width / 2, y: p.y - width / 2, width: width, height: width))
        } else {
            path.addLines(between: points)
        }
        let stroked = points.count == 1 ? path : path.copy(strokingWithWidth: width, lineCap: .round, lineJoin: .round, miterLimit: 10)
        ctx.addPath(stroked)
        ctx.clip()
    }

    private static func drawEffect(_ effect: CGImage, model: CanvasModel, ctx: CGContext) {
        guard let cropped = effect.cropping(to: model.cropPixelRect) else { return }
        drawImage(cropped, in: CGRect(origin: .zero, size: model.document.canvasSize), ctx: ctx)
    }

    private static func drawMagnifier(source: CGRect, center: CGPoint, zoom: CGFloat, model: CanvasModel, ctx: CGContext) {
        let radius = AnnotationGeometry.magnifierRadius(source: source, zoom: zoom)
        guard radius > 2 else { return }
        let side = max(source.width, source.height)
        let square = CGRect(x: source.midX - side / 2, y: source.midY - side / 2, width: side, height: side)
        let pixelSource = SelectionGeometry.pixelRect(square.offsetBy(dx: model.document.cropOrigin.x,
                                                                        dy: model.document.cropOrigin.y), scale: model.scale)
        let circle = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: 2), blur: 8, color: NSColor.black.withAlphaComponent(0.35).cgColor)
        ctx.setFillColor(NSColor.white.cgColor)
        ctx.fillEllipse(in: circle)
        ctx.restoreGState()
        ctx.saveGState()
        ctx.addEllipse(in: circle)
        ctx.clip()
        ctx.interpolationQuality = .none
        if let cropped = model.baseImage.cropping(to: pixelSource) {
            drawImage(cropped, in: circle, ctx: ctx)
        }
        ctx.restoreGState()
        ctx.setStrokeColor(NSColor.white.cgColor)
        ctx.setLineWidth(3)
        ctx.strokeEllipse(in: circle)
    }

    private static func drawSpotlights(_ holes: [CGRect], canvas: CGSize, ctx: CGContext) {
        ctx.saveGState()
        let path = CGMutablePath()
        path.addRect(CGRect(origin: .zero, size: canvas))
        for hole in holes { path.addRoundedRect(in: hole, cornerWidth: 6, cornerHeight: 6) }
        ctx.addPath(path)
        ctx.setFillColor(NSColor.black.withAlphaComponent(0.55).cgColor)
        ctx.fillPath(using: .evenOdd)
        ctx.restoreGState()
    }

    private static func drawMeasureLine(from: CGPoint, to: CGPoint, style: AnnotationStyle, scale: CGFloat, ctx: CGContext) {
        let color = nsColor(style.color).cgColor
        ctx.setStrokeColor(color)
        ctx.setLineWidth(style.lineWidth)
        ctx.strokeLineSegments(between: [from, to])
        let dx = to.x - from.x, dy = to.y - from.y
        let length = hypot(dx, dy)
        if length > 0 {
            let nx = -dy / length * 5, ny = dx / length * 5
            for p in [from, to] {
                ctx.strokeLineSegments(between: [CGPoint(x: p.x - nx, y: p.y - ny), CGPoint(x: p.x + nx, y: p.y + ny)])
            }
        }
        let value = MeasureValue.line(from: from, to: to, scale: scale)
        let label = "\(value.length ?? 0) px  (\(value.width) × \(value.height))"
        drawLabel(label, at: CGPoint(x: (from.x + to.x) / 2, y: (from.y + to.y) / 2 - 14), style: style, ctx: ctx)
    }

    private static func drawMeasureRect(_ rect: CGRect, style: AnnotationStyle, scale: CGFloat, ctx: CGContext) {
        ctx.setStrokeColor(nsColor(style.color).cgColor)
        ctx.setLineWidth(style.lineWidth)
        ctx.setLineDash(phase: 0, lengths: [5, 3])
        ctx.stroke(rect)
        ctx.setLineDash(phase: 0, lengths: [])
        let value = MeasureValue.rect(rect, scale: scale)
        drawLabel("\(value.width) × \(value.height) px", at: CGPoint(x: rect.midX, y: rect.midY), style: style, ctx: ctx)
    }

    private static func drawLabel(_ text: String, at center: CGPoint, style: AnnotationStyle, ctx: CGContext) {
        let string = NSAttributedString(string: text, attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: max(11, style.fontSize), weight: .medium),
            .foregroundColor: NSColor.white,
        ])
        let size = string.size()
        let box = CGRect(x: center.x - size.width / 2 - 6, y: center.y - size.height / 2 - 2,
                         width: size.width + 12, height: size.height + 4)
        ctx.setFillColor(nsColor(style.color).withAlphaComponent(0.9).cgColor)
        ctx.addPath(CGPath(roundedRect: box, cornerWidth: 4, cornerHeight: 4, transform: nil))
        ctx.fillPath()
        string.draw(at: CGPoint(x: box.minX + 6, y: box.minY + 2))
    }

    // MARK: - 工具

    /// 在 y 向下的坐标里正着画一张图。
    static func drawImage(_ image: CGImage, in rect: CGRect, ctx: CGContext) {
        ctx.saveGState()
        ctx.translateBy(x: rect.minX, y: rect.maxY)
        ctx.scaleBy(x: 1, y: -1)
        ctx.draw(image, in: CGRect(origin: .zero, size: rect.size))
        ctx.restoreGState()
    }

    static func nsColor(_ c: RGBA) -> NSColor {
        NSColor(srgbRed: c.r, green: c.g, blue: c.b, alpha: c.a)
    }
}

/// 把画布导出成最终的图片（像素）。
@MainActor
enum CanvasExporter {
    static func image(of model: CanvasModel, includeMeasure: Bool) -> CGImage? {
        let size = model.document.canvasSize
        let width = Int((size.width * model.scale).rounded()), height = Int((size.height * model.scale).rounded())
        guard width > 0, height > 0 else { return nil }
        let space = model.baseImage.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!
        guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.translateBy(x: 0, y: CGFloat(height))
        ctx.scaleBy(x: model.scale, y: -model.scale)
        let previous = NSGraphicsContext.current
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        AnnotationRenderer.drawBase(model, in: ctx)
        AnnotationRenderer.drawAnnotations(model, in: ctx, includeMeasure: includeMeasure)
        NSGraphicsContext.current = previous
        return ctx.makeImage()
    }
}
