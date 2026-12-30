import Foundation
import Testing
@testable import UsstCore

@Suite struct RenewalTests {
    /// 模拟学校：会话有效与否只看 alive；统一认证还在不在看 cas。
    final class School: Transport, CookieJar, @unchecked Sendable {
        private let lock = NSLock()
        private var _alive = false, _cas = true, _user = 7, _down = false, _logins = 0, _submits = 0, _forgotten: [String] = []
        var alive: Bool { get { lock.withLock { _alive } } set { lock.withLock { _alive = newValue } } }
        var cas: Bool { get { lock.withLock { _cas } } set { lock.withLock { _cas = newValue } } }
        var user: Int { get { lock.withLock { _user } } set { lock.withLock { _user = newValue } } }
        var down: Bool { get { lock.withLock { _down } } set { lock.withLock { _down = newValue } } }
        var logins: Int { lock.withLock { _logins } }
        var submits: Int { lock.withLock { _submits } }
        var forgotten: [String] { lock.withLock { _forgotten } }

        func header(for url: URL) async -> String { "session=x" }
        func save(_ headers: [String: String], from url: URL) async {}
        func forget(host: String) async { lock.withLock { _forgotten.append(host); _alive = false } }

        func send(_ request: URLRequest) async throws -> Reply {
            let url = request.url!.absoluteString
            func reply(_ status: Int, _ location: String? = nil, _ body: String = "", cookie: Bool = false) -> Reply {
                Reply(status: status, location: location, body: Data(body.utf8), headers: cookie ? ["Set-Cookie": "session=y"] : [:])
            }
            switch url {
            case "https://1906.usst.edu.cn/login":
                if alive { return reply(302, "/user/index") }
                lock.withLock { _logins += 1 }
                return reply(302, "https://1906.usst.edu.cn:8600/auth/realms/usst/protocol/cas/login?service=x")
            case let broker where broker.contains(":8600"): return reply(303, "http://ehall.usst.edu.cn/amp-auth-adapter/login?service=y", cookie: true)
            case let hall where hall.hasPrefix("https://ehall"): return reply(302, "https://ids6.usst.edu.cn/authserver/login?service=z")
            case let auth where auth.hasPrefix("https://ids6"):
                if down { throw URLError(.timedOut) }
                try await Task.sleep(nanoseconds: 20_000_000)
                return cas ? reply(302, "https://1906.usst.edu.cn/login?ticket=ST") : reply(200, nil, "<form id='casLoginForm'>")
            case "https://1906.usst.edu.cn/login?ticket=ST":
                alive = true
                return reply(302, "/login", cookie: true)
            case "https://1906.usst.edu.cn/user/index": return alive ? reply(200, nil, "<div data-id='\(user)' id='userId'>") : reply(302, "/login")
            default:
                guard alive else { return reply(401) }
                if url.hasSuffix("answer_self_registration_rollcall") { lock.withLock { _submits += 1 }; return reply(200, nil, #"{"status":"on_call"}"#) }
                return reply(200, nil, #"{"semesters":[{"id":2,"name":"秋"}],"todo_list":[]}"#)
            }
        }
    }

    private func api(_ school: School, owner: Int64? = 7) -> LearningAPI {
        LearningAPI(transport: school, cookies: school, device: "d", renewal: SchoolRenewal(owner: owner))
    }

    @Test func expiredSessionComesBackWithoutThePassword() async throws {
        let school = School(), api = api(school)
        async let a = api.semesters(), b = api.todos(), c = api.semesters()
        let (first, second, third) = try await (a, b, c)
        #expect(first.count == 1 && second.isEmpty && third.count == 1)
        #expect(school.logins == 1, "同时失败的请求只续一次")
        school.alive = false
        #expect(try await api.answerSelf(9).ok)
        #expect(school.logins == 2 && school.submits == 1, "续登后签到只提交一次")
    }

    @Test func asksForThePasswordOnceAndStopsTrying() async throws {
        let school = School(), api = api(school)
        school.cas = false
        for _ in 0..<3 { await #expect(throws: SignInRequired.self) { try await api.todos() } }
        #expect(school.logins == 1)
        school.cas = true
        await api.renewal.reset(owner: 7)
        #expect(try await api.todos().isEmpty)
    }

    @Test func networkTroubleIsNotSignedOut() async throws {
        let school = School(), api = api(school)
        school.down = true
        await #expect(throws: URLError.self) { try await api.todos() }
        school.down = false
        #expect(try await api.todos().isEmpty)
    }

    @Test func anotherPersonsSessionIsDropped() async {
        let school = School(), api = api(school)
        school.user = 8
        await #expect(throws: SignInRequired.self) { try await api.todos() }
        #expect(school.forgotten == ["1906.usst.edu.cn"] && !school.alive)
    }

    @Test func signingOutStopsRenewal() async {
        let school = School(), api = api(school)
        let pending = Task { try await api.todos() }
        try? await Task.sleep(nanoseconds: 8_000_000)
        await api.renewal.stop()
        _ = await pending.result
        #expect(!school.alive)
        await #expect(throws: SignInRequired.self) { try await api.todos() }
    }

    @Test func forgettingOneSiteKeepsTheRest() {
        var shelf = CookieShelf()
        for host in ["1906.usst.edu.cn", "ids6.usst.edu.cn"] { shelf.absorb(["Set-Cookie": "a=1; Path=/"], from: URL(string: "https://\(host)/")!) }
        shelf.forget(host: "1906.usst.edu.cn")
        #expect(shelf.cookies.map(\.domain) == ["ids6.usst.edu.cn"])
    }
}
