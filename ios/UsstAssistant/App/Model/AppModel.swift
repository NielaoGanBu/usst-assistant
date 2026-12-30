import SwiftUI

/// 整个 App 的状态。网络结果写回之前都要核对 epoch：退出登录后，旧请求的结果一律作废。
@MainActor final class AppModel: ObservableObject {
    enum Tab: Hashable { case today, week, scan, study, campus }
    enum Gate: String, Identifiable { case learning, academic, dorm; var id: String { rawValue } }
    enum Panel: Identifiable, Hashable { case rollcalls, settings; var id: Self { self } }
    /// 相机从哪里打开：底栏认两种码，住理页只认水控，识别也更宽松。
    enum Scan: Identifiable { case any, water; var id: Self { self } }
    enum Job { case schedule, learning, rollcalls, dorm }

    enum StudySection: String, CaseIterable, Identifiable { case homework = "作业", courses = "课程"; var id: Self { self } }

    @Published var tab = Tab.today
    @Published var section = StudySection.homework
    @Published var gate: Gate?
    @Published var panel: Panel?
    @Published var scanning: Scan?
    @Published var toast: String?
    @Published private(set) var busy: Set<Job> = []

    @Published private(set) var profile: StudentProfile?
    @Published private(set) var learningExpired = false
    @Published private(set) var schedule = Schedule()
    @Published private(set) var grades: [Grade] = []
    @Published private(set) var semesters: [Semester] = []
    @Published private(set) var semester: Int64?
    @Published private(set) var courses: [LearnCourse] = []
    @Published private(set) var todos: [Todo] = []
    @Published private(set) var learnedAt: Date?
    @Published private(set) var rollcalls: [Rollcall] = []
    @Published private(set) var rollcallsAt: Date?
    @Published private(set) var dorm: DormSnapshot?
    @Published private(set) var dormProblem: DormProblem?
    @Published private(set) var reminder: Int?
    @Published var now = Date()

    let learning: LearningAPI
    let account: WhxinnaAccount
    let isDemo: Bool
    /// 没有时是 nil，相关入口不显示。
    let alipay: AlipayGateway?
    private let portal: SchoolPortal
    let jar: WebCookieJar?
    private let store: LocalStore
    private var official = OfficialSchedule()
    private var personal = PersonalSchedule()
    private var epoch = 0

    init(transport: Transport, cookies: CookieJar, jar: WebCookieJar?, account: WhxinnaAccount, store: LocalStore, alipay: AlipayGateway? = nil, demo: Snapshot? = nil, now: Date? = nil) {
        let saved = store.load(Snapshot.self, "school.json")
        learning = LearningAPI(transport: transport, cookies: cookies, device: Self.deviceId, renewal: SchoolRenewal(owner: (saved ?? demo)?.profile?.id))
        portal = SchoolPortal(transport: transport, cookies: cookies)
        self.jar = jar; self.account = account; self.store = store; self.alipay = alipay
        isDemo = now != nil
        if let now { self.now = now }
        if let demo { apply(demo) }
        if let saved { apply(saved) }
        personal = store.load(PersonalSchedule.self, "personal.json") ?? .init()
        reminder = isDemo ? nil : UserDefaults.standard.object(forKey: "reminder") as? Int
        rebuild()
    }

    convenience init() {
        Keychain.wipeAfterReinstall()
        let jar = WebCookieJar()
        self.init(transport: SchoolHTTP(), cookies: jar, jar: jar, account: WhxinnaAccount(api: WhxinnaAPI(), vault: KeychainVault()), store: .standard, alipay: Alipay())
    }

    /// 签到接口要求的设备标识。随机生成，只用于这台手机。
    private static var deviceId: String {
        if let id = UserDefaults.standard.string(forKey: "device") { return id }
        let id = UUID().uuidString.lowercased()
        UserDefaults.standard.set(id, forKey: "device")
        return id
    }

    private var academic: AcademicAPI { AcademicAPI(portal: portal, today: Day(Date())) }

    // MARK: 派生

