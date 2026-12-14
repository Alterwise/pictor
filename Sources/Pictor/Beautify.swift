import AppKit
import PictorCore
import SwiftUI

/// 美化的背景预设：四种渐变、两种纯色。名字和颜色都是自己定的。
enum BackgroundPreset: String, CaseIterable {
    case mist, sunset, ocean, mint, graphite, white

    var colors: [RGBA] {
        switch self {
        case .mist: return [RGBA(r: 0.88, g: 0.92, b: 0.99), RGBA(r: 0.81, g: 0.87, b: 0.95)]
        case .sunset: return [RGBA(r: 0.99, g: 0.71, b: 0.53), RGBA(r: 0.96, g: 0.42, b: 0.53)]
        case .ocean: return [RGBA(r: 0.31, g: 0.67, b: 1.0), RGBA(r: 0.20, g: 0.38, b: 0.86)]
        case .mint: return [RGBA(r: 0.83, g: 0.97, b: 0.62), RGBA(r: 0.45, g: 0.84, b: 0.64)]
        case .graphite: return [RGBA(r: 0.17, g: 0.18, b: 0.19)]
        case .white: return [RGBA(r: 1, g: 1, b: 1)]
        }
    }
}

/// 一次美化 / 带壳的参数。padding 是像素，radius 是点。
struct BeautifyOptions: Equatable {
    var preset: BackgroundPreset?
    var customColor: RGBA
    var padding: CGFloat
    var radius: CGFloat
    var shadow: Bool
    var ratio: AspectRatio
    /// nil 时只美化，不套外壳。
    var frame: DeviceFrame?

    var backgroundColors: [RGBA] { preset?.colors ?? [customColor] }
}

