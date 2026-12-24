import AppKit
import AppUpdater
import SwiftUI

/// 设置窗口：顶上工具栏一页一个图标，窗口标题是当前页的名字，跟系统自带 App 的设置窗口一样。
@MainActor
final class SettingsWindowController {
    private let context: SettingsContext
    private var window: NSWindow?

    init(settings: AppSettings, permission: ScreenPermission,
         updates: UpdateController, onRecordingChanged: @escaping (Bool) -> Void) {
        context = SettingsContext(settings: settings, permission: permission,
                                  updates: updates, onRecordingChanged: onRecordingChanged)
    }

    /// 打开设置窗口；tab 不为空时切到那一页（比如菜单里的「关于 Tessera」打开关于页）。
    func show(selecting tab: SettingsTab? = nil) {
        if window == nil {
            let window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            Self.configure(window, context: context, selected: tab ?? .general)
            window.center()
            self.window = window
        } else if let tab, let tabs = window?.contentViewController as? SettingsTabViewController,
                  let index = SettingsTab.allCases.firstIndex(of: tab) {
            tabs.selectedTabViewItemIndex = index
        }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }

    /// 界面语言换了以后重建各页（工具栏上的名字、窗口标题一起换），停在原来那页。
    func languageChanged() {
        guard let window, let tabs = window.contentViewController as? SettingsTabViewController else { return }
        let topLeft = CGPoint(x: window.frame.minX, y: window.frame.maxY)
        Self.configure(window, context: context, selected: tabs.selectedTab)
        window.setFrameTopLeftPoint(topLeft)
    }

    /// 把设置界面装进窗口。截图时也用它，传进来的是不显示出来的窗口。
    static func configure(_ window: NSWindow, context: SettingsContext, selected: SettingsTab) {
        window.toolbarStyle = .preference
        let tabs = SettingsTabViewController(context: context, selected: selected)
        window.contentViewController = tabs
        window.title = selected.title
        window.setContentSize(selected.contentSize)
    }
}

/// 工具栏样式的分页：每页是一个 SwiftUI 界面，切页时窗口高度跟着动画变化。
final class SettingsTabViewController: NSTabViewController {
    init(context: SettingsContext, selected: SettingsTab) {
        super.init(nibName: nil, bundle: nil)
        tabStyle = .toolbar
        for tab in SettingsTab.allCases {
            let hosting = NSHostingController(rootView: SettingsPane(tab: tab, context: context))
            hosting.sizingOptions = []
            hosting.title = tab.title
            let item = NSTabViewItem(viewController: hosting)
            item.label = tab.title
            item.image = NSImage(systemSymbolName: tab.symbol, accessibilityDescription: tab.title)
            item.identifier = tab.rawValue
            addTabViewItem(item)
        }
        selectedTabViewItemIndex = SettingsTab.allCases.firstIndex(of: selected) ?? 0
    }

    required init?(coder: NSCoder) { nil }

    var selectedTab: SettingsTab {
        SettingsTab.allCases.indices.contains(selectedTabViewItemIndex) ? SettingsTab.allCases[selectedTabViewItemIndex] : .general
    }

    override func tabView(_ tabView: NSTabView, didSelect tabViewItem: NSTabViewItem?) {
        super.tabView(tabView, didSelect: tabViewItem)
        guard let window = view.window, let contentView = window.contentView else { return }
        window.title = selectedTab.title
        // 保持窗口顶边不动，按新页面的大小往下伸或往上收。
        let target = selectedTab.contentSize
        var frame = window.frame
        let dh = target.height - contentView.frame.height
        frame.origin.y -= dh
        frame.size.height += dh
        frame.size.width += target.width - contentView.frame.width
        window.setFrame(frame, display: true, animate: window.isVisible)
    }
}
