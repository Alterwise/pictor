@testable import AppUpdater
import AppKit
import CryptoKit
import Foundation
import Testing

/// 不显示窗口，只记下该不该显示。
@MainActor
private final class FakeWindow: UpdatePresenting {
    var isVisible = false
    var shows = 0
    func show(activating: Bool) { isVisible = true; shows += 1 }
    func close() { isVisible = false }
}

@MainActor
// 都在主线程上跑，做测试 App 时要等签名，一起跑会互相堵住。
@Suite("检查和安装的过程", .serialized)
struct ControllerTests {
    private static let manifestPath = "/o/app/releases/latest/download/update.json"
    private let workspace: Workspace
    private let key = Curve25519.Signing.PrivateKey()
    private let server: FakeServer
    private let app: URL
    /// 写成完整路径，设置文件就放在测试的临时目录里，不留在用户的偏好设置目录。
    private let suite: String
    private let defaults: UserDefaults
    private let updates: UpdateController
    private let window = FakeWindow()

    init() async throws {
        workspace = try Workspace()
        server = try await FakeServer([:])
        app = try TestApp.make(at: workspace.directory("Applications").appending(path: "Test.app"), version: "1.0")
        suite = workspace.url.appending(path: "defaults").path
        defaults = try #require(UserDefaults(suiteName: suite))
        updates = UpdateController(
            options: UpdateOptions(source: UpdateSource(testBase: server.base, repository: "o/app", assetName: "Test"),
                                   publicKeys: [publicKey(key)], checksByDefault: true, installsWithoutAsking: false),
            localization: UpdateLocalization(text: { $0 }, isChinese: { false }),
            bundle: try #require(Bundle(url: app)), defaults: defaults)
        updates.window = window
    }

    private func offer(_ version: String, minimum: String = "14.0") throws {
        let manifest = UpdateManifest(bundleIdentifier: TestApp.id, version: version, size: 10, sha256: String(repeating: "0", count: 64),
                                      minimumSystemVersion: minimum, notes: [:])
        server.reply(to: Self.manifestPath, with: .ok(try SignedManifest.sign(manifest, with: [key])))
    }

    private func wait(_ seconds: Double = 20, until done: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while !done() {
            guard Date() < deadline else { return false }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return true
    }

    /// 已经查到 1.1，这时又有一次自动检查卡在半路。
    private func offerThenHang() async throws {
        try offer("1.1")
        updates.check(manually: false)
        #expect(await wait { updates.phase == .available && window.isVisible })
        server.reply(to: Self.manifestPath, with: .silent)
        updates.check(manually: false)
        #expect(await wait { server.requests.count == 2 })
    }

    @Test("自动检查还没回来时点「更新」：马上开始下载") func installDuringCheck() async throws {
        defer { defaults.removePersistentDomain(forName: suite) }
        try await offerThenHang()
        server.reply(to: "/o/app/releases/download/v1.1/Test-1.1.zip", with: .silent)
        updates.install()
        #expect(updates.phase == .downloading(0))
        #expect(await wait { server.requests.last?.contains("Test-1.1.zip") == true })
        updates.close()
        #expect(updates.phase == .available)
    }

    @Test("自动检查还没回来时关窗口：新版还留在菜单里") func closeDuringCheck() async throws {
        defer { defaults.removePersistentDomain(forName: suite) }
        try await offerThenHang()
        updates.close()
        try await Task.sleep(for: .milliseconds(200))
        #expect(updates.phase == .available)
        #expect(updates.availableVersion == "1.1")
    }

    @Test("取消后马上再查：能查完，不会一直停在「正在检查」") func checkAgainAfterCancel() async throws {
        defer { defaults.removePersistentDomain(forName: suite) }
        server.reply(to: Self.manifestPath, with: .silent)
        updates.checkNow()
        #expect(await wait { server.requests.count == 1 })
        updates.close()
        #expect(updates.phase == .idle)
        try offer("1.0")
        updates.checkNow()
        #expect(await wait { updates.phase == .upToDate })
    }

    @Test("系统太旧装不了的版本：说明原因，菜单里不写「更新到」") func needsNewerSystem() async throws {
        defer { defaults.removePersistentDomain(forName: suite) }
        try offer("1.1", minimum: "99.0")
        updates.checkNow()
        #expect(await wait { updates.phase == .failed(.needsNewerSystem) })
        updates.close()
        #expect(updates.availableVersion == nil)
        #expect(updates.phase == .idle)
    }

    @Test("提示系统太旧的窗口还开着，又查了一次没查成：菜单里也不写「更新到」") func needsNewerSystemThenFails() async throws {
        defer { defaults.removePersistentDomain(forName: suite) }
        try offer("1.1", minimum: "99.0")
        updates.checkNow()
        #expect(await wait { updates.phase == .failed(.needsNewerSystem) })
        server.reply(to: Self.manifestPath, with: .status(500))
        updates.checkNow()
        #expect(await wait { updates.phase == .checkFailed(.server) })
        updates.close()
        #expect(updates.availableVersion == nil && updates.phase == .idle)
    }

    @Test("点过「以后再说」，手动检查会重新去问，拿到更新的版本") func checksAgain() async throws {
        defer { defaults.removePersistentDomain(forName: suite) }
        try offer("1.1")
        updates.checkNow()
        #expect(await wait { updates.phase == .available })
        updates.close()
        try offer("1.2")
        updates.checkNow()
        #expect(await wait { updates.phase == .available && updates.offer?.version == "1.2" })
    }

    @Test("跳过的版本自动检查不再提示，手动检查还能看到") func skipped() async throws {
        defer { defaults.removePersistentDomain(forName: suite) }
        try offer("1.1")
        updates.checkNow()
        #expect(await wait { updates.phase == .available })
        updates.skip()
        updates.check(manually: false)
        #expect(await wait { server.requests.count == 2 && updates.isIdle })
        #expect(updates.phase == .idle && !window.isVisible && updates.availableVersion == nil)
        updates.checkNow()
        #expect(await wait { updates.phase == .available })
    }

    @Test("自动检查失败：不提示，算查过了；连不上网的不算") func silentFailure() async throws {
        defer { defaults.removePersistentDomain(forName: suite) }
        server.reply(to: Self.manifestPath, with: .status(500))
        updates.check(manually: false)
        #expect(await wait { updates.isIdle })
        #expect(updates.phase == .idle && !window.isVisible)
        #expect(UpdateStore(defaults: defaults).lastCheck != nil)

        UpdateStore(defaults: defaults).lastCheck = nil
        let offline = UpdateController(
            options: UpdateOptions(source: UpdateSource(testBase: URL(string: "http://127.0.0.1:9")!, repository: "o/app", assetName: "Test"),
                                   publicKeys: [], checksByDefault: true, installsWithoutAsking: false),
            localization: updates.localization, bundle: try #require(Bundle(url: app)), defaults: defaults)
        offline.window = window
        offline.check(manually: false)
        #expect(await wait { offline.isIdle })
        #expect(UpdateStore(defaults: defaults).lastCheck == nil)
    }

    @Test("查到新版、恢复旧版时用户正忙：等他忙完再弹窗", arguments: [true, false]) func waitsForUser(_ restored: Bool) async throws {
        defer { defaults.removePersistentDomain(forName: suite) }
        var busy = true
        updates.isBusy = { busy }
        if restored {
            UpdateStore(defaults: defaults).pendingVersion = "1.1"
            updates.start()
        } else {
            try offer("1.1")
            updates.check(manually: false)
        }
        #expect(await wait { updates.phase == (restored ? .failed(.launchFailed) : .available) })
        try await Task.sleep(for: .milliseconds(300))
        #expect(!window.isVisible)
        busy = false
        #expect(await wait { window.isVisible })
    }

    @Test("重新检查没查成、被取消：以前查到的新版还在", arguments: [true, false]) func keepsOffer(_ cancelled: Bool) async throws {
        defer { defaults.removePersistentDomain(forName: suite) }
        try offer("1.1")
        updates.checkNow()
        #expect(await wait { updates.phase == .available })
        updates.close()
        server.reply(to: Self.manifestPath, with: cancelled ? .silent : .status(500))
        updates.checkNow()
        #expect(await wait { cancelled ? server.requests.count == 2 : updates.phase == .checkFailed(.server) })
        updates.close()
        #expect(updates.phase == .available && updates.availableVersion == "1.1")
    }

    @Test("用户忙的时候自己看过、关掉了：忙完不再弹一次") func doesNotRepeat() async throws {
        defer { defaults.removePersistentDomain(forName: suite) }
        var busy = true
        updates.isBusy = { busy }
        try offer("1.1")
        updates.check(manually: false)
        #expect(await wait { updates.phase == .available })
        updates.checkNow()
        #expect(await wait { updates.phase == .available && updates.isIdle })
        updates.close()
        let shows = window.shows
        busy = false
        try await Task.sleep(for: .seconds(1.5))
        #expect(window.shows == shows && !window.isVisible)
    }

    /// 能真的下载、解压、通过检查的新版。
    private func publish(_ version: String) throws {
        let new = try TestApp.make(at: workspace.directory("new").appending(path: "Test.app"), version: version)
        let archive = try TestApp.zip(new, to: workspace.url.appending(path: "a.zip"))
        server.reply(to: Self.manifestPath, with: .ok(try SignedManifest.sign(TestApp.manifest(for: archive, version: version), with: [key])))
        server.reply(to: "/o/app/releases/download/v\(version)/Test-\(version).zip", with: .ok(try Data(contentsOf: archive)))
    }

    @Test("等用户忙完时点取消，主线程正好卡了一下：不会停在「等你忙完」") func cancelWhileWaiting() async throws {
        defer { defaults.removePersistentDomain(forName: suite) }
        try publish("1.1")
        updates.launchHelper = { _ in nil }
        updates.isBusy = { true }
        updates.checkNow()
        #expect(await wait { updates.phase == .available })
        updates.install()
        #expect(await wait { updates.phase == .waiting })
        try await Task.sleep(for: .milliseconds(100))
        blockMainThread(1.3) // 那一秒的等待到点了，任务还没轮到
        updates.close()
        try await Task.sleep(for: .milliseconds(300))
        #expect(updates.phase == .available && updates.isIdle)
    }

    /// 屏幕外的透明小窗口，测试时看不见。
    private func hiddenWindow() -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: -20000, y: -20000, width: 20, height: 20), styleMask: .borderless, backing: .buffered, defer: false)
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        window.isReleasedWhenClosed = false
        return window
    }

