import SwiftUI

struct WeekView: View {
    @EnvironmentObject private var model: AppModel
    @State private var picked: Int?
    @State private var weekend = false
    @State private var opened: Schedule.WeekItem?
    @State private var adding = false
    @ScaledMetric(relativeTo: .caption) private var row: CGFloat = 54

    private var schedule: Schedule { model.schedule }
    private var week: Int { picked ?? schedule.displayWeek(model.today) }
    private let gutter: CGFloat = 26

    var body: some View {
        Page {
            if schedule.isEmpty {
                EmptyNote(icon: "calendar.badge.plus", title: "还没有课表", detail: "同步后这里会按周显示课程、调休和临时调课。", action: "同步课表", busy: model.busy.contains(.schedule)) { Task { await model.syncSchedule() } }.card(0)
            } else { grid }
        }
        .refreshable { await model.syncSchedule() }
        .modifier(RootHeader { HeaderText(title: "课表", detail: status) })
        .sheet(item: $opened) { CourseSheet(course: $0.course, week: $0.week) }
        .sheet(isPresented: $adding) { NavigationStack { CourseEditor(course: nil) } }
    }

    private var status: String {
        if model.busy.contains(.schedule) { return "正在同步…" }
        guard let at = schedule.official.fetchedAt else { return schedule.isEmpty ? "尚未同步" : "仅本机课程" }
        return "\(Fmt.short(at, now: model.now)) 同步"
    }

