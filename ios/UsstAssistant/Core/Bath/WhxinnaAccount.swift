import Combine
import Foundation

/// 一次有效的住理登录。用对象身份比较，重新登录后旧页面的操作全部失效。
final class WalletConnection {
    let owner: String
    let projectName: String
    let phone: String

    init(_ session: WhxinnaSession) {
        let user = session.user, project = session.project
        let projectId = project.projectId.or(project.serverId).or(project.serverAppid).or(project.server)
        owner = [user.id.or(user.effectiveStaffId), projectId, user.effectiveStaffId, project.serverAppid.or(project.serverId)].joined(separator: "|")
        projectName = project.name.or("住理生活")
        phone = user.phone
    }
}

enum WalletLogin {
    case signedOut
    /// 这个支付宝第一次登录住理，要先绑定手机号。
    case bindPhone
    case chooseProject([WhxinnaProject])
    case connected(WalletConnection)
    var connection: WalletConnection? { if case .connected(let value) = self { return value } else { return nil } }
}

struct WalletBalance: Equatable { var availableFen: Int; var giftFen: Int; var frozenFen: Int; var coupons: Int; var at: Date }

enum WalletSignInResult: Equatable { case connected, captcha, rejected(String), network }

/// 住理账号：登录、选择学校项目、查余额。登录信息只存在本机钥匙串。
@MainActor final class WhxinnaAccount: ObservableObject {
    @Published private(set) var login = WalletLogin.signedOut
    private let api: WhxinnaAPI
    private let vault: WalletVault
    private let now: () -> Date
    private let timeout: Double
    private let deviceTimeout: Double
    private var controller: BathController?
    private var rechargeController: RechargeController?
    /// 支付宝给的临时登录码，只在绑定手机号期间留在内存里。
    private var authCode = ""
    /// 停水后每隔多少秒再看一次账单。
    var settlePause = 1.5

    var session: WhxinnaSession? { api.session }

    init(api: WhxinnaAPI, vault: WalletVault, now: @escaping () -> Date = Date.init, timeout: Double = 15, deviceTimeout: Double = 30) {
        self.api = api; self.vault = vault; self.now = now; self.timeout = timeout; self.deviceTimeout = deviceTimeout
        guard let saved = vault.readSession() else { return }
        if saved.isLoggedIn, saved.hasProject {
            api.use(saved)
            login = .connected(WalletConnection(saved))
        } else { vault.clearSession() }
    }

    func signIn(phone: String, password: String, captcha: String) async -> WalletSignInResult {
        let number = phone.trimmed
        guard number.matches("1[0-9]{10}") else { return .rejected("请填写 11 位手机号") }
        guard !password.isBlank else { return .rejected("请填写住理密码") }
        do {
            let session = try await call(timeout) { try await $0.login(phone: number, password: password, code: captcha.trimmed) }
            guard session.isLoggedIn else { return .rejected("住理没有返回登录信息，请稍后再试") }
            try await adopt(session)
            return .connected
        } catch let error as WhxinnaError {
            if error.status >= 500 { return .network }
            let reason = (error.code + " " + error.message).lowercased()
            if ["验证码", "图形验证", "captcha", "verify_code", "login_code"].contains(where: reason.contains) { return .captcha }
            return .rejected(BathFault.readable(error.message).or("手机号或密码不正确"))
        } catch { return .network }
    }

    private func adopt(_ session: WhxinnaSession) async throws {
        if session.hasProject { try pair(session) } else {
            login = .chooseProject(try await call(timeout) { try await $0.projects() })
        }
    }

    // MARK: 支付宝登录

    /// 返回要告诉用户的问题；成功或进入下一步时是 nil。
    func signIn(with alipay: AlipayGateway) async -> String? {
        guard case .signedOut = login else { return nil }
        do {
            let info = try await call(timeout) { try await $0.alipayAuthInfo() }
            guard !info.isBlank else { return "住理没有返回支付宝授权参数，请稍后再试" }
            // 用户在支付宝里停留多久都可以，不计入超时。
            let reply = await alipay.authorize(info)
            guard let code = reply.authCode else { return reply.authProblem }
            guard case .signedOut = login else { return nil }
            try await exchange(code)
            return nil
        } catch { return Self.reason(error) }
    }

    private func exchange(_ code: String) async throws {
        do {
            let session = try await call(timeout) { try await $0.login(alipay: code) }
            guard session.isLoggedIn else { throw WhxinnaError(code: "no_token", message: "住理没有返回登录信息，请稍后再试") }
            authCode = ""
            try await adopt(session)
        } catch let error as WhxinnaError {
            let text = (error.code + " " + error.message).lowercased()
            guard ["授权信息未找到", "未绑定", "openid", "not_found", "unbind"].contains(where: text.contains) else { throw error }
            authCode = code
            login = .bindPhone
        }
    }

    func sendBindCode(phone: String) async -> String? {
        guard phone.trimmed.matches("1[0-9]{10}") else { return "请填写 11 位手机号" }
        guard !authCode.isEmpty else { return "支付宝授权已失效，请返回重新登录" }
        do {
            let code = authCode
            try await call(timeout) { try await $0.sendBindCode(phone: phone.trimmed, alipay: code) }
            return nil
        } catch { return Self.reason(error) }
    }

