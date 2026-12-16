import AppKit
import Foundation
import Observation
import PictorCore

/// 保存的图片格式。
enum ImageFormat: String, CaseIterable {
    case png, jpg, heic

    var fileExtension: String { rawValue }
}

/// 用户设置，存在 App 自己的 UserDefaults 里。
@MainActor
@Observable
final class AppSettings {
    private enum Key {
        static let language = "app.language"
        static let shutterSound = "capture.shutterSound"
        static let magnifier = "capture.magnifier"
        static let windowShadow = "capture.windowShadow"
        static let cornerStyle = "capture.cornerStyle"
        static let presetSizes = "capture.presetSizes"
        static let lastRegion = "capture.lastRegion"
        static let thumbnail = "output.thumbnail"
        static let thumbnailSeconds = "output.thumbnailSeconds"
        static let saveFolder = "output.folder"
        static let format = "output.format"
        static let jpegQuality = "output.jpegQuality"
        static let autoClean = "output.autoClean"
        static let autoCleanDays = "output.autoCleanDays"
        static let measureInExport = "annotate.measureInExport"
        static let toolStyles = "annotate.toolStyles"
        static let automation = "debug.automation"
        static let hotkeysPaused = "hotkeys.paused"
        static let colorFormat = "picker.colorFormat"
        static let delaySeconds = "capture.delaySeconds"
        static let redactKinds = "redact.kinds"
        static let translationTarget = "translate.target"
        static let recordFPS = "record.fps"
        static let recordCountdown = "record.countdown"
        static let microphoneID = "record.microphoneID"
        static let recordFormat = "record.format"
        static let clickHighlight = "record.clickHighlight"
        static let showKeys = "record.showKeys"
        static let recordingsFolder = "record.folderName"
        static let audioFolder = "audio.folderName"
        static let beautifyPreset = "beautify.preset"
        static let beautifyColor = "beautify.customColor"
        static let beautifyPadding = "beautify.padding"
        static let beautifyRadius = "beautify.radius"
        static let beautifyShadow = "beautify.shadow"
        static let beautifyRatio = "beautify.ratio"
        static let deviceFrame = "frame.kind"
    }

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored var onShortcutsChanged: (() -> Void)?
    @ObservationIgnored var onLanguageChanged: (() -> Void)?

    /// 界面语言：跟随系统、中文、英文。
    var language: AppLanguage {
        didSet {
            defaults.set(language.rawValue, forKey: Key.language)
            L10n.apply(language)
            onLanguageChanged?()
        }
    }

    var shortcuts: ShortcutMap {
        didSet {
            ShortcutStorage.save(shortcuts, to: defaults)
            onShortcutsChanged?()
        }
    }

