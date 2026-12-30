import SwiftUI

struct StudyView: View {
    @EnvironmentObject private var model: AppModel
    @State private var query = ""

    var body: some View {
        Page {
            SignInBanner()
            if model.signedIn {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass").foregroundStyle(Ink.muted)
                    TextField(model.section == .homework ? "搜索作业或课程名称" : "搜索课程或老师", text: $query).submitLabel(.search).autocorrectionDisabled()
                    if !query.isEmpty { Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Ink.muted).frame(width: 32, height: 44) }.accessibilityLabel("清空") }
                }
                .padding(.horizontal, 14).frame(minHeight: 48).background(Ink.card, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
                if model.section == .homework { homework } else { courses }
            } else if model.busy.contains(.learning) { Working(text: "正在读取…") }
        }
        .refreshable { await model.refreshLearning() }
        .modifier(RootHeader {
            Picker("内容", selection: $model.section) { ForEach(AppModel.StudySection.allCases) { Text($0.rawValue) } }
                .pickerStyle(.segmented).frame(maxWidth: 190)
        })
        .onChange(of: model.section) { query = "" }
    }

    private func hit(_ texts: String...) -> Bool {
        let key = query.trimmed
        return key.isEmpty || texts.contains { $0.localizedCaseInsensitiveContains(key) }
    }

    // MARK: 作业

    @ViewBuilder private var homework: some View {
        let now = model.now
        let list = model.homework.filter { hit($0.title, $0.courseName) }
        let live = list.filter { ($0.endTime ?? .distantFuture) > now }
        let next = query.isBlank ? live.first { $0.endTime != nil } : nil
        let rest = live.filter { $0.id != next?.id }
        if let next { NavigationLink { TodoDestination(todo: next) } label: { DeadlineCard(todo: next, now: now) }.buttonStyle(CardButton()) }
        let soon = now.addingTimeInterval(7 * 86_400)
        group("7 天内", rest.filter { $0.endTime.map { $0 <= soon } ?? false })
        group("更晚", rest.filter { $0.endTime.map { $0 > soon } ?? false })
        group("没有截止时间", rest.filter { $0.endTime == nil })
        group("已逾期", list.filter { ($0.endTime ?? .distantFuture) <= now }.reversed())
        if list.isEmpty {
            if model.busy.contains(.learning), model.learnedAt == nil { Working(text: "正在读取作业…") } else {
                EmptyNote(icon: "checkmark.circle", title: query.isBlank ? "没有待交作业" : "没有找到“\(query.trimmed)”",
                          detail: query.isBlank ? "老师布置后会出现在这里。" : "换个关键词试试。").card(0)
            }
        }
    }

    @ViewBuilder private func group(_ title: String, _ items: [Todo]) -> some View {
        if !items.isEmpty {
            SectionTitle(title: title, detail: "\(items.count) 项")
            ForEach(items) { todo in
                NavigationLink { TodoDestination(todo: todo) } label: { TodoRow(todo: todo, now: model.now) }.buttonStyle(CardButton())
            }
        }
    }

    // MARK: 课程

    @ViewBuilder private var courses: some View {
        let list = model.courses.filter { hit($0.name, $0.teachers.joined(separator: " ")) }
        if model.semesters.count > 1 {
            HStack {
                Text("\(list.count) 门课程").font(.subheadline).foregroundStyle(Ink.muted).monospacedDigit()
                Spacer()
                Menu {
                    ForEach(model.semesters) { item in
                        Button { Task { await model.choose(semester: item.id) } } label: {
                            if item.id == model.semester { Label(item.name, systemImage: "checkmark") } else { Text(item.name) }
                        }
                    }
                } label: {
                    HStack(spacing: 4) { Text(model.semesters.first { $0.id == model.semester }?.name ?? "学期"); Image(systemName: "chevron.up.chevron.down").font(.caption) }
                        .font(.subheadline.weight(.semibold)).frame(minHeight: 44)
                }
            }
        }
        ForEach(list) { course in
            NavigationLink { CourseHubView(course: course) } label: {
                HStack(spacing: 12) {
                    let tone = model.tone(course.name)
                    Text(String(course.name.prefix(1))).font(.headline).foregroundStyle(tone.ink).frame(width: 42, height: 42)
                        .background(tone.fill, in: RoundedRectangle(cornerRadius: Radius.well, style: .continuous)).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(course.name).font(.headline).foregroundStyle(Ink.text).multilineTextAlignment(.leading)
                        let detail = [course.teachers.joined(separator: "、"), course.department].filter { !$0.isBlank }.joined(separator: " · ")
                        if !detail.isEmpty { Text(detail).font(.subheadline).foregroundStyle(Ink.muted).lineLimit(1) }
                    }
                    Spacer(minLength: 6)
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Ink.muted)
                }
                .card(14)
            }
            .buttonStyle(CardButton())
        }
        if list.isEmpty {
            if model.busy.contains(.learning) { Working(text: "正在读取课程…") } else { EmptyNote(icon: "book", title: query.isBlank ? "本学期还没有课程" : "没有找到“\(query.trimmed)”").card(0) }
        }
    }
}

