import AppKit

/// 延时截图的倒数：鼠标所在屏中间显示大号数字，倒数完调 completion。再按一次延时截图的键可以取消。
@MainActor
final class CountdownHUD {
    private var panel: NSPanel?
    private var timer: Timer?
    private var remaining = 0
    private var label: NSTextField?
    var isRunning: Bool { timer != nil }

    func start(seconds: Int, completion: @escaping () -> Void) {
        cancel()
        remaining = max(1, seconds)
        let screen = NSScreen.screens.first(where: { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) }) ?? NSScreen.main!
        let size = NSSize(width: 140, height: 140)
        let panel = NSPanel(contentRect: NSRect(x: screen.frame.midX - size.width / 2, y: screen.frame.midY - size.height / 2,
                                                width: size.width, height: size.height),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.level = .statusBar
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let content = NSVisualEffectView(frame: NSRect(origin: .zero, size: size))
        content.material = .hudWindow
        content.state = .active
        content.wantsLayer = true
        content.layer?.cornerRadius = 28
        let label = NSTextField(labelWithString: "\(remaining)")
        label.font = .monospacedDigitSystemFont(ofSize: 72, weight: .semibold)
        label.textColor = .labelColor
        label.alignment = .center
        label.frame = NSRect(x: 0, y: (size.height - 90) / 2, width: size.width, height: 90)
        content.addSubview(label)
        panel.contentView = content
        panel.orderFrontRegardless()
        self.panel = panel
        self.label = label
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.remaining -= 1
                if self.remaining <= 0 {
                    self.cancel()
                    // 等倒数框消失再定格，免得截进去。
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: completion)
                } else {
                    self.label?.stringValue = "\(self.remaining)"
                }
            }
        }
    }

    func cancel() {
        timer?.invalidate()
        timer = nil
        panel?.orderOut(nil)
        panel = nil
    }
}
