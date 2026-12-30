import Combine
import Foundation

/// 支付宝 App 的授权和收银台。真正的实现依赖支付宝 SDK，测试和演示用假的。
@MainActor protocol AlipayGateway: AnyObject {
    /// info 由住理服务器签名，原样交给支付宝。
    func authorize(_ info: String) async -> AlipayReply
    /// order 由住理服务器签名。不记录、不保存。
    func pay(_ order: String) async -> AlipayReply
    /// 从支付宝跳回 App 时带来的地址。
    func open(_ url: URL)
}
extension AlipayGateway { func open(_ url: URL) {} }

/// 支付宝返回的结果。它只说明用户在支付宝里做了什么，是否到账一律以住理订单为准。
struct AlipayReply: Equatable {
    var status = ""
    var result = ""
    /// 从支付宝回来了，却没有收到结果。
    static let missing = AlipayReply()
    static let notInstalled = AlipayReply(status: "not-installed")

    var cancelled: Bool { status == "6001" }

    /// 授权成功后的临时登录码，只能用一次。
    var authCode: String? {
        guard status == "9000" else { return nil }
        let text = result.removingPercentEncoding ?? result
        return text.groups(#"(?:\A|[&{"?])auth_code="?([^&}"]+)"#).map { $0[1] }
    }

    var authProblem: String {
        switch status {
        case "6001": return "已取消支付宝授权"
        case Self.notInstalled.status: return "这台手机没有安装支付宝，请安装后再试，或改用手机号登录"
        case "": return "没有收到支付宝的授权结果，请重试"
        case "9000": return "支付宝没有返回登录信息，请重试"
        default: return "支付宝授权没有成功（\(status)），请重试或改用手机号登录"
        }
    }
}

struct RechargeOffer: Identifiable, Equatable {
    var id: String, fen: Int, giftFen: Int, label: String

    /// 固定档位。写坏的、重复的和“自定义”占位行都不显示。
    static func list(_ rows: [RawJSON]) -> [RechargeOffer] {
        let all = rows.filter(\.isObject).map { row in
            RechargeOffer(id: row.text("id"), fen: yuan(row, "quota", "money"), giftFen: yuan(row, "gift", "give_money"), label: row.text("label", "name", "desc"))
        }
        return all.filter { offer in
            offer.fen > 0 && offer.giftFen >= 0 && !offer.id.isBlank && offer.id != "00000000-0000-0000-0000-000000000000"
                && all.filter { $0.id == offer.id }.count == 1
        }
    }

    private static func yuan(_ row: RawJSON, _ keys: String...) -> Int {
        guard let text = keys.lazy.compactMap({ row[$0]?.content }).first else { return 0 }
        return Recharge.fen(text) ?? -1
    }
}

enum Recharge {
    static let limit = 9_999_999_99

    /// 用户输入或服务返回的元数，最多两位有效小数。
    static func fen(_ text: String) -> Int? {
        guard text.trimmed.matches("[0-9]{1,7}(?:[.][0-9]{1,2}0*)?"), let value = Decimal(string: text.trimmed, locale: Locale(identifier: "en_US_POSIX")) else { return nil }
        return (value * 100).rounded
    }

    /// 和安卓版发送的写法一致：20.0、25.5、25.55。
    static func yuan(_ fen: Int) -> String {
        let cents = String(fen % 100).padLeft(2)
        return "\(fen / 100)." + (cents.hasSuffix("0") ? String(cents.prefix(1)) : cents)
    }
}

/// 已经拿到订单号的充值。保存在钥匙串里，付款途中 App 被系统关掉也能接着核对。不含支付参数。
struct RechargeOrder: Codable, Equatable {
    var tradeNo: String
    var fen: Int
    var at = Date()
    /// 支付宝说付款成功了。这不等于到账，但足以说明不能随便放弃。
    var paid = false

    func discardable(_ now: Date = Date()) -> Bool { !paid || now.timeIntervalSince(at) > 86_400 }
}

/// 住理返回的收银台参数，只在内存里用一次。
struct RechargeCheckout { var order: RechargeOrder; var payload: String }

struct RechargeStatus { var tradeNo: String, status: String, fen: Int }

struct RechargeState: Equatable {
    enum Settlement: Equatable { case pending, credited, closed }
    enum Problem: Equatable { case offers, refused(String), mismatch, storage }

    var offers: [RechargeOffer] = []
    var settlement: Settlement?
    /// 下单请求发出去了，但不知道住理有没有收到。
    var awaitingOrder = false
    var busy = false
    var problem: Problem?
    var fen: Int?
    /// 用户在支付宝里取消了，或已经核对过仍未付款，可以放弃这一单。
    var canDiscard = false
    /// 支付宝已显示付款成功，还在等住理入账。
    var paid = false

