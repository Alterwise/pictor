import Foundation
import Network

/// 本机的假发布源，只为测试：记下收到的请求头，按路径回固定的内容，可以跳转、发一半就断、一直不回。
final class FakeServer: @unchecked Sendable {
    enum Reply {
        case ok(Data)
        case status(Int)
        case redirect(String)
        /// 说有 length 字节，发完 data 就断开。
        case cut(Data, length: Int)
        case silent
    }

    private let listener: NWListener
    private let queue = DispatchQueue(label: "fake-server")
    private var replies: [String: Reply]
    private var log: [String] = []

    func reply(to path: String, with reply: Reply) { queue.sync { replies[path] = reply } }

    var requests: [String] { queue.sync { log } }
    var base: URL { URL(string: "http://127.0.0.1:\(listener.port!.rawValue)")! }

    init(_ replies: [String: Reply]) async throws {
        self.replies = replies
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
        listener.newConnectionHandler = { [weak self] in self?.serve($0) }
        await withCheckedContinuation { (ready: CheckedContinuation<Void, Never>) in
            listener.stateUpdateHandler = { [listener] state in
                guard case .ready = state else { return }
                listener.stateUpdateHandler = nil
                ready.resume()
            }
            listener.start(queue: queue)
        }
    }
    deinit { listener.cancel() }

    private func serve(_ connection: NWConnection) {
        connection.start(queue: queue)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, _, _ in
            guard let self, let data else { return connection.cancel() }
            let request = String(decoding: data, as: UTF8.self)
            log.append(request)
            let path = request.split(separator: " ").dropFirst().first.map(String.init) ?? ""
            var head = "HTTP/1.1 "
            var body = Data()
            switch replies[path] ?? .status(404) {
            case let .ok(data): head += "200 OK\r\nContent-Length: \(data.count)\r\nSet-Cookie: id=1"; body = data
            case let .status(code): head += "\(code) X\r\nContent-Length: 0"
            case let .redirect(target): head += "302 Found\r\nContent-Length: 0\r\nLocation: \(target)"
            case let .cut(data, length): head += "200 OK\r\nContent-Length: \(length)"; body = data
            case .silent: return
            }
            var response = Data("\(head)\r\nConnection: close\r\n\r\n".utf8)
            response.append(body)
            connection.send(content: response, completion: .contentProcessed { _ in
                connection.cancel()
            })
        }
    }
}
