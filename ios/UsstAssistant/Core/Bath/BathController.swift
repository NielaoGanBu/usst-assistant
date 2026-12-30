import Combine
import Foundation

/// 查到的一份报价。价格、余额、位置有任何变化，都要让用户重新确认。
struct BathQuote {
    let preview: BathPreview
    var network = 0
    var rule = ""
    /// 空表示住理没有列出付款方式，或只有余额一种，下单时不指明。
    var pay = "balance"
    /// 计费规则来自本人账户。这类项目由设备自己决定用水类型。
    var fromAccount = false

    /// 和用户确认过的那份相比哪里变了；没变是 nil。
    func changed(in next: BathQuote) -> String? {
        let now = preview.device, then = next.preview.device
        if !preview.ready || !next.preview.ready { return "READY" }
        if now.id != then.id || now.name != then.name || now.location != then.location { return "DEVICE" }
        if network != next.network { return "NET" }
        if rule != next.rule { return "RULE" }
        if pay != next.pay || fromAccount != next.fromAccount { return "PAY" }
        return preview.terms == next.preview.terms ? nil : "TERMS"
    }
}

extension WhxinnaDevice {
    var problem: BathProblem? {
        if status == 6 { return .maintenance }
        if repairStatus != 0 { return .repair }
        if appointmentStatus == 2 { return .reserved }
        if status == 3 { return .offline }
        if consumeStatus == 2 { return .busy }
        if statusMalformed || !(0...1).contains(appointmentStatus) || !(0...2).contains(consumeStatus) { return .unavailable }
        if !statusConfirmed { return .incompleteStatus }
        // 0 和 1 都表示设备正常，现在的控制器明确返回 0。
        return (0...1).contains(status) ? nil : .unavailable
    }

    /// 应答说的确实是这台淋浴，而且写明了状态。真实的唤醒应答多半是空的。
    func describes(_ expected: String) -> Bool {
        id == expected && statusConfirmed && !statusMalformed && ["", "bath"].contains(consumeType) && problem != .unavailable
    }

    /// 现在能不能下单。只有写明的原因才拦下；没写的交给住理判断，它会接受或拒绝这一单。
    func verdict(_ step: String) -> BathStop? {
        guard let problem, problem != .incompleteStatus else { return nil }
        return BathStop(problem: problem, code: statusCode(step))
    }

    /// 状态问题背后的数字，不含设备或账号。
    func statusCode(_ step: String) -> String {
        step + (statusConfirmed ? "-S\(status)-C\(consumeStatus)" : "-S?") + "-A\(appointmentStatus)-R\(repairStatus)"
    }

    /// 住理自己的应用会用的通道。写明的主通道优先；同时带蓝牙（4）的用另一个模块；带 NB-IoT（7）的多模块设备用 1。
    /// 不默认成 1，不走蓝牙，也不换通道重试。
    var waterNetwork: Int? {
        let modules = netModules, remote = modules.first { $0 != 4 }
        let channel: Int?
        if primaryNet != 0, primaryNet != 4 { channel = primaryNet }
        else if primaryNet == 4 || (modules.contains(4) && modules.count > 1) { channel = remote }
        else if modules.contains(7), modules.count > 1 { channel = 1 }
        else if netType != 0 { channel = netType }
        else { channel = modules.count == 1 ? modules[0] : nil }
        return channel.flatMap { WaterMark.networks.contains($0) ? $0 : nil }
    }
}

extension WhxinnaOrder {
    private var netKnown: Bool { net == WaterMark.unreported || WaterMark.networks.contains(net) }

    /// 本机没有记录也能接管的订单，必须自己写明是哪台淋浴。
    var recognized: Bool {
        id.matches(WaterMark.orderPattern) && device.matches(WaterMark.devicePattern) && type == "bath" && netKnown && startCommand.isBlank
    }

    func sameNetwork(_ mark: WaterMark) -> Bool { net == WaterMark.unreported || mark.network == WaterMark.unreported || net == mark.network }

