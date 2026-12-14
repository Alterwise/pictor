import AppKit
import PictorCore
import QuartzCore

/// 一个不抢焦点、点不到的透明浮窗（录屏时的各种浮层都用它）。
@MainActor
class PassThroughPanel: NSPanel {
    init(frame: NSRect, level: NSWindow.Level) {
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        self.level = level
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = true
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
    }
}

// MARK: - 虚线框

/// 录制范围外面一圈虚线框。录屏时排除掉，不会录进视频。录窗口时跟着窗口走。
@MainActor
final class RecordingFrameWindow {
    private let panel: PassThroughPanel
    private let view = DashedFrameView()
    private var timer: Timer?
    private static let outset: CGFloat = 4

    init(rect: CGRect) {
        panel = PassThroughPanel(frame: rect.insetBy(dx: -Self.outset, dy: -Self.outset), level: .statusBar)
        panel.contentView = view
    }

    var windowNumber: Int { panel.windowNumber }
    var frame: CGRect { panel.frame.insetBy(dx: Self.outset, dy: Self.outset) }

    func show() { panel.orderFrontRegardless() }

    func setRecording(_ recording: Bool) {
        view.recording = recording
        view.needsDisplay = true
    }

    /// 录窗口时每 0.25 秒看一次窗口挪到了哪。
    func follow(windowID: UInt32) {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.moveToWindow(windowID) }
        }
    }

    private func moveToWindow(_ id: UInt32) {
        guard let list = CGWindowListCopyWindowInfo([.optionIncludingWindow], CGWindowID(id)) as? [[String: Any]],
              let bounds = list.first?[kCGWindowBounds as String] as? [String: CGFloat],
              let primary = NSScreen.screens.first(where: { $0.frame.origin == .zero }) else { return }
        let topLeft = CGRect(x: bounds["X"] ?? 0, y: bounds["Y"] ?? 0, width: bounds["Width"] ?? 0, height: bounds["Height"] ?? 0)
        let appKit = CGRect(x: topLeft.minX, y: primary.frame.height - topLeft.maxY, width: topLeft.width, height: topLeft.height)
        let target = appKit.insetBy(dx: -Self.outset, dy: -Self.outset)
        if panel.frame != target { panel.setFrame(target, display: true) }
    }

    func close() {
        timer?.invalidate()
        timer = nil
        panel.orderOut(nil)
    }
}

private final class DashedFrameView: NSView {
    var recording = false

    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(rect: bounds.insetBy(dx: 2, dy: 2))
        path.lineWidth = 2
        path.setLineDash([6, 4], count: 2, phase: 0)
        (recording ? NSColor.systemRed : NSColor.white).withAlphaComponent(0.95).setStroke()
        path.stroke()
        let shadow = NSBezierPath(rect: bounds.insetBy(dx: 0.5, dy: 0.5))
        shadow.lineWidth = 1
        NSColor.black.withAlphaComponent(0.35).setStroke()
        shadow.stroke()
    }
}

// MARK: - 录制中的小控制条

/// 录制中贴在录制范围旁边的小条：计时、暂停 / 继续、停止。录屏时排除掉，不会录进视频。
@MainActor
final class RecordingHUD {
    private let panel: NSPanel
    private let timeLabel = NSTextField(labelWithString: "0:00")
    private let pauseButton: NSButton
    private let stopButton: NSButton
    var onPause: (() -> Void)?
    var onStop: (() -> Void)?

