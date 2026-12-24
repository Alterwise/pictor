import AppKit
import AppUpdater

// Pictor 入口。--snapshot <目录> 把各界面渲染成 PNG（调试用，不需要录屏权限）。
MainActor.assumeIsolated {
    // 更新换好文件以后，旧版的程序会带着参数再跑一次，负责打开新版；发版时也用它验更新包。都不是正常启动。
    UpdateHelper.runIfRequested()
    UpdateVerifier.runIfRequested(Updates.options)

    let arguments = CommandLine.arguments
    if let index = arguments.firstIndex(of: "--snapshot"), index + 1 < arguments.count {
        Snapshots.render(to: URL(fileURLWithPath: arguments[index + 1]))
        unregisterBuildCopy()
        exit(0)
    }

    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    app.run()
}

/// 截图模式一般直接运行构建产物（build/app.noindex/Pictor.app），系统会顺手把它登记成一个 App。跑完撤掉。
/// 只处理 .noindex 目录里的构建产物，装在「应用程序」里的那份不动。
private func unregisterBuildCopy() {
    let bundlePath = Bundle.main.bundleURL.path
    guard bundlePath.contains(".noindex/") else { return }
    let process = Process()
    process.executableURL = URL(fileURLWithPath:
        "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister")
    process.arguments = ["-u", bundlePath]
    try? process.run()
    process.waitUntilExit()
}
