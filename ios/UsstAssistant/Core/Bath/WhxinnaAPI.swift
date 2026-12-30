import Foundation

struct WhxinnaError: LocalizedError, Equatable {
    var code: String
    var message: String
    var status = 200
    var needsLogin = false
    var errorDescription: String? { message }
    /// 服务明确拒绝了这次请求。丢失或损坏的回复不算拒绝。
    var refused: Bool { status == 200 && !needsLogin }
}

/// 住理生活接口。请求只发往住理平台和它指定的学校项目服务器。
@MainActor final class WhxinnaAPI {
    private(set) var session: WhxinnaSession?
    private let reads: WhxinnaTransport
    private let commands: WhxinnaTransport

    init(reads: WhxinnaTransport = WhxinnaReadTransport(), commands: WhxinnaTransport = WhxinnaCommandTransport()) {
        self.reads = reads
        self.commands = commands
    }

    func use(_ session: WhxinnaSession?) { self.session = session }

    /// 纯查询。没列在这里的一律当成会动水或动钱的指令，只发送一次。
    static let repeatable: Set<String> = [
        "/webapi/projects/list", "/webapi/v1/device/get_by_id", "/webapi/v1/device/get_by_mac",
        "/webapi/v1/device/list_room_device_by_consume_type", "/webapi/v1/device/refresh_device_status",
        "/webapi/v1/device_chargerule/get", "/webapi/v1/consume/get_staff_consumeing",
        "/webapi/v1/consume/list_record_by_staffid", "/webapi/v1/staff/get_bill_detail_by_id",
        "/webapi/v1/staff/get_user_related_details", "/webapi/v1/staff/get_user_detail_by_id", "/webapi/v1/staff/query_pay_method",
        "/webapi/v1/staff/query_pending_order", "/webapi/v1/staff/wallet",
        "/webapi/v1/recharge/list_recharge_quota", "/webapi/v1/recharge/get_order_by_out_trade_no",
    ]

    // MARK: 登录与项目

    func login(phone: String, password: String, code: String) async throws -> WhxinnaSession {
        let data = try await platform("/webapi/users/login", [
            ("phone", .string(phone)), ("pwd", .string(password)), ("code", .string(code)), ("appVersion", .string("3.11.46")),
            // 住理按安卓客户端的参数校验，参考实现只验证过这一组。
            ("systemType", .string("android")), ("deviceModel", .string("iPhone")), ("systemVersion", .string("14")), ("deviceToken", .string("")),
            ("user_extends", .object([.init(key: "isAlipayAppExist", value: .bool(false))])),
        ])
        return adopt(data, phone: phone)
    }

    private func adopt(_ data: RawJSON, phone: String = "") -> WhxinnaSession {
        let project = data["server_info"] ?? data["project_info"]
        let next = WhxinnaSession(token: data.text("platform_token", "token"),
                                  user: WhxinnaUser(data["user_info"].flatMap { $0.isObject ? $0 : nil } ?? data, phone: phone),
                                  project: project.flatMap { $0.isObject ? WhxinnaProject($0) : nil } ?? WhxinnaProject())
        session = next
        return next
    }

    // MARK: 支付宝授权登录

    /// 住理服务器签名的授权参数，原样交给支付宝。
    func alipayAuthInfo() async throws -> String {
        let data = try await platform("/webapi/oauth/alipay/auth_info", [])
        return data.content ?? data.text("auth_info", "info", "data")
    }

    private static let system = RawJSON.object([
        .init(key: "appVersion", value: .string("3.11.46")), .init(key: "systemType", value: .string("android")),
        .init(key: "systemVersion", value: .string("14")), .init(key: "deviceModel", value: .string("iPhone")), .init(key: "deviceToken", value: .string("")),
    ])
    private func grant(_ code: String) -> RawJSON {
        .object([.init(key: "auth_code", value: .string(code)), .init(key: "oauth_type", value: .string("alipay_app")), .init(key: "sign_type", value: .string("RSA"))])
    }

