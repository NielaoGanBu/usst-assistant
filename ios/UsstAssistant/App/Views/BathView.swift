import SwiftUI

extension BathProblem {
    private static let fallback = "请按设备提示使用现场按键，或在官方住理生活中操作。"

    var title: String {
        switch self {
        case .network: return "没有连上住理"
        case .timeout: return "住理响应超时"
        case .service: return "住理服务器异常"
        case .rejected: return "住理未接受请求"
        case .identity: return "登录状态已变化"
        case .storage: return "用水记录无法读写"
        case .device: return "无法核实设备"
        case .project: return "项目信息不完整"
        case .unsupported: return "设备不支持联网洗浴"
        case .busy: return "设备正在使用"
        case .reserved: return "设备已被占用"
        case .offline: return "设备离线"
        case .maintenance, .repair: return "设备维护中"
        case .incompleteStatus, .unavailable: return "设备状态待核对"
        case .price: return "计费规则无法确认"
        case .payment: return "扣费方式无法确认"
        case .insufficient: return "余额不足"
        case .pendingPay: return "有待支付订单"
        case .changed: return "请重新核对"
        case .otherOrder: return "已有其他订单"
        case .unconfirmed: return "结果无法确认"
        }
    }

    var hint: String {
        switch self {
        case .network: return "没有连上住理服务，未下单。请检查网络后重试。"
        case .timeout: return "住理服务响应太慢，未下单。请稍后重试，不一定是你的网络问题。"
        case .service: return "住理服务器出错，未下单。你的网络正常，请稍后重试。"
        case .rejected: return "住理没有接受这次请求，未下单。你的网络正常。"
        case .identity: return "登录状态已变化，请返回原住理账号和项目核对用水。"
        case .storage: return "无法安全保存或读取用水记录，已暂停下单。请在官方住理生活核对。"
        case .device: return "无法核实设备编号。请核对校区、设备和二维码。"
        case .project: return "住理项目或设备归属信息不完整。请核对住理账号绑定的学校，重新登录后再扫码。"
        case .unsupported: return "未确认此设备支持联网洗浴。蓝牙专用设备需使用官方方式。" + Self.fallback
        case .busy: return "设备仍在用水，未下单。请等本次用水结束后再试。"
        case .reserved: return "设备已被预约或占用，请换一台设备。"
        case .offline: return "设备当前离线，未下单。请等设备联网后再试。"
        case .maintenance: return "设备正在维护，请换一台设备。"
        case .repair: return "设备正在维修，请换一台设备。"
        case .incompleteStatus: return "住理没有返回完整的实时用水状态，未下单。请重新核对设备。"
        case .unavailable: return "住理返回的设备状态无法识别，未下单。请重新核对设备。"
        case .price: return "无法确认完整计费规则。" + Self.fallback
        case .payment: return "此设备未提供可核实的余额扣费方式，不会开通免密。" + Self.fallback
        case .insufficient: return "可用余额不足，请先充值，再重新核对设备。"
        case .pendingPay: return "该账号有待支付订单，请先在官方住理生活核对。"
        case .changed: return "设备或价格有变化，或本次确认已过期。请重新核对。"
        case .otherOrder: return "存在其他或多笔订单，请在官方住理生活核对并处理。"
        case .unconfirmed: return "服务返回的信息不完整或不匹配，无法确认结果。请在官方住理生活核对。"
        }
    }
}

extension BathUse {
    var title: String {
        switch stage {
        case .active: return "正在用水"
        case .startUnknown: return "开水结果待核对"
        case .waitingStart: return "等待设备响应"
        case .endUnknown: return "停水结果待核对"
        case .settling: return "已结束 · 费用待核对"
        case .needPay: return "订单待支付"
        case .finished: return "用水已结算"
        case .cancelled: return "订单已取消"
        case .refund: return "订单退款"
        case .other: return "已有订单待核对"
        case .reviewReceipt: return "核对同设备账单"
        }
    }

    var feeText: String {
        switch stage {
        case .finished where feeFen != nil: return "实际结算  ¥\(Fmt.money(feeFen!))"
        case .reviewReceipt where feeFen != nil: return "待核对账单  ¥\(Fmt.money(feeFen!))"
        case .cancelled, .refund: return "扣款与退款请核对官方账单"
        case .needPay: return "请在官方住理生活完成核对"
        default: return feeFen.map { "账单暂计  ¥\(Fmt.money($0))" } ?? "费用待住理账单确认"
        }
    }
}

extension BathState {
    /// 停水被明确拒绝是确定的事实：阀门还开着。其他错误只说明结果未知。
    var stopRefused: Bool { use?.canEnd == true && problem == .rejected && fault?.code.hasPrefix(BathStep.end.rawValue) == true }

