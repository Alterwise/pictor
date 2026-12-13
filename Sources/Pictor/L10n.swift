import Foundation
import PictorCore

/// 界面文案。文案在 Resources/<语言>.lproj/Localizable.strings 里。
/// 默认跟着系统语言走；设置里选了中文或英文时，从对应的 .lproj 取，切换后马上生效。
enum L10n {
    private static var bundle: Bundle = .main
    private static var appliedCode: String?

    /// 切换界面语言。
    static func apply(_ language: AppLanguage) {
        let code = language.localizationCode ?? Bundle.main.preferredLocalizations.first ?? "en"
        if let path = Bundle.main.path(forResource: code, ofType: "lproj"), let lproj = Bundle(path: path) {
            bundle = lproj
            appliedCode = code
        } else {
            bundle = .main
            appliedCode = nil
        }
    }

    /// 界面实际在用的语言（选了「跟随系统」时是系统挑中的那种）。
    static var languageCode: String {
        appliedCode ?? Bundle.main.preferredLocalizations.first ?? "en"
    }

    static var isChinese: Bool { languageCode.hasPrefix("zh") }

    static func text(_ key: String) -> String {
        NSLocalizedString(key, bundle: bundle, comment: "")
    }

    static func format(_ key: String, _ args: CVarArg...) -> String {
        String(format: text(key), arguments: args)
    }
}
