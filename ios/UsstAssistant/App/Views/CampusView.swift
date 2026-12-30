import SwiftUI

struct CampusView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        Page {
            SectionTitle(title: "宿舍生活")
            DormCard()
            ZhuliCard(account: model.account)
            SectionTitle(title: "教务工具")
            entry("chart.bar", "成绩与绩点", model.grades.isEmpty ? "同步课表后显示" : "\(Grade.summarize(model.grades).count) 门 · 绩点 \(String(format: "%.2f", Grade.summarize(model.grades).gpa))") { GradesView() }
            entry("pencil.and.list.clipboard", "考试安排", exams) { ExamsView() }
            entry("door.left.hand.open", "空教室", "按周次和节次查询") { RoomsView() }
            entry("checklist", "自主选课", "查看官网已选的课程") { RosterView() }
            entry("globe", "教务系统网页", "评教等其他功能在学校网页办理") { SchoolPage(title: "教务系统", address: URL(string: SchoolPortal.Service.academic.entry)!) }
        }
        .modifier(RootHeader { HeaderText(title: "校园", detail: "宿舍与教务工具") })
    }

    private var exams: String {
        let list = model.schedule.upcomingExams(model.now)
        guard let first = list.first else { return model.schedule.official.examsKnown ? "暂无未结束的考试" : "上次同步没有读到考试" }
        return "\(list.count) 场 · 最近 \(first.date?.short ?? "时间待公布")"
    }

    private func entry(_ icon: String, _ title: String, _ detail: String, @ViewBuilder _ page: () -> some View) -> some View {
        NavigationLink(destination: page) { EntryRow(icon: icon, title: title, detail: detail).card(14) }.buttonStyle(CardButton())
    }
}

private struct DormCard: View {
    @EnvironmentObject private var model: AppModel
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("宿舍电费", systemImage: "bolt").font(.headline).foregroundStyle(Ink.text)
                Spacer()
                Button(model.student.isEmpty ? "同步课表" : model.dorm == nil ? "查询" : "更新") {
                    Task { if model.student.isEmpty { await model.syncSchedule() } else { await model.queryDorm() } }
                }
                .buttonStyle(SoftButton(wide: false)).disabled(model.busy.contains(.dorm) || model.busy.contains(.schedule))
            }
            if let dorm = model.dorm {
                HStack(spacing: 10) { meter("照明", dorm.values.lightMoney, dorm.values.lightPower); meter("空调", dorm.values.acMoney, dorm.values.acPower) }
                Text("\(Fmt.short(dorm.checkedAt, now: model.now)) 查询").font(.footnote).monospacedDigit().foregroundStyle(Ink.muted)
            } else if model.dormProblem == nil {
                Text(model.student.isEmpty ? "先同步课表核实本人学号，再查询照明和空调余量。" : "需要连接校园网。").font(.subheadline).foregroundStyle(Ink.muted)
            }
            if model.busy.contains(.dorm) { HStack(spacing: 8) { ProgressView(); Text("正在查询…").font(.subheadline).foregroundStyle(Ink.muted) } }
            if let problem = model.dormProblem { Notice(text: problem.message) }
        }
        .card()
    }

    private func meter(_ title: String, _ money: String?, _ power: String?) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.footnote).foregroundStyle(Ink.muted)
            Text(money.map { "¥\($0)" } ?? "未返回").font(.title2.weight(.bold)).monospacedDigit().foregroundStyle(Ink.text).lineLimit(1).minimumScaleFactor(0.6)
            if let power { Text("剩余 \(power) 度").font(.footnote).monospacedDigit().foregroundStyle(Ink.muted) }
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading).background(Ink.well, in: RoundedRectangle(cornerRadius: Radius.inner, style: .continuous))
    }
}

private struct ZhuliCard: View {
    @ObservedObject var account: WhxinnaAccount
    var body: some View {
        NavigationLink { ZhuliView(account: account) } label: {
            if let connection = account.login.connection {
                EntryRow(icon: "drop", title: "住理生活", detail: "\(connection.projectName) · 查余额、扫码洗浴").card(14)
            } else { EntryRow(icon: "drop", title: "住理生活", detail: "登录后可查余额、扫码洗浴", trailing: "登录").card(14) }
        }
        .buttonStyle(CardButton())
    }
}