    /// 已经有订单时，不能再说“未下单”。
    func orderHint(_ problem: BathProblem) -> String {
        if stopRefused { return "住理没有接受停水请求，仍在用水和计费。请再按一次「结束用水」，或使用现场按键。" }
        switch problem {
        case .network: return "订单状态未更新，请联网后核对。"
        case .timeout: return "住理响应太慢，订单状态未更新。请稍后再核对。"
        case .service: return "住理服务器出错，订单状态未更新。请稍后再核对。"
        case .rejected: return "住理没有接受这次查询，订单状态未更新。请稍后再核对。"
        default: return problem.hint
        }
    }
}

/// 扫到水控后：没登录住理就先登录，登录完自动接着核对这台设备。
struct BathRoute: View {
    let reference: BathReference?
    @ObservedObject var account: WhxinnaAccount
    var body: some View {
        if let connection = account.login.connection {
            BathView(control: account.water(connection), reference: reference).id(ObjectIdentifier(connection))
        } else {
            Page {
                if let reference { Text("登录住理后继续核对设备 \(reference.value)").font(.subheadline).foregroundStyle(Ink.muted) }
                ZhuliSignIn(account: account)
            }
            .navigationTitle("登录住理生活").navigationBarTitleDisplayMode(.inline)
        }
    }
}

struct BathView: View {
    @ObservedObject var control: BathController
    let reference: BathReference?
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase

    private var state: BathState { control.state }

    var body: some View {
        Page(spacing: 14) {
            if let use = state.use { order(use) } else if let preview = state.preview { quote(preview) } else if state.busy {
                Working(text: state.work == .starting ? "正在核对开水请求…" : "正在核对设备、价格和订单…")
            }
            if state.use == nil, let problem = state.problem { FaultNote(message: problem.hint, fault: state.fault) }
            if state.use == nil, state.preview?.ready != true, !state.busy { again }
        }
        .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
        .toolbarColorScheme(nil, for: .navigationBar)
        .task { await open() }
        .onDisappear { control.leave(dismissReceipt: true) }
        .onChange(of: phase) { _, next in
            // 离开前台后旧报价作废，回来重新核对；这里只读，不会联系阀门。
            if next == .active { Task { await open() } } else { control.leave() }
        }
    }

    private func open() async {
        if let reference, !state.unresolved, state.use == nil { await control.inspect(reference) } else { await control.checkOrder() }
    }

    private var foreground: () -> Bool {
        let demo = model.isDemo
        return { demo || UIApplication.shared.applicationState == .active }
    }

    private var title: String {
        if state.work == .ending { return "正在请求结束用水" }
        if state.stopRefused { return "停水未成功" }
        if let use = state.use { return state.problem != nil && use.canEnd ? "用水状态待核对" : use.title }
        if state.work == .starting { return "正在核对开水请求" }
        if state.busy { return "正在核对设备" }
        if let problem = state.problem ?? state.preview?.block { return problem.title }
        return state.preview == nil ? "水控洗浴" : "确认洗浴设备"
    }

