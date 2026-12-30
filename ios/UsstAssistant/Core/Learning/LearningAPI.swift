import Foundation

/// 直接访问学校畅课服务器，不经过任何中转。登录状态来自学校网页的 Cookie。
struct LearningAPI: Sendable {
    static let site = "https://1906.usst.edu.cn"
    let transport: Transport
    let cookies: CookieJar
    /// 本机随机生成的设备标识，签到接口需要。
    let device: String
    var renewal = SchoolRenewal()

    static func sameSite(_ url: URL) -> Bool {
        url.scheme == "https" && url.host?.lowercased() == "1906.usst.edu.cn" && (url.port ?? 443) == 443 && url.user == nil
    }

    // MARK: 请求

    private func request(_ url: URL, method: String = "GET", body: Data? = nil, type: String? = nil, timeout: Double = 25) async -> URLRequest {
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = method
        request.setValue("application/json, text/plain, */*", forHTTPHeaderField: "Accept")
        request.setValue("zh-CN", forHTTPHeaderField: "Accept-Language")
        if Self.sameSite(url) {
            if url.path.hasPrefix("/api/") { request.setValue("XMLHttpRequest", forHTTPHeaderField: "X-Requested-With") }
            let cookie = await cookies.header(for: url)
            if !cookie.isEmpty { request.setValue(cookie, forHTTPHeaderField: "Cookie") }
        }
        if let body {
            request.httpBody = body
            request.setValue(type ?? "application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        }
        return request
    }

    private func exchange(_ path: String, method: String = "GET", body: Data? = nil) async throws -> Reply {
        guard let url = URL(string: Self.site + path) else { throw ServiceError("地址格式不正确") }
        let reply = try await transport.send(await request(url, method: method, body: body))
        try Task.checkCancellation()
        if (200...299).contains(reply.status) { await cookies.save(reply.headers, from: url) }
        if LoginPage.expired(reply.status, reply.location) { throw SignInRequired() }
        return reply
    }

    /// 会话过期时在后台续登一次再重试。过期的请求在学校那边没有执行，重试不会重复提交。
    private func renewing<T>(_ work: () async throws -> T) async throws -> T {
        let mark = await renewal.mark
        do { return try await work() } catch is SignInRequired {
            try await renewal.renew(after: mark) { try await renew($0) }
            return try await work()
        }
    }

    private func renew(_ owner: Int64?) async throws {
        try await SchoolPortal(transport: transport, cookies: cookies).resume(.learning)
        do { _ = try await verify(expected: owner) } catch is SignInRequired {
            // 统一认证里可能已经换成别的账号，不能留着它的畅课会话。
            await cookies.forget(host: SchoolPortal.Service.learning.host)
            throw SignInRequired()
        }
    }

    func json(_ path: String, method: String = "GET", body: Data? = nil) async throws -> JSON {
        try await renewing { try await fetch(path, method: method, body: body) }
    }

    private func fetch(_ path: String, method: String = "GET", body: Data? = nil) async throws -> JSON {
        let reply = try await exchange(path, method: method, body: body)
        guard (200...299).contains(reply.status) else {
            let message = (try? JSON(data: reply.body))?.text("message", "error") ?? ""
            throw ServiceError(!message.isEmpty && message.count < 120 ? message : "请求失败（\(reply.status)）")
        }
        if reply.text.isBlank { return JSON([String: Any]()) }
        if reply.text.trimmed.hasPrefix("<") {
            if LoginPage.isLogin(reply.text) { throw SignInRequired() }
            throw ServiceError("学校接口暂时未返回有效数据")
        }
        guard let value = try? JSON(data: reply.body) else { throw ServiceError("学校接口暂时未返回有效数据") }
        return value
    }

    static func rows(_ json: JSON, _ key: String) throws -> [JSON] {
        guard let list = json[key].array, list.allSatisfy({ $0.object != nil }) else { throw ServiceError("列表格式异常，请稍后重试") }
        return list
    }

    private func items(_ json: JSON, _ key: String) throws -> [(Int64, JSON)] {
        let all = try Self.rows(json, key), valid = all.compactMap { row in row["id"].int64.flatMap { $0 > 0 ? ($0, row) : nil } }
        if !all.isEmpty, valid.isEmpty { throw ServiceError("列表格式异常，请稍后重试") }
        return valid.distinct { $0.0 }
    }

    // MARK: 账号

    /// 两个接口都确认才算登录成功。维护页和网关错误既不能进入应用，也不会清掉已有登录。
    func verify(expected: Int64?) async throws -> StudentProfile {
        guard let url = URL(string: Self.site + "/api/my-semesters"), await !cookies.header(for: url).isEmpty else { throw SignInRequired() }
        _ = try Self.rows(try await fetch("/api/my-semesters"), "semesters")
        let reply = try await exchange("/user/index")
        guard (200...299).contains(reply.status) else { throw ServiceError("暂时无法核实学校账号") }
        if LoginPage.isLogin(reply.text) { throw SignInRequired() }
        return try SchoolProfile.parse(reply.text, expected: expected)
    }

    // MARK: 首页

    func semesters() async throws -> [Semester] {
        try items(try await json("/api/my-semesters"), "semesters").map { Semester(id: $0, name: $1.text("name").or("学期"), isActive: $1["is_active"].bool ?? false) }
    }

    func courses(semester: Int64?) async throws -> [LearnCourse] {
        var out: [LearnCourse] = []
        for page in 1...10 {
            var conditions: [String: Any] = ["keyword": ""]
            if let semester { conditions["semester_id"] = [semester] }
            let body = JSON.encode(["page": page, "page_size": 50, "conditions": conditions,
                                    "fields": "id,name,display_name,course_code,department(id,name),instructors(id,name),semester_id"])
            let root = try await json("/api/my-courses", method: "POST", body: body)
            out += try items(root, "courses").map { id, row in
                LearnCourse(id: id, name: Fmt.courseName(row.text("display_name", "name")), code: row.text("course_code"), department: row["department"].text("name"),
                            teachers: row["instructors"].rows.map { $0.text("name") }.filter { !$0.isEmpty }, semester: row["semester_id"].int64)
            }
            if page >= root["pages"].int ?? 0 { break }
        }
        return out.distinct(by: \.id)
    }

    func todos() async throws -> [Todo] {
        try items(try await json("/api/todos"), "todo_list").map { id, row in
            Todo(id: id, title: row.text("title").or("待办事项"), type: row.text("type").or("homework"), courseId: row["course_id"].int64 ?? 0,
                 courseName: Fmt.courseName(row.text("course_name")), endTime: Fmt.date(row["end_time"].string), isLocked: row["is_locked"].bool ?? false)
        }
    }

    // MARK: 课程

    func hub(_ course: LearnCourse, user: Int64) async throws -> CourseHub {
        let id = course.id
        async let progress = optional("/api/course/\(id)/my-completeness")
        async let exams = optional("/api/courses/\(id)/exams")
        async let scores = optional("/api/course/\(id)/exam-scores")
        async let quizzes = optional("/api/courses/\(id)/classroom-list")
        async let bulletins = optional("/api/courses/\(id)/bulletins")
        async let ongoing = optional("/api/course/\(id)/student-onprogress-rollcalls")
        async let history = optional("/api/course/\(id)/student/\(user)/rollcalls")
        async let modules = json("/api/courses/\(id)/modules")
        async let activities = json("/api/courses/\(id)/activities?sub_course_id=0")

        var hub = CourseHub()
        hub.modules = try await modules["modules"].rows.filter { $0["is_hidden"].bool != true }
            .map { CourseModule(id: $0["id"].int64 ?? 0, name: $0.text("name").or("章节"), sort: $0["sort"].int ?? 0) }.sorted { $0.sort < $1.sort }
        hub.activities = try await activities["activities"].rows.filter { $0["published"].bool != false }.map { Activity($0, course: id, courseName: course.name) }
        let state = await progress
        hub.completeness = min(100, max(0, Int(state["study_completeness"].double ?? 0)))
        hub.total = state["completed_result"]["total_activities"].int ?? 0
        hub.completed = state["completed_result"]["total_completed"].int ?? 0
        hub.exams = Self.exams(await exams, scores: await scores, quizzes: await quizzes)
        hub.bulletins = await bulletins["bulletins"].rows.filter { $0["deleted"].bool != true }.map {
            Bulletin(id: $0["id"].int64 ?? 0, title: $0.text("title").or("课程公告"), content: $0["content"].string ?? "",
                     publishedAt: Fmt.date($0["created_at"].string), author: $0["created_by"].text("name"), uploads: Upload.list($0["uploads"]))
        }.sorted { ($0.publishedAt ?? .distantPast) > ($1.publishedAt ?? .distantPast) }
        var calls: [Int64: Rollcall] = [:]
        for row in await history["rollcalls"].rows {
            let item = Rollcall.record(row, course: id, name: course.name)
            if item.id > 0 { calls[item.id] = item }
        }
        for row in await ongoing["rollcalls"].rows {
            let item = Rollcall.record(row, course: id, name: course.name, ongoing: true)
            if item.id > 0, calls[item.id] == nil || item.isLive { calls[item.id] = item }
        }
        hub.rollcalls = Rollcall.sorted(calls.values)
        try Task.checkCancellation()
        return hub
    }

    /// 次要栏目读不到就留空，不影响课程主体。
    private func optional(_ path: String) async -> JSON { (try? await json(path)) ?? JSON(nil) }

    private static func exams(_ exams: JSON, scores: JSON, quizzes: JSON) -> [CourseExam] {
        var marks: [Int64: (String?, Bool)] = [:]
        for row in scores["exam_scores"].rows + scores["scores"].rows + scores["list"].rows {
            guard let id = [row["exam_id"], row["activity_id"], row["id"]].compactMap(\.int64).first(where: { $0 > 0 }) else { continue }
            let score = row.text("final_score", "score")
            marks[id] = (score.isEmpty ? nil : score, !score.isEmpty || row["submitted"].bool == true || (row["submit_count"].int ?? 0) > 0)
        }
        let online = exams["exams"].rows.filter { $0["published"].bool != false }.map { row in
            let id = row["id"].int64 ?? 0, own = row.text("score")
            return CourseExam(id: id, title: row.text("title").or("课程测验"), inClass: false, start: Fmt.date(row["start_time"].string),
                              end: Fmt.date(row["end_time"].string ?? row["deadline"].string), isClosed: row["is_closed"].bool ?? false,
                              isStarted: row["is_started"].bool ?? true, minutes: [row["duration"].int, row["limit_time"].int].compactMap { $0 }.first { $0 > 0 } ?? 0,
                              score: marks[id]?.0 ?? (own.isEmpty ? nil : own),
                              submitted: marks[id]?.1 == true || (row["user_submit_count"].int ?? 0) > 0 || row["submitted"].bool == true)
        }
        let inClass = quizzes["classrooms"].rows.map { row in
            let status = row.text("status"), score = row.text("score")
            return CourseExam(id: row["id"].int64 ?? 0, title: row.text("title").or("随堂测试"), inClass: true, start: Fmt.date(row["start_time"].string ?? row["created_at"].string),
                              end: Fmt.date(row["end_time"].string), isClosed: row["is_closed"].bool == true || ["finish", "ended"].contains(status),
                              isStarted: status != "not_start", minutes: 0, score: score.isEmpty ? nil : score, submitted: row["submitted"].bool ?? false)
        }
        return (online + inClass).filter { $0.id > 0 }.distinct(by: \.id).sorted {
            if $0.isClosed != $1.isClosed { return !$0.isClosed }
            return ($0.end ?? $0.start ?? .distantPast) > ($1.end ?? $1.start ?? .distantPast)
        }
    }

    static func examURL(_ exam: CourseExam, course: Int64) -> URL {
        URL(string: exam.inClass ? "\(site)/course/\(course)/content#/" : "\(site)/course/\(course)/learning-activity/full-screen#/exam/\(exam.id)")!
    }
    static func courseURL(_ course: Int64) -> URL { URL(string: "\(site)/course/\(course)/content#/")! }

    // MARK: 作业

    func homework(_ id: Int64, courseName: String, user: Int64) async throws -> Homework {
        async let detail = json("/api/activities/\(id)")
        async let list = json("/api/activities/\(id)/students/\(user)/submission_list")
        let activity = Activity(try await detail, course: 0, courseName: courseName)
        return Homework(activity: activity, submissions: try await list["list"].rows.map(Submission.init))
    }

    func submit(_ activity: Activity, comment: String, uploads: [Int64], asDraft: Bool, draft: Int64?) async throws -> String {
        var body: [String: Any] = ["comment": Fmt.paragraphs(comment), "uploads": uploads, "slides": [Any](), "is_draft": asDraft, "mode": activity.mode,
                                   "other_resources": [Any](), "uploads_in_rich_text": [Any]()]
        if let draft { body["submission_id"] = draft }
        let reply = try await json("/api/course/activities/\(activity.id)/submissions", method: draft == nil ? "POST" : "PUT", body: JSON.encode(body))
        return reply.text("message").or(asDraft ? "草稿已保存" : "作业提交成功")
    }

    func retract(_ submission: Int64) async throws -> String {
        try await json("/api/submissions/\(submission)/retract", method: "PUT", body: Data()).text("message").or("已撤回为草稿")
    }

    func upload(_ data: Data, name: String, type: String) async throws -> Upload {
        let entry = try await json("/api/uploads", method: "POST", body: JSON.encode(["name": name, "size": max(1, data.count), "parent_id": 0, "is_scorm": false, "is_wmpkg": false]))
        let address = entry.text("upload_url"), storage = entry.text("storage_type").uppercased()
        guard let id = entry["id"].int64, id > 0, !address.isEmpty else { throw ServiceError("服务器未返回上传地址") }
        if storage == "QINIU" { throw ServiceError("暂不支持这种上传方式，请用学校网页提交") }
        guard let url = URL(string: address.hasPrefix("http") ? address : Self.site + address), url.scheme == "https" else { throw ServiceError("上传地址不安全") }
        var body = data, mime = type
        if storage != "S3" {
            let boundary = "----UsstAssistant\(UUID().uuidString.replacingOccurrences(of: "-", with: ""))"
            let safe = name.replacing(regex: "[\"\\r\\n]", with: "_")
            body = Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"\(safe)\"\r\nContent-Type: \(type)\r\n\r\n".utf8)
                + data + Data("\r\n--\(boundary)--\r\n".utf8)
            mime = "multipart/form-data; boundary=\(boundary)"
        }
        let reply = try await transport.send(await request(url, method: "PUT", body: body, type: mime, timeout: 120))
        guard (200...299).contains(reply.status) else { throw ServiceError((try? JSON(data: reply.body))?.text("message").or("") ?? "上传文件失败（\(reply.status)）") }
        return Upload(id: id, name: entry.text("name").or(name), size: Int64(data.count))
    }

    // MARK: 附件

    /// Cookie 只发给学校自己的地址；跳到文件存储后不再携带。
    func download(_ first: URL) async throws -> (data: Data, type: String) {
        try await renewing { try await follow(first) }
    }

    private func follow(_ first: URL) async throws -> (data: Data, type: String) {
        var url = first
        for _ in 0..<6 {
            guard url.scheme == "https", url.user == nil else { throw ServiceError("不安全的下载地址") }
            let reply = try await transport.send(await request(url, timeout: 120))
            if Self.sameSite(url), LoginPage.expired(reply.status, reply.location) { throw SignInRequired() }
            if reply.isRedirect {
                guard let location = reply.location, let next = URL(string: location, relativeTo: url)?.absoluteURL else { throw ServiceError("跳转缺少目标地址") }
                url = next
                continue
            }
            guard (200...299).contains(reply.status) else { throw ServiceError("下载失败（\(reply.status)）") }
            let type = reply.contentType ?? ""
            if Self.sameSite(url), type.lowercased().contains("html"), LoginPage.isLogin(reply.text) { throw SignInRequired() }
            return (reply.body, type)
        }
        throw ServiceError("跳转次数过多")
    }

    func file(_ upload: Upload) async throws -> Data {
        let path = upload.referenceId.map { "/api/uploads/reference/\($0)/blob" } ?? "/api/uploads/\(upload.id)/blob"
        let (data, type) = try await download(URL(string: Self.site + path)!)
        if type.lowercased().contains("json") || (type.lowercased().contains("html") && !["html", "htm"].contains(upload.fileExtension)) {
            throw ServiceError("学校没有返回这份文件，请稍后重试")
        }
        return data
    }

    // MARK: 签到

    func rollcalls(_ courses: [LearnCourse], scanAll: Bool, previous: [Rollcall]) async throws -> [Rollcall] {
        try await RollcallFeed(fetch: { try await json($0) }).load(courses, scanAll: scanAll, previous: previous)
    }

    /// 本场要不要蓝牙。以详情为准，详情没写再看列表。
    func needsBeacon(_ item: Rollcall) async throws -> Bool {
        try await json("/api/rollcall/\(item.id)/lite")["use_beacon"].bool ?? item.useBeacon ?? false
    }

    private func answer(_ path: String, _ body: Data, ok: String) async throws -> AnswerOutcome {
        let reply = try await renewing { try await exchange("/api/rollcall/\(path)", method: "PUT", body: body) }
        return RollcallAnswer.outcome(reply.status, (try? JSON(data: reply.body)) ?? JSON(nil), ok: ok)
    }

    func answerNumber(_ id: Int64, code: String) async throws -> AnswerOutcome {
        try await answer("\(id)/answer_number_rollcall", RollcallAnswer.number(code, device: device), ok: "数字点名签到成功")
    }
    func answerSelf(_ id: Int64) async throws -> AnswerOutcome {
        try await answer("\(id)/answer_self_registration_rollcall", RollcallAnswer.own(device: device), ok: "自主签到成功")
    }
    func answerQR(_ code: RollcallQR) async throws -> AnswerOutcome {
        try await answer("\(code.rollcallId)/answer_qr_rollcall", RollcallAnswer.qr(code.data, device: device), ok: "扫码签到成功")
    }
    func answerRadar(_ id: Int64, fix: RadarFix, needsBeacon: Bool, beacon: BeaconHit?, user: Int64) async throws -> AnswerOutcome {
        if needsBeacon, beacon == nil { throw ServiceError("本场需要教室蓝牙信号，请等待接收到广播后再提交") }
        let signal = needsBeacon ? beacon?.signal(device: device, user: user) : nil
        return try await answer("\(id)/answer?api_version=1.76", RollcallAnswer.radar(fix, device: device, signal: signal), ok: "雷达签到成功")
    }
}