    var today: Day { Day(now) }
    var signedIn: Bool { profile != nil }
    var student: String { official.student }
    var liveRollcalls: [Rollcall] { rollcalls.filter(\.isLive) }
    var homework: [Todo] {
        todos.filter { ["homework", "exam", "questionnaire"].contains($0.type) }
            .sorted { ($0.endTime ?? .distantFuture, $0.id) < ($1.endTime ?? .distantFuture, $1.id) }
    }
    /// 还来得及交的。
    var pending: [Todo] { homework.filter { ($0.endTime ?? .distantFuture) > now } }

    func tone(_ name: String) -> Ink.Tone {
        let names = Array(Set(schedule.courses.map(\.name) + courses.map(\.name))).sorted()
        return Ink.tones[(names.firstIndex(of: name) ?? name.unicodeScalars.reduce(0) { $0 &+ Int($1.value) }) % Ink.tones.count]
    }

    // MARK: 存取

    private func apply(_ s: Snapshot) {
        profile = s.profile
        official = s.official ?? .init()
        grades = s.grades ?? []
        semesters = s.semesters ?? []
        semester = s.semester
        courses = s.courses ?? []
        todos = s.todos ?? []
        learnedAt = s.learnedAt
        dorm = s.dorm
    }

    private func save() {
        store.save(Snapshot(profile: profile, official: official, grades: grades, semesters: semesters, semester: semester,
                            courses: courses, todos: todos, learnedAt: learnedAt, dorm: dorm), "school.json")
    }

    private func rebuild() {
        let bundled = Bundle.main.url(forResource: "calendar", withExtension: "json").flatMap { try? Data(contentsOf: $0) }
        schedule = Schedule(official: official, personal: personal, calendar: .merge(school: store.data("calendar.json") ?? bundled, mine: nil))
        guard !isDemo else { return }
        let schedule = schedule, minutes = reminder
        if minutes != nil { Task { await Reminders.replan(schedule, minutes: minutes) } }
    }

    /// 自己改过的内容立刻落盘；写不进去要说出来，不能假装保存了。
    func edit(_ change: (inout PersonalSchedule) -> Void) {
        var next = personal
        change(&next)
        next.overrides = next.overrides.filter { !$0.value.isEmpty }
        next.notes = next.notes.filter { !$0.value.isEmpty }
        guard store.save(next, "personal.json", backup: true) else { toast = "没有保存成功，请检查手机剩余空间"; return }
        personal = next
        rebuild()
    }

    func setReminder(_ minutes: Int?) async {
        if minutes != nil, !isDemo, !(await Reminders.authorize()) {
            toast = "请先在系统设置里允许上理助手发送通知"
            return
        }
        reminder = minutes
        if !isDemo { UserDefaults.standard.set(minutes, forKey: "reminder") }
        await Reminders.replan(schedule, minutes: minutes)
    }

    // MARK: 请求

    private func run(_ job: Job, _ work: (_ alive: () -> Bool) async throws -> Void) async throws {
        guard !busy.contains(job) else { return }
        busy.insert(job)
        defer { busy.remove(job) }
        let mark = epoch
        try await work { mark == epoch }
    }

    /// 返回要告诉用户的话；取消不算出错。
    func explain(_ error: Error) -> String? {
        switch error {
        case is CancellationError: return nil
        case let error as URLError where error.code == .cancelled: return nil
        case is SignInRequired:
            if profile != nil { learningExpired = true }
            return "学校登录已失效，请重新登录"
        case let error as URLError where error.isTransport:
            return error.code == .timedOut ? "学校服务响应太慢，请稍后再试" : "连不上学校服务，请检查网络"
        default: return (error as? LocalizedError)?.errorDescription ?? "没有完成，请稍后再试"
        }
    }

    /// 先用本机内容，网络请求都在后台。校历慢了不能拖住账号同步。
    func start() async {
        async let calendar: Void = refreshCalendar()
        await refresh(quiet: true)
        await calendar
    }