    /// 本账号已经持有的订单的账单，靠订单号认。真实账单常常不写设备和通道，因此拒绝就会让停水按钮消失。
    /// 写了的内容必须一致。
    func matches(_ mark: WaterMark) -> Bool {
        id.matches(WaterMark.orderPattern) && id == mark.order && (device.isBlank || device == mark.device)
            && ["", "bath"].contains(type) && sameNetwork(mark) && startCommand.isBlank
    }

    /// 哪些字段对不上，写进诊断码。只写字段名，不写内容。
    func oddities(_ mark: WaterMark?) -> String {
        var names: [String] = []
        if !id.matches(WaterMark.orderPattern) || (mark.map { !$0.order.isEmpty && id != $0.order } ?? false) { names.append("ORDER") }
        if let mark { if !device.isBlank, device != mark.device { names.append("DEVICE") } } else if device.isBlank { names.append("DEVICE") }
        if type != "bath", mark == nil || !type.isEmpty { names.append("TYPE") }
        if mark.map({ !sameNetwork($0) }) ?? !netKnown { names.append("NET") }
        if !startCommand.isBlank { names.append("BLE") }
        return names.map { "-" + $0 }.joined()
    }

    /// 订单列表不写设备。32 位订单号由时间（14）、设备号（10）和序号（8）组成。
    func isFor(_ expected: String) -> Bool {
        if !device.isBlank { return device == expected }
        guard id.matches("[0-9]{32}"), expected.matches("[0-9]{1,10}") else { return false }
        return String(id.dropFirst(14).prefix(10)) == expected.padLeft(10)
    }

    var paidByBalance: Bool { ["1", "balance"].contains(channel) }
    /// 券、余额，或短列表里没写。
    var ownChannel: Bool { ["", "0", "1", "balance"].contains(channel) }
}

/// 扫码洗浴的全部状态。只有 start 和 end 会联系水控，且都来自用户当下的一次点击。
@MainActor final class BathController: ObservableObject {
    @Published private(set) var state = BathState()

    private struct Receipt: Equatable { let order: String; let time: String; let fee: Int }

    private unowned let account: WhxinnaAccount
    let connection: WalletConnection
    private let vault: WalletVault
    private let now: () -> Date
    private var quote: BathQuote?
    private var quotedAt = Date.distantPast
    private var generation = 0
    private var shown: WaterMark?
    private var receipt: Receipt?
    private var locked = false
    private var step: BathStep?
    private static let quoteLifetime: TimeInterval = 90
    private static let settleReads = 6

    init(account: WhxinnaAccount, connection: WalletConnection, vault: WalletVault, now: @escaping () -> Date) {
        self.account = account; self.connection = connection; self.vault = vault; self.now = now
    }

    // MARK: 页面动作

    func leave(dismissReceipt: Bool = false) {
        generation += 1
        quote = nil
        let unresolved = state.unresolved
        state.preview = nil
        if dismissReceipt, state.use?.terminal == true { state.use = nil }
        if !unresolved { state.problem = nil; state.fault = nil }
    }

    func inspect(_ reference: BathReference) async {
        let ticket = generation
        while locked {
            do { try await Task.sleep(nanoseconds: 30_000_000) } catch { return }
        }
        guard ticket == generation else { return }
        locked = true
        defer { locked = false }
        await operation(.inspecting) {
            self.quote = nil
            self.state.preview = nil
            if try await self.recover() || ticket != self.generation { return }
            self.show(nil)
            let fresh = try await self.makeQuote(reference)
            if ticket == self.generation { self.present(fresh) }
        }
    }

    func checkOrder(manual: Bool = false) async {
        guard !locked else { return }
        locked = true
        defer { locked = false }
        await operation(.checking) {
            if try await !self.recover(manual: manual), self.state.unresolved { self.show(nil) }
        }
        // 自动核对失败说明不了什么，不打扰用户；手动核对和未结清订单才保留提示。
        if !manual, !state.unresolved, let problem = state.problem,
           [.network, .unconfirmed, .device, .timeout, .service, .rejected].contains(problem) {
            state.problem = nil
            state.fault = nil
        }
    }

