import Foundation

struct BathDevice: Equatable { let id: String; let name: String; let location: String; let status: String }

struct BathTerms: Equatable {
    var unitPriceFen: Int, unit: String, preDeductFen: Int, minimumFen: Int, balanceFen: Int
    /// 单价不是整数分时的准确元数。
    var exactPrice: String?
    var coupons = 0
}

/// 用对象身份比较：旧页面上的一次点击不能花掉后来重新查到的报价。
final class BathPreview {
    let device: BathDevice
    let terms: BathTerms?
    let block: BathProblem?
    /// 是哪个返回值导致了 block，反馈时用。
    let fault: BathFault?
    var ready: Bool { terms != nil && block == nil }

    init(device: BathDevice, terms: BathTerms? = nil, block: BathProblem? = nil, fault: BathFault? = nil) {
        self.device = device; self.terms = terms; self.block = block; self.fault = fault
    }
}

enum BathWork { case checking, inspecting, starting, ending }

enum BathProblem {
    case network, identity, storage, device, project, unsupported, unavailable, price, payment
    case busy, reserved, offline, maintenance, repair, incompleteStatus
    case insufficient, pendingPay, changed, otherOrder, unconfirmed
    case timeout, service, rejected
}

enum BathStage {
    case startUnknown, waitingStart, active, endUnknown, needPay, settling, finished, cancelled, refund, other, reviewReceipt
}

final class BathUse {
    let deviceId: String
    let stage: BathStage
    let feeFen: Int?
    let walletPayment: Bool
    let createdAt: String?
    var terminal: Bool { [.finished, .cancelled, .refund].contains(stage) }
    var canEnd: Bool { stage == .active }

    init(_ deviceId: String, _ stage: BathStage, fee: Int? = nil, wallet: Bool = false, createdAt: String? = nil) {
        self.deviceId = deviceId; self.stage = stage; feeFen = fee; walletPayment = wallet; self.createdAt = createdAt
    }
}

struct BathState {
    var preview: BathPreview?
    var use: BathUse?
    var work: BathWork?
    var problem: BathProblem?
    var fault: BathFault?
    var busy: Bool { work != nil }
    var unresolved: Bool { use.map { !$0.terminal } ?? false }
}

/// 用水流程里的一步。代码会显示给用户，反馈时能准确说明卡在哪个请求。
enum BathStep: String {
    case orders = "ORDERS", device = "DEVICE", account = "ACCOUNT", rule = "RULE", listing = "ROOM", payment = "PAY", pending = "PENDING"
    case probe = "LIVE", refresh = "REFRESH", create = "START", bill = "BILL", end = "STOP"
    /// 这几步要等水控本身应答，不只是等服务器。
    var waitsForDevice: Bool { self == .probe || self == .create || self == .end }
}

/// 检查中断的原因。reply 是服务自己的说明，绝不包含网址、账号、订单或设备编号。
struct BathFault: Equatable {
    var code: String
    var reply = ""

    init(code: String, reply: String = "") { self.code = code; self.reply = reply }

    init(_ error: Error, step: BathStep?) {
        var kind = "DATA"
        if let error = error as? WhxinnaError {
            kind = error.needsLogin ? "LOGIN" : error.status != 200 ? "HTTP\(error.status)" : "REFUSED"
            if error.refused { reply = Self.readable(error.message) }
        } else if error is TimedOut { kind = "TIMEOUT" } else if let error = error as? URLError, error.isTransport {
            switch error.code {
            case .cannotFindHost, .dnsLookupFailed: kind = "DNS"
            case .timedOut: kind = "TIMEOUT"
            case .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate,
                 .serverCertificateNotYetValid, .serverCertificateHasUnknownRoot, .clientCertificateRejected: kind = "TLS"
            default: kind = "CONNECT"
            }
        }
        code = [step?.rawValue, kind].compactMap { $0 }.joined(separator: "-")
    }

    /// 只留一行。长数字可能是手机号、订单号或卡号，一律隐去。
    static func readable(_ text: String) -> String {
        let line = String(String.UnicodeScalarView(text.unicodeScalars.map { $0.properties.generalCategory == .control ? " " : $0 }))
        return String(line.replacing(regex: "[0-9]{6,}", with: "…").replacing(regex: #"\s+"#, with: " ").trimmed.prefix(80))
    }
}

extension URLError {
    /// 响应内容不对不算网络问题。
    var isTransport: Bool { ![.badServerResponse, .badURL, .cannotParseResponse, .cannotDecodeContentData, .dataLengthExceedsMaximum].contains(code) }
}

extension BathProblem {
    /// 只有真正的传输失败才能说成网络问题。
    init(_ error: Error) {
        switch error {
        case let error as WhxinnaError: self = error.needsLogin ? .identity : error.status != 200 ? .service : .rejected
        case is TimedOut: self = .timeout
        case let error as URLError where error.isTransport: self = error.code == .timedOut ? .timeout : .network
        default: self = .unconfirmed
        }
    }
}

/// 未结清用水的本地凭据。只够用来核对，不能拿来重放请求。
struct WaterMark: Equatable {
    static let networks: Set = [1, 5, 6, 16, 32, 64, 80]
    /// 住理没说这一单走的是哪个通道。
    static let unreported = 0
    static let orderPattern = "[A-Za-z0-9._-]{1,128}"
    static let devicePattern = "[A-Za-z0-9_-]{1,64}"

    var device: String
    var network: Int
    var order = ""
    var stops = 0
    var requestedAt: Int64 = 0
    var ending: Bool { stops > 0 }

    var encoded: String { "1|\(device)|\(network)|\(order)|\(stops)|\(requestedAt)" }

    init(device: String, network: Int, order: String = "", stops: Int = 0, requestedAt: Int64 = 0) {
        self.device = device; self.network = network; self.order = order; self.stops = stops; self.requestedAt = requestedAt
    }

    init?(_ text: String) {
        let parts = text.components(separatedBy: "|")
        guard parts.count == 6, parts[0] == "1", parts[1].matches(Self.devicePattern), let network = Int(parts[2]), network == Self.unreported || Self.networks.contains(network),
              parts[3].isEmpty || parts[3].matches(Self.orderPattern), let stops = Int(parts[4]), stops >= 0, stops == 0 || !parts[3].isEmpty,
              let time = Int64(parts[5]), time >= 0 else { return nil }
        self.init(device: parts[1], network: network, order: parts[3], stops: stops, requestedAt: time)
    }
}

/// detail 只写错误种类，绝不包含存储的内容。
struct WaterStorageFailure: Error { var detail = "" }
/// 我们自己的核对没有通过，附带能说明位置的诊断码。
struct BathStop: Error { let problem: BathProblem; let code: String }
struct WalletChanged: Error {}
struct WrongDevice: Error {}

/// 安全存储。读取失败必须抛错，不能当成“没有未结清订单”。
protocol WalletVault: AnyObject {
    func readSession() -> WhxinnaSession?
    func writeSession(_ session: WhxinnaSession) throws
    func clearSession()
    /// 已下单、还没核实结果的充值。
    func readRecharge(_ owner: String) throws -> RechargeOrder?
    func writeRecharge(_ owner: String, _ order: RechargeOrder?) throws
    func readWater(_ owner: String) throws -> String?
    /// 只有当前内容等于 expected 才写入。
    func replaceWater(_ owner: String, expected: String?, next: String?) throws
}
