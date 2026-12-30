import Foundation
import Testing
@testable import UsstCore

@MainActor final class FakeAlipay: AlipayGateway {
    var auth = AlipayReply(status: "9000", result: "success=true&result_code=200&auth_code=temporary-auth-code&user_id=1")
    var paid = AlipayReply(status: "9000")
    var infos: [String] = [], orders: [String] = []
    var hook: (() -> Void)?
    func authorize(_ info: String) async -> AlipayReply { infos.append(info); hook?(); return auth }
    func pay(_ order: String) async -> AlipayReply { orders.append(order); hook?(); return paid }
}

/// 假的住理登录和充值服务，不发出真实请求。
@MainActor final class WalletFixture: @unchecked Sendable {
    static let connected = #"{"platform_token":"token","user_info":{"id":"u1","phone":"13800138000","staff_id":"s1","identity_code":"I1"},"project_info":{"server_addr":"https://school.example","project_id":"p1","projectname":"测试校区","server_appid":"a1","server_id":"i1","session_secret":"secret"}}"#
    let vault = MemoryVault(), alipay = FakeAlipay()
    var replies: [String: String] = [
        "/webapi/oauth/alipay/auth_info": #""apiname=com.alipay.account.auth&app_id=1&sign=abc%2B""#,
        "/webapi/oauth/login": connected,
        "/webapi/v1/recharge/list_recharge_quota": #"[{"id":"q20","quota":20.0,"gift":1},{"id":"q50","quota":"50"},{"id":"00000000-0000-0000-0000-000000000000","quota":1},{"id":"dup","quota":5},{"id":"dup","quota":6},{"id":"bad","quota":"x"}]"#,
        "/webapi/v1/recharge/createorder": #"{"order_id":"o1","out_trade_no":"t1","order_content":"signed-payload"}"#,
        "/webapi/v1/recharge/get_order_by_out_trade_no": #"{"out_trade_no":"t1","trade_status":"WAIT_BUYER_PAY"}"#,
    ]
    var raw: [String: String] = [:]
    var failures: [String: Error] = [:]
    var status: [String: Int] = [:]
    var calls: [(path: String, query: [String: String])] = []
    var commands: [String] = []

