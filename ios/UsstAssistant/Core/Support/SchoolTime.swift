import Foundation

/// 学校的日历日。和手机时区无关，全部按北京时间算。
struct Day: Hashable, Comparable, Codable {
    /// 距 1970-01-01 的天数。
    let number: Int

    init(number: Int) { self.number = number }

    init(_ year: Int, _ month: Int, _ day: Int) {
        let y = month <= 2 ? year - 1 : year
        let era = Day.floorDiv(y, 400)
        let yoe = y - era * 400
        let doy = (153 * (month + (month > 2 ? -3 : 9)) + 2) / 5 + day - 1
        number = era * 146_097 + yoe * 365 + yoe / 4 - yoe / 100 + doy - 719_468
    }

    init?(_ text: String) {
        guard let g = text.groups(#"\A(\d{4})-(\d{2})-(\d{2})\z"#),
              let y = Int(g[1]), let m = Int(g[2]), let d = Int(g[3]) else { return nil }
        self.init(y, m, d)
        guard text == iso else { return nil }
    }

    init(_ date: Date) {
        number = Day.floorDiv(Int(date.timeIntervalSince1970.rounded(.down)) + Day.offset, 86_400)
    }

    static let offset = 8 * 3600
    static func floorDiv(_ a: Int, _ b: Int) -> Int { a >= 0 ? a / b : -((-a + b - 1) / b) }

    private var civil: (year: Int, month: Int, day: Int) {
        let z = number + 719_468
        let era = Day.floorDiv(z, 146_097)
        let doe = z - era * 146_097
        let yoe = (doe - doe / 1460 + doe / 36_524 - doe / 146_096) / 365
        let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
        let mp = (5 * doy + 2) / 153
        let month = mp < 10 ? mp + 3 : mp - 9
        return (yoe + era * 400 + (month <= 2 ? 1 : 0), month, doy - (153 * mp + 2) / 5 + 1)
    }

    var year: Int { civil.year }
    var month: Int { civil.month }
    var day: Int { civil.day }
    /// 1 = 周一，7 = 周日。
    var weekday: Int { ((number + 3) % 7 + 7) % 7 + 1 }
    var monday: Day { self + (1 - weekday) }
    var iso: String { let c = civil; return String(format: "%04d-%02d-%02d", c.year, c.month, c.day) }
    var short: String { let c = civil; return "\(c.month)月\(c.day)日" }
    var weekdayName: String { Day.names[weekday] }
    static let names = ["", "周一", "周二", "周三", "周四", "周五", "周六", "周日"]

    static func + (day: Day, days: Int) -> Day { Day(number: day.number + days) }
    static func - (a: Day, b: Day) -> Int { a.number - b.number }
    static func < (a: Day, b: Day) -> Bool { a.number < b.number }

    func at(_ clock: Clock) -> Date {
        Date(timeIntervalSince1970: TimeInterval(number * 86_400 - Day.offset + clock.minutes * 60))
    }

    init(from decoder: Decoder) throws {
        let text = try decoder.singleValueContainer().decode(String.self)
        guard let day = Day(text) else { throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "日期格式")) }
        self = day
    }

    func encode(to encoder: Encoder) throws {
        var box = encoder.singleValueContainer()
        try box.encode(iso)
    }
}

/// 一天里的钟点，精确到分钟。
struct Clock: Hashable, Comparable, Codable {
    let minutes: Int
    init(minutes: Int) { self.minutes = minutes }
    init(_ hour: Int, _ minute: Int) { minutes = hour * 60 + minute }

    /// 教务给的时间可能是 "8:00"。
    init?(_ text: String) {
        guard let g = text.trimmed.groups(#"\A(\d{1,2}):(\d{2})(?::\d{2})?\z"#),
              let h = Int(g[1]), let m = Int(g[2]), h < 24, m < 60 else { return nil }
        self.init(h, m)
    }

    init(_ date: Date) {
        let seconds = Int(date.timeIntervalSince1970.rounded(.down)) + Day.offset
        minutes = (seconds - Day.floorDiv(seconds, 86_400) * 86_400) / 60
    }

    var text: String { String(format: "%02d:%02d", minutes / 60, minutes % 60) }
    static func < (a: Clock, b: Clock) -> Bool { a.minutes < b.minutes }
}
