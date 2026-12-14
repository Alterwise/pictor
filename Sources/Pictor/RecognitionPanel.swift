import AppKit
import PictorCore
import SwiftUI
import Translation

/// 识别文字的结果面板：文字可改、可复制；点「翻译」用系统离线翻译，译文显示在下面。
@MainActor
final class RecognitionPanelController {
    private var panel: NSPanel?
    /// 最近一次打开的面板内容（调试入口读状态用）。
    private(set) var model: RecognitionModel?
    var isVisible: Bool { panel?.isVisible ?? false }

    func close() { panel?.close() }

    /// 打开面板。translateNow 为 true 时一打开就翻译（⌃T）。
    func show(text: String, near rect: CGRect?, translateNow: Bool, targetOverride: String?) {
        panel?.close()
        let model = RecognitionModel(text: text, translateNow: translateNow, targetOverride: targetOverride)
        self.model = model
        let host = NSHostingView(rootView: RecognitionView(model: model, onClose: { [weak self] in self?.panel?.close() }))
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 440, height: 360),
                            styleMask: [.titled, .closable, .resizable, .utilityWindow, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.title = L10n.text(translateNow ? "recognition.titleTranslate" : "recognition.title")
        panel.contentView = host
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.becomesKeyOnlyIfNeeded = false
        panel.setContentSize(NSSize(width: 440, height: translateNow ? 440 : 320))
        position(panel, near: rect)
        NSApp.activate()
        panel.makeKeyAndOrderFront(nil)
        self.panel = panel
    }

    /// 放在选区右边，放不下就放左边，再放不下就放在屏幕中间。rect 是 AppKit 全局坐标。
    private func position(_ panel: NSPanel, near rect: CGRect?) {
        guard let rect, let screen = NSScreen.screens.first(where: { $0.frame.intersects(rect) }) else {
            // 没有选区位置时放在主屏正中间。
            let main = NSScreen.screens.first(where: { $0.frame.origin == .zero }) ?? NSScreen.main
            if let visible = main?.visibleFrame {
                panel.setFrameOrigin(CGPoint(x: visible.midX - panel.frame.width / 2, y: visible.midY - panel.frame.height / 2))
            } else {
                panel.center()
            }
            return
        }
        let visible = screen.visibleFrame
        let size = panel.frame.size
        var origin = CGPoint(x: rect.maxX + 12, y: rect.maxY - size.height)
        if origin.x + size.width > visible.maxX { origin.x = rect.minX - 12 - size.width }
        if origin.x < visible.minX { origin.x = visible.midX - size.width / 2 }
        origin.y = min(max(origin.y, visible.minY), visible.maxY - size.height)
        panel.setFrameOrigin(origin)
    }
}

@MainActor
@Observable
final class RecognitionModel {
    var text: String
    var translated = ""
    var translating = false
    var error: String?
    var target: String
    var configuration: TranslationSession.Configuration?
    var copiedNote: String?
    /// ⌃T 打开时，第一次翻完自动复制译文。
    var copyNextTranslation: Bool
    /// 语言包和翻译走到哪一步（面板里的下载提示看它）。
    var pack: LanguagePackProgress?
    /// 查语言包装没装好。截图渲染时换成假的，不碰系统语言包。
    @ObservationIgnored var packChecker: (TranslationPair) async -> Bool = RecognitionModel.isInstalled
    @ObservationIgnored private var pair: TranslationPair?
    @ObservationIgnored private var pollTask: Task<Void, Never>?

    init(text: String, translateNow: Bool, targetOverride: String?) {
        self.text = text
        copyNextTranslation = translateNow
        target = TranslationDirection.isSupportedTarget(targetOverride)
            ? targetOverride!
            : (TranslationDirection.pair(for: text)?.target ?? TranslationDirection.chinese)
        // 打开就自动复制识别出的文字（⌃T 复制译文，等翻译完再复制）。
        if !translateNow, !text.isEmpty {
            Self.copy(text)
            copiedNote = L10n.text("recognition.copiedText")
        }
        if translateNow { startTranslation() }
    }

    func startTranslation() {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        // 只做中英互译，原文语言也写死，系统就不会提示下载别的语言包。
        guard let pair = TranslationDirection.pair(for: text, target: target) else {
            translating = false
            error = L10n.text("recognition.onlyChineseEnglish")
            return
        }
        error = nil
        translating = true
        pollTask?.cancel()
        self.pair = pair
        let config = TranslationSession.Configuration(source: Locale.Language(identifier: pair.source),
                                                      target: Locale.Language(identifier: pair.target))
        Task { [weak self] in
            guard let self else { return }
            // 先查语言包：没装的话面板里说明要下载、点哪个按钮，并开始计时。
            let installed = await self.packChecker(pair)
            self.pack = LanguagePackProgress(installed: installed, now: Self.now)
            if !installed { self.pollUntilInstalled(pair) }
            // 交给系统翻译；语言包没装时系统会弹下载窗口。
            if self.configuration == config {
                self.configuration?.invalidate()
            } else {
                self.configuration = config
            }
        }
    }

