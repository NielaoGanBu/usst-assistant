import SwiftUI

struct RollcallsView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var answering: Rollcall?

    var body: some View {
        Page {
            SignInBanner()
            if model.signedIn {
                let live = model.liveRollcalls, past = model.rollcalls.filter { !$0.isLive }
                ForEach(live) { item in LiveRollcall(item: item) { act(item) } }
                if live.isEmpty {
                    EmptyNote(icon: "dot.radiowaves.left.and.right", title: "现在没有点名", detail: "下拉刷新。老师刚发起时可能还没出现在汇总里，可以逐门课查一遍。").card(0)
                }
                Button { Task { await model.refreshRollcalls(scanAll: true) } } label: {
                    if model.busy.contains(.rollcalls) { HStack { ProgressView(); Text("正在查询…") } } else { Text("逐门课查找点名") }
                }
                .buttonStyle(SoftButton()).disabled(model.busy.contains(.rollcalls))
                if let at = model.rollcallsAt { Text("更新于 \(Fmt.short(at, now: model.now))").font(.footnote).monospacedDigit().foregroundStyle(Ink.muted).frame(maxWidth: .infinity) }
                if !past.isEmpty {
                    SectionTitle(title: "今天的记录")
                    VStack(spacing: 0) { ForEach(past) { RollcallHistoryRow(item: $0, now: model.now, divider: $0.id != past.last?.id) } }.card(14)
                }
            }
        }
        .refreshable { await model.refreshRollcalls() }
        .navigationTitle("课堂签到").navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
        .sheet(item: $answering) { item in NavigationStack { AnswerView(item: item) }.presentationDetents(item.kind == .radar ? [.large] : [.medium, .large]) }
        .task { if !model.isDemo { await model.refreshRollcalls(quiet: true) } }
    }

    private func act(_ item: Rollcall) {
        guard item.kind == .qr else { answering = item; return }
        dismiss()
        // 等面板收起再打开相机，两层不能同时弹。
        Task { try? await Task.sleep(nanoseconds: 450_000_000); model.scanning = .any }
    }
}

private struct LiveRollcall: View {
    let item: Rollcall
    let run: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack { Badge(text: item.kind.label, ink: Ink.signalText, fill: Ink.signalSoft); Spacer(); Text(Fmt.short(item.start)).font(.subheadline).monospacedDigit().foregroundStyle(Ink.muted) }
            Text(item.courseName.or(item.title).or("课堂点名")).font(.title3.weight(.bold)).foregroundStyle(Ink.text)
            switch item.kind {
            case .manual: Text("由老师现场点名，不需要操作。").font(.subheadline).foregroundStyle(Ink.muted)
            case .qr: Button("扫码签到", action: run).buttonStyle(FilledButton(color: Ink.signal))
            case .number: Button("输入数字口令", action: run).buttonStyle(FilledButton(color: Ink.signal))
            case .selfRegistration: Button("签到", action: run).buttonStyle(FilledButton(color: Ink.signal))
            case .radar: Button("用位置签到", action: run).buttonStyle(FilledButton(color: Ink.signal))
            }
        }
        .card()
    }
}

struct RollcallHistoryRow: View {
    let item: Rollcall, now: Date, divider: Bool
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.courseName.or("课堂点名")).font(.body).foregroundStyle(Ink.text).lineLimit(1)
                    Text("\(item.kind.label) · \(Fmt.short(item.start, now: now))").font(.footnote).monospacedDigit().foregroundStyle(Ink.muted)
                }
                Spacer(minLength: 8)
                let bad = item.bucket == .absent || item.bucket == .late, good = item.bucket == .onCall
                Text(item.statusLabel).font(.subheadline.weight(.semibold)).foregroundStyle(bad ? Ink.signalText : good ? Ink.good : Ink.muted)
            }
            .padding(.vertical, 10)
            if divider { Divider().overlay(Ink.line) }
        }
    }
}

struct AnswerView: View {
    let item: Rollcall
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @StateObject private var radar = RadarSensor()
    @State private var code = ""
    @State private var busy = false
    @State private var problem: String?
    @State private var beacon: Bool?
    @FocusState private var typing: Bool

