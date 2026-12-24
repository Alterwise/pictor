@testable import AppUpdater
import CryptoKit
import Foundation
import Testing

@Suite("版本号")
struct AppVersionTests {
    @Test("按数字比，不按文字比", arguments: [("0.1.9", "0.1.10"), ("0.1.10", "0.2"), ("0.9.9", "1.0"), ("1.2", "1.2.0.1")])
    func ordering(_ low: String, _ high: String) throws {
        #expect(try #require(AppVersion(low)) < #require(AppVersion(high)))
        #expect(try !(#require(AppVersion(high)) < #require(AppVersion(low))))
    }

    @Test("末尾的 0 不影响") func trailingZeros() { #expect(AppVersion("1.2") == AppVersion("1.2.0")) }

    @Test("不是纯数字的不认", arguments: ["", "1.", ".1", "1..2", "v1.0", "1.0-beta", "-1", "1.0 ", "1.2.3.4.5", "1.1234567", "١.٢", "1/../2"])
    func invalid(_ text: String) { #expect(AppVersion(text) == nil) }
}

@Suite("更新说明的签名")
struct ManifestTests {
    let key = Curve25519.Signing.PrivateKey()
    let manifest = UpdateManifest(bundleIdentifier: TestApp.id, version: "0.2.0", size: 1000, sha256: String(repeating: "a", count: 64),
                                  minimumSystemVersion: "14.0", notes: ["en": "- New", "zh-Hans": "- 新"])

    @Test("签名对：取出来和签进去的一样")
    func valid() throws {
        #expect(try SignedManifest.open(SignedManifest.sign(manifest, with: [key]), publicKeys: [publicKey(key)]) == manifest)
    }

    @Test("别人的密钥签的、App 里没有公钥：都不认")
    func wrongKey() throws {
        let data = try SignedManifest.sign(manifest, with: [Curve25519.Signing.PrivateKey()])
        #expect(thrown { _ = try SignedManifest.open(data, publicKeys: [publicKey(key)]) } == .badSignature)
        #expect(thrown { _ = try SignedManifest.open(data, publicKeys: []) } == .badSignature)
        #expect(thrown { _ = try SignedManifest.open(data, publicKeys: ["not a key"]) } == .badSignature)
    }

    @Test("换密钥的过渡期：两把都签，只认旧的和只认新的 App 都能更新")
    func rotation() throws {
        let new = Curve25519.Signing.PrivateKey()
        let data = try SignedManifest.sign(manifest, with: [key, new])
        #expect(try SignedManifest.open(data, publicKeys: [publicKey(key)]) == manifest)
        #expect(try SignedManifest.open(data, publicKeys: [publicKey(new)]) == manifest)
    }

    @Test("内容里任何一个字节改过，签名就不对")
    func everyByteMatters() throws {
        let signed = try JSONDecoder().decode(SignedManifest.self, from: SignedManifest.sign(manifest, with: [key]))
        for index in signed.payload.indices {
            var tampered = signed
            tampered.payload[index] ^= 1
            let data = try JSONEncoder().encode(tampered)
            #expect(thrown { _ = try SignedManifest.open(data, publicKeys: [publicKey(key)]) } == .badSignature)
        }
    }

    @Test("直接签内容、没加固定前缀的签名不认")
    func contextIsRequired() throws {
        var signed = try JSONDecoder().decode(SignedManifest.self, from: SignedManifest.sign(manifest, with: [key]))
        signed.signatures = [try key.signature(for: signed.payload)]
        let data = try JSONEncoder().encode(signed)
        #expect(thrown { _ = try SignedManifest.open(data, publicKeys: [publicKey(key)]) } == .badSignature)
    }

    @Test("签名对但内容不合规矩：不认")
    func invalidContents() throws {
        func result(_ change: (inout UpdateManifest) -> Void) throws -> UpdateError? {
            var changed = manifest
            change(&changed)
            let data = try SignedManifest.sign(changed, with: [key])
            return thrown { _ = try SignedManifest.open(data, publicKeys: [publicKey(key)]) }
        }
        #expect(try result { $0.format = 2 } == .unsupportedFormat)
        #expect(try result { $0.version = "0.2.0-beta" } == .badManifest)
        #expect(try result { $0.version = "../../evil" } == .badManifest)
        #expect(try result { $0.sha256 = "abc" } == .badManifest)
        #expect(try result { $0.sha256 = String(repeating: "A", count: 64) } == .badManifest)
        #expect(try result { $0.size = 0 } == .badManifest)
        #expect(try result { $0.size = UpdateManifest.maximumArchiveSize + 1 } == .badManifest)
        #expect(try result { $0.minimumSystemVersion = "" } == .badManifest)
    }

    @Test("签名对但太大：不认") func tooLarge() throws {
        var large = manifest
        large.notes = ["en": String(repeating: "x", count: SignedManifest.maximumSize)]
        let data = try SignedManifest.sign(large, with: [key])
        #expect(thrown { _ = try SignedManifest.open(data, publicKeys: [publicKey(key)]) } == .badManifest)
    }

    @Test("不是更新说明：不认", arguments: [Data(), Data("{}".utf8), Data("<html>".utf8)])
    func garbage(_ data: Data) {
        #expect(thrown { _ = try SignedManifest.open(data, publicKeys: [publicKey(key)]) } == .badManifest)
    }

    @Test("只有更高的版本才算有更新：相同和更低的都不装")
    func noDowngrade() throws {
        func verdict(from current: String, system: String = "14.0", id: String = TestApp.id) throws -> UpdateManifest.Verdict {
            try manifest.verdict(bundleIdentifier: id, version: AppVersion(current)!, system: AppVersion(system)!)
        }
        #expect(try verdict(from: "0.1.10") == .available)
        #expect(try verdict(from: "0.2.0") == .upToDate)
        #expect(try verdict(from: "0.3") == .upToDate)
        #expect(try verdict(from: "0.1.10", system: "13.6") == .needsNewerSystem)
        #expect(thrown { _ = try verdict(from: "0.1.10", id: "io.github.example.other") } == .wrongApp)
    }
}

@Suite("什么时候检查、提示")
struct ScheduleTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test("每天最多一次；系统时间往回调过就重新检查")
    func due() {
        #expect(UpdateSchedule.isDue(lastCheck: nil, now: now))
        #expect(!UpdateSchedule.isDue(lastCheck: now.addingTimeInterval(-86399), now: now))
        #expect(UpdateSchedule.isDue(lastCheck: now.addingTimeInterval(-86400), now: now))
        #expect(UpdateSchedule.isDue(lastCheck: now.addingTimeInterval(3600), now: now))
    }

    @Test("跳过的、装过没起来的版本不再自动提示，更新的版本照样提示")
    func offers() {
        #expect(UpdateSchedule.shouldOffer("0.2.0", skipped: nil, failed: nil))
        #expect(!UpdateSchedule.shouldOffer("0.2.0", skipped: "0.2.0", failed: nil))
        #expect(!UpdateSchedule.shouldOffer("0.2.0", skipped: nil, failed: "0.2.0"))
        #expect(UpdateSchedule.shouldOffer("0.2.1", skipped: "0.2.0", failed: "0.2.0"))
    }

    @Test("启动时认出上次更新成没成")
    func outcome() {
        let running = AppVersion("0.2.0")!
        #expect(UpdateOutcome.of(pending: nil, running: running) == .none)
        #expect(UpdateOutcome.of(pending: "0.2.0", running: running) == .installed("0.2.0"))
        #expect(UpdateOutcome.of(pending: "0.2.1", running: running) == .restored(from: "0.2.1"))
        #expect(UpdateOutcome.of(pending: "0.1.9", running: running) == .none)
    }
}
