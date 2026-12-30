import Foundation
import Network
import Security

/// 住理的网络通道。水控的开水、停水接口也是 GET，所以必须区分“查询”和“指令”。
protocol WhxinnaTransport: Sendable {
    func get(_ url: URL, headers: [String: String]) async throws -> (status: Int, body: Data)
}

/// 只读查询用系统网络库，断线时允许系统换一条连接重试。
final class WhxinnaReadTransport: NSObject, WhxinnaTransport, URLSessionTaskDelegate, @unchecked Sendable {
    private lazy var session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForRequest = 25
        return URLSession(configuration: config, delegate: self, delegateQueue: nil)
    }()

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? { nil }

    func get(_ url: URL, headers: [String: String]) async throws -> (status: Int, body: Data) {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        for (key, value) in headers { request.setValue(value, forHTTPHeaderField: key) }
        let (body, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return (http.statusCode, body)
    }
}

/// 指令专用通道：每条指令新建一条连接，只写出一次，之后无论断线、超时还是出错都不重发。
///
/// 不能用 URLSession：它会在连接断开时自动重发 GET，而开水和停水正好都是 GET，重发一次就可能多开一单。
struct WhxinnaCommandTransport: WhxinnaTransport {
    /// 仅测试用：连本机回环服务时不加密。
    var plaintextForLoopbackTest = false

    func get(_ url: URL, headers: [String: String]) async throws -> (status: Int, body: Data) {
        guard let host = url.host, let port = NWEndpoint.Port(rawValue: UInt16(url.port ?? 443)),
              url.scheme == "https" || (plaintextForLoopbackTest && host == "127.0.0.1") else { throw URLError(.badURL) }
        let tcp = NWProtocolTCP.Options()
        tcp.connectionTimeout = 6
        let parameters: NWParameters
        if plaintextForLoopbackTest {
            parameters = NWParameters(tls: nil, tcp: tcp)
        } else {
            let tls = NWProtocolTLS.Options()
            sec_protocol_options_add_tls_application_protocol(tls.securityProtocolOptions, "http/1.1")
            sec_protocol_options_set_min_tls_protocol_version(tls.securityProtocolOptions, .TLSv12)
            parameters = NWParameters(tls: tls, tcp: tcp)
        }
        var target = url.path(percentEncoded: true)
        if target.isEmpty { target = "/" }
        if let query = url.query(percentEncoded: true) { target += "?" + query }
        var lines = ["GET \(target) HTTP/1.1", "Host: \(host)\(url.port.map { $0 == 443 ? "" : ":\($0)" } ?? "")",
                     "Accept: application/json", "Accept-Encoding: identity", "Connection: close"]
        for (key, value) in headers where !value.contains(where: \.isNewline) { lines.append("\(key): \(value)") }
        let message = Data((lines.joined(separator: "\r\n") + "\r\n\r\n").utf8)
        let connection = NWConnection(host: NWEndpoint.Host(host), port: port, using: parameters)
        return try await OneShot(connection: connection, message: message).run()
    }

    private final class OneShot: @unchecked Sendable {
        private let connection: NWConnection
        private let message: Data
        private let queue = DispatchQueue(label: "top.nyqking.usst.command")
        private var continuation: CheckedContinuation<(status: Int, body: Data), Error>?
        private var received = Data()
        private var sent = false
        private var finished = false

        init(connection: NWConnection, message: Data) {
            self.connection = connection
            self.message = message
        }

        func run() async throws -> (status: Int, body: Data) {
            try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { continuation in
                    queue.async {
                        if self.finished { return continuation.resume(throwing: CancellationError()) }
                        self.continuation = continuation
                        self.connection.stateUpdateHandler = { self.changed($0) }
                        self.connection.start(queue: self.queue)
                    }
                }
            } onCancel: {
                queue.async { self.finish(.failure(CancellationError())) }
            }
        }

        private func changed(_ state: NWConnection.State) {
            switch state {
            case .ready:
                guard !sent, !finished else { return }
                sent = true
                connection.send(content: message, completion: .contentProcessed { [weak self] error in
                    if let error { self?.finish(.failure(Self.translate(error))) }
                })
                receive()
            // 等待网络恢复再自动连上也算“稍后重发”，用户那时可能已经走开了。
            case .waiting(let error), .failed(let error): finish(.failure(Self.translate(error)))
            case .cancelled: finish(.failure(URLError(.networkConnectionLost)))
            default: break
            }
        }

