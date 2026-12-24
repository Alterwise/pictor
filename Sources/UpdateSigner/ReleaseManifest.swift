import AppUpdater
import Foundation

/// 从编好的 App、安装包和发版说明拼出更新说明。版本号、Bundle ID、最低系统版本都从 App 的 Info.plist 里读，不手写。
enum ReleaseManifest {
    static func make(app: URL, archive: URL, notes: URL?) throws -> UpdateManifest {
        let data = try Data(contentsOf: app.appending(path: "Contents/Info.plist"))
        guard let info = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let id = info["CFBundleIdentifier"] as? String, let version = info["CFBundleShortVersionString"] as? String,
              let minimum = info["LSMinimumSystemVersion"] as? String else {
            throw SigningKeychain.Failure(description: "\(app.lastPathComponent) 的 Info.plist 缺 Bundle ID、版本号或最低系统版本。")
        }
        let digest = try ArchiveDigest(of: archive)
        return UpdateManifest(bundleIdentifier: id, version: version, size: digest.size, sha256: digest.sha256,
                              minimumSystemVersion: minimum, notes: try notes.map(sections) ?? [:])
    }

    /// 发版说明里只取「新变化」和「What's new」两节，安装说明不放进更新窗口。
    static func sections(of file: URL) throws -> [String: String] {
        let text = try String(contentsOf: file, encoding: .utf8)
        var result: [String: String] = [:]
        for (heading, language) in [("## 新变化", "zh-Hans"), ("## What's new", "en"), ("## What’s new", "en")] {
            let lines = text.components(separatedBy: "\n")
            guard let start = lines.firstIndex(of: heading) else { continue }
            let body = lines[(start + 1)...].prefix { !$0.hasPrefix("## ") && $0 != "---" }
            result[language] = body.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return result
    }
}
