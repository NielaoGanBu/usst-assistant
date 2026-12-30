import SwiftUI

struct TodayView: View {
    @EnvironmentObject private var model: AppModel
    @State private var picked: Day?
    @State private var opened: Slot?

    private var day: Day { picked ?? model.today }
    private var schedule: Schedule { model.schedule }

    var body: some View {
        Page {
            SignInBanner()
            if schedule.isEmpty { empty } else {
                WeekStrip(day: day, today: model.today, busy: { !schedule.slots(on: $0).isEmpty }) { picked = $0 == model.today ? nil : $0 }
                if picked == nil { NowCard(open: { opened = $0 }) }
            }
            if picked == nil { rollcalls; Shortcuts() }
            if !schedule.isEmpty { agenda; exams }
        }
        .refreshable { await model.refresh() }
        .modifier(RootHeader { HeaderText(title: "今天", detail: subtitle) })
        .sheet(item: $opened) { CourseSheet(course: $0.original, week: $0.week) }
    }

    private var subtitle: String {
        let today = model.today
        return [today.short, today.weekdayName, schedule.knowsTerm ? "第 \(schedule.displayWeek(today)) 周" : ""].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private var empty: some View {
        Group {
            if model.busy.contains(.schedule) { Working(text: "正在读取课表…") } else {
                EmptyNote(icon: "calendar.badge.plus", title: "还没有课表", detail: "从学校教务系统读取本学期课表、考试和成绩，也可以自己添加课程。",
                          action: "同步课表", busy: model.busy.contains(.schedule)) { Task { await model.syncSchedule() } }
            }
        }
        .card(0)
    }

    @ViewBuilder private var rollcalls: some View {
        let live = model.liveRollcalls
        if let first = live.first {
            Button { model.panel = .rollcalls } label: {
                HStack(spacing: 10) {
                    Image(systemName: "dot.radiowaves.left.and.right").font(.headline)
                    Adaptive(spacing: 6) {
                        Text("课堂签到").font(.headline).fixedSize()
                        Text(first.courseName).font(.subheadline).lineLimit(1)
                        Spacer(minLength: 0)
                        Text("\(live.count) 项进行中").font(.subheadline.weight(.semibold)).fixedSize()
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
                }
                .foregroundStyle(Ink.signalText).padding(.horizontal, 16).padding(.vertical, 8).frame(minHeight: 54)
                .background(Ink.signalSoft, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
            }
            .buttonStyle(CardButton())
        }
    }

    private var agenda: some View {
        let slots = schedule.slots(on: day), info = schedule.calendar[day]
        return VStack(alignment: .leading, spacing: 10) {
            SectionTitle(title: picked == nil ? "今日日程" : "\(day.short) \(day.weekdayName)", detail: detail(slots))
            if let source = info?.asDate { Text("调休，按 \(source.short)\(source.weekdayName) 的课表上课").font(.subheadline).foregroundStyle(Ink.muted) }
            if slots.isEmpty {
                EmptyNote(icon: "cup.and.saucer", title: info?.off == true ? info!.name.or("放假") : "没有课").card(0)
            } else {
                Timeline(slots: slots, now: day == model.today ? model.now : nil) { opened = $0 }
            }
        }
    }

    private func detail(_ slots: [Slot]) -> String {
        guard !slots.isEmpty else { return "" }
        return picked == nil ? "已完成 \(slots.filter { $0.endAt <= model.now }.count)/\(slots.count)" : "\(slots.count) 门课"
    }

    @ViewBuilder private var exams: some View {
        let list = schedule.upcomingExams(model.now).prefix(3)
        if picked == nil, !list.isEmpty {
            SectionTitle(title: "考试")
            NavigationLink { ExamsView() } label: {
                VStack(spacing: 14) { ForEach(Array(list)) { ExamRow(exam: $0, now: model.now) } }.card()
            }
            .buttonStyle(CardButton())
        }
    }
}

struct WeekStrip: View {
    let day: Day, today: Day
    let busy: (Day) -> Bool
    let pick: (Day) -> Void

    var body: some View {
        HStack(spacing: 2) {
            ForEach(0..<7, id: \.self) { offset in
                let date = day.monday + offset, on = date == day
                Button { pick(date) } label: {
                    VStack(spacing: 3) {
                        Text(String(date.weekdayName.last!)).font(.caption)
                        Text("\(date.day)").font(.body.weight(.semibold)).monospacedDigit()
                        Circle().frame(width: 4, height: 4).opacity(busy(date) ? 1 : 0)
                    }
                    .foregroundStyle(on ? .white : date == today ? Ink.accent : Ink.text)
                    .frame(maxWidth: .infinity, minHeight: 60)
                    .background { if on { RoundedRectangle(cornerRadius: Radius.inner, style: .continuous).fill(Ink.navy) } }
                }
                .buttonStyle(CardButton())
                .accessibilityLabel("\(date.short) \(date.weekdayName)\(busy(date) ? "，有课" : "")").accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .gesture(DragGesture(minimumDistance: 30).onEnded { move in
            guard abs(move.translation.width) > abs(move.translation.height) else { return }
            pick(day + (move.translation.width < 0 ? 7 : -7))
        })
    }
}

/// 正在上或下一节课。教室最大，因为赶路时只需要它。
struct NowCard: View {
    @EnvironmentObject private var model: AppModel
    let open: (Slot) -> Void

    var body: some View {
        let now = model.now, live = model.schedule.live(at: now)
        if let slot = live ?? model.schedule.next(after: now) {
            Button { open(slot) } label: {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(live != nil ? "正在上课" : slot.date == model.today ? "下一节" : "下一节 · \(when(slot.date))")
                        Spacer()
                        Text(live != nil ? "距离下课" : "距离上课")
                    }
                    .font(.subheadline.weight(.medium)).foregroundStyle(Ink.onHeroMuted)
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text(slot.course.name).font(.title3.weight(.semibold)).lineLimit(2)
                        Spacer(minLength: 0)
                        wait((live != nil ? slot.endAt : slot.startAt).timeIntervalSince(now))
                    }
                    Text(slot.course.room.or("教室待定")).font(.system(.largeTitle, weight: .bold)).lineLimit(2).minimumScaleFactor(0.7)
                    Text([slot.timeText, slot.course.sectionText, slot.course.teacher].filter { !$0.isBlank }.joined(separator: " · "))
                        .font(.subheadline).monospacedDigit().foregroundStyle(Ink.onHeroMuted)
                    if let must = model.schedule.must(slot) {
                        Label(must.isBlank ? "这节不能缺课" : must, systemImage: "exclamationmark.circle.fill").font(.subheadline.weight(.semibold))
                    }
                }
                .foregroundStyle(.white).multilineTextAlignment(.leading).padding(20).frame(maxWidth: .infinity, alignment: .leading)
                .background(Ink.hero, in: RoundedRectangle(cornerRadius: Radius.hero, style: .continuous))
            }
            .buttonStyle(CardButton())
        }
    }

    private func when(_ date: Day) -> String { date - model.today == 1 ? "明天" : date - model.today < 7 ? date.weekdayName : date.short }

    private func wait(_ seconds: TimeInterval) -> some View {
        let minutes = max(1, Int((seconds / 60).rounded(.up)))
        let (value, unit) = minutes < 60 ? ("\(minutes)", "分钟") : minutes < 48 * 60 ? ("\(minutes / 60)", "小时") : ("\(minutes / 1440)", "天")
        return HStack(alignment: .firstTextBaseline, spacing: 3) {
            Text(value).font(.title.weight(.bold)).monospacedDigit()
            Text(unit).font(.subheadline)
        }
        .fixedSize()
    }
}

/// 待交作业和课程的入口，附最近一项截止。
struct Shortcuts: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dynamicTypeSize) private var size
    private var large: Bool { size.isAccessibilitySize }