    func confirmReceipt(_ use: BathUse) async {
        guard !locked, let candidate = receipt, let mark = shown, use === state.use, use.stage == .reviewReceipt else { return }
        locked = true
        defer { locked = false }
        let ticket = generation
        await operation(.checking) {
            guard try self.readMark() == mark else { throw UnconfirmedResponse() }
            self.unknown(mark)
            guard try await self.relatedReceipt(mark) == candidate,
                  try await self.read(.orders, { try await $0.activeOrders() }).isEmpty,
                  try await self.read(.pending, { try await $0.pendingOrders() }) == 0 else { throw UnconfirmedResponse() }
            guard self.generation == ticket, self.account.isCurrent(self.connection) else { return }
            try self.replace(mark, nil)
            self.show(BathUse(mark.device, .finished, fee: candidate.fee, wallet: true))
        }
    }

    func start(_ preview: BathPreview, foreground: @escaping () -> Bool) async {
        guard !locked, let accepted = quote, preview === accepted.preview, preview.ready else { return }
        let ticket = generation, quoted = quotedAt
        guard permitted(ticket, foreground) else { return }
        locked = true
        defer { locked = false }
        quote = nil
        let within = { (from: Date) in (0...Self.quoteLifetime).contains(self.now().timeIntervalSince(from)) }
        // 离开页面就安静地取消；页面还开着，就要说明为什么什么都没发生。
        let left = { () throws -> Bool in
            try Task.checkCancellation()
            if self.permitted(ticket, foreground) { return false }
            if ticket == self.generation { self.failed(.changed, BathFault(code: "START-LEFT")) }
            return true
        }
        await operation(.starting) {
            self.state.preview = nil
            if try await self.recover() { return }
            if try left() { return }
            let device = preview.device.id, network = accepted.network
            guard let reference = BathReference.parse(device) else { throw WrongDevice() }
            let fresh = try await self.makeQuote(reference)
            if try left() { return }
            if fresh.preview.block != nil { return self.present(fresh) }
            let confirmedAt = self.now()
            if let change = within(quoted) ? accepted.changed(in: fresh) : "EXPIRED" {
                return self.present(fresh, problem: .changed, fault: BathFault(code: "QUOTE-\(change)"))
            }

            // 到这里才第一次联系水控。扫码时绝不碰阀门。
            let woken = try await self.nudge { try await self.read(.probe) { try await $0.probe(device, network: network, pay: accepted.pay) } }
            if try left() { return }
            let stopped = try await self.unavailable(device, network: network, woken: woken)
            if try left() { return }
            if let stopped { throw stopped }
            if try await self.recover() { return }
            if try left() { return }

            let mark = WaterMark(device: device, network: network, requestedAt: Int64(self.now().timeIntervalSince1970 * 1000))
            let created: WhxinnaOrder
            do {
                // 点击后价格已经重查过一次，设备响应慢不能再占用用户考虑的时间。
                guard let order = try await self.dispatch(.create, from: nil, to: mark, ticket: ticket, allowed: { foreground() && within(confirmedAt) }, {
                    try await $0.create(device, network: network, pay: accepted.pay, typed: !accepted.fromAccount)
                }) else { return }
                created = order
            } catch let refusal as WhxinnaError {
                if refusal.refused { try await self.forgetRefusedStart(mark) }
                throw refusal
            }
            // 下单应答只提供订单号，不据此判断是否出水。
            let wrong = !created.id.matches(WaterMark.orderPattern) ? "ORDER" : created.device != device ? "DEVICE"
                : !["", "bath"].contains(created.type) ? "TYPE" : !created.startCommand.isBlank ? "BLE" : nil
            if let wrong { throw BathStop(problem: .unconfirmed, code: "START-REPLY-\(wrong)") }
            var identified = mark
            identified.order = created.id
            // 订单已经存在，以它自己写的通道为准，否则会丢掉停水按钮。
            if WaterMark.networks.contains(created.net) { identified.network = created.net }
            try self.replace(mark, identified)
            self.unknown(identified)
            _ = try await self.bill(identified)
        }
    }

