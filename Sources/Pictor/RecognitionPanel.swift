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
        let config = TranslationSession.Configuration(source: Locale.Language(identifier: pair.source),
                                                      target: Locale.Language(identifier: pair.target))
        if configuration == config {
            configuration?.invalidate()
        } else {
            configuration = config
        }
    }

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
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text(L10n.text("recognition.translating")).foregroundStyle(.secondary)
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
                model.translated = response.targetText
                model.translating = false
                if model.copyNextTranslation {
                    model.copyNextTranslation = false
                    RecognitionModel.copy(response.targetText)
                    model.copiedNote = L10n.text("recognition.copiedTranslation")
                }
            } catch {
                model.translating = false
                model.error = L10n.format("recognition.translateFailed", error.localizedDescription)
            }
        }
    }
}
