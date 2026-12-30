import Foundation

struct StudentProfile: Codable, Equatable { var id: Int64; var name: String }
struct Semester: Codable, Equatable, Identifiable { var id: Int64; var name: String; var isActive: Bool }

struct LearnCourse: Codable, Equatable, Hashable, Identifiable {
    var id: Int64
    var name: String
    var code = ""
    var department = ""
    var teachers: [String] = []
    var semester: Int64?
}

struct Todo: Codable, Equatable, Hashable, Identifiable {
    var id: Int64
    var title: String
    var type = "homework"
    var courseId: Int64 = 0
    var courseName = ""
    var endTime: Date?
    var isLocked = false
}

struct CourseModule: Equatable, Identifiable { var id: Int64; var name: String; var sort: Int }

struct Upload: Codable, Equatable, Hashable, Identifiable {
    var id: Int64
    var referenceId: Int64?
    var name = "附件"
    var size: Int64 = 0
    var allowDownload = true

    init(id: Int64, referenceId: Int64? = nil, name: String, size: Int64 = 0) {
        self.id = id; self.referenceId = referenceId; self.name = name; self.size = size
    }

    init(_ json: JSON) {
        id = json["id"].int64 ?? 0
        referenceId = json["reference_id"].int64.flatMap { $0 > 0 ? $0 : nil }
        name = json.text("name").or("附件")
        size = json["size"].int64 ?? 0
        allowDownload = json["allow_download"].bool ?? true
    }

    static func list(_ json: JSON) -> [Upload] { json.rows.filter { $0["deleted"].bool != true }.map(Upload.init) }
    var fileExtension: String { (name as NSString).pathExtension.lowercased() }
}

struct Activity: Equatable, Hashable, Identifiable {
    var id: Int64
    var courseId: Int64
    var courseName: String
    var moduleId: Int64?
    var type: String
    var title: String
    var description: String
    var deadline: Date?
    var isClosed = false, isLocked = false, submitByGroup = false
    var mode = "normal"
    var unlimitedSubmits = true, resubmitOpen = true
    var submitTimes = 0, userSubmitCount = 0
    var uploads: [Upload] = []

    init(_ json: JSON, course: Int64, courseName: String) {
        let data = json["data"]
        id = json["id"].int64 ?? 0
        courseId = course > 0 ? course : json["course_id"].int64 ?? 0
        self.courseName = courseName
        moduleId = json["module_id"].int64
        type = json.text("type")
        title = json.text("title").or("学习活动")
        description = data["description"].string ?? json["description"].string ?? ""
        deadline = Fmt.date(json["end_time"].string ?? json["deadline"].string)
        isClosed = json["is_closed"].bool ?? false
        isLocked = json["is_locked"].bool ?? false
        submitByGroup = json["submit_by_group"].bool ?? false
        mode = data.text("mode").or("normal")
        unlimitedSubmits = json["non_submit_times"].bool ?? true
        submitTimes = json["submit_times"].int ?? 0
        userSubmitCount = json["user_submit_count"].int ?? 0
        resubmitOpen = json["is_resubmit_open"].bool ?? true
        uploads = Upload.list(json["uploads"])
    }

    var typeName: String {
        ["homework": "作业", "material": "课件", "exam": "测验", "forum": "讨论", "online_video": "视频",
         "questionnaire": "问卷", "page": "页面", "web_link": "链接"][type] ?? "活动"
    }

    var canSubmitInApp: Bool {
        !submitByGroup && mode == "normal" && !isClosed && !isLocked
            && (userSubmitCount == 0 || (resubmitOpen && (unlimitedSubmits || userSubmitCount < submitTimes)))
    }
}

struct Submission: Equatable, Identifiable {
    var id: Int64
    var isDraft: Bool
    var comment: String
    var uploads: [Upload]
    var submittedAt: Date?
    var score: String?
    var teacherComment: String?
    var canRetract: Bool

    init(_ json: JSON) {
        id = json["id"].int64 ?? 0
        isDraft = json["is_draft"].bool ?? false
        comment = json["comment"].string ?? ""
        uploads = Upload.list(json["uploads"])
        submittedAt = Fmt.date(json["submitted_at"].string ?? json["updated_at"].string)
        let mark = json.text("final_score", "score")
        score = mark.isEmpty ? nil : mark
        let note = json.text("instructor_comment")
        teacherComment = note.isEmpty ? nil : note
        canRetract = json["can_retract"].bool ?? false
    }
}

struct Homework: Equatable { var activity: Activity; var submissions: [Submission] }

