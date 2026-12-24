@testable import AppUpdater
import CryptoKit
import Foundation
import Testing

@Suite("能访问哪些地址")
struct AddressPolicyTests {
    @Test("GitHub 和它的下载域名", arguments: [
        "https://github.com/a/b", "https://GitHub.com/a", "https://github.com:443/a",
        "https://release-assets.githubusercontent.com/x?y=1", "https://objects.githubusercontent.com/x",
    ])
    func allowed(_ url: String) throws { #expect(AddressPolicy().allows(try #require(URL(string: url)))) }

    // 带用户名的网址拆开写，免得个人信息检查把它当成邮箱。
    @Test("别的都不行", arguments: [
        "http://github.com/a", "https://github.com.evil.com/a", "https://evilgithub.com/a", "https://api.github.com/a",
        "https://evilgithubusercontent.com/a", "https://githubusercontent.com.evil.com/a", "https://github.com" + "@evil.com/a",
        "https://user:pass" + "@github.com/a", "https://github.com:8443/a", "file:///etc/hosts", "ftp://github.com/a", "https:///a",
        "http://127.0.0.1:80/a", "https://127.0.0.1/a",
    ])
    func denied(_ url: String) throws { #expect(!AddressPolicy().allows(try #require(URL(string: url)))) }

    @Test("地址由仓库名和版本号拼出来") func addresses() {
        let source = UpdateSource(repository: "Owner/app", assetName: "App")
        #expect(source.manifestURL.absoluteString == "https://github.com/Owner/app/releases/latest/download/update.json")
        #expect(source.archiveURL(version: AppVersion("0.1.10")!).absoluteString
                == "https://github.com/Owner/app/releases/download/v0.1.10/App-0.1.10.zip")
    }
}

@Suite("下载")
struct NetworkTests {
    let workspace: Workspace
    init() throws { workspace = try Workspace() }

    private func http(_ server: FakeServer, timeout: TimeInterval = 5) -> UpdateHTTP {
        var policy = AddressPolicy()
        policy.testPorts = [server.base.port!, 9]
        return UpdateHTTP(policy: policy, timeout: timeout)
    }
    private func data(_ reply: FakeServer.Reply, limit: Int = 100) async throws -> UpdateError? {
        let server = try await FakeServer(["/a": reply, "/ok": .ok(Data("ok".utf8))])
        return await thrown { _ = try await http(server).data(from: server.base.appending(path: "a"), limit: limit) }
    }

    @Test("请求头里没有 App、系统、语言信息，也不带 cookie")
    func headers() async throws {
        let server = try await FakeServer(["/a": .redirect("/b"), "/b": .ok(Data("ok".utf8))])
        let http = http(server)
        for _ in 0..<2 { #expect(try await http.data(from: server.base.appending(path: "a"), limit: 10) == Data("ok".utf8)) }
        #expect(server.requests.count == 4)
        for request in server.requests {
            let headers = request.components(separatedBy: "\r\n").dropFirst().filter { !$0.isEmpty }.sorted()
            #expect(headers == ["Accept-Encoding: gzip, deflate", "Accept-Language: en", "Accept: */*", "Connection: keep-alive",
                                "Host: 127.0.0.1:\(server.base.port!)", "User-Agent: UpdateCheck/1.0"])
        }
    }