    func login(alipay code: String) async throws -> WhxinnaSession {
        adopt(try await platform("/webapi/oauth/login", [("systemInfo", Self.system), ("authInfo", grant(code)), ("app_version", .string("3.11.46"))]))
    }

    /// 首次用支付宝登录要绑定手机号，这里请求短信验证码。
    func sendBindCode(phone: String, alipay code: String) async throws {
        _ = try await platform("/webapi/oauth/get_auth_code", [("phone", .string(phone)), ("oauth_type", .string("alipay_app")), ("auth_code", .string(code))])
    }

    /// 用短信验证码绑定；没有验证码时用住理密码绑定。
    func bind(phone: String, sms: String?, password: String, alipay code: String) async throws {
        let user = [RawJSON.Field(key: "phone", value: .string(phone))] + (password.isBlank ? [] : [.init(key: "password", value: .string(password))])
        _ = try await platform(sms == nil ? "/webapi/oauth/auth_by_password" : "/webapi/oauth/auth_by_code",
                               [("systemInfo", Self.system), ("userInfo", .object(user)), ("authInfo", grant(code))] + (sms.map { [("code", .string($0))] } ?? []))
    }

    /// 返回图片内容：可能是 SVG 文字，也可能是 base64 图片。
    func captcha(phone: String) async throws -> String {
        let data = try await platform("/webapi/users/get_login_code", [("phone", .string(phone))])
        return data.content ?? data.text("codeImg", "code_img", "svg", "img", "image", "html", "code", "data")
    }

    func projects() async throws -> [WhxinnaProject] {
        try await platform("/webapi/projects/list", []).list("projects", "rows", "list").filter(\.isObject).map(WhxinnaProject.choice)
    }

    func bind(project id: String) async throws -> WhxinnaSession {
        guard var next = session else { throw Self.signedOut }
        let data = try await platform("/webapi/v2/user/bind_project", [("phone", .string(next.user.phone)), ("project_id", .string(id))])
        if let user = data["user_info"], user.isObject { next.user = next.user.merged(WhxinnaUser(user)) }
        let project = (data["server_info"] ?? data["project_info"]).flatMap { $0.isObject ? $0 : nil } ?? data
        next.project = WhxinnaProject(project, id: id)
        session = next
        return next
    }

    // MARK: 余额

    func wallet() async throws -> RawJSON { try await project("/webapi/v1/staff/wallet", staffId("id")) }
    func related() async throws -> RawJSON { try await project("/webapi/v1/staff/get_user_related_details", staffId("id")) }

    // MARK: 充值

    func rechargeOffers() async throws -> [RechargeOffer] {
        RechargeOffer.list(try await project("/webapi/v1/recharge/list_recharge_quota", []).list("rows", "list", "quotas"))
    }

    /// 指令：创建充值订单，只发送一次。没有返回订单号时是 nil；应答看不懂则抛错，由调用方当作结果未知。
    func createRecharge(_ fen: Int, offer: String?) async throws -> RechargeCheckout? {
        let user = session?.user
        var record: [RawJSON.Field] = [
            .init(key: "user_id", value: .string(user?.id ?? "")), .init(key: "recharge_value", value: .number(Recharge.yuan(fen))),
            .init(key: "staff_id", value: .string(user?.effectiveStaffId ?? "")), .init(key: "isminiprogram", value: .string("False")),
            .init(key: "trade_type", value: .string("APP")), .init(key: "recharge_method", value: .string("alipay")),
            .init(key: "use_platform", value: .string("android")),
        ]
        if let offer { record.append(.init(key: "quota_id", value: .string(offer))) }
        let data = try await project("/webapi/v1/recharge/createorder", [("rechargerecord", .object(record))])
        let payload = data.text("order_content", "order_str", "pay_str")
        guard data.isObject, !payload.isBlank else { throw UnconfirmedResponse() }
        let trade = data.text("out_trade_no", "order_id", "id")
        return trade.isBlank ? nil : RechargeCheckout(order: RechargeOrder(tradeNo: trade, fen: fen), payload: payload)
    }

