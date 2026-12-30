import Foundation
import Testing
@testable import UsstCore

private func json(_ text: String) -> JSON { try! JSON(text: text) }
private func object(_ data: Data) -> NSDictionary { try! JSONSerialization.jsonObject(with: data) as! NSDictionary }
private func percent(_ text: String) -> String { text.addingPercentEncoding(withAllowedCharacters: .alphanumerics)! }

@Suite struct RollcallQRTests {
    let n = "\u{10}", sp = "\u{1a}", tilde = "\u{1f}", bang = "\u{1e}"

    /// 真实二维码只编码控制字符和 URL 保留字符。
    func pct(_ text: String) -> String {
        text.unicodeScalars.map { $0.value < 0x20 || "%&# ".unicodeScalars.contains($0) ? String(format: "%%%02X", $0.value) : String($0) }.joined()
    }

    @Test func bareJSON() throws {
        let plain = try #require(RollcallQR(#"{"rollcallId":123,"data":"abc==","courseId":45}"#))
        #expect(plain.rollcallId == 123 && plain.courseId == 45 && plain.data == .string("abc=="))
        let nested = try #require(RollcallQR(#"  {"rollcallId":"777","data":{"k":"v","n":[1,2]}}  "#))
        #expect(nested.rollcallId == 777 && nested.courseId == 0)
        #expect(object(RollcallAnswer.qr(nested.data, device: "dev-1")) == ["data": ["k": "v", "n": [1, 2]], "deviceId": "dev-1"])
        #expect(RollcallQR(#"{"rollcallId":"9"}"#)?.rollcallId == 9 && RollcallQR(#"{"rollcallId":9.0}"#)?.rollcallId == 9)
        for bad in ["9.5", #""abc""#, "0", "-3", "[1]", #"{"a":1}"#] { #expect(RollcallQR(#"{"rollcallId":\#(bad),"data":"x"}"#) == nil, "\(bad)") }
        let empty = try #require(RollcallQR(#"{"rollcallId":5}"#))
        #expect(String(decoding: RollcallAnswer.qr(empty.data, device: "d"), as: UTF8.self) == #"{"deviceId":"d"}"#)
    }

    @Test func urlWithFullJSON() throws {
        let code = try #require(RollcallQR("https://lms.example.edu/j?_p=" + percent(#"{"rollcallId":321,"data":"a+b/c=","courseId":8}"#)))
        #expect(code.rollcallId == 321 && code.courseId == 8 && code.data == .string("a+b/c="))
        #expect(RollcallQR("http://host:8080/j?x=1&_p=" + percent(#"{"rollcallId":11,"data":{"sig":"x"}}"#))?.data?["sig"] == .string("x"))
        #expect(RollcallQR("https://h/j?_p=%7Bbroken&p=" + pct("4~\(n)16!3~hello"))?.rollcallId == 42)
    }

    @Test func compactURL() throws {
        let p = "0~\(n)ya!3~abc\(tilde)def\(bang)ghi!4~\(n)247h"
        let code = try #require(RollcallQR("https://lms.example.edu/j?p=" + pct(p)))
        #expect(code.rollcallId == 98765 && code.courseId == 1234 && code.data == .string("abc~def!ghi"))
        #expect(RollcallQR("https://h/j?p=4~\(n)z!3~a+b%2Bc")?.data == .string("a+b+c"))
        #expect(RollcallQR("https://h/j?p=4~\(n)1!3~" + percent("中文"))?.data == .string("中文"))
        let token = pct("4~\(n)25!3~tok")
        for prefix in ["https://h/scanner-jumper?p=", "/j?p=", "https://h/j?p="] { #expect(RollcallQR(prefix + token)?.rollcallId == 77, "\(prefix)") }
        #expect(RollcallQR("https://h/j?p=" + token + "#frag")?.data == .string("tok"))
        #expect(RollcallQR("https://h/j?p=4~88!3~d")?.rollcallId == 88)
        for bad in ["https://h/other?p=" + token, "https://h/j/extra?p=" + token, "https://h/j", "https://h/j?p="] { #expect(RollcallQR(bad) == nil) }
    }

    @Test func compactValues() {
        let o = RollcallQR.compact("0~\(n)a!1~\(n)-a!2~\(sp)2!8~\(sp)1!a~\(sp)0!7~\(sp)9!zz~raw!!5~\(n)a.5!6~x~ignored!noval!~y")
        #expect(o["courseId"]?.int == 10 && o["activityId"]?.int == -10 && o["activityType"] == .string("classroom-exam"))
        #expect(o["enableGroupRollcall"] == .bool(true) && o["joinCourse"] == .bool(false) && o["action"] == .string("\(sp)9"))
        #expect(o["zz"] == .string("raw") && o["groupSetId"] == .number("10.5") && o["accessCode"] == .string("x") && o["noval"] == nil)
        #expect(RollcallQR.compact("5~\(n)1.z")["groupSetId"] == .number("1.35") && RollcallQR.compact("5~\(n)#")["groupSetId"] == .null)
        #expect(RollcallQR.compact("5~\(n)z#")["groupSetId"] == .number("35") && RollcallQR.compact("!!!") == .empty)
        #expect(RollcallQR.percent("a%zzb%") == "a%zzb%" && RollcallQR.percent("a%2") == "a%2" && RollcallQR.percent("a+b%20c") == "a+b c")
    }

    @Test func garbage() {
        for text in ["", "   ", "hello", "{", "[1,2]", "123", #""str""#, #"{"data":"x"}"#, "https://", "https://h", "http://h/j?p=%", "http://h/j?_p=%E4%B8",
                     "\u{0}\(n)", "https://h/j?p=4~\(n)", "https://h/j?p=4~\(sp)1", String(repeating: "x", count: 10_000), " http://zhuli.whxinna.com/#0000042"] {
            #expect(RollcallQR(text) == nil, "\(text.prefix(40))")
        }
    }
}

@Suite struct RollcallTests {
    let names: [Int64: String] = [10: "A 课", 20: "B 课"]
    let courses = [LearnCourse(id: 10, name: "A 课"), LearnCourse(id: 20, name: "B 课")]
    let a = #"{"rollcall_id":1,"course_id":10,"course_title":"A 课","is_number":true}"#
    let b = #"{"rollcall_id":2,"course_id":20,"rollcall_status":"in_progress","is_radar":true,"use_beacon":true}"#

    func feed(_ replies: [String: Result<String, Error>]) -> RollcallFeed {
        RollcallFeed(fetch: { path in
            guard let key = replies.keys.first(where: { path.hasPrefix($0) }) else { throw ServiceError("404 \(path)") }
            return try JSON(text: #"{"rollcalls":[\#(try replies[key]!.get())]}"#)
        }, today: { Day(2026, 12, 10) })
    }

    @Test func sourcesMerge() async throws {
        let items = try await feed(["/api/radar": .success(a), "/api/timetable_rollcalls?course_ids[]=10&course_ids[]=20&rollcall_date=2026-12-10": .success("\(a),\(b)")])
            .load(courses, scanAll: false, previous: [])
        #expect(Set(items.map(\.id)) == [1, 2] && items.first { $0.id == 1 }?.kind == .number && items.first { $0.id == 2 }?.useBeacon == true)
    }

    @Test func missingSourceKeepsTheRest() async throws {
        #expect(try await feed(["/api/radar": .success(a)]).load(courses, scanAll: false, previous: []).map(\.id) == [1])
        await #expect(throws: ServiceError.self) { try await feed([:]).load(courses, scanAll: false, previous: []) }
    }

    @Test func expiredLoginIsNeverSwallowed() async {
        for key in ["/api/radar", "/api/timetable"] {
            await #expect(throws: SignInRequired.self) {
                var replies: [String: Result<String, Error>] = ["/api/radar": .success(a), "/api/timetable": .success(b)]
                replies[key] = .failure(SignInRequired())
                return try await feed(replies).load(courses, scanAll: false, previous: [])
            }
        }
    }

    @Test func scannedRollcallsAreRechecked() async throws {
        let first = try await feed(["/api/radar": .success(""), "/api/course/20/": .success(b)]).load(courses, scanAll: true, previous: [])
        #expect(first.map(\.id) == [2] && first[0].scanOnly)
        #expect(try await feed(["/api/radar": .success("")]).load(courses, scanAll: false, previous: first).map(\.id) == [2])
        #expect(try await feed(["/api/radar": .success(""), "/api/course/20/": .success("")]).load(courses, scanAll: false, previous: first).isEmpty)
    }

    @Test func beaconStaysUnknownWhenUnsaid() {
        #expect(Rollcall.radar(json(#"{"rollcall_id":1,"use_beacon":false}"#), names: names).useBeacon == false)
        #expect(Rollcall.radar(json(#"{"rollcall_id":1}"#), names: names).useBeacon == nil)
        #expect(Rollcall.beacon(nil, true) == true && Rollcall.beacon(false, nil) == false && Rollcall.beacon(nil, nil) == nil)
        let done = Rollcall.radar(json(#"{"rollcall_id":1,"status":"on_call_fine"}"#), names: names)
        #expect(!done.isLive && done.statusLabel == "已签到")
    }

    @Test func requestBodies() {
        #expect(object(RollcallAnswer.number(" 1234 ", device: "d")) == ["deviceId": "d", "numberCode": "1234"])
        for data in [#""abc""#, #"{"x":[1]}"#, "12", "null"] {
            #expect(String(decoding: RollcallAnswer.qr(try! RawJSON(parsing: data), device: "d"), as: UTF8.self) == #"{"data":\#(data),"deviceId":"d"}"#)
        }
        let body = object(RollcallAnswer.radar(RadarFix(latitude: 31.29, longitude: 121.55, accuracy: 12), device: "d", signal: nil))
        #expect(body["altitude"] is NSNull && body["speed"] is NSNull && body["radarSignal"] == nil && body["accuracy"] as? Double == 12)
        #expect(object(RollcallAnswer.radar(RadarFix(latitude: 1, longitude: 1, accuracy: 0, altitude: 12.5), device: "d", signal: "m,1"))["altitude"] as? Double == 12.5)
    }

    @Test func outcomesNameTheReason() {
        for (code, word) in ["NUMBER_ROLLCALL_WRONG_NUMBER_CODE": "口令", "ROLLCALL_RADAR_OUT_OF_SCOPE": "范围", "RADAR_SIGNAL_INVALID_TIMESTAMP": "时间"] {
            #expect(RollcallAnswer.outcome(400, json(#"{"error_code":"\#(code)"}"#), ok: "ok").message.contains(word))
        }
        #expect(RollcallAnswer.outcome(400, JSON(nil), ok: "ok") == AnswerOutcome(ok: false, message: "签到失败（HTTP 400）"))
        #expect(RollcallAnswer.outcome(200, json(#"{"status":"on_call"}"#), ok: "ok").ok && RollcallAnswer.outcome(200, json(#"{"status":"late"}"#), ok: "ok").message.contains("迟到"))
        #expect(!RollcallAnswer.outcome(200, json(#"{"status":"absent"}"#), ok: "ok").ok)
    }

    @Test func geo() {
        // 公开的天安门样例：WGS-84 (39.907500, 116.391250) → GCJ-02 (39.908903, 116.397493)
        let p = Geo.gcj02(39.9075, 116.39125)
        #expect(abs(p.latitude - 39.908903) < 1e-4 && abs(p.longitude - 116.397493) < 1e-4)
        #expect(Geo.gcj02(40.7, -74).longitude == -74)
    }

    @Test func beaconBroadcast() throws {
        let bytes = Data([0xFF, 0xFF]) + Data("WG9OU1a".utf8)
        let hit = try #require(BeaconHit(manufacturer: bytes, name: nil, at: Date(timeIntervalSince1970: 1)))
        #expect(hit.message == "9OU1a" && hit.rollcallId == 2 * 55 + 1)
        #expect(BeaconHit(manufacturer: Data([0x4C, 0]) + Data("WG9OU1".utf8), name: nil, at: Date()) == nil && BeaconHit(manufacturer: nil, name: "WG9OU1", at: Date()) != nil)
        #expect(hit.signal(device: "dev", user: 7).hasSuffix(",1000") && hit.signal(device: "dev", user: 7).count == 37)
    }
}

@Suite struct LearningDataTests {
    @Test func profileNeedsOneMatchingAccount() throws {
        let marker = "<div data-id='123' id='userId'>"
        func name(_ extra: String) throws -> String { try SchoolProfile.parse(marker + extra, expected: 123).name }
        #expect(try name("<input value='2026000123' id='userName'><span class='top user-name'>林一凡</span>") == "林一凡")
        #expect(try name("<input id='userName' value='Student'><input value='李小明同学' id='realName'>") == "李小明")
        #expect(try name("<span class='user-name'>王小华（2026000123）</span>") == "王小华")
        #expect(try name("<script><input id='userName' value='他人姓名'></script>") == "同学")
        #expect(throws: SignInRequired.self) { try SchoolProfile.parse(marker, expected: 456) }
        for bad in ["<html>maintenance</html>", "<div id='userId' data-id='0'>", "userId=12345"] { #expect(throws: ServiceError.self) { try SchoolProfile.parse(bad, expected: 123) } }
    }

    @Test func text() {
        #expect(Fmt.plain("<p>第一段&nbsp;&amp;lt;</p><ul><li>一</li><li>二</li></ul><script>x</script>") == "第一段 &lt;\n• 一\n• 二")
        #expect(Fmt.courseName("大学物理 (2026-2027-1)-22000123-01") == "大学物理" && Fmt.money(105) == "1.05" && Fmt.money(-5) == "-0.05")
        #expect(Fmt.paragraphs("a<b\n\n&") == "<p>a&lt;b</p><p><br></p><p>&amp;</p>")
        #expect(Fmt.images("<img src='/a.png'><img alt=x src=//c/b.png>", base: "https://s") == ["https://s/a.png", "https://c/b.png"])
        let now = Date(timeIntervalSince1970: 0)
        #expect(Fmt.remaining(now + 90 * 60, now: now) == .init(text: "剩余 1小时30分", urgent: true, overdue: false))
        #expect(Fmt.remaining(now + 26 * 3600, now: now)?.text == "剩余 1天2小时" && Fmt.remaining(now - 60, now: now)?.overdue == true)
    }

    @Test func submissionRules() {
        func can(_ fields: String) -> Bool { Activity(json("{\(fields)}"), course: 1, courseName: "").canSubmitInApp }
        #expect(can(#""id":1"#) && !can(#""is_closed":true"#) && !can(#""submit_by_group":true"#) && !can(#""user_submit_count":1,"is_resubmit_open":false"#))
        #expect(can(#""user_submit_count":1,"non_submit_times":false,"submit_times":2"#) && !can(#""user_submit_count":2,"non_submit_times":false,"submit_times":2"#))
    }

    @Test func onlyTheLoginPageMeansSignedOut() {
        #expect(LoginPage.expired(401, nil) && LoginPage.expired(302, "https://x/login?a=1") && !LoginPage.expired(302, "/home") && !LoginPage.expired(500, nil))
        #expect(LoginPage.isLogin("<html><input type='password'>") && !LoginPage.isLogin("<html>维护中"))
    }
}
