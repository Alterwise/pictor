import AppKit
import Observation

/// 「录屏与系统录音」权限。截图、录屏、取色、识别都要它。
@MainActor
@Observable
final class ScreenPermission {
    private(set) var isGranted: Bool = CGPreflightScreenCaptureAccess()
    @ObservationIgnored var onChange: ((Bool) -> Void)?
    @ObservationIgnored private var timer: Timer?

    /// 每秒查一次，权限变了就通知（用户在系统设置里打开开关后不用重启 App）。
    func startMonitoring() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    func refresh() {
        let now = CGPreflightScreenCaptureAccess()
        guard now != isGranted else { return }
        isGranted = now
        onChange?(now)
    }

    /// 让系统把 Pictor 加进「录屏与系统录音」列表（会弹一次系统提示）。
    func request() {
        _ = CGRequestScreenCaptureAccess()
    }

    func openSystemSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    /// 有时系统要重新打开 App 授权才生效：起一个新的 Pictor，再退出自己。
    static func relaunch() {
        let path = Bundle.main.bundleURL.path
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        task.arguments = ["-c", "sleep 0.6; /usr/bin/open \"$0\"", path]
        try? task.run()
        NSApp.terminate(nil)
    }
}
