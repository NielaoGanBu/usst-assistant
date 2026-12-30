import Foundation
@testable import UsstCore

final class MemoryVault: WalletVault {
    var session: WhxinnaSession?
    var water: [String: String] = [:]
    var persists = true
    var onCommit: (() -> Void)?

    func readSession() -> WhxinnaSession? { session }
    func writeSession(_ session: WhxinnaSession) throws { self.session = session }
    func clearSession() { session = nil }
    var recharges: [String: RechargeOrder] = [:]
    func readRecharge(_ owner: String) throws -> RechargeOrder? { if !persists { throw WaterStorageFailure() }; return recharges[owner] }
    func writeRecharge(_ owner: String, _ order: RechargeOrder?) throws { if !persists { throw WaterStorageFailure() }; recharges[owner] = order }
    func readWater(_ owner: String) throws -> String? { water[owner] }
    func replaceWater(_ owner: String, expected: String?, next: String?) throws {
        guard persists, water[owner] == expected else { throw WaterStorageFailure() }
        water[owner] = next
        onCommit?()
    }
}

/// 假的住理服务。只认得已允许的接口，不会发出任何真实请求。
@MainActor final class BathFixture: @unchecked Sendable {
    static let number = "0000042"
    let deviceId = BathFixture.number
    let ref = BathReference.parse("https://zhuli.whxinna.com/#0000042")!
    let vault = MemoryVault()
    var now = Date(timeIntervalSince1970: 10)
    var calls: [String] = []
    var starts: Int { calls.filter { $0 == "create_order" }.count }
    var ends: Int { calls.filter { $0 == "remote_end_order" }.count }
    var problems: [String] = []

    var device = #"{"device_id":"0000042","device_name":"模拟淋浴","project_id":"campus","consume_type":"bath","status":1,"net_type":1,"consume_status":1,"appointment_status":1,"repair_status":0}"#
    var online: String?
    var refreshed = "{}"
    var showers = "[]"
    var price = #"{"id":"rule","device_id":"0000042","unit_price_fen":6,"billing_unit":"元/升","pre_deduct_fen":300,"min_balance_fen":200}"#
    var methods = #"{"pay_methods":[{"name":"balance","consume_mode":0,"extensions":{"balance":6.25,"is_hidden":false}},{"name":"alipay_withhold","consume_mode":5}]}"#
    /// 旧项目按设备计费，账户里没有规则。
    var wallet = "{}"
    var payChannel: String? = "balance"
    /// 账户里有计费规则的新项目不发送用水类型。
    var orderType: String? = "bath"
    var network = "1"
    var orderId = "test-order"
    var active = "[]"
    var pending = #"{"orders":[]}"#
    var history = "[]"
    var create = #"{"order_id":"test-order","status":"consuming"}"#
    var end = #"{"status":"finished","pay_money_fen":1}"#
    lazy var detail = record("consuming")
    var hook: ((String) async throws -> Void)?
    var raw: ((String) -> String?)?

    static var session: WhxinnaSession {
        WhxinnaSession(token: "fixture", user: WhxinnaUser(id: "test-user", staffId: "test-staff", staffGroupId: "group"),
                       project: WhxinnaProject(serverAddr: "https://project.invalid", serverAppid: "test-app", name: "示例项目", projectId: "campus", sessionSecret: "fixture"))
    }

    func record(_ status: String, _ extra: String = "") -> String {
        #"{"order_id":"test-order","device_id":"0000042","net_type":1,"consume_type":"bath","pay_channel":"balance","status":"\#(status)"\#(extra)}"#
    }

    struct Wire: WhxinnaTransport {
        let fixture: BathFixture
        let isCommand: Bool
        func get(_ url: URL, headers: [String: String]) async throws -> (status: Int, body: Data) { try await fixture.respond(url, isCommand: isCommand) }
    }

    func expect(_ condition: Bool, _ message: String) { if !condition { problems.append(message) } }

