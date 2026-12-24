import Compression
import Foundation

/// 解安装包。自己按 zip 的目录一项一项写文件，路径先查过才落盘：绝对路径、`..`、反斜杠、符号链接、
/// 重名、加密、zip64 都不收。顶层只能有一个 .app，ditto 打包时附带的 __MACOSX（扩展属性）跳过不解。
struct ZipArchive {
    struct Entry {
        var path: String
        var isDirectory: Bool
        var isExecutable: Bool
        var isDeflated: Bool
        var compressedSize: Int
        var size: Int
        var headerOffset: Int
    }

    private static let maximumEntries = 10_000
    private static let maximumTotalSize = 512 * 1024 * 1024

    private let bytes: Data
    let entries: [Entry]
    /// 顶层那个 .app 的名字，比如 Tessera.app。
    let appName: String

    init(contentsOf url: URL) throws {
        // 重新从 0 开始编号，下面按偏移取字节才不会错位。
        guard let data = try? Data(contentsOf: url) else { throw UpdateError.badArchive }
        try self.init(Data(data))
    }

    init(_ data: Data) throws {
        bytes = data
        let (count, offset, end) = try Self.findDirectory(in: data)
        guard (1...Self.maximumEntries).contains(count) else { throw UpdateError.badArchive }

        var entries: [Entry] = []
        var seen = Set<String>()
        var apps = Set<String>()
        var total = 0
        var cursor = offset
        for _ in 0..<count {
            let (entry, next) = try Self.readEntry(in: data, at: cursor, end: end)
            cursor = next
            let parts = try Self.checkedComponents(of: entry.path)
            if parts[0] == "__MACOSX" { continue }
            // 磁盘默认不分大小写，A 和 a 会写到同一个文件上。
            guard seen.insert(parts.joined(separator: "/").lowercased()).inserted else { throw UpdateError.badArchive }
            guard parts[0].hasSuffix(".app"), parts.count > 1 || entry.isDirectory,
                  !parts.dropFirst().contains(where: { $0.lowercased().hasSuffix(".app") }) else { throw UpdateError.badArchive }
            apps.insert(parts[0])
            total += entry.size
            guard total <= Self.maximumTotalSize else { throw UpdateError.badArchive }
            entries.append(entry)
        }
        guard cursor == end, apps.count == 1, let app = apps.first else { throw UpdateError.badArchive }
        self.entries = entries
        appName = app
    }