    /// 让控制器报告状态。真实服务可能什么都不回、回一句话或报错，但照样接受下单，所以不因此停下。只有登录失效例外。
    private func nudge(_ request: () async throws -> WhxinnaDevice) async throws -> WhxinnaDevice? {
        do { return try await request() } catch {
            try Task.checkCancellation()
            if error is WalletChanged || (error as? WhxinnaError)?.needsLogin == true { throw error }
            return nil
        }
    }

    /// 唤醒应答确实在说这台淋浴时才以它为准，否则重读设备记录。繁忙或离线可能是上一个人留下的，只为此刷新一次。
    /// 这里不会再发第二条设备指令。
    private func unavailable(_ device: String, network: Int, woken: WhxinnaDevice?) async throws -> BathStop? {
        if let woken, woken.describes(device) { return woken.verdict("LIVE") }
        guard let reference = BathReference.parse(device) else { throw WrongDevice() }
        let record = try await lookup(reference)
        if record.waterNetwork != network { return BathStop(problem: .changed, code: "LIVE-NET") }
        guard let first = record.verdict("DEVICE") else { return nil }
        guard first.problem == .busy || first.problem == .offline else { return first }
        let refreshed = try await nudge { try await self.read(.refresh) { try await $0.refresh(device) } }
        if let refreshed, refreshed.describes(device) { return refreshed.verdict("REFRESH") }
        return try await lookup(reference).verdict("DEVICE")
    }

    func end(_ use: BathUse, foreground: @escaping () -> Bool) async {
        guard !locked, let mark = shown, use.canEnd, state.use === use else { return }
        let ticket = generation
        guard permitted(ticket, foreground) else { return }
        locked = true
        defer { locked = false }
        await operation(.ending) {
            guard try self.readMark() == mark, !mark.order.isEmpty, use.deviceId == mark.device else { throw UnconfirmedResponse() }
            // 这一单自己的账单显示在用水，停水请求又只写这一单和它的设备，不会停掉别人的。
            // 所以不看进行中的订单列表：它的写法和账单不同，不能因为它让水一直流。
            guard try await self.bill(mark, manual: true).canEnd, self.permitted(ticket, foreground) else { return }
            var stopping = mark
            stopping.stops += 1
            do {
                guard try await self.dispatch(.end, from: mark, to: stopping, ticket: ticket, allowed: foreground,
                                              { try await $0.end(order: mark.order, device: mark.device) }) != nil else { return }
            } catch let refusal as WhxinnaError {
                if refusal.refused {
                    // 水还在流，也还在计费，要让用户能再点一次停水。
                    try self.replace(stopping, mark)
                    // 因为已经在机器上按停而被拒绝，不算失败。
                    let after = try await self.bill(mark, manual: true)
                    if after.terminal || after.stage == .settling { return }
                    self.step = .end
                }
                throw refusal
            }
            // 停水应答不等于结算完成，只认账单。阀门要几秒才上报最终水量，这里只重复读账单。
            var settled = try await self.bill(stopping)
            for _ in 0..<Self.settleReads where settled.stage == .endUnknown || settled.stage == .settling {
                try await Task.sleep(nanoseconds: UInt64(self.account.settlePause * 1_000_000_000))
                guard self.permitted(ticket, foreground) else { return }
                settled = try await self.bill(stopping)
            }
        }
    }

    // MARK: 流程

    private func operation(_ work: BathWork, _ block: () async throws -> Void) async {
        state.work = work
        state.problem = nil
        state.fault = nil
        step = nil
        defer { state.work = nil }
        do {
            guard account.isCurrent(connection) else { throw WalletChanged() }
            try await block()
        } catch is CancellationError {
        } catch is WalletChanged {
            shown = nil
            let code = [step, .account].compactMap { $0?.rawValue }.distinct { $0 }.joined(separator: "-")
            state = BathState(work: state.work, problem: .identity, fault: BathFault(code: code))
        } catch let failure as WaterStorageFailure {
            failed(.storage, BathFault(code: failure.detail))
        } catch let stop as BathStop {
            failed(stop.problem, BathFault(code: stop.code))
        } catch where error is WrongDevice || error is UnknownDevice {
            failed(state.unresolved ? .unconfirmed : .device, BathFault(error, step: step))
        } catch {
            failed(BathProblem(error), BathFault(error, step: step))
        }
    }

