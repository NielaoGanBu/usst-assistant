import Foundation
import Testing
@testable import UsstCore

@Suite struct RosterTests {
    final class School: Transport, CookieJar, @unchecked Sendable {
        var page: String, list: () throws -> Reply, forms: [[String: String]] = []
        init(_ page: String, _ list: @escaping () throws -> Reply) { self.page = page; self.list = list }
        func header(for url: URL) async -> String { "synthetic=1" }
        func save(_ headers: [String: String], from url: URL) async {}
        func send(_ request: URLRequest) async throws -> Reply {
            let url = request.url!.absoluteString
            if url == SchoolPortal.jwgl + OfficialRoster.page {
                #expect(request.httpMethod == "GET" && request.httpBody == nil)
                return Reply(status: 200, location: nil, body: Data(page.utf8))
            }
            #expect(url == SchoolPortal.jwgl + OfficialRoster.list && request.httpMethod == "POST")
            let body = String(decoding: request.httpBody!, as: UTF8.self)
            forms.append(Dictionary(uniqueKeysWithValues: body.split(separator: "&").map { pair in
                let sides = pair.split(separator: "=", omittingEmptySubsequences: false).map { String($0).removingPercentEncoding! }
                return (sides[0], sides[1])
            }))
            return try list()
        }
    }

    static func inputs(_ values: [(String, String)]) -> String {
        "<html>" + values.map { #"<input type="hidden" id="\#($0.0)" name="\#($0.0)" value="\#($0.1)"/>"# }.joined() + "</html>"
    }
    let page = inputs([("xkxnm", "2026"), ("xkxqm", "12"), ("iskxk", "1"), ("jg_id_1", "07"), ("zyh_id", ""), ("firstZyhId", "0702"), ("firstNjdmId", "2024"),
                       ("njdm_id", "2024"), ("bh_id", "24070201"), ("xkly", "0"), ("sfyzm", "1"), ("xkxnm", "2026")])
    let rows = #"""
        [{"kch_id":"A","t_kch_id":"A","kch":"22000123","jxb_id":"J1","jxbmc":"工程光学-01","kcmc":"工程光学","xf":"3.5","jsxx":"04321/林老师/教授;04322/杨老师/讲师",
          "sksj":"星期一第3-4节{1-16周}<br/>星期三第1-2节{1-8周}","jxdd":"一教101<br/>二教202","sxbj":"1","extra":{"x":[1]}},
         {"kch_id":"A","kch":"22000123","jxb_id":"J2","jxbmc":"工程光学-02","kcmc":"工程光学","xf":3.5,"jsxx":null,"sksj":null,"jxdd":null},
         {"kch_id":"B","kch":"GE1","jxb_id":"J3","jxbmc":"科学史-01","kcmc":"科学史","xf":"2.0"}]
        """#
    func ok(_ body: String) -> Reply { Reply(status: 200, location: nil, body: Data(body.utf8)) }
    func read(_ school: School) async throws -> OfficialRoster { try await OfficialRoster.read(SchoolPortal(transport: school, cookies: school)) }

    @Test func readsWithTheSameFieldsAsTheSchoolPage() async throws {
        let school = School(page) { [rows] in Reply(status: 200, location: nil, body: Data(rows.utf8)) }
        let roster = try await read(school)
        #expect(school.forms == [["jg_id": "07", "zyh_id": "0702", "njdm_id": "2024", "bh_id": "24070201", "xkly": "0", "xkxnm": "2026", "xkxqm": "12"]])
        #expect(roster.open && roster.chosen.map(\.name) == ["工程光学", "工程光学", "科学史"])
        let first = roster.chosen[0]
        #expect(first.className == "工程光学-01" && first.teacher == "林老师、杨老师" && first.room == "一教101 二教202")
        #expect(first.time == "星期一第3-4节{1-16周} 星期三第1-2节{1-8周}")
        // 同一门课只计一次学分。
        #expect(roster.credits == 550 && OfficialRoster.format(550) == "5.5")
    }

    @Test func closedOrOtherTermPageQueriesTheTargetTermOnly() async throws {
        for html in ["<html>当前不属于选课阶段</html>", page.replacingOccurrences(of: "2026", with: "2025"),
                     Self.inputs([("xkxnm", "2026"), ("xkxqm", "3"), ("iskxk", "1"), ("zyh_id", "X")])] {
            let school = School(html) { Reply(status: 200, location: nil, body: Data("null".utf8)) }
            let roster = try await read(school)
            #expect(school.forms == [["xkxnm": "2026", "xkxqm": "12"]] && roster.chosen.isEmpty && !roster.open)
        }
    }

    @Test func failuresAreNeverShownAsAnEmptyList() async {
        func failure(_ html: String? = nil, _ reply: @escaping () throws -> Reply) async -> OfficialRoster.Failure? {
            do { _ = try await read(School(html ?? page, reply)); return nil } catch { return error as? OfficialRoster.Failure }
        }
        #expect(await failure { Reply(status: 901, location: nil, body: Data()) }?.code == "XK-LIST-LOGIN")
        #expect(await failure { Reply(status: 302, location: "/jwglxt/xtgl/login_slogin.html", body: Data()) }?.needsLogin == true)
        #expect(await failure { Reply(status: 500, location: nil, body: Data()) }?.code == "XK-LIST-HTTP500")
        #expect(await failure { throw URLError(.timedOut) }?.code == "XK-LIST-NET")
        for (body, code) in [("0", "PERMISSION"), ("<html>出错了</html>", "CHALLENGE"), (#"{"flag":"0"}"#, "DATA"), ("[{}]", "DATA"), ("[1]", "DATA")] {
            #expect(await failure { ok(body) }?.code == "XK-LIST-\(code)")
        }
        #expect(await failure(#"<form id="casLoginForm"><input type="password"></form>"#) { ok(rows) }?.code == "XK-PAGE-LOGIN")
    }
}