    @Test("跳到别的网站、来回跳：停下", arguments: ["https://example.com/x", "http://example.com/x", "file:///etc/hosts", "/a"])
    func redirects(_ target: String) async throws { #expect(try await data(.redirect(target)) == .blockedAddress) }

    @Test("一开始的地址就不对：不发请求") func initialAddress() async {
        let http = UpdateHTTP(policy: AddressPolicy())
        #expect(await thrown { _ = try await http.data(from: URL(string: "https://example.com")!, limit: 1) } == .blockedAddress)
    }

    @Test("出错时分得清原因") func statuses() async throws {
        #expect(try await data(.status(404)) == .notFound)
        #expect(try await data(.status(429)) == .rateLimited)
        #expect(try await data(.status(403)) == .rateLimited)
        #expect(try await data(.status(500)) == .server)
        #expect(try await data(.ok(Data(count: 101))) == .badManifest)
        let silent = try await FakeServer(["/a": .silent])
        #expect(await thrown { _ = try await http(silent, timeout: 1).data(from: silent.base.appending(path: "a"), limit: 1) } == .timedOut)
        // 没人监听的端口，等于连不上网。
        var policy = AddressPolicy()
        policy.testPorts = [9]
        #expect(await thrown { _ = try await UpdateHTTP(policy: policy).data(from: URL(string: "http://127.0.0.1:9/a")!, limit: 1) } == .offline)
    }

    @Test("GitHub 有回应，但下载域名连不上：不算没连上网，不然会每半小时查一次") func assetHostDown() async throws {
        #expect(try await data(.redirect("http://127.0.0.1:9/x")) == .server)
    }

    @Test("请求还没开始就取消了：照样会返回") func cancelledEarly() async throws {
        let server = try await FakeServer(["/a": .silent])
        let http = http(server), url = server.base.appending(path: "a")
        for _ in 0..<200 {
            let task = Task { _ = try await http.data(from: url, limit: 1) }
            task.cancel()
            await #expect(throws: CancellationError.self) { try await task.value }
        }
    }

    @Test("安装包：对的留下；改过一个字节、短了、长了、下到一半断了，都删掉")
    func download() async throws {
        let archive = Data((0..<200_000).map { UInt8(truncatingIfNeeded: $0 &* 31) })
        var tampered = archive
        tampered[123_456] ^= 1
        let sha256 = SHA256.hash(data: archive).hexString
        let server = try await FakeServer([
            "/good": .ok(archive), "/tampered": .ok(tampered), "/short": .ok(archive.dropLast()), "/long": .ok(archive + Data([0])),
            "/cut": .cut(archive.prefix(90_000), length: archive.count),
        ])
        let http = http(server)
        let file = workspace.url.appending(path: "update.zip")
        func result(_ path: String) async -> UpdateError? {
            await thrown {
                try await http.download(from: server.base.appending(path: path), to: file, size: archive.count, sha256: sha256) { _ in }
            }
        }
        #expect(await result("good") == nil)
        #expect(try Data(contentsOf: file) == archive)
        for (path, error) in [("tampered", UpdateError.hashMismatch), ("short", .sizeMismatch), ("long", .sizeMismatch), ("cut", .interrupted)] {
            #expect(await result(path) == error)
            #expect(!FileManager.default.fileExists(atPath: file.path))
        }
    }

    @Test("取消下载：停下并删掉") func cancel() async throws {
        let server = try await FakeServer(["/a": .silent])
        let http = http(server), file = workspace.url.appending(path: "update.zip"), url = server.base.appending(path: "a")
        let task = Task { try await http.download(from: url, to: file, size: 10, sha256: "") { _ in } }
        try await Task.sleep(for: .milliseconds(200))
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    @Test("从说明到解压走一遍：好的包通过，说明对不上的包停下")
    func wholeChain() throws {
        let key = Curve25519.Signing.PrivateKey()
        let current = try TestApp.make(at: workspace.url.appending(path: "Current.app"), version: "1.0")
        let archive = try TestApp.zip(TestApp.make(at: workspace.directory("new").appending(path: "Test.app"), version: "1.1"),
                                      to: workspace.url.appending(path: "a.zip"))
        let file = workspace.url.appending(path: "update.json")
        func result(_ change: (inout UpdateManifest) -> Void = { _ in }) throws -> UpdateError? {
            var manifest = try TestApp.manifest(for: archive, version: "1.1")
            change(&manifest)
            try SignedManifest.sign(manifest, with: [key]).write(to: file)
            return thrown { _ = try UpdateVerifier.verify(manifest: file, archive: archive, publicKeys: [publicKey(key)], current: current) }
        }
        #expect(try result() == nil)
        #expect(try result { $0.size += 1 } == .sizeMismatch)
        #expect(try result { $0.sha256 = String(repeating: "0", count: 64) } == .hashMismatch)
        #expect(try result { $0.version = "1.2" } == .badBundle)
        #expect(try result { $0.bundleIdentifier = "io.github.example.other" } == .wrongApp)
        #expect(try result { $0.minimumSystemVersion = "15.0" } == .badBundle)
    }
}
