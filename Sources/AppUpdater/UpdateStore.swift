import Foundation

/// 更新要记住的几件事，存在 App 自己的设置里。
struct UpdateStore {
    private enum Key {
        static let automaticChecks = "update.automaticChecks"
        static let lastCheck = "update.lastCheck"
        static let skippedVersion = "update.skippedVersion"
        static let pendingVersion = "update.pendingVersion"
        static let failedVersion = "update.failedVersion"
    }

    let defaults: UserDefaults

    /// 用户没动过开关时是 nil，按默认来。
    var automaticChecks: Bool? {
        get { defaults.object(forKey: Key.automaticChecks) as? Bool }
        nonmutating set { defaults.set(newValue, forKey: Key.automaticChecks) }
    }
    var lastCheck: Date? {
        get { defaults.object(forKey: Key.lastCheck) as? Date }
        nonmutating set { defaults.set(newValue, forKey: Key.lastCheck) }
    }
    /// 用户点了「跳过这个版本」。
    var skippedVersion: String? {
        get { defaults.string(forKey: Key.skippedVersion) }
        nonmutating set { defaults.set(newValue, forKey: Key.skippedVersion) }
    }
    /// 刚换上、还没确认能打开的版本。新版启动后清掉它，助手进程看到清掉了就知道成功了。
    var pendingVersion: String? {
        get {
            CFPreferencesAppSynchronize(kCFPreferencesCurrentApplication) // 另一个进程可能刚改过
            return defaults.string(forKey: Key.pendingVersion)
        }
        nonmutating set {
            defaults.set(newValue, forKey: Key.pendingVersion)
            CFPreferencesAppSynchronize(kCFPreferencesCurrentApplication)
        }
    }
    /// 装过但没能启动的版本，不再自动提示，手动检查还能再试。
    var failedVersion: String? {
        get { defaults.string(forKey: Key.failedVersion) }
        nonmutating set { defaults.set(newValue, forKey: Key.failedVersion) }
    }
}

/// 自动检查的节奏：每天最多一次。
enum UpdateSchedule {
    static let interval: TimeInterval = 24 * 60 * 60

    static func isDue(lastCheck: Date?, now: Date) -> Bool {
        guard let lastCheck else { return true }
        // 上次的时间在将来，说明系统时间往回调过，不能一直等下去。
        return lastCheck > now || now.timeIntervalSince(lastCheck) >= interval
    }

    /// 自动检查查到的版本要不要提示。
    static func shouldOffer(_ version: String, skipped: String?, failed: String?) -> Bool {
        version != skipped && version != failed
    }
}

/// 新版第一次启动时（或回退到旧版后），看上一次更新的结果。
enum UpdateOutcome: Equatable {
    case none, installed(String), restored(from: String)

    static func of(pending: String?, running: AppVersion) -> UpdateOutcome {
        guard let pending, let version = AppVersion(pending) else { return .none }
        if version == running { return .installed(pending) }
        return version > running ? .restored(from: pending) : .none
    }
}
