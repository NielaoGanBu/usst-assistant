import CryptoKit
import Foundation

enum RollcallKind: String, Codable {
    case number, qr, selfRegistration, radar, manual
    var label: String {
        switch self {
        case .number: return "数字点名"
        case .qr: return "二维码点名"
        case .selfRegistration: return "自主点名"
        case .radar: return "雷达点名"
        case .manual: return "老师点名"
        }
    }
}

struct Rollcall: Equatable, Hashable, Identifiable {
    enum Bucket { case onCall, late, leave, absent, inProgress, other }

    var id: Int64
    var courseId: Int64
    var courseName: String
    var title: String
    var kind: RollcallKind
    var status: String
    var studentStatus = ""
    var sessionStatus = ""
    var detail = ""
    var startText = ""
    /// nil 表示服务端没说要不要蓝牙，不能默认成不需要。
    var useBeacon: Bool?
    /// 只有逐课扫描发现了它，下一轮要定向复查。
    var scanOnly = false

    var start: Date? { Fmt.date(startText) }
    var isLive: Bool { bucket == .inProgress }

    var bucket: Bucket {
        let raw = status.lowercased(), student = studentStatus.lowercased()
        if raw == "in_progress" || (sessionStatus.lowercased() == "in_progress" && student != "on_call" && ["", "absent"].contains(raw)) { return .inProgress }
        switch raw {
        case "on_call_arrive_late", "on_call_leave_early", "on_call_arrive_late_leave_early", "late": return .late
        case "on_call_fine", "on_call", "attended": return .onCall
        case "absent", "not_attended": return .absent
        default:
            if raw == "leave" || raw.hasSuffix("_leave") { return .leave }
            switch student {
            case "on_call": return .onCall
            case "on_leave": return .leave
            case "absent": return .absent
            default: return .other
            }
        }
    }

    var statusLabel: String {
        let labels = ["on_call": "已签到", "on_call_fine": "已签到", "attended": "已签到", "on_call_arrive_late": "迟到", "late": "迟到",
                      "on_call_leave_early": "早退", "on_call_arrive_late_leave_early": "迟到且早退", "absent": "缺勤", "not_attended": "缺勤",
                      "personal_leave": "事假", "sick_leave": "病假", "public_leave": "公假", "physiological_leave": "生理假",
                      "funeral_leave": "丧假", "mental_health_leave": "心理假", "leave": "请假", "in_progress": "进行中", "finished": "已结束", "other": "其他"]
        let key = status.lowercased()
        let label = labels[key] ?? labels[key.replacing(regex: "^on_", with: "")] ?? status.or("未知")
        return detail.or(label)
    }

    // MARK: 解析

    /// 进行中列表的类型：雷达、数字、自主，其余都按二维码处理。
    static func ongoingKind(_ json: JSON) -> RollcallKind {
        if json["is_radar"].bool == true { return .radar }
        if json["is_number"].bool == true { return .number }
        return json.text("type").lowercased() == "self_registration" ? .selfRegistration : .qr
    }

    static func historyKind(_ json: JSON) -> RollcallKind {
        let source = json.text("source").lowercased(), type = json.text("type").lowercased()
        if source == "manual" { return .manual }
        if json["is_radar"].bool == true || source == "radar" || type == "radar" { return .radar }
        if json["is_number"].bool == true || source == "number" || type == "number" { return .number }
        return source == "self_registration" || type == "self_registration" ? .selfRegistration : .qr
    }

    private static let answered: Set = ["on_call_fine", "on_call", "on_call_arrive_late", "on_call_leave_early", "on_call_arrive_late_leave_early", "attended"]

    private static func identifier(_ json: JSON) -> Int64 {
        if let id = json["rollcall_id"].int64, id > 0 { return id }
        return json["id"].int64 ?? 0
    }