    @Test("开着附在窗口上的对话框也算忙（这时系统不让退出）：不弹窗、不换文件，关掉以后才动") func waitsForSheet() async throws {
        defer { defaults.removePersistentDomain(forName: suite) }
        NSApplication.shared.setActivationPolicy(.prohibited)
        let parent = hiddenWindow(), sheet = hiddenWindow()
        parent.orderBack(nil)
        parent.beginSheet(sheet) { _ in }
        defer { parent.orderOut(nil) }
        #expect(parent.attachedSheet != nil && NSApp.modalWindow == nil)
        try publish("1.1")
        var renames = 0
        updates.swap.rename = { _, _, _ in renames += 1; return EACCES } // 到换文件这一步就停，不真的退出
        updates.launchHelper = { _ in nil }
        updates.check(manually: false)
        #expect(await wait { updates.phase == .available })
        try await Task.sleep(for: .milliseconds(300))
        #expect(!window.isVisible)
        updates.install()
        #expect(await wait { updates.phase == .waiting })
        #expect(renames == 0)
        parent.endSheet(sheet)
        #expect(await wait { renames == 1 })
    }

    @Test("助手中途没了：不换文件") func helperDied() async throws {
        defer { defaults.removePersistentDomain(forName: suite) }
        try publish("1.1")
        var renames = 0
        updates.swap.rename = { _, _, _ in renames += 1; return EACCES }
        updates.launchHelper = { _ in
            let process = Process()
            process.executableURL = URL(filePath: "/usr/bin/true")
            try process.run()
            process.waitUntilExit()
            return process
        }
        updates.checkNow()
        #expect(await wait { updates.phase == .available })
        updates.install()
        #expect(await wait { updates.phase == .failed(.replaceFailed) })
        #expect(renames == 0)
    }

