@testable import AppUpdater
import CryptoKit
import Foundation

/// 测试用的临时目录，用完自己删。
final class Workspace {
    let url: URL
    init() throws {
        url = FileManager.default.temporaryDirectory.appending(path: "updater-tests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }
    deinit { try? FileManager.default.removeItem(at: url) }

    func directory(_ name: String) throws -> URL {
        let directory = url.appending(path: name, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }
}

@discardableResult
func run(_ tool: String, _ arguments: [String]) throws -> Int32 {
    let process = Process()
    process.executableURL = URL(filePath: tool)
    process.arguments = arguments
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    try process.run()
    process.waitUntilExit()
    return process.terminationStatus
}

/// 拼一个真的能签名的小 App。程序拷的是系统自带的 /usr/bin/true，重新临时签名。
enum TestApp {
    static let id = "io.github.example.updatertest"

    @discardableResult
    static func make(at url: URL, version: String, id: String = id, requirementID: String? = nil, minimum: String = "14.0",
                     thin architecture: String? = nil) throws -> URL {
        let macOS = url.appending(path: "Contents/MacOS")
        try FileManager.default.createDirectory(at: macOS, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: url.appending(path: "Contents/Resources"), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: URL(filePath: "/usr/bin/true"), to: macOS.appending(path: "Test"))
        if let architecture {
            let program = macOS.appending(path: "Test").path
            guard try run("/usr/bin/lipo", ["-thin", architecture, program, "-output", program]) == 0 else { throw UpdateError.badBundle }
        }
        try Data("hello".utf8).write(to: url.appending(path: "Contents/Resources/note.txt"))
        let info: [String: Any] = ["CFBundleIdentifier": id, "CFBundleExecutable": "Test", "CFBundlePackageType": "APPL",
                                   "CFBundleShortVersionString": version, "LSMinimumSystemVersion": minimum]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: url.appending(path: "Contents/Info.plist"))
        guard try run("/usr/bin/codesign", ["--force", "--sign", "-", "--requirements",
                                            "=designated => identifier \"\(requirementID ?? id)\"", url.path]) == 0 else {
            throw UpdateError.badBundle
        }
        return url
    }

    /// 和 release.sh 一样用 ditto 打包。
    static func zip(_ app: URL, to archive: URL) throws -> URL {
        guard try run("/usr/bin/ditto", ["-c", "-k", "--sequesterRsrc", "--keepParent", app.path, archive.path]) == 0 else {
            throw UpdateError.badArchive
        }
        return archive
    }

    static func manifest(for archive: URL, version: String, id: String = id, minimum: String = "14.0") throws -> UpdateManifest {
        let digest = try ArchiveDigest(of: archive)
        return UpdateManifest(bundleIdentifier: id, version: version, size: digest.size, sha256: digest.sha256,
                              minimumSystemVersion: minimum, notes: ["en": "- New"])
    }
}

/// 手工拼 zip，可以放进正常工具打不出来的坏东西。
struct ZipBuilder {
    private var data = Data()
    private var directory = Data()
    private var count = 0

    mutating func add(_ name: String, _ contents: Data = Data(), mode: Int = 0o100644, localName: String? = nil, flags: Int = 0) {
        add(name, stored: contents, method: 0, size: contents.count, mode: mode, localName: localName, flags: flags)
    }

    /// 压缩着存。claiming 是文件头里写的解压后大小，不写就是真实大小。
    mutating func add(deflated name: String, _ contents: Data, claiming size: Int? = nil) throws {
        let stored = try (contents as NSData).compressed(using: .zlib) as Data
        add(name, stored: stored, method: 8, size: size ?? contents.count)
    }

    private mutating func add(_ name: String, stored contents: Data, method: Int, size: Int, mode: Int = 0o100644,
                              localName: String? = nil, flags: Int = 0) {
        let offset = data.count
        let local = Data((localName ?? name).utf8), name = Data(name.utf8)
        data.append32(0x0403_4b50)
        Self.appendCommon(to: &data, stored: contents.count, size: size, method: method, flags: flags)
        data.append16(local.count, 0)
        data.append(local)
        data.append(contents)

        directory.append32(0x0201_4b50)
        directory.append16(0x0314)
        Self.appendCommon(to: &directory, stored: contents.count, size: size, method: method, flags: flags)
        directory.append16(name.count, 0, 0, 0, 0)
        directory.append32(mode << 16, offset)
        directory.append(name)
        count += 1
    }

    func finish() -> Data {
        var result = data
        result.append(directory)
        result.append32(0x0605_4b50)
        result.append16(0, 0, count, count)
        result.append32(directory.count, data.count)
        result.append16(0)
        return result
    }

    /// 文件头和目录里都有的那一段：版本、标记、压缩方式、时间、CRC、压缩前后的大小。
    private static func appendCommon(to data: inout Data, stored: Int, size: Int, method: Int, flags: Int) {
        data.append16(20, flags, method, 0, 0)
        data.append32(0, stored, size)
    }
}

private extension Data {
    mutating func append16(_ values: Int...) {
        for value in values {
            append(UInt8(value & 0xFF))
            append(UInt8((value >> 8) & 0xFF))
        }
    }
    mutating func append32(_ values: Int...) {
        for value in values { append16(value & 0xFFFF, (value >> 16) & 0xFFFF) }
    }
}

func publicKey(_ key: Curve25519.Signing.PrivateKey) -> String { key.publicKey.rawRepresentation.base64EncodedString() }

func thrown(_ body: () throws -> Void) -> UpdateError? {
    do { try body(); return nil } catch { return error as? UpdateError }
}
func thrown(_ body: () async throws -> Void) async -> UpdateError? {
    do { try await body(); return nil } catch { return error as? UpdateError }
}
