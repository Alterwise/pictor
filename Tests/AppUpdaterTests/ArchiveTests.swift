@testable import AppUpdater
import Foundation
import Testing

@Suite("解压")
struct ArchiveTests {
    let workspace: Workspace
    init() throws { workspace = try Workspace() }

    private func result(_ build: (inout ZipBuilder) -> Void) -> UpdateError? {
        var zip = ZipBuilder()
        zip.add("Test.app/", mode: 0o040755)
        build(&zip)
        return thrown {
            _ = try ZipArchive(zip.finish()).extract(to: workspace.directory(UUID().uuidString))
        }
    }

    @Test("ditto 打的包解出来和原来一样，签名还对，执行权限还在")
    func roundTrip() throws {
        let app = try TestApp.make(at: workspace.url.appending(path: "Test.app"), version: "1.0")
        let archive = try TestApp.zip(app, to: workspace.url.appending(path: "a.zip"))
        let extracted = try ZipArchive(contentsOf: archive).extract(to: workspace.directory("out"))
        #expect(extracted.lastPathComponent == "Test.app")
        #expect(try run("/usr/bin/codesign", ["--verify", "--strict", extracted.path]) == 0)
        #expect(try run("/usr/bin/diff", ["-r", app.path, extracted.path]) == 0)
        #expect(FileManager.default.isExecutableFile(atPath: extracted.path + "/Contents/MacOS/Test"))
        #expect(try FileManager.default.contentsOfDirectory(atPath: workspace.url.path + "/out") == ["Test.app"])
    }

