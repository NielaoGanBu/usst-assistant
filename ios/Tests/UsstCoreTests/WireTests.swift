import Foundation
import Network
import Testing
@testable import UsstCore

/// 本机回环服务，数清楚客户端到底发了几次请求。
final class LoopbackServer: @unchecked Sendable {
    enum Behaviour { case answer(String), hangUp, silent }
    private let listener: NWListener
    private let queue = DispatchQueue(label: "loopback")
    private let behaviour: Behaviour
    private var received = 0
    private var open: [NWConnection] = []
    var requests: Int { queue.sync { received } }

    init(_ behaviour: Behaviour) throws {
        self.behaviour = behaviour
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
        listener.newConnectionHandler = { [weak self] in self?.accept($0) }
    }

    func start() async throws -> URL {
        listener.start(queue: queue)
        for _ in 0..<200 {
            if let port = listener.port?.rawValue, port != 0 { return URL(string: "http://127.0.0.1:\(port)/webapi/v1/consume/create_order?a=1")! }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        throw URLError(.cannotConnectToHost)
    }

    func stop() { listener.cancel(); queue.sync { open.forEach { $0.cancel() } } }

    private func accept(_ connection: NWConnection) {
        open.append(connection)
        connection.start(queue: queue)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [self] data, _, _, _ in
            guard data?.isEmpty == false else { return }
            received += 1
            switch behaviour {
            case .answer(let text): connection.send(content: Data(text.utf8), completion: .contentProcessed { _ in connection.cancel() })
            case .hangUp: connection.cancel()
            case .silent: break
            }
        }
    }
}

@Suite struct WireTests {
    let transport = WhxinnaCommandTransport(plaintextForLoopbackTest: true)

    @Test func aCommandIsAnswered() async throws {
        let server = try LoopbackServer(.answer("HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n5\r\nhello\r\n1\r\n!\r\n0\r\n\r\n"))
        defer { server.stop() }
        let reply = try await transport.get(try await server.start(), headers: [:])
        #expect(reply.status == 200 && String(decoding: reply.body, as: UTF8.self) == "hello!" && server.requests == 1)
    }

    @Test func aDroppedConnectionIsNeverRetried() async throws {
        let server = try LoopbackServer(.hangUp)
        defer { server.stop() }
        let url = try await server.start()
        await #expect(throws: URLError.self) { try await transport.get(url, headers: [:]) }
        try await Task.sleep(nanoseconds: 800_000_000)
        #expect(server.requests == 1)
    }

    @Test func retryAfterIsNeverFollowed() async throws {
        let server = try LoopbackServer(.answer("HTTP/1.1 503 Busy\r\nRetry-After: 0\r\nContent-Length: 0\r\n\r\n"))
        defer { server.stop() }
        #expect(try await transport.get(try await server.start(), headers: [:]).status == 503)
        try await Task.sleep(nanoseconds: 500_000_000)
        #expect(server.requests == 1)
    }

    @Test func deadlineCancelsOnce() async throws {
        let server = try LoopbackServer(.silent)
        defer { server.stop() }
        let url = try await server.start()
        await #expect(throws: TimedOut.self) { try await withDeadline(0.3) { try await transport.get(url, headers: [:]) } }
        #expect(server.requests == 1)
    }

    @Test func truncatedRepliesAreNotAccepted() throws {
        #expect(try HTTPMessage.parse(Data("HTTP/1.1 200 OK\r\nContent-Length: 9\r\n\r\nhalf".utf8), closed: true) == nil)
        #expect(try HTTPMessage.parse(Data("HTTP/1.1 200 OK\r\n\r\nbody".utf8), closed: true)?.body == Data("body".utf8))
        #expect(throws: URLError.self) { try HTTPMessage.parse(Data("nonsense\r\n\r\n".utf8), closed: true) }
    }

    @Test func plainHTTPIsRefusedInProduction() async {
        await #expect(throws: URLError.self) { try await WhxinnaCommandTransport().get(URL(string: "http://127.0.0.1:9/")!, headers: [:]) }
    }

