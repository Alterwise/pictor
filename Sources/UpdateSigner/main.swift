import AppUpdater
import CryptoKit
import Foundation

// 发版工具：生成签名密钥、给更新包签名。平时用 scripts/update-key.sh 和 scripts/release.sh 调它。
//   create                                         生成一把密钥，私钥存进登录钥匙串，只打印公钥
//   public                                         打印公钥
//   rotate                                         换密钥：再生成一把新的，之后每次两把一起签
//   import                                         从备份恢复：在终端里粘贴私钥（不回显），存进钥匙串
//   sign <App> <zip> <发版说明 或 -> <update.json>    用钥匙串里的私钥签名
//   test-feed <目录> <App> <zip> [<App> <zip>]…       测试用：临时生成一把密钥签这几个包，私钥只在内存里
let arguments = Array(CommandLine.arguments.dropFirst())
let keychain = SigningKeychain()
let nextKeychain = SigningKeychain(slot: .next)

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

func file(_ path: String) -> URL { URL(filePath: path) }

do {
    switch arguments.first {
    case "create" where arguments.count == 1:
        let key = Curve25519.Signing.PrivateKey()
        try keychain.store(key)
        print("密钥已经存进登录钥匙串（名字是「\(SigningKeychain.label)」）。公钥：")
        print(SigningKeychain.encode(key.publicKey))

    case "public" where arguments.count == 1:
        guard let key = try keychain.publicKey() else { fail("钥匙串里还没有签名密钥，先运行 scripts/update-key.sh create。") }
        print(key)
        if let next = try nextKeychain.publicKey() { print("\(next)  （换密钥时新生成的）") }

    case "rotate" where arguments.count == 1:
        guard try keychain.publicKey() != nil else { fail("钥匙串里还没有签名密钥，先运行 scripts/update-key.sh create。") }
        let key = Curve25519.Signing.PrivateKey()
        try nextKeychain.store(key)
        print("新密钥已经存进登录钥匙串，旧的还在。新公钥：")
        print(SigningKeychain.encode(key.publicKey))

    case "import" where arguments.count == 1:
        var buffer = [CChar](repeating: 0, count: 256)
        guard let input = readpassphrase("粘贴备份的私钥（不会显示），按回车：", &buffer, buffer.count, RPP_REQUIRE_TTY),
              let key = SigningKeychain.decode(String(cString: input)) else { fail("这不是一把私钥，什么都没存。") }
        buffer.withUnsafeMutableBytes { _ = memset_s($0.baseAddress, $0.count, 0, $0.count) }
        try keychain.store(key)
        print("已经存进登录钥匙串。公钥：")
        print(SigningKeychain.encode(key.publicKey))

    case "sign" where arguments.count == 5:
        let notes = arguments[3] == "-" ? nil : file(arguments[3])
        let manifest = try ReleaseManifest.make(app: file(arguments[1]), archive: file(arguments[2]), notes: notes)
        var keys = [try keychain.privateKey()]
        if try nextKeychain.publicKey() != nil { keys.append(try nextKeychain.privateKey()) }
        try SignedManifest.sign(manifest, with: keys).write(to: file(arguments[4]))
        print("已签名：\(manifest.bundleIdentifier) \(manifest.version)")

    case "test-feed" where arguments.count >= 4 && arguments.count.isMultiple(of: 2):
        let key = Curve25519.Signing.PrivateKey()
        let directory = file(arguments[1])
        for index in stride(from: 2, to: arguments.count, by: 2) {
            let manifest = try ReleaseManifest.make(app: file(arguments[index]), archive: file(arguments[index + 1]), notes: nil)
            let target = directory.appending(path: "\(manifest.version)")
            try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
            try SignedManifest.sign(manifest, with: [key]).write(to: target.appending(path: "update.json"))
        }
        print(SigningKeychain.encode(key.publicKey))

    default:
        fail("用法：update-signer create | public | rotate | import | sign <App> <zip> <发版说明 或 -> <update.json>")
    }
} catch {
    fail("\(error)")
}
