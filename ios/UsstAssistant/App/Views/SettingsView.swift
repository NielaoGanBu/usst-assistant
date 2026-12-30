import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var leaving = false

    var body: some View {
        Form {
            Section("学校账号") {
                if let user = model.profile {
                    LabeledContent("姓名", value: user.name)
                    if !model.student.isEmpty { LabeledContent("学号", value: model.student) }
                    if model.learningExpired { Button("重新登录") { model.gate = .learning } }
                } else { Button("登录学校账号") { model.gate = .learning } }
                Button { Task { await model.syncSchedule() } } label: {
                    LabeledContent("同步课表、考试和成绩") {
                        if model.busy.contains(.schedule) { ProgressView() } else { Text(model.schedule.official.fetchedAt.map { Fmt.short($0, now: model.now) } ?? "尚未同步") }
                    }
                }
                .disabled(model.busy.contains(.schedule))
            }
            Section {
                Picker("上课提醒", selection: Binding { model.reminder ?? 0 } set: { value in Task { await model.setReminder(value == 0 ? nil : value) } }) {
                    Text("关闭").tag(0)
                    ForEach(Reminders.choices, id: \.self) { Text("提前 \($0) 分钟").tag($0) }
                }
            } footer: { Text("由系统通知送达，不用让 App 一直在后台运行。一次最多排好之后的 60 节课，偶尔打开 App 就会继续往后排。") }
            Section("关于") {
                NavigationLink("使用说明与免责声明") { TextPage(title: "使用说明与免责声明", text: Self.notice) }
                NavigationLink("开源许可") { TextPage(title: "开源许可", text: Self.licenses) }
                LabeledContent("版本", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "开发版")
            }
            if model.signedIn || !model.schedule.isEmpty {
                Section { Button("退出学校账号", role: .destructive) { leaving = true } } footer: { Text("住理生活是另一个账号，请在“校园 > 住理生活”里退出。") }
            }
        }
        .scrollContentBackground(.hidden).pageBackground()
        .navigationTitle("设置").navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
        .confirmationDialog("退出学校账号？", isPresented: $leaving, titleVisibility: .visible) {
            Button("退出并删除本机数据", role: .destructive) { Task { await model.signOut() } }
        } message: { Text("会从这台手机删除课表、成绩、作业缓存，以及你自己添加的课程、临时调课和备注。删除后无法恢复。") }
    }

    private static let notice = """
    上理助手是学生自制的非官方应用，与上海理工大学、畅课和住理生活没有隶属或合作关系。

    学校账号只在学校官方网页里登录，本应用不读取也不保存学校密码。登录状态、课表和成绩只存在这台手机上，不经过任何中转服务器。

    住理生活的手机号和密码只在登录时直接发给住理，不保存密码。开水和停水由住理服务和现场设备执行，关闭应用不会停水。最终费用以住理账单为准。

    签到结果以学校系统为准。请在本人到场时签到。
    """

    private static var licenses: String {
        ["whxinna-kmp-LICENSE", "course-schedule-LICENSE"].compactMap { name in
            Bundle.main.url(forResource: name, withExtension: "txt").flatMap { try? String(contentsOf: $0, encoding: .utf8) }.map { "\(name.replacingOccurrences(of: "-LICENSE", with: ""))\n\n\($0)" }
        }.joined(separator: "\n\n────────\n\n")
    }
}

struct TextPage: View {
    let title: String, text: String
    var body: some View {
        Page { Text(text).font(.body).foregroundStyle(Ink.text).lineSpacing(4).textSelection(.enabled) }.navigationTitle(title).navigationBarTitleDisplayMode(.inline)
    }
}