    func rechargeStatus(_ trade: String) async throws -> RechargeStatus {
        let data = try await project("/webapi/v1/recharge/get_order_by_out_trade_no", [("out_trade_no", .string(trade))] + staffId("staff_id"))
        return RechargeStatus(tradeNo: data.text("out_trade_no"), status: data.text("trade_status", "status"), fen: data.fen("recharge_value_fen", "recharge_value", "money"))
    }

    func payMethods(device: String = "") async throws -> [WhxinnaPayMethod] {
        let data = try await project("/webapi/v1/staff/query_pay_method", [("source", .number("1"))] + staffId("staff_id")
            + (device.isEmpty ? [] : [("device_id", .string(device))]) + [("consume_type", .string("bath"))], water: !device.isEmpty)
        let rows = data.list("pay_methods", "rows", "list", "methods").filter(\.isObject)
        if !device.isEmpty, rows.filter({ $0.text("name", "pay_channel_name") == "balance" }).count != 1 { return [] }
        return try rows.compactMap { row in
            let name = row.text("name", "pay_channel_name")
            let ext = row["extensions"].flatMap { $0.isObject ? $0 : nil }
            var balance = row.fen("balance_fen", "balance", "money")
            if balance <= 0 { balance = ext?.fen("balance_fen", "balance", "money") ?? 0 }
            if !device.isEmpty {
                guard ["", device].contains(row.text("device_id")), ["", "bath"].contains(row.text("consume_type")) else { throw UnconfirmedResponse() }
                if name == "balance" {
                    guard let exact = row.bathBalance else { return nil }
                    balance = exact
                }
            }
            let disabled = row["enabled"].map { $0.bool == false || $0.int == 0 } ?? false
            return WhxinnaPayMethod(channel: name.or(row.number("pay_channel", "channel", "id") > 0 ? "\(row.number("pay_channel", "channel", "id"))" : ""),
                                    balanceFen: balance, enabled: !disabled && ext?["is_hidden"]?.bool != true,
                                    cardNo: row.text("card_no").or(ext?.text("card_no") ?? ""), consumeMode: row.number("consume_mode"))
        }
    }

    // MARK: 水控

    func device(_ reference: BathReference) async throws -> WhxinnaDevice {
        let active = session
        let data = reference.isMAC
            ? try await project("/webapi/v1/device/get_by_mac", [("mac", .string(reference.value))], water: true)
            : try await project("/webapi/v1/device/get_by_id", [("id", .string(reference.value))], water: true)
        guard data.isObject else { throw UnknownDevice() }
        guard let active, active == session else { throw UnconfirmedResponse() }
        var device = WhxinnaDevice(data)
        let routed = !active.project.serverAppid.isBlank || !active.project.serverId.isBlank
        device.projectConfirmed = routed || !data.text("project_id", "pid", "appid", "server_appid", "server_id").isBlank
        return device
    }

    func refresh(_ device: String) async throws -> WhxinnaDevice {
        WhxinnaDevice(try await project("/webapi/v1/device/refresh_device_status", [("device_id", .string(device))], water: true))
    }

    /// 本人账户的余额和计费规则。它带的是账户自己的编号，不是设备或订单的，所以不核对归属字段。
    func bathWallet() async throws -> BathWallet {
        let data = try await project("/webapi/v1/staff/get_user_detail_by_id", [("id", .string(session?.user.id ?? ""))], water: true, scoped: false)
        guard data.isObject else { throw UnconfirmedResponse() }
        return BathWallet(data)
    }

    /// 这台设备能怎么付款。住理没有列出任何方式时返回 nil。
    func bathPayment(_ device: String) async throws -> BathPayment? {
        let rows = try await project("/webapi/v1/staff/query_pay_method", [("source", .number("1"))] + staffId("staff_id")
            + [("device_id", .string(device)), ("consume_type", .string("bath"))], water: true, scoped: false)
            .list("pay_methods", "rows", "list", "methods").filter(\.isObject)
        return rows.isEmpty ? nil : BathPayment(balance: rows.contains(where: \.isUsableBalance), only: rows.count == 1)
    }

