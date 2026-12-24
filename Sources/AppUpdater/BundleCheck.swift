import Foundation
import Security

/// 看一个 .app 是不是「同一个 App 的那个新版本」。
enum BundleCheck {
    /// - Parameters:
    ///   - candidate: 刚解出来（或刚换上去）的 .app
    ///   - current: 正在用的 .app，签名的指定要求以它为准
    static func verify(_ candidate: URL, matches manifest: UpdateManifest, current: SigningIdentity) throws {
        try ZipArchive.checkTree(candidate)
        let info = try infoDictionary(of: candidate)
        guard info["CFBundleIdentifier"] as? String == manifest.bundleIdentifier else { throw UpdateError.wrongApp }
        guard info["CFBundleShortVersionString"] as? String == manifest.version,
              info["LSMinimumSystemVersion"] as? String == manifest.minimumSystemVersion,
              let executable = info["CFBundleExecutable"] as? String, !executable.isEmpty, !executable.contains("/"),
              FileManager.default.isExecutableFile(atPath: candidate.appending(path: "Contents/MacOS/\(executable)").path)
        else { throw UpdateError.badBundle }

        // 签名完整、每个文件都没改过，并且满足当前版本的指定要求。系统按指定要求记辅助功能、录屏这些授权，
        // 一样才不用重新授权。
        let code = try staticCode(at: candidate)
        let flags = SecCSFlags(rawValue: kSecCSStrictValidate | kSecCSCheckAllArchitectures | kSecCSCheckNestedCode)
        guard SecStaticCodeCheckValidity(code, flags, current.requirement) == errSecSuccess,
              try SigningIdentity(code: code).text == current.text else { throw UpdateError.badBundle }

        // 新版得支持这台 Mac 现在用的芯片架构。
        guard let architectures = Bundle(url: candidate)?.executableArchitectures?.map(\.intValue),
              architectures.contains(currentArchitecture) else { throw UpdateError.badBundle }
    }

    static func infoDictionary(of app: URL) throws -> [String: Any] {
        guard let data = try? Data(contentsOf: app.appending(path: "Contents/Info.plist")),
              let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        else { throw UpdateError.badBundle }
        return info
    }

    fileprivate static func staticCode(at url: URL) throws -> SecStaticCode {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code else { throw UpdateError.badBundle }
        return code
    }

    private static var currentArchitecture: Int {
        #if arch(arm64)
        NSBundleExecutableArchitectureARM64
        #else
        NSBundleExecutableArchitectureX86_64
        #endif
    }
}

/// 签名的指定要求（designated requirement）。
struct SigningIdentity {
    let requirement: SecRequirement
    /// 比如 identifier "io.github.maxiaoyancn.tessera"
    let text: String

    init(of app: URL) throws {
        try self.init(code: BundleCheck.staticCode(at: app))
    }

    fileprivate init(code: SecStaticCode) throws {
        var requirement: SecRequirement?
        var text: CFString?
        guard SecCodeCopyDesignatedRequirement(code, [], &requirement) == errSecSuccess, let requirement,
              SecRequirementCopyString(requirement, [], &text) == errSecSuccess, let text else { throw UpdateError.badBundle }
        self.requirement = requirement
        self.text = text as String
    }
}
