import AppUpdater
import Foundation

/// Pictor 的更新设置。检查和安装的过程在 AppUpdater 里。
enum Updates {
    /// 能签更新的公钥，用 scripts/update-key.sh create 生成，私钥在作者的钥匙串里。
    /// 换密钥时先把新公钥加进来，两把一起放一段时间，见 docs/updates.md。
    private static let publicKeys: [String] = ["bcQ8ewHGjgNjs3Iy524zlsiosrhT9iW56NvD/1xaN/c="]

    static let options = UpdateOptions(
        source: UpdateSource(repository: "Alterwise/pictor", assetName: "Pictor"),
        publicKeys: publicKeys,
        // 新装的默认要不要自动检查；用户在设置里改过就按用户的。
        checksByDefault: true,
        // false：有新版先问，点「更新」才装。true：直接装好再重新打开。
        installsWithoutAsking: false)

    static let localization = UpdateLocalization(text: L10n.text, isChinese: { L10n.isChinese })
}