    func refresh(quiet: Bool = false) async {
        now = isDemo ? now : Date()
        async let learn: Void = refreshLearning(quiet: quiet)
        async let calls: Void = refreshRollcalls(quiet: true)
        let stale = official.fetchedAt.map { Date().timeIntervalSince($0) > 12 * 3600 } ?? false
        if !official.student.isEmpty, stale || !quiet { await syncSchedule(quiet: quiet) }
        _ = await (learn, calls)
    }

    func refreshLearning(quiet: Bool = false) async {
        guard profile != nil, !learningExpired || !quiet else { return }
        do {
            try await run(.learning) { alive in
                async let todos = learning.todos()
                let semesters = try await learning.semesters()
                let chosen = semester.flatMap { id in semesters.first { $0.id == id } } ?? semesters.first(where: \.isActive) ?? semesters.first
                let courses = try await learning.courses(semester: chosen?.id)
                let list = try await todos
                guard alive() else { return }
                self.semesters = semesters
                self.semester = chosen?.id
                self.courses = courses
                self.todos = list
                learnedAt = Date()
                learningExpired = false
                save()
            }
        } catch { if let text = explain(error), !quiet { toast = text } }
    }

    func choose(semester id: Int64) async {
        semester = id
        await refreshLearning()
    }

    func refreshRollcalls(quiet: Bool = false, scanAll: Bool = false) async {
        guard profile != nil, !learningExpired || !quiet else { return }
        do {
            try await run(.rollcalls) { alive in
                let list = try await learning.rollcalls(courses, scanAll: scanAll, previous: rollcalls)
                guard alive() else { return }
                rollcalls = list
                rollcallsAt = isDemo ? now : Date()
            }
        } catch { if let text = explain(error), !quiet { toast = text } }
    }

    func syncSchedule(quiet: Bool = false) async {
        do { try await fetchSchedule(resume: true) } catch is SignInRequired {
            if !quiet { gate = .academic }
        } catch { if let text = explain(error), !quiet { toast = text } }
    }

    private func fetchSchedule(resume: Bool) async throws {
        try await run(.schedule) { alive in
            let api = academic, expected = official.student.isEmpty ? nil : official.student
            let bundle = resume ? try await api.withSession { try await api.bundle(expected: expected) } : try await api.bundle(expected: expected)
            guard alive() else { return }
            var next = bundle.schedule
            // 辅助接口这次没读到时沿用本学期已有的，不让周次和考试凭空消失。
            if official.student == next.student, let end = official.termEnd, end >= Day(Date()) {
                if next.termStart == nil { next.termStart = official.termStart; next.termEnd = official.termEnd }
                if next.periods.isEmpty { next.periods = official.periods }
                if !next.examsKnown { next.exams = official.exams }
            }
            official = next
            if let list = bundle.grades { grades = list }
            save()
            rebuild()
        }
    }

    func rooms(week: Int, day: Int, sections: [Int]) async throws -> [FreeRoom] {
        let api = academic, student = official.student
        return try await api.withSession { try await api.rooms(expected: student, week: week, day: day, sections: sections) }
    }

    /// 本人在官网的已选。本机还没有课表时先同步一次，用来核对学号。
    func roster() async throws -> OfficialRoster {
        if isDemo { return try await OfficialRoster.read(portal) }
        let mark = epoch
        let student = try await OfficialRoster.step("ACCOUNT") {
            while busy.contains(.schedule) { try await Task.sleep(nanoseconds: 50_000_000) }
            if official.student.isEmpty { try await fetchSchedule(resume: true) }
            if official.student.isEmpty { throw SignInRequired() }
            return official.student
        }
        let result = try await academic.roster(expected: student)
        guard mark == epoch else { throw CancellationError() }
        return result
    }

    func queryDorm(afterLogin: Bool = false) async {
        do {
            try await run(.dorm) { alive in
                dormProblem = nil
                let result = try await DormElectricity.query(portal, student: official.student, afterLogin: afterLogin)
                guard alive() else { return }
                dorm = result
                save()
            }
        } catch let problem as DormProblem {
            dormProblem = problem
            if problem == .signIn, !afterLogin { gate = .dorm }
        } catch { dormProblem = error is CancellationError ? nil : .unreachable }
    }

