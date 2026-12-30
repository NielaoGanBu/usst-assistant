import Foundation

struct Course: Codable, Hashable, Identifiable {
    var name: String
    var room = ""
    var teacher = ""
    /// 1 = 周一
    var day: Int
    var startSection: Int
    var endSection: Int
    var weeks: Set<Int>
    var weeksText = ""
    var campus = ""
    var credit = ""
    var assessment = ""
    var classGroup = ""
    var code = ""
    /// 自己添加的课才有编号。
    var customId = ""

    var isCustom: Bool { !customId.isEmpty }
    var id: String { "\(customId)|\(name)|\(day)|\(startSection)|\(endSection)|\(room)|\(weeks.min() ?? 0)|\(weeks.count)" }
    var sectionText: String { startSection == endSection ? "第 \(startSection) 节" : "第 \(startSection)–\(endSection) 节" }
}

struct Period: Codable, Hashable { var start: Clock; var end: Clock }

/// 只改某一周这一节的安排，存在本机，重新同步课表也不会丢。
struct SessionOverride: Codable, Hashable {
    var cancelled = false
    var room = ""
    var day: Int?
    var startSection: Int?
    var endSection: Int?
    var note = ""
    var isEmpty: Bool { !cancelled && room.isBlank && day == nil && startSection == nil && endSection == nil && note.isBlank }
}

struct CourseNote: Codable, Hashable {
    var grading = ""
    var groupCode = ""
    var memo = ""
    var isEmpty: Bool { grading.isBlank && groupCode.isBlank && memo.isBlank }
}

struct Exam: Codable, Hashable, Identifiable {
    var name: String
    var title = ""
    /// 时间还没公布时是 nil。
    var date: Day?
    var start: Clock?
    var end: Clock?
    var room = ""
    var seat = ""
    var campus = ""
    var id: String { "\(name)|\(title)|\(date?.iso ?? "")|\(start?.text ?? "")|\(seat)" }
    var startAt: Date? { if let date, let start { return date.at(start) } else { return nil } }
    var endAt: Date? { if let date, let end { return date.at(end) } else { return startAt } }
}

struct Slot: Hashable, Identifiable {
    /// 已套用临时调课后的课。
    let course: Course
    /// 实际上课的日期。
    let date: Day
    /// 原排课所在周次；补课日跟着被替代的那一天走。
    let week: Int
    let start: Clock
    let end: Clock
    let original: Course
    let overridden: Bool

    var id: String { "\(date.iso)|\(original.id)|\(week)" }
    var startAt: Date { date.at(start) }
    var endAt: Date { date.at(end) }
    var timeText: String { "\(start.text)–\(end.text)" }
}

/// 学校返回的那一份，同步时整体替换。
struct OfficialSchedule: Codable, Equatable {
    var courses: [Course] = []
    var periods: [Int: Period] = [:]
    var termStart: Day?
    var termEnd: Day?
    var extra: [String] = []
    var exams: [Exam] = []
    /// false = 上次同步没读到考试，和“还没排考试”区分开。
    var examsKnown = true
    var student = ""
    var fetchedAt: Date?
}

/// 用户自己在这台手机上加的内容，同步时不动。
struct PersonalSchedule: Codable, Equatable {
    var custom: [Course] = []
    var mustAll: [String: String] = [:]
    var mustOne: [String: String] = [:]
    var overrides: [String: SessionOverride] = [:]
    var notes: [String: CourseNote] = [:]
}

/// 课表推算：周次、放假、调休补课、临时调课、下一节课。
struct Schedule {
    let courses: [Course]
    let official: OfficialSchedule
    let personal: PersonalSchedule
    let calendar: SchoolCalendar
    let maxWeek: Int
    let daysPerWeek: Int
    private let termMonday: Day?