    private func read<T: Sendable>(_ step: BathStep, _ request: @escaping @MainActor @Sendable (WhxinnaAPI) async throws -> T) async throws -> T {
        self.step = step
        return try await account.waterCall(connection, step, request)
    }

    private func show(_ use: BathUse?, mark: WaterMark? = nil, problem: BathProblem? = nil, fault: BathFault? = nil) {
        quote = nil
        shown = mark
        receipt = nil
        state = BathState(use: use, work: state.work, problem: problem, fault: fault)
    }

    private func present(_ fresh: BathQuote, problem: BathProblem? = nil, fault: BathFault? = nil) {
        shown = nil
        receipt = nil
        quote = fresh
        quotedAt = now()
        state = BathState(preview: fresh.preview, work: state.work, problem: problem, fault: fault)
    }

    /// 每次失败都要说明位置，没有诊断码的反馈没法处理。
    private func failed(_ problem: BathProblem, _ fault: BathFault) {
        quote = nil
        state.preview = nil
        state.problem = problem
        state.fault = fault
    }

    private func unknown(_ mark: WaterMark) { show(BathUse(mark.device, mark.ending ? .endUnknown : .startUnknown), mark: mark) }

    private func permitted(_ ticket: Int, _ foreground: () -> Bool) -> Bool {
        !Task.isCancelled && ticket == generation && foreground() && account.isCurrent(connection)
    }

    private func readMark() throws -> WaterMark? {
        try storage("STORE-READ") {
            guard let text = try vault.readWater(connection.owner) else { return nil }
            guard let mark = WaterMark(text) else { throw WaterStorageFailure(detail: "DATA") }
            return mark
        }
    }

    private func replace(_ old: WaterMark?, _ new: WaterMark?) throws {
        try storage("STORE-WRITE") { try vault.replaceWater(connection.owner, expected: old?.encoded, next: new?.encoded) }
    }

    private func storage<T>(_ code: String, _ work: () throws -> T) throws -> T {
        do { return try work() } catch {
            let detail = (error as? WaterStorageFailure)?.detail ?? ""
            throw WaterStorageFailure(detail: detail.isEmpty ? code : "\(code)-\(detail)")
        }
    }

    /// 空的进行中列表既不能清掉超时的开水请求，也不能证明阀门已关。
    private func recover(manual: Bool = false) async throws -> Bool {
        let mark = try readMark()
        if let mark {
            if shown != mark || state.use == nil { unknown(mark) }
            if !mark.order.isEmpty {
                _ = try await bill(mark, manual: manual)
                return true
            }
        }
        let current = try await read(.orders) { try await $0.activeOrders() }
        // 有的项目会把历史订单也放进来，不能拿它当进行中的订单。
        if mark == nil, state.work == .checking, !current.isEmpty,
           current.allSatisfy({ $0.recognized && ($0.isTerminal || $0.status == "cancelled") }) { return false }
        if current.isEmpty {
            if let mark, manual {
                unknown(mark)
                if let candidate = try await relatedReceipt(mark) {
                    show(BathUse(mark.device, .reviewReceipt, fee: candidate.fee, wallet: true, createdAt: candidate.time), mark: mark)
                    receipt = candidate
                }
            }
            return mark != nil
        }
        guard current.count == 1, let item = current.first, item.recognized, !item.isTerminal,
              mark == nil || (mark!.device == item.device && item.sameNetwork(mark!)) else {
            let detail = current.count == 1 ? current[0].oddities(mark) : ""
            show(BathUse("", .other), problem: .otherOrder, fault: BathFault(code: "ORDERS-OTHER-\(current.count)\(detail)"))
            return true
        }
        let recovered = WaterMark(device: item.device, network: item.net != WaterMark.unreported ? item.net : mark?.network ?? WaterMark.unreported, order: item.id)
        try replace(mark, recovered)
        unknown(recovered)
        _ = try await bill(recovered, manual: manual)
        return true
    }