    @ViewBuilder private func quote(_ preview: BathPreview) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(preview.device.name).font(.title2.weight(.bold)).foregroundStyle(Ink.text)
                Spacer(minLength: 8)
                let normal = preview.device.status == "正常"
                Badge(text: preview.device.status, ink: normal ? Ink.good : Ink.signalText, fill: normal ? Ink.well : Ink.signalSoft)
            }
            if !preview.device.location.isBlank { Text(preview.device.location).font(.subheadline).foregroundStyle(Ink.text) }
            Text("设备编号  \(preview.device.id)").font(.body).monospacedDigit().foregroundStyle(Ink.text)
            if let terms = preview.terms {
                Divider().overlay(Ink.line).padding(.vertical, 6)
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text("¥\(terms.exactPrice ?? Fmt.money(terms.unitPriceFen))").font(.system(.largeTitle, weight: .bold)).monospacedDigit()
                    Text("/ \(terms.unit)").font(.headline)
                }
                .foregroundStyle(Ink.text)
                Text("住理余额扣费 · 可用 ¥\(Fmt.money(terms.balanceFen))").font(.subheadline).monospacedDigit().foregroundStyle(Ink.text)
                Text("预扣 ¥\(Fmt.money(terms.preDeductFen))" + (terms.minimumFen > 0 ? " · 最低余额 ¥\(Fmt.money(terms.minimumFen))" : ""))
                    .font(.subheadline).monospacedDigit().foregroundStyle(Ink.muted)
                if terms.coupons > 0 { Text("账户有 \(terms.coupons) 张券，是否抵扣由住理决定。").font(.subheadline).foregroundStyle(Ink.muted) }
            }
        }
        .card(18)
        if let block = preview.block { FaultNote(message: block.hint, fault: preview.fault) }
        if preview.ready {
            Text("请核对设备编号和位置。确认后先查询实时状态，设备可用才会开水，并按以上规则从住理余额扣费。").font(.subheadline).foregroundStyle(Ink.muted)
            Button("确认开水") { let foreground = foreground; Task { await control.start(preview, foreground: foreground) } }.buttonStyle(FilledButton(height: 60)).disabled(state.busy)
        }
    }

    @ViewBuilder private func order(_ use: BathUse) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(use.title).font(.headline).foregroundStyle(use.terminal ? Ink.good : Ink.signalText)
            Text(use.feeText).font(.title.weight(.bold)).monospacedDigit().foregroundStyle(Ink.text)
            if !use.deviceId.isBlank { Text("设备编号  \(use.deviceId)").monospacedDigit().foregroundStyle(Ink.text) }
            if let time = use.createdAt { Text("下单时间  \(time)").font(.subheadline).monospacedDigit().foregroundStyle(Ink.text) }
            if use.walletPayment { Text("住理余额扣费").font(.subheadline).foregroundStyle(Ink.muted) }
            else if use.canEnd || use.stage == .finished { Text("请在住理账单核实实际扣费方式。").font(.subheadline).foregroundStyle(Ink.signalText) }
            if !use.terminal { Text("最终金额以住理结算账单为准。").font(.footnote).foregroundStyle(Ink.muted) }
        }
        .card(18)
        if let problem = state.problem { FaultNote(message: state.orderHint(problem), fault: state.fault) }
        if use.terminal { Button("完成") { control.leave(dismissReceipt: true); dismiss() }.buttonStyle(FilledButton()) } else {
            if use.canEnd {
                Button(state.work == .ending ? "正在请求结束…" : "结束用水") { let foreground = foreground; Task { await control.end(use, foreground: foreground) } }
                    .buttonStyle(FilledButton(color: Ink.signal, height: 64)).disabled(state.busy)
            }
            Text(note(use)).font(.subheadline).foregroundStyle(Ink.signalText).fixedSize(horizontal: false, vertical: true)
            if use.stage == .reviewReceipt { Button("我已在住理核实这笔账单") { Task { await control.confirmReceipt(use) } }.buttonStyle(FilledButton()).disabled(state.busy) }
            Button { Task { await control.checkOrder(manual: true) } } label: { if state.work == .checking { HStack { ProgressView(); Text("正在核对…") } } else { Text("核对用水订单") } }
                .buttonStyle(SoftButton()).disabled(state.busy)
        }
    }

    private func note(_ use: BathUse) -> String {
        if state.work == .ending { return "正在核对结束结果。收到结算确认前，请在现场确认水流。" }
        if state.work == .starting { return "正在核对开水结果，请勿重复操作。" }
        switch use.stage {
        case .settling: return "住理已确认订单结束，实扣金额尚未返回。"
        case .needPay: return "请在官方住理生活核实是否已停水并处理账单。"
        case .other: return "未发起新订单。请先核对当前账号的用水情况。"
        case .reviewReceipt: return "未收到原订单号。请在官方住理生活核实这笔账单的设备、下单时间和金额，确认已停水后再认领。信息不符请勿确认。"
        case .active where state.problem == nil || state.stopRefused: return "关闭页面不会停水。请在离开前结束用水并核对结算。"
        default: return "可能仍在计费，请勿重复开水。请核对订单、现场水流，必要时用现场按键或官方住理生活结束用水。"
        }
    }

    @ViewBuilder private var again: some View {
        if let reference { Button("重新核对设备") { Task { await control.inspect(reference) } }.buttonStyle(FilledButton()) }
        Button(reference == nil ? "返回" : "继续扫码") { dismiss() }.buttonStyle(SoftButton())
    }
}

/// 发生了什么、住理怎么说，以及能指出是哪一步失败的诊断码。
struct FaultNote: View {
    let message: String
    let fault: BathFault?
    @State private var copied = false
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(message).font(.subheadline).foregroundStyle(Ink.signalText).fixedSize(horizontal: false, vertical: true)
            if let fault {
                if !fault.reply.isEmpty { Text("住理回复：\(fault.reply)").font(.subheadline).foregroundStyle(Ink.text) }
                Button {
                    UIPasteboard.general.string = ["洗浴诊断码 \(fault.code)", fault.reply].filter { !$0.isEmpty }.joined(separator: "\n")
                    copied = true
                } label: {
                    HStack { Text("诊断码 \(fault.code)").foregroundStyle(Ink.muted); Spacer(); Text(copied ? "已复制" : "复制").fontWeight(.semibold).foregroundStyle(Ink.accent) }.font(.footnote).monospacedDigit().frame(minHeight: 44)
                }
                .buttonStyle(CardButton())
            }
        }
        .padding(.horizontal, 14).padding(.top, 14).padding(.bottom, fault == nil ? 14 : 2).frame(maxWidth: .infinity, alignment: .leading)
        .background(Ink.signalSoft, in: RoundedRectangle(cornerRadius: Radius.inner, style: .continuous))
        .onChange(of: fault) { _, _ in copied = false }
    }
}