    /// 解到 directory（要求是刚建的空目录），返回里面那个 .app。
    func extract(to directory: URL) throws -> URL {
        let files = FileManager.default
        guard try files.contentsOfDirectory(atPath: directory.path).isEmpty else { throw UpdateError.badArchive }
        for entry in entries {
            let target = directory.appending(path: entry.path)
            if entry.isDirectory {
                try files.createDirectory(at: target, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o755])
                continue
            }
            try files.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true,
                                      attributes: [.posixPermissions: 0o755])
            try contents(of: entry).write(to: target, options: .withoutOverwriting)
            try files.setAttributes([.posixPermissions: entry.isExecutable ? 0o755 : 0o644], ofItemAtPath: target.path)
        }
        let app = directory.appending(path: appName, directoryHint: .isDirectory)
        try Self.checkTree(app)
        return app
    }

    /// 解出来的东西再查一遍：只能有普通文件和文件夹，没有符号链接，也没有指向别处的硬链接。
    static func checkTree(_ root: URL) throws {
        var stack = [root.path]
        while let path = stack.popLast() {
            var info = stat()
            guard lstat(path, &info) == 0 else { throw UpdateError.badArchive }
            switch info.st_mode & S_IFMT {
            case S_IFDIR: stack += try FileManager.default.contentsOfDirectory(atPath: path).map { "\(path)/\($0)" }
            case S_IFREG where info.st_nlink == 1: continue
            default: throw UpdateError.badArchive
            }
        }
    }

    // MARK: - 读 zip 结构

    /// 找到结尾记录，返回目录的条目数、起点和终点。
    private static func findDirectory(in data: Data) throws -> (count: Int, start: Int, end: Int) {
        // 结尾记录 22 字节，后面最多跟 65535 字节的注释。
        guard data.count >= 22 else { throw UpdateError.badArchive }
        for position in stride(from: data.count - 22, through: max(0, data.count - 22 - 65535), by: -1)
        where data.u32(position) == 0x0605_4b50 && position + 22 + data.u16(position + 20) == data.count {
            let count = data.u16(position + 10), size = data.u32(position + 12), start = data.u32(position + 16)
            // 分卷和 zip64 不收（0xFFFF、0xFFFFFFFF 是 zip64 的记号）。
            guard data.u16(position + 4) == 0, data.u16(position + 6) == 0, data.u16(position + 8) == count,
                  count != 0xFFFF, start != 0xFFFF_FFFF, start + size == position else { throw UpdateError.badArchive }
            return (count, start, position)
        }
        throw UpdateError.badArchive
    }

    private static func readEntry(in data: Data, at offset: Int, end: Int) throws -> (Entry, next: Int) {
        guard offset + 46 <= end, data.u32(offset) == 0x0201_4b50 else { throw UpdateError.badArchive }
        let flags = data.u16(offset + 8), method = data.u16(offset + 10)
        let compressed = data.u32(offset + 20), size = data.u32(offset + 24)
        let nameLength = data.u16(offset + 28)
        let next = offset + 46 + nameLength + data.u16(offset + 30) + data.u16(offset + 32)
        let mode = data.u32(offset + 38) >> 16
        let headerOffset = data.u32(offset + 42)
        guard next <= end, flags & 0x1 == 0, method == 0 || method == 8,
              compressed != 0xFFFF_FFFF, size != 0xFFFF_FFFF, headerOffset != 0xFFFF_FFFF,
              let name = String(data: data[(offset + 46)..<(offset + 46 + nameLength)], encoding: .utf8)
        else { throw UpdateError.badArchive }

        let isDirectory: Bool
        switch mode & Int(S_IFMT) {
        case Int(S_IFDIR): isDirectory = true
        case Int(S_IFREG): isDirectory = false
        case 0: isDirectory = name.hasSuffix("/")
        default: throw UpdateError.badArchive // 符号链接、设备文件……
        }
        guard isDirectory == name.hasSuffix("/"), !isDirectory || size == 0 else { throw UpdateError.badArchive }
        return (Entry(path: name, isDirectory: isDirectory, isExecutable: mode & 0o111 != 0, isDeflated: method == 8,
                      compressedSize: compressed, size: size, headerOffset: headerOffset), next)
    }

    private static func checkedComponents(of path: String) throws -> [String] {
        let trimmed = path.hasSuffix("/") ? String(path.dropLast()) : path
        let parts = trimmed.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard !parts.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." }),
              !path.contains("\\"), !path.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F })
        else { throw UpdateError.badArchive }
        return parts
    }

    private func contents(of entry: Entry) throws -> Data {
        let start = entry.headerOffset
        guard start + 30 <= bytes.count, bytes.u32(start) == 0x0403_4b50 else { throw UpdateError.badArchive }
        let nameEnd = start + 30 + bytes.u16(start + 26)
        let dataStart = nameEnd + bytes.u16(start + 28)
        // 文件头里的名字要和目录里的一样，不然查的是一个名字、写的是另一个。
        guard dataStart + entry.compressedSize <= bytes.count,
              bytes[(start + 30)..<nameEnd].elementsEqual(entry.path.utf8) else { throw UpdateError.badArchive }
        let packed = bytes[dataStart..<(dataStart + entry.compressedSize)]
        guard entry.isDeflated else {
            guard entry.compressedSize == entry.size else { throw UpdateError.badArchive }
            return Data(packed)
        }
        guard !packed.isEmpty else {
            guard entry.size == 0 else { throw UpdateError.badArchive }
            return Data()
        }
        // 多给一个字节：解出来比说好的长也看得出来。
        var output = Data(count: entry.size + 1)
        let written = output.withUnsafeMutableBytes { target in
            packed.withUnsafeBytes { source in
                compression_decode_buffer(target.bindMemory(to: UInt8.self).baseAddress!, entry.size + 1,
                                          source.bindMemory(to: UInt8.self).baseAddress!, packed.count,
                                          nil, COMPRESSION_ZLIB)
            }
        }
        guard written == entry.size else { throw UpdateError.badArchive }
        return output.prefix(entry.size)
    }
}

private extension Data {
    /// 小端整数。调用前都查过没越界；下标从 0 开始。
    func u16(_ offset: Int) -> Int { Int(self[offset]) | Int(self[offset + 1]) << 8 }
    func u32(_ offset: Int) -> Int { u16(offset) | u16(offset + 2) << 16 }
}