    var body: some View {
        if model.signedIn {
            VStack(spacing: 0) {
                Adaptive(spacing: 0) {
                    tile("checkmark.square", "畅课作业", "\(model.pending.count) 项待交", section: .homework)
                    Rectangle().fill(Ink.line).frame(width: large ? 0 : 1, height: large ? 10 : 36)
                    tile("book", "课程与课件", "\(model.courses.count) 门课程", section: .courses).padding(.leading, large ? 0 : 14)
                }
                if let next = model.pending.first(where: { $0.endTime != nil }) {
                    Divider().overlay(Ink.line).padding(.top, 12)
                    Button { model.section = .homework; model.tab = .study } label: {
                        HStack(spacing: 8) { Adaptive(spacing: large ? 2 : 8) {
                            Text("截止 \(Fmt.short(next.endTime, now: model.now))").font(.subheadline.weight(.semibold)).monospacedDigit().foregroundStyle(Ink.signalText).fixedSize()
                            Text(next.title).font(.subheadline).foregroundStyle(Ink.text).lineLimit(large ? 2 : 1) }
                            Spacer(minLength: 4)
                            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Ink.muted)
                        }
                        .frame(minHeight: 46)
                    }
                    .buttonStyle(CardButton())
                }
            }
            .padding(.horizontal, 14).padding(.top, 14).padding(.bottom, model.pending.contains { $0.endTime != nil } ? 2 : 14)
            .background(Ink.card, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
        }
    }

