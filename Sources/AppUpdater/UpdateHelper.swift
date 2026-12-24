import AppKit

/// 收尾的助手进程。App 换好新版后要退出，得有人把新版打开，打不开还要换回旧版。
/// 它是旧版自己的程序加 --finish-update 参数再跑一份，不是新版的：新版坏了它也能干活。
/// 换文件之前就启动，从 App 平时的位置跑，确认起来了再换。
@MainActor
public enum UpdateHelper {
    private nonisolated static let argument = "--finish-update"
    private nonisolated static let ready = Data("ready\n".utf8)

    struct Job {
        /// App 的位置，换完以后放着新版。
        var app: URL
        /// 换下来的旧版会在这里，在 workspace 里面。换之前放着新版。
        var previous: URL
        /// 这次更新的临时目录，完事整个删掉。
        var workspace: URL

        var arguments: [String] { [argument, app.path, previous.path, workspace.path] }

        init(app: URL, previous: URL, workspace: URL) {
            self.app = app
            self.previous = previous
            self.workspace = workspace
        }

        init?(arguments: [String]) {
            guard arguments.count == 4, arguments[0] == argument else { return nil }
            self.init(app: URL(filePath: arguments[1]), previous: URL(filePath: arguments[2]), workspace: URL(filePath: arguments[3]))
            // 只动自己这个 App 的两份。
            guard let id = Bundle.main.bundleIdentifier, previous.path.hasPrefix(workspace.path + "/"),
                  [app, previous].allSatisfy({ (try? BundleCheck.infoDictionary(of: $0))?["CFBundleIdentifier"] as? String == id })
            else { return nil }
        }
    }

    /// main.swift 一开始就调：带着 --finish-update 启动的不是 App，是助手，做完就退出。
    public static func runIfRequested() {
        let arguments = Array(CommandLine.arguments.dropFirst())
        guard arguments.first == argument else { return }
        let parent = getppid()
        guard let job = Job(arguments: arguments) else { exit(2) }
        FileHandle.standardOutput.write(ready)
        // 旧版退出后，助手的父进程就变了。用户可能还要忙很久，一直等。
        while getppid() == parent { usleep(200_000) }
        exit(finish(job, store: UpdateStore(defaults: .standard)) ? 0 : 1)
    }

    /// 启动助手，等它说准备好了。起不来就抛错，这时什么都还没换。
    static func launch(_ job: Job) async throws -> Process? {
        guard let name = try BundleCheck.infoDictionary(of: job.app)["CFBundleExecutable"] as? String else {
            throw UpdateError.replaceFailed
        }
        let process = Process(), output = Pipe()
        process.executableURL = job.app.appending(path: "Contents/MacOS/\(name)")
        process.arguments = job.arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { throw UpdateError.replaceFailed }
        // 进程没了或者被停掉，读到的是空的。
        let timeout = DispatchWorkItem { process.terminate() }
        DispatchQueue.global().asyncAfter(deadline: .now() + 20, execute: timeout)
        let answer = await Task.detached { output.fileHandleForReading.availableData }.value
        timeout.cancel()
        guard answer == ready else {
            process.terminate()
            throw UpdateError.replaceFailed
        }
        return process
    }

    private static func finish(_ job: Job, store: UpdateStore) -> Bool {
        // 还没换用户就退出了 App：什么都没变，只清临时目录。
        guard store.pendingVersion != nil else {
            try? FileManager.default.removeItem(at: job.workspace)
            return false
        }
        switch open(job.app, confirmedBy: { store.pendingVersion == nil }) {
        case .confirmed:
            try? FileManager.default.removeItem(at: job.workspace)
            return true
        case .unknown:
            // 一直在运行，但也一直没启动完。不知道算不算好，旧版留在临时目录里不删。
            return false
        case .failed:
            // 换回旧版再打开。旧版启动时看到 pendingVersion 还在，会告诉用户恢复了。
            guard (try? BundleSwap().exchange(job.previous, job.app)) != nil else { return false }
            _ = open(job.app, confirmedBy: { store.pendingVersion == nil })
            try? FileManager.default.removeItem(at: job.workspace)
            return false
        }
    }

    private enum Outcome { case confirmed, failed, unknown }

    /// 打开 App，等它启动完。打不开，或者还没启动完就没了（崩溃、卡住被用户强制退出），是 failed。
    private static func open(_ app: URL, confirmedBy confirmed: @escaping () -> Bool) -> Outcome {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        configuration.addsToRecentItems = false
        configuration.createsNewApplicationInstance = true
        let result = LaunchResult()
        NSWorkspace.shared.openApplication(at: app, configuration: configuration) { running, _ in
            Task { @MainActor in
                result.app = running
                result.isFinished = true
            }
        }
        guard wait(seconds: 60, until: { result.isFinished }), let opened = result.app else { return .failed }
        _ = wait(seconds: 600, until: { confirmed() || opened.isTerminated })
        return confirmed() ? .confirmed : opened.isTerminated ? .failed : .unknown
    }

    private static func wait(seconds: TimeInterval, until done: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while !done() {
            guard Date() < deadline else { return false }
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        }
        return true
    }
}

@MainActor
private final class LaunchResult {
    var app: NSRunningApplication?
    var isFinished = false
}