/// 把截图画成美化后的图：（可选）套外壳，铺背景，留白，圆角，阴影。屏幕预览和导出用同一份代码。
@MainActor
enum BeautifyRenderer {
    static func render(_ image: CGImage, scale: CGFloat, options: BeautifyOptions) -> CGImage? {
        let content: CGImage
        if let frame = options.frame {
            guard let shelled = shell(image, kind: frame, scale: scale) else { return nil }
            content = shelled
        } else {
            content = image
        }
        let size = CGSize(width: content.width, height: content.height)
        let layout = BeautifyLayout.make(content: size, padding: options.padding, ratio: options.ratio)
        guard let ctx = context(layout.canvas) else { return nil }
        fill(ctx, rect: CGRect(origin: .zero, size: layout.canvas), colors: options.backgroundColors)
        let rect = layout.image
        let radius = options.frame == nil ? options.radius * scale : 0
        let path = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
        let shadowColor = NSColor.black.withAlphaComponent(0.35).cgColor
        if options.frame != nil {
            // 外壳本身有圆角和透明的地方：直接让外壳图投影。
            ctx.saveGState()
            if options.shadow { ctx.setShadow(offset: CGSize(width: 0, height: -10 * scale), blur: 28 * scale, color: shadowColor) }
            AnnotationRenderer.drawImage(content, in: rect, ctx: ctx)
            ctx.restoreGState()
            return ctx.makeImage()
        }
        if options.shadow {
            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 0, height: -10 * scale), blur: 28 * scale, color: shadowColor)
            ctx.addPath(path)
            ctx.setFillColor(NSColor.black.cgColor)
            ctx.fillPath()
            ctx.restoreGState()
        }
        ctx.saveGState()
        ctx.addPath(path)
        ctx.clip()
        AnnotationRenderer.drawImage(content, in: rect, ctx: ctx)
        ctx.restoreGState()
        return ctx.makeImage()
    }

    /// 套外壳：外壳按截图大小长出来，截图本身不缩放。
    static func shell(_ image: CGImage, kind: DeviceFrame, scale s: CGFloat) -> CGImage? {
        let layout = DeviceFrameLayout.make(kind, content: CGSize(width: image.width, height: image.height), scale: s)
        guard let ctx = context(layout.size) else { return nil }
        let full = CGRect(origin: .zero, size: layout.size)
        let r = layout.cornerRadius
        switch kind {
        case .macWindow, .browser:
            let outline = CGPath(roundedRect: full, cornerWidth: r, cornerHeight: r, transform: nil)
            ctx.saveGState()
            ctx.addPath(outline)
            ctx.clip()
            fill(ctx, rect: CGRect(x: 0, y: 0, width: full.width, height: layout.barHeight),
                 colors: [RGBA(r: 0.93, g: 0.93, b: 0.94), RGBA(r: 0.88, g: 0.88, b: 0.89)], vertical: true)
            drawTrafficDots(ctx, barHeight: 28 * s, scale: s)
            if kind == .browser { drawBrowserBars(ctx, width: full.width, scale: s) }
            ctx.setFillColor(NSColor(white: 0.78, alpha: 1).cgColor)
            ctx.fill(CGRect(x: 0, y: layout.barHeight - max(1, s), width: full.width, height: max(1, s)))
            AnnotationRenderer.drawImage(image, in: layout.screen, ctx: ctx)
            ctx.restoreGState()
            ctx.addPath(CGPath(roundedRect: full.insetBy(dx: s / 2, dy: s / 2), cornerWidth: r, cornerHeight: r, transform: nil))
            ctx.setStrokeColor(NSColor.black.withAlphaComponent(0.18).cgColor)
            ctx.setLineWidth(s)
            ctx.strokePath()
        case .laptop:
            let screen = layout.screen
            // 屏幕外框（上盖）：高 = 截图高 + 顶边 + 边框，宽 = 截图宽 + 两边边框。
            let lidHeight = full.height - layout.barHeight
            let bezel = lidHeight - screen.height - screen.minY
            let lid = CGRect(x: screen.minX - bezel, y: 0, width: screen.width + 2 * bezel, height: lidHeight)
            ctx.addPath(CGPath(roundedRect: lid, cornerWidth: r, cornerHeight: r, transform: nil))
            ctx.setFillColor(NSColor(white: 0.12, alpha: 1).cgColor)
            ctx.fillPath()
            ctx.setFillColor(NSColor(white: 0.24, alpha: 1).cgColor)
            let camera = max(2, 3 * s)
            ctx.fillEllipse(in: CGRect(x: lid.midX - camera, y: screen.minY / 2 - camera, width: camera * 2, height: camera * 2))
            AnnotationRenderer.drawImage(image, in: screen, ctx: ctx)
            let base = CGRect(x: 0, y: lid.maxY, width: full.width, height: layout.barHeight)
            let baseRadius = layout.barHeight / 2
            ctx.saveGState()
            ctx.addPath(CGPath(roundedRect: base, cornerWidth: baseRadius, cornerHeight: baseRadius, transform: nil))
            ctx.clip()
            fill(ctx, rect: base, colors: [RGBA(r: 0.86, g: 0.87, b: 0.89), RGBA(r: 0.70, g: 0.71, b: 0.74)], vertical: true)
            let notch = CGRect(x: base.midX - base.width * 0.07, y: base.minY, width: base.width * 0.14, height: base.height * 0.35)
            ctx.addPath(CGPath(roundedRect: notch, cornerWidth: notch.height / 2, cornerHeight: notch.height / 2, transform: nil))
            ctx.setFillColor(NSColor(white: 0.62, alpha: 1).cgColor)
            ctx.fillPath()
            ctx.restoreGState()
        case .phone:
            ctx.addPath(CGPath(roundedRect: full, cornerWidth: r, cornerHeight: r, transform: nil))
            ctx.setFillColor(NSColor(white: 0.11, alpha: 1).cgColor)
            ctx.fillPath()
            ctx.addPath(CGPath(roundedRect: full.insetBy(dx: s, dy: s), cornerWidth: r - s, cornerHeight: r - s, transform: nil))
            ctx.setStrokeColor(NSColor(white: 0.28, alpha: 1).cgColor)
            ctx.setLineWidth(2 * s)
            ctx.strokePath()
            let screen = layout.screen
            let inner = max(0, r - screen.minX)
            ctx.saveGState()
            ctx.addPath(CGPath(roundedRect: screen, cornerWidth: inner, cornerHeight: inner, transform: nil))
            ctx.clip()
            AnnotationRenderer.drawImage(image, in: screen, ctx: ctx)
            ctx.restoreGState()
            let camera = max(2, screen.minX * 0.2)
            ctx.setFillColor(NSColor(white: 0.25, alpha: 1).cgColor)
            ctx.fillEllipse(in: CGRect(x: full.midX - camera, y: screen.minY / 2 - camera, width: camera * 2, height: camera * 2))
        }
        return ctx.makeImage()
    }

    private static func drawTrafficDots(_ ctx: CGContext, barHeight: CGFloat, scale s: CGFloat) {
        let colors: [NSColor] = [NSColor(srgbRed: 1, green: 0.37, blue: 0.34, alpha: 1),
                                 NSColor(srgbRed: 1, green: 0.74, blue: 0.18, alpha: 1),
                                 NSColor(srgbRed: 0.16, green: 0.78, blue: 0.25, alpha: 1)]
        let d = 12 * s
        for (index, color) in colors.enumerated() {
            ctx.setFillColor(color.cgColor)
            ctx.fillEllipse(in: CGRect(x: 14 * s + CGFloat(index) * (d + 8 * s), y: (barHeight - d) / 2, width: d, height: d))
        }
    }

    /// 浏览器外框：一个标签页、后退前进箭头、地址栏（里面一条灰色占位，不写真实网址）。
    private static func drawBrowserBars(_ ctx: CGContext, width: CGFloat, scale s: CGFloat) {
        let tab = CGRect(x: 90 * s, y: 6 * s, width: min(220 * s, width * 0.3), height: 22 * s)
        ctx.addPath(CGPath(roundedRect: tab, cornerWidth: 6 * s, cornerHeight: 6 * s, transform: nil))
        ctx.setFillColor(NSColor(white: 0.97, alpha: 1).cgColor)
        ctx.fillPath()
        ctx.setFillColor(NSColor(white: 0.97, alpha: 1).cgColor)
        ctx.fill(CGRect(x: 0, y: 28 * s, width: width, height: 36 * s))
        ctx.setStrokeColor(NSColor(white: 0.55, alpha: 1).cgColor)
        ctx.setLineWidth(1.6 * s)
        ctx.setLineCap(.round)
        for (x, dir) in [(18 * s, CGFloat(1)), (40 * s, CGFloat(-1))] {
            let cy = 46 * s
            ctx.move(to: CGPoint(x: x + 4 * s * dir, y: cy - 5 * s))
            ctx.addLine(to: CGPoint(x: x - 2 * s * dir, y: cy))
            ctx.addLine(to: CGPoint(x: x + 4 * s * dir, y: cy + 5 * s))
            ctx.strokePath()
        }
        let field = CGRect(x: 64 * s, y: 34 * s, width: max(40 * s, width - 80 * s), height: 24 * s)
        ctx.addPath(CGPath(roundedRect: field, cornerWidth: 12 * s, cornerHeight: 12 * s, transform: nil))
        ctx.setFillColor(NSColor.white.cgColor)
        ctx.fillPath()
        ctx.addPath(CGPath(roundedRect: field, cornerWidth: 12 * s, cornerHeight: 12 * s, transform: nil))
        ctx.setStrokeColor(NSColor(white: 0.84, alpha: 1).cgColor)
        ctx.setLineWidth(s)
        ctx.strokePath()
        let placeholder = CGRect(x: field.minX + 14 * s, y: field.midY - 3 * s, width: min(field.width * 0.35, 260 * s), height: 6 * s)
        ctx.addPath(CGPath(roundedRect: placeholder, cornerWidth: 3 * s, cornerHeight: 3 * s, transform: nil))
        ctx.setFillColor(NSColor(white: 0.86, alpha: 1).cgColor)
        ctx.fillPath()
    }

    /// 左上原点、y 向下的位图上下文（单位像素）。
    private static func context(_ size: CGSize) -> CGContext? {
        let ctx = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        ctx?.translateBy(x: 0, y: size.height)
        ctx?.scaleBy(x: 1, y: -1)
        return ctx
    }

    /// 纯色或渐变（默认从左上到右下，vertical 时从上到下）。
    private static func fill(_ ctx: CGContext, rect: CGRect, colors: [RGBA], vertical: Bool = false) {
        let cgColors = colors.map { AnnotationRenderer.nsColor($0).cgColor }
        if cgColors.count == 1 {
            ctx.setFillColor(cgColors[0])
            ctx.fill(rect)
            return
        }
        guard let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: cgColors as CFArray,
                                        locations: nil) else { return }
        ctx.saveGState()
        ctx.clip(to: rect)
        let end = vertical ? CGPoint(x: rect.minX, y: rect.maxY) : CGPoint(x: rect.maxX, y: rect.maxY)
        ctx.drawLinearGradient(gradient, start: rect.origin, end: end, options: [])
        ctx.restoreGState()
    }
}

