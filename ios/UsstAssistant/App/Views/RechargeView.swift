import SwiftUI

/// 用支付宝给住理余额充值。先选金额，再核对，最后去支付宝付款；到账只认住理的订单。
struct RechargeView: View {
    @ObservedObject var control: RechargeController
    let alipay: AlipayGateway
    let balance: Int?
    /// 有结果后让上一页刷新余额。
    var settled: () async -> Void = {}
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @Environment(\.dynamicTypeSize) private var type
    @State private var offer: RechargeOffer?
    @State private var custom = ""
    @State private var confirming = false
    @State private var discarding = false
    @FocusState private var typing: Bool

    private var state: RechargeState { control.state }
    private var fen: Int? { custom.isBlank ? offer?.fen : Recharge.fen(custom).flatMap { $0 > 0 ? $0 : nil } }

    var body: some View {
        Page {
            HStack(alignment: .firstTextBaseline) {
                Text(control.connection.projectName).font(.subheadline.weight(.medium)).foregroundStyle(Ink.muted)
                Spacer()
                if let balance { Text("余额 ¥\(Fmt.money(balance))").font(.subheadline).monospacedDigit().foregroundStyle(Ink.muted) }
            }
            .padding(.horizontal, 4)
            if state.unresolved { waiting } else if let settlement = state.settlement { result(settlement) }
            else if state.busy, let fen = state.fen { Working(text: "正在向住理下单 ¥\(Fmt.money(fen))…").card(18) }
            else if confirming, let fen { confirm(fen) } else { choose }
        }
        .navigationTitle("余额充值").navigationBarTitleDisplayMode(.inline)
        .task { await control.load(); await control.poll() }
        .onChange(of: phase) { _, next in if next == .active { Task { await control.poll() } } }
        .onChange(of: state.settlement) { _, next in if next == .credited { Task { await settled() } } }
        .confirmationDialog("确定没有付款？", isPresented: $discarding, titleVisibility: .visible) {
            Button("没有付款，放弃这一单", role: .destructive) { control.discard() }
        } message: { Text("请先在支付宝账单里确认。如果已经付款，请继续等待核对，不要重新充值。") }
    }

    // MARK: 选择金额