    init(official: OfficialSchedule = .init(), personal: PersonalSchedule = .init(), calendar: SchoolCalendar = .empty) {
        self.official = official
        self.personal = personal
        self.calendar = calendar
        courses = official.courses + personal.custom
        termMonday = official.termStart?.monday
        maxWeek = max(1, courses.compactMap { $0.weeks.max() }.max() ?? 1)
        daysPerWeek = courses.contains { $0.day > 5 } || personal.overrides.values.contains { ($0.day ?? 0) > 5 } ? 7 : 5
    }

    var isEmpty: Bool { courses.isEmpty }
    var knowsTerm: Bool { termMonday != nil }
    var exams: [Exam] { official.exams }

    static func occurrenceKey(_ course: Course, _ week: Int) -> String {
        "\(course.name)|\(week)|\(course.day)|\(course.startSection)"
    }

    static let fallback: [Period] = [
        ("08:00", "08:40"), ("08:45", "09:25"), ("09:45", "10:25"), ("10:30", "11:10"), ("11:15", "11:55"),
        ("13:00", "13:40"), ("13:45", "14:25"), ("14:45", "15:25"), ("15:30", "16:10"), ("16:15", "16:55"),
        ("18:00", "18:40"), ("18:45", "19:25"), ("19:30", "20:10"),
    ].map { Period(start: Clock($0.0)!, end: Clock($0.1)!) }

    func period(_ n: Int) -> Period {
        official.periods[n] ?? Schedule.fallback[min(max(n - 1, 0), Schedule.fallback.count - 1)]
    }

    var sections: [Int] {
        let scheduled = courses.flatMap { Array($0.startSection...$0.endSection) }
        let base = official.periods.isEmpty ? Array(1...Schedule.fallback.count) : Array(official.periods.keys)
        return Array(Set(base + scheduled)).sorted()
    }

    func times(_ course: Course) -> Period { Period(start: period(course.startSection).start, end: period(course.endSection).end) }

    // MARK: 周次

    func week(of date: Day) -> Int? { termMonday.map { Day.floorDiv(date - $0, 7) + 1 } }
    func date(week: Int, day: Int) -> Day? { termMonday.map { $0 + ((week - 1) * 7 + day - 1) } }

    func displayWeek(_ date: Day) -> Int {
        guard let week = week(of: date) else { return 1 }
        let shown = week + (date.weekday > daysPerWeek && slots(on: date).isEmpty ? 1 : 0)
        return min(max(shown, 1), maxWeek)
    }

    // MARK: 临时调课、标记、备注

    func override(_ course: Course, week: Int) -> SessionOverride? { personal.overrides[Schedule.occurrenceKey(course, week)] }
    func note(_ name: String) -> CourseNote? { personal.notes[name].flatMap { $0.isEmpty ? nil : $0 } }

    /// 不得翘课的理由；只标这一节的优先于整门课。没标是 nil，标了没写理由是空字符串。
    func must(_ course: Course, week: Int) -> String? {
        personal.mustOne[Schedule.occurrenceKey(course, week)] ?? personal.mustAll[course.name]
    }

    func must(_ slot: Slot) -> String? { must(slot.original, week: slot.week) }

    private func applied(_ course: Course, _ change: SessionOverride?) -> Course {
        guard let change else { return course }
        var next = course
        if !change.room.isBlank { next.room = change.room }
        next.day = change.day ?? course.day
        next.startSection = change.startSection ?? course.startSection
        next.endSection = max(change.endSection ?? course.endSection, next.startSection)
        return next
    }

    // MARK: 某一天的课

    /// 原本排在这一天的课，已套用临时调课，不看校历。
    func planned(on date: Day) -> [Slot] {
        guard let week = week(of: date), (1...maxWeek).contains(week) else { return [] }
        return courses.compactMap { original -> Slot? in
            guard original.weeks.contains(week) else { return nil }
            let change = override(original, week: week)
            if change?.cancelled == true { return nil }
            let course = applied(original, change)
            guard course.day == date.weekday else { return nil }
            let time = times(course)
            return Slot(course: course, date: date, week: week, start: time.start, end: time.end,
                        original: original, overridden: change != nil)
        }.sorted { ($0.start, $0.course.name) < ($1.start, $1.course.name) }
    }