    @ViewBuilder private var grid: some View {
        let view = schedule.weekView(week), columns = weekend ? 7 : view.columns
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text("第 \(week) 周").font(.title2.weight(.bold)).foregroundStyle(Ink.text).monospacedDigit()
                Text(caption(view)).font(.footnote).foregroundStyle(Ink.muted).monospacedDigit()
            }
            Spacer()
            round("chevron.left", "上一周") { picked = max(1, week - 1) }.disabled(week <= 1)
            round("chevron.right", "下一周") { picked = min(schedule.maxWeek, week + 1) }.disabled(week >= schedule.maxWeek)
            Button { adding = true } label: {
                Image(systemName: "plus").font(.headline).foregroundStyle(.white).frame(width: 44, height: 44).background(Ink.navy, in: Circle())
            }
            .accessibilityLabel("添加课程")
        }
        HStack {
            if picked != nil, week != schedule.displayWeek(model.today) { Button("回到本周") { picked = nil }.font(.subheadline.weight(.semibold)) }
            Spacer()
            if view.columns < 7 { Button(weekend ? "收起周末" : "展开周末") { withAnimation(.snappy) { weekend.toggle() } }.font(.subheadline.weight(.semibold)) }
        }
        .foregroundStyle(Ink.accent).frame(minHeight: 28)
        header(view, columns)
        ForEach(parts, id: \.name) { part in block(part, view, columns) }
        ForEach(schedule.official.extra, id: \.self) { text in
            Label(text, systemImage: "calendar.badge.clock").font(.subheadline).foregroundStyle(Ink.muted).card(12)
        }
        .gesture(swipe)
    }

    private var swipe: some Gesture {
        DragGesture(minimumDistance: 40).onEnded { move in
            guard abs(move.translation.width) > 2 * abs(move.translation.height) else { return }
            picked = min(max(week + (move.translation.width < 0 ? 1 : -1), 1), schedule.maxWeek)
        }
    }

    private func caption(_ view: Schedule.WeekView) -> String {
        let count = "\(view.items.filter { !$0.cancelled }.count) 节课"
        guard let from = schedule.date(week: week, day: 1), let to = schedule.date(week: week, day: 7) else { return count }
        return "\(from.month)/\(from.day)–\(to.month)/\(to.day) · \(count)"
    }

    private func round(_ icon: String, _ label: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) { Image(systemName: icon).font(.subheadline.weight(.semibold)).foregroundStyle(Ink.text).frame(width: 44, height: 44).background(Ink.card, in: Circle()) }
            .accessibilityLabel(label)
    }

    private func header(_ view: Schedule.WeekView, _ columns: Int) -> some View {
        HStack(spacing: 0) {
            Color.clear.frame(width: gutter, height: 1)
            ForEach(1...columns, id: \.self) { column in
                let date = schedule.date(week: week, day: column), today = date == model.today
                VStack(spacing: 3) {
                    Text(String(Day.names[column].last!)).font(.footnote).foregroundStyle(today ? Ink.accent : Ink.muted)
                    if let date {
                        Text("\(date.day)").font(.subheadline.weight(.semibold)).monospacedDigit().foregroundStyle(today ? .white : Ink.text)
                            .frame(width: 30, height: 30).background { if today { Circle().fill(Ink.navy) } }
                    }
                    if let off = view.offDays[column] { tag(off) } else if let source = view.makeupDays[column] { tag("补\(source.weekdayName)") }
                }
                .frame(maxWidth: .infinity)
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    private func tag(_ text: String) -> some View { Text(text).font(.caption2.weight(.semibold)).foregroundStyle(Ink.signalText).lineLimit(1).minimumScaleFactor(0.6) }

    private struct Part { let name: String; let sections: [Int] }

    private var parts: [Part] {
        let used = Set(schedule.courses.flatMap { [$0.startSection, $0.endSection] }), last = used.max() ?? 0
        let all = schedule.sections
        func pick(_ name: String, _ test: (Clock) -> Bool) -> Part { Part(name: name, sections: all.filter { test(schedule.period($0).start) }) }
        return [pick("上午") { $0 < Clock(12, 0) }, pick("下午") { $0 >= Clock(12, 0) && $0 < Clock(17, 30) }, pick("晚上") { $0 >= Clock(17, 30) }]
            .filter { part in part.sections.first.map { part.name != "晚上" || $0 <= last } ?? false }
    }

    private func block(_ part: Part, _ view: Schedule.WeekView, _ columns: Int) -> some View {
        let first = part.sections.first!, last = part.sections.last!
        let items = view.items.filter { $0.column <= columns && $0.shown.startSection <= last && $0.shown.endSection >= first }
        return VStack(alignment: .leading, spacing: 0) {
            Text("\(part.name)  \(schedule.period(first).start.text) 起").font(.footnote.weight(.medium)).foregroundStyle(Ink.muted).monospacedDigit().padding(.horizontal, 12).padding(.vertical, 8)
            Divider().overlay(Ink.line)
            GeometryReader { area in
                let width = (area.size.width - gutter) / CGFloat(columns)
                ForEach(part.sections, id: \.self) { section in
                    Text("\(section)").font(.footnote.weight(.semibold)).monospacedDigit().foregroundStyle(Ink.muted)
                        .frame(width: gutter, height: row).offset(y: CGFloat(section - first) * row)
                }
                if let column = (1...columns).first(where: { schedule.date(week: week, day: $0) == model.today }) {
                    Rectangle().fill(Ink.well.opacity(0.7)).frame(width: width).offset(x: gutter + CGFloat(column - 1) * width)
                }
                ForEach(items) { item in
                    let from = max(item.shown.startSection, first), to = min(item.shown.endSection, last), lane = lane(item, items)
                    let share = width / CGFloat(lane.of)
                    cell(item).frame(width: share - 4, height: CGFloat(to - from + 1) * row - 4)
                        .offset(x: gutter + CGFloat(item.column - 1) * width + CGFloat(lane.index) * share + 2, y: CGFloat(from - first) * row + 2)
                }
            }
            .frame(height: CGFloat(part.sections.count) * row)
        }
        .background(Ink.card, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
    }

    /// 同一时段撞课时并排显示，不互相盖住。
    private func lane(_ item: Schedule.WeekItem, _ items: [Schedule.WeekItem]) -> (index: Int, of: Int) {
        let same = items.filter { $0.column == item.column && $0.shown.startSection <= item.shown.endSection && item.shown.startSection <= $0.shown.endSection }
        return (same.firstIndex(of: item) ?? 0, max(1, same.count))
    }

    private func cell(_ item: Schedule.WeekItem) -> some View {
        let tone = model.tone(item.course.name), off = item.cancelled
        return Button { opened = item } label: {
            VStack(alignment: .leading, spacing: 3) {
                Text(item.shown.name).font(.caption.weight(.semibold)).strikethrough(off).lineLimit(4).minimumScaleFactor(0.85)
                Text(off ? "停课" : item.shown.room.replacing(regex: "^第(.)教学楼 ?", with: "$1教 ")).font(.caption2).lineLimit(2).minimumScaleFactor(0.85)
                Spacer(minLength: 0)
                if schedule.must(item.course, week: item.week) != nil, !off { Image(systemName: "exclamationmark.circle.fill").font(.caption2).foregroundStyle(Ink.signalText) }
            }
            .foregroundStyle(off ? Ink.muted : tone.ink).multilineTextAlignment(.leading).padding(6)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(off ? Ink.well : tone.fill, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(CardButton()).dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .accessibilityLabel("\(Day.names[item.column]) \(item.shown.sectionText) \(item.shown.name) \(item.shown.room)\(off ? " 停课" : "")")
    }
}