    func rule(_ device: String) async throws -> WhxinnaRule {
        let group = session?.user.staffGroupId ?? ""
        let data = try await project("/webapi/v1/device_chargerule/get", [("device_id", .string(device)), ("staff_groupid", .string(group))], water: true)
        let row = data.items.map { $0.count == 1 && $0[0].isObject ? $0[0] : .empty } ?? data
        return WhxinnaRule(row, device: device)
    }

    func showers(building: String, floor: String, room: String) async throws -> [WhxinnaDevice] {
        try await project("/webapi/v1/device/list_room_device_by_consume_type", [
            ("building_id", .string(building)), ("floor_id", .string(floor)), ("room_id", .string(room)), ("type", .string("bath")),
            ("page_index", .number("1")), ("page_size", .number("20")),
        ], water: true).list("rows", "list", "devices").filter(\.isObject).map(WhxinnaDevice.init)
    }

    func activeOrders() async throws -> [WhxinnaOrder] {
        try await project("/webapi/v1/consume/get_staff_consumeing", [("net_type", .string("[1,5,6,16,32,64,80]"))], water: true)
            .orderRows().map { WhxinnaOrder($0) }
    }

    func pendingOrders() async throws -> Int {
        try await project("/webapi/v1/staff/query_pending_order", [("order_status", .string("need_pay"))], water: true).orderRows().count
    }

    func bill(_ order: String) async throws -> WhxinnaOrder {
        WhxinnaOrder(try await project("/webapi/v1/staff/get_bill_detail_by_id", [("bill_id", .string(order)), ("use_type", .string("consume"))], water: true))
    }

    func records(from: String, to: String) async throws -> [WhxinnaOrder] {
        try await project("/webapi/v1/consume/list_record_by_staffid", [("start", .string(from)), ("end", .string(to))] + staffId("staff_id"), water: true)
            .orderRows("records").map { WhxinnaOrder($0) }
    }

    /// pay 为空表示住理只有一种付款方式，不用指明。
    private func deviceParams(_ device: String, _ network: Int, _ pay: String) -> [(String, RawJSON)] {
        [("device_id", .string(device)), ("send_to_device", .number("1"))] + staffId("staff_id")
            + [("act", .string("consume")), ("net_type", .number("\(network)")), ("port_name", .number("0"))]
            + (pay.isEmpty ? [] : [("pay_channel", .string(pay))])
    }

    /// 指令：让服务唤醒水控。
    func probe(_ device: String, network: Int, pay: String) async throws -> WhxinnaDevice {
        WhxinnaDevice(try await project("/webapi/v1/device/collect_gprs_device_status", deviceParams(device, network, pay), water: true))
    }

    /// 指令：下单开水。typed 只给按设备计费的旧项目用，新项目由设备自己决定类型。
    func create(_ device: String, network: Int, pay: String, typed: Bool) async throws -> WhxinnaOrder {
        WhxinnaOrder(try await project("/webapi/v1/consume/create_order", deviceParams(device, network, pay) + (typed ? [("type", .string("bath"))] : []), water: true),
                     device: device, net: network)
    }

    /// 指令：停水结束订单。
    func end(order: String, device: String) async throws -> WhxinnaOrder {
        WhxinnaOrder(try await project("/webapi/v1/consume/remote_end_order", [("order_id", .string(order)), ("device_id", .string(device))], water: true),
                     id: order, device: device)
    }

    // MARK: 请求与校验

    private static let signedOut = WhxinnaError(code: "login_timeout", message: "住理登录已失效，请重新登录", needsLogin: true)
    private static let logoutCodes: Set = ["error_user_id", "api_sign_error", "login_error", "login_timeout", "bad_request", "forbidden"]