// MARK: 成绩

struct GradesView: View {
    @EnvironmentObject private var model: AppModel
    var body: some View {
        Page {
            if model.grades.isEmpty {
                EmptyNote(icon: "chart.bar", title: "还没有成绩", detail: "成绩会和课表一起同步。", action: "同步", busy: model.busy.contains(.schedule)) { Task { await model.syncSchedule() } }.card(0)
            } else {
                let all = Grade.summarize(model.grades)
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) { Text(String(format: "%.2f", all.gpa)).font(.system(size: 40, weight: .bold)).monospacedDigit(); Text("学分加权绩点").font(.subheadline).foregroundStyle(Ink.onHeroMuted) }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 2) { Text(number(all.passed)).font(.title2.weight(.bold)).monospacedDigit(); Text("已获学分").font(.subheadline).foregroundStyle(Ink.onHeroMuted) }
                }
                .foregroundStyle(.white).padding(20).background(Ink.hero, in: RoundedRectangle(cornerRadius: Radius.hero, style: .continuous))
                ForEach(model.grades.map(\.termKey).distinct { $0 }, id: \.self) { key in
                    let items = model.grades.filter { $0.termKey == key }, sum = Grade.summarize(items)
                    SectionTitle(title: items[0].termLabel, detail: "绩点 \(String(format: "%.2f", sum.gpa))")
                    VStack(spacing: 0) {
                        ForEach(items) { item in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.name).font(.body).foregroundStyle(Ink.text)
                                    Text(["\(number(item.credit)) 学分", item.nature, item.gpa.map { "绩点 \(number($0))" } ?? ""].filter { !$0.isBlank }.joined(separator: " · ")).font(.footnote).monospacedDigit().foregroundStyle(Ink.muted)
                                }
                                Spacer(minLength: 8)
                                Text(item.scoreText.or("未公布")).font(.title3.weight(.bold)).monospacedDigit().foregroundStyle(item.passed ? Ink.text : Ink.signalText)
                            }
                            .padding(.vertical, 10)
                            if item.id != items.last?.id { Divider().overlay(Ink.line) }
                        }
                    }
                    .card(14)
                }
                Text("教务没有给绩点的课按学校 4.5 分制换算，仅供参考。").font(.footnote).foregroundStyle(Ink.muted)
            }
        }
        .refreshable { await model.syncSchedule() }
        .navigationTitle("成绩与绩点").navigationBarTitleDisplayMode(.inline)
    }
    private func number(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(0...2))) }
}

// MARK: 考试

struct ExamRow: View {
    let exam: Exam, now: Date
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(spacing: 0) {
                if let date = exam.date { Text("\(date.month)月").font(.caption); Text("\(date.day)").font(.title3.weight(.bold)).monospacedDigit() } else { Text("待定").font(.subheadline.weight(.semibold)) }
            }
            .foregroundStyle(Ink.navyIcon).frame(width: 48, height: 48).background(Ink.accentSoft, in: RoundedRectangle(cornerRadius: Radius.well, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(exam.name).font(.headline).foregroundStyle(Ink.text)
                Text([exam.start.map { "\($0.text)–\(exam.end?.text ?? "")" } ?? "时间待公布", exam.seat.isBlank ? "" : "座位 \(exam.seat)"].filter { !$0.isEmpty }.joined(separator: " · ")).font(.subheadline).monospacedDigit().foregroundStyle(Ink.muted)
                Text(exam.room.or("考场待公布")).font(.subheadline).foregroundStyle(Ink.muted).multilineTextAlignment(.leading)
            }
            Spacer(minLength: 6)
            if let date = exam.date, date >= Day(now) { Badge(text: date == Day(now) ? "今天" : "\(date - Day(now)) 天后") }
        }
    }
}