    /// 截图时放快门声，默认关。
    var shutterSound: Bool { didSet { defaults.set(shutterSound, forKey: Key.shutterSound) } }
    /// 框选时鼠标旁边的放大镜，默认开。
    var magnifier: Bool { didSet { defaults.set(magnifier, forKey: Key.magnifier) } }
    /// 窗口截图带系统阴影（阴影外透明），默认开。
    var windowShadow: Bool { didSet { defaults.set(windowShadow, forKey: Key.windowShadow) } }
    /// 截图边角：原样（默认）、直角、圆角（见 CornerStyle）。
    var cornerStyle: CornerStyle { didSet { defaults.set(cornerStyle.rawValue, forKey: Key.cornerStyle) } }
    /// 预设尺寸（图片像素）。
    var presetSizes: [CGSize] {
        didSet { defaults.set(presetSizes.map { [Double($0.width), Double($0.height)] }, forKey: Key.presetSizes) }
    }
    /// 完成后角落浮出缩略图，默认开。
    var thumbnailEnabled: Bool { didSet { defaults.set(thumbnailEnabled, forKey: Key.thumbnail) } }
    /// 缩略图停留秒数，默认 5。
    var thumbnailSeconds: Double { didSet { defaults.set(thumbnailSeconds, forKey: Key.thumbnailSeconds) } }
    /// 保存的文件夹，默认「图片/Pictor」。
    var saveFolder: URL { didSet { defaults.set(saveFolder.path, forKey: Key.saveFolder) } }
    var format: ImageFormat { didSet { defaults.set(format.rawValue, forKey: Key.format) } }
    /// JPG 质量 0.5～1，默认 0.9。
    var jpegQuality: Double { didSet { defaults.set(jpegQuality, forKey: Key.jpegQuality) } }
    /// 自动清理，默认关；打开后默认保留 30 天。
    var autoCleanEnabled: Bool { didSet { defaults.set(autoCleanEnabled, forKey: Key.autoClean) } }
    var autoCleanDays: Int { didSet { defaults.set(autoCleanDays, forKey: Key.autoCleanDays) } }
    /// 暂停全部快捷键（和别的截图 App 同时开着时用）。
    var hotkeysPaused: Bool {
        didSet {
            defaults.set(hotkeysPaused, forKey: Key.hotkeysPaused)
            onShortcutsChanged?()
        }
    }
    /// 取色复制的格式，默认 HEX。
    var colorFormat: ColorFormat { didSet { defaults.set(colorFormat.rawValue, forKey: Key.colorFormat) } }
    /// 延时截图的秒数，默认 3。
    var delaySeconds: Double { didSet { defaults.set(delaySeconds, forKey: Key.delaySeconds) } }
    /// 自动打码认哪几类，默认全开。
    var redactKinds: Set<SensitiveKind> {
        didSet { defaults.set(redactKinds.map(\.rawValue).sorted(), forKey: Key.redactKinds) }
    }
    /// 翻译目标语言：nil 表示自动（中文译英文，其他译中文）。
    var translationTarget: String? { didSet { defaults.set(translationTarget, forKey: Key.translationTarget) } }
    /// 录屏每秒帧数：30 或 60，默认 30。
    var recordFPS: Int { didSet { defaults.set(recordFPS, forKey: Key.recordFPS) } }
    /// 录屏开始前倒数几秒（0～10），默认 3。
    var recordCountdown: Int { didSet { defaults.set(recordCountdown, forKey: Key.recordCountdown) } }
    /// 录屏、录音用的麦克风（设备 ID）；nil 表示跟系统的输入设备一致。
    var microphoneID: String? { didSet { defaults.set(microphoneID, forKey: Key.microphoneID) } }
    /// 控制条上上次选的格式、点击高亮、显示按键（声音开关每次都默认关，不记）。
    var recordFormat: RecordingFormat { didSet { defaults.set(recordFormat.rawValue, forKey: Key.recordFormat) } }
    var clickHighlight: Bool { didSet { defaults.set(clickHighlight, forKey: Key.clickHighlight) } }
    var showKeys: Bool { didSet { defaults.set(showKeys, forKey: Key.showKeys) } }
    /// 带壳截图上次选的外壳，默认 Mac 窗口。
    var deviceFrame: DeviceFrame { didSet { defaults.set(deviceFrame.rawValue, forKey: Key.deviceFrame) } }
    /// 测量标记画进导出的图，默认不画。
    var measureInExport: Bool { didSet { defaults.set(measureInExport, forKey: Key.measureInExport) } }

    /// 上次截图的区域（⌃X 用）。
    var lastRegion: LastRegion? {
        didSet {
            if let lastRegion, let data = try? JSONEncoder().encode(lastRegion) {
                defaults.set(data, forKey: Key.lastRegion)
            } else {
                defaults.removeObject(forKey: Key.lastRegion)
            }
        }
    }

    /// 每种标注工具上次用的样式。
    @ObservationIgnored private var toolStyleCache: [String: AnnotationStyle]

    /// 调试用的自动化入口（pictor://debug/...），只在自测时打开。
    var automationEnabled: Bool { defaults.bool(forKey: Key.automation) }

    static let defaultPresetSizes: [CGSize] = [
        CGSize(width: 1280, height: 720), CGSize(width: 1920, height: 1080),
        CGSize(width: 1080, height: 1080), CGSize(width: 800, height: 600),
    ]

