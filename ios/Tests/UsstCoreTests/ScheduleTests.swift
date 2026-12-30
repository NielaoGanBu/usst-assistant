import Foundation
import Testing
@testable import UsstCore

private func json(_ text: String) -> JSON { try! JSON(text: text) }

@Suite struct ScheduleTests {
    /// 2026-09-07 是周一。
    let start = Day(2026, 9, 7)
    func course(_ name: String, _ day: Int, _ from: Int, _ to: Int, weeks: Set<Int> = Set(1...16)) -> Course {
        Course(name: name, room: "一教 101", day: day, startSection: from, endSection: to, weeks: weeks)
    }
    func schedule(_ courses: [Course], personal: PersonalSchedule = .init(), calendar: SchoolCalendar = .empty) -> Schedule {
        Schedule(official: OfficialSchedule(courses: courses, termStart: start), personal: personal, calendar: calendar)
    }

    @Test func dates() {
        #expect(start.weekday == 1 && start.iso == "2026-09-07" && Day("2026-02-30") == nil && Day("2028-02-29")?.weekday == 2)
        #expect((start + 30).iso == "2026-10-07" && Day(1970, 1, 1).number == 0)
        // 无论手机在哪个时区，都按北京时间划分日期
        #expect(Day(Date(timeIntervalSince1970: 16 * 3600)).iso == "1970-01-02" && Clock(Date(timeIntervalSince1970: 0)).text == "08:00")
        #expect(start.at(Clock(8, 0)).timeIntervalSince1970 == Double(start.number * 86_400))
    }

    @Test func weeksAndNext() throws {
        let s = schedule([course("高数", 1, 1, 2), course("物理", 3, 6, 7, weeks: [2])])
        #expect(s.week(of: start) == 1 && s.week(of: start + 7) == 2 && s.week(of: start + (-1)) == 0 && s.date(week: 2, day: 3) == start + 9)
        #expect(s.slots(on: start).map(\.timeText) == ["08:00–09:25"] && s.slots(on: start + 2).isEmpty)
        #expect(s.live(at: start.at(Clock(8, 30)))?.course.name == "高数" && s.live(at: start.at(Clock(9, 25))) == nil)
        #expect(s.next(after: start.at(Clock(8, 0)))?.date == start + 7)
        #expect(s.next(after: (start + 8).at(Clock(8, 0)))?.course.name == "物理" && s.displayWeek(start + 5) == 2)
    }