    static func radar(_ json: JSON, names: [Int64: String]) -> Rollcall {
        let course = json["course_id"].int64 ?? json["courseId"].int64 ?? 0
        let status = json.text("status"), done = answered.contains(status.lowercased())
        return Rollcall(id: identifier(json), courseId: course, courseName: Fmt.courseName(json.text("course_title")).or(names[course] ?? ""),
                        title: json.text("title"), kind: ongoingKind(json), status: done ? status : "in_progress",
                        studentStatus: done ? "on_call" : "absent", sessionStatus: "in_progress",
                        startText: json.text("rollcall_time", "created_at"), useBeacon: json["use_beacon"].bool)
    }

    static func record(_ json: JSON, course: Int64, name: String, ongoing: Bool = false) -> Rollcall {
        let session = json.text("rollcall_status").or(ongoing ? "in_progress" : "")
        let student = json.text("student_status"), raw = json.text("status")
        let status: String
        if session == "in_progress", student != "on_call", ["", "absent", "in_progress"].contains(raw) { status = "in_progress" }
        else if !["", "finished", "in_progress"].contains(raw) { status = raw }
        else { status = student.or(raw).or("unknown") }
        return Rollcall(id: identifier(json), courseId: course, courseName: name, title: json.text("title"),
                        kind: ongoing ? ongoingKind(json) : historyKind(json), status: status, studentStatus: student, sessionStatus: session,
                        detail: json.text("student_status_detail"), startText: json.text("rollcall_time", "created_at"), useBeacon: json["use_beacon"].bool)
    }

    static func beacon(_ a: Bool?, _ b: Bool?) -> Bool? { a == true || b == true ? true : a == false || b == false ? false : nil }

    func filled(from other: Rollcall) -> Rollcall {
        var item = self
        if item.courseId <= 0 { item.courseId = other.courseId }
        item.courseName = courseName.or(other.courseName)
        item.title = title.or(other.title)
        item.startText = startText.or(other.startText)
        item.useBeacon = Self.beacon(useBeacon, other.useBeacon)
        return item
    }

    static func sorted(_ items: some Sequence<Rollcall>) -> [Rollcall] {
        items.sorted { a, b in
            if a.isLive != b.isLive { return a.isLive }
            return a.startText == b.startText ? a.id > b.id : a.startText > b.startText
        }
    }
}

/// 今日点名：主接口先出结果，课表接口和逐课扫描只做补充。任何一路提示登录失效都立即停止。
struct RollcallFeed: Sendable {
    let fetch: @Sendable (String) async throws -> JSON
    var today: @Sendable () -> Day = { Day(Date()) }

    private enum Source { case radar, timetable, scan }
    private struct Batch { let source: Source; let items: [Rollcall]?; var error: Error?; var failed = Set<Int64>() }