// MARK: - 面板

/// 美化 / 带壳面板：左边调参数，右边实时预览；点「完成」回到工具条继续标注、复制、保存。
@MainActor
final class BeautifyWindowController: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private var completion: ((CGImage?) -> Void)?
    /// 打开着的面板的参数（调试入口用）。
    private(set) var model: BeautifyModel?

    func open(image: CGImage, scale: CGFloat, deviceFrame: Bool, settings: AppSettings, completion: @escaping (CGImage?) -> Void) {
        window?.close()
        self.completion = completion
        let model = BeautifyModel(image: image, scale: scale, deviceFrame: deviceFrame, settings: settings)
        self.model = model
        let view = BeautifyView(model: model, onDone: { [weak self] in self?.confirm() },
                                onCancel: { [weak self] in self?.finish(nil) })
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 980, height: 620),
                              styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.title = L10n.text(deviceFrame ? "beautify.frameTitle" : "beautify.title")
        window.contentView = NSHostingView(rootView: view)
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.level = .floating
        window.center()
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        self.window = window
    }

    /// 「完成」：按当前参数全尺寸画好，带回工具条。
    func confirm() {
        finish(model?.renderFull())
    }

    private func finish(_ image: CGImage?) {
        let completion = self.completion
        self.completion = nil
        model = nil
        window?.delegate = nil
        window?.close()
        window = nil
        completion?(image)
    }

    func windowWillClose(_ notification: Notification) {
        // 点关闭按钮等同「取消」。
        let completion = self.completion
        self.completion = nil
        window = nil
        model = nil
        completion?(nil)
    }
}