    init(near rect: CGRect, showsPause: Bool) {
        let size = NSSize(width: showsPause ? 148 : 112, height: 34)
        panel = NSPanel(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: false)
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        let content = NSVisualEffectView(frame: NSRect(origin: .zero, size: size))
        content.material = .hudWindow
        content.state = .active
        content.wantsLayer = true
        content.layer?.cornerRadius = 17
        pauseButton = NSButton(image: NSImage(systemSymbolName: "pause.fill", accessibilityDescription: nil)!, target: nil, action: nil)
        stopButton = NSButton(image: NSImage(systemSymbolName: "stop.fill", accessibilityDescription: nil)!, target: nil, action: nil)
        let dot = NSImageView(image: NSImage(systemSymbolName: "circle.fill", accessibilityDescription: nil)!)
        dot.contentTintColor = .systemRed
        dot.symbolConfiguration = .init(pointSize: 9, weight: .bold)
        timeLabel.font = .monospacedDigitSystemFont(ofSize: 13, weight: .semibold)
        for button in [pauseButton, stopButton] {
            button.isBordered = false
            button.bezelStyle = .regularSquare
            button.contentTintColor = .labelColor
        }
        stopButton.contentTintColor = .systemRed
        pauseButton.toolTip = L10n.text("record.pause")
        stopButton.toolTip = L10n.text("record.stop")
        let stack = NSStackView(views: showsPause ? [dot, timeLabel, pauseButton, stopButton] : [dot, timeLabel, stopButton])
        stack.orientation = .horizontal
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 0, left: 12, bottom: 0, right: 10)
        stack.frame = content.bounds
        stack.autoresizingMask = [.width, .height]
        content.addSubview(stack)
        panel.contentView = content
        pauseButton.target = self
        pauseButton.action = #selector(pauseClicked)
        stopButton.target = self
        stopButton.action = #selector(stopClicked)
        place(near: rect)
    }

    var windowNumber: Int { panel.windowNumber }

    /// 放在录制范围右上角外面；上面放不下就放下面，还放不下就放在范围里面的右上角。
    private func place(near rect: CGRect) {
        let size = panel.frame.size
        let screen = NSScreen.screens.first(where: { $0.frame.intersects(rect) }) ?? NSScreen.main!
        let visible = screen.visibleFrame
        var origin = CGPoint(x: rect.maxX - size.width, y: rect.maxY + 10)
        if origin.y + size.height > visible.maxY { origin.y = rect.minY - size.height - 10 }
        if origin.y < visible.minY { origin.y = rect.maxY - size.height - 10 }
        origin.x = min(max(origin.x, visible.minX + 4), visible.maxX - size.width - 4)
        panel.setFrameOrigin(origin)
    }

    func show() { panel.orderFrontRegardless() }

    func update(elapsed: Double, paused: Bool) {
        timeLabel.stringValue = DurationText.clock(elapsed)
        pauseButton.image = NSImage(systemSymbolName: paused ? "play.fill" : "pause.fill", accessibilityDescription: nil)
        pauseButton.toolTip = L10n.text(paused ? "record.resume" : "record.pause")
    }

    func close() { panel.orderOut(nil) }

    @objc private func pauseClicked() { onPause?() }
    @objc private func stopClicked() { onStop?() }
}

// MARK: - 点击高亮

/// 「点击高亮」：每次鼠标点击在点击位置出一个慢慢变大、淡出的圆圈。浮层会被录进视频。
/// 用几个小的透明窗口轮流用（开录前就建好、放在屏上，才进得了「要录进去」的名单）；铺满整块屏的透明窗口录不进去。
@MainActor
final class ClickHighlighter {
    private var panels: [PassThroughPanel] = []
    private var monitors: [Any] = []
    private var next = 0
    private static let size: CGFloat = 120

    var windowNumbers: [Int] { panels.map(\.windowNumber) }

    func start(in area: CGRect) {
        stop()
        for _ in 0..<3 {
            let frame = NSRect(x: area.midX - Self.size / 2, y: area.midY - Self.size / 2, width: Self.size, height: Self.size)
            let panel = PassThroughPanel(frame: frame, level: .screenSaver)
            panel.contentView = ClickRingView(frame: NSRect(origin: .zero, size: frame.size))
            panel.alphaValue = 0
            panel.orderFrontRegardless()
            panels.append(panel)
        }
        let mask: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown]
        if let global = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] _ in
            MainActor.assumeIsolated { self?.flash(at: NSEvent.mouseLocation) }
        }) { monitors.append(global) }
        if let local = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] event in
            MainActor.assumeIsolated { self?.flash(at: NSEvent.mouseLocation) }
            return event
        }) { monitors.append(local) }
    }

    /// 在某点（AppKit 全局坐标）画一个圆圈。
    func flash(at point: CGPoint) {
        guard !panels.isEmpty else { return }
        let panel = panels[next % panels.count]
        next += 1
        panel.setFrameOrigin(NSPoint(x: point.x - Self.size / 2, y: point.y - Self.size / 2))
        panel.alphaValue = 1
        (panel.contentView as? ClickRingView)?.play { [weak panel] in panel?.alphaValue = 0 }
    }

    func stop() {
        monitors.forEach { NSEvent.removeMonitor($0) }
        monitors = []
        panels.forEach { $0.orderOut(nil) }
        panels = []
    }
}

/// 一个圆圈：用普通的视图绘制，计时器推动变大、淡出（画进窗口本身，录屏才录得到）。
private final class ClickRingView: NSView {
    private var start: TimeInterval?
    private var timer: Timer?
    private var done: (() -> Void)?
    private static let duration = 0.6

