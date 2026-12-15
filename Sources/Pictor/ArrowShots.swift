import AppKit
import PictorCore

/// 渐粗箭头的样图（pictor --snapshot 时一起渲染）：用真实的标注渲染和导出，浅色、深色底各一份。
@MainActor
enum ArrowShots {
    static func all() -> [(String, Data?)] {
        var shots: [(String, Data?)] = []
        for (index, width) in ArrowGeometry.levels.enumerated() {
            shots.append(("arrow-level-\(index + 1)", level(width, label: index + 1)))
        }
        shots.append(("arrow-overview", overview()))
        shots.append(("arrow-short", short()))
        shots.append(("arrow-before-after", beforeAfter()))
        return shots
    }

    /// 一块底图：浅色或深色，上面几条灰条当界面。
    private static func base(size: CGSize, dark: Bool) -> CGImage? {
        ReadmeShots.canvas(size) { ctx in
            ctx.setFillColor((dark ? NSColor(white: 0.13, alpha: 1) : NSColor(white: 0.985, alpha: 1)).cgColor)
            ctx.fill(CGRect(origin: .zero, size: size))
            let bar = dark ? NSColor(white: 0.3, alpha: 1) : NSColor(white: 0.86, alpha: 1)
            for i in 0..<Int(size.height / 46) {
                ReadmeShots.roundedRect(ctx, CGRect(x: 24, y: 24 + CGFloat(i) * 46, width: CGFloat(120 + (i * 61) % 160), height: 12), 6, bar)
            }
        }
    }

    /// 在底图上画一组箭头，按真实导出得到图片。
    private static func render(size: CGSize, dark: Bool, arrows: [(CGPoint, CGPoint, CGFloat, RGBA)]) -> CGImage? {
        guard let image = base(size: size, dark: dark) else { return nil }
        let model = CanvasModel(baseImage: image, scale: 2)
        for (from, to, width, color) in arrows {
            model.document.add(.arrow(from: from, to: to), style: AnnotationStyle(color: color, lineWidth: width, fontSize: 16))
        }
        return CanvasExporter.image(of: model, includeMeasure: false)
    }

    /// 左右拼起来，上面写一行说明。
    private static func sideBySide(_ left: CGImage?, _ right: CGImage?, title: String, size: CGSize) -> Data? {
        let total = CGSize(width: size.width * 2 + 24, height: size.height + 44)
        return ReadmeShots.png(ReadmeShots.canvas(total) { ctx in
            ctx.setFillColor(NSColor(white: 0.55, alpha: 1).cgColor)
            ctx.fill(CGRect(origin: .zero, size: total))
            NSAttributedString(string: title, attributes: [.font: NSFont.systemFont(ofSize: 15, weight: .semibold), .foregroundColor: NSColor.white])
                .draw(at: CGPoint(x: 8, y: 11))
            if let left { AnnotationRenderer.drawImage(left, in: CGRect(x: 8, y: 36, width: size.width, height: size.height), ctx: ctx) }
            if let right { AnnotationRenderer.drawImage(right, in: CGRect(x: 16 + size.width, y: 36, width: size.width, height: size.height), ctx: ctx) }
        })
    }

    /// 一档粗细：斜着一根长的、横着一根中的、一根短的。
    private static func level(_ width: CGFloat, label: Int) -> Data? {
        let size = CGSize(width: 420, height: 280)
        let arrows: [(CGPoint, CGPoint, CGFloat, RGBA)] = [
            (CGPoint(x: 330, y: 250), CGPoint(x: 150, y: 60), width, .red),
            (CGPoint(x: 40, y: 200), CGPoint(x: 230, y: 200), width, .red),
            (CGPoint(x: 330, y: 90), CGPoint(x: 380, y: 60), width, .red),
        ]
        return sideBySide(render(size: size, dark: false, arrows: arrows), render(size: size, dark: true, arrows: arrows),
                          title: "第 \(label) 档（粗细 \(Int(width))） · Level \(label) of 5", size: size)
    }

    /// 五档并排，几种颜色。
    private static func overview() -> Data? {
        let size = CGSize(width: 560, height: 300)
        let colors: [RGBA] = [.red, .orange, .yellow, .green, .blue]
        let arrows: [(CGPoint, CGPoint, CGFloat, RGBA)] = ArrowGeometry.levels.enumerated().map { i, width in
            let x = 60 + CGFloat(i) * 105
            return (CGPoint(x: x, y: 270), CGPoint(x: x + 40, y: 50), width, i == 0 ? .red : colors[i])
        }
        return sideBySide(render(size: size, dark: false, arrows: arrows), render(size: size, dark: true, arrows: arrows),
                          title: "五档粗细 · Five widths (2 / 3 / 4 / 6 / 8)", size: size)
    }

    /// 短箭头：最粗一档，拖得越短头越小，不变形。
    private static func short() -> Data? {
        let size = CGSize(width: 420, height: 200)
        let lengths: [CGFloat] = [6, 12, 20, 32, 50, 80]
        var x: CGFloat = 30
        var arrows: [(CGPoint, CGPoint, CGFloat, RGBA)] = []
        for length in lengths {
            arrows.append((CGPoint(x: x, y: 150), CGPoint(x: x + length * 0.6, y: 150 - length * 0.8), 8, .red))
            x += max(40, length * 0.6 + 26)
        }
        return sideBySide(render(size: size, dark: false, arrows: arrows), render(size: size, dark: true, arrows: arrows),
                          title: "短箭头（最粗档，长 6～80 点） · Short arrows", size: size)
    }

    /// 改之前（等宽线 + 小三角）和改之后，同样粗细 3、同样位置。
    private static func beforeAfter() -> Data? {
        let size = CGSize(width: 420, height: 280)
        let from = CGPoint(x: 320, y: 250), to = CGPoint(x: 120, y: 50)
        let before = base(size: size, dark: false).flatMap { image -> CGImage? in
            ReadmeShots.canvas(size) { ctx in
                AnnotationRenderer.drawImage(image, in: CGRect(origin: .zero, size: size), ctx: ctx)
                // 原来的画法：等宽线 + 小三角头
                let width: CGFloat = 3, dx = to.x - from.x, dy = to.y - from.y, length = hypot(dx, dy)
                let ux = dx / length, uy = dy / length, head = min(max(12, width * 4.5), length * 0.6), half = head * 0.55
                let base = CGPoint(x: to.x - ux * head, y: to.y - uy * head)
                ctx.setStrokeColor(AnnotationRenderer.nsColor(.red).cgColor)
                ctx.setLineWidth(width)
                ctx.setLineCap(.round)
                ctx.strokeLineSegments(between: [from, CGPoint(x: to.x - ux * head * 0.7, y: to.y - uy * head * 0.7)])
                ctx.setFillColor(AnnotationRenderer.nsColor(.red).cgColor)
                ctx.move(to: to)
                ctx.addLine(to: CGPoint(x: base.x - uy * half, y: base.y + ux * half))
                ctx.addLine(to: CGPoint(x: base.x + uy * half, y: base.y - ux * half))
                ctx.closePath()
                ctx.fillPath()
            }
        }
        let after = render(size: size, dark: false, arrows: [(from, to, 3, .red)])
        return sideBySide(before, after, title: "改之前（左） / 改之后（右），粗细都是 3 · Before / after", size: size)
    }
}
