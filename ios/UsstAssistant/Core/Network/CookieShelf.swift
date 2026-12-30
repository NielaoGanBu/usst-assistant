import Foundation

/// 学校站点的 Cookie。接口请求只看这一份，登录网页打开时再和 WebKit 对齐。
struct CookieShelf {
    private(set) var cookies: [HTTPCookie] = []

    private struct Saved: Codable {
        var name: String, value: String, domain: String, path: String
        var expires: Date?
        var secure: Bool
        var httpOnly: Bool?

        init(_ cookie: HTTPCookie) {
            name = cookie.name; value = cookie.value; domain = cookie.domain; path = cookie.path
            expires = cookie.expiresDate; secure = cookie.isSecure; httpOnly = cookie.isHTTPOnly
        }

        var cookie: HTTPCookie? {
            var fields: [HTTPCookiePropertyKey: Any] = [.name: name, .value: value, .domain: domain, .path: path]
            if let expires { fields[.expires] = expires }
            if secure { fields[.secure] = "TRUE" }
            if httpOnly == true { fields[HTTPCookiePropertyKey("HttpOnly")] = "TRUE" }
            return HTTPCookie(properties: fields)
        }
    }

    init() {}
    init(data: Data?) {
        let saved = data.flatMap { try? JSONDecoder().decode([Saved].self, from: $0) } ?? []
        replace(with: saved.compactMap(\.cookie))
    }
    var data: Data? { try? JSONEncoder().encode(cookies.map(Saved.init)) }

    static func isSchool(_ cookie: HTTPCookie) -> Bool {
        let domain = cookie.domain.lowercased()
        return domain == "usst.edu.cn" || domain.hasSuffix(".usst.edu.cn")
    }
    static func key(_ cookie: HTTPCookie) -> String { "\(cookie.name)|\(cookie.domain.lowercased())|\(cookie.path)" }

    func has(_ cookie: HTTPCookie) -> Bool { cookies.contains { Self.key($0) == Self.key(cookie) } }

    mutating func replace(with next: [HTTPCookie], now: Date = Date()) {
        cookies = next.filter { Self.isSchool($0) && ($0.expiresDate.map { $0 > now } ?? true) }
    }

    /// 写回一次响应里的 Set-Cookie。返回有没有变化。
    @discardableResult
    mutating func absorb(_ headers: [String: String], from url: URL, now: Date = Date()) -> Bool {
        // 系统解析只认 Set-Cookie 这种写法，HTTP/2 里可能是全小写。
        guard let line = headers.first(where: { $0.key.lowercased() == "set-cookie" })?.value else { return false }
        for cookie in HTTPCookie.cookies(withResponseHeaderFields: ["Set-Cookie": line], for: url) where Self.isSchool(cookie) {
            cookies.removeAll { Self.key($0) == Self.key(cookie) }
            if cookie.expiresDate.map({ $0 > now }) ?? true { cookies.append(cookie) }
        }
        return true
    }

    mutating func forget(host: String) { cookies.removeAll { $0.domain.lowercased() == host } }

    func header(for url: URL, now: Date = Date()) -> String { CookieRules.header(cookies, for: url, now: now) }
}