    private func bill(_ mark: WaterMark, manual: Bool = false) async throws -> BathUse {
        let detail = try await read(.bill) { try await $0.bill(mark.order) }
        guard detail.matches(mark) else {
            unknown(mark)
            throw BathStop(problem: .unconfirmed, code: "BILL-MISMATCH" + detail.oddities(mark))
        }
        let stage: BathStage
        switch detail.status {
        case "consuming": stage = mark.ending && !manual && state.use?.canEnd != true ? .endUnknown : .active
        case "waiting_start", "created": stage = mark.ending ? .endUnknown : .waitingStart
        case "prepare_pay", "waiting_pay": stage = .needPay
        case "finished": stage = detail.payFen != nil ? .finished : .settling
        case "cancled", "cancelled": stage = .cancelled
        case "refund": stage = .refund
        default: stage = mark.ending ? .endUnknown : .startUnknown
        }
        let use = BathUse(mark.device, stage, fee: detail.payFen, wallet: detail.paidByBalance)
        if use.terminal { try replace(mark, nil) }
        show(use, mark: use.terminal ? nil : mark)
        return use
    }

    /// 先把凭据落盘再发送。只有能证明请求没发出去，才撤回凭据。
    private func dispatch<T: Sendable>(_ step: BathStep, from previous: WaterMark?, to next: WaterMark, ticket: Int, allowed: () -> Bool,
                                       _ request: @escaping @MainActor @Sendable (WhxinnaAPI) async throws -> T) async throws -> T? {
        try replace(previous, next)
        unknown(next)
        let flag = SentFlag()
        defer {
            if !flag.sent, (try? replace(next, previous)) != nil {
                if let previous { unknown(previous) } else { show(nil, problem: .changed, fault: BathFault(code: "\(step.rawValue)-UNSENT")) }
            }
        }
        guard permitted(ticket, allowed) else { return nil }
        return try await read(step) { api in
            flag.sent = true
            return try await request(api)
        }
    }

    /// 服务明确拒绝开水，说明没有下单。再确认一次没有进行中的订单，就不挡着下次洗澡。
    private func forgetRefusedStart(_ mark: WaterMark) async throws {
        if try await read(.orders, { try await $0.activeOrders() }).isEmpty {
            try replace(mark, nil)
            show(nil)
        }
        step = .create
    }

    /// 开水请求丢了结果、水又已经停了时，找同一设备同一时刻的账单，只作为候选交给用户核对。
    private func relatedReceipt(_ mark: WaterMark) async throws -> Receipt? {
        let start = Date(timeIntervalSince1970: Double(mark.requestedAt) / 1000)
        guard mark.order.isEmpty, mark.requestedAt > 0, now().timeIntervalSince(start) >= 60 else { return nil }
        let from = Self.billTime.string(from: start), to = Self.billTime.string(from: start.addingTimeInterval(30))
        let rows = try await read(.bill) { try await $0.records(from: from, to: to) }
        var identified = mark
        identified.order = rows.first?.id ?? ""
        guard rows.count == 1, let row = rows.first, row.isFor(mark.device), row.matches(identified), row.ownChannel,
              row.status == "finished", row.createdAt >= from, row.createdAt <= to, Self.billTime.date(from: row.createdAt) != nil,
              let fee = row.payFen else { return nil }
        let confirmed = try await read(.bill) { try await $0.bill(row.id) }
        guard confirmed.matches(identified), confirmed.status == "finished", confirmed.ownChannel,
              confirmed.createdAt == row.createdAt, confirmed.payFen == fee else { return nil }
        return Receipt(order: row.id, time: row.createdAt, fee: fee)
    }

    private static let billTime: DateFormatter = {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = TimeZone(secondsFromGMT: 8 * 3600)
        format.dateFormat = "yyyy-MM-dd HH:mm:ss"
        format.isLenient = false
        return format
    }()

    // MARK: 报价

