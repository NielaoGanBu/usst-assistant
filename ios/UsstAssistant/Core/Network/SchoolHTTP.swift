import Foundation

/// 登录已失效，需要到学校网页重新确认身份。
struct SignInRequired: LocalizedError, Equatable {
    var errorDescription: String? { "登录已失效，请重新登录学校账号" }
}

struct HTTPFailure: LocalizedError, Equatable {
    let status: Int
    var errorDescription: String? { status == 429 ? "学校服务限制了查询频率，请稍后再试" : "学校服务响应异常（\(status)）" }
}

struct Reply {
    var status: Int
    var location: String?
    var body: Data
    var contentType: String?
    /// 原始响应头，只用来写回 Cookie。
    var headers: [String: String] = [:]

    var text: String {
        let value = String(decoding: body, as: UTF8.self)
        return value.hasPrefix("\u{FEFF}") ? String(value.dropFirst()) : value
    }
    var isRedirect: Bool { [301, 302, 303, 307, 308].contains(status) }
}

/// 学校登录状态的仓库，这里只按地址取用和写回。
protocol CookieJar: Sendable {
    func header(for url: URL) async -> String
    func save(_ headers: [String: String], from url: URL) async
    /// 丢掉只属于这个站点的登录状态，不影响统一认证和其他站点。
    func forget(host: String) async
}

extension CookieJar { func forget(host: String) async {} }

protocol Transport: Sendable {
    func send(_ request: URLRequest) async throws -> Reply
}

enum CookieRules {
    /// WKHTTPCookieStore 会给出全部 Cookie，发送前必须按域、路径、有效期自己筛。
    static func header(_ cookies: [HTTPCookie], for url: URL, now: Date = Date()) -> String {
        guard let host = url.host?.lowercased() else { return "" }
        let path = url.path.isEmpty ? "/" : url.path
        return cookies.filter { cookie in
            if cookie.isSecure, url.scheme != "https" { return false }
            if let end = cookie.expiresDate, end <= now { return false }
            let domain = cookie.domain.lowercased()
            let hostMatch = domain.hasPrefix(".")
                ? host == String(domain.dropFirst()) || host.hasSuffix(domain)
                : host == domain
            return hostMatch && pathMatches(cookie.path, path)
        }
        .sorted { $0.path.count > $1.path.count }
        .map { "\($0.name)=\($0.value)" }
        .joined(separator: "; ")
    }

    private static func pathMatches(_ rule: String, _ path: String) -> Bool {
        if rule.isEmpty || rule == "/" || path == rule { return true }
        return path.hasPrefix(rule.hasSuffix("/") ? rule : rule + "/")
    }
}

/// 不自动跳转、不自动带 Cookie、不缓存。每一跳是否继续由调用方决定。
final class SchoolHTTP: NSObject, Transport, URLSessionTaskDelegate, @unchecked Sendable {
    static let userAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_6 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.6 Mobile/15E148 Safari/604.1"
    private lazy var session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieAcceptPolicy = .never
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 300
        return URLSession(configuration: config, delegate: self, delegateQueue: nil)
    }()

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? { nil }

    func send(_ request: URLRequest) async throws -> Reply {
        var request = request
        request.httpShouldHandleCookies = false
        if request.value(forHTTPHeaderField: "User-Agent") == nil {
            request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        guard data.count <= 64 * 1024 * 1024 else { throw ServiceError("校方响应过大") }
        var headers: [String: String] = [:]
        for (key, value) in http.allHeaderFields { headers["\(key)"] = "\(value)" }
        return Reply(status: http.statusCode, location: http.value(forHTTPHeaderField: "Location"), body: data,
                     contentType: http.value(forHTTPHeaderField: "Content-Type"), headers: headers)
    }
}

enum LoginPage {
    static func isLogin(_ body: String) -> Bool {
        let text = body.drop { $0.isWhitespace }
        guard text.hasPrefix("<") else { return false }
        let page = String(text)
        return page.range(of: "casLoginForm", options: .caseInsensitive) != nil
            || page.range(of: "login_slogin", options: .caseInsensitive) != nil
            || page.range(of: #"<input\b[^>]*type\s*=\s*["']?password"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// 401 或跳到 login/auth 才算登录失效。5xx、限流和普通跳转都不算退出登录。
    static func expired(_ status: Int, _ location: String?) -> Bool {
        if status == 401 { return true }
        guard (300...399).contains(status), let location, let path = URLComponents(string: location)?.path else { return false }
        return path.split(separator: "/").contains { ["login", "auth"].contains($0.lowercased()) }
    }
}

extension Dictionary where Key == String, Value == String {
    var formBody: Data {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._*")
        func escape(_ text: String) -> String { text.addingPercentEncoding(withAllowedCharacters: allowed.intersection(CharacterSet(charactersIn: Unicode.Scalar(0)...Unicode.Scalar(127)))) ?? "" }
        return Data(sorted { $0.key < $1.key }.map { "\(escape($0.key))=\(escape($0.value))" }.joined(separator: "&").utf8)
    }
}