    func load(_ courses: [LearnCourse], scanAll: Bool, previous: [Rollcall]) async throws -> [Rollcall] {
        let names = Dictionary(courses.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        let targets = scanAll ? courses : previous.filter { $0.scanOnly && $0.courseId > 0 && $0.isLive }.distinct(by: \.courseId)
            .map { item in courses.first { $0.id == item.courseId } ?? LearnCourse(id: item.courseId, name: item.courseName) }
        let date = today().iso
        let batches = try await withThrowingTaskGroup(of: Batch.self) { group in
            group.addTask {
                try await attempt(.radar) { try rows(try await fetch("/api/radar/rollcalls?api_version=1.1.0")).map { Rollcall.radar($0, names: names) } }
            }
            if !courses.isEmpty {
                let query = courses.map { "course_ids[]=\($0.id)&" }.joined() + "rollcall_date=\(date)"
                group.addTask {
                    try await attempt(.timetable) {
                        try rows(try await fetch("/api/timetable_rollcalls?\(query)")).map { row in
                            let course = row["course_id"].int64 ?? row["courseId"].int64 ?? 0
                            return Rollcall.record(row, course: course, name: names[course] ?? "")
                        }
                    }
                }
            }
            if !targets.isEmpty { group.addTask { try await scan(targets) } }
            var out: [Source: Batch] = [:]
            for try await batch in group { out[batch.source] = batch }
            return out
        }
        guard batches.values.contains(where: { $0.items != nil }) else {
            throw batches[.radar]?.error ?? ServiceError("刷新点名失败")
        }
        let failed = batches[.scan]?.failed ?? []
        return Self.combine(radar: batches[.radar]?.items, scan: batches[.scan]?.items, timetable: batches[.timetable]?.items, previous: previous,
                            keepPrevious: batches[.radar]?.items == nil, failed: failed, confirmed: Set(targets.map(\.id)).subtracting(failed))
    }

    private func attempt(_ source: Source, _ work: () async throws -> [Rollcall]) async throws -> Batch {
        do {
            let items = try await work()
            let valid = items.filter { $0.id > 0 }
            if !items.isEmpty, valid.isEmpty { throw ServiceError("点名记录缺少有效编号") }
            return Batch(source: source, items: valid)
        } catch let error where error is SignInRequired || error is CancellationError { throw error } catch {
            try Task.checkCancellation()
            return Batch(source: source, items: nil, error: error)
        }
    }

    private func rows(_ json: JSON) throws -> [JSON] { try LearningAPI.rows(json, "rollcalls") }

    /// 逐课扫描，同时最多 6 个请求。
    private func scan(_ courses: [LearnCourse]) async throws -> Batch {
        try await withThrowingTaskGroup(of: (Int64, [Rollcall]?).self) { group in
            var waiting = courses[...], found: [Rollcall] = [], failed = Set<Int64>()
            func next() {
                guard let course = waiting.popFirst() else { return }
                group.addTask {
                    let batch = try await attempt(.scan) {
                        try rows(try await fetch("/api/course/\(course.id)/student-onprogress-rollcalls"))
                            .map { Rollcall.record($0, course: course.id, name: course.name, ongoing: true) }
                    }
                    return (course.id, batch.items)
                }
            }
            for _ in 0..<6 { next() }
            while let (course, items) = try await group.next() {
                if let items { found += items } else { failed.insert(course) }
                next()
            }
            return Batch(source: .scan, items: failed.count == courses.count ? nil : found, failed: failed)
        }
    }

    /// 主接口优先，其次逐课扫描，最后课表；没问到结果的旧条目保留，不误删正在进行的点名。
    static func combine(radar: [Rollcall]?, scan: [Rollcall]?, timetable: [Rollcall]?, previous: [Rollcall],
                        keepPrevious: Bool, failed: Set<Int64> = [], confirmed: Set<Int64> = []) -> [Rollcall] {
        var round: [Int64: Rollcall] = [:]
        for source in [timetable, scan, radar] {
            for item in source ?? [] { round[item.id] = round[item.id].map(item.filled) ?? item }
        }
        let others = Set((radar ?? []).map(\.id)).union((timetable ?? []).map(\.id)), scanned = Set((scan ?? []).map(\.id))
        let old = Dictionary(previous.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for id in round.keys {
            round[id]!.scanOnly = scanned.contains(id) && !others.contains(id)
            if round[id]!.useBeacon == nil { round[id]!.useBeacon = old[id]?.useBeacon }
        }
        for item in previous where round[item.id] == nil {
            let gone = item.scanOnly && confirmed.contains(item.courseId)
            if (keepPrevious && !gone) || (item.scanOnly && item.isLive && failed.contains(item.courseId)) { round[item.id] = item }
        }
        return Rollcall.sorted(round.values)
    }
}

// MARK: 签到请求

struct RadarFix: Equatable {
    var latitude: Double, longitude: Double, accuracy: Double
    var altitude: Double?, altitudeAccuracy: Double?, heading: Double?, speed: Double?
}

struct AnswerOutcome: Equatable { var ok: Bool; var message: String }

enum RollcallAnswer {
    static func number(_ code: String, device: String) -> Data { JSON.encode(["deviceId": device, "numberCode": code.trimmed]) }
    static func own(device: String) -> Data { JSON.encode(["deviceId": device]) }

    /// 二维码里的 data 原样回传：字符串、对象、数字和显式 null 都不改写，缺失就不写。
    static func qr(_ data: RawJSON?, device: String) -> Data {
        var fields: [RawJSON.Field] = []
        if let data { fields.append(.init(key: "data", value: data)) }
        fields.append(.init(key: "deviceId", value: .string(device)))
        return Data(RawJSON.object(fields).json.utf8)
    }

    static func radar(_ fix: RadarFix, device: String, signal: String?) -> Data {
        let point = Geo.gcj02(fix.latitude, fix.longitude)
        var body: [String: Any] = ["deviceId": device, "latitude": point.latitude, "longitude": point.longitude, "accuracy": fix.accuracy > 0 ? fix.accuracy : 8]
        for (key, value) in ["altitude": fix.altitude, "altitudeAccuracy": fix.altitudeAccuracy, "heading": fix.heading, "speed": fix.speed] {
            body[key] = value.map { $0 as Any } ?? NSNull()
        }
        if let signal { body["radarSignal"] = signal }
        return JSON.encode(body)
    }

    static func outcome(_ status: Int, _ body: JSON, ok: String) -> AnswerOutcome {
        if (200...299).contains(status) {
            let state = body["status"].string
            if state == nil || ["on_call", "on_call_fine", "late"].contains(state) { return AnswerOutcome(ok: true, message: state == "late" ? "已签到（迟到）" : ok) }
        }
        return AnswerOutcome(ok: false, message: explain(status, body.text("error_code", "errorCode"), body.text("message")))
    }

    static func explain(_ status: Int, _ code: String, _ message: String) -> String {
        let known = [
            "wrong_number_code": "数字口令不正确", "number_rollcall_wrong_number_code": "数字口令不正确",
            "rollcall_radar_out_of_scope": "不在雷达点名范围内，请靠近教室后重试",
            "radar_rollcall_position_invalid": "定位信息无效，请重新获取定位后再试",
            "rollcall_beacon_nonce_invalid": "教室蓝牙信号已失效，请重新接收广播后再试",
            "radar_signal_invalid_no_signal": "未携带教室蓝牙信号，本场需要靠近教室蓝牙设备签到",
            "radar_signal_invalid_timestamp": "教室蓝牙信号时间戳无效，请检查手机时间后重试",
            "radar_device_id_invalid": "设备标识无效，请重启应用后再试",
            "rollcall_already_closed": "点名已经结束了", "qr_rollcall_already_closed": "二维码点名已结束",
            "not_found_qr_rollcall": "找不到这场点名", "qr_rollcall_not_found": "找不到这场点名",
            "no_request_data": "缺少签到参数", "qr_rollcall_no_request_data": "缺少二维码数据",
            "rollcall_device_already_in_use": "这台设备已替其他同学签过到",
            "rollcall_unknown_student": "你不在该课程名单中", "qr_rollcall_unknown_student": "你不在该课程名单中",
            "qr_rollcall_invalid_qr_create_time": "二维码生成时间无效",
            "qr_rollcall_invalid_create_time_hash": "二维码校验失败或已失效",
            "qr_rollcall_code_expired": "二维码已过期，请重新扫码",
            "rollcall_not_attended": "未到签到范围", "invalid_ip_address": "当前网络 IP 不在允许范围",
        ]
        if let text = known[code.lowercased()] { return text }
        if status == 403 { return message == "未开启此项服务" ? "老师未开启该签到方式" : message.or("没有权限") }
        if status == 404 { return "点名不存在或已结束" }
        return !message.isEmpty && message.count < 60 ? message : "签到失败（HTTP \(status)）"
    }
}

enum Geo {
    /// WGS-84 转国内地图坐标；境外原样返回。
    static func gcj02(_ lat: Double, _ lng: Double) -> (latitude: Double, longitude: Double) {
        guard (72.004...137.8347).contains(lng), (0.8293...55.8271).contains(lat) else { return (lat, lng) }
        let x = lng - 105, y = lat - 35, pi = Double.pi
        let base = 20 * sin(6 * x * pi) + 20 * sin(2 * x * pi)
        var dLat = base + 20 * sin(y * pi) + 40 * sin(y * pi / 3) + 160 * sin(y * pi / 12) + 320 * sin(y * pi / 30)
        var dLng = base + 20 * sin(x * pi) + 40 * sin(x * pi / 3) + 150 * sin(x * pi / 12) + 300 * sin(x * pi / 30)
        dLat = dLat * 2 / 3 + 2 * x - 100 + 3 * y + 0.2 * y * y + 0.1 * x * y + 0.2 * abs(x).squareRoot()
        dLng = dLng * 2 / 3 + 300 + x + 2 * y + 0.1 * x * x + 0.1 * x * y + 0.1 * abs(x).squareRoot()
        let a = 6_378_137.0, ee = 0.006693421622965943, rad = lat / 180 * pi
        let magic = 1 - ee * sin(rad) * sin(rad), root = magic.squareRoot()
        return (lat + dLat * 180 / (a * (1 - ee) / (magic * root) * pi), lng + dLng * 180 / (a / root * cos(rad) * pi))
    }
}

/// 教室蓝牙广播：厂商号 0xFFFF，内容以 WG 开头。
struct BeaconHit: Equatable {
    var message: String
    var rollcallId: Int64
    var at: Date

    init?(message: String, at: Date) {
        guard let split = message.firstIndex(where: { ("T"..."Z").contains($0) }) else { return nil }
        self.message = message
        self.at = at
        rollcallId = Self.decode(message[..<split])
    }

    init?(manufacturer data: Data?, name: String?, at: Date) {
        let text: String
        if let data, data.count >= 2 + 3, data.count <= 2 + 13, data[data.startIndex] == 0xFF, data[data.startIndex + 1] == 0xFF,
           data.dropFirst(2).starts(with: Array("WG".utf8)), let value = String(data: data.dropFirst(4), encoding: .ascii) { text = value }
        else if let name, name.hasPrefix("WG"), name.count <= 13 { text = String(name.dropFirst(2)) }
        else { return nil }
        self.init(message: text, at: at)
    }

    static func decode(_ text: some StringProtocol) -> Int64 {
        let alphabet = Array("2O9AuFNPDx4gtJwS3ye7l1Mq0dEB5HsaKInikRmLhjpG6b8fzQrCcvo")
        var value: Int64 = 0
        for character in text {
            guard let digit = alphabet.firstIndex(of: character) else { return 0 }
            value = value &* Int64(alphabet.count) &+ Int64(digit)
        }
        return value
    }

    func signal(device: String, user: Int64) -> String {
        let time = Int64(at.timeIntervalSince1970 * 1000)
        let hash = Insecure.MD5.hash(data: Data("\(message)\(device)\(user)\(time)".utf8)).map { String(format: "%02x", $0) }.joined()
        return "\(hash),\(time)"
    }
}

// MARK: 点名二维码

struct RollcallQR: Equatable {
    var rollcallId: Int64
    var courseId: Int64
    var data: RawJSON?

    init?(_ raw: String) {
        let text = raw.trimmed
        guard !text.isEmpty, text.utf16.count <= 8192, let object = Self.object(text), let id = Self.identifier(object["rollcallId"]), id > 0 else { return nil }
        rollcallId = id
        courseId = max(0, Self.identifier(object["courseId"]) ?? 0)
        data = object["data"]
    }

    private static func identifier(_ value: RawJSON?) -> Int64? {
        switch value {
        case .string(let text): return Int64(text.trimmed)
        case .number(let text):
            if let exact = Int64(text) { return exact }
            guard let number = Double(text), number == number.rounded(), abs(number) < 9e15 else { return nil }
            return Int64(number)
        default: return nil
        }
    }

    private static func json(_ text: String) -> RawJSON? {
        guard let value = try? RawJSON(parsing: text), value.isObject else { return nil }
        return value
    }

    static func object(_ text: String) -> RawJSON? {
        if text.hasPrefix("{") { return json(text) }
        var url = text
        if !url.hasPrefix("http"), let mark = url.range(of: "/j?p=") { url = "http://localhost" + url[mark.lowerBound...] }
        guard url.hasPrefix("http://") || url.hasPrefix("https://") else { return nil }
        let bare = String(url.prefix { $0 != "#" })
        guard let parts = bare.groups(#"\Ahttps?://[^/?]*([^?]*)(?:\?([\s\S]*))?\z"#), ["/j", "/scanner-jumper"].contains(parts[1]) else { return nil }
        var query: [String: String] = [:]
        for part in parts[2].components(separatedBy: "&") where !part.isEmpty {
            let mark = part.firstIndex(of: "=") ?? part.endIndex
            let name = percent(String(part[..<mark]))
            if query[name] == nil { query[name] = mark == part.endIndex ? "" : percent(String(part[part.index(after: mark)...])) }
        }
        if let full = query["_p"], !full.isEmpty, let value = json(full) { return value }
        let value = compact(query["p"] ?? "")
        return value == .empty ? nil : value
    }

    /// 只解百分号，不把 + 当空格；写坏的 % 原样保留。
    static func percent(_ text: String) -> String {
        guard text.contains("%") else { return text }
        let bytes = Array(text.utf8)
        var out: [UInt8] = [], i = 0
        while i < bytes.count {
            if bytes[i] == 0x25, i + 2 < bytes.count, let value = UInt8(String(decoding: bytes[i + 1...i + 2], as: UTF8.self), radix: 16), bytes[i + 1] != 0x2B {
                out.append(value)
                i += 3
            } else {
                out.append(bytes[i])
                i += 1
            }
        }
        return String(decoding: out, as: UTF8.self)
    }

    private static let keys = ["courseId", "activityId", "activityType", "data", "rollcallId", "groupSetId", "accessCode", "action",
                               "enableGroupRollcall", "createUser", "joinCourse"]

    /// 畅课的紧凑编码：! 分段，~ 分键值，键是 36 进制序号。
    static func compact(_ text: String) -> RawJSON {
        var fields: [RawJSON.Field] = []
        for segment in text.components(separatedBy: "!") where !segment.isEmpty {
            let parts = segment.components(separatedBy: "~")
            guard parts.count >= 2, !parts[0].isEmpty else { continue }
            let key = keys.indices.first { String($0, radix: 36) == parts[0] }.map { keys[$0] } ?? parts[0]
            fields.removeAll { $0.key == key }
            fields.append(.init(key: key, value: value(parts[1])))
        }
        return .object(fields)
    }

    private static func value(_ text: String) -> RawJSON {
        if text.hasPrefix("\u{1a}") {
            switch text.dropFirst() {
            case "1": return .bool(true)
            case "0": return .bool(false)
            case "2": return .string("classroom-exam")
            case "3": return .string("feedback")
            case "4": return .string("vote")
            default: return .string(text)
            }
        }
        if text.hasPrefix("\u{10}") {
            let parts = text.dropFirst().components(separatedBy: ".").map { Int64($0.groups("\\A\\s*([+-]?[0-9a-zA-Z]+)")?[1] ?? "", radix: 36) }
            guard let whole = parts[0] else { return .null }
            guard parts.count > 1, let fraction = parts[1], fraction != 0 else { return .number("\(whole)") }
            return Double("\(whole).\(fraction)").map { .number("\($0)") } ?? .null
        }
        return .string(text.replacingOccurrences(of: "\u{1f}", with: "~").replacingOccurrences(of: "\u{1e}", with: "!"))
    }
}
