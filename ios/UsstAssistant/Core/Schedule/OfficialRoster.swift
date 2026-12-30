import Foundation

/// 教务官网里本人已选的教学班，只读。查询条件和官网选课页一致：固定目标学期，其余取自选课页的隐藏字段。
/// 官网没开放选课时缺少这些字段，就只按学期查询。
struct OfficialRoster {
    struct Section: Identifiable, Equatable {
        var id: Int, course: String, name: String, code: String, className: String, teacher: String, time: String, room: String
        /// 学分乘以 100；没写或写坏时是 nil。
        var credits: Int?
    }

    var chosen: [Section]
    var open: Bool

    /// 同一门课可能有多个志愿，学分只计一次。有课程缺少学分时不给出合计。
    var credits: Int? {
        let each = chosen.distinct { $0.course }.map(\.credits)
        return each.contains(nil) ? nil : each.reduce(0) { $0 + $1! }
    }

    static func format(_ credits: Int) -> String { "\(Decimal(credits) / 100)" }

    /// 读取失败的位置和原因。诊断码不含学号、Cookie 或返回内容。
    struct Failure: Error {
        let code: String, text: String, needsLogin: Bool

        init(_ step: String, _ error: Error) {
            needsLogin = error is SignInRequired
            let reason: String
            switch error {
            case is SignInRequired: (reason, text) = ("LOGIN", "教务登录已失效，请重新登录学校账号。")
            case let error as HTTPFailure:
                (reason, text) = ("HTTP\(error.status)", error.status == 429 ? "教务限制了查询频率，请稍后再试。" : "教务服务暂时不可用，请稍后再试。")
            case let error as URLError where error.isTransport: (reason, text) = ("NET", "暂时连不上教务系统，请检查网络后重试。")
            case let error as ServiceError: (reason, text) = ("ACCOUNT", error.message)
            default: (reason, text) = ((error as? Unreadable)?.rawValue ?? "DATA", "官网没有返回可识别的已选列表，请到官网查看。")
            }
            code = "XK-\(step)-\(reason)"
        }
    }

    enum Unreadable: String, Error { case permission = "PERMISSION", challenge = "CHALLENGE", data = "DATA" }

    static func step<T>(_ name: String, _ work: () async throws -> T) async throws -> T {
        do { return try await work() } catch {
            try Task.checkCancellation()
            if error is CancellationError || error is Failure { throw error }
            throw Failure(name, error)
        }
    }

    // MARK: 查询

    static let page = "/jwglxt/xsxk/zzxkyzb_cxZzxkYzbIndex.html?gnmkdm=N253512&layout=default"
    static let list = "/jwglxt/xsxk/zzxkyzb_cxZzxkYzbChoosedDisplay.html?gnmkdm=N253512"
    private static let term = ["xkxnm": "2026", "xkxqm": "12"]
    private static let filters = ["jg_id": "jg_id_1", "zyh_id": "zyh_id", "njdm_id": "njdm_id", "zyfx_id": "zyfx_id", "bh_id": "bh_id",
                                  "xz": "xz", "ccdm": "ccdm", "xqh_id": "xqh_id", "xkly": "xkly"]
    /// 官网脚本在加载时用 first* 填充这两个字段。
    private static let initial = ["zyh_id": "firstZyhId", "njdm_id": "firstNjdmId"]

    static func read(_ portal: SchoolPortal) async throws -> OfficialRoster {
        let fields = try await step("PAGE") { hidden(try await portal.read(page, nil)) }
        let current = term.allSatisfy { fields[$0.key] == $0.value }
        let rows = try await step("LIST") { try sections(try await portal.read(list, form(fields))) }
        return OfficialRoster(chosen: rows, open: current && fields["iskxk"] == "1")
    }

    static func form(_ page: [String: String]) -> [String: String] {
        // 页面属于其他学期时，它的专业和批次不能用于目标学期。
        guard term.allSatisfy({ page[$0.key] == $0.value }) else { return term }
        var form = term
        for (key, id) in filters {
            let first = initial[key].flatMap { page[$0] }.flatMap { $0.isBlank ? nil : $0 }
            if let value = first ?? page[id] { form[key] = value }
        }
        return form
    }

    /// 选课页的隐藏字段，重复时取第一个。只用于查询，不据此判断能否提交。
    static func hidden(_ html: String) -> [String: String] {
        let markup = html.replacing(regex: #"(?is)<!--.*?-->|<(script|style|template)\b[^>]*>.*?</\1\s*>"#, with: "")
        var result: [String: String] = [:]
        for tag in markup.allGroups(#"(?is)<input\b[^>]{0,8192}>"#) {
            var values: [String: String] = [:]
            for item in tag[0].allGroups(#"(?is)\s(id|name|value|type)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'=<>]+))"#) {
                values[item[1].lowercased()] = item[2] + item[3] + item[4]
            }
            guard let key = values["id"] ?? values["name"], let value = values["value"], value.utf16.count <= 1024,
                  values["type"]?.lowercased() != "password", result[key] == nil else { continue }
            result[key] = value
        }
        return result
    }

    static func sections(_ reply: String) throws -> [Section] {
        let body = reply.trimmed
        // 官网脚本把 null 当作没有已选，0 表示拒绝访问。
        if body == "null" { return [] }
        if body == "0" || body == "\"0\"" { throw Unreadable.permission }
        guard body.hasPrefix("[") || body.hasPrefix("{") else { throw Unreadable.challenge }
        guard body.utf8.count <= 2_000_000, let rows = (try? RawJSON(parsing: body))?.items, rows.count <= 1500, rows.allSatisfy(\.isObject)
        else { throw Unreadable.data }
        return try rows.enumerated().map { index, row in
            let course = row.text("kch_id").trimmed, code = row.text("kch").trimmed, section = row.text("jxb_id").trimmed
            let className = shown(row.text("jxbmc")), name = shown(row.text("kcmc")).or(code).or(course).or(className).or(section)
            guard !name.isBlank else { throw Unreadable.data }
            let credit = row.text("xf").trimmed
            return Section(id: index, course: course.or(code).or(section).or("\(index)"), name: name, code: code == name ? "" : code,
                           className: className == name ? "" : className, teacher: teachers(row.text("jsxx")),
                           time: shown(row.text("sksj")), room: shown(row.text("jxdd")),
                           credits: credit.matches(#"[0-9]{1,2}(?:\.[0-9]{1,2})?"#) ? Decimal(string: credit).map { ($0 * 100).rounded } : nil)
        }
    }

    private static func shown(_ text: String) -> String { text.replacing(regex: "<[^>]*>", with: " ").replacing(regex: #"\s+"#, with: " ").trimmed }

    /// 教师字段是「工号/姓名/职称」，多人用分号分隔。只显示姓名。
    private static func teachers(_ raw: String) -> String {
        let names = shown(raw).components(separatedBy: ";").map { item in
            let parts = item.components(separatedBy: "/")
            return (parts.count > 1 ? parts[1] : item).trimmed
        }
        return String(names.filter { !$0.isEmpty }.distinct { $0 }.joined(separator: "、").prefix(80))
    }
}