    private func lookup(_ reference: BathReference) async throws -> WhxinnaDevice {
        let info = try await read(.device) { try await $0.device(reference) }
        guard info.id.matches(WaterMark.devicePattern) else { throw WrongDevice() }
        if reference.isMAC {
            let bare = { (text: String) in text.uppercased().filter { $0 != ":" && $0 != "-" } }
            guard bare(info.mac) == bare(reference.value) else { throw WrongDevice() }
        } else if info.id != reference.value { throw WrongDevice() }
        return info
    }

    /// 住理明确拒绝时返回 nil，由调用方换一种方式；其他错误照常抛出。
    private func unlessRefused<T>(_ work: () async throws -> T?) async throws -> T? {
        do { return try await work() } catch let error as WhxinnaError where error.refused { return nil }
    }

    private func makeQuote(_ reference: BathReference) async throws -> BathQuote {
        let info = try await lookup(reference), device = Self.describe(info)
        func blocked(_ problem: BathProblem, _ code: String) -> BathQuote {
            BathQuote(preview: BathPreview(device: device, block: problem, fault: BathFault(code: code)))
        }

        if !info.projectConfirmed, (account.session?.project.projectId ?? "").isBlank { return blocked(.project, "DEVICE-PROJECT") }
        if !["", "bath"].contains(info.consumeType) { return blocked(.unsupported, "DEVICE-TYPE") }
        guard let network = info.waterNetwork else {
            return blocked(.unsupported, "DEVICE-NET-P\(info.primaryNet)-N\(info.netType)-M\(info.netModules.map(String.init).joined(separator: "."))")
        }
        // 这份记录可能还是上一个人的状态。繁忙、离线留到确认时实时复查。
        if let cached = info.problem, ![.busy, .incompleteStatus, .offline].contains(cached) { return blocked(cached, info.statusCode("DEVICE")) }

        // 被拒绝只说明这个项目还是按设备计费。
        if let wallet = try await unlessRefused({ try await read(.account) { try await $0.bathWallet() } }), !wallet.tariffs.isEmpty {
            return try await accountQuote(info, device, network, wallet)
        }

        let rule = try await read(.rule) { try await $0.rule(info.id) }
        if !info.projectConfirmed, !rule.echoedDevice { return blocked(.project, "RULE-PROJECT") }
        if rule.deviceId != info.id { return blocked(.price, "RULE-DEVICE") }
        if !["", "bath"].contains(rule.consumeType) { return blocked(.unsupported, "RULE-TYPE") }
        if info.consumeType.isBlank, !(info.typeReported && info.deviceType == 0), !(rule.consumeType == "bath" && rule.echoedDevice),
           try await !listedAsBath(info) { return blocked(.unsupported, "DEVICE-TYPE-\(info.deviceType)") }
        let units = ["元/升": "升", "元/L": "升", "元/分钟": "分钟", "元/分": "分钟", "元/秒": "秒", "元/吨": "吨", "元/次": "次"]
        guard let unit = units[rule.unit] else { return blocked(.price, "RULE-UNIT") }
        guard rule.unitPriceFen > 0, rule.preDeductFen >= 0, rule.minBalanceFen >= 0 else { return blocked(.price, "RULE-AMOUNT") }

        let methods = try await read(.payment) { try await $0.payMethods(device: info.id) }.filter { ["balance", "1"].contains($0.channel) }
        guard methods.count == 1, let method = methods.first, method.enabled, method.cardNo.isBlank, method.consumeMode == 0 else { return blocked(.payment, "PAY-BALANCE") }
        let terms = BathTerms(unitPriceFen: rule.unitPriceFen, unit: unit, preDeductFen: rule.preDeductFen,
                              minimumFen: rule.minBalanceFen, balanceFen: method.balanceFen)
        let (block, fault) = try await funds(enough: terms.balanceFen >= max(terms.minimumFen, terms.preDeductFen, 1))
        return BathQuote(preview: BathPreview(device: device, terms: terms, block: block, fault: fault), network: network, rule: rule.id)
    }

    private func funds(enough: Bool) async throws -> (BathProblem?, BathFault?) {
        if !enough { return (.insufficient, BathFault(code: "ACCOUNT-INSUFFICIENT")) }
        if try await read(.pending, { try await $0.pendingOrders() }) > 0 { return (.pendingPay, BathFault(code: "ACCOUNT-PENDING_PAY")) }
        return (nil, nil)
    }

