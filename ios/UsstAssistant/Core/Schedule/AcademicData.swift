import Foundation

struct ServiceError: LocalizedError, Equatable {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

struct Term: Hashable, Codable {
    let year: String
    /// 正方的学期码：3 = 第一学期，12 = 第二学期，16 = 第三学期。
    let code: String
    var fields: [String: String] { ["xnm": year, "xqm": code] }
    static let numbers = ["3": "1", "12": "2", "16": "3"]

    static func current(_ day: Day) -> Term {
        switch day.month {
        case 8...12: return Term(year: "\(day.year)", code: "3")
        case 1: return Term(year: "\(day.year - 1)", code: "3")
        default: return Term(year: "\(day.year - 1)", code: "12")
        }
    }
}

struct FreeRoom: Hashable, Identifiable {
    let name: String, building: String, campus: String, seats: Int, type: String
    var id: String { name }
}

struct Grade: Codable, Hashable, Identifiable {
    var courseId: String
    var name: String
    var termKey: String
    var termLabel: String
    var credit: Double
    var scoreText: String
    var score: Double?
    var gpa: Double?
    var nature: String
    var examType: String
    var passed: Bool
    var id: String { "\(termKey)|\(courseId)|\(name)" }

    /// 上理工〔2016〕156 号第十七条，满绩 4.5。教务给了绩点时一律用教务的。
    static func usstPoint(_ score: Double) -> Double {
        switch score {
        case 95...: return 4.5
        case 90...: return 4.0
        case 85...: return 3.5
        case 80...: return 3.0
        case 75...: return 2.5
        case 70...: return 2.0
        case let s where s > 60: return 1.5
        case 60: return 1.0
        default: return 0
        }
    }

    struct Summary: Equatable { var credits: Double; var passed: Double; var gpa: Double; var count: Int }

    static func summarize(_ items: [Grade]) -> Summary {
        var credits = 0.0, passed = 0.0, weight = 0.0, points = 0.0
        for item in items {
            credits += item.credit
            if item.passed { passed += item.credit }
            if let gpa = item.gpa, item.credit > 0 { weight += item.credit; points += gpa * item.credit }
        }
        return Summary(credits: (credits * 100).rounded() / 100, passed: (passed * 100).rounded() / 100,
                       gpa: weight > 0 ? (points / weight * 1000).rounded() / 1000 : 0, count: items.count)
    }
}

/// 把上理正方教务的返回转成 App 的数据。只取列出的字段，原始响应不保存。
enum AcademicData {
    static func verified(_ ids: [String]) throws -> String? {
        let known = Set(ids.filter { !$0.isBlank })
        if known.count > 1 { throw ServiceError("教务返回了不同学号，已停止同步") }
        return known.first.flatMap { $0.matches("[A-Za-z0-9_-]{1,40}") ? $0 : nil }
    }

    private static func student(_ row: JSON) -> String { row.text("XH", "xh", "xh_id", "XH_ID") }

    static func account(_ raw: JSON) throws -> String? {
        var ids = [student(raw)]
        for key in ["xsxx", "xsxxList", "studentInfo"] {
            ids.append(student(raw[key]))
            ids += raw[key].rows.map(student)
        }
        return try verified(ids + raw["kbList"].rows.map(student))
    }

    static func account(rows: [JSON]) throws -> String? { try verified(rows.map(student)) }

