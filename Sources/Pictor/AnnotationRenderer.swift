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
    /// shown 是画布上现在看得到的全部标注，放大镜按它画取景那块；不传就按文档里的算。
    static func drawAnnotations(_ model: CanvasModel, in ctx: CGContext, hiding: Set<UUID> = [],
                                includeMeasure: Bool = true, shown: [Annotation]? = nil) {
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
            draw(item, model: model, in: ctx, includeMeasure: includeMeasure, shown: shown)
        }
    }

    /// 画一个标注。shown 见 drawAnnotations。
    static func draw(_ item: Annotation, model: CanvasModel, in ctx: CGContext, includeMeasure: Bool = true,
                     shown: [Annotation]? = nil) {
        draw(item, model: model, in: ctx, includeMeasure: includeMeasure, shown: shown ?? model.document.items,
             effectPixels: model.cropPixelRect)
    }

    /// effectPixels：马赛克、模糊用底图的哪一块像素（画布上是裁剪后的那块，放大镜里是取景的那块）。
    private static func draw(_ item: Annotation, model: CanvasModel, in ctx: CGContext, includeMeasure: Bool,
                             shown: [Annotation], effectPixels: CGRect) {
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
            drawEffect(model.pixelated, pixels: effectPixels, model: model, ctx: ctx)
        case let .blur(rect):
            ctx.clip(to: rect)
            drawEffect(model.blurred, pixels: effectPixels, model: model, ctx: ctx)
        case let .mosaicBrush(points, width):
            clipToStroke(points, width: width, ctx: ctx)
            drawEffect(model.pixelated, pixels: effectPixels, model: model, ctx: ctx)
        case let .blurBrush(points, width):
            clipToStroke(points, width: width, ctx: ctx)
            drawEffect(model.blurred, pixels: effectPixels, model: model, ctx: ctx)
        case let .magnifier(source, center, zoom):
            // 排在放大镜前面的在它下面，后面的压在它上面；不在名单里的放大镜按最上面算。
            let index = shown.firstIndex(where: { $0.id == item.id }) ?? shown.count
            drawMagnifier(source: source, center: center, zoom: zoom, below: shown.prefix(index).filter(\.showsInMagnifier),
                          above: shown.dropFirst(index).filter(\.showsInMagnifier), model: model, ctx: ctx)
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

    /// 渐粗箭头（见 ArrowGeometry）：填充轮廓，再用同色细线圆角描一圈，把尖角磨圆一点。矢量画，导出时按实际倍数清晰。
    private static func drawArrow(from: CGPoint, to: CGPoint, width: CGFloat, color: CGColor, ctx: CGContext) {
        let outline = ArrowGeometry(from: from, to: to, lineWidth: width).outline
        guard let first = outline.first, hypot(to.x - from.x, to.y - from.y) > 0.5 else { return }
        let path = CGMutablePath()
        path.move(to: first)
        for point in outline.dropFirst() { path.addLine(to: point) }
        path.closeSubpath()
        ctx.setFillColor(color)
        ctx.addPath(path)
        ctx.fillPath()
        ctx.setStrokeColor(color)
        ctx.setLineWidth(min(1, width * 0.25))
        ctx.setLineJoin(.round)
        ctx.addPath(path)
        ctx.strokePath()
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

    /// 把处理过的底图里 pixels 那块画到它在画布上的位置（形状已经在外面裁好）。
    /// 处理过的底图没算出来时涂灰：什么都不画的话，要遮的内容就露出来了。
    static func drawEffect(_ effect: CGImage?, pixels: CGRect, model: CanvasModel, ctx: CGContext) {
        let crop = model.cropPixelRect, canvas = model.document.canvasSize
        let x = canvas.width / max(1, crop.width), y = canvas.height / max(1, crop.height)
        let rect = CGRect(x: (pixels.minX - crop.minX) * x, y: (pixels.minY - crop.minY) * y,
                          width: pixels.width * x, height: pixels.height * y)
        guard let cropped = effect?.cropping(to: pixels) else {
            ctx.setFillColor(CGColor(gray: 0.5, alpha: 1))
            ctx.fill(rect)
            return
        }
        drawImage(cropped, in: rect, ctx: ctx)
    }

    private static func drawMagnifier(source: CGRect, center: CGPoint, zoom: CGFloat, below: [Annotation],
                                      above: [Annotation], model: CanvasModel, ctx: CGContext) {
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
        // 连同白边一起算放大镜盖住的地方。
        if let content = magnifiedContent(pixelSource, below: below, above: above, lens: circle.insetBy(dx: -1.5, dy: -1.5), model: model) {
            drawImage(content, in: circle, ctx: ctx)
        }
        ctx.restoreGState()
        ctx.setStrokeColor(NSColor.white.cgColor)
        ctx.setLineWidth(3)
        ctx.strokeEllipse(in: circle)
    }

    /// 放大镜里放大的那块，和画布上那块看到的一样：从底图裁下来，再把画在那里的标注按先后顺序画上去。
    /// below 是在放大镜下面的，全算。above 是压在放大镜上面的：遮内容的照样算；其余的（圈、箭头这些）落在放大镜 lens
    /// 上的部分是在标注放大后的画面，不能再放大一遍，只算 lens 外面的。
    /// 裁剪掉的部分已经不在画布上，留白。
    /// 按底图的像素一比一画，没画标注的地方和直接裁底图一样清楚。画不出来就返回 nil（放大镜里留白），不退回原图。
    private static func magnifiedContent(_ source: CGRect, below: [Annotation], above: [Annotation], lens: CGRect,
                                         model: CanvasModel) -> CGImage? {
        let base = model.baseImage
        let pixels = source.intersection(CGRect(x: 0, y: 0, width: base.width, height: base.height))
        guard !pixels.isEmpty, let cropped = base.cropping(to: pixels) else { return nil }
        let crop = model.cropPixelRect, canvas = model.document.canvasSize
        if below.isEmpty, above.isEmpty, crop.contains(pixels) { return cropped }
        guard let ctx = CGContext(data: nil, width: cropped.width, height: cropped.height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: base.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .none
        ctx.translateBy(x: 0, y: pixels.height)
        ctx.scaleBy(x: 1, y: -1)
        ctx.clip(to: crop.offsetBy(dx: -pixels.minX, dy: -pixels.minY))
        drawImage(cropped, in: CGRect(origin: .zero, size: pixels.size), ctx: ctx)
        // 换成画布的坐标，和 drawBase 把底图铺到画布上是同一个比例，遮挡的边才对得上。
        ctx.translateBy(x: crop.minX - pixels.minX, y: crop.minY - pixels.minY)
        ctx.scaleBy(x: crop.width / canvas.width, y: crop.height / canvas.height)
        // 文字、序号是用 AppKit 画的，要告诉它画到这张图里。
        let previous = NSGraphicsContext.current
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        defer { NSGraphicsContext.current = previous }
        for item in below {
            draw(item, model: model, in: ctx, includeMeasure: false, shown: [], effectPixels: pixels)
        }
        let outsideLens = CGMutablePath()
        outsideLens.addRect(CGRect(origin: .zero, size: canvas).union(lens).insetBy(dx: -1, dy: -1))
        outsideLens.addEllipse(in: lens)
        for item in above {
            ctx.saveGState()
            if !item.hidesContent {
                ctx.addPath(outsideLens)
                ctx.clip(using: .evenOdd)
            }
            draw(item, model: model, in: ctx, includeMeasure: false, shown: [], effectPixels: pixels)
            ctx.restoreGState()
        }
        return ctx.makeImage()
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
