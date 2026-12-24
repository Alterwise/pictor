import Foundation

/// 端到端测试用：从本机的假发布源更新，用临时公钥。只有调试编译里有。
/// 发版前 check-package.sh 会查安装包里没有 update.debug 这几个字。
public enum UpdateDebug {
    #if DEBUG
    private static var base: URL? {
        UserDefaults.standard.string(forKey: "update.debug.base").flatMap(URL.init(string:))
    }

    /// 正在跑端到端测试：App 不弹授权引导，也不注册快捷键，免得打扰正在用这台 Mac 的人。
    public static var isActive: Bool { base != nil }
    static var firstCheckDelay: TimeInterval { isActive ? 1 : 30 }

    /// 把走到哪一步写进设置，测试脚本靠它看结果。
    static func record(_ phase: UpdateController.Phase) {
        guard isActive else { return }
        if case .downloading = phase { return }
        UserDefaults.standard.set("\(phase)", forKey: "update.debug.phase")
    }

    /// 记下启动过几次，测试脚本靠它看有没有重新打开过。
    static func recordLaunch() {
        guard isActive else { return }
        UserDefaults.standard.set(UserDefaults.standard.integer(forKey: "update.debug.launches") + 1, forKey: "update.debug.launches")
    }

    /// 假装用户一直在忙，停在换文件之前。
    static var holdsInstall: Bool { isActive && UserDefaults.standard.bool(forKey: "update.debug.hold") }

    static func record(workspace: URL) {
        guard isActive else { return }
        UserDefaults.standard.set(workspace.path, forKey: "update.debug.workspace")
    }

    static func override(_ options: UpdateOptions) -> UpdateOptions {
        guard let base, let key = UserDefaults.standard.string(forKey: "update.debug.publicKey") else { return options }
        var options = options
        options.source = UpdateSource(testBase: base, repository: options.source.repository, assetName: options.source.assetName)
        options.publicKeys = [key]
        options.installsWithoutAsking = true
        return options
    }
    #else
    public static let isActive = false
    static let firstCheckDelay: TimeInterval = 30
    static let holdsInstall = false
    static func record(_ phase: UpdateController.Phase) {}
    static func recordLaunch() {}
    static func record(workspace: URL) {}
    #endif
}