    /// sms 为 nil 时用住理密码绑定。
    func bindPhone(_ phone: String, sms: String?, password: String) async -> String? {
        guard phone.trimmed.matches("1[0-9]{10}") else { return "请填写 11 位手机号" }
        guard !authCode.isEmpty else { return "支付宝授权已失效，请返回重新登录" }
        do {
            let code = authCode
            try await call(timeout) { try await $0.bind(phone: phone.trimmed, sms: sms?.trimmed, password: password.trimmed, alipay: code) }
            try await exchange(code)
            if case .bindPhone = login { return "绑定已提交，但住理还没有确认，请稍后再试" }
            return nil
        } catch { return Self.reason(error) }
    }

    private static func reason(_ error: Error) -> String {
        guard let error = error as? WhxinnaError else { return "暂时无法连接住理，请稍后重试" }
        return error.status >= 500 ? "住理服务暂时不可用，请稍后重试" : BathFault.readable(error.message).or("住理没有接受这次登录，请重试")
    }

    func captcha(phone: String) async throws -> String { try await call(timeout) { try await $0.captcha(phone: phone) } }

    func choose(_ project: WhxinnaProject) async throws {
        var session = try await call(timeout) { try await $0.bind(project: project.projectId) }
        if session.project.name.isBlank {
            session.project.name = project.name
            api.use(session)
        }
        try pair(session)
    }

    private func pair(_ session: WhxinnaSession) throws {
        guard session.hasProject else { throw WhxinnaError(code: "no_project", message: "住理没有返回学校服务器，请重新选择") }
        try vault.writeSession(session)
        login = .connected(WalletConnection(session))
    }

    /// 退出登录。未结清用水的凭据会保留，下次登录同一账号时继续核对。
    func signOut() {
        controller?.leave()
        controller = nil
        rechargeController = nil
        authCode = ""
        vault.clearSession()
        api.use(nil)
        login = .signedOut
    }

    func water(_ connection: WalletConnection) -> BathController {
        if let controller, controller.connection === connection { return controller }
        let next = BathController(account: self, connection: connection, vault: vault, now: now)
        controller = next
        return next
    }

    func recharge(_ connection: WalletConnection) -> RechargeController {
        if let rechargeController, rechargeController.connection === connection { return rechargeController }
        let next = RechargeController(account: self, connection: connection, vault: vault)
        rechargeController = next
        return next
    }

    func walletCall<T: Sendable>(_ connection: WalletConnection, _ request: @escaping @MainActor @Sendable (WhxinnaAPI) async throws -> T) async throws -> T {
        guard isCurrent(connection) else { throw WalletChanged() }
        let result = try await call(timeout, request)
        guard isCurrent(connection) else { throw WalletChanged() }
        return result
    }

    func isCurrent(_ connection: WalletConnection) -> Bool {
        guard login.connection === connection, let session = api.session, session.isLoggedIn, session.hasProject else { return false }
        return WalletConnection(session).owner == connection.owner
    }

    func waterCall<T: Sendable>(_ connection: WalletConnection, _ step: BathStep,
                                _ request: @escaping @MainActor @Sendable (WhxinnaAPI) async throws -> T) async throws -> T {
        guard isCurrent(connection) else { throw WalletChanged() }
        let result = try await call(step.waitsForDevice ? deviceTimeout : timeout, request)
        guard isCurrent(connection) else { throw WalletChanged() }
        return result
    }

    /// 实测 staff/wallet 可能全是 0，而真正的余额在关联账户或支付方式里，所以依次回退。
    func balance(_ connection: WalletConnection) async throws -> WalletBalance {
        guard isCurrent(connection) else { throw WalletChanged() }
        var failure: Error?
        var wallet: RawJSON?
        do { wallet = try await call(timeout) { try await $0.wallet() } } catch { failure = error }
        guard isCurrent(connection) else { throw failure ?? WalletChanged() }
        let gift = wallet?.fen("gift_balance_fen", "gift_balance", "give_money", "subsidy_balance", "bonus_balance") ?? 0
        let main = wallet?.fen("balance_fen", "balance", "money", "account_balance", "wallet_balance", "cash_balance") ?? 0
        let total = wallet?.fen("total_balance_fen", "total_balance") ?? 0
        var available = total > 0 ? total : main + gift
        var coupons = wallet?.number("cash_coupon_count", "coupon_count") ?? 0
        var answered = wallet != nil
        if available <= 0, let related = try? await call(timeout, { try await $0.related() }) {
            answered = true
            available = related.fen("balance_fen", "balance", "related_staff_balance", "money")
            if coupons == 0 { coupons = related.number("cash_coupon_count", "coupon_count") }
        }
        if available <= 0, let methods = try? await call(timeout, { try await $0.payMethods() }) {
            available = methods.first { ["balance", "1"].contains($0.channel) }?.balanceFen ?? 0
        }
        guard isCurrent(connection) else { throw WalletChanged() }
        if available <= 0, answered { available = api.session?.user.balanceFen ?? 0 }
        // 主查询失败又没有别的正数来源，是出错，不是余额为零。
        if available <= 0, wallet == nil { throw failure ?? UnconfirmedResponse() }
        return WalletBalance(availableFen: max(0, available), giftFen: gift, frozenFen: wallet?.fen("frozen_balance_fen", "frozen_balance") ?? 0,
                             coupons: coupons, at: now())
    }

    private func call<T: Sendable>(_ seconds: Double, _ request: @escaping @MainActor @Sendable (WhxinnaAPI) async throws -> T) async throws -> T {
        let active = api.session, api = api
        do { return try await withDeadline(seconds) { try await request(api) } } catch let error as WhxinnaError {
            if error.needsLogin, active != nil, api.session == active { signOut() }
            throw error
        }
    }
}
