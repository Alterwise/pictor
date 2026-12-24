import AppKit
import Observation

/// 各个 App 自己定的东西。
public struct UpdateOptions: Sendable {
    public var source: UpdateSource
    /// 能签更新的公钥（base64）。一把都没有时，什么更新都验不过，等于没有这个功能。
    public var publicKeys: [String]
    /// 用户没动过开关时，要不要每天自动检查。
    public var checksByDefault: Bool
    /// 自动检查查到新版后：false 先问用户，true 直接装好（一样等用户手上的操作结束）。
    public var installsWithoutAsking: Bool

    public init(source: UpdateSource, publicKeys: [String], checksByDefault: Bool, installsWithoutAsking: Bool) {
        self.source = source
        self.publicKeys = publicKeys
        self.checksByDefault = checksByDefault
        self.installsWithoutAsking = installsWithoutAsking
    }
}

/// 界面文案从 App 里取，跟着 App 的界面语言走。
public struct UpdateLocalization {
    public var text: (String) -> String
    public var isChinese: () -> Bool

    public init(text: @escaping (String) -> String, isChinese: @escaping () -> Bool) {
        self.text = text
        self.isChinese = isChinese
    }

    func format(_ key: String, _ arguments: CVarArg...) -> String { String(format: text(key), arguments: arguments) }
}

/// 检查更新和安装更新。
///
/// 自动检查每天最多一次，失败了不打扰用户；手动检查会开窗口，失败时说明原因。
/// 装之前依次过这几关，哪一关不过都不会动现在的 App：
/// 更新说明的签名 → 版本比现在高、系统够新 → 安装包的大小和 SHA-256 → 解压时的路径检查 → 代码签名和 Bundle ID。
@MainActor
@Observable
public final class UpdateController {
    enum Phase: Equatable {
        case idle, checking, upToDate, available
        case downloading(Double)
        /// 下载好了，等用户手上的操作结束。
        case waiting
        case installing
        /// 没查成。以前查到过的新版还留着。
        case checkFailed(UpdateError)
        /// 查到了但装不了，或者没装成。
        case failed(UpdateError)
    }

    private(set) var phase = Phase.idle {
        didSet { UpdateDebug.record(phase) }
    }
    /// 查到的新版。
    private(set) var offer: UpdateManifest?
    /// 用户关掉或打开自动检查，马上记下来。
    public var checksAutomatically: Bool {
        didSet { store.automaticChecks = checksAutomatically }
    }

    /// 用户正在做不能打断的事（截图、录屏、拖窗口）时返回 true，这时不弹窗、不安装。
    @ObservationIgnored public var isBusy: () -> Bool = { false }
    /// 更新成功后第一次启动时调，参数是新版本号。
    @ObservationIgnored public var onUpdated: (String) -> Void = { _ in }

    @ObservationIgnored let options: UpdateOptions
    @ObservationIgnored let localization: UpdateLocalization
    @ObservationIgnored let app: URL
    @ObservationIgnored let version: AppVersion
    @ObservationIgnored private let bundleIdentifier: String
    @ObservationIgnored private let store: UpdateStore
    @ObservationIgnored private let http: UpdateHTTP
    @ObservationIgnored private var task: Task<Void, Never>?
    /// 等用户忙完再弹窗。他自己先打开看过、关掉了，就不用再弹。
    @ObservationIgnored private var announcement: Task<Void, Never>?
    /// 这次检查的结果要不要给用户看（手动检查的）。
    @ObservationIgnored private var reportsResult = false
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored lazy var window: any UpdatePresenting = UpdateWindowController(updates: self)
    /// 测试里换成会失败的。
    @ObservationIgnored var swap = BundleSwap()
    @ObservationIgnored var launchHelper: (UpdateHelper.Job) async throws -> Process? = UpdateHelper.launch

    public init(options: UpdateOptions, localization: UpdateLocalization, bundle: Bundle = .main, defaults: UserDefaults = .standard) {
        #if DEBUG
        let options = UpdateDebug.override(options)
        #endif
        self.options = options
        self.localization = localization
        app = bundle.bundleURL
        bundleIdentifier = bundle.bundleIdentifier ?? ""
        version = (bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String).flatMap(AppVersion.init) ?? AppVersion("0")!
        store = UpdateStore(defaults: defaults)
        http = UpdateHTTP(policy: options.source.policy)
        checksAutomatically = store.automaticChecks ?? options.checksByDefault
    }

