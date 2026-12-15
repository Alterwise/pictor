import AppKit
import PictorCore
import SwiftUI

/// README 配图（pictor --snapshot 时一起渲染）：离屏画一个示意的桌面和窗口（只有色块，没有真实内容），
/// 再叠上 Pictor 真实的界面（截图工具条、录屏控制条、长截图面板），不需要录屏权限。
/// 名字里带 light / dark 的是浅色、深色两套；带语言的是界面文字随语言变的。
@MainActor
enum ReadmeShots {
    static func all(language: String) -> [(String, Data?)] {
        let lang = language.hasPrefix("zh") ? "zh" : "en"
        var shots: [(String, Data?)] = []
        for theme in [Theme.light, Theme.dark] {
            shots.append(("hero-\(theme.name)", hero(theme)))
            shots.append(("capture-\(theme.name)", capture(theme)))
            shots.append(("pin-\(theme.name)", pin(theme)))
            shots.append(("record-\(theme.name)-\(lang)", record(theme)))
            shots.append(("scroll-\(theme.name)-\(lang)", scroll(theme)))
        }
        return shots
    }

    // MARK: - 配色

    struct Theme {
        let name: String
        let dark: Bool
        let wallpaper: (NSColor, NSColor)
        let window: NSColor
        let titleBar: NSColor
        let sidebar: NSColor
        let bar: NSColor
        let faintBar: NSColor
        let card: NSColor
        let appearance: NSAppearance.Name

        static let light = Theme(name: "light", dark: false,
                                 wallpaper: (NSColor(srgbRed: 0.80, green: 0.86, blue: 0.95, alpha: 1), NSColor(srgbRed: 0.93, green: 0.88, blue: 0.95, alpha: 1)),
                                 window: .white, titleBar: NSColor(white: 0.95, alpha: 1), sidebar: NSColor(white: 0.965, alpha: 1),
                                 bar: NSColor(white: 0.78, alpha: 1), faintBar: NSColor(white: 0.88, alpha: 1),
                                 card: NSColor(white: 0.975, alpha: 1), appearance: .aqua)
        static let dark = Theme(name: "dark", dark: true,
                                wallpaper: (NSColor(srgbRed: 0.10, green: 0.12, blue: 0.20, alpha: 1), NSColor(srgbRed: 0.20, green: 0.14, blue: 0.26, alpha: 1)),
                                window: NSColor(white: 0.16, alpha: 1), titleBar: NSColor(white: 0.20, alpha: 1), sidebar: NSColor(white: 0.19, alpha: 1),
                                bar: NSColor(white: 0.42, alpha: 1), faintBar: NSColor(white: 0.30, alpha: 1),
                                card: NSColor(white: 0.21, alpha: 1), appearance: .darkAqua)
    }

    static let accents: [NSColor] = [.systemBlue, .systemTeal, .systemOrange, .systemPink, .systemPurple, .systemGreen]

    // MARK: - 画布

