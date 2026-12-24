import AppKit
import SwiftUI

/// 更新窗口露出来的几个动作。测试时换成假的，不在屏幕上弹窗。
@MainActor
protocol UpdatePresenting: AnyObject {
    var isVisible: Bool { get }
    /// activating：要不要把窗口激活、抢键盘焦点。
    func show(activating: Bool)
    func close()
}

/// 更新窗口：检查结果、更新内容、下载进度、出错原因都在这一个窗口里。
@MainActor
final class UpdateWindowController: NSObject, NSWindowDelegate, UpdatePresenting {
    private unowned let updates: UpdateController
    private var window: NSWindow?

    init(updates: UpdateController) {
        self.updates = updates
    }

    var isVisible: Bool { window?.isVisible == true }

    /// 用户自己点的检查才把窗口激活；自动检查弹出来时不抢键盘焦点，用户可能正在打字。
    func show(activating: Bool) {
        guard !UpdateDebug.isActive else { return }
        let window = window ?? makeWindow()
        self.window = window
        window.title = updates.localization.text("update.window")
        if !window.isVisible { window.center() }
        if activating {
            NSApp.activate()
            window.makeKeyAndOrderFront(nil)
        } else {
            window.orderFrontRegardless()
        }
    }

    func close() {
        guard let window, window.isVisible else { return }
        window.delegate = nil // 是代码关的，不用再通知一遍
        window.close()
        window.delegate = self
    }

    /// 点了窗口左上角的关闭按钮，和「以后再说」「取消」一样。
    func windowWillClose(_ notification: Notification) {
        updates.close()
    }

    private func makeWindow() -> NSWindow {
        let window = Self.window(for: updates)
        window.delegate = self
        return window
    }

    /// 截图时也用它，外面传一个不显示出来的窗口类。
    static func window(for updates: UpdateController, type: NSWindow.Type = NSWindow.self) -> NSWindow {
        let window = type.init(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: false)
        let hosting = NSHostingController(rootView: UpdateView(updates: updates))
        hosting.sizingOptions = [.preferredContentSize]
        window.contentViewController = hosting
        window.isReleasedWhenClosed = false
        window.title = updates.localization.text("update.window")
        window.setContentSize(hosting.view.fittingSize)
        return window
    }
}

private struct UpdateView: View {
    let updates: UpdateController

    private var strings: UpdateLocalization { updates.localization }

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            Image(nsImage: NSApp.applicationIconImage ?? NSImage())
                .resizable()
                .frame(width: 64, height: 64)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 8) {
                Text(title).font(.headline)
                if let detail {
                    Text(detail)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                middle
                HStack(spacing: 8) { buttons }
                    .padding(.top, 8)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(20)
        .frame(width: 480)
    }

    private var title: String {
        switch updates.phase {
        case .idle, .checking: return strings.text("update.checking")
        case .upToDate: return strings.text("update.upToDate")
        case .available: return strings.format("update.available", updates.offer?.version ?? "")
        case .downloading: return strings.format("update.downloading", updates.offer?.version ?? "")
        case .waiting: return strings.text("update.waiting")
        case .installing: return strings.text("update.installing")
        case .failed(.needsNewerSystem): return strings.format("update.available", updates.offer?.version ?? "")
        case .failed: return strings.text(updates.offer == nil && !isRestored ? "update.checkFailed" : "update.installFailed")
        }
    }

    private var isRestored: Bool { updates.phase == .failed(.launchFailed) }

    private var detail: String? {
        switch updates.phase {
        case .idle, .checking, .downloading, .installing: return nil
        case .upToDate: return strings.format("update.upToDate.detail", updates.version.description)
        case .available: return strings.format(updates.canReplace ? "update.available.detail" : "update.available.manual", updates.version.description)
        case .waiting: return strings.text("update.waiting.detail")
        case .failed(.needsNewerSystem): return strings.format("update.error.needsNewerSystem", updates.offer?.minimumSystemVersion ?? "")
        case let .failed(error): return strings.text("update.error.\(error.rawValue)")
        }
    }

    @ViewBuilder private var middle: some View {
        switch updates.phase {
        case .available:
            if let notes = updates.offer?.notes[strings.isChinese() ? "zh-Hans" : "en"], !notes.isEmpty {
                NotesBox(text: notes)
            }
        case let .downloading(fraction): ProgressView(value: fraction)
        case .idle, .checking, .waiting, .installing: ProgressView().progressViewStyle(.linear)
        case .upToDate, .failed: EmptyView()
        }
    }

    @ViewBuilder private var buttons: some View {
        switch updates.phase {
        case .available:
            Button(strings.text("update.skip")) { updates.skip() }
            Spacer()
            Button(strings.text("update.later")) { updates.close() }
            if updates.canReplace {
                Button(strings.text("update.install")) { updates.install() }.keyboardShortcut(.defaultAction)
            } else {
                Button(strings.text("update.openPage")) { updates.openDownloadPage() }.keyboardShortcut(.defaultAction)
            }
        case .idle, .checking, .downloading, .waiting:
            Spacer()
            Button(strings.text("update.cancel")) { updates.close() }.keyboardShortcut(.cancelAction)
        case .installing:
            // 换文件只要一瞬间，这时不能取消。
            Spacer()
            Button(strings.text("update.cancel")) {}.disabled(true)
        case .upToDate:
            Spacer()
            Button(strings.text("update.ok")) { updates.close() }.keyboardShortcut(.defaultAction)
        case .failed:
            Button(strings.text("update.openPage")) { updates.openDownloadPage() }
            Spacer()
            Button(strings.text("update.ok")) { updates.close() }.keyboardShortcut(.defaultAction)
        }
    }
}

/// 更新内容。发版说明里的「- 」列表画成圆点，行内的加粗、代码按 Markdown 显示。
private struct NotesBox: View {
    let text: String

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                    if line.hasPrefix("- ") {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text("•")
                            Text(markdown(String(line.dropFirst(2))))
                        }
                    } else {
                        Text(markdown(line))
                    }
                }
            }
            .font(.callout)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
        }
        .frame(height: 150)
        .background(RoundedRectangle(cornerRadius: 7).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Color(nsColor: .separatorColor)))
    }

    private var lines: [String] {
        text.split(separator: "\n").map(String.init)
    }

    private func markdown(_ line: String) -> AttributedString {
        (try? AttributedString(markdown: line, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(line)
    }
}

/// 截图用：把更新窗口摆成某个状态，不联网。
@MainActor
public enum UpdatePreview: String, CaseIterable {
    case available, downloading, upToDate, offline

    public func window(updates: UpdateController, notes: [String: String], type: NSWindow.Type) -> NSWindow {
        let offer = UpdateManifest(bundleIdentifier: "", version: "0.2.0", size: 1, sha256: "", minimumSystemVersion: "14.0", notes: notes)
        switch self {
        case .available: updates.preview(.available, offer: offer)
        case .downloading: updates.preview(.downloading(0.6), offer: offer)
        case .upToDate: updates.preview(.upToDate, offer: nil)
        case .offline: updates.preview(.failed(.offline), offer: nil)
        }
        return UpdateWindowController.window(for: updates, type: type)
    }
}