struct Bulletin: Equatable, Identifiable {
    var id: Int64; var title: String; var content: String; var publishedAt: Date?; var author: String; var uploads: [Upload]
}

struct CourseExam: Equatable, Identifiable {
    var id: Int64; var title: String; var inClass: Bool; var start: Date?; var end: Date?
    var isClosed: Bool; var isStarted: Bool; var minutes: Int; var score: String?; var submitted: Bool
}

struct CourseHub: Equatable {
    var completeness = 0, total = 0, completed = 0
    var modules: [CourseModule] = []
    var activities: [Activity] = []
    var exams: [CourseExam] = []
    var bulletins: [Bulletin] = []
    var rollcalls: [Rollcall] = []
}

// MARK: 文字与时间

enum Fmt {
    static func date(_ text: String?) -> Date? {
        guard let text = text?.trimmed, !text.isEmpty else { return nil }
        let format = ISO8601DateFormatter()
        if let date = format.date(from: text) { return date }
        format.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return format.date(from: text)
    }

    static func short(_ date: Date?, now: Date = Date()) -> String {
        guard let date else { return "" }
        let day = Day(date), today = Day(now), time = Clock(date).text
        switch day - today {
        case 0: return "今天 \(time)"
        case 1: return "明天 \(time)"
        case -1: return "昨天 \(time)"
        default: return day.year == today.year ? "\(day.short) \(time)" : "\(day.iso) \(time)"
        }
    }

    struct Remaining: Equatable { var text: String; var urgent: Bool; var overdue: Bool }

    static func remaining(_ date: Date?, now: Date = Date()) -> Remaining? {
        guard let date else { return nil }
        let seconds = date.timeIntervalSince(now), overdue = seconds < 0
        let minutes = Int(abs(seconds) / 60), hours = minutes / 60, days = hours / 24
        let text: String
        if overdue { text = days >= 1 ? "已逾期 \(days)天" : hours >= 1 ? "已逾期 \(hours)小时" : "已逾期 \(max(1, minutes))分钟" }
        else if days >= 2 { text = "剩余 \(days)天" }
        else if hours >= 24 { text = "剩余 \(days)天\(hours % 24)小时" }
        else if hours >= 1 { text = "剩余 \(hours)小时\(minutes % 60)分" }
        else { text = "剩余 \(max(1, minutes))分钟" }
        return Remaining(text: text, urgent: !overdue && seconds <= 86_400, overdue: overdue)
    }

    static func size(_ bytes: Int64) -> String {
        let value = Double(bytes)
        if bytes <= 0 { return "未知大小" }
        if bytes < 1024 { return "\(bytes) B" }
        if bytes < 1024 * 1024 { return String(format: "%.1f KB", value / 1024) }
        if bytes < 1024 * 1024 * 1024 { return String(format: "%.1f MB", value / 1_048_576) }
        return String(format: "%.2f GB", value / 1_073_741_824)
    }

    static func money(_ fen: Int) -> String { "\(fen < 0 ? "-" : "")\(abs(fen) / 100).\(String(abs(fen) % 100).padLeft(2))" }

