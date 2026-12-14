import AVFoundation
import AppKit
import PictorCore

/// 录屏保存的格式。
enum RecordingFormat: String, CaseIterable {
    case mp4, gif
}

/// 录屏控制条上的选项。
struct RecordingOptions {
    var format: RecordingFormat
    var systemAudio = false
    var microphone = false
    var clickHighlight: Bool
    var showKeys: Bool
}

/// 录屏选好的范围。
enum RecordTarget {
    /// 一块区域（屏内坐标，点，左上原点）；整屏也是一块区域。
    case area(display: Display, rect: CGRect)
    /// 只录这个窗口，被挡住、挪走也照录它本身。frame 是选中时窗口在屏内的位置。
    case window(id: UInt32, display: Display, frame: CGRect)

    var display: Display {
        switch self {
        case let .area(display, _), let .window(_, display, _): return display
        }
    }

    /// 选中时在屏上的范围（AppKit 全局坐标）。
    var appKitRect: CGRect {
        let display = self.display
        let rect: CGRect
        switch self {
        case let .area(_, r), let .window(_, _, r): rect = r
        }
        return CGRect(x: display.frame.minX + rect.minX, y: display.frame.maxY - rect.maxY, width: rect.width, height: rect.height)
    }
}

/// 麦克风权限：第一次打开麦克风开关时系统弹窗问。
@MainActor
enum MicrophonePermission {
    static var status: AVAuthorizationStatus { AVCaptureDevice.authorizationStatus(for: .audio) }
    static var isGranted: Bool { status == .authorized }

    /// 没问过就弹系统窗口；问过且拒绝了返回 false。
    static func request() async -> Bool {
        switch status {
        case .authorized: return true
        case .notDetermined: return await AVCaptureDevice.requestAccess(for: .audio)
        default: return false
        }
    }

    static func openSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") {
            NSWorkspace.shared.open(url)
        }
    }

    /// 可选的麦克风：设备 ID 和名字。
    static func devices() -> [(id: String, name: String)] {
        AVCaptureDevice.DiscoverySession(deviceTypes: [.microphone, .external], mediaType: .audio, position: .unspecified)
            .devices.map { ($0.uniqueID, $0.localizedName) }
    }
}

/// 「输入监控」权限：录屏时显示按键要用（监听键盘，只看不改）。
@MainActor
enum InputMonitoringPermission {
    static var isGranted: Bool { CGPreflightListenEventAccess() }

    /// 让系统把 Pictor 加进「输入监控」列表并弹提示；开关要用户自己打开。
    static func request() {
        _ = CGRequestListenEventAccess()
    }

    static func openSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent") {
            NSWorkspace.shared.open(url)
        }
    }
}

/// 录屏、录音文件放在哪、叫什么。
enum RecordingFiles {
    /// 子文件夹里一个新文件名（同名加「 (2)」）。文件夹不存在就建。
    static func newURL(in folder: URL, extension ext: String, date: Date = Date()) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let existing = Set((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
        return folder.appendingPathComponent(FileNamer.name(for: date, extension: ext, existing: existing))
    }

    /// 录 GIF 时先录成的临时 MP4 放这里，转完就删。
    static func temporaryURL(extension ext: String) -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Pictor", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent("\(UUID().uuidString).\(ext)")
    }

    /// 视频第一帧（缩略图用）。
    static func posterImage(for url: URL) async -> CGImage? {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 800, height: 800)
        return try? await generator.image(at: .zero).image
    }

    /// GIF 第一帧。
    static func firstGifFrame(_ url: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    /// 录音文件的缩略图：一个波形图标。
    static func audioIcon() -> CGImage? {
        let size = NSSize(width: 160, height: 100)
        let image = NSImage(size: size, flipped: false) { rect in
            NSColor(calibratedWhite: 0.16, alpha: 1).setFill()
            NSBezierPath(roundedRect: rect, xRadius: 10, yRadius: 10).fill()
            let config = NSImage.SymbolConfiguration(pointSize: 44, weight: .medium)
                .applying(.init(paletteColors: [.white]))
            if let symbol = NSImage(systemSymbolName: "waveform", accessibilityDescription: nil)?.withSymbolConfiguration(config) {
                let s = symbol.size
                symbol.draw(in: NSRect(x: (rect.width - s.width) / 2, y: (rect.height - s.height) / 2, width: s.width, height: s.height))
            }
            return true
        }
        return image.cgImage(forProposedRect: nil, context: nil, hints: nil)
    }
}