    struct Wire: WhxinnaTransport {
        let fixture: WalletFixture, command: Bool
        func get(_ url: URL, headers: [String: String]) async throws -> (status: Int, body: Data) { try await fixture.respond(url, command) }
    }
    private func respond(_ url: URL, _ command: Bool) throws -> (status: Int, body: Data) {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)!.queryItems ?? []
        calls.append((url.path, Dictionary(items.map { ($0.name, $0.value ?? "") }) { $1 }))
        if command { commands.append(url.path) }
        if let error = failures[url.path] { throw error }
        return (status[url.path] ?? 200, Data((raw[url.path] ?? #"{"result":true,"msg":"","data":\#(replies[url.path] ?? "{}")}"#).utf8))
    }
    func count(_ name: String) -> Int { calls.filter { $0.path.hasSuffix(name) }.count }
    func json(_ name: String, _ key: String) -> RawJSON { WhxinnaSigner.decode(calls.last { $0.path.hasSuffix(name) }!.query["base64_\(key)"]!) }

    lazy var account = WhxinnaAccount(api: WhxinnaAPI(reads: Wire(fixture: self, command: false), commands: Wire(fixture: self, command: true)), vault: vault, timeout: 3)

    func controller() async -> RechargeController {
        if account.login.connection == nil { _ = await account.signIn(with: alipay) }
        let control = account.recharge(account.login.connection!)
        control.pollPause = 0.001
        await control.load()
        return control
    }
    func pay(_ control: RechargeController, _ fen: Int = 2000, _ offer: RechargeOffer? = nil) async { await control.pay(fen, offer: offer, with: alipay) { true } }
    func trade(_ status: String, _ extra: String = "") { replies["/webapi/v1/recharge/get_order_by_out_trade_no"] = #"{"out_trade_no":"t1","trade_status":"\#(status)"\#(extra)}"# }
}

@MainActor @Suite struct AlipayLoginTests {
    let f = WalletFixture()
    static let unbound = #"{"result":false,"err_msg":"not_found","msg":"授权信息未找到"}"#

    @Test func authorizationLeadsToAConnectedWallet() async {
        #expect(await f.account.signIn(with: f.alipay) == nil)
        #expect(f.account.login.connection?.projectName == "测试校区" && f.vault.session?.token == "token")
        // 授权参数是住理签过名的，一个字都不能改。
        #expect(f.alipay.infos == ["apiname=com.alipay.account.auth&app_id=1&sign=abc%2B"])
        let grant = f.json("oauth/login", "authInfo")
        #expect(grant["auth_code"]?.content == "temporary-auth-code" && grant["oauth_type"]?.content == "alipay_app" && grant["sign_type"]?.content == "RSA")
        #expect(f.json("oauth/login", "systemInfo")["systemType"]?.content == "android" && f.commands.contains("/webapi/oauth/login"))
    }

    @Test func alipayRepliesAreToldApart() async {
        for (reply, text) in [(AlipayReply(status: "6001"), "已取消"), (.missing, "没有收到"), (.notInstalled, "没有安装支付宝"), (AlipayReply(status: "4000"), "4000"), (AlipayReply(status: "9000", result: "success=true"), "没有返回登录信息")] {
            f.alipay.auth = reply
            #expect(await f.account.signIn(with: f.alipay)?.contains(text) == true)
        }
        #expect(f.count("oauth/login") == 0)
        for result in ["a=1&auth_code=C1&b=2", #"{"auth_code="C1"}"#, "a%3D1%26auth_code%3DC1", "auth_code=C1"] { #expect(AlipayReply(status: "9000", result: result).authCode == "C1", "\(result)") }
        #expect(AlipayReply(status: "4000", result: "auth_code=C1").authCode == nil && AlipayReply(status: "9000", result: "my_auth_code=C1").authCode == nil)
    }

    @Test func firstLoginBindsAPhoneBySMS() async {
        f.raw["/webapi/oauth/login"] = Self.unbound
        #expect(await f.account.signIn(with: f.alipay) == nil)
        guard case .bindPhone = f.account.login else { Issue.record("应该进入绑定手机号"); return }
        #expect(await f.account.sendBindCode(phone: "123") != nil && f.count("get_auth_code") == 0)
        #expect(await f.account.sendBindCode(phone: "13800138000") == nil)
        #expect(f.calls.last?.query["auth_code"] == "temporary-auth-code" && f.calls.last?.query["phone"] == "13800138000")
        f.raw["/webapi/oauth/auth_by_code"] = #"{"result":false,"err_msg":"bad","msg":"短信验证码错误"}"#
        #expect(await f.account.bindPhone("13800138000", sms: "0000", password: "") == "短信验证码错误")
        guard case .bindPhone = f.account.login else { Issue.record("验证码错误应该留在绑定页"); return }
        f.raw = [:]
        #expect(await f.account.bindPhone("13800138000", sms: "123456", password: "") == nil)
        #expect(f.account.login.connection != nil && f.calls.last { $0.path.hasSuffix("auth_by_code") }?.query["code"] == "123456" && f.count("auth_by_password") == 0)
        #expect(f.json("auth_by_code", "userInfo")["password"] == nil)
    }

    @Test func firstLoginBindsAPhoneByPasswordOrCancels() async {
        f.raw["/webapi/oauth/login"] = Self.unbound
        _ = await f.account.signIn(with: f.alipay)
        f.account.signOut()
        guard case .signedOut = f.account.login else { Issue.record("取消后应该回到登录页"); return }
        #expect(await f.account.bindPhone("13800138000", sms: nil, password: "123456")?.contains("失效") == true && f.count("auth_by_password") == 0)
        _ = await f.account.signIn(with: f.alipay)
        f.raw = [:]
        #expect(await f.account.bindPhone("13800138000", sms: nil, password: "123456") == nil && f.account.login.connection != nil)
        #expect(f.json("auth_by_password", "userInfo")["password"]?.content == "123456" && f.vault.session.map { !"\($0)".contains("123456") } == true)
    }
}

@MainActor @Suite struct RechargeTests {
    let f = WalletFixture()

    @Test func amounts() {
        #expect(Recharge.fen("25") == 2500 && Recharge.fen(" 25.5 ") == 2550 && Recharge.fen("0.01") == 1 && Recharge.fen("20.000000") == 2000)
        for bad in ["", "-1", "1.234", "1e3", "１", ".5", "12345678", "1.", "abc"] { #expect(Recharge.fen(bad) == nil, "\(bad)") }
        #expect([2000, 2550, 2555, 5, 1].map(Recharge.yuan) == ["20.0", "25.5", "25.55", "0.05", "0.01"])
    }

    @Test func offerIsOrderedPaidAndCreditedOnce() async {
        let control = await f.controller()
        #expect(control.state.offers.map(\.id) == ["q20", "q50"] && control.state.offers[0].giftFen == 100)
        await f.pay(control, 2000, control.state.offers[0])
        #expect(f.alipay.orders == ["signed-payload"] && control.state.settlement == .pending && f.vault.recharges.values.map(\.tradeNo) == ["t1"])
        let record = f.json("createorder", "rechargerecord")
        #expect(record["recharge_value"] == .number("20.0") && record["quota_id"]?.content == "q20" && record["user_id"]?.content == "u1" && record["staff_id"]?.content == "s1"
            && record["trade_type"]?.content == "APP" && record["recharge_method"]?.content == "alipay" && record["isminiprogram"]?.content == "False")
        // 支付宝说成功不等于到账，也不能当作没付款放弃。
        await control.check()
        control.discard()
        #expect(control.state.settlement == .pending && control.state.paid && !control.state.canDiscard && f.vault.recharges.values.first?.paid == true)
        f.trade("TRADE_SUCCESS", #","recharge_value":20"#)
        await control.poll()
        #expect(control.state.settlement == .credited && f.vault.recharges.isEmpty && f.count("createorder") == 1)
        #expect(f.commands.filter { $0.contains("recharge") } == ["/webapi/v1/recharge/createorder"])
    }

    @Test func nothingNewWhileOneIsUnresolved() async {
        let control = await f.controller()
        await f.pay(control)
        await f.pay(control, 5000)
        await control.load()
        #expect(f.count("createorder") == 1 && f.alipay.orders.count == 1 && control.state.fen == 2000)
    }

    @Test func pendingOrderSurvivesARestart() async {
        await f.pay(await f.controller())
        let account = WhxinnaAccount(api: WhxinnaAPI(reads: WalletFixture.Wire(fixture: f, command: false), commands: WalletFixture.Wire(fixture: f, command: true)), vault: f.vault, timeout: 3)
        let again = account.recharge(account.login.connection!)
        #expect(again.state.settlement == .pending && again.state.fen == 2000 && !again.state.canDiscard)
        await f.pay(again)
        #expect(f.count("createorder") == 1)
        await again.check()
        #expect(again.state.paid && !again.state.canDiscard)
        // 一直没有结果时，一天后可以由用户自己放弃，不会永远卡住。
        #expect(f.vault.recharges.values.first?.discardable(Date(timeIntervalSinceNow: 90_000)) == true)
        f.trade("payed")
        await again.check()
        #expect(again.state.settlement == .credited)
    }

    @Test func refusalIsRetryableButSilenceIsNot() async {
        let control = await f.controller(), path = "/webapi/v1/recharge/createorder"
        f.raw[path] = #"{"result":false,"err_msg":"limit","msg":"金额超出限制"}"#
        await f.pay(control)
        #expect(control.state.problem == .refused("金额超出限制") && !control.state.unresolved)
        f.raw = [:]
        for broken in 0..<4 {
            f.raw = broken == 0 ? [path: "<html>"] : broken == 1 ? [path: #"{"result":true,"data":{"order_id":"o1"}}"#] : [:]
            f.status = broken == 2 ? [path: 502] : [:]
            f.failures = broken == 3 ? [path: URLError(.networkConnectionLost)] : [:]
            await f.pay(control)
            #expect(control.state.awaitingOrder && f.alipay.orders.isEmpty && f.vault.recharges.isEmpty, "\(broken)")
            let sent = f.count("createorder")
            await f.pay(control)
            #expect(f.count("createorder") == sent, "\(broken)")
            control.discard()
            #expect(!control.state.unresolved)
        }
    }

    @Test func lostOrCancelledCashierIsNotAResult() async {
        let control = await f.controller()
        f.alipay.paid = .missing
        await f.pay(control)
        #expect(control.state.settlement == .pending && !control.state.canDiscard)
        control.discard()
        #expect(control.state.unresolved)
        // 查到仍未付款后，用户可以自己确认放弃。
        await control.check()
        #expect(control.state.canDiscard)
        control.discard()
        #expect(!control.state.unresolved && f.vault.recharges.isEmpty)
        f.alipay.paid = AlipayReply(status: "6001")
        await f.pay(control)
        #expect(control.state.settlement == .pending && control.state.canDiscard)
    }

    @Test func wrongReceiptsNeverCredit() async {
        let control = await f.controller()
        await f.pay(control)
        f.trade("TRADE_SUCCESS", #","recharge_value":99"#)
        await control.poll()
        #expect(control.state.settlement == .pending && control.state.problem == .mismatch)
        f.replies["/webapi/v1/recharge/get_order_by_out_trade_no"] = #"{"out_trade_no":"t2","trade_status":"TRADE_SUCCESS"}"#
        await control.check()
        #expect(control.state.settlement == .pending)
        f.failures["/webapi/v1/recharge/get_order_by_out_trade_no"] = URLError(.timedOut)
        await control.check()
        #expect(control.state.settlement == .pending && f.vault.recharges.count == 1)
        f.failures = [:]
        f.trade("trade_closed")
        await control.check()
        #expect(control.state.settlement == .closed && f.vault.recharges.isEmpty)
    }

    @Test func nothingIsPaidWithoutARecord() async {
        let control = await f.controller()
        f.vault.persists = false
        await f.pay(control)
        #expect(f.alipay.orders.isEmpty && control.state.problem == .storage)
        let other = RechargeController(account: f.account, connection: f.account.login.connection!, vault: f.vault)
        await f.pay(other)
        #expect(other.state.problem == .storage && f.count("createorder") == 1)
    }

    @Test func leavingOrSwitchingNeverOpensTheCashier() async {
        let control = await f.controller()
        await control.pay(2000, with: f.alipay) { false }
        #expect(f.count("createorder") == 0)
        await control.pay(2000, with: f.alipay) { [f] in f.count("createorder") == 0 }
        #expect(f.count("createorder") == 1 && f.alipay.orders.isEmpty && control.state.settlement == .pending)
        f.account.signOut()
        await f.pay(control)
        await control.check()
        #expect(f.count("createorder") == 1 && f.vault.recharges.count == 1)
    }

    @Test func inventedOffersAndAmountsAreRefused() async {
        let control = await f.controller()
        await f.pay(control, 1, RechargeOffer(id: "q20", fen: 1, giftFen: 100, label: ""))
        await f.pay(control, 1, control.state.offers[0])
        await f.pay(control, 0)
        await f.pay(control, Recharge.limit + 1)
        #expect(f.count("createorder") == 0)
        await f.pay(control, 2550)
        #expect(f.json("createorder", "rechargerecord")["recharge_value"] == .number("25.5") && f.json("createorder", "rechargerecord")["quota_id"] == nil)
    }
}
