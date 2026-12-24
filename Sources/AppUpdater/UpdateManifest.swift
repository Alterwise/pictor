import CryptoKit
import Foundation

/// 一个新版本的说明，发版时签名，和安装包一起放在 GitHub Release 里（update.json）。
/// App 只信签名对得上的内容；安装包本身靠这里的大小和 SHA-256 确认。
public struct UpdateManifest: Codable, Equatable, Sendable {
    public static let currentFormat = 1
    /// 安装包大小上限，超过就不下载。
    public static let maximumArchiveSize = 200 * 1024 * 1024

    public var format: Int
    public var bundleIdentifier: String
    public var version: String
    /// zip 的字节数和 SHA-256（64 位小写十六进制）。
    public var size: Int
    public var sha256: String
    public var minimumSystemVersion: String
    /// 更新内容，键是界面语言（zh-Hans、en）。
    public var notes: [String: String]

    public init(bundleIdentifier: String, version: String, size: Int, sha256: String,
                minimumSystemVersion: String, notes: [String: String]) {
        format = Self.currentFormat
        self.bundleIdentifier = bundleIdentifier
        self.version = version
        self.size = size
        self.sha256 = sha256
        self.minimumSystemVersion = minimumSystemVersion
        self.notes = notes
    }

    /// 对这个 App 来说，这份说明意味着什么。
    enum Verdict: Equatable { case upToDate, available, needsNewerSystem }

    func verdict(bundleIdentifier: String, version current: AppVersion, system: AppVersion) throws -> Verdict {
        guard self.bundleIdentifier == bundleIdentifier else { throw UpdateError.wrongApp }
        guard let offered = AppVersion(version), let required = AppVersion(minimumSystemVersion) else {
            throw UpdateError.badManifest
        }
        guard offered > current else { return .upToDate }
        return system < required ? .needsNewerSystem : .available
    }
}

/// update.json 的外层：payload 是 UpdateManifest 的原始字节，签名盖在这些字节上，验过签名才去解析里面的内容。
/// 签名可以有多个：换密钥的过渡期里新旧两把都签，新旧版本的 App 都能认。
public struct SignedManifest: Codable, Sendable {
    public static let maximumSize = 256 * 1024
    /// 签名时加在前面的固定文字，免得同一把密钥签的别的东西被拿来冒充更新说明。
    private static let context = Data("app-update-manifest-v1\n".utf8)

    var payload: Data
    var signatures: [Data]

    /// 用一把或几把私钥签名，得到 update.json 的内容。
    public static func sign(_ manifest: UpdateManifest, with keys: [Curve25519.Signing.PrivateKey]) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let payload = try encoder.encode(manifest)
        let signatures = try keys.map { try $0.signature(for: context + payload) }
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes]
        return try encoder.encode(SignedManifest(payload: payload, signatures: signatures))
    }

    /// 验签并取出里面的说明。publicKeys 是写在 App 里的公钥（base64），任何一把对上任何一个签名就算数。
    public static func open(_ data: Data, publicKeys: [String]) throws -> UpdateManifest {
        guard data.count <= maximumSize,
              let envelope = try? JSONDecoder().decode(SignedManifest.self, from: data),
              (1...8).contains(envelope.signatures.count) else { throw UpdateError.badManifest }
        let keys = publicKeys.compactMap { text in
            Data(base64Encoded: text).flatMap { try? Curve25519.Signing.PublicKey(rawRepresentation: $0) }
        }
        let signed = context + envelope.payload
        guard envelope.signatures.contains(where: { signature in
            keys.contains { $0.isValidSignature(signature, for: signed) }
        }) else { throw UpdateError.badSignature }

        struct Header: Decodable { var format: Int }
        guard let header = try? JSONDecoder().decode(Header.self, from: envelope.payload) else { throw UpdateError.badManifest }
        guard header.format == UpdateManifest.currentFormat else { throw UpdateError.unsupportedFormat }
        guard let manifest = try? JSONDecoder().decode(UpdateManifest.self, from: envelope.payload),
              (1...UpdateManifest.maximumArchiveSize).contains(manifest.size),
              manifest.sha256.utf8.count == 64,
              manifest.sha256.utf8.allSatisfy({ (0x30...0x39).contains($0) || (0x61...0x66).contains($0) }),
              AppVersion(manifest.version) != nil, AppVersion(manifest.minimumSystemVersion) != nil
        else { throw UpdateError.badManifest }
        return manifest
    }
}

extension Sequence where Element == UInt8 {
    /// 小写十六进制，写 SHA-256 用。
    public var hexString: String { map { String(format: "%02x", $0) }.joined() }
}

/// 安装包的大小和 SHA-256。
public struct ArchiveDigest {
    public let size: Int
    public let sha256: String

    public init(of file: URL) throws {
        let data = try Data(contentsOf: file, options: .mappedIfSafe)
        size = data.count
        sha256 = SHA256.hash(data: data).hexString
    }
}