    private func tile(_ icon: String, _ title: String, _ value: String, section: AppModel.StudySection) -> some View {
        Button { model.section = section; model.tab = .study } label: {
            HStack(spacing: 10) {
                IconWell(name: icon)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.footnote).foregroundStyle(Ink.muted)
                    Text(value).font(.headline).monospacedDigit().foregroundStyle(Ink.text).lineLimit(1).minimumScaleFactor(0.8)
                }
                Spacer(minLength: 0)
            }
            .frame(minHeight: 44)
        }
        .buttonStyle(CardButton())
    }
}

struct Timeline: View {
    let slots: [Slot]
    /// 只有看今天时才画当前时刻。
    let now: Date?
    let open: (Slot) -> Void

    private enum Row: Identifiable {
        case now(Date), slot(Slot), gap(Slot, Slot)
        var id: String {
            switch self {
            case .now: return "now"
            case .slot(let slot): return slot.id
            case .gap(let a, let b): return a.id + b.id
            }
        }
    }

    private var rows: [Row] {
        var out: [Row] = [], placed = now == nil
        for (index, slot) in slots.enumerated() {
            if !placed, let now, now < slot.startAt { out.append(.now(now)); placed = true }
            if !placed, let now, now < slot.endAt { placed = true }
            out.append(.slot(slot))
            if index + 1 < slots.count, slots[index + 1].startAt.timeIntervalSince(slot.endAt) >= 45 * 60 { out.append(.gap(slot, slots[index + 1])) }
        }
        if !placed, let now { out.append(.now(now)) }
        return out
    }

    var body: some View {
        VStack(spacing: 0) {
            ForEach(rows) { row in
                switch row {
                case .now(let date): line(Clock(date).text, strong: true) {
                    HStack(spacing: 0) { Rectangle().fill(Ink.accent).frame(height: 1.5) }.frame(height: 26)
                }
                case .slot(let slot): slotRow(slot)
                case .gap(let a, let b): line("", dot: false) {
                    Text("空档 \(gap(b.startAt.timeIntervalSince(a.endAt))) · \(a.end.text)–\(b.start.text)").font(.footnote).monospacedDigit()
                        .foregroundStyle(Ink.muted).frame(minHeight: 34)
                }
                }
            }
        }
    }

    private func gap(_ seconds: TimeInterval) -> String {
        let minutes = Int(seconds / 60)
        return [minutes / 60 > 0 ? "\(minutes / 60) 小时" : "", minutes % 60 > 0 ? "\(minutes % 60) 分" : ""].filter { !$0.isEmpty }.joined(separator: " ")
    }

    private func slotRow(_ slot: Slot) -> some View {
        let done = now.map { slot.endAt <= $0 } ?? false, live = now.map { slot.startAt <= $0 && $0 < slot.endAt } ?? false
        return line(slot.start.text, second: slot.end.text, strong: live) {
            Button { open(slot) } label: {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(slot.course.name).font(.headline).foregroundStyle(done ? Ink.muted : Ink.text)
                        Spacer(minLength: 6)
                        if live { Badge(text: "上课中", ink: Ink.accent, fill: Ink.accentSoft) } else if slot.overridden { Badge(text: "已调整") } else if slot.course.isCustom { Badge(text: "自己添加") }
                    }
                    Text([slot.course.room.or("教室待定"), slot.course.sectionText, slot.course.teacher].filter { !$0.isBlank }.joined(separator: " · "))
                        .font(.subheadline).foregroundStyle(Ink.muted).multilineTextAlignment(.leading)
                }
                .card(14).opacity(done ? 0.75 : 1)
            }
            .buttonStyle(CardButton()).padding(.vertical, 4)
        }
        .accessibilityElement(children: .combine)
    }

    private func line(_ time: String, second: String = "", strong: Bool = false, dot: Bool = true, @ViewBuilder _ content: () -> some View) -> some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .trailing, spacing: 1) {
                Text(time).font(.subheadline.weight(.semibold)).foregroundStyle(strong ? Ink.accent : Ink.text)
                if !second.isEmpty { Text(second).font(.footnote).foregroundStyle(Ink.muted) }
            }
            .monospacedDigit().lineLimit(1).minimumScaleFactor(0.7).frame(width: 48, alignment: .trailing).padding(.top, second.isEmpty ? 3 : 15)
            ZStack(alignment: .top) {
                Rectangle().fill(Ink.line).frame(width: 1.5).frame(maxHeight: .infinity)
                if dot {
                    Circle().fill(strong ? Ink.accent : Ink.page).overlay(Circle().stroke(strong ? Ink.accent : Ink.muted, lineWidth: 1.5))
                        .frame(width: 9, height: 9).padding(.top, second.isEmpty ? 8 : 21)
                }
            }
            .frame(width: 9).accessibilityHidden(true)
            content().frame(maxWidth: .infinity, alignment: .leading)
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}