    @Test("正常的条目能解（对照组，确认下面的失败不是别的原因）")
    func plain() { #expect(result { $0.add("Test.app/a", Data("x".utf8)) } == nil) }

    @Test("想写到外面去的路径：不收", arguments: [
        "Test.app/../../evil", "../evil", "/tmp/evil", "Test.app/./a", "Test.app//a", "Test.app/a\\..\\b", "Test.app/a\0b", "Test.app/..",
    ])
    func traversal(_ path: String) { #expect(result { $0.add(path, Data("x".utf8)) } == .badArchive) }

    @Test("符号链接、设备文件：不收", arguments: [0o120777, 0o020644, 0o010644, 0o140644])
    func specialFiles(_ mode: Int) {
        #expect(result { $0.add("Test.app/link", Data("/etc/hosts".utf8), mode: mode) } == .badArchive)
    }

    @Test("真的用 zip -y 打进去的符号链接：不收")
    func realSymlink() throws {
        let app = try TestApp.make(at: workspace.url.appending(path: "Test.app"), version: "1.0")
        try FileManager.default.createSymbolicLink(atPath: app.path + "/Contents/link", withDestinationPath: "/etc/hosts")
        let archive = try TestApp.zip(app, to: workspace.url.appending(path: "a.zip"))
        #expect(thrown { _ = try ZipArchive(contentsOf: archive) } == .badArchive)
    }

    @Test("两个 .app、里面还套着 .app、顶层有别的文件、没有 .app：不收")
    func onlyOneApp() {
        #expect(result { $0.add("Other.app/a", Data("x".utf8)) } == .badArchive)
        #expect(result { $0.add("Test.app/Contents/Inner.app/a", Data("x".utf8)) } == .badArchive)
        #expect(result { $0.add("readme.txt", Data("x".utf8)) } == .badArchive)
        var zip = ZipBuilder()
        zip.add("__MACOSX/a", Data("x".utf8))
        let data = zip.finish()
        #expect(thrown { _ = try ZipArchive(data) } == .badArchive)
    }

    @Test("重名（不分大小写）、两处名字不一样、加密：不收")
    func inconsistent() {
        #expect(result { $0.add("Test.app/a"); $0.add("Test.app/A") } == .badArchive)
        #expect(result { $0.add("Test.app/a", localName: "Test.app/b") } == .badArchive)
        #expect(result { $0.add("Test.app/a", flags: 1) } == .badArchive)
    }

    @Test("压缩过的条目能解；解压后大小和写的不一样：不收")
    func deflated() throws {
        func result(_ claimed: Int?) throws -> UpdateError? {
            var zip = ZipBuilder()
            zip.add("Test.app/", mode: 0o040755)
            try zip.add(deflated: "Test.app/a", Data(repeating: 7, count: 5000), claiming: claimed)
            return thrown { _ = try ZipArchive(zip.finish()).extract(to: workspace.directory(UUID().uuidString)) }
        }
        #expect(try result(nil) == nil)
        for claimed in [0, 1, 4999, 5001, 50_000] { #expect(try result(claimed) == .badArchive) }
    }

    @Test("截断的、不是 zip 的：不收，也不崩")
    func damaged() throws {
        var zip = ZipBuilder()
        zip.add("Test.app/a", Data("hello".utf8))
        try zip.add(deflated: "Test.app/b", Data("hello hello hello".utf8))
        let whole = zip.finish()
        for length in 0..<whole.count {
            #expect(thrown { _ = try ZipArchive(Data(whole.prefix(length))) } == .badArchive)
        }
        // 随便改哪个字节都不能崩；解得开的，内容由外面的 SHA-256 把关。
        for index in whole.indices {
            var broken = whole
            broken[index] ^= 0xFF
            _ = thrown { _ = try ZipArchive(broken).extract(to: workspace.directory("d\(index)")) }
        }
    }
}

@Suite("新版 App 的检查")
struct BundleCheckTests {
    let workspace: Workspace
    let current: SigningIdentity
    init() throws {
        workspace = try Workspace()
        current = try SigningIdentity(of: TestApp.make(at: workspace.url.appending(path: "Current.app"), version: "1.0"))
    }

    private func manifest(_ version: String = "1.1", id: String = TestApp.id) -> UpdateManifest {
        UpdateManifest(bundleIdentifier: id, version: version, size: 1, sha256: "", minimumSystemVersion: "14.0", notes: [:])
    }
    private func app(_ version: String = "1.1", id: String = TestApp.id, requirementID: String? = nil, minimum: String = "14.0") throws -> URL {
        try TestApp.make(at: workspace.url.appending(path: "New.app"), version: version, id: id, requirementID: requirementID, minimum: minimum)
    }

    @Test("同一个 App 的新版：通过") func valid() throws {
        let app = try app()
        #expect(thrown { try BundleCheck.verify(app, matches: manifest(), current: current) } == nil)
    }
    @Test("Bundle ID 不是这个 App 的") func wrongID() throws {
        let app = try app(id: "io.github.example.other")
        #expect(thrown { try BundleCheck.verify(app, matches: manifest(), current: current) } == .wrongApp)
    }
    @Test("Info.plist 里写对了，但签名的指定要求是别人的") func wrongRequirement() throws {
        let app = try app(requirementID: "io.github.example.other")
        #expect(thrown { try BundleCheck.verify(app, matches: manifest(), current: current) } == .badBundle)
    }
    @Test("包里的版本、最低系统和说明里写的不一样") func mismatch() throws {
        let app = try app("1.2")
        #expect(thrown { try BundleCheck.verify(app, matches: manifest(), current: current) } == .badBundle)
        #expect(thrown { try BundleCheck.verify(app, matches: manifest("1.2"), current: current) } == nil)
    }
    @Test("签名以后改过文件、加过文件、删掉签名") func tampered() throws {
        for (index, change) in ["echo x >> Contents/Resources/note.txt", "echo x > Contents/Resources/new.txt", "rm -r Contents/_CodeSignature"].enumerated() {
            let app = try TestApp.make(at: workspace.url.appending(path: "T\(index).app"), version: "1.1")
            #expect(try run("/bin/sh", ["-c", "cd \"$1\" && \(change)", "sh", app.path]) == 0)
            #expect(thrown { try BundleCheck.verify(app, matches: manifest(), current: current) } == .badBundle)
        }
    }
    @Test("不支持这台 Mac 的芯片") func architecture() throws {
        #if arch(arm64)
        let other = "x86_64"
        #else
        let other = "arm64e"
        #endif
        let app = try TestApp.make(at: workspace.url.appending(path: "New.app"), version: "1.1", thin: other)
        #expect(thrown { try BundleCheck.verify(app, matches: manifest(), current: current) } == .badBundle)
    }
    @Test("里面有符号链接") func symlink() throws {
        let app = try app()
        try FileManager.default.createSymbolicLink(atPath: app.path + "/Contents/Resources/link", withDestinationPath: "/etc/hosts")
        #expect(thrown { try BundleCheck.verify(app, matches: manifest(), current: current) } == .badArchive)
    }
}

@Suite("替换和回退")
struct BundleSwapTests {
    let workspace: Workspace
    let old: URL, new: URL
    init() throws {
        workspace = try Workspace()
        old = try workspace.directory("Applications/Test.app")
        new = try workspace.directory("staging/Test.app")
        try Data("old".utf8).write(to: old.appending(path: "v"))
        try Data("new".utf8).write(to: new.appending(path: "v"))
    }
    private func version(_ app: URL) -> String? { try? String(contentsOf: app.appending(path: "v"), encoding: .utf8) }
    private var intact: Bool {
        version(old) == "old" && version(new) == "new"
            && (try? FileManager.default.contentsOfDirectory(atPath: workspace.url.path + "/staging")) == ["Test.app"]
    }

    @Test("换上新版，旧版留在临时目录里") func install() throws {
        try BundleSwap().install(new, over: old) { #expect(version($0) == "new") }
        #expect(version(old) == "new" && version(new) == "old")
    }
    @Test("换上以后检查不过：恢复旧版") func verifyFails() {
        #expect(thrown { try BundleSwap().install(new, over: old) { _ in throw UpdateError.badBundle } } == .badBundle)
        #expect(intact)
    }
    @Test("新版不见了：旧版不动") func missing() throws {
        try FileManager.default.removeItem(at: new)
        #expect(thrown { try BundleSwap().install(new, over: old) { _ in } } == .replaceFailed)
        #expect(version(old) == "old")
    }
    @Test("磁盘不支持一步互换：分三步，结果一样") func fallback() throws {
        var swap = BundleSwap()
        swap.rename = { from, to, flags in flags != 0 ? ENOTSUP : Foundation.rename(from, to) == 0 ? 0 : errno }
        try swap.install(new, over: old) { _ in }
        #expect(version(old) == "new" && version(new) == "old")
    }
    @Test("分三步时第几步失败，都恢复成原样", arguments: 1...3) func fallbackFails(_ failing: Int) {
        var step = 0
        var swap = BundleSwap()
        swap.rename = { from, to, flags in
            if flags != 0 { return ENOTSUP }
            step += 1
            if step == failing { return EACCES }
            return Foundation.rename(from, to) == 0 ? 0 : errno
        }
        #expect(thrown { try swap.install(new, over: old) { _ in } } == .replaceFailed)
        #expect(intact)
    }
    @Test("第二步失败，旧版也放不回去：说清楚，旧版还留着") func restoreFails() throws {
        var step = 0
        var swap = BundleSwap()
        swap.rename = { from, to, flags in
            if flags != 0 { return ENOTSUP }
            step += 1
            return step > 1 ? EACCES : Foundation.rename(from, to) == 0 ? 0 : errno
        }
        #expect(thrown { try swap.install(new, over: old) { _ in } } == .restoreFailed)
        let staging = workspace.url.appending(path: "staging")
        #expect(try FileManager.default.contentsOfDirectory(at: staging, includingPropertiesForKeys: nil).compactMap(version).sorted() == ["new", "old"])
    }
    @Test("换上以后检查不过，又换不回去：说清楚") func undoFails() {
        var calls = 0
        var swap = BundleSwap()
        swap.rename = { from, to, flags in
            calls += 1
            return calls > 1 ? EACCES : renamex_np(from, to, flags) == 0 ? 0 : errno
        }
        #expect(thrown { try swap.install(new, over: old) { _ in throw UpdateError.badBundle } } == .restoreFailed)
        #expect(version(new) == "old")
    }
    @Test("能不能原地替换：系统挪到随机位置的、没有写权限的、符号链接，都不行") func location() throws {
        let app = try TestApp.make(at: workspace.url.appending(path: "Applications/Real.app"), version: "1.0")
        #expect(BundleSwap.canReplace(app))
        let moved = try TestApp.make(at: workspace.directory("AppTranslocation/X/d").appending(path: "Real.app"), version: "1.0")
        #expect(!BundleSwap.canReplace(moved))
        let link = workspace.url.appending(path: "Link.app")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: app)
        #expect(!BundleSwap.canReplace(link))
        #expect(!BundleSwap.canReplace(URL(filePath: "/System/Applications/Calculator.app")))
        let parent = app.deletingLastPathComponent().path
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: parent)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: parent) }
        #expect(!BundleSwap.canReplace(app))
    }
}
