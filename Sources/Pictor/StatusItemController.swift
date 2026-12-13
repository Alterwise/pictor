import AppKit
import PictorCore

/// 菜单栏图标和菜单：功能按分组列出，旁边显示快捷键；还没做好的功能灰显并标「第 N 期」。
@MainActor
final class StatusItemController: NSObject, NSMenuDelegate {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let permission: ScreenPermission
    private let settings: AppSettings
    private let menu = NSMenu()

    var onShowOnboarding: (() -> Void)?
    var onShowSettings: (() -> Void)?
    var onShowAbout: (() -> Void)?
    var onPerform: ((HotkeyAction) -> Void)?
    /// 最近的截图（文件、小缩略图），菜单里列出来，点一下复制。
    var recentProvider: (() -> [(URL, NSImage?)])?
    var onCopyRecent: ((URL) -> Void)?

    init(permission: ScreenPermission, settings: AppSettings) {
        self.permission = permission
        self.settings = settings
        super.init()
        statusItem.button?.image = StatusIcon.make()
        statusItem.button?.toolTip = "Pictor"
        menu.delegate = self
        menu.autoenablesItems = false
        statusItem.menu = menu
        rebuildMenu()
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        rebuildMenu()
    }

    private func rebuildMenu() {
        menu.removeAllItems()
        if !permission.isGranted {
            let warning = NSMenuItem(title: L10n.text("menu.needsPermission"), action: #selector(showOnboarding), keyEquivalent: "")
            warning.target = self
            warning.image = symbol("exclamationmark.triangle.fill")
            menu.addItem(warning)
            menu.addItem(.separator())
        }

        for (index, group) in MenuGroup.allCases.enumerated() {
            if index > 0 { menu.addItem(.separator()) }
            menu.addItem(NSMenuItem.sectionHeader(title: group.title))
            for action in group.actions { addItem(action) }
        }

        let recent = recentProvider?() ?? []
        if !recent.isEmpty {
            menu.addItem(.separator())
            menu.addItem(NSMenuItem.sectionHeader(title: L10n.text("group.recent")))
            for (url, thumbnail) in recent {
                let title = url.deletingPathExtension().lastPathComponent.replacingOccurrences(of: "Pictor ", with: "")
                let item = NSMenuItem(title: title, action: #selector(copyRecent(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = url
                item.toolTip = L10n.text("menu.copyRecent")
                if let thumbnail {
                    let size = NSSize(width: 40, height: 40 * thumbnail.size.height / max(thumbnail.size.width, 1))
                    let resized = NSImage(size: NSSize(width: 40, height: min(size.height, 28)), flipped: false) { rect in
                        thumbnail.draw(in: rect)
                        return true
                    }
                    item.image = resized
                }
                menu.addItem(item)
            }
        }

        menu.addItem(.separator())
        let pause = NSMenuItem(title: L10n.text("menu.pauseHotkeys"), action: #selector(togglePause), keyEquivalent: "")
        pause.target = self
        pause.state = settings.hotkeysPaused ? .on : .off
        pause.image = symbol("keyboard.badge.ellipsis")
        pause.toolTip = L10n.text("menu.pauseHotkeysHint")
        menu.addItem(pause)
        let settingsItem = NSMenuItem(title: L10n.text("menu.settings"), action: #selector(showSettings), keyEquivalent: ",")
        settingsItem.target = self
        settingsItem.image = symbol("gearshape")
        menu.addItem(settingsItem)
        let about = NSMenuItem(title: L10n.text("menu.about"), action: #selector(showAbout), keyEquivalent: "")
        about.target = self
        about.image = symbol("info.circle")
        menu.addItem(about)
        menu.addItem(.separator())
        let quit = NSMenuItem(title: L10n.text("menu.quit"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        quit.image = symbol("power")
        menu.addItem(quit)
    }

    private func addItem(_ action: HotkeyAction) {
        let item = NSMenuItem(title: action.title, action: #selector(performAction(_:)), keyEquivalent: "")
        item.target = self
        item.representedObject = action.rawValue
        item.image = symbol(action.symbol)
        if action.isAvailable {
            item.isEnabled = permission.isGranted
            if let combo = settings.shortcuts[action], let equivalent = KeyEquivalents.menuEquivalent(for: combo) {
                item.keyEquivalent = equivalent.key
                item.keyEquivalentModifierMask = equivalent.modifiers
            }
        } else {
            item.isEnabled = false
            item.badge = NSMenuItemBadge(string: L10n.format("menu.phase", action.phase))
        }
        menu.addItem(item)
    }

    private func symbol(_ name: String) -> NSImage? {
        NSImage(systemSymbolName: name, accessibilityDescription: nil)
    }

    @objc private func performAction(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let action = HotkeyAction(rawValue: raw) else { return }
        onPerform?(action)
    }

    @objc private func togglePause() { settings.hotkeysPaused.toggle() }
    @objc private func copyRecent(_ sender: NSMenuItem) {
        if let url = sender.representedObject as? URL { onCopyRecent?(url) }
    }
    @objc private func showOnboarding() { onShowOnboarding?() }
    @objc private func showSettings() { onShowSettings?() }
    @objc private func showAbout() { onShowAbout?() }
}