struct ExamsView: View {
    @EnvironmentObject private var model: AppModel
    var body: some View {
        let next = model.schedule.upcomingExams(model.now), past = model.schedule.exams.filter { exam in !next.contains(exam) }
        Page {
            if !model.schedule.official.examsKnown { Notice(text: "上次同步没有读到考试安排，下面可能不完整。") }
            if next.isEmpty, past.isEmpty { EmptyNote(icon: "pencil.and.list.clipboard", title: "还没有考试安排", detail: "学校公布后同步课表即可看到。", action: "同步", busy: model.busy.contains(.schedule)) { Task { await model.syncSchedule() } }.card(0) }
            ForEach(next) { ExamRow(exam: $0, now: model.now).card(14) }
            if !past.isEmpty { SectionTitle(title: "已结束"); ForEach(past) { ExamRow(exam: $0, now: model.now).card(14).opacity(0.7) } }
        }
        .refreshable { await model.syncSchedule() }
        .navigationTitle("考试安排").navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: 空教室

struct RoomsView: View {
    @EnvironmentObject private var model: AppModel
    @State private var week = 1
    @State private var day = 1
    @State private var from = 1
    @State private var to = 2
    @State private var rooms: [FreeRoom]?
    @State private var busy = false
    @State private var problem: String?
    @State private var ready = false

    var body: some View {
        Page {
            VStack(spacing: 4) {
                line("周次") { Picker("周次", selection: $week) { ForEach(1...25, id: \.self) { Text("第 \($0) 周") } } }
                line("星期") { Picker("星期", selection: $day) { ForEach(1...7, id: \.self) { Text(Day.names[$0]) } } }
                line("开始") { Picker("开始", selection: Binding { from } set: { from = $0; to = max(to, $0) }) { ForEach(1...13, id: \.self) { Text("第 \($0) 节 \(model.schedule.period($0).start.text)") } } }
                line("结束") { Picker("结束", selection: $to) { ForEach(from...13, id: \.self) { Text("第 \($0) 节 \(model.schedule.period($0).end.text)") } } }
                Button { search() } label: { if busy { HStack { ProgressView().tint(.white); Text("正在查询…") } } else { Text("查询空教室") } }.buttonStyle(FilledButton()).disabled(busy || model.student.isEmpty).padding(.top, 8)
            }
            .card()
            if model.student.isEmpty { Notice(text: "先同步课表核实本人学号，再查询空教室。") }
            if let problem { Notice(text: problem) }
            if let rooms {
                if rooms.isEmpty { EmptyNote(icon: "door.left.hand.closed", title: "这个时段没有空教室").card(0) }
                ForEach(rooms.map(\.building).distinct { $0 }, id: \.self) { building in
                    let list = rooms.filter { $0.building == building }
                    SectionTitle(title: building, detail: "\(list.count) 间")
                    VStack(spacing: 0) {
                        ForEach(list) { room in
                            HStack { Text(room.name).foregroundStyle(Ink.text); Spacer(); Text([room.type, room.seats > 0 ? "\(room.seats) 座" : ""].filter { !$0.isBlank }.joined(separator: " · ")).font(.subheadline).monospacedDigit().foregroundStyle(Ink.muted) }.padding(.vertical, 10)
                            if room.id != list.last?.id { Divider().overlay(Ink.line) }
                        }
                    }
                    .card(14)
                }
            }
        }
        .navigationTitle("空教室").navigationBarTitleDisplayMode(.inline)
        .onAppear { if !ready { ready = true; week = model.schedule.displayWeek(model.today); day = model.today.weekday } }
    }

    private func line(_ title: String, @ViewBuilder _ content: () -> some View) -> some View { HStack { Text(title).foregroundStyle(Ink.text); Spacer(); content() }.frame(minHeight: 44) }

    private func search() {
        busy = true
        problem = nil
        Task {
            defer { busy = false }
            do { rooms = try await model.rooms(week: week, day: day, sections: Array(from...to)) } catch is SignInRequired { model.gate = .academic } catch { problem = model.explain(error) }
        }
    }
}
