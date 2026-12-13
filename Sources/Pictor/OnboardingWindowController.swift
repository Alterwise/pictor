import AppKit
import SwiftUI

/// 承载欢迎页的窗口。
@MainActor
final class OnboardingWindowController {
    private let permission: ScreenPermission
    private var window: NSWindow?

    init(permission: ScreenPermission) {
        self.permission = permission
    }

    func show() {
        if window == nil {
            let host = NSHostingView(rootView: OnboardingContainer(permission: permission, onDone: { [weak self] in
                self?.window?.close()
            }))
            let window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable, .fullSizeContentView],
                                  backing: .buffered, defer: false)
            window.title = L10n.text("onboarding.windowTitle")
            // 跟系统的欢迎页一样：不显示标题栏，内容铺满，按住背景也能拖动窗口。
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.isMovableByWindowBackground = true
            window.contentView = host
            window.isReleasedWhenClosed = false
            window.setContentSize(host.fittingSize)
            window.center()
            self.window = window
        }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }

    /// 界面语言换了以后重建内容。
    func languageChanged() {
        guard let window else { return }
        let visible = window.isVisible
        window.close()
        self.window = nil
        if visible { show() }
    }
}

/// 让欢迎页跟着权限状态自动刷新。
private struct OnboardingContainer: View {
    let permission: ScreenPermission
    let onDone: () -> Void

    var body: some View {
        OnboardingView(
            isGranted: permission.isGranted,
            onOpenSettings: {
                permission.request()
                permission.openSystemSettings()
            },
            onRelaunch: { ScreenPermission.relaunch() },
            onDone: onDone
        )
    }
}
