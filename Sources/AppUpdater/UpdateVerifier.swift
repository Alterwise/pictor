import Foundation

/// 发版时用：让刚编好的 App 自己验一遍要发出去的更新说明和安装包（App --verify-update update.json 包.zip）。
/// 走的是用户那边同一套检查，App 里写的公钥和签名用的私钥对不上，在这里就会发现。只读，不联网，不安装。
public enum UpdateVerifier {
    public static func runIfRequested(_ options: UpdateOptions) {
        let arguments = CommandLine.arguments
        guard arguments.count == 4, arguments[1] == "--verify-update" else { return }
        do {
            let manifest = try verify(manifest: URL(filePath: arguments[2]), archive: URL(filePath: arguments[3]),
                                      publicKeys: options.publicKeys, current: Bundle.main.bundleURL)
            print("更新包没问题：\(manifest.bundleIdentifier) \(manifest.version)，\(manifest.size) 字节，需要 macOS \(manifest.minimumSystemVersion)")
            exit(0)
        } catch {
            print("更新包不能用：\((error as? UpdateError)?.rawValue ?? error.localizedDescription)")
            exit(1)
        }
    }

    static func verify(manifest: URL, archive: URL, publicKeys: [String], current: URL) throws -> UpdateManifest {
        let manifest = try SignedManifest.open(Data(contentsOf: manifest), publicKeys: publicKeys)
        let workspace = FileManager.default.temporaryDirectory.appending(path: "verify-update-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: workspace) }
        let copy = workspace.appending(path: "update.zip")
        try FileManager.default.copyItem(at: archive, to: copy)
        let digest = try ArchiveDigest(of: copy)
        guard digest.size == manifest.size else { throw UpdateError.sizeMismatch }
        guard digest.sha256 == manifest.sha256 else { throw UpdateError.hashMismatch }
        _ = try UpdateController.unpack(copy, in: workspace, matching: manifest, current: current)
        return manifest
    }
}