    static func span(_ text: String, max: Int) -> ClosedRange<Int>? {
        guard let g = text.groups(#"(\d+)\s*(?:[-–—~至]\s*(\d+))?"#), let start = Int(g[1]) else { return nil }
        guard let end = Int(g[2].isEmpty ? g[1] : g[2]), start >= 1, start <= end, end <= max else { return nil }
        return start...end
    }

    static func weeks(_ text: String) -> Set<Int> {
        var result = Set<Int>()
        for part in text.split(whereSeparator: { ",，、".contains($0) }) {
            guard let range = span(String(part), max: 64) else { continue }
            for n in range where (!part.contains("单") || n % 2 == 1) && (!part.contains("双") || n % 2 == 0) { result.insert(n) }
        }
        return result
    }

    static func campus(_ raw: JSON) -> String {
        let ids = raw["kbList"].rows.map { $0.text("xqh_id") }.filter { $0.matches("[A-Za-z0-9_-]{1,12}") }
        let counts = Dictionary(ids.map { ($0, 1) }, uniquingKeysWith: +)
        return counts.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key ?? "1"
    }

    static func calendar(_ html: String, term: Term) -> (start: Day, end: Day)? {
        guard let g = html.groups(#"(\d{4})-\d{4}学年(\d)学期[(（](\d{4}-\d{2}-\d{2})至(\d{4}-\d{2}-\d{2})[)）]"#),
              g[1] == term.year, g[2] == Term.numbers[term.code],
              let start = Day(g[3]), let end = Day(g[4]), end > start else { return nil }
        return (start, end)
    }

    static func periods(_ rows: [JSON]) -> [Int: Period] {
        var result: [Int: Period] = [:]
        for row in rows {
            guard let n = row["jcmc"].int, (1...48).contains(n),
                  let start = Clock(row.text("qssj")), let end = Clock(row.text("jssj")), end > start else { continue }
            result[n] = Period(start: start, end: end)
        }
        return result
    }

    static func exams(_ rows: [JSON]) throws -> [Exam] {
        let list = rows.compactMap { row -> Exam? in
            let name = row.text("kcmc")
            if name.isEmpty { return nil }
            let g = row.text("kssj").groups(#"(\d{4}-\d{2}-\d{2})\s*[(（]?\s*(\d{1,2}:\d{2})\s*[-~至]\s*(\d{1,2}:\d{2})"#)
            func shown(_ key: String) -> String {
                let text = row.text(key)
                return text.contains("未放开") || text.contains("不可查") ? "" : text
            }
            return Exam(name: name, title: row.text("ksmc"), date: g.flatMap { Day($0[1]) }, start: g.flatMap { Clock($0[2]) },
                        end: g.flatMap { Clock($0[3]) }, room: shown("cdmc"), seat: shown("zwh"),
                        campus: shown("cdxqmc").or(shown("xqmc")))
        }
        if !rows.isEmpty, list.isEmpty { throw ServiceError("考试信息格式异常") }
        return list.sorted { ($0.startAt ?? .distantFuture, $0.name) < ($1.startAt ?? .distantFuture, $1.name) }
    }

    static func courses(_ raw: JSON) throws -> [Course] {
        guard raw["kbList"].array != nil else { throw ServiceError("教务没有返回课表，已保留原数据") }
        let rows = raw["kbList"].rows
        let list = rows.compactMap { row -> Course? in
            guard let day = row["xqj"].int, (1...7).contains(day), let sections = span(row.text("jcs", "jc"), max: 48),
                  !row.text("kcmc").isEmpty else { return nil }
            let weeksText = row.text("zcd")
            return Course(name: row.text("kcmc"), room: row.text("cdmc"), teacher: row.text("xm", "jsxm"), day: day,
                          startSection: sections.lowerBound, endSection: sections.upperBound, weeks: weeks(weeksText),
                          weeksText: weeksText, campus: row.text("xqmc"), credit: row.text("xf"), assessment: row.text("khfsmc"),
                          classGroup: row.text("jxbmc"), code: row.text("kch_id", "kch"))
        }
        if !rows.isEmpty, list.isEmpty { throw ServiceError("课程格式异常，已保留原课表") }
        return list.sorted { ($0.day, $0.startSection, $0.name) < ($1.day, $1.startSection, $1.name) }
    }

    static func extra(_ raw: JSON) -> [String] {
        raw["sjkList"].rows.map { $0.text("sjkcgs", "qtkcgs", "kcmc") }.filter { !$0.isBlank }
    }

    private static let passing: Set = ["优秀", "良好", "中等", "及格", "合格", "通过", "优", "良", "中"]
    private static let failing: Set = ["不及格", "不合格", "缺考"]

    static func grades(_ rows: [JSON]) throws -> [Grade] {
        let list = rows.compactMap { row -> Grade? in
            let name = row.text("kcmc")
            if name.isEmpty { return nil }
            let year = Int(row.text("xnm"))
            let code = row.text("xqm")
            let number = row.text("xqmmc").or(Term.numbers[code] ?? code)
            let text = row.text("cj")
            let score = JSON(text).double
            let gpa = JSON(row.text("jd")).double ?? score.map(Grade.usstPoint) ?? (failing.contains(text) ? 0 : nil)
            return Grade(courseId: row.text("kch_id", "kch").or(name), name: name,
                         termKey: year.map { number.isBlank ? "other" : "\($0)-\(number)" } ?? "other",
                         termLabel: year.map { "\($0)-\($0 + 1) 第\(number.or("?"))学期" } ?? "其他学期",
                         credit: JSON(row.text("xf")).double ?? 0, scoreText: text, score: score, gpa: gpa,
                         nature: row.text("kcxzmc", "kclbmc"), examType: row.text("ksxz"),
                         passed: score.map { $0 >= 60 } ?? passing.contains(text))
        }
        if !rows.isEmpty, list.isEmpty { throw ServiceError("成绩格式异常，已保留上次记录") }
        return list.sorted {
            if $0.termKey != $1.termKey { return $0.termKey > $1.termKey }
            return $0.credit != $1.credit ? $0.credit > $1.credit : $0.name < $1.name
        }
    }

    private static let buildings = ["一教", "二教", "三教", "四教", "五教", "综合楼", "公共实验楼"]

    static func rooms(_ rows: [JSON]) -> [FreeRoom] {
        rows.compactMap { row -> FreeRoom? in
            let name = row.text("cdmc")
            if name.isEmpty { return nil }
            let building = row.text("lhmc", "lh").or(name.groups(#"^[^\dA-Za-z]+(?:[A-Za-z]区)?"#)?.first ?? "其他")
            return FreeRoom(name: name, building: building, campus: row.text("xqmc"), seats: row["zws"].int ?? 0, type: row.text("cdlbmc"))
        }.distinct(by: \.name).sorted {
            func rank(_ room: FreeRoom) -> Int { buildings.firstIndex { room.building.hasPrefix($0) } ?? 99 }
            return (rank($0), $0.building, $0.name) < (rank($1), $1.building, $1.name)
        }
    }
}