struct DeadlineCard: View {
    let todo: Todo, now: Date
    var body: some View {
        let left = max(0, (todo.endTime ?? now).timeIntervalSince(now)), minutes = Int(left / 60)
        let parts = minutes >= 48 * 60 ? [("\(minutes / 1440)", "天"), ("\(minutes / 60 % 24)", "小时")] : [("\(minutes / 60)", "小时"), ("\(minutes % 60)", "分")]
        VStack(alignment: .leading, spacing: 8) {
            HStack { Text("下一个截止").foregroundStyle(Ink.muted); Spacer(); Text(todo.type == "exam" ? "测验" : "作业").fontWeight(.semibold).foregroundStyle(Ink.signalText) }.font(.subheadline)
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                ForEach(parts, id: \.1) { value, unit in
                    Text(value).font(.system(.largeTitle, weight: .bold)).monospacedDigit()
                    Text(unit).font(.headline).padding(.trailing, 4)
                }
            }
            .foregroundStyle(Ink.signalText)
            Text(todo.title).font(.title3.weight(.semibold)).foregroundStyle(Ink.text).multilineTextAlignment(.leading)
            HStack { Text(todo.courseName).lineLimit(1); Spacer(minLength: 8); Text(Fmt.short(todo.endTime, now: now)).monospacedDigit().fixedSize() }.font(.subheadline).foregroundStyle(Ink.muted)
        }
        .card(18)
    }
}

struct TodoRow: View {
    let todo: Todo, now: Date
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Adaptive(spacing: 6) {
                Text(todo.courseName.or("待办")).font(.subheadline).foregroundStyle(Ink.muted).lineLimit(1)
                Spacer(minLength: 0)
                if let left = Fmt.remaining(todo.endTime, now: now) {
                    Badge(text: left.text, ink: left.urgent ? Ink.signalText : Ink.muted, fill: left.urgent ? Ink.signalSoft : Ink.well)
                }
            }
            Text(todo.title).font(.headline).foregroundStyle(Ink.text).multilineTextAlignment(.leading)
            if let end = todo.endTime { Text("截止 \(Fmt.short(end, now: now))").font(.subheadline).monospacedDigit().foregroundStyle(Ink.muted) }
        }
        .card(14)
    }
}

struct TodoDestination: View {
    let todo: Todo
    var body: some View {
        if todo.type == "homework" { HomeworkView(id: todo.id, title: todo.title, courseName: todo.courseName) } else {
            SchoolPage(title: todo.title, address: URL(string: "\(LearningAPI.site)/course/\(todo.courseId)/learning-activity/full-screen#/\(todo.type == "exam" ? "exam/" : "")\(todo.id)")!)
        }
    }
}