    /// 左上原点、以点为单位的画布，按 2 倍出图。
    static func canvas(_ size: CGSize, draw: (CGContext) -> Void) -> CGImage? {
        let scale: CGFloat = 2
        guard let ctx = CGContext(data: nil, width: Int(size.width * scale), height: Int(size.height * scale), bitsPerComponent: 8,
                                  bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        ctx.scaleBy(x: scale, y: scale)
        ctx.translateBy(x: 0, y: size.height)
        ctx.scaleBy(x: 1, y: -1)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        draw(ctx)
        NSGraphicsContext.restoreGraphicsState()
        return ctx.makeImage()
    }

    static func wallpaper(_ ctx: CGContext, _ size: CGSize, _ theme: Theme) {
        let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  colors: [theme.wallpaper.0.cgColor, theme.wallpaper.1.cgColor] as CFArray, locations: [0, 1])!
        ctx.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: size.width, y: size.height), options: [])
    }

    static func roundedRect(_ ctx: CGContext, _ rect: CGRect, _ radius: CGFloat, _ color: NSColor) {
        ctx.setFillColor(color.cgColor)
        ctx.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
        ctx.fillPath()
    }

    enum Content { case document, list, design }

    /// 示意窗口：标题栏、侧栏、几行灰条、图表卡片和图片卡片。
    static func window(_ ctx: CGContext, _ rect: CGRect, _ theme: Theme, _ content: Content) {
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: 10), blur: 30, color: NSColor.black.withAlphaComponent(theme.dark ? 0.55 : 0.22).cgColor)
        roundedRect(ctx, rect, 12, theme.window)
        ctx.restoreGState()
        ctx.saveGState()
        ctx.addPath(CGPath(roundedRect: rect, cornerWidth: 12, cornerHeight: 12, transform: nil))
        ctx.clip()
        ctx.setFillColor(theme.titleBar.cgColor)
        ctx.fill(CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: 36))
        for (i, color) in [NSColor.systemRed, .systemYellow, .systemGreen].enumerated() {
            ctx.setFillColor(color.withAlphaComponent(0.9).cgColor)
            ctx.fillEllipse(in: CGRect(x: rect.minX + 16 + CGFloat(i) * 20, y: rect.minY + 12, width: 12, height: 12))
        }
        roundedRect(ctx, CGRect(x: rect.midX - 70, y: rect.minY + 13, width: 140, height: 10), 5, theme.faintBar)
        let body = CGRect(x: rect.minX, y: rect.minY + 36, width: rect.width, height: rect.height - 36)
        switch content {
        case .document: document(ctx, body, theme)
        case .list: list(ctx, body, theme, top: 0)
        case .design: design(ctx, body, theme)
        }
        ctx.restoreGState()
    }

    static func document(_ ctx: CGContext, _ body: CGRect, _ theme: Theme) {
        ctx.setFillColor(theme.sidebar.cgColor)
        ctx.fill(CGRect(x: body.minX, y: body.minY, width: 170, height: body.height))
        for i in 0..<8 {
            let y = body.minY + 24 + CGFloat(i) * 34
            roundedRect(ctx, CGRect(x: body.minX + 20, y: y, width: 16, height: 16), 4, accents[i % accents.count].withAlphaComponent(0.8))
            roundedRect(ctx, CGRect(x: body.minX + 46, y: y + 3, width: CGFloat(70 + (i * 23) % 50), height: 10), 5, theme.faintBar)
        }
        let x = body.minX + 200
        roundedRect(ctx, CGRect(x: x, y: body.minY + 28, width: 300, height: 18), 9, theme.bar)
        for i in 0..<3 {
            roundedRect(ctx, CGRect(x: x, y: body.minY + 64 + CGFloat(i) * 22, width: CGFloat([620, 580, 430][i]), height: 10), 5, theme.faintBar)
        }
        // 图表卡片
        let chart = CGRect(x: x, y: body.minY + 140, width: 380, height: 250)
        roundedRect(ctx, chart, 12, theme.card)
        roundedRect(ctx, CGRect(x: chart.minX + 20, y: chart.minY + 20, width: 120, height: 12), 6, theme.bar)
        let heights: [CGFloat] = [90, 140, 110, 170, 125, 190]
        for (i, h) in heights.enumerated() {
            let bx = chart.minX + 28 + CGFloat(i) * 56
            roundedRect(ctx, CGRect(x: bx, y: chart.maxY - 24 - h, width: 34, height: h), 6, accents[i % 4].withAlphaComponent(0.85))
        }
        // 图片卡片
        let photo = CGRect(x: chart.maxX + 20, y: chart.minY, width: max(0, body.maxX - chart.maxX - 50), height: 250)
        if photo.width > 60 {
            ctx.saveGState()
            ctx.addPath(CGPath(roundedRect: photo, cornerWidth: 12, cornerHeight: 12, transform: nil))
            ctx.clip()
            let sky = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
                                 colors: [NSColor.systemOrange.withAlphaComponent(0.9).cgColor, NSColor.systemPink.withAlphaComponent(0.8).cgColor] as CFArray,
                                 locations: [0, 1])!
            ctx.drawLinearGradient(sky, start: CGPoint(x: photo.minX, y: photo.minY), end: CGPoint(x: photo.minX, y: photo.maxY), options: [])
            ctx.setFillColor(NSColor.systemYellow.withAlphaComponent(0.95).cgColor)
            ctx.fillEllipse(in: CGRect(x: photo.midX - 26, y: photo.minY + 50, width: 52, height: 52))
            ctx.setFillColor(NSColor.systemIndigo.withAlphaComponent(0.75).cgColor)
            ctx.move(to: CGPoint(x: photo.minX - 20, y: photo.maxY))
            ctx.addLine(to: CGPoint(x: photo.minX + photo.width * 0.35, y: photo.minY + 130))
            ctx.addLine(to: CGPoint(x: photo.minX + photo.width * 0.6, y: photo.minY + 180))
            ctx.addLine(to: CGPoint(x: photo.minX + photo.width * 0.85, y: photo.minY + 120))
            ctx.addLine(to: CGPoint(x: photo.maxX + 20, y: photo.maxY))
            ctx.fillPath()
            ctx.restoreGState()
        }
    }

    /// 一长串列表：每行一个色块和两段灰条，顶上一条固定的栏。top 是列表滚到第几点。
    static func list(_ ctx: CGContext, _ body: CGRect, _ theme: Theme, top: CGFloat, rows: Int = 400) {
        let rowHeight: CGFloat = 44
        ctx.saveGState()
        ctx.clip(to: body)
        let first = max(0, Int(top / rowHeight) - 1)
        for i in first..<min(rows, first + Int(body.height / rowHeight) + 3) {
            let y = body.minY + CGFloat(i) * rowHeight - top + 52
            roundedRect(ctx, CGRect(x: body.minX + 24, y: y + 10, width: 24, height: 24), 6, accents[i % accents.count].withAlphaComponent(0.85))
            roundedRect(ctx, CGRect(x: body.minX + 62, y: y + 12, width: CGFloat(110 + (i * 37) % 90), height: 9), 4.5, theme.bar)
            roundedRect(ctx, CGRect(x: body.minX + 62, y: y + 26, width: CGFloat(170 + (i * 53) % 140), height: 7), 3.5, theme.faintBar)
            ctx.setFillColor(theme.faintBar.withAlphaComponent(0.6).cgColor)
            ctx.fill(CGRect(x: body.minX + 24, y: y + rowHeight - 1, width: body.width - 48, height: 1))
        }
        ctx.setFillColor(theme.card.cgColor)
        ctx.fill(CGRect(x: body.minX, y: body.minY, width: body.width, height: 44))
        roundedRect(ctx, CGRect(x: body.minX + 24, y: body.minY + 16, width: 160, height: 12), 6, theme.bar)
        ctx.restoreGState()
    }

    static func design(_ ctx: CGContext, _ body: CGRect, _ theme: Theme) {
        ctx.setFillColor(theme.sidebar.cgColor)
        ctx.fill(CGRect(x: body.maxX - 200, y: body.minY, width: 200, height: body.height))
        for i in 0..<6 {
            roundedRect(ctx, CGRect(x: body.maxX - 180, y: body.minY + 24 + CGFloat(i) * 40, width: 160, height: 24), 6, theme.card)
        }
        let art = CGRect(x: body.minX + 40, y: body.minY + 40, width: body.width - 280, height: body.height - 80)
        roundedRect(ctx, art, 10, theme.card)
        for i in 0..<5 {
            roundedRect(ctx, CGRect(x: art.minX + 30 + CGFloat(i) * 70, y: art.minY + 40 + CGFloat(i % 2) * 40, width: 120, height: 80), 14,
                        accents[i].withAlphaComponent(0.55))
        }
    }

    // MARK: - 截图界面的零件（和 OverlayView 画的一样）

    static func dim(_ ctx: CGContext, _ size: CGSize, except clear: CGRect) {
        let path = CGMutablePath()
        path.addRect(CGRect(origin: .zero, size: size))
        path.addRect(clear)
        ctx.addPath(path)
        ctx.setFillColor(NSColor.black.withAlphaComponent(0.38).cgColor)
        ctx.fillPath(using: .evenOdd)
    }

    static func selectionFrame(_ ctx: CGContext, _ rect: CGRect, knobs: Bool) {
        ctx.setStrokeColor(NSColor.controlAccentColor.cgColor)
        ctx.setLineWidth(1.5)
        ctx.stroke(rect.insetBy(dx: -0.75, dy: -0.75))
        guard knobs else { return }
        let points = [CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.midX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY),
                      CGPoint(x: rect.minX, y: rect.midY), CGPoint(x: rect.maxX, y: rect.midY),
                      CGPoint(x: rect.minX, y: rect.maxY), CGPoint(x: rect.midX, y: rect.maxY), CGPoint(x: rect.maxX, y: rect.maxY)]
        for p in points {
            let knob = CGRect(x: p.x - 4, y: p.y - 4, width: 8, height: 8)
            ctx.setFillColor(NSColor.white.cgColor)
            ctx.fillEllipse(in: knob)
            ctx.strokeEllipse(in: knob)
        }
    }

    static func sizeLabel(_ ctx: CGContext, _ rect: CGRect) {
        let text = NSAttributedString(string: "\(Int(rect.width * 2)) × \(Int(rect.height * 2))", attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium), .foregroundColor: NSColor.white,
        ])
        let size = text.size()
        let box = CGRect(x: rect.minX, y: rect.minY - size.height - 10, width: size.width + 12, height: size.height + 4)
        roundedRect(ctx, box, 4, NSColor.black.withAlphaComponent(0.7))
        text.draw(at: CGPoint(x: box.minX + 6, y: box.minY + 2))
    }

    /// 放大镜：鼠标附近 15×15 像素放大成格子，下面是坐标和颜色值。
    static func magnifier(_ ctx: CGContext, at point: CGPoint, base: CGImage, bounds: CGSize) {
        let zoomBox: CGFloat = 120, cells = 15, half = cells / 2
        let px = Int(point.x * 2), py = Int(point.y * 2)
        var origin = CGPoint(x: point.x + 22, y: point.y + 22)
        if origin.x + zoomBox > bounds.width { origin.x = point.x - 22 - zoomBox }
        if origin.y + zoomBox + 40 > bounds.height { origin.y = point.y - 22 - zoomBox - 40 }
        let box = CGRect(origin: origin, size: CGSize(width: zoomBox, height: zoomBox))
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: 2), blur: 8, color: NSColor.black.withAlphaComponent(0.4).cgColor)
        ctx.setFillColor(NSColor.black.cgColor)
        ctx.fill(box)
        ctx.restoreGState()
        if let cropped = base.cropping(to: CGRect(x: px - half, y: py - half, width: cells, height: cells)) {
            ctx.saveGState()
            ctx.interpolationQuality = .none
            AnnotationRenderer.drawImage(cropped, in: box, ctx: ctx)
            ctx.restoreGState()
            let cell = zoomBox / CGFloat(cells)
            ctx.setStrokeColor(NSColor.controlAccentColor.withAlphaComponent(0.9).cgColor)
            ctx.setLineWidth(1)
            ctx.stroke(CGRect(x: box.minX + CGFloat(half) * cell, y: box.minY + CGFloat(half) * cell, width: cell, height: cell))
        }
        ctx.setStrokeColor(NSColor.white.cgColor)
        ctx.setLineWidth(1.5)
        ctx.stroke(box)
        let color = PixelSampler.color(in: base, x: px, y: py)
        let info = NSAttributedString(string: "\(px), \(py)\n\(color.map(PixelSampler.hex) ?? "—")",
                                      attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium), .foregroundColor: NSColor.white])
        let infoBox = CGRect(x: box.minX, y: box.maxY + 4, width: zoomBox, height: 36)
        roundedRect(ctx, infoBox, 4, NSColor.black.withAlphaComponent(0.75))
        if let color {
            ctx.setFillColor(color.cgColor)
            ctx.fill(CGRect(x: infoBox.maxX - 22, y: infoBox.minY + 8, width: 14, height: 14))
        }
        info.draw(at: CGPoint(x: infoBox.minX + 6, y: infoBox.minY + 3))
    }

    static func dashedFrame(_ ctx: CGContext, _ rect: CGRect) {
        ctx.saveGState()
        ctx.setStrokeColor(NSColor.black.withAlphaComponent(0.35).cgColor)
        ctx.setLineWidth(1)
        ctx.stroke(rect.insetBy(dx: -2.5, dy: -2.5))
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.95).cgColor)
        ctx.setLineWidth(2)
        ctx.setLineDash(phase: 0, lengths: [6, 4])
        ctx.stroke(rect.insetBy(dx: -1, dy: -1))
        ctx.restoreGState()
    }

    /// 把一块底图交给真实的标注渲染：在上面画方框、箭头、序号、高亮笔。
    static func annotated(_ base: CGImage, rect: CGRect) -> CGImage? {
        guard let crop = base.cropping(to: CGRect(x: rect.minX * 2, y: rect.minY * 2, width: rect.width * 2, height: rect.height * 2)) else { return nil }
        let model = CanvasModel(baseImage: crop, scale: 2)
        let w = rect.width, h = rect.height
        // 方框圈住最高的那根柱子，箭头指向图片里的太阳，各配一个序号；高亮笔划过图表标题。
        model.document.add(.rectangle(CGRect(x: w * 0.44, y: h * 0.13, width: w * 0.083, height: h * 0.73)), style: AnnotationTool.rectangle.defaultStyle)
        model.document.add(.counter(center: CGPoint(x: w * 0.44, y: h * 0.13), number: 0), style: AnnotationTool.counter.defaultStyle)
        model.document.add(.arrow(from: CGPoint(x: w * 0.62, y: h * 0.66), to: CGPoint(x: w * 0.735, y: h * 0.40)), style: AnnotationTool.arrow.defaultStyle)
        model.document.add(.counter(center: CGPoint(x: w * 0.60, y: h * 0.71), number: 0), style: AnnotationTool.counter.defaultStyle)
        model.document.add(.highlighter([CGPoint(x: w * 0.04, y: h * 0.137), CGPoint(x: w * 0.23, y: h * 0.137)]), style: AnnotationTool.highlighter.defaultStyle)
        return CanvasExporter.image(of: model, includeMeasure: false)
    }

    // MARK: - 把真实界面叠上去

    /// 底图铺满一个离屏窗口，再把真实的 AppKit / SwiftUI 界面按左上原点的位置放上去，整个渲染出来。
    static func compose(_ background: CGImage, size: CGSize, theme: Theme, views: [(NSView, CGRect)]) -> Data? {
        let window = ScreenshotWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: theme.appearance)
        let root = NSView(frame: CGRect(origin: .zero, size: size))
        let image = NSImageView(frame: root.bounds)
        image.image = NSImage(cgImage: background, size: size)
        image.imageScaling = .scaleAxesIndependently
        root.addSubview(image)
        for (view, rect) in views {
            view.frame = CGRect(x: rect.minX, y: size.height - rect.maxY, width: rect.width, height: rect.height)
            root.addSubview(view)
        }
        window.contentView = root
        window.setContentSize(size)
        RunLoop.current.run(until: Date().addingTimeInterval(0.6))
        root.layoutSubtreeIfNeeded()
        guard let rep = root.bitmapImageRepForCachingDisplay(in: root.bounds) else { return nil }
        root.cacheDisplay(in: root.bounds, to: rep)
        return rep.representation(using: .png, properties: [:])
    }

    static func png(_ image: CGImage?) -> Data? { image.flatMap(ImageOutput.pngData) }

    // MARK: - 各张图

    /// 首图：框选了窗口里的一块，原地画了方框、箭头、序号，下面是截图工具条。
    static func hero(_ theme: Theme) -> Data? {
        let size = CGSize(width: 1000, height: 600)
        guard let base = canvas(size, draw: { ctx in
            wallpaper(ctx, size, theme)
            window(ctx, CGRect(x: 40, y: 34, width: 920, height: 500), theme, .document)
        }) else { return nil }
        let selection = CGRect(x: 228, y: 196, width: 700, height: 290)
        let marked = annotated(base, rect: selection)
        guard let scene = canvas(size, draw: { ctx in
            AnnotationRenderer.drawImage(base, in: CGRect(origin: .zero, size: size), ctx: ctx)
            dim(ctx, size, except: selection)
            if let marked { AnnotationRenderer.drawImage(marked, in: selection, ctx: ctx) }
            selectionFrame(ctx, selection, knobs: false)
            sizeLabel(ctx, selection)
        }) else { return nil }
        let toolbar = ToolbarView(frame: .zero)
        toolbar.setSelectedTool(.rectangle)
        toolbar.setUndoState(canUndo: true, canRedo: false)
        toolbar.setScrollConversion(.disabled, tip: "")
        toolbar.showStyle(for: .rectangle, style: AnnotationTool.rectangle.defaultStyle, brushMode: false, measureRectMode: false)
        let frame = ToolbarPlacement.frame(size: toolbar.totalSize, selection: selection, within: CGRect(origin: .zero, size: size), gap: 8)
        return compose(scene, size: size, theme: theme, views: [(toolbar, frame)])
    }

    /// 截图：正在框选，鼠标旁边是放大镜。
    static func capture(_ theme: Theme) -> Data? {
        let size = CGSize(width: 1000, height: 600)
        guard let base = canvas(size, draw: { ctx in
            wallpaper(ctx, size, theme)
            window(ctx, CGRect(x: 40, y: 34, width: 920, height: 500), theme, .document)
        }) else { return nil }
        // 鼠标停在最高那根柱子的左边缘：放大镜里一半是卡片底色，一半是柱子。
        let selection = CGRect(x: 236, y: 140, width: 312, height: 260)
        let mouse = CGPoint(x: selection.maxX, y: selection.maxY)
        return png(canvas(size, draw: { ctx in
            AnnotationRenderer.drawImage(base, in: CGRect(origin: .zero, size: size), ctx: ctx)
            dim(ctx, size, except: selection)
            selectionFrame(ctx, selection, knobs: true)
            sizeLabel(ctx, selection)
            magnifier(ctx, at: mouse, base: base, bounds: size)
        }))
    }

    /// 贴图：截好的图钉在所有窗口上面。
    static func pin(_ theme: Theme) -> Data? {
        let size = CGSize(width: 1000, height: 600)
        guard let base = canvas(size, draw: { ctx in
            wallpaper(ctx, size, theme)
            window(ctx, CGRect(x: 40, y: 34, width: 920, height: 500), theme, .document)
        }) else { return nil }
        let clip = CGRect(x: 228, y: 196, width: 700, height: 290)
        let marked = annotated(base, rect: clip)
        return png(canvas(size, draw: { ctx in
            wallpaper(ctx, size, theme)
            window(ctx, CGRect(x: 60, y: 60, width: 760, height: 470), theme, .design)
            guard let marked else { return }
            let pinRect = CGRect(x: 520, y: 250, width: 420, height: 174)
            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 0, height: 8), blur: 24, color: NSColor.black.withAlphaComponent(0.4).cgColor)
            roundedRect(ctx, pinRect, 6, .white)
            ctx.restoreGState()
            ctx.saveGState()
            ctx.addPath(CGPath(roundedRect: pinRect, cornerWidth: 6, cornerHeight: 6, transform: nil))
            ctx.clip()
            AnnotationRenderer.drawImage(marked, in: pinRect, ctx: ctx)
            ctx.restoreGState()
            ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.35).cgColor)
            ctx.setLineWidth(1)
            ctx.addPath(CGPath(roundedRect: pinRect.insetBy(dx: 0.5, dy: 0.5), cornerWidth: 6, cornerHeight: 6, transform: nil))
            ctx.strokePath()
        }))
    }

    /// 录屏：选好的范围外一圈虚线框，下面是录屏控制条；范围里有一个点击圈和刚按的键。
    static func record(_ theme: Theme) -> Data? {
        let size = CGSize(width: 1000, height: 600)
        let region = CGRect(x: 150, y: 70, width: 700, height: 380)
        guard let scene = canvas(size, draw: { ctx in
            wallpaper(ctx, size, theme)
            window(ctx, CGRect(x: 40, y: 34, width: 920, height: 500), theme, .document)
            dashedFrame(ctx, region)
            // 点击高亮：黄色的圈
            let click = CGPoint(x: region.minX + 520, y: region.minY + 230)
            ctx.setFillColor(NSColor.systemYellow.withAlphaComponent(0.35).cgColor)
            ctx.fillEllipse(in: CGRect(x: click.x - 26, y: click.y - 26, width: 52, height: 52))
            ctx.setStrokeColor(NSColor.systemYellow.cgColor)
            ctx.setLineWidth(3)
            ctx.strokeEllipse(in: CGRect(x: click.x - 26, y: click.y - 26, width: 52, height: 52))
            // 显示按键：范围底部中间
            let keys = NSAttributedString(string: "⇧⌘4", attributes: [.font: NSFont.systemFont(ofSize: 22, weight: .semibold), .foregroundColor: NSColor.white])
            let ks = keys.size()
            let pill = CGRect(x: region.midX - ks.width / 2 - 16, y: region.maxY - ks.height - 34, width: ks.width + 32, height: ks.height + 14)
            roundedRect(ctx, pill, 10, NSColor.black.withAlphaComponent(0.72))
            keys.draw(at: CGPoint(x: pill.minX + 16, y: pill.minY + 7))
        }) else { return nil }
        let model = RecordingSetupModel(options: RecordingOptions(format: .mp4, clickHighlight: true, showKeys: true), isWindow: false)
        model.options.systemAudio = true
        model.note = nil  // 截图模式没有「输入监控」权限，不显示那条提示
        let host = NSHostingView(rootView: RecordingSetupView(model: model, onStart: {}, onCancel: {}))
        let fitting = host.fittingSize  // 先量好大小，再关掉自动调整大小
        host.sizingOptions = []
        let frame = CGRect(x: region.midX - fitting.width / 2, y: region.maxY + 18, width: fitting.width, height: fitting.height)
        return compose(scene, size: size, theme: theme, views: [(host, frame)])
    }

    /// 长截图：框住一个会滚的列表，旁边的面板里是正在变长的整张长图预览。
    static func scroll(_ theme: Theme) -> Data? {
        let size = CGSize(width: 1000, height: 640)
        let windowRect = CGRect(x: 60, y: 40, width: 600, height: 560)
        let region = CGRect(x: windowRect.minX + 20, y: windowRect.minY + 56, width: windowRect.width - 40, height: 440)
        let scrolled: CGFloat = 1800
        guard let scene = canvas(size, draw: { ctx in
            wallpaper(ctx, size, theme)
            window(ctx, windowRect, theme, .list)
            // 窗口里的列表已经往下滚了一段
            let body = CGRect(x: windowRect.minX, y: windowRect.minY + 36, width: windowRect.width, height: windowRect.height - 36)
            ctx.saveGState()
            ctx.addPath(CGPath(roundedRect: windowRect, cornerWidth: 12, cornerHeight: 12, transform: nil))
            ctx.clip()
            ctx.setFillColor(theme.window.cgColor)
            ctx.fill(body)
            list(ctx, body, theme, top: scrolled)
            ctx.restoreGState()
            dashedFrame(ctx, region)
        }) else { return nil }
        // 预览：同一个列表从头到当前位置的整张长图
        let longHeight = scrolled + region.height
        let long = canvas(CGSize(width: region.width, height: longHeight)) { ctx in
            ctx.setFillColor(theme.window.cgColor)
            ctx.fill(CGRect(x: 0, y: 0, width: region.width, height: longHeight))
            list(ctx, CGRect(x: -20, y: -20, width: region.width + 40, height: longHeight + 20), theme, top: 0)
        }
        let model = ScrollCaptureModel()
        model.status = .growing
        model.height = Int(longHeight * 2)
        if let long {
            model.preview = ScrollPreviewFrame(image: long, imageSize: CGSize(width: long.width, height: long.height), pixelsPerPoint: 2,
                                               latest: nil, appendCount: 0)
        }
        let host = NSHostingView(rootView: ScrollCaptureView(model: model, onAuto: {}, onDone: {}, onCancel: {}))
        host.sizingOptions = []
        let panel = CGRect(x: region.maxX + 34, y: region.minY, width: 250, height: region.height)
        return compose(scene, size: size, theme: theme, views: [(host, panel)])
    }
}
