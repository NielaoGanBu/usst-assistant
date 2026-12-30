import SwiftUI

/// 一门课的详情。能改的都只存在本机，重新同步不会丢。
struct CourseSheet: View {
    let course: Course, week: Int
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var change = SessionOverride()
    @State private var must: MustScope = .none
    @State private var reason = ""
    @State private var memo = ""
    @State private var moving = false
    @State private var deleting = false

    private enum MustScope: String, CaseIterable, Identifiable { case none = "不标记", once = "这一节", all = "整门课"; var id: Self { self } }
    private var key: String { Schedule.occurrenceKey(course, week) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    row("时间", "\(Day.names[course.day]) \(course.sectionText) · \(model.schedule.times(course).start.text)–\(model.schedule.times(course).end.text)")
                    row("教室", [course.campus, course.room].filter { !$0.isBlank }.joined(separator: " ").or("教室待定"))
                    if !course.teacher.isBlank { row("老师", course.teacher) }
                    row("周次", course.weeksText.or(Self.weeks(course.weeks)))
                    let progress = model.schedule.progress(course, today: model.today)
                    row("进度", "已上 \(progress.done) / \(progress.total) 次")
                    if !course.credit.isBlank { row("学分", [course.credit, course.assessment].filter { !$0.isBlank }.joined(separator: " · ")) }
                }
                Section {
                    Toggle("停课", isOn: $change.cancelled)
                    if !change.cancelled {
                        TextField("临时换教室", text: $change.room)
                        Toggle("改到其他时间", isOn: $moving)
                        if moving {
                            Picker("星期", selection: Binding { change.day ?? course.day } set: { change.day = $0 }) { ForEach(1...7, id: \.self) { Text(Day.names[$0]) } }
                            SectionPicker(from: Binding { change.startSection ?? course.startSection } set: { change.startSection = $0 },
                                          to: Binding { change.endSection ?? course.endSection } set: { change.endSection = $0 }, sections: model.schedule.sections)
                        }
                    }
                } header: { Text("第 \(week) 周临时调整") } footer: { Text("只改这一周这一节，其他周不变。") }
                Section("不能缺课") {
                    Picker("提醒范围", selection: $must) { ForEach(MustScope.allCases) { Text($0.rawValue) } }.pickerStyle(.segmented)
                    if must != .none { TextField("原因，例如期中测验（可不填）", text: $reason) }
                }
                Section("备注") { TextField("考核方式、群号、作业要求", text: $memo, axis: .vertical).lineLimit(2...6) }
                if course.isCustom {
                    Section {
                        NavigationLink("编辑课程") { CourseEditor(course: course, done: { dismiss() }) }
                        Button("删除课程", role: .destructive) { deleting = true }
                    }
                }
            }
            .scrollContentBackground(.hidden).pageBackground()
            .navigationTitle(course.name).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("保存", action: save) }
            }
            .confirmationDialog("删除“\(course.name)”？", isPresented: $deleting, titleVisibility: .visible) {
                Button("删除课程", role: .destructive) { model.edit { $0.custom.removeAll { $0.customId == course.customId } }; dismiss() }
            } message: { Text("这是你自己添加的课程，删除后无法恢复。") }
        }
        .presentationDetents([.large])
        .onAppear(perform: load)
    }

    private func row(_ title: String, _ value: String) -> some View {
        LabeledContent(title) { Text(value).foregroundStyle(Ink.text).multilineTextAlignment(.trailing).monospacedDigit() }
    }

    /// 1–8、10 周；单双周单独写明。
    static func weeks(_ weeks: Set<Int>) -> String {
        let all = weeks.sorted()
        guard let first = all.first, let last = all.last else { return "未设置" }
        if all.count > 2, zip(all, all.dropFirst()).allSatisfy({ $1 - $0 == 2 }) { return "\(first)–\(last) 周（\(first % 2 == 1 ? "单" : "双")）" }
        var parts: [String] = [], start = first, previous = first
        for week in all.dropFirst() + [Int.max] {
            if week == previous + 1 { previous = week; continue }
            parts.append(start == previous ? "\(start)" : "\(start)–\(previous)")
            start = week; previous = week
        }
        return parts.joined(separator: "、") + " 周"
    }

    private func load() {
        let mine = model.schedule.personal
        change = mine.overrides[key] ?? .init()
        moving = change.day != nil || change.startSection != nil
        if let text = mine.mustOne[key] { must = .once; reason = text } else if let text = mine.mustAll[course.name] { must = .all; reason = text }
        memo = mine.notes[course.name]?.memo ?? ""
    }

    private func save() {
        if !moving { change.day = nil; change.startSection = nil; change.endSection = nil }
        change.room = change.room.trimmed
        let key = key, change = change, must = must, reason = reason.trimmed, memo = memo.trimmed
        model.edit {
            $0.overrides[key] = change
            $0.mustOne[key] = must == .once ? reason : nil
            // 改成“只这一节”时，整门课的标记也要撤掉。
            $0.mustAll[course.name] = must == .all ? reason : nil
            $0.notes[course.name, default: .init()].memo = memo
        }
        dismiss()
    }
}

