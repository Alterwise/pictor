import AppKit

/// 菜单栏图标：取景框的四个角加中间一个点，是 App 图标的简化版。模板图，浅色深色菜单栏都能看清。
/// 录制时换成红点。
enum StatusIcon {
    static func make() -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            let box = NSRect(x: 2.5, y: 2.5, width: 13, height: 13)
            let arm: CGFloat = 4
            NSColor.black.setStroke()
            let corners: [(NSPoint, CGFloat, CGFloat)] = [
                (NSPoint(x: box.minX, y: box.maxY), 1, -1), (NSPoint(x: box.maxX, y: box.maxY), -1, -1),
                (NSPoint(x: box.minX, y: box.minY), 1, 1), (NSPoint(x: box.maxX, y: box.minY), -1, 1),
            ]
            for (p, dx, dy) in corners {
                let path = NSBezierPath()
                path.move(to: NSPoint(x: p.x + dx * arm, y: p.y))
                path.line(to: p)
                path.line(to: NSPoint(x: p.x, y: p.y + dy * arm))
                path.lineWidth = 1.6
                path.lineCapStyle = .round
                path.lineJoinStyle = .round
                path.stroke()
            }
            NSColor.black.setFill()
            NSBezierPath(ovalIn: NSRect(x: 7.4, y: 7.4, width: 3.2, height: 3.2)).fill()
            return true
        }
        image.isTemplate = true
        return image
    }

    /// 录制中的图标：红点。
    static func recording() -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            NSColor.systemRed.setFill()
            NSBezierPath(ovalIn: NSRect(x: 4, y: 4, width: 10, height: 10)).fill()
            return true
        }
        image.isTemplate = false
        return image
    }
}
