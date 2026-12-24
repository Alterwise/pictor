import CryptoKit
import Foundation
import Security

/// 签名私钥存在钥匙串里，一条「通用密码」。访问名单是空的：不管哪个程序来取，系统都会弹窗问，
/// 点了「允许」才拿得到。公钥写在这一条的注释里，看公钥不用动私钥，也不弹窗。
struct SigningKeychain {
    static let service = "io.github.maxiaoyancn.app-updates"
    static let label = "App update signing key (Tessera, Pictor)"

    /// 测试时用临时钥匙串；nil 是用户的登录钥匙串。
    var keychain: SecKeychain?
    var slot = Slot.current

    /// 平时只有 current。换密钥期间多一把 next，两把一起签，新旧版本的 App 都认。
    enum Slot: String { case current = "ed25519", next = "ed25519-next" }

    struct Failure: Error, CustomStringConvertible { let description: String }

    /// 存一把私钥。已经有了就报错，不覆盖：覆盖掉就再也签不出旧版 App 认的更新了。
    func store(_ key: Curve25519.Signing.PrivateKey) throws {
        guard try publicKey() == nil else {
            throw Failure(description: "钥匙串里已经有一把了，没有动它。要换密钥先看 docs/updates.md 的「换密钥」。")
        }
        var access: SecAccess?
        // 第二个参数是信任名单，空数组表示谁都不信任，每次都问。
        try check(SecAccessCreate(Self.label as CFString, [] as CFArray, &access), "建访问规则")
        var item: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword, kSecAttrService: Self.service, kSecAttrAccount: slot.rawValue,
            kSecAttrLabel: Self.label, kSecAttrComment: Self.encode(key.publicKey), kSecAttrAccess: access as Any,
            // 存成 base64 文字，在「钥匙串访问」里能看、能抄进密码管理器做备份。
            kSecValueData: Data(key.rawRepresentation.base64EncodedString().utf8),
        ]
        if let keychain { item[kSecUseKeychain] = keychain }
        try check(SecItemAdd(item as CFDictionary, nil), "存进钥匙串")
    }

    /// 公钥（base64）；没有密钥是 nil。
    func publicKey() throws -> String? {
        var query = self.query
        query[kSecReturnAttributes] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        try check(status, "读钥匙串")
        return (result as? [CFString: Any])?[kSecAttrComment] as? String
    }

    /// 取私钥，系统会弹窗问。
    func privateKey() throws -> Curve25519.Signing.PrivateKey {
        var query = self.query
        query[kSecReturnData] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status != errSecItemNotFound else { throw Failure(description: "钥匙串里没有签名密钥，先运行 scripts/update-key.sh create。") }
        try check(status, "从钥匙串取密钥")
        guard let data = result as? Data, let key = Self.decode(String(decoding: data, as: UTF8.self)) else {
            throw Failure(description: "钥匙串里存的不是一把 Ed25519 私钥。")
        }
        return key
    }

    static func encode(_ key: Curve25519.Signing.PublicKey) -> String { key.rawRepresentation.base64EncodedString() }

    static func decode(_ text: String) -> Curve25519.Signing.PrivateKey? {
        Data(base64Encoded: text.trimmingCharacters(in: .whitespacesAndNewlines))
            .flatMap { try? Curve25519.Signing.PrivateKey(rawRepresentation: $0) }
    }

    private var query: [CFString: Any] {
        var query: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: Self.service, kSecAttrAccount: slot.rawValue]
        if let keychain { query[kSecMatchSearchList] = [keychain] }
        return query
    }

    private func check(_ status: OSStatus, _ action: String) throws {
        guard status != errSecSuccess else { return }
        let reason = SecCopyErrorMessageString(status, nil) as String? ?? "\(status)"
        throw Failure(description: "\(action)没成：\(reason)")
    }
}
