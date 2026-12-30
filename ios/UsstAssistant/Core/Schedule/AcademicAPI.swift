import Foundation

/// 上理正方教务的只读查询。会话过期时先静默恢复一次，仍不行才要求重新登录。
struct AcademicAPI: Sendable {
    struct Bundle { var schedule: OfficialSchedule; var grades: [Grade]? }

    let portal: SchoolPortal
    var today: Day = Day(Date())
    private var term: Term { Term.current(today) }

    init(portal: SchoolPortal, today: Day = Day(Date())) {
        self.portal = portal
        self.today = today
    }

    /// 先用现有会话；失效时经学校统一认证续一次。
    func withSession<T>(_ work: () async throws -> T) async throws -> T {
        do { return try await work() } catch is SignInRequired {
            try await portal.resume(.academic)
            return try await work()
        }
    }

    private func json(_ path: String, _ form: [String: String]) async throws -> JSON {
        let text = try await portal.read(path, form)
        if text.trimmed.hasPrefix("<") { throw SignInRequired() }
        guard let value = try? JSON(text: text) else { throw ServiceError("教务返回的内容无法识别") }
        return value
    }

    private func rawSchedule() async throws -> JSON {
        let raw = try await json("/jwglxt/kbcx/xskbcx_cxXsgrkb.html?gnmkdm=N2151",
                                 term.fields.merging(["kzlx": "ck", "xsdm": ""]) { $1 })
        guard raw["kbList"].array != nil else { throw ServiceError("教务未返回有效课表") }
        return raw
    }

    private func rows(_ path: String, _ fields: [String: String], count: Int, sort: String = "") async throws -> [JSON] {
        var result: [JSON] = []
        for page in 1...10 {
            let form = fields.merging([
                "_search": "false", "nd": "\(Int(Date().timeIntervalSince1970 * 1000))",
                "queryModel.showCount": "\(count)", "queryModel.currentPage": "\(page)",
                "queryModel.sortName": sort, "queryModel.sortOrder": "asc", "time": "0",
            ]) { $1 }
            let body = try await json(path, form)
            guard let items = body["items"].array else { throw ServiceError("教务数据不完整") }
            result += items.filter { $0.object != nil }
            if items.count < count || page >= (body["totalPage"].int ?? 1) { return result }
        }
        throw ServiceError("教务返回的页数异常")
    }

    private func gradeRows() async throws -> [JSON] {
        try await rows("/jwglxt/cjcx/cjcx_cxDgXscj.html?doType=query&gnmkdm=N305005", ["xnm": "", "xqm": ""], count: 200)
    }

    private func verify(_ student: String?, _ expected: String?) throws -> String {
        guard let student, !student.isBlank else { throw ServiceError("教务未返回学号，已保留本机课表") }
        if let expected, student != expected { throw ServiceError("学校登录与本机课表学号不同，请先在设置里退出原账号") }
        return student
    }

    /// 辅助接口失败时仍然得到课表；取消必须终止整个同步。
    private func optional<T>(_ work: () async throws -> T) async throws -> T? {
        do { return try await work() } catch {
            try Task.checkCancellation()
            if error is CancellationError { throw error }
            return nil
        }
    }

    func bundle(expected: String?) async throws -> Bundle {
        let raw = try await rawSchedule()
        let owner = try AcademicData.account(raw)
        if let owner { _ = try verify(owner, expected) }
        let gradeRows = try await optional { try await self.gradeRows() }
        let gradeOwner = try gradeRows.flatMap { try AcademicData.account(rows: $0) }
        let student = try verify(owner ?? gradeOwner, expected)
        if let gradeOwner { _ = try verify(gradeOwner, student) }

        let campus = AcademicData.campus(raw)
        let periods = try await optional {
            AcademicData.periods(try await json("/jwglxt/kbcx/xskbcx_cxRjc.html?gnmkdm=N2151",
                                                term.fields.merging(["xqh_id": campus]) { $1 }).rows)
        }
        let calendar = try await optional {
            AcademicData.calendar(try await portal.read("/jwglxt/xtgl/index_cxAreaFive.html?localeKey=zh_CN&gnmkdm=index", nil), term: term)
        } ?? nil
        let examRows = try await optional {
            try await rows("/jwglxt/kwgl/kscx_cxXsksxxIndex.html?doType=query&gnmkdm=N358105",
                           term.fields.merging(["ksmcdmb_id": "", "kch": "", "kc": "", "ksrq": "", "kkbm_id": ""]) { $1 }, count: 100)
        }
        if let examOwner = try examRows.flatMap({ try AcademicData.account(rows: $0) }) { _ = try verify(examOwner, student) }
        let exams = examRows.flatMap { try? AcademicData.exams($0) }

        let schedule = OfficialSchedule(
            courses: try AcademicData.courses(raw), periods: periods ?? [:], termStart: calendar?.start, termEnd: calendar?.end,
            extra: AcademicData.extra(raw), exams: exams ?? [], examsKnown: exams != nil, student: student, fetchedAt: Date())
        return Bundle(schedule: schedule, grades: gradeRows.flatMap { try? AcademicData.grades($0) })
    }

    /// 核实当前教务会话就是本机这个账号，返回顺便读到的课表。
    private func confirmed(_ expected: String) async throws -> JSON {
        let raw = try await rawSchedule()
        var owner = try AcademicData.account(raw)
        if owner == nil { owner = try AcademicData.account(rows: try await gradeRows()) }
        _ = try verify(owner, expected)
        return raw
    }

    /// 官网已选。先核对学号，教务会话过期则经统一认证续一次。
    func roster(expected: String) async throws -> OfficialRoster {
        try await OfficialRoster.step("ACCOUNT") { _ = try await withSession { try await confirmed(expected) } }
        return try await OfficialRoster.read(portal)
    }

    func grades(expected: String) async throws -> [Grade] {
        let rows = try await gradeRows()
        var owner = try AcademicData.account(rows: rows)
        if owner == nil { owner = try AcademicData.account(try await rawSchedule()) }
        _ = try verify(owner, expected)
        return try AcademicData.grades(rows)
    }

    func rooms(expected: String, week: Int, day: Int, sections: [Int]) async throws -> [FreeRoom] {
        guard (1...25).contains(week), (1...7).contains(day), !sections.isEmpty, sections.allSatisfy({ (1...16).contains($0) })
        else { throw ServiceError("请选择周次和节次") }
        let raw = try await confirmed(expected)
        let mask = sections.reduce(0) { $0 | (1 << ($1 - 1)) }
        let fields = term.fields.merging([
            "fwzt": "cx", "xqh_id": AcademicData.campus(raw), "cdlb_id": "", "cdejlb_id": "", "qszws": "", "jszws": "",
            "cdmc": "", "lh": "", "jyfs": "0", "cdjylx": "", "zcd": "\(1 << (week - 1))", "xqj": "\(day)", "jcd": "\(mask)",
        ]) { $1 }
        return AcademicData.rooms(try await rows("/jwglxt/cdjy/cdjy_cxKxcdlb.html?doType=query&gnmkdm=N2155",
                                                 fields, count: 120, sort: "cdbh"))
    }
}
