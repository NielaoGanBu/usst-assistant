#if DEBUG
import Foundation

/// 示例数据。启动参数加 -demo 时使用：不登录、不联网、不落盘，也不会碰到任何真实账号和设备。
enum Demo {
    static let day = Day(2026, 12, 11)
    static let now = day.at(Clock(9, 40))
    private static let format = ISO8601DateFormatter()
    static func time(_ hours: Double) -> String { format.string(from: now.addingTimeInterval(hours * 3600)) }

    static var schedule: OfficialSchedule {
        func course(_ name: String, _ teacher: String, _ room: String, _ day: Int, _ from: Int, _ to: Int) -> Course {
            Course(name: name, room: room, teacher: teacher, day: day, startSection: from, endSection: to, weeks: Set(1...16), weeksText: "1-16周", campus: "军工路校区", credit: "3.0", assessment: "考试")
        }
        func exam(_ name: String, _ offset: Int, _ from: Clock, _ to: Clock, _ room: String, _ seat: String) -> Exam {
            Exam(name: name, title: "期末考试", date: day + offset, start: from, end: to, room: room, seat: seat)
        }
        return OfficialSchedule(
            courses: [
                course("高等数学", "陈老师", "第一教学楼 302", 1, 1, 2), course("机械制图", "赵老师", "综合楼 205", 1, 6, 7), course("大学英语", "林老师", "第二教学楼 308", 2, 3, 4),
                course("工程训练", "王老师", "实验中心 102", 2, 8, 9), course("大学物理", "许老师", "第一教学楼 101", 3, 1, 2), course("程序设计基础", "张老师", "基础楼 306", 3, 6, 7),
                course("机械制图", "赵老师", "综合楼 205", 4, 3, 4), course("大学体育", "刘老师", "体育馆", 4, 8, 9), course("高等数学", "陈老师", "第一教学楼 302", 5, 1, 2),
                course("程序设计基础", "张老师", "基础楼 306", 5, 6, 7), course("创新实践", "唐老师", "综合楼 108", 5, 10, 11),
            ],
            termStart: Day(2026, 9, 7), termEnd: Day(2027, 1, 17),
            exams: [exam("高等数学", 25, Clock(9, 0), Clock(11, 0), "第一教学楼 102", "17"), exam("大学物理", 27, Clock(13, 30), Clock(15, 30), "综合楼 202", "06")],
            student: "2600000000", fetchedAt: now.addingTimeInterval(-3600))
    }

    static var grades: [Grade] {
        [("高等数学（上）", 4.0, "91", 4.0), ("机械制图", 3.0, "88", 3.5), ("大学英语", 2.0, "96", 4.5), ("思想道德与法治", 2.5, "82", 3.0)].map {
            Grade(courseId: $0.0, name: $0.0, termKey: "2025-2", termLabel: "2025-2026 第2学期", credit: $0.1, scoreText: $0.2, score: Double($0.2), gpa: $0.3, nature: "必修", examType: "", passed: true)
        }
    }

    struct School: Transport, CookieJar {
        func header(for url: URL) async -> String { "demo=1" }
        func save(_ headers: [String: String], from url: URL) async {}

