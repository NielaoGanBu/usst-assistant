import Foundation

/// 放假和调休。学校那份随 App 带一份、联网更新；自己加的只存在本机，同一天以自己的为准。
///
/// 格式：`{"days": {"2026-10-01": {"off": true, "name": "国庆节"}, "2026-10-10": {"as": "2026-10-07"}}}`。
/// 本机那份还可以写 `{"normal": true}`，表示这天不按学校的安排。
struct SchoolCalendar: Equatable {
    struct Info: Equatable {
        var off: Bool
        var asDate: Day?
        var name: String
        var mine = false
    }

    private let days: [Day: Info]
    static let empty = SchoolCalendar(days: [:])
    init(days: [Day: Info]) { self.days = days }

    subscript(day: Day) -> Info? { days[day] }
    var makeupDates: [Day] { days.filter { $0.value.asDate != nil && !$0.value.off }.map(\.key) }
    var entries: [(day: Day, info: Info)] { days.map { ($0.key, $0.value) }.sorted { $0.0 < $1.0 } }

    /// 值为 nil 表示这天照常上课。
    static func parse(_ data: Data?, mine: Bool) -> [Day: Info?] {
        guard let data, let days = (try? JSON(data: data))?["days"].object else { return [:] }
        var result: [Day: Info?] = [:]
        for (key, value) in days {
            guard let day = Day(key) else { continue }
            let row = JSON(value)
            if mine, row["normal"].bool == true { result[day] = .some(nil); continue }
            let source = Day(row.text("as")).flatMap { $0 == day ? nil : $0 }
            let off = row["off"].bool ?? false
            guard off || source != nil else { continue }
            result[day] = Info(off: off && source == nil, asDate: source, name: row.text("name"), mine: mine)
        }
        return result
    }

    static func merge(school: Data?, mine: Data?) -> SchoolCalendar {
        var merged: [Day: Info] = [:]
        for (day, info) in parse(school, mine: false) { if let info { merged[day] = info } }
        for (day, info) in parse(mine, mine: true) { merged[day] = info }
        // 补课的来源日自己也是补课日时会越绕越远，当作停课。
        for (day, info) in merged {
            if let source = info.asDate, merged[source]?.asDate != nil {
                merged[day] = Info(off: true, asDate: nil, name: info.name, mine: info.mine)
            }
        }
        return SchoolCalendar(days: merged)
    }
}
