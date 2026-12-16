import AppKit
import PictorCore
import ScreenCaptureKit

/// 定格下来的一块屏：屏幕信息加按下快捷键那一刻的整屏图（像素）。
struct FrozenDisplay {
    let display: Display
    let screen: NSScreen
    let image: CGImage
}

/// 一次截图开始时定格的全部内容：每块屏的图、当时屏幕上的窗口（从前到后）。
struct FrozenScreens {
    let layout: ScreenLayout
    let displays: [FrozenDisplay]
    /// 普通窗口，frame 是全局左上坐标，从前到后排。
    let windows: [WindowEntry]
    let content: SCShareableContent

    func frozen(_ id: UInt32) -> FrozenDisplay? { displays.first(where: { $0.display.id == id }) }

    /// 某块屏上的窗口，换成屏内坐标。
    func windows(on display: Display) -> [CapturableWindow] {
        windows.compactMap { entry in
            let local = layout.localRect(fromGlobalTopLeft: entry.frame, on: display)
            guard local.intersects(display.localBounds) else { return nil }
            return CapturableWindow(id: entry.id, frame: local)
        }
    }
}

struct WindowEntry {
    let id: UInt32
    let frame: CGRect
}

enum CaptureError: Error {
    case noDisplays
    case windowNotFound
}

/// 用 ScreenCaptureKit 截屏、截窗口。
@MainActor
enum ScreenCapturer {
    /// 每块屏的信息（AppKit 坐标）。
    static func currentLayout() -> (ScreenLayout, [UInt32: NSScreen]) {
        var displays: [Display] = []
        var screens: [UInt32: NSScreen] = [:]
        for screen in NSScreen.screens {
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { continue }
            let id = number.uint32Value
            displays.append(Display(id: id, frame: screen.frame, scale: screen.backingScaleFactor))
            screens[id] = screen
        }
        return (ScreenLayout(displays: displays), screens)
    }

    /// 定格所有屏（onlyDisplay 不为空时只截那一块）。窗口列表要在遮罩出现之前取。
    static func freeze(onlyDisplay: UInt32? = nil) async throws -> FrozenScreens {
        let (layout, screens) = currentLayout()
        let windows = visibleWindows()
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        var frozen: [FrozenDisplay] = []
        try await withThrowingTaskGroup(of: FrozenDisplay?.self) { group in
            for display in layout.displays where onlyDisplay == nil || display.id == onlyDisplay {
                guard let scDisplay = content.displays.first(where: { $0.displayID == display.id }),
                      let screen = screens[display.id] else { continue }
                group.addTask {
                    let image = try await capture(scDisplay, display: display)
                    return await FrozenDisplay(display: display, screen: screen, image: image)
                }
            }
            for try await item in group { if let item { frozen.append(item) } }
        }
        guard !frozen.isEmpty else { throw CaptureError.noDisplays }
        return FrozenScreens(layout: layout, displays: frozen, windows: windows, content: content)
    }

    private nonisolated static func capture(_ scDisplay: SCDisplay, display: Display) async throws -> CGImage {
        let filter = SCContentFilter(display: scDisplay, excludingWindows: [])
        let config = SCStreamConfiguration()
        config.width = Int((display.frame.width * display.scale).rounded())
        config.height = Int((display.frame.height * display.scale).rounded())
        config.showsCursor = false
        config.captureResolution = .best
        return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
    }

    /// 截单个窗口：被别的窗口挡住的部分也完整。shadow 为 true 时带系统阴影，阴影外透明。
    /// 返回图、每点几像素，以及窗口本体（不含阴影）左上角在图里的像素位置。
    static func captureWindow(id: UInt32, in content: SCShareableContent, shadow: Bool) async throws
        -> (image: CGImage, scale: CGFloat, windowOffset: CGPoint) {
        guard let window = content.windows.first(where: { $0.windowID == id }) else { throw CaptureError.windowNotFound }
        let filter = SCContentFilter(desktopIndependentWindow: window)
        let scale = CGFloat(filter.pointPixelScale)
        // 阴影比窗口大一圈：先留足边距截下来，不缩放，再把四周全透明的部分裁掉。
        let margin: CGFloat = shadow ? 80 : 0
        let config = SCStreamConfiguration()
        config.width = Int(((filter.contentRect.width + margin * 2) * scale).rounded())
        config.height = Int(((filter.contentRect.height + margin * 2) * scale).rounded())
        config.scalesToFit = false
        config.showsCursor = false
        config.captureResolution = .best
        config.ignoreShadowsSingleWindow = !shadow
        config.shouldBeOpaque = false
        config.backgroundColor = .clear
        let raw = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        guard shadow, let trimmed = AlphaTrim.trim(raw) else { return (raw, scale, .zero) }
        return (trimmed.image, scale, trimmed.opaqueOrigin)
    }