    @Test func holidaysAndMakeup() throws {
        let calendar = SchoolCalendar.merge(school: Data(#"{"days":{"2026-09-14":{"off":true,"name":"放假"},"2026-09-19":{"as":"2026-09-14"},"2026-09-21":{"off":true}}}"#.utf8),
                                            mine: Data(#"{"days":{"2026-09-21":{"normal":true}}}"#.utf8))
        let s = schedule([course("高数", 1, 1, 2)], calendar: calendar)
        #expect(s.slots(on: start + 7).isEmpty && s.slots(on: start + 12).map(\.week) == [2] && s.slots(on: start + 14).count == 1)
        #expect(s.next(after: (start + 7).at(Clock(0, 0)))?.date == start + 12)
        let week = s.weekView(2)
        #expect(week.columns == 7 && week.offDays == [1: "放假"] && week.makeupDays[6] == start + 7)
        #expect(week.items.contains { $0.column == 1 && $0.cancelled } && week.items.contains { $0.column == 6 && $0.makeup && !$0.cancelled })
    }

    @Test func overridesFollowOneSession() {
        let math = course("高数", 1, 1, 2)
        var mine = PersonalSchedule()
        mine.overrides[Schedule.occurrenceKey(math, 1)] = SessionOverride(room: "二教 202", day: 2, startSection: 3, endSection: 4)
        mine.overrides[Schedule.occurrenceKey(math, 2)] = SessionOverride(cancelled: true)
        mine.mustAll["高数"] = "点名"
        let s = schedule([math], personal: mine)
        #expect(s.slots(on: start).isEmpty && s.slots(on: start + 1).first?.course.room == "二教 202" && s.slots(on: start + 7).isEmpty && s.slots(on: start + 14).count == 1)
        #expect(s.slots(on: start + 1).first.map(s.must) == "点名")
        #expect(s.conflicts(course("新课", 1, 2, 3)).map(\.name) == ["高数"] && s.conflicts(course("新课", 1, 3, 4)).isEmpty)
    }

    @Test func bundledCalendarIsReadable() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../UsstAssistant/Resources/calendar.json")
        #expect(!SchoolCalendar.merge(school: try Data(contentsOf: file), mine: nil).entries.isEmpty)
    }
}

@Suite struct AcademicTests {
    @Test func weekText() {
        #expect(AcademicData.weeks("1-5周(单),8周,10-12周(双)") == [1, 3, 5, 8, 10, 12] && AcademicData.weeks("第三周").isEmpty && AcademicData.weeks("9-3周").isEmpty)
    }

    @Test func courses() throws {
        let raw = json(#"{"kbList":[{"xh":"26001","kcmc":"高等数学","xqj":"1","jcs":"1-2","zcd":"1-16周","cdmc":"一教101","xm":"陈","xqh_id":"1"},{"xh":"26001","kcmc":"坏行","xqj":"9","jcs":"1"}],"sjkList":[{"qtkcgs":"军训 1-2周"}]}"#)
        let list = try AcademicData.courses(raw)
        #expect(list.count == 1 && list[0].weeks.count == 16 && list[0].endSection == 2)
        #expect(try AcademicData.account(raw) == "26001" && AcademicData.extra(raw) == ["军训 1-2周"] && AcademicData.campus(raw) == "1")
        #expect(throws: ServiceError.self) { try AcademicData.courses(json("{}")) }
        #expect(throws: ServiceError.self) { try AcademicData.courses(json(#"{"kbList":[{"a":1}]}"#)) }
        #expect(throws: ServiceError.self) { try AcademicData.account(json(#"{"xsxx":{"XH":"1"},"kbList":[{"xh":"2"}]}"#)) }
    }

    @Test func calendarExamsGrades() throws {
        let term = Term.current(Day(2026, 12, 25))
        let dates = AcademicData.calendar("2026-2027学年1学期(2026-09-07至2027-01-17)", term: term)
        #expect(term.code == "3" && dates?.start == Day(2026, 9, 7) && AcademicData.calendar("2026-2027学年2学期(2027-02-22至2027-07-01)", term: term) == nil)
        let exams = try AcademicData.exams([json(#"{"kcmc":"物理","kssj":"未安排"}"#), json(#"{"kcmc":"高数","kssj":"2027-01-05(9:00-11:00)","zwh":"时间未放开"}"#)])
        #expect(exams.map(\.name) == ["高数", "物理"] && exams[0].end == Clock(11, 0) && exams[0].seat.isEmpty && exams[1].date == nil)
        let grades = try AcademicData.grades([json(#"{"kcmc":"高数","xnm":"2026","xqm":"3","cj":"91","xf":"4.0"}"#), json(#"{"kcmc":"体育","xnm":"2026","xqm":"3","cj":"不及格","xf":"1"}"#)])
        #expect(grades[0].gpa == 4.0 && grades[0].termLabel == "2026-2027 第1学期" && !grades[1].passed)
        #expect(Grade.summarize(grades) == .init(credits: 5, passed: 4, gpa: 3.2, count: 2))
    }

    @Test func dorm() throws {
        func reply(_ body: String, status: Int = 200) -> Reply { Reply(status: status, location: nil, body: Data(body.utf8), contentType: "application/json; charset=utf-8") }
        let good = #"{"Status":200,"Success":true,"Data":{"StudentId":"26001","SurplusZMMoney":"25.60元","SurplusZM":"41.2 度","SurplusKTMoney":"未知"}}"#
        #expect(try DormElectricity.parse(reply(good), student: "26001").values == DormReadings(lightMoney: "25.60", lightPower: "41.2"))
        #expect(throws: DormProblem.accountMismatch) { try DormElectricity.parse(reply(good), student: "26002") }
        #expect(throws: DormProblem.signIn) { try DormElectricity.parse(reply(#"{"Status":999}"#), student: "26001") }
        #expect(throws: DormProblem.invalidResponse) { try DormElectricity.parse(reply("<html>"), student: "26001") }
    }
}

@Suite struct PortalTests {
    final class Script: Transport, CookieJar, @unchecked Sendable {
        var replies: [String: [Reply]] = [:]
        var sent: [URLRequest] = []
        func on(_ url: String, _ status: Int, _ location: String? = nil, _ body: String = "") { replies[url, default: []].append(Reply(status: status, location: location, body: Data(body.utf8))) }
        func send(_ request: URLRequest) async throws -> Reply {
            sent.append(request)
            let key = request.url!.absoluteString
            guard var queue = replies[key], !queue.isEmpty else { throw ServiceError("没有准备 \(key)") }
            defer { replies[key] = queue }
            return queue.removeFirst()
        }
        func header(for url: URL) async -> String { "host=\(url.host!)" }
        func save(_ headers: [String: String], from url: URL) async {}
        var forgotten: [String] = []
        func forget(host: String) async { forgotten.append(host) }
    }

    @Test func trustedAddresses() {
        for good in ["https://jwgl.usst.edu.cn/a", "https://1906.usst.edu.cn:8600/auth/realms/usst/x"] { #expect(SchoolPortal.trusted(good)) }
        for bad in ["http://jwgl.usst.edu.cn", "https://jwgl.usst.edu.cn.evil.com", "https://a@jwgl.usst.edu.cn", "https://jwgl.usst.edu.cn:8443", "https://1906.usst.edu.cn:8600/x"] {
            #expect(!SchoolPortal.trusted(bad), "\(bad)")
        }
        #expect(SchoolPortal.navigation("http://ehall.usst.edu.cn/x?t=a%2Fb") == "https://ehall.usst.edu.cn/x?t=a%2Fb" && SchoolPortal.navigation("http://evil.com/") == nil)
    }

    @Test func resumeCarriesEachSitesOwnCookies() async throws {
        let s = Script(), portal = SchoolPortal(transport: s, cookies: s)
        s.on("https://jwgl.usst.edu.cn/sso/jziotlogin", 302, "https://ids6.usst.edu.cn/authserver/login?a=1")
        s.on("https://ids6.usst.edu.cn/authserver/login?a=1", 302, "http://jwgl.usst.edu.cn/home?ticket=ST")
        s.on("https://jwgl.usst.edu.cn/home?ticket=ST", 200, nil, "<html>首页")
        #expect(try await portal.resume(.academic))
        #expect(s.sent.map { $0.value(forHTTPHeaderField: "Cookie") } == ["host=jwgl.usst.edu.cn", "host=ids6.usst.edu.cn", "host=jwgl.usst.edu.cn"])
    }

    @Test func loginPagesAndForeignHostsStop() async {
        for (status, location, body) in [(200, nil, "<form id='casLoginForm'>"), (302, "https://evil.com/", ""), (302, "https://jwgl.usst.edu.cn/sso/jziotlogin", "")] as [(Int, String?, String)] {
            let s = Script(), portal = SchoolPortal(transport: s, cookies: s)
            s.on("https://jwgl.usst.edu.cn/sso/jziotlogin", status, location, body)
            await #expect(throws: SignInRequired.self) { try await portal.resume(.academic) }
            #expect(s.sent.count == 1)
        }
    }

    @Test func cookieRules() {
        func cookie(_ name: String, domain: String, path: String = "/", secure: Bool = false) -> HTTPCookie {
            var p: [HTTPCookiePropertyKey: Any] = [.name: name, .value: "1", .domain: domain, .path: path]
            if secure { p[.secure] = "TRUE" }
            return HTTPCookie(properties: p)!
        }
        let all = [cookie("a", domain: "jwgl.usst.edu.cn"), cookie("b", domain: ".usst.edu.cn", secure: true), cookie("c", domain: "jwgl.usst.edu.cn", path: "/jwglxt"), cookie("d", domain: "ids6.usst.edu.cn")]
        #expect(CookieRules.header(all, for: URL(string: "https://jwgl.usst.edu.cn/jwglxt/x")!) == "c=1; a=1; b=1")
        #expect(CookieRules.header(all, for: URL(string: "http://jwgl.usst.edu.cn/jwglxtother")!) == "a=1")
    }

    @Test func cookieShelfFollowsServerReplies() {
        let url = URL(string: "https://jwgl.usst.edu.cn/sso/jziotlogin")!, page = URL(string: "https://jwgl.usst.edu.cn/jwglxt/x")!
        var shelf = CookieShelf()
        let untouched = shelf.absorb(["Location": "/"], from: url)
        #expect(!untouched)
        // URLSession 会把多条 Set-Cookie 合成一行，过期时间里还带逗号。
        shelf.absorb(["Set-Cookie": "route=1; path=/, JSESSIONID=A; Path=/jwglxt; HttpOnly, keep=2; Domain=.usst.edu.cn; Path=/; Expires=Wed, 01 Jan 2098 00:00:00 GMT"], from: url)
        #expect(shelf.header(for: page) == "JSESSIONID=A; route=1; keep=2")

        // 同名的要替换，不能一次发出两个会话；服务器让它过期就删掉。
        shelf.absorb(["set-cookie": "JSESSIONID=B; Path=/jwglxt"], from: url)
        #expect(shelf.header(for: page) == "JSESSIONID=B; route=1; keep=2")
        shelf.absorb(["Set-Cookie": "route=; path=/; Max-Age=0"], from: url)
        #expect(shelf.header(for: page) == "JSESSIONID=B; keep=2")

        #expect(CookieShelf(data: shelf.data).header(for: page) == "JSESSIONID=B; keep=2")
        #expect(CookieShelf(data: Data("x".utf8)).cookies.isEmpty)
    }

    @Test func cookieShelfKeepsOnlySchoolCookies() {
        func cookie(_ domain: String) -> HTTPCookie { HTTPCookie(properties: [.name: "a", .value: "1", .domain: domain, .path: "/"])! }
        var shelf = CookieShelf()
        shelf.replace(with: [cookie("jwgl.usst.edu.cn"), cookie(".usst.edu.cn"), cookie("evilusst.edu.cn"), cookie("example.com")])
        #expect(shelf.cookies.map(\.domain) == ["jwgl.usst.edu.cn", ".usst.edu.cn"])
    }
}
