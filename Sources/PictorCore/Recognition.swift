import CoreGraphics
import Foundation

/// 二维码（条形码）里的内容：网址就能打开，别的都当文字。
public enum QRContent: Equatable, Sendable {
    case link(URL)
    case text(String)

    public static func classify(_ raw: String) -> QRContent {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()
        if lower.hasPrefix("http://") || lower.hasPrefix("https://"), let url = URL(string: trimmed), url.host != nil {
            return .link(url)
        }
        if lower.hasPrefix("www."), !trimmed.contains(" "), let url = URL(string: "https://" + trimmed) {
            return .link(url)
        }
        return .text(trimmed)
    }
}

/// 识别出的一段文字和它的位置（左上原点）。
public struct TextFragment: Equatable, Sendable {
    public var text: String
    public var box: CGRect

    public init(text: String, box: CGRect) {
        self.text = text
        self.box = box
    }
}

/// 把识别出的片段按位置拼回一行一行的文字。
public enum TextLayout {
    public static func join(_ fragments: [TextFragment]) -> String {
        let sorted = fragments.filter { !$0.text.isEmpty }.sorted { $0.box.midY < $1.box.midY }
        var lines: [[TextFragment]] = []
        for fragment in sorted {
            if let last = lines.last, let reference = last.first,
               abs(fragment.box.midY - reference.box.midY) <= min(fragment.box.height, reference.box.height) / 2 {
                lines[lines.count - 1].append(fragment)
            } else {
                lines.append([fragment])
            }
        }
        return lines.map { line in
            let ordered = line.sorted { $0.box.minX < $1.box.minX }
            var text = ""
            for (index, fragment) in ordered.enumerated() {
                if index > 0 {
                    let previous = ordered[index - 1]
                    let gap = fragment.box.minX - previous.box.maxX
                    let cjk = isCJK(previous.text.last) && isCJK(fragment.text.first)
                    text += cjk && gap < previous.box.height ? "" : " "
                }
                text += fragment.text
            }
            return text
        }.joined(separator: "\n")
    }

    static func isCJK(_ character: Character?) -> Bool {
        guard let scalar = character?.unicodeScalars.first else { return false }
        switch scalar.value {
        case 0x3000...0x303F, 0x3040...0x30FF, 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF, 0xFF00...0xFFEF:
            return true
        default:
            return false
        }
    }
}

/// 翻译方向：原文主要是中文就译成英文，否则译成中文。
public enum TranslationDirection {
    public static func target(for text: String) -> String {
        var han = 0, latin = 0, kana = 0
        for scalar in text.unicodeScalars {
            switch scalar.value {
            case 0x3040...0x30FF: kana += 1
            case 0x3400...0x4DBF, 0x4E00...0x9FFF: han += 1
            case 0x41...0x5A, 0x61...0x7A: latin += 1
            default: break
            }
        }
        if kana > 0 { return "zh-Hans" }
        return han > 0 && han * 2 >= latin ? "en" : "zh-Hans"
    }
}

/// 8 位一个通道的颜色。
public struct RGB8: Equatable, Sendable {
    public var r: Int, g: Int, b: Int

    public init(r: Int, g: Int, b: Int) {
        self.r = r; self.g = g; self.b = b
    }
}

/// 取色复制的格式。rawValue 用来存设置。
public enum ColorFormat: String, CaseIterable, Codable, Sendable {
    case hex, rgb, hsl

    /// ⇧ + 单击复制的另一种格式。
    public var alternate: ColorFormat { self == .hex ? .rgb : .hex }

    public func string(_ c: RGB8) -> String {
        switch self {
        case .hex:
            return String(format: "#%02X%02X%02X", c.r, c.g, c.b)
        case .rgb:
            return "rgb(\(c.r), \(c.g), \(c.b))"
        case .hsl:
            let r = Double(c.r) / 255, g = Double(c.g) / 255, b = Double(c.b) / 255
            let maxV = max(r, g, b), minV = min(r, g, b)
            let l = (maxV + minV) / 2
            let d = maxV - minV
            var h = 0.0, s = 0.0
            if d > 0 {
                s = d / (1 - abs(2 * l - 1))
                switch maxV {
                case r: h = 60 * ((g - b) / d).truncatingRemainder(dividingBy: 6)
                case g: h = 60 * ((b - r) / d + 2)
                default: h = 60 * ((r - g) / d + 4)
                }
                if h < 0 { h += 360 }
            }
            return "hsl(\(Int(h.rounded())), \(Int((s * 100).rounded()))%, \(Int((l * 100).rounded()))%)"
        }
    }
}

/// 截图历史的文字索引：每个文件识别出的文字，用来按关键词搜。
public struct HistoryIndex: Codable, Equatable, Sendable {
    private struct Entry: Codable, Equatable, Sendable {
        var modified: Date
        /// nil 表示还没识别；空字符串表示识别过但图里没字。
        var text: String?
    }

    private var entries: [String: Entry] = [:]

    public init() {}

    /// 和文件夹里现有的文件对齐：新文件加进来，不在了的去掉。返回还没识别文字的文件（按传进来的顺序）。
    public mutating func sync(_ files: [StoredFile]) -> [String] {
        let present = Set(files.map(\.path))
        entries = entries.filter { present.contains($0.key) }
        var pending: [String] = []
        for file in files {
            if var entry = entries[file.path] {
                if entry.modified != file.modified {
                    entry.modified = file.modified
                    entry.text = nil
                }
                entries[file.path] = entry
                if entry.text == nil { pending.append(file.path) }
            } else {
                entries[file.path] = Entry(modified: file.modified, text: nil)
                pending.append(file.path)
            }
        }
        return pending
    }

    public mutating func setText(_ text: String, for name: String) {
        entries[name]?.text = text
    }

    public func text(for name: String) -> String? {
        entries[name]?.text
    }

    /// 所有文件，新的在前。
    public var names: [String] {
        entries.sorted { $0.value.modified > $1.value.modified }.map(\.key)
    }

    /// 按关键词搜：每个词都要出现在识别出的文字或文件名里，不分大小写；新的在前。空关键词返回全部。
    /// 文件名开头的「Pictor 」不算，不然搜 pictor 会把所有文件都搜出来。
    public func search(_ query: String) -> [String] {
        let keywords = query.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !keywords.isEmpty else { return names }
        return names.filter { name in
            let shownName = name.hasPrefix("Pictor ") ? String(name.dropFirst("Pictor ".count)) : name
            let haystack = (entries[name]?.text ?? "") + "\n" + shownName
            return keywords.allSatisfy { haystack.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
        }
    }
}
