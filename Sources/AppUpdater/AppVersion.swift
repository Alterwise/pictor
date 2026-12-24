import Foundation

/// 版本号：1～4 段数字，比如 0.1.10。只认数字和点，别的写法（beta、空段、负数）一律不认。
public struct AppVersion: Sendable, CustomStringConvertible {
    public let description: String
    /// 去掉末尾的 0，这样 1.2 和 1.2.0 算同一个版本。
    private let components: [Int]

    public init?(_ text: String) {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...4).contains(parts.count) else { return nil }
        var numbers: [Int] = []
        for part in parts {
            guard (1...6).contains(part.utf8.count), part.utf8.allSatisfy({ (0x30...0x39).contains($0) }),
                  let number = Int(part) else { return nil }
            numbers.append(number)
        }
        while numbers.count > 1, numbers.last == 0 { numbers.removeLast() }
        components = numbers
        description = text
    }

    /// 这台 Mac 的系统版本。
    public static var currentSystem: AppVersion {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return AppVersion("\(v.majorVersion).\(v.minorVersion).\(v.patchVersion)")!
    }
}

extension AppVersion: Comparable, Hashable {
    public static func == (a: AppVersion, b: AppVersion) -> Bool { a.components == b.components }
    public func hash(into hasher: inout Hasher) { hasher.combine(components) }

    public static func < (a: AppVersion, b: AppVersion) -> Bool {
        for index in 0..<max(a.components.count, b.components.count) {
            let x = index < a.components.count ? a.components[index] : 0
            let y = index < b.components.count ? b.components[index] : 0
            if x != y { return x < y }
        }
        return false
    }
}
