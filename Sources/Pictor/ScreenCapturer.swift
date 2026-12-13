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
    static func captureWindow(id: UInt32, in content: SCShareableContent, shadow: Bool) async throws -> (CGImage, CGFloat) {
        guard let window = content.windows.first(where: { $0.windowID == id }) else { throw CaptureError.windowNotFound }
        let filter = SCContentFilter(desktopIndependentWindow: window)
        let scale = CGFloat(filter.pointPixelScale)
        let config = SCStreamConfiguration()
        config.width = Int((filter.contentRect.width * scale).rounded())
        config.height = Int((filter.contentRect.height * scale).rounded())
        config.showsCursor = false
        config.captureResolution = .best
        config.ignoreShadowsSingleWindow = !shadow
        config.shouldBeOpaque = false
        config.backgroundColor = .clear
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        return (image, scale)
    }

    /// 某个 App（按名字）的窗口编号。
    static func windowIDs(ownedBy owner: String) -> Set<UInt32> {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] else { return [] }
        return Set(list.compactMap { info in
            (info[kCGWindowOwnerName as String] as? String) == owner ? info[kCGWindowNumber as String] as? UInt32 : nil
        })
    }

    /// 屏幕上的普通窗口（层级 0），从前到后，去掉 Pictor 自己的和太小的。
    static func visibleWindows() -> [WindowEntry] {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { return [] }
        let ownPID = ProcessInfo.processInfo.processIdentifier
        return list.compactMap { info in
            guard (info[kCGWindowLayer as String] as? Int) == 0,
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