    func play(done: @escaping () -> Void) {
        self.done = done
        start = ProcessInfo.processInfo.systemUptime
        needsDisplay = true
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.needsDisplay = true }
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.clear.setFill()
        bounds.fill()
        guard let start else { return }
        let progress = CGFloat((ProcessInfo.processInfo.systemUptime - start) / Self.duration)
        guard progress < 1 else {
            self.start = nil
            timer?.invalidate()
            timer = nil
            done?()
            return
        }
        let radius = 22 * (0.5 + 0.9 * progress)
        let alpha = 1 - progress
        let rect = NSRect(x: bounds.midX - radius, y: bounds.midY - radius, width: radius * 2, height: radius * 2)
        let path = NSBezierPath(ovalIn: rect)
        NSColor.systemYellow.withAlphaComponent(0.35 * alpha).setFill()
        path.fill()
        path.lineWidth = 3
        NSColor.systemYellow.withAlphaComponent(alpha).setStroke()
        path.stroke()
    }
}

// MARK: - 显示按键

/// 「显示按键」：监听键盘（要「输入监控」权限，只看不改），在录制范围底部居中显示刚按的键，停一会儿淡出。浮层会被录进视频。
@MainActor
final class KeystrokeOverlay {
    private var panel: PassThroughPanel?
    private let label = NSTextField(labelWithString: "")
    private var display = KeystrokeDisplay()
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var hideWork: DispatchWorkItem?
    private var area: CGRect = .zero

    var windowNumber: Int? { panel?.windowNumber }

    /// 开始监听。没有「输入监控」权限时返回 false（浮层照样建好，调试入口能直接显示）。
    @discardableResult
    func start(in rect: CGRect) -> Bool {
        stop()
        area = rect
        // 一开始就给一个正常大小（透明），不然 0 大小的窗口不算在屏上，开录时进不了「要录进去」的名单。
        let initial = NSRect(x: rect.midX - 60, y: rect.minY + 16, width: 120, height: 48)
        let panel = PassThroughPanel(frame: initial, level: .screenSaver)
        let content = NSVisualEffectView()
        content.material = .hudWindow
        content.state = .active
        content.appearance = NSAppearance(named: .darkAqua)
        content.wantsLayer = true
        content.layer?.cornerRadius = 12
        label.font = .systemFont(ofSize: 26, weight: .semibold)
        label.textColor = .white
        label.alignment = .center
        content.addSubview(label)
        panel.contentView = content
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        self.panel = panel
        return installTap()
    }

    private func installTap() -> Bool {
        guard InputMonitoringPermission.isGranted else { return false }
        let mask = CGEventMask(1 << CGEventType.keyDown.rawValue)
        let context = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .tailAppendEventTap, options: .listenOnly,
                                          eventsOfInterest: mask, callback: { _, type, event, context in
            if type == .keyDown, let context {
                let overlay = Unmanaged<KeystrokeOverlay>.fromOpaque(context).takeUnretainedValue()
                let code = UInt16(event.getIntegerValueField(.keyboardEventKeycode))
                let flags = event.flags
                DispatchQueue.main.async {
                    MainActor.assumeIsolated { overlay.pressed(keyCode: code, flags: flags) }
                }
            }
            return Unmanaged.passUnretained(event)
        }, userInfo: context) else { return false }
        let source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        self.tap = tap
        self.source = source
        return true
    }

    private func pressed(keyCode: UInt16, flags: CGEventFlags) {
        var modifiers: KeyModifiers = []
        if flags.contains(.maskControl) { modifiers.insert(.control) }
        if flags.contains(.maskAlternate) { modifiers.insert(.option) }
        if flags.contains(.maskShift) { modifiers.insert(.shift) }
        if flags.contains(.maskCommand) { modifiers.insert(.command) }
        show(KeyCombo(keyCode: keyCode, modifiers: modifiers))
    }

    /// 显示一次按键（调试入口也直接调它）。
    func show(_ combo: KeyCombo) {
        guard let panel else { return }
        display.press(combo, at: ProcessInfo.processInfo.systemUptime)
        label.stringValue = display.text
        label.sizeToFit()
        let size = NSSize(width: max(60, label.frame.width + 36), height: label.frame.height + 20)
        let origin = CGPoint(x: area.midX - size.width / 2, y: area.minY + max(16, area.height * 0.06))
        panel.setFrame(NSRect(origin: origin, size: size), display: true)
        label.frame = NSRect(x: 18, y: 10, width: size.width - 36, height: label.frame.height)
        panel.alphaValue = 1
        hideWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.3
                self?.panel?.animator().alphaValue = 0
            }
        }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: work)
    }

    func stop() {
        hideWork?.cancel()
        if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        tap = nil
        source = nil
        panel?.orderOut(nil)
        panel = nil
        display = KeystrokeDisplay()
    }
}