    private func staffId(_ key: String) -> [(String, RawJSON)] {
        let id = session?.user.effectiveStaffId ?? ""
        return id.isBlank ? [] : [(key, .string(id))]
    }

    private func platform(_ path: String, _ params: [(String, RawJSON)]) async throws -> RawJSON {
        var headers = ["Content-Type": "application/json"]
        if let token = session?.token, !token.isBlank { headers["Authorization"] = token }
        return try await send(WhxinnaSigner.platformURL, path, WhxinnaSigner.signed(params, secret: WhxinnaSigner.platformSecret),
                              headers: headers, secret: nil, strict: false)
    }

    private func project(_ path: String, _ params: [(String, RawJSON)], water: Bool = false, scoped: Bool = true) async throws -> RawJSON {
        guard let active = session else { throw Self.signedOut }
        let base = active.project.server, secret = active.project.secret
        if base.isBlank { throw WhxinnaError(code: "no_project", message: "还没有选择学校项目") }
        guard let origin = URLComponents(string: base), origin.scheme == "https", !(origin.host ?? "").isEmpty,
              origin.user == nil, origin.password == nil, origin.query == nil, origin.fragment == nil else { throw UnconfirmedResponse() }
        if water, secret.isBlank || !active.isLoggedIn || active.user.id.isBlank { throw UnconfirmedResponse() }
        let all = params + [("user_id", .string(active.user.id)), ("identitycode", .string(active.user.identityCode)),
                            ("pid", .string(active.project.serverAppid)), ("appid", .string(active.project.serverId))]
        let data = try await send(base, path, WhxinnaSigner.signed(all, secret: secret), headers: ["Content-Type": "application/json"],
                                  secret: secret.isBlank ? nil : secret, strict: water)
        if water {
            guard session == active else { throw UnconfirmedResponse() }
            if scoped { try data.checkScope(active) }
        }
        return data
    }

    private func send(_ base: String, _ path: String, _ params: [(String, String)], headers: [String: String],
                      secret: String?, strict: Bool) async throws -> RawJSON {
        let safe = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        func escape(_ text: String) -> String { text.addingPercentEncoding(withAllowedCharacters: safe) ?? "" }
        let query = params.map { "\(escape($0.0))=\(escape($0.1))" }.joined(separator: "&")
        guard let url = URL(string: "\(base)\(path)?\(query)") else { throw URLError(.badURL) }
        let transport = Self.repeatable.contains(path) ? reads : commands
        let (status, body) = try await transport.get(url, headers: headers)
        if status == 401 { throw WhxinnaError(code: "login_timeout", message: "住理登录已失效，请重新登录", status: 401, needsLogin: true) }
        guard (200...299).contains(status) else {
            throw WhxinnaError(code: "http_\(status)", message: "住理服务暂时不可用（HTTP \(status)）", status: status)
        }
        let text = String(decoding: body, as: UTF8.self)
        guard let envelope = try? RawJSON(parsing: text), envelope.isObject else {
            if strict { throw UnconfirmedResponse() }
            return .string(text)
        }
        let code = envelope.text("err_msg"), message = envelope.text("msg")
        if Self.logoutCodes.contains(code) || message == "登录信息已失效，请重新登录！" {
            throw WhxinnaError(code: code, message: message.or("住理登录已失效，请重新登录"), needsLogin: true)
        }
        if let secret, !WhxinnaSigner.verify(envelope, secret: secret) {
            throw WhxinnaError(code: "api_sign_error", message: "住理服务的响应没有通过校验，请重新登录", needsLogin: true)
        }
        let result = envelope["result"]?.bool
        if result == false { throw WhxinnaError(code: code, message: message.or(code).or("住理拒绝了这次请求")) }
        if strict, result != true || !envelope.has("data") { throw UnconfirmedResponse() }
        guard let data = envelope["data"] else { return .empty }
        if case .string(let encoded) = data { return encoded.isBlank ? .empty : WhxinnaSigner.decode(encoded) }
        return data
    }
}

struct UnknownDevice: Error {}
