import Foundation

/// 更新从哪来：GitHub 上某个仓库的 Release。地址都由仓库名和版本号拼出来，不听更新说明里的。
/// 用的是 releases/latest/download/<文件名> 这种固定地址，不走 GitHub API，没有每小时次数的限制。
public struct UpdateSource: Sendable {
    let base: URL
    let repository: String
    let assetName: String
    let policy: AddressPolicy

    /// - Parameters:
    ///   - repository: 比如 "Alterwise/tessera"
    ///   - assetName: 安装包文件名的前半截，比如 "Tessera"，完整的是 Tessera-0.1.10.zip
    public init(repository: String, assetName: String) {
        base = URL(string: "https://github.com")!
        self.repository = repository
        self.assetName = assetName
        policy = AddressPolicy()
    }

    /// 更新说明。GitHub 会转到最新一个正式 Release 里的同名文件。
    var manifestURL: URL { base.appending(path: "\(repository)/releases/latest/download/update.json") }

    /// 安装包。版本号已经验过只有数字和点。
    func archiveURL(version: AppVersion) -> URL {
        base.appending(path: "\(repository)/releases/download/v\(version)/\(assetName)-\(version).zip")
    }

    /// 给人看的下载页，自己装不了的时候打开它。
    var downloadPage: URL { base.appending(path: "\(repository)/releases/latest") }

    #if DEBUG
    /// 测试用的本机假发布源。只在调试编译里有，正式包里没有改地址的入口。
    init(testBase: URL, repository: String, assetName: String) {
        base = testBase
        self.repository = repository
        self.assetName = assetName
        policy = AddressPolicy(testPorts: testBase.port.map { [$0] } ?? [])
    }
    #endif
}

/// 能访问哪些地址：只有 HTTPS，只有 github.com 和 GitHub 放下载文件的 *.githubusercontent.com。
/// 第一个请求和每一次跳转都要过这一关。下载域名放整个 githubusercontent.com，是因为 GitHub 换过具体的子域名；
/// 这些域名都归 GitHub 管，内容真假另外靠签名把关。
struct AddressPolicy: Sendable {
    #if DEBUG
    var testPorts: [Int] = []
    #endif

    func allows(_ url: URL) -> Bool {
        #if DEBUG
        if url.scheme == "http", url.host() == "127.0.0.1", let port = url.port, testPorts.contains(port) { return true }
        #endif
        guard url.scheme?.lowercased() == "https", url.user() == nil, url.password() == nil,
              url.port == nil || url.port == 443, let host = url.host()?.lowercased() else { return false }
        return host == "github.com" || host.hasSuffix(".githubusercontent.com")
    }
}
