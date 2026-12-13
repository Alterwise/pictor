import AppKit
import PictorCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let permission = ScreenPermission()
    private let settings = AppSettings()
    private let hotkeys = HotkeyCenter()
    private var statusItem: StatusItemController?
    private lazy var coordinator = CaptureCoordinator(settings: settings)
    private lazy var onboarding = OnboardingWindowController(permission: permission)
    private lazy var settingsWindow = SettingsWindowController(
        settings: settings, permission: permission,
        onRecordingChanged: { [weak self] recording in
            self?.hotkeys.setSuspended(recording, for: .recording)
        })
    private var cleanTimer: Timer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        settings.onLanguageChanged = { [weak self] in
            self?.settingsWindow.languageChanged()
            self?.onboarding.languageChanged()
        }

        let statusItem = StatusItemController(permission: permission, settings: settings)
        statusItem.onShowOnboarding = { [weak self] in self?.onboarding.show() }
        statusItem.onShowSettings = { [weak self] in self?.settingsWindow.show() }
        statusItem.onShowAbout = { [weak self] in self?.settingsWindow.show(selecting: .about) }
        statusItem.onPerform = { [weak self] action in self?.perform(action) }
        self.statusItem = statusItem

        hotkeys.onAction = { [weak self] action in self?.perform(action) }
        registerHotkeys()
        settings.onShortcutsChanged = { [weak self] in self?.registerHotkeys() }

        // 没有录屏权限时快捷键用不了，先不占别的 App 的键；授权后自动注册。
        hotkeys.setSuspended(!permission.isGranted, for: .noPermission)
        permission.onChange = { [weak self] granted in
            self?.hotkeys.setSuspended(!granted, for: .noPermission)
        }
        permission.startMonitoring()

        cleanTimer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.autoClean() }
        }
        autoClean()

        if !permission.isGranted {
            onboarding.show()
        }
    }

    /// 只注册已经交付的功能的快捷键；菜单里暂停了就全部注销。
    private func registerHotkeys() {
        hotkeys.setSuspended(settings.hotkeysPaused, for: .paused)
        hotkeys.register(settings.shortcuts.activeBindings(upToPhase: AppInfo.deliveredPhase))
    }

    private func perform(_ action: HotkeyAction) {
        guard action.isAvailable else { return }
        guard permission.isGranted else {
            onboarding.show()
            return
        }
        coordinator.perform(action)
    }

    /// 打开了自动清理时，每小时看一次，把超过保留天数的文件移到废纸篓。
    private func autoClean() {
        guard settings.autoCleanEnabled else { return }
        Cleaner.trash(Cleaner.files(in: settings.saveFolder, olderThan: settings.autoCleanDays))
    }

    /// 自测用的入口：pictor://debug/<命令>。只有在本机设置里打开 debug.automation 时才认，平时不响应。
    /// - pictor://debug/perform?action=<功能名>：等同按下那个功能的快捷键
    func application(_ application: NSApplication, open urls: [URL]) {
        guard settings.automationEnabled else { return }
        for url in urls where url.scheme == "pictor" && url.host == "debug" {
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            func value(_ name: String) -> String? { items.first(where: { $0.name == name })?.value }
            switch url.path {
            case "/perform":
                if let name = value("action"), let action = HotkeyAction(rawValue: name) { perform(action) }
            default:
                DebugAutomation.handle(path: url.path, value: value, coordinator: coordinator, settings: settings)
            }
        }
    }
}