    /// 校历只是一份公开文件，请求里没有任何个人信息。一天最多更新一次。
    private func refreshCalendar() async {
        guard !isDemo, let url = URL(string: "https://kb.nyqking.top/calendar.json") else { return }
        let last = UserDefaults.standard.double(forKey: "calendarAt")
        guard Date().timeIntervalSince1970 - last > 86_400 else { return }
        let session = URLSession(configuration: .ephemeral)
        guard let (data, response) = try? await session.data(from: url), (response as? HTTPURLResponse)?.statusCode == 200, data.count < 256 * 1024,
              !SchoolCalendar.parse(data, mine: false).isEmpty else { return }
        store.save(data, "calendar.json", backup: false)
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: "calendarAt")
        rebuild()
    }

    // MARK: 登录

    /// 学校网页走完后核实身份。网页可能先跳转、后写 Cookie，所以多试两次。
    func confirm(_ gate: Gate) async throws {
        switch gate {
        case .learning:
            var waits: [UInt64] = [450, 1000]
            let mark = epoch
            while true {
                do {
                    await jar?.pull()
                    let user = try await learning.verify(expected: profile?.id)
                    guard mark == epoch else { throw CancellationError() }
                    profile = user
                    learningExpired = false
                    await learning.renewal.reset(owner: user.id)
                    break
                } catch is SignInRequired where !waits.isEmpty { try await Task.sleep(nanoseconds: waits.removeFirst() * 1_000_000) }
            }
            save()
            Task { await refresh(quiet: true); if official.student.isEmpty { await syncSchedule(quiet: true) } }
        case .academic:
            while busy.contains(.schedule) { try await Task.sleep(nanoseconds: 50_000_000) }
            await jar?.pull()
            try await fetchSchedule(resume: false)
            toast = "课表已更新"
            recoverLearning()
        case .dorm:
            await jar?.pull()
            await queryDorm(afterLogin: true)
            if dormProblem == .signIn { throw SignInRequired() }
            recoverLearning()
        }
    }

    /// 刚在教务或宿舍登录过，统一认证是新的，失效的畅课可以顺便续回来。
    private func recoverLearning() {
        guard let id = profile?.id, learningExpired else { return }
        Task {
            await learning.renewal.reset(owner: id)
            learningExpired = false
            await refresh(quiet: true)
        }
    }

    /// 同时删除这台手机上的课表、成绩和自己添加的内容。住理是另一个账号，不受影响。
    func signOut() async {
        epoch += 1
        await learning.renewal.stop()
        await jar?.clear()
        store.remove("school.json", "personal.json")
        try? FileManager.default.removeItem(at: Attachments.folder)
        apply(Snapshot())
        personal = .init()
        rollcalls = []
        rollcallsAt = nil
        dormProblem = nil
        learningExpired = false
        await setReminder(nil)
        rebuild()
    }

    // MARK: 签到

    func answered(_ outcome: AnswerOutcome) async {
        if outcome.ok { await refreshRollcalls(quiet: true) }
    }
}

/// 下载到临时目录的附件，只为系统预览。
enum Attachments {
    static let folder = FileManager.default.temporaryDirectory.appendingPathComponent("attachments", isDirectory: true)

    static func write(_ data: Data, id: Int64, name: String) throws -> URL {
        let box = folder.appendingPathComponent("\(id)", isDirectory: true)
        try FileManager.default.createDirectory(at: box, withIntermediateDirectories: true)
        let safe = String(name.replacing(regex: #"[/\\:\x00-\x1f]"#, with: "_").suffix(120)).or("附件")
        let url = box.appendingPathComponent(safe.hasPrefix(".") ? "附件" + safe : safe)
        try data.write(to: url, options: .completeFileProtectionUntilFirstUserAuthentication)
        return url
    }
}