    /// 某一天实际要上的课：放假为空，调休补课日上被替代那一天的课。
    func slots(on date: Day) -> [Slot] {
        let info = calendar[date]
        if info?.off == true { return [] }
        return planned(on: info?.asDate ?? date).map {
            Slot(course: $0.course, date: date, week: $0.week, start: $0.start, end: $0.end,
                 original: $0.original, overridden: $0.overridden)
        }
    }

    func live(at now: Date) -> Slot? { slots(on: Day(now)).first { $0.startAt <= now && now < $0.endAt } }

    private var candidates: [Day] {
        guard termMonday != nil else { return [] }
        var days = Set(calendar.makeupDates)
        for course in courses {
            for week in course.weeks {
                if let day = date(week: week, day: override(course, week: week)?.day ?? course.day) { days.insert(day) }
            }
        }
        return days.sorted()
    }

    /// 下一节还没开始的课，包括末周之后的调休补课。
    func next(after now: Date) -> Slot? {
        let today = Day(now)
        for day in candidates where day >= today {
            if let slot = slots(on: day).first(where: { $0.startAt > now }) { return slot }
        }
        return nil
    }

    // MARK: 周课表

    struct WeekItem: Identifiable, Hashable {
        let course: Course
        let week: Int
        let column: Int
        let cancelled: Bool
        let makeup: Bool
        let shown: Course
        let overridden: Bool
        var id: String { "\(column)|\(week)|\(course.id)" }
    }

    struct WeekView {
        let items: [WeekItem]
        let columns: Int
        let offDays: [Int: String]
        let makeupDays: [Int: Day]
    }

    func weekView(_ week: Int) -> WeekView {
        var items: [WeekItem] = [], off: [Int: String] = [:], makeup: [Int: Day] = [:]
        for column in 1...7 {
            guard let info = date(week: week, day: column).flatMap({ calendar[$0] }) else { continue }
            if let source = info.asDate {
                makeup[column] = source
                guard let from = self.week(of: source) else { continue }
                for original in courses where original.weeks.contains(from) {
                    let change = override(original, week: from)
                    let course = applied(original, change)
                    guard course.day == source.weekday else { continue }
                    items.append(WeekItem(course: original, week: from, column: column, cancelled: change?.cancelled == true,
                                          makeup: true, shown: course, overridden: change != nil))
                }
            } else if info.off {
                off[column] = info.name.or("放假")
            }
        }
        for original in courses where original.weeks.contains(week) {
            let change = override(original, week: week)
            let course = applied(original, change)
            if makeup[course.day] != nil { continue }
            items.append(WeekItem(course: original, week: week, column: course.day,
                                  cancelled: off[course.day] != nil || change?.cancelled == true,
                                  makeup: false, shown: course, overridden: change != nil))
        }
        let used = (items.map(\.column) + makeup.keys).max() ?? 0
        return WeekView(items: items, columns: max(daysPerWeek, used > 5 ? 7 : 5), offDays: off, makeupDays: makeup)
    }

    // MARK: 考试与进度

    /// 还没结束的考试，没公布时间的排最后。
    func upcomingExams(_ now: Date) -> [Exam] {
        exams.filter { ($0.endAt ?? .distantFuture) > now }
            .sorted { ($0.startAt ?? .distantFuture, $0.name) < ($1.startAt ?? .distantFuture, $1.name) }
    }

    func progress(_ course: Course, today: Day) -> (done: Int, total: Int) {
        guard let current = week(of: today) else { return (0, course.weeks.count) }
        return (course.weeks.filter { $0 < current || ($0 == current && course.day < today.weekday) }.count, course.weeks.count)
    }

    /// 和已有课程撞上的周次，添加课程前提示用。
    func conflicts(_ course: Course) -> [Course] {
        courses.filter {
            $0.customId != course.customId || !course.isCustom
        }.filter {
            $0.day == course.day && !$0.weeks.isDisjoint(with: course.weeks)
                && $0.startSection <= course.endSection && course.startSection <= $0.endSection
        }
    }
}