    private func respond(_ url: URL, isCommand: Bool) async throws -> (status: Int, body: Data) {
        let parts = URLComponents(url: url, resolvingAgainstBaseURL: false)!
        let query = Dictionary(parts.queryItems!.map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { $1 })
        let name = String(url.path.split(separator: "/").last!)
        expect(url.host == "project.invalid", "host")
        calls.append(name)
        expect(Set(query.keys).isDisjoint(with: ["card_no", "agreement_no", "url", "mac", "token"]), "私密参数")
        let command = ["collect_gprs_device_status", "create_order", "remote_end_order"].contains(name)
        expect(command == isCommand, "\(name) 走错通道")
        if command {
            expect(query["device_id"] == deviceId, "device")
            if name == "remote_end_order" { expect(query["order_id"] == orderId, "order") } else {
                expect(query["pay_channel"] == payChannel && query["send_to_device"] == "1" && query["staff_id"] == "test-staff"
                    && query["act"] == "consume" && query["net_type"] == network && query["port_name"] == "0", "水控参数")
            }
            if name == "create_order" { expect(query["type"] == orderType, "type") }
            if name != "collect_gprs_device_status" { expect(vault.water.count == 1, "发送前没有落盘") }
        }
        try await hook?(name)
        let body: String
        switch url.path.replacingOccurrences(of: "/webapi/v1/", with: "") {
        case "device/get_by_id":
            let project = vault.session?.project
            expect(query["id"] == deviceId && (query["pid"] ?? "") == project?.serverAppid && (query["appid"] ?? "") == project?.serverId, "项目参数")
            body = device
        case "device/list_room_device_by_consume_type":
            expect(query["type"] == "bath" && query["building_id"] == "b" && query["floor_id"] == "f" && query["room_id"] == "r", "房间参数")
            body = showers
        case "staff/get_user_detail_by_id": expect(query["id"] == "test-user", "账户参数"); body = wallet
        case "device_chargerule/get": expect(query["staff_groupid"] == "group", "group"); body = price
        case "staff/query_pay_method": expect(query["consume_type"] == "bath" && query["device_id"] == deviceId, "支付参数"); body = methods
        case "consume/get_staff_consumeing": body = active
        case "consume/list_record_by_staffid": expect(query["start"] != nil && query["end"] != nil, "时间参数"); body = history
        case "staff/query_pending_order": body = pending
        case "device/collect_gprs_device_status": body = online ?? device
        case "device/refresh_device_status": expect(query["send_to_device"] == nil, "刷新不能联系阀门"); body = refreshed
        case "consume/create_order": body = create
        case "consume/remote_end_order": body = end
        case "staff/get_bill_detail_by_id": expect(query["bill_id"] == orderId && query["use_type"] == "consume", "账单参数"); body = detail
        default: problems.append("未允许的接口 \(url.path)"); body = "null"
        }
        return (200, Data((raw?(name) ?? #"{"result":true,"data":\#(body)}"#).utf8))
    }

    lazy var api = WhxinnaAPI(reads: Wire(fixture: self, isCommand: false), commands: Wire(fixture: self, isCommand: true))
    private(set) var account: WhxinnaAccount!
    private(set) var control: BathController!
    private var kept: [WhxinnaAccount] = []
    var state: BathState { control.state }

    init() {
        vault.session = Self.session
        account = connect()
        control = account.water(account.login.connection!)
    }

    func connect(timeout: Double = 3) -> WhxinnaAccount {
        let account = WhxinnaAccount(api: api, vault: vault, now: { self.now }, timeout: timeout, deviceTimeout: timeout)
        account.settlePause = 0.001
        kept.append(account)
        return account
    }

    func restored(timeout: Double = 3) -> BathController {
        let account = connect(timeout: timeout)
        return account.water(account.login.connection!)
    }

    @discardableResult func inspect(_ target: BathController? = nil) async throws -> BathPreview {
        let target = target ?? control!
        await target.inspect(ref)
        guard let preview = target.state.preview, preview.ready else { throw ServiceError("没有可用报价：\(String(describing: target.state.problem))") }
        return preview
    }

    func begin() async throws { await control.start(try await inspect()) { true } }
}

final class Gate: @unchecked Sendable {
    private let lock = NSLock()
    private var opened = false
    var isOpen: Bool { lock.withLock { opened } }
    func open() { lock.withLock { opened = true } }
    func wait() async throws { while !isOpen { try await Task.sleep(nanoseconds: 5_000_000) } }
}

extension String {
    func swap(_ old: String, _ new: String) -> String { replacingOccurrences(of: old, with: new) }
}