    /// 系统不给下载进度，每秒查一次装没装好，装好后提示改成「已装好，正在翻译」。
    private func pollUntilInstalled(_ pair: TranslationPair) {
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self, !Task.isCancelled else { return }
                let installed = await self.packChecker(pair)
                self.pack?.update(installed: installed, now: Self.now)
                guard case .downloading = self.pack?.stage else { return }
            }
        }
    }

    func translationSucceeded(_ result: String) {
        pollTask?.cancel()
        pack?.finish()
        translated = result
        translating = false
        if copyNextTranslation {
            copyNextTranslation = false
            Self.copy(result)
            copiedNote = L10n.text("recognition.copiedTranslation")
        }
    }

    func translationFailed(_ failure: Error) async {
        pollTask?.cancel()
        let installed: Bool
        if let pair { installed = await packChecker(pair) } else { installed = true }
        pack?.fail(installed: installed)
        translating = false
        error = installed
            ? L10n.format("recognition.translateFailed", failure.localizedDescription)
            : L10n.text("recognition.packNotDownloaded")
    }

    static func isInstalled(_ pair: TranslationPair) async -> Bool {
        let status = await LanguageAvailability().status(from: Locale.Language(identifier: pair.source),
                                                         to: Locale.Language(identifier: pair.target))
        return status == .installed
    }

    private static var now: Double { Date().timeIntervalSinceReferenceDate }

    static func copy(_ string: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(string, forType: .string)
    }
}

struct RecognitionView: View {
    @Bindable var model: RecognitionModel
    let onClose: () -> Void
    @State private var copyOnTranslate = true

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if model.text.isEmpty {
                ContentUnavailableView(L10n.text("recognition.empty"), systemImage: "text.viewfinder")
            } else {
                TextEditor(text: $model.text)
                    .font(.body)
                    .scrollContentBackground(.hidden)
                    .padding(6)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .textBackgroundColor)))
                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color(nsColor: .separatorColor)))
            }
            HStack {
                Text(model.copiedNote ?? " ")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Picker("", selection: $model.target) {
                    Text("中文").tag("zh-Hans")
                    Text("English").tag("en")
                }
                .labelsHidden()
                .frame(width: 100)
                .help(L10n.text("recognition.target"))
                Button {
                    model.startTranslation()
                } label: {
                    Label(L10n.text("recognition.translate"), systemImage: "character.bubble")
                }
                .disabled(model.text.isEmpty || model.translating)
                Button {
                    RecognitionModel.copy(model.text)
                    model.copiedNote = L10n.text("recognition.copiedText")
                } label: {
                    Label(L10n.text("recognition.copy"), systemImage: "doc.on.doc")
                }
                .keyboardShortcut(.defaultAction)
                .disabled(model.text.isEmpty)
            }
            if model.translating || !model.translated.isEmpty || model.error != nil {
                Divider()
                if model.translating {
                    if case .downloading(let seconds) = model.pack?.stage {
                        LanguagePackNotice(seconds: seconds)
                    } else {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text(L10n.text(model.pack?.stage == .installedTranslating
                                           ? "recognition.packInstalledTranslating" : "recognition.translating"))
                                .foregroundStyle(.secondary)
                        }
                    }
                } else if let error = model.error {
                    Text(error).foregroundStyle(.red).font(.callout)
                } else {
                    ScrollView {
                        Text(model.translated)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(minHeight: 60, maxHeight: 160)
                    HStack {
                        Spacer()
                        Button {
                            RecognitionModel.copy(model.translated)
                            model.copiedNote = L10n.text("recognition.copiedTranslation")
                        } label: {
                            Label(L10n.text("recognition.copyTranslation"), systemImage: "doc.on.doc")
                        }
                    }
                }
            }
        }
        .padding(14)
        .frame(minWidth: 380, minHeight: 240)
        .translationTask(model.configuration) { session in
            do {
                let response = try await session.translate(model.text)
                model.translationSucceeded(response.targetText)
            } catch {
                await model.translationFailed(error)
            }
        }
    }
}

/// 第一次翻译、语言包还没装时的提示：要下载什么、大约多久、在系统窗口里点哪个按钮，以及已用秒数。
struct LanguagePackNotice: View {
    let seconds: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(L10n.text("recognition.packTitle"), systemImage: "arrow.down.circle")
                .font(.headline)
            Text(L10n.text("recognition.packBody"))
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(L10n.format("recognition.packDownloading", seconds))
                    .monospacedDigit()
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.accentColor.opacity(0.08)))
    }
}