        func send(_ request: URLRequest) async throws -> Reply {
            let path = request.url!.path, t = Demo.time
            let body: String?
            switch path {
            case "/api/my-semesters": body = #"{"semesters":[{"id":2,"name":"2026-2027 第一学期","is_active":true},{"id":1,"name":"2025-2026 第二学期"}]}"#
            case "/api/my-courses":
                let rows = [("高等数学", "陈老师"), ("机械制图", "赵老师"), ("大学物理", "许老师"), ("程序设计基础", "张老师"), ("工程光学", "唐老师")].enumerated().map { index, item in
                    #"{"id":\#(index + 1),"name":"\#(item.0)","instructors":[{"name":"\#(item.1)"}],"department":{"name":"示例学院"}}"#
                }
                body = #"{"pages":1,"courses":[\#(rows.joined(separator: ","))]}"#
            case "/api/todos":
                body = #"{"todo_list":[{"id":11,"title":"光路分析实验报告","type":"homework","course_id":5,"course_name":"工程光学","end_time":"\#(t(11.98))"},{"id":12,"title":"第四章习题","type":"homework","course_id":3,"course_name":"大学物理","end_time":"\#(t(47.5))"},{"id":13,"title":"期末大作业：学生成绩管理程序","type":"homework","course_id":4,"course_name":"程序设计基础","end_time":"\#(t(24 * 12))"}]}"#
            case "/api/radar/rollcalls": body = #"{"rollcalls":[{"rollcall_id":70,"course_id":5,"course_title":"工程光学","is_number":true,"rollcall_time":"\#(t(-0.1))"}]}"#
            case "/api/timetable_rollcalls": body = #"{"rollcalls":[{"id":71,"course_id":1,"rollcall_status":"finished","status":"on_call_fine","source":"radar","rollcall_time":"\#(t(-1.6))"}]}"#
            case "/api/rollcall/70/answer_number_rollcall": body = #"{"status":"on_call"}"#
            case "/api/courses/5/modules": body = #"{"modules":[{"id":1,"name":"第一章 几何光学","sort":1},{"id":2,"name":"第二章 物理光学","sort":2}]}"#
            case "/api/courses/5/activities":
                body = #"{"activities":[{"id":21,"module_id":1,"type":"material","title":"光的反射与折射","uploads":[{"id":1,"name":"第一讲.pptx","size":4200000}]},{"id":11,"module_id":1,"type":"homework","title":"光路分析实验报告","end_time":"\#(t(11.98))"},{"id":22,"module_id":2,"type":"online_video","title":"干涉现象演示"}]}"#
            case "/api/course/5/my-completeness": body = #"{"study_completeness":62,"completed_result":{"total_activities":13,"total_completed":8}}"#
            case "/api/activities/11":
                body = #"{"id":11,"course_id":5,"type":"homework","title":"光路分析实验报告","end_time":"\#(t(11.98))","data":{"description":"<p>根据课堂实验数据完成报告：</p><ol><li>画出光路图</li><li>计算焦距并分析误差</li></ol>"},"uploads":[{"id":3,"name":"实验报告模板.docx","size":38000}]}"#
            case "/jwglxt/xsxk/zzxkyzb_cxZzxkYzbIndex.html": body = "<html><input type='hidden' id='xkxnm' value='2026'><input type='hidden' id='xkxqm' value='12'></html>"
            case "/jwglxt/xsxk/zzxkyzb_cxZzxkYzbChoosedDisplay.html":
                let rows = [("工程光学", "22000123", "3.5", "唐老师", "星期一第3-4节{1-16周}", "综合楼 205"), ("概率论与数理统计", "22000107", "3.0", "陈老师", "星期二第1-2节{1-16周}", "第一教学楼 302"),
                            ("数据结构", "12003210", "3.0", "张老师", "星期三第6-7节{1-16周}", "基础楼 306"), ("科学技术史", "39000451", "2.0", "林老师", "星期四第10-11节{1-8周}", "第二教学楼 308"),
                            ("大学体育（4）", "27000104", "1.0", "刘老师", "星期五第3-4节{1-16周}", "体育馆")].map {
                    #"{"kch_id":"\#($0.1)","kch":"\#($0.1)","jxbmc":"\#($0.0)-01","kcmc":"\#($0.0)","xf":"\#($0.2)","jsxx":"0001/\#($0.3)/讲师","sksj":"\#($0.4)","jxdd":"\#($0.5)"}"#
                }
                body = "[\(rows.joined(separator: ","))]"
            case "/api/activities/11/students/1/submission_list": body = #"{"list":[]}"#
            default: body = nil
            }
            return Reply(status: body == nil ? 404 : 200, location: nil, body: Data((body ?? "{}").utf8), contentType: "application/json")
        }
    }

    final class Vault: WalletVault {
        var session: WhxinnaSession?, water: [String: String] = [:]
        func readSession() -> WhxinnaSession? { session }
        func writeSession(_ session: WhxinnaSession) throws { self.session = session }
        func clearSession() { session = nil }
        private var recharges: [String: RechargeOrder] = [:]
        func readRecharge(_ owner: String) throws -> RechargeOrder? { recharges[owner] }
        func writeRecharge(_ owner: String, _ order: RechargeOrder?) throws { recharges[owner] = order }
        func readWater(_ owner: String) throws -> String? { water[owner] }
        func replaceWater(_ owner: String, expected: String?, next: String?) throws { water[owner] = next }
    }

    /// 假的支付宝：不打开任何 App，等一会儿就当作用户确认了。
    final class Alipay: AlipayGateway {
        func authorize(_ info: String) async -> AlipayReply {
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            return AlipayReply(status: "9000", result: "success=true&auth_code=demo&user_id=demo")
        }
        func pay(_ order: String) async -> AlipayReply {
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            return AlipayReply(status: "9000")
        }
    }