@MainActor
@Observable
final class BeautifyModel {
    let image: CGImage
    let scale: CGFloat
    let deviceFrame: Bool
    private let settings: AppSettings
    /// 预览用的缩小图和缩小倍数（大图每动一下都全尺寸重画太慢）。
    private let previewImage: CGImage
    private let previewFactor: CGFloat
    var options: BeautifyOptions {
        didSet { save(); updatePreview() }
    }
    var preview: CGImage?

    init(image: CGImage, scale: CGFloat, deviceFrame: Bool, settings: AppSettings) {
        self.image = image
        self.scale = scale
        self.deviceFrame = deviceFrame
        self.settings = settings
        options = settings.beautifyOptions(frame: deviceFrame ? settings.deviceFrame : nil)
        let longest = CGFloat(max(image.width, image.height))
        previewFactor = min(1, 1400 / longest)
        previewImage = previewFactor < 1 ? Self.scaled(image, by: previewFactor) ?? image : image
        updatePreview()
    }

    private func updatePreview() {
        var small = options
        small.padding = options.padding * previewFactor
        preview = BeautifyRenderer.render(previewImage, scale: scale * previewFactor, options: small)
    }

    func renderFull() -> CGImage? { BeautifyRenderer.render(image, scale: scale, options: options) }

    private func save() {
        settings.saveBeautify(options)
    }

    private static func scaled(_ image: CGImage, by factor: CGFloat) -> CGImage? {
        let width = max(1, Int(CGFloat(image.width) * factor)), height = max(1, Int(CGFloat(image.height) * factor))
        guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return ctx.makeImage()
    }
}