    /// 窗口截图按「截图边角」处理：square 为 true 时先截不带阴影的窗口、把四个透明圆角补成直角；
    /// 要阴影的话再截一张带阴影的，把补好的窗口盖回它在那张图里的位置（阴影还是系统画的）。
    static func captureWindow(id: UInt32, in content: SCShareableContent, shadow: Bool, square: Bool) async throws
        -> (image: CGImage, scale: CGFloat, windowOffset: CGPoint) {
        guard square else { return try await captureWindow(id: id, in: content, shadow: shadow) }
        let plain = try await captureWindow(id: id, in: content, shadow: false)
        let squared = CornerShaping.squaredWindow(plain.image) ?? plain.image
        guard shadow else { return (squared, plain.scale, .zero) }
        let shadowed = try await captureWindow(id: id, in: content, shadow: true)
        let combined = CornerShaping.overlay(squared, on: shadowed.image, at: shadowed.windowOffset) ?? shadowed.image
        return (combined, shadowed.scale, shadowed.windowOffset)
    }

    /// 某个 App（按名字）的窗口编号。
    static func windowIDs(ownedBy owner: String) -> Set<UInt32> {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] else { return [] }
        return Set(list.compactMap { info in
            (info[kCGWindowOwnerName as String] as? String) == owner ? info[kCGWindowNumber as String] as? UInt32 : nil
        })
    }

    /// 系统自己的窗口（程序坞、菜单栏、通知等），不让选。
    private static let systemOwners: Set<String> = ["Dock", "Window Server", "Control Center", "Notification Center",
                                                     "SystemUIServer", "WindowManager"]

    /// 屏幕上能选的窗口：普通窗口和浮动面板（层级 0～19，程序坞是 20、菜单栏 24 往上），从前到后，
    /// 去掉 Pictor 自己的、系统自己的和太小的。
    static func visibleWindows() -> [WindowEntry] {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { return [] }
        let ownPID = ProcessInfo.processInfo.processIdentifier
        return list.compactMap { info in
            guard let layer = info[kCGWindowLayer as String] as? Int, (0..<20).contains(layer),
                  !systemOwners.contains(info[kCGWindowOwnerName as String] as? String ?? ""),
                  (info[kCGWindowOwnerPID as String] as? Int32) != ownPID,
                  (info[kCGWindowAlpha as String] as? Double ?? 1) > 0.01,
                  let number = info[kCGWindowNumber as String] as? UInt32,
                  let boundsDict = info[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsDict),
                  bounds.width >= 40, bounds.height >= 40 else { return nil }
            return WindowEntry(id: number, frame: bounds)
        }
    }
}

/// 裁掉图片四周全透明的部分，并找出不透明部分（窗口本体）的左上角。
enum AlphaTrim {
    static func trim(_ image: CGImage) -> (image: CGImage, opaqueOrigin: CGPoint)? {
        let width = image.width, height = image.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        guard let ctx = CGContext(data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        // 位图第 0 行是图片最上面一行（按内存顺序），alpha 在第 4 个字节。
        var minX = width, minY = height, maxX = -1, maxY = -1
        var opaqueMinX = width, opaqueMinY = height
        for y in 0..<height {
            let row = y * width * 4
            for x in 0..<width {
                let alpha = pixels[row + x * 4 + 3]
                guard alpha > 0 else { continue }
                if x < minX { minX = x }
                if x > maxX { maxX = x }
                if y < minY { minY = y }
                if y > maxY { maxY = y }
                if alpha > 250 {
                    if x < opaqueMinX { opaqueMinX = x }
                    if y < opaqueMinY { opaqueMinY = y }
                }
            }
        }
        guard maxX >= minX, maxY >= minY,
              let cropped = image.cropping(to: CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1))
        else { return nil }
        let origin = opaqueMinX < width ? CGPoint(x: opaqueMinX - minX, y: opaqueMinY - minY) : .zero
        return (cropped, origin)
    }
}