    /// 价格、余额和券都来自本人账户，和住理自己的应用一致。
    private func accountQuote(_ info: WhxinnaDevice, _ device: BathDevice, _ network: Int, _ wallet: BathWallet) async throws -> BathQuote {
        func blocked(_ problem: BathProblem, _ code: String) -> BathQuote {
            BathQuote(preview: BathPreview(device: device, block: problem, fault: BathFault(code: code)))
        }
        // 设备类型 0 就是水控。旧项目用文字写。
        var shower = info.consumeType == "bath" || (info.typeReported && info.deviceType == 0)
        if !shower { shower = try await listedAsBath(info) }
        guard shower else { return blocked(.unsupported, "DEVICE-TYPE-\(info.deviceType)") }
        guard let tariff = wallet.tariff(type: info.deviceType, group: info.groupId) else {
            return blocked(.price, "RULE-T\(info.deviceType)-G\(info.groupId)-N\(wallet.tariffs.filter { $0.deviceType == info.deviceType }.count)")
        }
        guard let balance = wallet.balanceFen else { return blocked(.payment, "ACCOUNT-BALANCE") }
        let offered = try await unlessRefused { try await read(.payment) { try await $0.bathPayment(info.id) } }
        if offered?.balance == false { return blocked(.payment, "PAY-BALANCE") }

        let fen = tariff.price * 100, whole = Decimal(fen.rounded) == fen
        let measure = tariff.timed ? "计时单位" : "升"
        let unit = (tariff.per == 1 ? measure : "\(tariff.per) \(measure)") + (tariff.tiers > 1 ? "（首档）" : "")
        let terms = BathTerms(unitPriceFen: fen.rounded, unit: unit, preDeductFen: tariff.prepaidFen, minimumFen: 0, balanceFen: balance,
                              exactPrice: whole ? nil : "\(tariff.price)", coupons: wallet.coupons)
        // 券也许能抵预扣，只有住理知道。这里只在什么都付不了时拦下。
        let (block, fault) = try await funds(enough: balance > 0 || wallet.coupons > 0)
        // 账户还有别的付款方式时才指明用余额。
        return BathQuote(preview: BathPreview(device: device, terms: terms, block: block, fault: fault), network: network,
                         rule: "account-\(tariff.deviceType)-\(tariff.group)", pay: offered?.only == false ? "balance" : "", fromAccount: true)
    }

    /// 设备没写类型时，只在它自己的房间里查一次淋浴列表。
    private func listedAsBath(_ info: WhxinnaDevice) async throws -> Bool {
        guard ![info.buildingId, info.floorId, info.roomId].contains(where: { $0.isBlank || $0 == "0" }) else { return false }
        let rows = try await read(.listing) { try await $0.showers(building: info.buildingId, floor: info.floorId, room: info.roomId) }.filter { $0.id == info.id }
        guard rows.count == 1, let match = rows.first else { return false }
        return ["", "bath"].contains(match.consumeType) && ["", info.roomId].contains(match.roomId)
            && ["", info.floorId].contains(match.floorId) && ["", info.buildingId].contains(match.buildingId)
    }

    static func describe(_ device: WhxinnaDevice) -> BathDevice {
        func clean(_ text: String) -> String {
            String(String(String.UnicodeScalarView(text.unicodeScalars.filter { $0.properties.generalCategory != .control })).trimmed.prefix(80))
        }
        let status: String
        switch device.problem {
        case .busy: status = "上次显示繁忙，确认时重查"
        case .offline: status = "上次显示离线，确认时重查"
        case .incompleteStatus: status = "确认时查询实时状态"
        case .unavailable: status = "状态异常"
        case .repair: status = "维修"
        default: status = device.statusText
        }
        return BathDevice(id: device.id, name: clean(device.name).or("水控设备"),
                          location: [device.building, device.floor, device.room].map(clean).filter { !$0.isBlank }.joined(separator: " · "), status: status)
    }
}

@MainActor private final class SentFlag { var sent = false }
