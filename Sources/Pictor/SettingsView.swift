import AppKit
import AppUpdater
import SwiftUI
import PictorCore

/// 设置窗口的各页。窗口顶上的工具栏里一页一个图标，跟系统自带 App 的设置窗口一样。
enum SettingsTab: String, CaseIterable {
    case general, shortcuts, capture, record, output, recognition, permissions, about

    var title: String { L10n.text("settings.tab.\(rawValue)") }

    var symbol: String {
        switch self {
        case .general: return "gearshape"
        case .shortcuts: return "keyboard"
        case .capture: return "viewfinder"
        case .record: return "record.circle"
        case .output: return "square.and.arrow.down"
        case .recognition: return "text.viewfinder"
        case .permissions: return "hand.raised"
        case .about: return "info.circle"
        }
    }

    /// 这一页的内容大小（不含工具栏）。切换页面时窗口跟着变高变矮。
    var contentSize: NSSize {
        switch self {
        case .general: return NSSize(width: 640, height: 520)
        case .shortcuts: return NSSize(width: 640, height: 640)
        case .capture: return NSSize(width: 640, height: 600)
        case .record: return NSSize(width: 640, height: 330)
        case .output: return NSSize(width: 640, height: 480)
        case .recognition: return NSSize(width: 640, height: 560)
        case .permissions: return NSSize(width: 640, height: 400)
        case .about: return NSSize(width: 640, height: L10n.isChinese ? 600 : 470)
        }
    }
}

/// 各页共用的东西。
struct SettingsContext {
    let settings: AppSettings
    let permission: ScreenPermission
    let updates: UpdateController
    let onRecordingChanged: (Bool) -> Void
}

/// 一页设置的内容。
struct SettingsPane: View {
    let tab: SettingsTab
    let context: SettingsContext

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder private var content: some View {
        let settings = context.settings
        switch tab {
        case .general: GeneralSettings(settings: settings, updates: context.updates)
        case .shortcuts: ShortcutSettings(settings: settings, onRecordingChanged: context.onRecordingChanged)
        case .capture: CaptureSettings(settings: settings)
        case .record: RecordSettings(settings: settings)
        case .output: OutputSettings(settings: settings)
        case .recognition: RecognitionSettings(settings: settings)
        case .permissions: PermissionSettings(permission: context.permission)
        case .about: AboutSettings()
        }
    }
}

// MARK: - 通用

private struct GeneralSettings: View {
    @Bindable var settings: AppSettings
    @Bindable var updates: UpdateController
    @State private var launchAtLogin = LoginItem.isEnabled
    @State private var loginError: String?