    /// 菜单里显示的新版本号；没有新版，或者用户跳过了它，是 nil。
    public var availableVersion: String? {
        guard let offer, offer.version != store.skippedVersion else { return nil }
        return offer.version
    }

    /// App 启动完调一次：看上次更新的结果，然后开始按天检查。
    public func start() {
        UpdateDebug.recordLaunch()
        let outcome = UpdateOutcome.of(pending: store.pendingVersion, running: version)
        store.pendingVersion = nil
        switch outcome {
        case .none: break
        case let .installed(version):
            store.failedVersion = nil
            if !UpdateDebug.isActive { onUpdated(version) }
        case let .restored(version):
            store.failedVersion = version
            phase = .failed(.launchFailed)
            presentWhenIdle()
        }

        // 每半小时看一眼到没到时间，真正发请求每天最多一次。启动后先等一会儿，不和登录时的一堆事抢。
        let timer = Timer(timeInterval: 30 * 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkIfDue() }
        }
        timer.tolerance = 5 * 60
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        DispatchQueue.main.asyncAfter(deadline: .now() + UpdateDebug.firstCheckDelay) { [weak self] in self?.checkIfDue() }
    }

    private func checkIfDue() {
        // 正在下载、安装，或者用户正看着窗口时不查，免得把他看的内容换掉。
        guard checksAutomatically, task == nil, !window.isVisible,
              UpdateSchedule.isDue(lastCheck: store.lastCheck, now: Date()) else { return }
        check(manually: false)
    }

    /// 菜单里的「检查更新…」。以前查到过新版也重新问一次，可能又出了更新的。
    public func checkNow() {
        switch phase {
        case .idle, .upToDate, .checkFailed, .failed, .available:
            announcement?.cancel()
            // 装不了的那个版本不用留着，别的都等查到结果再换。
            if phase == .failed(.needsNewerSystem) { offer = nil }
            phase = .checking
            check(manually: true)
        case .checking, .downloading, .waiting, .installing: break
        }
        window.show(activating: true)
    }

    var isIdle: Bool { task == nil }

    /// 停掉正在跑的检查或下载。取消和任务里的 isCancelled 判断都在主线程上，停掉的任务不会再改任何东西。
    private func stop() {
        task?.cancel()
        task = nil
    }

    func check(manually: Bool) {
        // 自动检查正好在进行时用户点了检查：不重发请求，把它的结果给用户看就行。
        reportsResult = manually
        guard task == nil else { return }
        let previousCheck = store.lastCheck
        store.lastCheck = Date()
        task = Task {
            do {
                let data = try await http.data(from: options.source.manifestURL, limit: SignedManifest.maximumSize)
                guard !Task.isCancelled else { return }
                task = nil
                let manifest = try SignedManifest.open(data, publicKeys: options.publicKeys)
                let verdict = try manifest.verdict(bundleIdentifier: bundleIdentifier, version: version, system: .currentSystem)
                finishCheck(verdict, manifest)
            } catch {
                guard !Task.isCancelled else { return }
                task = nil
                let error = error as? UpdateError ?? .server
                UpdateDebug.record(.checkFailed(error))
                // 没连上网的不算查过，下一个半小时再试。
                if error.neverReachedServer { store.lastCheck = previousCheck }
                if reportsResult { phase = .checkFailed(error) }
            }
        }
    }

    private func finishCheck(_ verdict: UpdateManifest.Verdict, _ manifest: UpdateManifest) {
        switch verdict {
        case .available where reportsResult:
            offer = manifest
            phase = .available
        case .available:
            guard UpdateSchedule.shouldOffer(manifest.version, skipped: store.skippedVersion, failed: store.failedVersion) else { return }
            offer = manifest
            phase = .available
            presentWhenIdle()
        case .upToDate, .needsNewerSystem:
            // 自动检查没有能装的新版：不打扰。
            offer = reportsResult && verdict == .needsNewerSystem ? manifest : nil
            phase = !reportsResult ? .idle : verdict == .upToDate ? .upToDate : .failed(.needsNewerSystem)
        }
    }

    /// 不是用户点出来的结果：等他手上没事了再提示，窗口不抢键盘焦点。
    private func presentWhenIdle() {
        let expected = phase
        announcement?.cancel()
        announcement = Task {
            while isUserBusy {
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
            }
            guard !Task.isCancelled, phase == expected else { return }
            if phase == .available, options.installsWithoutAsking, canReplace { install() } else { window.show(activating: false) }
        }
    }

    /// 按着鼠标、开着对话框（包括附在窗口上的，这时系统不让 App 退出），或者 App 说正忙。
    private var isUserBusy: Bool {
        NSEvent.pressedMouseButtons != 0 || NSApp?.modalWindow != nil
            || NSApp?.windows.contains { $0.attachedSheet != nil } == true || isBusy()
    }

    // MARK: - 窗口上的按钮

    /// App 在能自己替换的位置；不在的话只能引导用户去下载页。
    var canReplace: Bool { BundleSwap.canReplace(app) }

    func openDownloadPage() {
        NSWorkspace.shared.open(options.source.downloadPage)
        close()
    }

    func skip() {
        store.skippedVersion = offer?.version
        offer = nil
        close()
    }

    /// 关窗口，或者点「以后再说」「好」「取消」。正在下载的停掉；查到的新版留在菜单里，明天再提示。
    func close() {
        window.close()
        announcement?.cancel()
        // 正在校验和换文件，停不下来：窗口关了，装好照样重新打开。
        guard phase != .installing else { return }
        stop()
        if phase == .failed(.needsNewerSystem) { offer = nil }
        phase = offer == nil ? .idle : .available
    }

    func install() {
        guard let offer else { return }
        switch phase {
        case .downloading, .waiting, .installing: return
        case .idle, .checking, .upToDate, .available, .checkFailed, .failed: stop()
        }
        phase = .downloading(0)
        task = Task {
            do {
                try await download(offer)
            } catch {
                guard !Task.isCancelled else { return }
                task = nil
                phase = .failed(error as? UpdateError ?? .replaceFailed)
                presentWhenIdle()
            }
        }
    }

    private func download(_ manifest: UpdateManifest) async throws {
        guard let newVersion = AppVersion(manifest.version), newVersion > version else { throw UpdateError.notNewer }
        guard canReplace else { throw UpdateError.notReplaceable }
        let files = FileManager.default
        // 和 App 在同一块磁盘上的新临时目录，最后一步才能直接改名，不用复制。
        let workspace = try files.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: app, create: true)
        UpdateDebug.record(workspace: workspace)
        var helper: Process?
        do {
            let archive = workspace.appending(path: "update.zip")
            try await http.download(from: options.source.archiveURL(version: newVersion), to: archive,
                                    size: manifest.size, sha256: manifest.sha256) { [weak self] fraction in
                Task { @MainActor in
                    guard let self, case .downloading = self.phase else { return }
                    self.phase = .downloading(fraction)
                }
            }
            try Task.checkCancellation()
            phase = .installing
            let current = app
            let staged = try await Task.detached {
                try Self.unpack(archive, in: workspace, matching: manifest, current: current)
            }.value

            // 助手先起来再换文件：它起不来就不换，免得换完退出了没人打开新版。
            helper = try await launchHelper(.init(app: app, previous: staged, workspace: workspace))
            while isUserBusy || UpdateDebug.holdsInstall {
                try Task.checkCancellation()
                phase = .waiting
                try await Task.sleep(for: .seconds(1))
            }
            // 从这里到退出中间不停顿，用户没机会开始新的操作。
            try Task.checkCancellation()
            // 等了可能很久，助手说不定已经被人关掉了。
            guard helper?.isRunning != false else { throw UpdateError.replaceFailed }
            phase = .installing
            // 动文件之前先记下来：换到一半 App 被强制退出的话，助手靠它知道新版还没确认过。
            store.pendingVersion = manifest.version
            let identity = try SigningIdentity(of: app)
            try swap.install(staged, over: app) { try BundleCheck.verify($0, matches: manifest, current: identity) }
            NSApp.terminate(nil)
        } catch {
            helper?.terminate()
            store.pendingVersion = nil
            if error as? UpdateError != .restoreFailed { try? files.removeItem(at: workspace) }
            throw error
        }
    }

    /// 解压并检查，返回可以换上去的 .app。
    nonisolated static func unpack(_ archive: URL, in workspace: URL, matching manifest: UpdateManifest, current: URL) throws -> URL {
        let directory = workspace.appending(path: "unpacked", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        let staged = try ZipArchive(contentsOf: archive).extract(to: directory)
        try FileManager.default.removeItem(at: archive)
        try BundleCheck.verify(staged, matches: manifest, current: SigningIdentity(of: current))
        return staged
    }

    /// 截图和测试用：直接摆成某个状态。
    func preview(_ phase: Phase, offer: UpdateManifest?) {
        self.phase = phase
        self.offer = offer
    }
}
