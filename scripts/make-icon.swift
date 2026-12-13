// 生成 Pictor 的 App 图标：深靛蓝圆角底板上一个取景框的四个角，中间一颗珊瑚色的四角星
// （Pictor 是「绘架座」，取景框代表截图）。
// 用法：swift scripts/make-icon.swift <输出的 .icns 路径> [预览 PNG 路径]
import AppKit

let palette = (
    top: NSColor(srgbRed: 0.20, green: 0.22, blue: 0.48, alpha: 1),
    bottom: NSColor(srgbRed: 0.09, green: 0.10, blue: 0.26, alpha: 1),
    frame: NSColor(srgbRed: 0.95, green: 0.93, blue: 0.88, alpha: 1),
    star: NSColor(srgbRed: 1.00, green: 0.47, blue: 0.38, alpha: 1),
    glow: NSColor(srgbRed: 1.00, green: 0.62, blue: 0.45, alpha: 0.35)
)

func starPath(center: NSPoint, outer: CGFloat, inner: CGFloat) -> NSBezierPath {
    let path = NSBezierPath()
    for i in 0..<8 {
        let angle = CGFloat(i) * .pi / 4 + .pi / 2
        let r = i % 2 == 0 ? outer : inner
        let p = NSPoint(x: center.x + cos(angle) * r, y: center.y + sin(angle) * r)
        if i == 0 { path.move(to: p) } else { path.line(to: p) }
    }
    path.close()
    return path
}

func drawIcon(pixels: Int) -> Data {
    let size = CGFloat(pixels)
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

    // macOS 图标网格：底板约占画布的 80%，四周留白。
    let inset = size * 0.1
    let plate = NSRect(x: inset, y: inset, width: size - inset * 2, height: size - inset * 2)
    let plateRadius = plate.width * 0.225
    let platePath = NSBezierPath(roundedRect: plate, xRadius: plateRadius, yRadius: plateRadius)

    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.35)
    shadow.shadowOffset = NSSize(width: 0, height: -size * 0.012)
    shadow.shadowBlurRadius = size * 0.03
    shadow.set()
    palette.bottom.setFill()
    platePath.fill()
    NSGraphicsContext.restoreGraphicsState()
    NSGradient(starting: palette.top, ending: palette.bottom)!.draw(in: platePath, angle: -90)

    // 取景框四个角：L 形粗线，圆头。
    let box = plate.insetBy(dx: plate.width * 0.2, dy: plate.width * 0.2)
    let arm = box.width * 0.26
    let line = max(1, plate.width * 0.055)
    palette.frame.setStroke()
    let corners: [(NSPoint, CGFloat, CGFloat)] = [
        (NSPoint(x: box.minX, y: box.maxY), 1, -1), (NSPoint(x: box.maxX, y: box.maxY), -1, -1),
        (NSPoint(x: box.minX, y: box.minY), 1, 1), (NSPoint(x: box.maxX, y: box.minY), -1, 1),
    ]
    for (p, dx, dy) in corners {
        let path = NSBezierPath()
        path.move(to: NSPoint(x: p.x + dx * arm, y: p.y))
        path.line(to: p)
        path.line(to: NSPoint(x: p.x, y: p.y + dy * arm))
        path.lineWidth = line
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        path.stroke()
    }

    // 中间的星：先画一圈淡淡的光晕，再画星。
    let center = NSPoint(x: plate.midX, y: plate.midY)
    let outer = box.width * 0.24
    palette.glow.setFill()
    NSBezierPath(ovalIn: NSRect(x: center.x - outer * 0.9, y: center.y - outer * 0.9,
                                width: outer * 1.8, height: outer * 1.8)).fill()
    palette.star.setFill()
    starPath(center: center, outer: outer, inner: outer * 0.34).fill()

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let args = CommandLine.arguments
guard args.count >= 2 else {
    FileHandle.standardError.write("用法：swift make-icon.swift <输出的 .icns 路径> [预览 PNG 路径]\n".data(using: .utf8)!)
    exit(2)
}
let output = URL(fileURLWithPath: args[1])
if args.count >= 3 {
    try drawIcon(pixels: 512).write(to: URL(fileURLWithPath: args[2]))
}
let iconset = FileManager.default.temporaryDirectory
    .appendingPathComponent("Pictor-\(UUID().uuidString).iconset")
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    try drawIcon(pixels: base).write(to: iconset.appendingPathComponent("icon_\(base)x\(base).png"))
    try drawIcon(pixels: base * 2).write(to: iconset.appendingPathComponent("icon_\(base)x\(base)@2x.png"))
}
let iconutil = Process()
iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
iconutil.arguments = ["-c", "icns", iconset.path, "-o", output.path]
try iconutil.run()
iconutil.waitUntilExit()
try? FileManager.default.removeItem(at: iconset)
exit(iconutil.terminationStatus)
