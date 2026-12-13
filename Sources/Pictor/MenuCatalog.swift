import PictorCore

/// 菜单和设置里每个功能的名字、图标、所在分组。
enum MenuGroup: CaseIterable {
    case capture, record, tools

    var title: String {
        switch self {
        case .capture: return L10n.text("group.capture")
        case .record: return L10n.text("group.record")
        case .tools: return L10n.text("group.tools")
        }
    }

    var actions: [HotkeyAction] {
        switch self {
        case .capture:
            return [.areaCapture, .windowCapture, .lastRegionCapture, .presetCapture, .quickCapture,
                    .delayedCapture, .scrollCapture, .frameCapture]
        case .record:
            return [.recordScreen, .pauseRecording, .recordAudio, .screenAnnotate]
        case .tools:
            return [.recognizeText, .translate, .colorPicker, .pinClipboard, .togglePins, .history]
        }
    }
}

extension HotkeyAction {
    var title: String { L10n.text("action.\(rawValue)") }

    var symbol: String {
        switch self {
        case .areaCapture: return "crop"
        case .windowCapture: return "macwindow"
        case .lastRegionCapture: return "arrow.counterclockwise.square"
        case .presetCapture: return "aspectratio"
        case .quickCapture: return "bolt.square"
        case .frameCapture: return "laptopcomputer"
        case .delayedCapture: return "timer"
        case .scrollCapture: return "arrow.down.to.line.compact"
        case .colorPicker: return "eyedropper"
        case .recordScreen: return "record.circle"
        case .pauseRecording: return "pause.circle"
        case .recordAudio: return "waveform"
        case .recognizeText: return "text.viewfinder"
        case .translate: return "character.bubble"
        case .pinClipboard: return "pin"
        case .togglePins: return "eye.slash"
        case .history: return "clock.arrow.circlepath"
        case .screenAnnotate: return "pencil.tip.crop.circle"
        }
    }

    /// 当前这个版本已经做好的功能。
    var isAvailable: Bool { phase <= AppInfo.deliveredPhase }
}
