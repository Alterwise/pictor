import AppKit
import AppUpdater
import PictorCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let permission = ScreenPermission()
    private let settings = AppSettings()
    private let hotkeys = HotkeyCenter()
    private var statusItem: StatusItemController?
    private lazy var coordinator = CaptureCoordinator(settings: settings)
    private lazy var history = HistoryStore(settings: settings)
    private lazy var historyWindow = HistoryWindowController(store: history)
    private lazy var onboarding = OnboardingWindowController(permission: permission)
    private let updates = UpdateController(options: Updates.options, localization: Updates.localization)
    private lazy var settingsWindow = SettingsWindowController(
        settings: settings, permission: permission, updates: updates,
        onRecordingChanged: { [weak self] recording in
            self?.hotkeys.setSuspended(recording, for: .recording)
        })
    private var cleanTimer: Timer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        settings.onLanguageChanged = { [weak self] in
            self?.settingsWindow.languageChanged()
            self?.onboarding.languageChanged()
            self?.historyWindow.languageChanged()
        }
        coordinator.onSaved = { [weak self] _ in
            guard AppInfo.deliveredPhase >= HotkeyAction.history.phase else { return }
            self?.history.refresh()
        }
        DebugAutomation.history = history
        DebugAutomation.hotkeys = hotkeys
        historyWindow.onCopy = { url in
            if let image = HistoryStore.loadImage(url) { ImageOutput.copy(image) }
        }
        historyWindow.onPin = { [weak self] url in
            guard let self, let image = HistoryStore.loadImage(url) else { return }
            let screen = NSScreen.main ?? NSScreen.screens[0]
            let scale = screen.backingScaleFactor
            let size = CGSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)
            let visible = screen.visibleFrame
            coordinator.pins.pin(image, scale: scale, at: CGRect(x: visible.midX - size.width / 2, y: visible.midY - size.height / 2,
                                                                 width: size.width, height: size.height))
        }
        historyWindow.onCompare = { [weak self] first, second in self?.coordinator.compare.open(first, second) }
        historyWindow.onEdit = { [weak self] url in
            guard let self, let image = HistoryStore.loadImage(url) else { return }
            coordinator.reedit(image: image, scale: (NSScreen.main ?? NSScreen.screens[0]).backingScaleFactor, overwrite: url)
        }

        let statusItem = StatusItemController(permission: permission, settings: settings, updates: updates)
        statusItem.onShowOnboarding = { [weak self] in self?.onboarding.show() }
        statusItem.onShowSettings = { [weak self] in self?.settingsWindow.show() }
        statusItem.onShowAbout = { [weak self] in self?.settingsWindow.show(selecting: .about) }
        statusItem.onPerform = { [weak self] action in self?.perform(action) }
        statusItem.recentProvider = { [weak self] in
            guard let self, AppInfo.deliveredPhase >= HotkeyAction.history.phase else { return [] }
            return history.index.names.prefix(5).map { (self.history.url(for: $0), self.history.thumbnail(for: $0, maxPixel: 96)) }
        }
        statusItem.onCopyRecent = { url in
            if let image = HistoryStore.loadImage(url) { ImageOutput.copy(image) }
        }
        statusItem.onStopRecording = { [weak self] in
            guard let self else { return }
            if coordinator.audio.isActive { coordinator.audio.stop() } else { coordinator.recording.stop() }
        }
        statusItem.onTogglePause = { [weak self] in self?.coordinator.recording.togglePause() }
        self.statusItem = statusItem

        // 录屏、录音：菜单栏红点加计时；录屏时才注册 ⌃P。
        coordinator.recording.onIndicator = { [weak self] indicator in self?.statusItem?.setRecording(indicator) }
        coordinator.audio.onIndicator = { [weak self] indicator in self?.statusItem?.setRecording(indicator) }
        coordinator.recording.onStateChanged = { [weak self] in
            // 不在快捷键的回调里直接重新注册，放到下一轮。
            DispatchQueue.main.async { self?.registerHotkeys() }
        }
        coordinator.preview.onSaved = { _ in }

        hotkeys.onAction = { [weak self] action in self?.perform(action) }
        registerHotkeys()
        settings.onShortcutsChanged = { [weak self] in self?.registerHotkeys() }

        // 正在截图、标注、录屏、录音、长截图，或者开着美化、剪辑窗口时，不弹更新提示也不安装。
        // 按着鼠标、开着对话框由 AppUpdater 自己看。
        updates.isBusy = { [weak self] in self?.coordinator.isInUse == true }
        updates.onUpdated = { version in Toast.show(L10n.format("update.done", version), lines: [], seconds: 4) }
        updates.start()
        // 端到端测试里只看更新，不查权限、不读截图文件夹，也不占快捷键。
        guard !UpdateDebug.isActive else { return }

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
        if AppInfo.deliveredPhase >= HotkeyAction.history.phase { history.refresh() }

        if !permission.isGranted {
            onboarding.show()
        }
    }

    /// 只注册已经交付的功能的快捷键；菜单里暂停了就全部注销。⌃P 只在录屏时注册，平时不占别的 App 的键。
    private func registerHotkeys() {
        hotkeys.setSuspended(settings.hotkeysPaused, for: .paused)
        var bindings = settings.shortcuts.activeBindings(upToPhase: AppInfo.deliveredPhase)
        if !coordinator.recording.isRecording { bindings[.pauseRecording] = nil }
        if !UpdateDebug.isActive { hotkeys.register(bindings) }
    }

    private func perform(_ action: HotkeyAction) {
        guard action.isAvailable else { return }
        if action == .history {
            historyWindow.show()
            return
        }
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
