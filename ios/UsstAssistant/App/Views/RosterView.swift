import SwiftUI

/// 本人在教务官网的已选课程，只读。刷新失败时保留上次读到的内容；选课本身在学校网页办理。
struct RosterView: View {
    @EnvironmentObject private var model: AppModel
    @State private var roster: OfficialRoster?
    @State private var failure: OfficialRoster.Failure?
    @State private var loading = false

    var body: some View {
        Page {
            VStack(alignment: .leading, spacing: 12) {
                header
                if roster == nil, failure == nil { Working(text: "正在读取你在教务官网的已选课程…") }
                if let failure { problem(failure) }
                if let roster { list(roster) }
            }
            .card()
            NavigationLink { SchoolPage(title: "学校选课网页", address: URL(string: SchoolPortal.jwgl + OfficialRoster.page)!) } label: { Label("打开学校选课网页", systemImage: "safari") }
                .buttonStyle(SoftButton())
            Text("这里只能查看，选课和退课请在学校网页办理。结果以教务官网为准。").font(.footnote).foregroundStyle(Ink.muted)
        }
        .navigationTitle("自主选课").navigationBarTitleDisplayMode(.inline)
        .refreshable { await load() }
        // 从学校网页返回时也会重新读取：可能刚登录过，或改过选课。
        .task { await load() }
        .onChange(of: model.gate) { old, next in if old != nil, next == nil { Task { await load() } } }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(roster.map { "官网已选 · \($0.chosen.count) 个教学班" } ?? "官网已选").font(.headline).foregroundStyle(Ink.text)
                if let roster, !roster.chosen.isEmpty, let credits = roster.credits {
                    Text("共 \(OfficialRoster.format(credits)) 学分").font(.subheadline).monospacedDigit().foregroundStyle(Ink.muted)
                }
            }
            Spacer(minLength: 8)
            if loading, roster != nil || failure != nil { ProgressView() }
        }
    }

    @ViewBuilder private func problem(_ failure: OfficialRoster.Failure) -> some View {
        Notice(text: failure.text)
        Text("诊断码 \(failure.code)").font(.footnote).monospacedDigit().foregroundStyle(Ink.muted).textSelection(.enabled)
        if failure.needsLogin { Button("重新登录") { model.gate = .academic }.buttonStyle(FilledButton()) }
        else { Button("重试") { Task { await load() } }.buttonStyle(SoftButton()).disabled(loading) }
    }

    @ViewBuilder private func list(_ roster: OfficialRoster) -> some View {
        if roster.chosen.isEmpty { Text("官网返回的已选列表为空。").font(.subheadline).foregroundStyle(Ink.muted) }
        ForEach(roster.chosen) { item in
            Divider().overlay(Ink.line)
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(item.name).font(.body.weight(.semibold)).foregroundStyle(Ink.text)
                    Spacer(minLength: 0)
                    if let credits = item.credits { Text("\(OfficialRoster.format(credits)) 学分").font(.subheadline).monospacedDigit().foregroundStyle(Ink.muted).fixedSize() }
                }
                ForEach([[item.code, item.className, item.teacher], [item.time, item.room]], id: \.self) { line in
                    let text = line.filter { !$0.isBlank }.joined(separator: " · ")
                    if !text.isEmpty { Text(text).font(.subheadline).foregroundStyle(Ink.muted) }
                }
            }
            .accessibilityElement(children: .combine)
        }
        if !roster.open { Text("官网当前未开放选课，只能查看。").font(.footnote).foregroundStyle(Ink.muted) }
    }

    private func load() async {
        guard !loading else { return }
        loading = true
        defer { loading = false }
        do {
            roster = try await model.roster()
            failure = nil
        } catch let error as OfficialRoster.Failure { failure = error } catch {}
    }
}