struct SectionPicker: View {
    @Binding var from: Int
    @Binding var to: Int
    let sections: [Int]
    var body: some View {
        Picker("开始", selection: Binding { from } set: { from = $0; to = max(to, $0) }) { ForEach(sections, id: \.self) { Text("第 \($0) 节") } }
        Picker("结束", selection: $to) { ForEach(sections.filter { $0 >= from }, id: \.self) { Text("第 \($0) 节") } }
    }
}

struct CourseEditor: View {
    let course: Course?
    var done: (() -> Void)?
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var draft = Course(name: "", day: 1, startSection: 1, endSection: 2, weeks: Set(1...16))

    private var ready: Bool { !draft.name.isBlank && !draft.weeks.isEmpty }

    var body: some View {
        Form {
            Section {
                TextField("课程名称", text: $draft.name)
                TextField("教室", text: $draft.room)
                TextField("老师", text: $draft.teacher)
            }
            Section("时间") {
                Picker("星期", selection: $draft.day) { ForEach(1...7, id: \.self) { Text(Day.names[$0]) } }
                SectionPicker(from: $draft.startSection, to: $draft.endSection, sections: model.schedule.sections)
            }
            Section {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 6), spacing: 8) {
                    ForEach(1...20, id: \.self) { week in
                        let on = draft.weeks.contains(week)
                        Button { if on { draft.weeks.remove(week) } else { draft.weeks.insert(week) } } label: {
                            Text("\(week)").font(.subheadline.weight(.semibold)).monospacedDigit().foregroundStyle(on ? .white : Ink.text)
                                .frame(maxWidth: .infinity, minHeight: 40).background(on ? Ink.navy : Ink.well, in: RoundedRectangle(cornerRadius: Radius.well, style: .continuous))
                        }
                        .buttonStyle(.plain).accessibilityLabel("第 \(week) 周").accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
                HStack {
                    Button("全选") { draft.weeks = Set(1...20) }
                    Spacer()
                    Button("单周") { draft.weeks = Set(stride(from: 1, through: 19, by: 2)) }
                    Spacer()
                    Button("双周") { draft.weeks = Set(stride(from: 2, through: 20, by: 2)) }
                    Spacer()
                    Button("清空") { draft.weeks = [] }
                }
                .font(.subheadline.weight(.semibold)).buttonStyle(.borderless)
            } header: { Text("上课周次") }
            let clash = model.schedule.conflicts(draft)
            if !clash.isEmpty { Section { Label("和\(clash.map(\.name).distinct { $0 }.joined(separator: "、"))时间冲突，仍可保存", systemImage: "exclamationmark.triangle").font(.subheadline).foregroundStyle(Ink.signalText) } }
        }
        .scrollContentBackground(.hidden).pageBackground()
        .navigationTitle(course == nil ? "添加课程" : "编辑课程").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if course == nil { ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } } }
            ToolbarItem(placement: .confirmationAction) { Button("保存", action: save).disabled(!ready) }
        }
        .onAppear { if let course { draft = course } }
    }

    private func save() {
        var next = draft
        next.name = next.name.trimmed; next.room = next.room.trimmed; next.teacher = next.teacher.trimmed
        next.weeksText = ""
        if next.customId.isEmpty { next.customId = UUID().uuidString }
        let saved = next
        model.edit {
            if let index = $0.custom.firstIndex(where: { $0.customId == saved.customId }) { $0.custom[index] = saved } else { $0.custom.append(saved) }
        }
        dismiss()
        done?()
    }
}