    var body: some View {
        Form {
            Section {
                Picker(selection: $settings.language) {
                    Text(L10n.text("settings.general.languageSystem")).tag(AppLanguage.system)
                    Text("中文").tag(AppLanguage.chinese)
                    Text("English").tag(AppLanguage.english)
                } label: {
                    SettingLabel(title: L10n.text("settings.general.language"), detail: L10n.text("settings.general.languageHint"))
                }
                Toggle(isOn: $launchAtLogin) {
                    SettingLabel(title: L10n.text("settings.general.launchAtLogin"),
                                 detail: loginError ?? L10n.text("settings.general.launchAtLoginHint"))
                }
                .onChange(of: launchAtLogin) { _, newValue in
                    do {
                        try LoginItem.setEnabled(newValue)
                        loginError = nil
                    } catch {
                        loginError = error.localizedDescription
                        launchAtLogin = LoginItem.isEnabled
                    }
                }
            }
            Section(L10n.text("settings.general.afterCapture")) {
                Toggle(isOn: $settings.thumbnailEnabled) {
                    SettingLabel(title: L10n.text("settings.general.thumbnail"), detail: L10n.text("settings.general.thumbnailHint"))
                }
                LabeledContent {
                    ValueSlider(value: $settings.thumbnailSeconds, range: 2...15) { L10n.format("settings.seconds", Int($0)) }
                } label: {
                    SettingLabel(title: L10n.text("settings.general.thumbnailSeconds"))
                }
                .disabled(!settings.thumbnailEnabled)
                Toggle(isOn: $settings.shutterSound) {
                    SettingLabel(title: L10n.text("settings.general.shutter"), detail: L10n.text("settings.general.shutterHint"))
                }
            }
            Section {
                Toggle(isOn: $updates.checksAutomatically) {
                    SettingLabel(title: L10n.text("settings.general.updates"), detail: L10n.text("settings.general.updatesHint"))
                }
                LabeledContent(L10n.format("settings.about.version", AppInfo.version)) {
                    Button(L10n.text("settings.general.checkNow")) { updates.checkNow() }
                }
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - 快捷键

private struct ShortcutSettings: View {
    @Bindable var settings: AppSettings
    let onRecordingChanged: (Bool) -> Void
    @State private var message: String?

    var body: some View {
        Form {
            ForEach(MenuGroup.allCases, id: \.self) { group in
                Section(group.title) {
                    ForEach(group.actions, id: \.self) { action in
                        row(action)
                    }
                }
            }
            Section {
                HStack {
                    Text(message ?? L10n.text("settings.shortcuts.hint"))
                        .font(.subheadline)
                        .foregroundStyle(message == nil ? Color.secondary : Color.red)
                    Spacer()
                    Button(L10n.text("settings.shortcuts.reset")) {
                        settings.resetShortcuts()
                        message = nil
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    @ViewBuilder private func row(_ action: HotkeyAction) -> some View {
        LabeledContent {
            if action.isAvailable {
                ShortcutRecorder(combo: settings.shortcuts[action], onRecordingChanged: onRecordingChanged,
                                 onRecord: { combo in assign(combo, to: action) },
                                 onClear: {
                                     var map = settings.shortcuts
                                     map.clear(action)
                                     settings.shortcuts = map
                                 })
            } else {
                HStack(spacing: 8) {
                    Text(settings.shortcuts[action].map(KeyComboFormatter.string(for:)) ?? "—")
                        .foregroundStyle(.tertiary)
                    Text(L10n.format("menu.phase", action.phase))
                        .font(.caption)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(.quaternary))
                        .foregroundStyle(.secondary)
                }
            }
        } label: {
            Label {
                Text(action.title)
            } icon: {
                Image(systemName: action.symbol).foregroundStyle(.secondary)
            }
        }
    }

    private func assign(_ combo: KeyCombo, to action: HotkeyAction) {
        var map = settings.shortcuts
        switch map.assign(combo, to: action) {
        case .assigned:
            settings.shortcuts = map
            message = nil
        case let .conflict(owner):
            message = L10n.format("settings.shortcuts.conflict", KeyComboFormatter.string(for: combo), owner.title)
        case let .reserved(reason):
            let key: String
            switch reason {
            case .inputSource: key = "settings.shortcuts.reservedInput"
            case .spotlight: key = "settings.shortcuts.reservedSpotlight"
            case .systemScreenshot: key = "settings.shortcuts.reservedScreenshot"
            case .appEditing: key = "settings.shortcuts.reservedApp"
            }
            message = L10n.format(key, KeyComboFormatter.string(for: combo))
        }
    }
}

// MARK: - 截图

private struct CaptureSettings: View {
    @Bindable var settings: AppSettings
    @State private var selection: Int?
    @State private var newWidth = ""
    @State private var newHeight = ""

    var body: some View {
        Form {
            Section {
                Toggle(isOn: $settings.windowShadow) {
                    SettingLabel(title: L10n.text("settings.capture.shadow"), detail: L10n.text("settings.capture.shadowHint"))
                }
                Picker(selection: $settings.cornerStyle) {
                    Text(L10n.text("settings.capture.corners.original")).tag(CornerStyle.original)
                    Text(L10n.text("settings.capture.corners.square")).tag(CornerStyle.square)
                    Text(L10n.text("settings.capture.corners.rounded")).tag(CornerStyle.rounded)
                } label: {
                    SettingLabel(title: L10n.text("settings.capture.corners"), detail: L10n.text("settings.capture.cornersHint"))
                }
                Toggle(isOn: $settings.magnifier) {
                    SettingLabel(title: L10n.text("settings.capture.magnifier"), detail: L10n.text("settings.capture.magnifierHint"))
                }
                Toggle(isOn: $settings.measureInExport) {
                    SettingLabel(title: L10n.text("settings.capture.measure"), detail: L10n.text("settings.capture.measureHint"))
                }
                LabeledContent {
                    ValueSlider(value: $settings.delaySeconds, range: 1...10) { L10n.format("settings.seconds", Int($0)) }
                } label: {
                    SettingLabel(title: L10n.text("settings.capture.delay"), detail: L10n.text("settings.capture.delayHint"))
                }
                Picker(selection: $settings.colorFormat) {
                    Text("HEX").tag(ColorFormat.hex)
                    Text("RGB").tag(ColorFormat.rgb)
                    Text("HSL").tag(ColorFormat.hsl)
                } label: {
                    SettingLabel(title: L10n.text("settings.capture.colorFormat"), detail: L10n.text("settings.capture.colorFormatHint"))
                }
            }
            Section {
                ListBox(canRemove: selection != nil, onRemove: removeSelected, addControl: {
                    ListAddButton(action: addSize)
                }) {
                    List(selection: $selection) {
                        ForEach(Array(settings.presetSizes.enumerated()), id: \.offset) { index, size in
                            HStack {
                                Text("\(Int(size.width)) × \(Int(size.height))").monospacedDigit()
                                Spacer()
                                Text(index < 9 ? "\(index + 1)" : "").foregroundStyle(.tertiary)
                            }
                            .tag(index)
                        }
                        .onMove { from, to in settings.presetSizes.move(fromOffsets: from, toOffset: to) }
                    }
                    .listStyle(.inset)
                    .frame(height: 130)
                }
                HStack {
                    TextField(L10n.text("settings.capture.width"), text: $newWidth).frame(width: 80)
                    Text("×")
                    TextField(L10n.text("settings.capture.height"), text: $newHeight).frame(width: 80)
                    Text(L10n.text("settings.capture.pixels")).foregroundStyle(.secondary)
                    Spacer()
                }
            } header: {
                SettingLabel(title: L10n.text("settings.capture.presets"), detail: L10n.text("settings.capture.presetsHint"))
            }
        }
        .formStyle(.grouped)
    }

    private func addSize() {
        guard let w = Int(newWidth), let h = Int(newHeight), (16...20000).contains(w), (16...20000).contains(h) else {
            NSSound.beep()
            return
        }
        settings.presetSizes.append(CGSize(width: w, height: h))
        newWidth = ""
        newHeight = ""
    }

    private func removeSelected() {
        guard let selection, settings.presetSizes.indices.contains(selection) else { return }
        settings.presetSizes.remove(at: selection)
        self.selection = nil
    }
}

// MARK: - 保存

private struct OutputSettings: View {
    @Bindable var settings: AppSettings
    @State private var cleanDays = 30
    @State private var cleanMessage: String?

    var body: some View {
        Form {
            Section {
                LabeledContent {
                    HStack {
                        Text(settings.saveFolder.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .foregroundStyle(.secondary)
                        Button(L10n.text("settings.output.choose"), action: chooseFolder)
                        Button {
                            try? FileManager.default.createDirectory(at: settings.saveFolder, withIntermediateDirectories: true)
                            NSWorkspace.shared.open(settings.saveFolder)
                        } label: {
                            Image(systemName: "arrow.up.forward.app")
                        }
                        .help(L10n.text("settings.output.open"))
                    }
                } label: {
                    SettingLabel(title: L10n.text("settings.output.folder"), detail: L10n.text("settings.output.folderHint"))
                }
                Picker(selection: $settings.format) {
                    Text("PNG").tag(ImageFormat.png)
                    Text("JPG").tag(ImageFormat.jpg)
                    Text("HEIC").tag(ImageFormat.heic)
                } label: {
                    SettingLabel(title: L10n.text("settings.output.format"), detail: L10n.text("settings.output.formatHint"))
                }
                LabeledContent {
                    ValueSlider(value: $settings.jpegQuality, range: 0.5...1, step: 0.05) { "\(Int(($0 * 100).rounded()))%" }
                } label: {
                    SettingLabel(title: L10n.text("settings.output.quality"))
                }
                .disabled(settings.format == .png)
            }
            Section(L10n.text("settings.output.cleanSection")) {
                LabeledContent {
                    HStack {
                        Picker("", selection: $cleanDays) {
                            ForEach([7, 30, 90, 365], id: \.self) { Text(L10n.format("settings.output.days", $0)).tag($0) }
                        }
                        .labelsHidden()
                        .frame(width: 110)
                        Button(L10n.text("settings.output.cleanNow"), action: cleanNow)
                    }
                } label: {
                    SettingLabel(title: L10n.text("settings.output.clean"), detail: cleanMessage ?? L10n.text("settings.output.cleanHint"))
                }
                Toggle(isOn: $settings.autoCleanEnabled) {
                    SettingLabel(title: L10n.text("settings.output.autoClean"), detail: L10n.text("settings.output.autoCleanHint"))
                }
                Picker(selection: $settings.autoCleanDays) {
                    ForEach([7, 30, 90], id: \.self) { Text(L10n.format("settings.output.days", $0)).tag($0) }
                } label: {
                    SettingLabel(title: L10n.text("settings.output.keep"))
                }
                .disabled(!settings.autoCleanEnabled)
            }
        }
        .formStyle(.grouped)
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = settings.saveFolder
        guard panel.runModal() == .OK, let url = panel.url else { return }
        settings.saveFolder = url
    }

    private func cleanNow() {
        let files = Cleaner.files(in: settings.saveFolder, olderThan: cleanDays)
        guard !files.isEmpty else {
            cleanMessage = L10n.text("settings.output.cleanNone")
            return
        }
        let alert = NSAlert()
        alert.messageText = L10n.format("settings.output.cleanConfirm", files.count, cleanDays)
        alert.informativeText = L10n.text("settings.output.cleanConfirmDetail")
        alert.addButton(withTitle: L10n.text("settings.output.cleanMove"))
        alert.addButton(withTitle: L10n.text("common.cancel"))
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let moved = Cleaner.trash(files)
        cleanMessage = L10n.format("settings.output.cleanDone", moved)
    }
}

/// 把「图片/Pictor」里早于 N 天的文件移到废纸篓（能找回）。
enum Cleaner {
    static func files(in folder: URL, olderThan days: Int, now: Date = Date()) -> [URL] {
        let keys: [URLResourceKey] = [.contentModificationDateKey, .isRegularFileKey]
        guard let enumerator = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: keys,
                                                              options: [.skipsHiddenFiles]) else { return [] }
        let stored: [StoredFile] = enumerator.compactMap { $0 as? URL }.compactMap { url in
            guard let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true,
                  let date = values.contentModificationDate else { return nil }
            return StoredFile(path: url.path, modified: date)
        }
        return Retention.expired(stored, keepingDays: days, now: now).map { URL(fileURLWithPath: $0.path) }
    }

    @discardableResult
    static func trash(_ files: [URL]) -> Int {
        files.reduce(0) { count, url in
            (try? FileManager.default.trashItem(at: url, resultingItemURL: nil)) != nil ? count + 1 : count
        }
    }
}

// MARK: - 识别

private struct RecognitionSettings: View {
    @Bindable var settings: AppSettings

    var body: some View {
        Form {
            Section {
                Picker(selection: Binding(get: { TranslationDirection.isSupportedTarget(settings.translationTarget) ? settings.translationTarget! : "auto" },
                                          set: { settings.translationTarget = $0 == "auto" ? nil : $0 })) {
                    Text(L10n.text("settings.recognition.targetAuto")).tag("auto")
                    Text("中文").tag("zh-Hans")
                    Text("English").tag("en")
                } label: {
                    SettingLabel(title: L10n.text("settings.recognition.target"), detail: L10n.text("settings.recognition.targetHint"))
                }
            } footer: {
                SettingFooter(text: L10n.text("settings.recognition.footer"))
            }
            Section {
                ForEach(SensitiveKind.allCases, id: \.self) { kind in
                    Toggle(isOn: Binding(get: { settings.redactKinds.contains(kind) },
                                         set: { on in
                                             if on { settings.redactKinds.insert(kind) } else { settings.redactKinds.remove(kind) }
                                         })) {
                        SettingLabel(title: L10n.text("redact.kind.\(kind.rawValue)"),
                                     detail: L10n.text("redact.kind.\(kind.rawValue).hint"))
                    }
                }
            } header: {
                SettingLabel(title: L10n.text("settings.recognition.redact"), detail: L10n.text("settings.recognition.redactHint"))
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - 录制

private struct RecordSettings: View {
    @Bindable var settings: AppSettings
    private let microphones = MicrophonePermission.devices()

    var body: some View {
        Form {
            Section {
                Picker(selection: $settings.recordFPS) {
                    Text("30").tag(30)
                    Text("60").tag(60)
                } label: {
                    SettingLabel(title: L10n.text("settings.record.fps"), detail: L10n.text("settings.record.fpsHint"))
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 360)
                LabeledContent {
                    Stepper(value: $settings.recordCountdown, in: 0...10) {
                        Text(settings.recordCountdown == 0 ? L10n.text("settings.record.noCountdown")
                                                           : L10n.format("settings.seconds", settings.recordCountdown))
                            .monospacedDigit()
                    }
                } label: {
                    SettingLabel(title: L10n.text("settings.record.countdown"), detail: L10n.text("settings.record.countdownHint"))
                }
                Picker(selection: Binding(get: { settings.microphoneID ?? "" }, set: { settings.microphoneID = $0.isEmpty ? nil : $0 })) {
                    Text(L10n.text("settings.record.systemMicrophone")).tag("")
                    ForEach(microphones, id: \.id) { device in
                        Text(device.name).tag(device.id)
                    }
                } label: {
                    SettingLabel(title: L10n.text("settings.record.microphone"), detail: L10n.text("settings.record.microphoneHint"))
                }
            } footer: {
                SettingFooter(text: L10n.text("settings.record.footer"))
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - 权限

private struct PermissionSettings: View {
    let permission: ScreenPermission
    @State private var microphone = MicrophonePermission.isGranted
    @State private var inputMonitoring = InputMonitoringPermission.isGranted
    @State private var deviceControl = AccessibilityPermission.isGranted

    var body: some View {
        Form {
            Section {
                row(title: L10n.text("permission.screen"), detail: L10n.text("permission.screenHint"), granted: permission.isGranted) {
                    permission.request()
                    permission.openSystemSettings()
                }
                row(title: L10n.text("permission.microphone"), detail: L10n.text("permission.microphoneHint"), granted: microphone) {
                    Task { @MainActor in
                        if await MicrophonePermission.request() { microphone = true } else { MicrophonePermission.openSettings() }
                    }
                }
                row(title: L10n.text("permission.inputMonitoring"), detail: L10n.text("permission.inputMonitoringHint"),
                    granted: inputMonitoring) {
                    InputMonitoringPermission.request()
                    InputMonitoringPermission.openSettings()
                }
                row(title: AccessibilityPermission.settingName, detail: L10n.text("permission.deviceControlHint"),
                    granted: deviceControl) {
                    AccessibilityPermission.request()
                    AccessibilityPermission.openSettings()
                }
            } footer: {
                SettingFooter(text: L10n.text("permission.footer"))
            }
        }
        .formStyle(.grouped)
        .onReceive(Timer.publish(every: 1, on: .main, in: .common).autoconnect()) { _ in
            microphone = MicrophonePermission.isGranted
            inputMonitoring = InputMonitoringPermission.isGranted
            deviceControl = AccessibilityPermission.isGranted
        }
    }

    private func row(title: String, detail: String, granted: Bool, open: @escaping () -> Void) -> some View {
        LabeledContent {
            if granted {
                StatusBadge(text: L10n.text("permission.granted"), color: .green)
            } else {
                Button(L10n.text("permission.open"), action: open)
            }
        } label: {
            SettingLabel(title: title, detail: detail)
        }
    }
}

// MARK: - 关于

/// 关于：图标、版本，作者的联系方式（中文界面是微信二维码，英文界面是 X 主页），许可证。
private struct AboutSettings: View {
    var body: some View {
        Form {
            Section {
                VStack(spacing: 6) {
                    Image(nsImage: NSApp.applicationIconImage ?? NSImage())
                        .resizable()
                        .frame(width: 88, height: 88)
                    Text("Pictor")
                        .font(.title2.weight(.semibold))
                    Text(L10n.format("settings.about.version", AppInfo.version))
                        .foregroundStyle(.secondary)
                    Text(L10n.text("onboarding.subtitle"))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.top, 2)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
            }

            // 中文界面给微信，英文界面给 X（跟随系统时按实际显示的语言）。
            Section(L10n.text("settings.about.contact")) {
                if L10n.isChinese {
                    LabeledContent(L10n.text("settings.about.wechat")) {
                        VStack(spacing: 6) {
                            WeChatQRCode()
                            Text(L10n.text("settings.about.wechatHint"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 4)
                    }
                } else {
                    LabeledContent(L10n.text("settings.about.x")) {
                        Link(AuthorContact.xHandle, destination: AuthorContact.xURL)
                    }
                }
            }

            Section {
                LabeledContent(L10n.text("settings.about.license"), value: "MIT")
            } footer: {
                SettingFooter(text: AppInfo.copyright)
            }
        }
        .formStyle(.grouped)
    }
}

/// 作者的联系方式。
enum AuthorContact {
    static let xHandle = "@neo_yanxiao"
    static let xURL = URL(string: "https://x.com/neo_yanxiao")!
}

/// 微信二维码：图片打包在 App 里（Resources/wechat-qr.png），白底圆角，深色模式下也扫得出来。
private struct WeChatQRCode: View {
    var body: some View {
        if let url = Bundle.main.url(forResource: "wechat-qr", withExtension: "png"), let image = NSImage(contentsOf: url) {
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(width: 132, height: 132)
                .padding(6)
                .background(RoundedRectangle(cornerRadius: 8).fill(.white))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color(nsColor: .separatorColor)))
        } else {
            Image(systemName: "qrcode")
                .font(.system(size: 40, weight: .light))
                .foregroundStyle(.secondary)
                .frame(width: 144, height: 144)
        }
    }
}

enum AppInfo {
    /// 当前版本做到了第几期。没做到的功能不注册快捷键，菜单里灰显。
    static let deliveredPhase = 4

    static var version: String {
        let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
        return "\(short) (\(build))"
    }

    static var copyright: String {
        Bundle.main.object(forInfoDictionaryKey: "NSHumanReadableCopyright") as? String ?? "© Alterwise"
    }
}