        private func receive() {
            connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, complete, error in
                guard let self, !self.finished else { return }
                if let data { self.received.append(data) }
                if self.received.count > 2 * 1024 * 1024 { return self.finish(.failure(URLError(.dataLengthExceedsMaximum))) }
                do {
                    if let reply = try HTTPMessage.parse(self.received, closed: complete || error != nil) { return self.finish(.success(reply)) }
                } catch { return self.finish(.failure(error)) }
                if let error { return self.finish(.failure(Self.translate(error))) }
                if complete { return self.finish(.failure(URLError(.networkConnectionLost))) }
                self.receive()
            }
        }

        private func finish(_ result: Result<(status: Int, body: Data), Error>) {
            guard !finished else { return }
            finished = true
            connection.stateUpdateHandler = nil
            connection.cancel()
            continuation?.resume(with: result)
            continuation = nil
        }

        private static func translate(_ error: NWError) -> URLError {
            switch error {
            case .dns: return URLError(.cannotFindHost)
            case .tls: return URLError(.secureConnectionFailed)
            case .posix(.ETIMEDOUT): return URLError(.timedOut)
            case .posix(.ENETDOWN), .posix(.ENETUNREACH): return URLError(.notConnectedToInternet)
            default: return URLError(.networkConnectionLost)
            }
        }
    }
}

/// 最小的 HTTP/1.1 响应解析。内容不完整时返回 nil，不完整就断开算失败。
enum HTTPMessage {
    static func parse(_ data: Data, closed: Bool) throws -> (status: Int, body: Data)? {
        guard let split = data.range(of: Data("\r\n\r\n".utf8)) else {
            if data.count > 64 * 1024 { throw URLError(.badServerResponse) }
            return nil
        }
        let lines = String(decoding: data[data.startIndex..<split.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
        guard let first = lines.first?.groups(#"\AHTTP/1\.[01] ([1-5][0-9]{2})"#), let status = Int(first[1]) else {
            throw URLError(.badServerResponse)
        }
        let rest = data[split.upperBound...]
        // 100 Continue 之类的临时响应后面还有真正的响应。
        if status < 200 { return try parse(Data(rest), closed: closed) }
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            headers[line[..<colon].lowercased()] = String(line[line.index(after: colon)...]).trimmed
        }
        if status == 204 || status == 304 { return (status, Data()) }
        if headers["transfer-encoding"]?.lowercased().contains("chunked") == true {
            return try chunks(Data(rest)).map { (status, $0) }
        }
        if let length = headers["content-length"] {
            guard let count = Int(length), count >= 0 else { throw URLError(.badServerResponse) }
            return rest.count >= count ? (status, Data(rest.prefix(count))) : nil
        }
        return closed ? (status, Data(rest)) : nil
    }

    private static func chunks(_ data: Data) throws -> Data? {
        var out = Data(), index = 0
        let line = Data("\r\n".utf8)
        while true {
            guard let end = data.range(of: line, in: index..<data.count) else { return nil }
            let size = String(decoding: data[index..<end.lowerBound], as: UTF8.self).split(separator: ";").first.map(String.init) ?? ""
            guard let count = Int(size.trimmed, radix: 16), count >= 0 else { throw URLError(.badServerResponse) }
            if count == 0 { return out }
            guard end.upperBound + count + 2 <= data.count else { return nil }
            out.append(data[end.upperBound..<end.upperBound + count])
            index = end.upperBound + count + 2
        }
    }
}

struct TimedOut: Error {}

/// 到时就取消并抛出 TimedOut；外层任务被取消时抛出 CancellationError。
func withDeadline<T: Sendable>(_ seconds: Double, _ work: @escaping @Sendable () async throws -> T) async throws -> T {
    try await withThrowingTaskGroup(of: T.self) { group in
        group.addTask(operation: work)
        group.addTask {
            try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            throw TimedOut()
        }
        defer { group.cancelAll() }
        do { return try await group.next()! } catch {
            try Task.checkCancellation()
            throw error
        }
    }
}