    var unresolved: Bool { awaitingOrder || settlement == .pending }
}

/// 住理余额充值。上一单没有结果之前绝不下新单，付款结果只认住理的订单。
@MainActor final class RechargeController: ObservableObject {
    @Published private(set) var state = RechargeState()
    let connection: WalletConnection
    private let account: WhxinnaAccount
    private let vault: WalletVault
    private var pending: RechargeOrder?
    private var locked = false
    var pollPause = 2.0

    init(account: WhxinnaAccount, connection: WalletConnection, vault: WalletVault) {
        self.account = account; self.connection = connection; self.vault = vault
        do {
            if let order = try vault.readRecharge(connection.owner) { hold(order) }
        } catch { state.problem = .storage }
    }

    private func hold(_ order: RechargeOrder?) {
        pending = order
        state.awaitingOrder = false
        state.settlement = order == nil ? nil : .pending
        state.fen = order?.fen
        state.paid = order?.paid == true
        state.canDiscard = false
    }

    private func action(_ work: () async -> Void) async {
        guard !locked, account.isCurrent(connection) else { return }
        locked = true
        state.busy = true
        if state.problem != .storage { state.problem = nil }
        await work()
        state.busy = false
        locked = false
    }

    func load() async {
        await action {
            guard !state.unresolved else { return }
            await loadOffers()
        }
    }

    private func loadOffers() async {
        do { state.offers = try await account.walletCall(connection) { try await $0.rechargeOffers() } } catch {
            state.offers = []
            if state.problem == nil { state.problem = .offers }
        }
    }

    /// 每次确认只下一单、只打开一次收银台。
    func pay(_ fen: Int, offer: RechargeOffer? = nil, with alipay: AlipayGateway, foreground: () -> Bool) async {
        await action {
            guard !state.unresolved, state.problem != .storage, fen > 0, fen <= Recharge.limit,
                  offer == nil || (state.offers.contains(offer!) && offer!.fen == fen), foreground() else { return }
            state.settlement = nil
            state.fen = fen
            let checkout: RechargeCheckout
            do {
                guard let made = try await account.walletCall(connection, { try await $0.createRecharge(fen, offer: offer?.id) }) else {
                    return await refused("住理没有返回充值订单号")
                }
                checkout = made
            } catch let error as WhxinnaError where error.refused {
                // 只有明确拒绝才能证明没有下单。
                return await refused(BathFault.readable(error.message))
            } catch {
                state.awaitingOrder = true
                state.canDiscard = true
                return
            }
            // 先存订单号再付款。存不下来就不打开支付宝，这一单没有人付款，会自己过期。
            do { try vault.writeRecharge(connection.owner, checkout.order) } catch {
                state.problem = .storage
                return
            }
            hold(checkout.order)
            guard account.isCurrent(connection), foreground() else {
                state.canDiscard = true
                return
            }
            let reply = await alipay.pay(checkout.payload)
            if reply.cancelled { state.canDiscard = true }
            if reply.status == "9000", var order = pending {
                order.paid = true
                pending = order
                state.paid = true
                // 写不进去时，旧记录仍在，照样不会重新下单。
                try? vault.writeRecharge(connection.owner, order)
            }
        }
    }

    private func refused(_ reason: String) async {
        state.fen = nil
        state.problem = .refused(reason)
        await loadOffers()
    }

    /// 只查同一单，不会再次付款。
    func check() async {
        await action {
            guard let order = pending else { return }
            guard let found = try? await account.walletCall(connection, { try await $0.rechargeStatus(order.tradeNo) }),
                  found.tradeNo.isBlank || found.tradeNo == order.tradeNo else { return }
            switch found.status.trimmed.lowercased() {
            case "trade_success", "payed":
                guard found.fen <= 0 || found.fen == order.fen else { state.problem = .mismatch; return }
                settle(.credited)
            case "trade_closed": settle(.closed)
            default: state.canDiscard = order.discardable()
            }
            if state.settlement == .credited || state.settlement == .closed { await loadOffers() }
        }
    }

    private func settle(_ result: RechargeState.Settlement) {
        // 清不掉也不影响结果，下次打开会再核对出同样的结论。
        try? vault.writeRecharge(connection.owner, nil)
        pending = nil
        state.canDiscard = false
        state.settlement = result
    }

    /// 从支付宝回来后查几次，到账通常要几秒。
    func poll() async {
        for attempt in 0..<6 where pending != nil && state.unresolved && state.problem != .mismatch {
            if attempt > 0 { try? await Task.sleep(nanoseconds: UInt64(pollPause * 1_000_000_000)) }
            if Task.isCancelled { return }
            await check()
        }
    }

    /// 用户确认没有付款后放弃这一单。
    func discard() {
        guard !locked, state.unresolved, state.canDiscard else { return }
        do { try vault.writeRecharge(connection.owner, nil) } catch { state.problem = .storage; return }
        hold(nil)
        state.problem = nil
    }

    /// 看完结果，准备下一次充值。
    func acknowledge() {
        guard !locked, !state.unresolved else { return }
        state.settlement = nil
        state.fen = nil
    }
}
