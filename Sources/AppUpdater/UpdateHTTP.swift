import CryptoKit
import Foundation

/// 取更新说明、下载安装包。请求里不带任何设备或用户信息：
/// User-Agent 和语言是写死的（系统默认会带上 App 版本、系统版本和用户的语言），不存也不发 cookie，不用缓存。
final class UpdateHTTP: Sendable {
    static let userAgent = "UpdateCheck/1.0"
    private let policy: AddressPolicy
    private let session: URLSession

    init(policy: AddressPolicy, timeout: TimeInterval = 20) {
        self.policy = policy
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpAdditionalHeaders = ["User-Agent": Self.userAgent, "Accept": "*/*", "Accept-Language": "en"]
        configuration.httpCookieStorage = nil
        configuration.httpCookieAcceptPolicy = .never
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.waitsForConnectivity = false
        configuration.timeoutIntervalForRequest = timeout
        configuration.timeoutIntervalForResource = 15 * 60
        configuration.tlsMinimumSupportedProtocolVersion = .TLSv12
        session = URLSession(configuration: configuration)
    }

    deinit { session.invalidateAndCancel() }

    /// 取一个小文件，超过 limit 字节就放弃。
    func data(from url: URL, limit: Int) async throws -> Data {
        let sink = MemorySink(limit: limit)
        try await run(url, sink: sink)
        return sink.data
    }

    /// 下载安装包到 file，边下边算大小和 SHA-256，和说明里的对不上就删掉。
    func download(from url: URL, to file: URL, size: Int, sha256: String,
                  progress: @escaping @Sendable (Double) -> Void) async throws {
        let sink = try FileSink(file: file, size: size, progress: progress)
        do {
            try await run(url, sink: sink)
            guard try sink.finish() == sha256 else { throw UpdateError.hashMismatch }
        } catch {
            try? FileManager.default.removeItem(at: file)
            throw error
        }
    }

    private func run(_ url: URL, sink: any Sink) async throws {
        guard policy.allows(url) else { throw UpdateError.blockedAddress }
        let task = session.dataTask(with: URLRequest(url: url))
        let transfer = Transfer(policy: policy, sink: sink)
        task.delegate = transfer
        try await withTaskCancellationHandler {
            try await transfer.start(task)
        } onCancel: {
            task.cancel()
        }
    }
}

/// 收到的数据往哪放。URLSession 在同一个队列上依次回调，不会同时进来。
private protocol Sink: AnyObject, Sendable {
    func begin(expectedLength: Int64) throws
    func receive(_ data: Data) throws
}

private final class MemorySink: Sink, @unchecked Sendable {
    let limit: Int
    private(set) var data = Data()
    init(limit: Int) { self.limit = limit }

    func begin(expectedLength: Int64) throws {
        guard expectedLength <= Int64(limit) else { throw UpdateError.badManifest }
    }
    func receive(_ chunk: Data) throws {
        guard data.count + chunk.count <= limit else { throw UpdateError.badManifest }
        data.append(chunk)
    }
}

private final class FileSink: Sink, @unchecked Sendable {
    private let handle: FileHandle
    private let size: Int
    private let progress: @Sendable (Double) -> Void
    private var hasher = SHA256()
    private var received = 0

    init(file: URL, size: Int, progress: @escaping @Sendable (Double) -> Void) throws {
        guard FileManager.default.createFile(atPath: file.path, contents: nil, attributes: [.posixPermissions: 0o600]) else {
            throw UpdateError.replaceFailed
        }
        handle = try FileHandle(forWritingTo: file)
        self.size = size
        self.progress = progress
    }

    func begin(expectedLength: Int64) throws {
        // 服务器说了长度就先比一下；没说（-1）就边收边数。
        guard expectedLength < 0 || expectedLength == Int64(size) else { throw UpdateError.sizeMismatch }
    }

    func receive(_ data: Data) throws {
        received += data.count
        guard received <= size else { throw UpdateError.sizeMismatch }
        hasher.update(data: data)
        try handle.write(contentsOf: data)
        progress(Double(received) / Double(size))
    }

    func finish() throws -> String {
        try handle.close()
        guard received == size else { throw UpdateError.sizeMismatch }
        return hasher.finalize().hexString
    }
}

/// 一次请求：查每次跳转的地址、查状态码、把数据交给 sink。
private final class Transfer: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private static let maximumRedirects = 5
    private let policy: AddressPolicy
    private let sink: any Sink
    private var redirects = 0
    private var failure: (any Error)?
    /// 请求可能还没开始就被取消，这时结果比等它的人先到，先存着。
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Void, any Error>?
    private var outcome: Result<Void, any Error>?

    init(policy: AddressPolicy, sink: any Sink) {
        self.policy = policy
        self.sink = sink
    }

    func start(_ task: URLSessionDataTask) async throws {
        try await withCheckedThrowingContinuation { continuation in
            let outcome = lock.withLock {
                if self.outcome == nil { self.continuation = continuation }
                return self.outcome
            }
            if let outcome { continuation.resume(with: outcome) } else { task.resume() }
        }
    }

    private func finish(_ result: Result<Void, any Error>) {
        let waiting = lock.withLock {
            defer { continuation = nil }
            outcome = result
            return continuation
        }
        waiting?.resume(with: result)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        redirects += 1
        guard redirects <= Self.maximumRedirects, let url = request.url, policy.allows(url) else {
            stop(task, UpdateError.blockedAddress)
            return completionHandler(nil)
        }
        completionHandler(request)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        guard failure == nil else { return completionHandler(.cancel) }
        do {
            switch (response as? HTTPURLResponse)?.statusCode {
            case 200: try sink.begin(expectedLength: response.expectedContentLength)
            case 403, 429: throw UpdateError.rateLimited
            case 404, 410: throw UpdateError.notFound
            default: throw UpdateError.server
            }
            completionHandler(.allow)
        } catch {
            failure = error
            completionHandler(.cancel)
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard failure == nil else { return }
        do { try sink.receive(data) } catch { stop(dataTask, error) }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        var result = failure ?? error.map(Self.translate)
        // 跳转过就是 GitHub 回应过了，只是下载域名连不上，不能当成没联网。
        if redirects > 0, result as? UpdateError == .offline { result = UpdateError.server }
        finish(result.map { .failure($0) } ?? .success(()))
    }

    private func stop(_ task: URLSessionTask, _ error: any Error) {
        failure = failure ?? error
        task.cancel()
    }

    private static func translate(_ error: any Error) -> any Error {
        guard let error = error as? URLError else { return UpdateError.server }
        switch error.code {
        case .cancelled: return CancellationError()
        case .notConnectedToInternet, .cannotFindHost, .dnsLookupFailed, .cannotConnectToHost,
             .internationalRoamingOff, .dataNotAllowed: return UpdateError.offline
        case .timedOut: return UpdateError.timedOut
        case .networkConnectionLost: return UpdateError.interrupted
        // 跳到 file 这类地址时，系统自己先拦下来，不会问到上面的跳转检查。
        case .noPermissionsToReadFile, .unsupportedURL: return UpdateError.blockedAddress
        default: return UpdateError.server
        }
    }
}