    var body: some View {
        Page {
            Text(item.courseName.or("课堂点名")).font(.title2.weight(.bold)).foregroundStyle(Ink.text)
            switch item.kind {
            case .number: number
            case .radar: position
            default:
                Text("老师开放了自主签到，请确认你已到场。").font(.body).foregroundStyle(Ink.muted)
                submit("确认签到", ready: true) { try await model.learning.answerSelf(item.id) }
            }
            if let problem { Notice(text: problem) }
        }
        .navigationTitle(item.kind.label).navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } } }
        .interactiveDismissDisabled(busy)
    }

    @ViewBuilder private var number: some View {
        TextField("0000", text: $code).keyboardType(.numberPad).textContentType(.oneTimeCode).font(.system(size: 44, weight: .bold, design: .rounded)).monospacedDigit()
            .multilineTextAlignment(.center).focused($typing).frame(minHeight: 84).background(Ink.card, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
            .onChange(of: code) { _, next in code = String(next.filter { $0.isASCII && $0.isNumber }.prefix(8)) }.onAppear { typing = true }
            .accessibilityLabel("数字口令")
        submit("签到", ready: code.count >= 4) { try await model.learning.answerNumber(item.id, code: code) }
    }

    @ViewBuilder private var position: some View {
        VStack(alignment: .leading, spacing: 12) {
            status("location", "当前位置", radar.fix.map { "误差约 \(Int($0.accuracy)) 米" } ?? radar.locationNote, done: radar.fix != nil)
            if beacon == true { status("wave.3.right", "教室蓝牙", radar.hit(item.id) == nil ? radar.bluetoothNote : "已收到教室信号", done: radar.hit(item.id) != nil) }
            if beacon == nil { HStack(spacing: 8) { ProgressView(); Text("正在确认本场要求…").font(.subheadline).foregroundStyle(Ink.muted) } }
        }
        .card()
        Text("位置只在你按下签到时发给学校。人不在教室时，学校会判定不在范围内。").font(.footnote).foregroundStyle(Ink.muted)
        submit("用当前位置签到", ready: radar.fix != nil && beacon != nil && (beacon == false || radar.hit(item.id) != nil)) {
            try await model.learning.answerRadar(item.id, fix: radar.fix!, needsBeacon: beacon!, beacon: radar.hit(item.id), user: model.profile?.id ?? 0)
        }
        .task {
            radar.locate()
            await require()
        }
        .onDisappear { radar.stop() }
    }

    private func require() async {
        do { beacon = try await model.learning.needsBeacon(item) } catch is SignInRequired { problem = model.explain(SignInRequired()); return } catch {
            // 详情没读到时沿用列表里明确写过的要求；列表也没说，就按需要蓝牙处理，不放过漏签。
            beacon = item.useBeacon ?? true
        }
        if beacon == true { radar.listen() }
    }

    private func status(_ icon: String, _ title: String, _ detail: String, done: Bool) -> some View {
        HStack(spacing: 12) {
            IconWell(name: icon)
            VStack(alignment: .leading, spacing: 1) { Text(title).font(.headline).foregroundStyle(Ink.text); Text(detail).font(.subheadline).monospacedDigit().foregroundStyle(Ink.muted) }
            Spacer()
            if done { Image(systemName: "checkmark.circle.fill").font(.title3).foregroundStyle(Ink.good) } else { ProgressView() }
        }
    }

    private func submit(_ title: String, ready: Bool, _ work: @escaping () async throws -> AnswerOutcome) -> some View {
        Button {
            busy = true
            problem = nil
            Task {
                defer { busy = false }
                do {
                    let outcome = try await work()
                    if outcome.ok { model.toast = outcome.message; await model.answered(outcome); dismiss() } else { problem = outcome.message }
                } catch { problem = model.explain(error) }
            }
        } label: { if busy { HStack { ProgressView().tint(.white); Text("正在签到…") } } else { Text(title) } }
            .buttonStyle(FilledButton(color: Ink.signal)).disabled(!ready || busy)
    }
}