    /// 去掉课程名后面的教学班编号。
    static func courseName(_ raw: String) -> String {
        raw.replacing(regex: #"\s*\(\d{4}-\d{4}-\d\)-[\w-]+$"#, with: "").trimmed.or(raw)
    }

    static func plain(_ html: String) -> String {
        guard html.contains("<") || html.contains("&") else { return html.trimmed }
        var text = html.replacing(regex: "(?is)<!--.*?-->|<(script|style)\\b[^>]*>.*?</\\1\\s*>", with: "")
            .replacing(regex: "[\\r\\n\\t]+", with: " ")
            .replacing(regex: "(?i)<br\\s*/?>", with: "\n")
            .replacing(regex: "(?i)</(p|div|li|h[1-6]|tr|blockquote)\\s*>", with: "\n")
            .replacing(regex: "(?i)<li\\b[^>]*>", with: "• ")
            .replacing(regex: "<[^>]*>", with: "")
        for (name, value) in ["&nbsp;": " ", "&lt;": "<", "&gt;": ">", "&quot;": "\"", "&#39;": "'", "&apos;": "'", "&ldquo;": "“",
                              "&rdquo;": "”", "&hellip;": "…", "&mdash;": "—", "&middot;": "·"] {
            text = text.replacingOccurrences(of: name, with: value)
        }
        for entity in text.allGroups("&#(x?)([0-9a-fA-F]{1,6});").distinct(by: { $0[0] }) {
            if let code = UInt32(entity[2], radix: entity[1].isEmpty ? 10 : 16), let scalar = Unicode.Scalar(code) {
                text = text.replacingOccurrences(of: entity[0], with: String(Character(scalar)))
            }
        }
        return text.replacingOccurrences(of: "&amp;", with: "&").replacingOccurrences(of: "\u{00A0}", with: " ")
            .replacing(regex: " *\n *", with: "\n").replacing(regex: "\n{3,}", with: "\n\n").trimmed
    }

    /// 正文里的图片地址，按出现顺序。
    static func images(_ html: String, base: String) -> [String] {
        html.allGroups(#"(?is)<img\b[^>]*?\bsrc\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>]+))"#).compactMap { match in
            let source = match[1].or(match[2]).or(match[3]).replacingOccurrences(of: "&amp;", with: "&").trimmed
            if source.isEmpty { return nil }
            let lower = source.lowercased()
            if ["http://", "https://", "data:image"].contains(where: lower.hasPrefix) { return source }
            if source.hasPrefix("//") { return "https:" + source }
            return base + (source.hasPrefix("/") ? "" : "/") + source
        }
    }

    static func paragraphs(_ text: String) -> String {
        guard !text.isBlank else { return "" }
        return text.trimmed.components(separatedBy: .newlines).map { line in
            let safe = line.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
            return "<p>\(safe.isBlank ? "<br>" : safe)</p>"
        }.joined()
    }
}

/// 从畅课首页读出当前账号。编号必须唯一，和本机记住的不一致就要求重新登录。
enum SchoolProfile {
    private static let placeholders: Set = ["同学", "学生", "姓名", "学号", "用户", "用户名", "未设置", "未登录", "未知", "游客",
                                            "null", "undefined", "student", "user", "guest", "unknown"]

    static func cleanName(_ value: String?) -> String? {
        guard let value, value.count <= 128 else { return nil }
        var name = value.replacingOccurrences(of: "&nbsp;", with: " ").replacingOccurrences(of: "&#39;", with: "'").trimmed
            .replacing(regex: #"\s+"#, with: " ")
            .replacing(regex: #"^(?:[A-Za-z]?\d{5,}[\s_-]+)|(?:\s*[(（][A-Za-z]?\d{5,}[)）])$"#, with: "")
        if name.hasSuffix("同学") { name.removeLast(2) }
        name = name.trimmed
        guard (2...48).contains(name.count), !placeholders.contains(name.lowercased()),
              name.matches(#"[\p{L}\p{M}]+(?:[ ·•.'’-][\p{L}\p{M}]+)*"#) else { return nil }
        return name
    }

    static func parse(_ html: String, expected: Int64?) throws -> StudentProfile {
        var ids = Set<Int64>(), explicit = Set<String>(), display = Set<String>()
        let page = html.replacing(regex: #"(?is)<!--.*?-->|<(script|style)\b[^>]*>.*?</\1\s*>"#, with: "")
        for element in page.allGroups(#"(<[A-Za-z][^<>]{0,2048}>)\s*([^<>]{0,128})"#) {
            let opening = element[1], lower = opening.lowercased()
            guard lower.contains("user") || lower.contains("name") else { continue }
            var attributes: [String: String] = [:]
            for match in opening.allGroups(#"\s([\w-]+)\s*=\s*(?:"([^"]*)"|'([^']*)')"#) { attributes[match[1].lowercased()] = match[2].or(match[3]) }
            let value = attributes["value"] ?? element[2]
            switch attributes["id"]?.lowercased() {
            case "userid":
                if let id = attributes["data-id"].flatMap(Int64.init), id > 0 { ids.insert(id) }
                if let name = cleanName(attributes["data-real-name"] ?? attributes["data-name"]) { explicit.insert(name) }
            case "realname", "real_name", "userrealname", "fullname": if let name = cleanName(value) { explicit.insert(name) }
            case "username": if let name = cleanName(value) { display.insert(name) }
            default:
                if attributes["class"]?.components(separatedBy: .whitespaces).contains("user-name") == true, let name = cleanName(value) { display.insert(name) }
            }
        }
        guard ids.count == 1, let id = ids.first else { throw ServiceError("暂时无法核实学校账号") }
        if let expected, expected != id { throw SignInRequired() }
        let names = explicit.isEmpty ? display : explicit
        return StudentProfile(id: id, name: names.count == 1 ? names.first! : "同学")
    }
}