    static var defaultSaveFolder: URL {
        FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask).first!
            .appendingPathComponent("Pictor", isDirectory: true)
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        language = AppLanguage(rawValue: defaults.string(forKey: Key.language) ?? "") ?? .system
        shortcuts = ShortcutStorage.load(from: defaults)
        shutterSound = defaults.object(forKey: Key.shutterSound) as? Bool ?? false
        magnifier = defaults.object(forKey: Key.magnifier) as? Bool ?? true
        windowShadow = defaults.object(forKey: Key.windowShadow) as? Bool ?? true
        cornerStyle = CornerStyle(stored: defaults.string(forKey: Key.cornerStyle))
        if let raw = defaults.array(forKey: Key.presetSizes) as? [[Double]] {
            presetSizes = raw.compactMap { $0.count == 2 ? CGSize(width: $0[0], height: $0[1]) : nil }
        } else {
            presetSizes = Self.defaultPresetSizes
        }
        thumbnailEnabled = defaults.object(forKey: Key.thumbnail) as? Bool ?? true
        thumbnailSeconds = defaults.object(forKey: Key.thumbnailSeconds) as? Double ?? 5
        saveFolder = defaults.string(forKey: Key.saveFolder).map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? Self.defaultSaveFolder
        format = ImageFormat(rawValue: defaults.string(forKey: Key.format) ?? "") ?? .png
        jpegQuality = defaults.object(forKey: Key.jpegQuality) as? Double ?? 0.9
        autoCleanEnabled = defaults.object(forKey: Key.autoClean) as? Bool ?? false
        autoCleanDays = defaults.object(forKey: Key.autoCleanDays) as? Int ?? 30
        measureInExport = defaults.object(forKey: Key.measureInExport) as? Bool ?? false
        hotkeysPaused = defaults.bool(forKey: Key.hotkeysPaused)
        colorFormat = ColorFormat(rawValue: defaults.string(forKey: Key.colorFormat) ?? "") ?? .hex
        delaySeconds = defaults.object(forKey: Key.delaySeconds) as? Double ?? 3
        if let raw = defaults.array(forKey: Key.redactKinds) as? [String] {
            redactKinds = Set(raw.compactMap(SensitiveKind.init(rawValue:)))
        } else {
            redactKinds = Set(SensitiveKind.allCases)
        }
        translationTarget = defaults.string(forKey: Key.translationTarget)
        recordFPS = defaults.object(forKey: Key.recordFPS) as? Int == 60 ? 60 : 30
        recordCountdown = min(10, max(0, defaults.object(forKey: Key.recordCountdown) as? Int ?? 3))
        microphoneID = defaults.string(forKey: Key.microphoneID)
        recordFormat = RecordingFormat(rawValue: defaults.string(forKey: Key.recordFormat) ?? "") ?? .mp4
        clickHighlight = defaults.bool(forKey: Key.clickHighlight)
        showKeys = defaults.bool(forKey: Key.showKeys)
        deviceFrame = DeviceFrame(rawValue: defaults.string(forKey: Key.deviceFrame) ?? "") ?? .macWindow
        lastRegion = defaults.data(forKey: Key.lastRegion).flatMap { try? JSONDecoder().decode(LastRegion.self, from: $0) }
        if let data = defaults.data(forKey: Key.toolStyles),
           let styles = try? JSONDecoder().decode([String: AnnotationStyle].self, from: data) {
            toolStyleCache = styles
        } else {
            toolStyleCache = [:]
        }
        L10n.apply(language)
    }

    func style(for tool: AnnotationTool) -> AnnotationStyle {
        toolStyleCache[tool.rawValue] ?? tool.defaultStyle
    }

    func setStyle(_ style: AnnotationStyle, for tool: AnnotationTool) {
        toolStyleCache[tool.rawValue] = style
        if let data = try? JSONEncoder().encode(toolStyleCache) { defaults.set(data, forKey: Key.toolStyles) }
    }

    /// 录屏、录音的子文件夹。名字跟第一次用时的界面语言（中文「录屏」「录音」，英文「Recordings」「Audio」），之后记住不变。
    func folder(_ kind: RecordingFolder) -> URL {
        let key = kind == .recordings ? Key.recordingsFolder : Key.audioFolder
        let name: String
        if let saved = defaults.string(forKey: key), !saved.isEmpty, !saved.contains("/") {
            name = saved
        } else {
            name = kind.defaultName(chinese: L10n.isChinese)
            defaults.set(name, forKey: key)
        }
        return saveFolder.appendingPathComponent(name, isDirectory: true)
    }

    /// 美化参数（上次用的）：背景、留白、圆角、阴影、比例。带壳面板也用同一套背景和留白。
    func beautifyOptions(frame: DeviceFrame?) -> BeautifyOptions {
        let presetRaw = defaults.string(forKey: Key.beautifyPreset)
        let preset = presetRaw == "custom" ? nil : (BackgroundPreset(rawValue: presetRaw ?? "") ?? .mist)
        let color = (defaults.array(forKey: Key.beautifyColor) as? [Double]).flatMap { values in
            values.count == 3 ? RGBA(r: values[0], g: values[1], b: values[2]) : nil
        } ?? RGBA(r: 0.2, g: 0.5, b: 0.9)
        return BeautifyOptions(preset: preset, customColor: color,
                               padding: min(BeautifyLayout.maxPadding, max(0, defaults.object(forKey: Key.beautifyPadding) as? Double ?? 64)),
                               radius: min(40, max(0, defaults.object(forKey: Key.beautifyRadius) as? Double ?? 12)),
                               shadow: defaults.object(forKey: Key.beautifyShadow) as? Bool ?? true,
                               ratio: AspectRatio(rawValue: defaults.string(forKey: Key.beautifyRatio) ?? "") ?? .auto,
                               frame: frame)
    }

    func saveBeautify(_ options: BeautifyOptions) {
        defaults.set(options.preset?.rawValue ?? "custom", forKey: Key.beautifyPreset)
        defaults.set([Double(options.customColor.r), Double(options.customColor.g), Double(options.customColor.b)], forKey: Key.beautifyColor)
        defaults.set(Double(options.padding), forKey: Key.beautifyPadding)
        defaults.set(Double(options.radius), forKey: Key.beautifyRadius)
        defaults.set(options.shadow, forKey: Key.beautifyShadow)
        defaults.set(options.ratio.rawValue, forKey: Key.beautifyRatio)
        if let frame = options.frame { deviceFrame = frame }
    }

    func resetShortcuts() {
        var map = shortcuts
        map.resetToDefaults()
        shortcuts = map
    }
}
