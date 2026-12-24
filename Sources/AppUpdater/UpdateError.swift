import Foundation

/// 更新过程里会出的错。自动检查时都不提示，手动检查或点了「更新」才显示；文案键是 update.error.<名字>。
public enum UpdateError: String, Error, Equatable, Sendable {
    // 网络
    case offline, timedOut, rateLimited, notFound, server, interrupted, blockedAddress
    // 更新信息和安装包不对，一律丢掉不装
    case badManifest, badSignature, unsupportedFormat, wrongApp, notNewer
    case sizeMismatch, hashMismatch, badArchive, badBundle
    // 装不上
    case needsNewerSystem, notReplaceable, replaceFailed, launchFailed
    /// 换到一半失败，旧版也没能放回原位。旧版还在临时目录里，不能删。
    case restoreFailed

    /// 请求没发出去，不算「今天检查过」，过一会儿再试。
    var neverReachedServer: Bool { self == .offline }
}