    /// 假的住理，按现在真实应答的写法：设备只有数字类型，价格来自本人账户，账单不写设备。能完整走一遍核对、开水、停水和结算。
    @MainActor final class Zhuli: @unchecked Sendable {
        private var status = ""
        private var checks = 0
        private var bound = false
        var offline = false
        struct Wire: WhxinnaTransport {
            let owner: Zhuli
            func get(_ url: URL, headers: [String: String]) async throws -> (status: Int, body: Data) { try await owner.reply(url) }
        }
        private var order: String {
            #"{"order_id":"demo","consume_type":"bath","pay_channel":0,"status":"\#(status)","consume_money":\#(status == "finished" ? "1.26" : "0.0")}"#
        }
        private func reply(_ url: URL) async throws -> (status: Int, body: Data) {
            if offline { throw URLError(.networkConnectionLost) }
            let body: String
            switch url.lastPathComponent {
            case "auth_info": body = #""app_name=demo&sign=demo""#
            case "login" where url.path.contains("oauth") && !bound: return (200, Data(#"{"result":false,"err_msg":"not_found","msg":"授权信息未找到"}"#.utf8))
            case "login":
                body = #"{"platform_token":"demo","user_info":{"id":"demo","staff_id":"demo","staff_groupid":"demo"},"project_info":{"server_addr":"https://demo.invalid","server_appid":"demo","project_id":"demo","projectname":"示例校区","session_secret":"demo"}}"#
            case "auth_by_code", "auth_by_password": bound = true; body = "{}"
            case "get_auth_code": body = "{}"
            case "list_recharge_quota": body = #"[{"id":"a","quota":10,"gift":0},{"id":"b","quota":20,"gift":1},{"id":"c","quota":50,"gift":3},{"id":"d","quota":100,"gift":8}]"#
            case "createorder": checks = 0; body = #"{"order_id":"demo","out_trade_no":"demo","order_content":"demo"}"#
            case "get_order_by_out_trade_no": checks += 1; body = #"{"out_trade_no":"demo","trade_status":"\#(checks > 2 ? "TRADE_SUCCESS" : "WAIT_BUYER_PAY")"}"#
            case "get_staff_consumeing": body = status == "consuming" ? "[\(order)]" : "[]"
            case "query_pending_order": body = #"{"orders":[]}"#
            case "get_by_id", "collect_gprs_device_status", "refresh_device_status":
                body = #"{"device_id":"0000042","device_name":"3 号淋浴间","building_name":"第三学生公寓","floor_name":"2 层","project_id":"demo","device_type":0,"group_id":1001,"status":0,"net_type":64,"net_module":"4,1","primary_consume_net_type":1,"consume_status":1}"#
            case "get_user_detail_by_id":
                body = #"{"id":"demo","balance":"26.8000","cash_coupon_count":1,"ChargeRules":[{"device_type":0,"device_group_id":1001,"charge_option":"metering","charge_money":3.0,"charge_units":[{"price":0.055,"value":1}]}]}"#
            case "query_pay_method": body = #"{"pay_methods":[{"name":"balance"}]}"#
            case "create_order": status = "consuming"; body = #"{"order_id":"demo","status":"consuming"}"#
            case "remote_end_order": status = "finished"; body = "{}"
            case "get_bill_detail_by_id": body = order
            case "wallet": body = #"{"balance_fen":2480,"gift_balance_fen":200}"#
            default: body = "[]"
            }
            return (200, Data(#"{"result":true,"data":\#(body)}"#.utf8))
        }
    }
    @MainActor static let zhuli = Zhuli()

    @MainActor static func account(signedIn: Bool = true) -> WhxinnaAccount {
        let vault = Vault(), wire = Zhuli.Wire(owner: zhuli)
        if signedIn {
            vault.session = WhxinnaSession(token: "demo", user: WhxinnaUser(id: "demo", staffId: "demo", staffGroupId: "demo"),
                                           project: WhxinnaProject(serverAddr: "https://demo.invalid", serverAppid: "demo", name: "示例校区", projectId: "demo", sessionSecret: "demo"))
        }
        return WhxinnaAccount(api: WhxinnaAPI(reads: wire, commands: wire), vault: vault)
    }
}

extension AppModel {
    static func demo(empty: Bool = false, wallet: Bool = true) -> AppModel {
        let saved = Snapshot(profile: StudentProfile(id: 1, name: "林一凡"), official: Demo.schedule, grades: Demo.grades,
                             dorm: DormSnapshot(values: DormReadings(lightMoney: "25.60", lightPower: "41.20", acMoney: "58.30", acPower: "93.90"), checkedAt: Demo.now.addingTimeInterval(-7200)))
        let school = Demo.School()
        return AppModel(transport: school, cookies: school, jar: nil, account: Demo.account(signedIn: wallet), store: LocalStore(nil), alipay: Demo.Alipay(), demo: empty ? nil : saved, now: Demo.now)
    }
}
#endif