struct BeautifyView: View {
    @Bindable var model: BeautifyModel
    let onDone: () -> Void
    let onCancel: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            Form {
                if model.deviceFrame {
                    Section(L10n.text("beautify.frame")) {
                        Picker("", selection: Binding(get: { model.options.frame ?? .macWindow },
                                                      set: { model.options.frame = $0 })) {
                            ForEach(DeviceFrame.allCases, id: \.self) { frame in
                                Text(L10n.text("frame.\(frame.rawValue)")).tag(frame)
                            }
                        }
                        .pickerStyle(.radioGroup)
                        .labelsHidden()
                    }
                }
                Section(L10n.text("beautify.background")) {
                    HStack(spacing: 8) {
                        ForEach(BackgroundPreset.allCases, id: \.self) { preset in
                            Button { model.options.preset = preset } label: {
                                swatch(preset.colors, selected: model.options.preset == preset)
                            }
                            .buttonStyle(.plain)
                            .help(L10n.text("preset.\(preset.rawValue)"))
                        }
                        ColorPicker("", selection: Binding(get: {
                            Color(nsColor: AnnotationRenderer.nsColor(model.options.customColor))
                        }, set: { color in
                            if let c = NSColor(color).usingColorSpace(.sRGB) {
                                model.options.customColor = RGBA(r: c.redComponent, g: c.greenComponent, b: c.blueComponent)
                                model.options.preset = nil
                            }
                        }), supportsOpacity: false)
                        .labelsHidden()
                        .frame(width: 32, height: 26)
                        .help(L10n.text("beautify.customColor"))
                    }
                }
                Section {
                    LabeledContent(L10n.text("beautify.padding")) {
                        Slider(value: Binding(get: { model.options.padding }, set: { model.options.padding = ($0 / 4).rounded() * 4 }),
                               in: 0...BeautifyLayout.maxPadding)
                        Text("\(Int(model.options.padding)) px").monospacedDigit().frame(width: 52, alignment: .trailing)
                    }
                    if !model.deviceFrame {
                        LabeledContent(L10n.text("beautify.radius")) {
                            Slider(value: Binding(get: { model.options.radius }, set: { model.options.radius = $0.rounded() }),
                                   in: 0...40)
                            Text("\(Int(model.options.radius))").monospacedDigit().frame(width: 52, alignment: .trailing)
                        }
                    }
                    Toggle(L10n.text("beautify.shadow"), isOn: $model.options.shadow)
                    Picker(L10n.text("beautify.ratio"), selection: $model.options.ratio) {
                        Text(L10n.text("beautify.ratioAuto")).tag(AspectRatio.auto)
                        Text("16:9").tag(AspectRatio.wide)
                        Text("4:3").tag(AspectRatio.standard)
                        Text("1:1").tag(AspectRatio.square)
                    }
                    .pickerStyle(.segmented)
                }
                Section {
                    HStack {
                        Spacer()
                        Button(L10n.text("record.cancel"), action: onCancel).keyboardShortcut(.cancelAction)
                        Button(L10n.text("beautify.done"), action: onDone)
                            .buttonStyle(.borderedProminent)
                            .keyboardShortcut(.defaultAction)
                    }
                }
            }
            .formStyle(.grouped)
            .frame(width: 330)
            ZStack {
                CheckerboardBackground()
                if let preview = model.preview {
                    Image(decorative: preview, scale: 1)
                        .resizable()
                        .scaledToFit()
                        .padding(24)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 860, minHeight: 520)
    }

    private func swatch(_ colors: [RGBA], selected: Bool) -> some View {
        let fill: AnyShapeStyle = colors.count > 1
            ? AnyShapeStyle(LinearGradient(colors: colors.map { Color(nsColor: AnnotationRenderer.nsColor($0)) },
                                           startPoint: .topLeading, endPoint: .bottomTrailing))
            : AnyShapeStyle(Color(nsColor: AnnotationRenderer.nsColor(colors[0])))
        return RoundedRectangle(cornerRadius: 6)
            .fill(fill)
            .frame(width: 26, height: 26)
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(selected ? Color.accentColor : Color.primary.opacity(0.2),
                                                                    lineWidth: selected ? 2.5 : 1))
    }
}

/// 预览区的灰白棋盘格，透明的地方看得出来。
private struct CheckerboardBackground: View {
    var body: some View {
        Canvas { context, size in
            let cell: CGFloat = 10
            for row in 0..<Int(size.height / cell) + 1 {
                for column in 0..<Int(size.width / cell) + 1 where (row + column) % 2 == 0 {
                    context.fill(Path(CGRect(x: CGFloat(column) * cell, y: CGFloat(row) * cell, width: cell, height: cell)),
                                 with: .color(.gray.opacity(0.12)))
                }
            }
        }
    }
}
