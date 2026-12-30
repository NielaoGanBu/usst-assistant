import Foundation

/// 只使用学校已颁发的网页会话。密码、验证码和二次确认始终在校方网页上完成。
/// 每一跳只带目标地址自己的 Cookie，不转发前一个站点的。
struct SchoolPortal: Sendable {
    enum Service: Sendable {
        case academic, dorm, learning
        var entry: String {
            switch self {
            case .academic: return "https://jwgl.usst.edu.cn/sso/jziotlogin"
            case .dorm: return "https://ssgl.usst.edu.cn/"
            case .learning: return "https://1906.usst.edu.cn/login"
            }
        }
        var host: String {
            switch self {
            case .academic: return "jwgl.usst.edu.cn"
            case .dorm: return "ssgl.usst.edu.cn"
            case .learning: return "1906.usst.edu.cn"
            }
        }
    }

    static let jwgl = "https://jwgl.usst.edu.cn"
    static let dormFees = "https://ssgl.usst.edu.cn/api/Voucher/GetDormElectricityFees"
    static let dormLogin = "https://ids6.usst.edu.cn/authserver/login?service=https%3A%2F%2Fssgl.usst.edu.cn%2Fdefault.aspx"
    private static let hosts: Set = ["jwgl.usst.edu.cn", "ids6.usst.edu.cn", "ehall.usst.edu.cn", "1906.usst.edu.cn"]

    let transport: Transport
    let cookies: CookieJar

    // MARK: 可信地址

    static func trusted(_ url: String) -> Bool {
        guard let u = URLComponents(string: url), u.scheme == "https", u.user == nil, u.password == nil,
              let host = u.host, hosts.contains(host) else { return false }
        if u.port == nil || u.port == 443 { return true }
        // 畅课的统一认证中间页用单独端口，不能当成已登录的畅课首页。
        return host == "1906.usst.edu.cn" && u.port == 8600
            && u.percentEncodedPath.hasPrefix("/auth/realms/usst/") && !u.path.contains("..")
    }

    static func trustedDorm(_ url: String) -> Bool {
        guard let u = URLComponents(string: url), u.scheme == "https", u.user == nil, u.password == nil,
              u.port == nil || u.port == 443, !u.path.contains("..") else { return false }
        return u.host == Service.dorm.host || (u.host == "ids6.usst.edu.cn" && u.path.hasPrefix("/authserver/"))
    }

    /// 学校入口可能跳到 http://ehall…，在请求发出前升级成同站 HTTPS，参数和票据原样保留。
    static func navigation(_ url: String) -> String? {
        if trusted(url) { return url }
        guard let u = URLComponents(string: url), u.scheme == "http", let host = u.host, hosts.contains(host),
              u.user == nil, u.port == nil || u.port == 80 else { return nil }
        let rest = url.dropFirst("http://".count).drop { !"/?#".contains($0) }
        let safe = "https://\(host)\(rest)"
        return trusted(safe) ? safe : nil
    }

    private static func navigation(_ url: String, for service: Service) -> String? {
        guard service == .dorm else { return navigation(url) }
        guard trustedDorm(url), let path = URLComponents(string: url)?.path,
              !path.split(separator: "/").contains(where: { $0.lowercased() == "api" }) else { return nil }
        return url
    }

    // MARK: 请求

    private func exchange(_ address: String, form: [String: String]? = nil, service: Service = .academic) async throws -> Reply {
        guard service == .dorm ? form == nil && Self.trustedDorm(address) : Self.trusted(address),
              let url = URL(string: address) else { throw ServiceError("不是可信的学校地址") }
        var request = URLRequest(url: url, timeoutInterval: service == .dorm ? 8 : 20)
        let cookie = await cookies.header(for: url)
        if !cookie.isEmpty { request.setValue(cookie, forHTTPHeaderField: "Cookie") }
        if address == Self.dormFees {
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            request.setValue("no-store", forHTTPHeaderField: "Cache-Control")
        }
        if let form {
            request.httpMethod = "POST"
            request.httpBody = form.formBody
            request.setValue("application/json, text/javascript, */*", forHTTPHeaderField: "Accept")
            request.setValue("XMLHttpRequest", forHTTPHeaderField: "X-Requested-With")
            request.setValue("application/x-www-form-urlencoded; charset=UTF-8", forHTTPHeaderField: "Content-Type")
            request.setValue(Self.jwgl, forHTTPHeaderField: "Origin")
            request.setValue("\(Self.jwgl)/jwglxt/xtgl/index_initMenu.html", forHTTPHeaderField: "Referer")
        }
        let reply = try await transport.send(request)
        try Task.checkCancellation()
        // 正方教务对没登录的接口请求返回空正文 901。
        let expired = [401, 403].contains(reply.status) || (reply.status == 901 && url.host == Service.academic.host)
        if !expired, !(200...399).contains(reply.status) { throw HTTPFailure(status: reply.status) }
        if !expired || service == .dorm { await cookies.save(reply.headers, from: url) }
        if expired { throw SignInRequired() }
        return reply
    }

    /// 只让 GET 经过学校统一认证跳转。遇到登录页就交还给可见的网页。返回是否经过了认证站。
    @discardableResult
    func resume(_ service: Service, from first: String? = nil) async throws -> Bool {
        var address = first ?? service.entry
        var visited = Set<String>()
        var mayReturnHome = false
        for _ in 0..<12 {
            if !visited.insert(address).inserted {
                // 认证票据写入 Cookie 后，可以再回一次最初的首页。
                guard mayReturnHome, address == service.entry else { throw SignInRequired() }
                mayReturnHome = false
            }
            let reply = try await exchange(address, service: service)
            let here = URLComponents(string: address)
            if reply.status == 200 {
                if here?.host != service.host || here?.port == 8600 || (here?.path ?? "").contains("login_slogin")
                    || LoginPage.isLogin(reply.text) { throw SignInRequired() }
                return visited.contains { URLComponents(string: $0)?.host == "ids6.usst.edu.cn" }
            }
            guard reply.isRedirect, let location = reply.location, !location.isBlank,
                  let next = URL(string: location, relativeTo: URL(string: address))?.absoluteString,
                  let safe = Self.navigation(next, for: service) else { throw SignInRequired() }
            if service != .academic, here?.host == service.host, here?.port != 8600, address != service.entry,
               reply.headers.keys.contains(where: { $0.lowercased() == "set-cookie" }) { mayReturnHome = true }
            address = safe
        }
        throw SignInRequired()
    }

    func read(_ path: String, _ form: [String: String]?) async throws -> String {
        precondition(path.hasPrefix("/jwglxt/") && !path.contains("..") && !path.contains("#"))
        let reply = try await exchange(Self.jwgl + path, form: form)
        let text = reply.text
        if reply.status != 200 || LoginPage.isLogin(text) { throw SignInRequired() }
        return text
    }

    func dormFees() async throws -> Reply {
        let reply = try await exchange(Self.dormFees, service: .dorm)
        if reply.isRedirect || LoginPage.isLogin(reply.text) { throw SignInRequired() }
        return reply
    }
}