    @Test func signaturesMatchTheReference() throws {
        func fields(_ pairs: KeyValuePairs<String, RawJSON>) -> [RawJSON.Field] { pairs.map { .init(key: $0.key, value: $0.value) } }
        #expect(WhxinnaSigner.sign(fields(["noncestr": .string("A1b2C3d4E5f6G7h8"), "timestamp": .string("1700000000"), "phone": .string("13800138000")]),
                                   secret: WhxinnaSigner.platformSecret) == "1206758F972128E98156CE44E69FD9F3")
        let envelope = #"{"result":true,"msg":"","err_msg":null,"data":"eyJyb3dzIjpbXX0=","noncestr":"AbCdEf1234567890","timestamp":1700000999}"#
        guard case .object(let parts) = try RawJSON(parsing: envelope) else { return }
        #expect(WhxinnaSigner.query(parts) == "data=eyJyb3dzIjpbXX0=&noncestr=AbCdEf1234567890&result=true&timestamp=1700000999")
        let sign = WhxinnaSigner.sign(parts, secret: "s")
        #expect(WhxinnaSigner.verify(.object(parts + [.init(key: "sign", value: .string(sign))]), secret: "s"))
        #expect(!WhxinnaSigner.verify(.object(parts + [.init(key: "sign", value: .string("0000"))]), secret: "s"))
        let value = try RawJSON(parsing: #"{"school":"东区公寓","ok":false,"n":1.50}"#)
        #expect(WhxinnaSigner.decode(WhxinnaSigner.encode(value)) == value && value.json.contains("1.50"))
    }

    @Test func screenCodes() {
        let host = "zhuli.whxinna.com", number = "0000042"
        // 机器屏幕上的码，两种协议、任意长度的编号都要认。
        for raw in ["https://\(host)/#\(number)", "http://\(host)/#\(number)", "HTTPS://\(host)#\(number)", "  https://\(host)/#\(number) ",
                    "https://alipay-\(host)/#\(number)", "https://\(host)/?d=\(number)", "https://\(host)?d=\(number)"] {
            #expect(BathReference.display(raw)?.value == number && BathReference.parse(raw)?.value == number, "\(raw)")
        }
        for value in ["042", "00000042", "2310000042", "DEV-0042"] { #expect(BathReference.display("https://\(host)/#\(value)")?.value == value) }
        for raw in [number, "https://other.whxinna.com/#\(number)", "https://\(host).example/#\(number)", "https://\(host)@else.invalid/#\(number)", "https://user@\(host)/#\(number)",
                    "https://\(host):80/#\(number)", "https://\(host)/a/#\(number)", "https://\(host)//#\(number)", "https://\(host)/#", "https://\(host)/#/", "https://\(host)/#42",
                    "https://\(host)/#%30000042", "https://\(host)/#０００００４２", "https://\(host)/# \(number)", "https://\(host)/#\(number)\n", "https://\(host)/#\(number)/",
                    "https://\(host)/#\(number)&x=1", "https://\(host)/#\(number)?deviceId=other1", "https://\(host)/?d=\(number)&d=other1", "https://\(host)/#login", "https://\(host)/#route",
                    "https://\(host)/#13800138000", "https://\(host)/?deviceId=\(number)", "\nhttps://\(host)/#\(number)", "\thttps://\(host)/#\(number)",
                    "https://kb.nyqking.top/s/#\(number)", "usstkb://share/#\(number)", #"{"rollcallId":1,"courseId":2}"#, "/j?p=4~1234"] {
            #expect(BathReference.display(raw) == nil, "\(raw)")
            if raw != number, !raw.contains("deviceId=\(number)") { #expect(BathReference.parse(raw) == nil, "\(raw)") }
        }
    }

    @Test func otherDeviceCodes() {
        let host = "zhuli.whxinna.com", number = "0000042"
        for text in [#"{"rollcallId":22,"id":"1234"}"#, #"{"deviceId":"1234","deviceId":"9999"}"#, #"{"device_id":"1234","courseId":22}"#, #"{"share":"other1","id":"1234"}"#,
                     "https://\(host)/j?id=1234", "https://\(host)/device/1234?id=9999", "https://\(host)/?id=1234#9999", "https://\(host)/?deviceId=1234&device_no=9999", "13800138000"] {
            #expect(BathReference.parse(text) == nil, "\(text)")
        }
        for text in ["DEV-0042", "https://\(host)/#/bath?deviceId=DEV-0042", "https://\(host)/device/DEV-0042", #"{"device_no":"DEV-0042"}"#] {
            #expect(BathReference.parse(text)?.value == "DEV-0042", "\(text)")
        }
        #expect(BathReference.parse("12-34-56-ab-cd-ef")?.value == "12:34:56:AB:CD:EF")
        #expect(BathReference.parse("0a1b2c3d4e5f-1234567")?.value == "1234567")
        #expect(BathReference.parse("https://\(host)/#?deviceId=\(number)")?.value == number)
    }
}
