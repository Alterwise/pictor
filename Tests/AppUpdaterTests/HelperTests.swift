@testable import AppUpdater
import Foundation
import Testing

/// App 退出后助手接手时，磁盘上可能是什么样、该怎么办。打开新版那一步在 scripts/test-update.sh 里测。
@Suite("助手接手时的判断")
struct HelperTests {
    private let workspace: Workspace
    private let job: UpdateHelper.Job
    private let files = FileManager.default

    init() throws {
        workspace = try Workspace()
        let temporary = try workspace.directory("temporary/unpacked")
        job = UpdateHelper.Job(app: try workspace.directory("Applications").appending(path: "Test.app"),
                               previous: temporary.appending(path: "Test.app"), workspace: temporary.deletingLastPathComponent())
        try TestApp.make(at: job.app, version: "1.0")
        try TestApp.make(at: job.previous, version: "1.1")
    }

    /// 三步改名时，做完第几步 App 被强制退出。
    private func interruptSwap(after steps: Int) {
        var swap = BundleSwap(), step = 0
        swap.rename = { from, to, flags in
            if flags != 0 { return ENOTSUP }
            step += 1
            return step > steps ? EACCES : Foundation.rename(from, to) == 0 ? 0 : errno
        }
        try? swap.exchange(job.previous, job.app)
    }

    private func version(_ app: URL) -> String? { try? BundleCheck.infoDictionary(of: app)["CFBundleShortVersionString"] as? String }

    @Test("还没换：清掉临时目录，App 没动过", arguments: [nil, "1.1"]) func notSwapped(_ pending: String?) {
        #expect(UpdateHelper.takeOver(job, pending: pending) == .notInstalled)
        #expect(version(job.app) == "1.0")
    }

    @Test("换好了：去打开新版，旧版在回退的位置") func swapped() throws {
        try BundleSwap().exchange(job.previous, job.app)
        #expect(UpdateHelper.takeOver(job, pending: "1.1") == .installed)
        #expect(version(job.app) == "1.1" && version(job.previous) == "1.0")
    }

    @Test("用户自己换成了别的版本：不当成新版，也不动它") func replacedByUser() throws {
        try files.removeItem(at: job.app)
        try TestApp.make(at: job.app, version: "1.2")
        #expect(UpdateHelper.takeOver(job, pending: "1.1") == .notInstalled)
        #expect(version(job.app) == "1.2")
    }

    @Test("三步改名，做完第一步被强制退出：旧版放回原位") func interruptedFirst() {
        interruptSwap(after: 1)
        #expect(!files.fileExists(atPath: job.app.path))
        #expect(UpdateHelper.takeOver(job, pending: "1.1") == .notInstalled)
        #expect(version(job.app) == "1.0")
    }

    @Test("三步改名，做完第二步被强制退出：当作换好了，旧版挪到回退的位置") func interruptedSecond() {
        interruptSwap(after: 2)
        #expect(version(job.app) == "1.1" && !files.fileExists(atPath: job.previous.path))
        #expect(UpdateHelper.takeOver(job, pending: "1.1") == .installed)
        #expect(version(job.app) == "1.1" && version(job.previous) == "1.0")
    }

    @Test("原来的位置空着、旧版也找不到：什么都不删") func missing() throws {
        try files.removeItem(at: job.app)
        #expect(UpdateHelper.takeOver(job, pending: "1.1") == .missing)
        #expect(version(job.previous) == "1.1")
    }

    @Test("进程没了能看出来，还在的不会看错") func processIsGone() throws {
        let process = Process()
        process.executableURL = URL(filePath: "/bin/sleep")
        process.arguments = ["30"]
        try process.run()
        #expect(!UpdateHelper.isGone(process.processIdentifier))
        process.terminate()
        process.waitUntilExit()
        #expect(UpdateHelper.isGone(process.processIdentifier))
        #expect(UpdateHelper.isGone(-1))
        #expect(!UpdateHelper.isGone(1)) // 别人的进程，没权限发信号，但还在
    }
}