    @Test("动文件之前先记下要换到哪个版本，没换成就清掉") func recordsBeforeSwapping() async throws {
        defer { defaults.removePersistentDomain(forName: suite) }
        try publish("1.1")
        var recorded: String?
        updates.swap.rename = { _, _, _ in recorded = UpdateStore(defaults: defaults).pendingVersion; return EACCES }
        updates.launchHelper = { _ in nil }
        updates.checkNow()
        #expect(await wait { updates.phase == .available })
        updates.install()
        #expect(await wait { updates.phase == .failed(.replaceFailed) })
        #expect(recorded == "1.1")
        #expect(UpdateStore(defaults: defaults).pendingVersion == nil)
    }

    @Test("旧版放不回去：临时目录留着，旧版还在里面；别的失败都清掉", arguments: [true, false]) func keepsOldVersion(_ stranded: Bool) async throws {
        defer { defaults.removePersistentDomain(forName: suite) }
        try publish("1.1")
        var step = 0
        var parked = ""
        updates.swap.rename = { from, to, flags in
            if flags != 0 { return ENOTSUP }
            step += 1
            if step == 1 { parked = to }
            return step == 2 || (stranded && step > 2) ? EACCES : Foundation.rename(from, to) == 0 ? 0 : errno
        }
        updates.launchHelper = { _ in nil }
        updates.checkNow()
        #expect(await wait { updates.phase == .available })
        updates.install()
        #expect(await wait { updates.phase == .failed(stranded ? .restoreFailed : .replaceFailed) })
        #expect(FileManager.default.fileExists(atPath: parked) == stranded)
        #expect(FileManager.default.fileExists(atPath: app.path) == !stranded)
        let temporary = URL(filePath: parked).deletingLastPathComponent().deletingLastPathComponent()
        #expect(FileManager.default.fileExists(atPath: temporary.path) == stranded)
        if stranded { try? FileManager.default.removeItem(at: temporary) }
    }
}

private func blockMainThread(_ seconds: Double) { usleep(UInt32(seconds * 1_000_000)) }