    @ViewBuilder private var choose: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("选择金额").font(.headline).foregroundStyle(Ink.text)
            if state.busy, state.offers.isEmpty { Working(text: "正在读取充值金额…") } else {
                let amounts = state.offers.isEmpty ? [1000, 2000, 3000, 5000, 10000].map { RechargeOffer(id: "", fen: $0, giftFen: 0, label: "") } : state.offers
                LazyVGrid(columns: Array(repeating: GridItem(spacing: 10), count: [2, 4].contains(amounts.count) || type.isAccessibilitySize ? 2 : 3), spacing: 10) { ForEach(amounts, id: \.key) { amount($0) } }
            }
            Field(title: "其他金额（元）") { TextField("例如 25 或 50.00", text: $custom).keyboardType(.decimalPad).focused($typing) }
            if !custom.isBlank, fen == nil { Text("请输入大于 0、最多两位小数的金额").font(.footnote).foregroundStyle(Ink.signalText) }
        }
        .card()
        .onChange(of: custom) { _, next in if !next.isBlank { offer = nil } }
        if let text = note { Notice(text: text) }
        Button("核对金额") { typing = false; confirming = true }.buttonStyle(FilledButton()).disabled(fen == nil || state.busy || state.problem == .storage)
    }

    private func amount(_ item: RechargeOffer) -> some View {
        let active = custom.isBlank && offer == item
        return Button { typing = false; custom = ""; offer = item } label: {
            VStack(spacing: 2) {
                Text("¥\(Self.short(item.fen))").font(.headline).monospacedDigit()
                if item.giftFen > 0 { Text("送 ¥\(Self.short(item.giftFen))").font(.footnote).monospacedDigit() }
                if !item.label.isBlank { Text(item.label).font(.footnote).lineLimit(2) }
            }
            .foregroundStyle(active ? Ink.accent : Ink.text).frame(maxWidth: .infinity, minHeight: 60).padding(.horizontal, 6)
            .background(active ? Ink.accentSoft : Ink.well, in: RoundedRectangle(cornerRadius: Radius.inner, style: .continuous))
            .overlay { if active { RoundedRectangle(cornerRadius: Radius.inner, style: .continuous).stroke(Ink.accent, lineWidth: 2) } }
        }
        .buttonStyle(CardButton()).accessibilityAddTraits(active ? .isSelected : [])
    }

    private static func short(_ fen: Int) -> String { fen % 100 == 0 ? "\(fen / 100)" : Fmt.money(fen) }

    private var note: String? {
        switch state.problem {
        case .refused(let reason): return "没有下单：\(reason.or("住理没有接受这次充值，请稍后重试"))"
        case .offers: return "暂时读不到住理的充值档位，仍可以按上面的金额充值。"
        case .storage: return "本机的充值记录无法读写，为避免重复付款，暂时不能充值。请重启手机后再试。"
        case .mismatch, nil: return nil
        }
    }

    // MARK: 核对

    @ViewBuilder private func confirm(_ fen: Int) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("充值金额").font(.subheadline).foregroundStyle(Ink.muted)
            Text("¥\(Fmt.money(fen))").font(.system(size: 40, weight: .bold)).monospacedDigit().foregroundStyle(Ink.text)
            if custom.isBlank, let gift = offer?.giftFen, gift > 0 { Text("另赠 ¥\(Fmt.money(gift))").font(.subheadline).foregroundStyle(Ink.good) }
            Text("充入 \(control.connection.projectName) 的住理余额").font(.subheadline).foregroundStyle(Ink.text)
        }
        .card(18)
        Text("请核对学校和金额，并在支付宝里核对收款方。付款后回到这里查看是否到账。").font(.subheadline).foregroundStyle(Ink.muted)
        Button("确认并前往支付宝") {
            let picked = custom.isBlank && offer?.id.isBlank == false ? offer : nil
            confirming = false
            Task {
                await control.pay(fen, offer: picked, with: alipay) { UIApplication.shared.applicationState != .background }
                await control.poll()
            }
        }
        .buttonStyle(FilledButton()).disabled(state.busy)
        Button("重新选择金额") { confirming = false }.buttonStyle(SoftButton()).disabled(state.busy)
    }

    // MARK: 等待和结果

    @ViewBuilder private var waiting: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack { Text(state.awaitingOrder ? "下单结果待核实" : "等待住理确认到账").font(.headline).foregroundStyle(Ink.signalText); Spacer(); if state.busy { ProgressView() } }
            if let fen = state.fen { Text("¥\(Fmt.money(fen))").font(.title.weight(.bold)).monospacedDigit().foregroundStyle(Ink.text) }
            Text(state.problem == .mismatch ? "订单金额和本次充值对不上，请到官方住理生活核实，不要重复付款。"
                 : state.awaitingOrder ? "没有收到住理的下单结果，也没有打开支付宝，所以没有付款。" : state.paid ? "支付宝显示已付款，正在等住理入账，通常只需要几秒。请不要重复支付。" : "如果已经付款，请不要重复支付，到账通常只需要几秒。").font(.subheadline).foregroundStyle(Ink.muted)
        }
        .card(18)
        if !state.awaitingOrder { Button("再次核对订单") { Task { await control.check() } }.buttonStyle(FilledButton()).disabled(state.busy) }
        if state.canDiscard, state.problem != .mismatch {
            Button(state.awaitingOrder ? "重新选择金额" : "没有付款，放弃这一单") { if state.awaitingOrder { control.discard() } else { discarding = true } }
                .buttonStyle(SoftButton(ink: Ink.signalText, fill: Ink.card)).disabled(state.busy)
        }
        Button("稍后再查") { dismiss() }.buttonStyle(SoftButton())
    }

    @ViewBuilder private func result(_ settlement: RechargeState.Settlement) -> some View {
        let ok = settlement == .credited
        VStack(alignment: .leading, spacing: 8) {
            Text(ok ? "充值已到账" : "充值订单已关闭").font(.headline).foregroundStyle(ok ? Ink.good : Ink.signalText)
            if let fen = state.fen { Text("¥\(Fmt.money(fen))").font(.title.weight(.bold)).monospacedDigit().foregroundStyle(Ink.text) }
            Text(ok ? "余额以住理显示的为准，可能稍有延迟。" : "这一单没有完成付款，不会入账。如果支付宝显示已扣款，请联系住理核实。").font(.subheadline).foregroundStyle(Ink.muted)
        }
        .card(18)
        Button("完成") { control.acknowledge(); dismiss() }.buttonStyle(FilledButton()).disabled(state.busy)
        if !ok { Button("重新充值") { control.acknowledge() }.buttonStyle(SoftButton()).disabled(state.busy) }
    }
}

private extension RechargeOffer { var key: String { "\(id)|\(fen)" } }
