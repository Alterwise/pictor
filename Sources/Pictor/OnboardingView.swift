import SwiftUI

/// 首次打开的欢迎页：说明为什么要录屏权限、怎么给；权限到位后自动变成「已就绪」。
/// 版式参照系统自带 App 的欢迎页：图标、标题居中，步骤放在一块圆角底板里，按钮在底部。
struct OnboardingView: View {
    let isGranted: Bool
    let onOpenSettings: () -> Void
    let onRelaunch: () -> Void
    let onDone: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Image(nsImage: NSApp.applicationIconImage ?? NSImage())
                .resizable()
                .frame(width: 88, height: 88)
                .shadow(color: .black.opacity(0.15), radius: 6, y: 3)
            Text(L10n.text("onboarding.title"))
                .font(.system(size: 24, weight: .bold))
                .padding(.top, 14)
            Text(L10n.text("onboarding.subtitle"))
                .font(.title3)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.top, 6)

            Group {
                if isGranted { ready } else { steps }
            }
            .padding(.top, 24)

            HStack(spacing: 12) {
                if isGranted {
                    Button(action: onDone) { Text(L10n.text("onboarding.done")).frame(minWidth: 120) }
                        .keyboardShortcut(.defaultAction)
                } else {
                    Button(action: onDone) { Text(L10n.text("onboarding.later")).frame(minWidth: 100) }
                    Button(action: onOpenSettings) { Text(L10n.text("onboarding.openSettings")).frame(minWidth: 140) }
                        .keyboardShortcut(.defaultAction)
                }
            }
            .controlSize(.large)
            .padding(.top, 24)
        }
        .padding(.horizontal, 36)
        .padding(.top, 40)
        .padding(.bottom, 28)
        .frame(width: 500)
    }

    private var steps: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(L10n.text("onboarding.why"))
                .fixedSize(horizontal: false, vertical: true)
            Divider()
            step(1, L10n.text("onboarding.step1"))
            step(2, L10n.text("onboarding.step2"))
            step(3, L10n.text("onboarding.step3"))
            Divider()
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(L10n.text("onboarding.waiting")).foregroundStyle(.secondary)
                Spacer()
                Button(L10n.text("onboarding.relaunch"), action: onRelaunch)
                    .controlSize(.small)
                    .help(L10n.text("onboarding.relaunchHint"))
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12).fill(.quinary))
    }

    private var ready: some View {
        VStack(spacing: 10) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 40))
                .foregroundStyle(.white, .green)
            Text(L10n.text("onboarding.ready"))
                .font(.title3.weight(.semibold))
            Text(L10n.text("onboarding.readyDetail"))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(20)
        .frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: 12).fill(.quinary))
    }

    private func step(_ number: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: "\(number).circle.fill")
                .font(.system(size: 17))
                .foregroundStyle(.white, Color.accentColor)
            Text(text)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
