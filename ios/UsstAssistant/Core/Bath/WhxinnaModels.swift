import Foundation

struct WhxinnaUser: Codable, Equatable {
    var id = "", phone = "", name = "", nickname = "", identityCode = "", staffId = "", staffGroupId = ""
    var balanceFen = 0, couponCount = 0
    var effectiveStaffId: String { staffId.or(id) }

    init(id: String = "", phone: String = "", name: String = "", nickname: String = "", identityCode: String = "",
         staffId: String = "", staffGroupId: String = "") {
        self.id = id; self.phone = phone; self.name = name; self.nickname = nickname
        self.identityCode = identityCode; self.staffId = staffId; self.staffGroupId = staffGroupId
    }

    init(_ value: RawJSON, phone fallback: String = "") {
        id = value.text("id", "user_id")
        phone = value.text("phone", "mobile").or(fallback)
        name = value.text("name", "real_name", "staff_name")
        nickname = value.text("nickname", "nick_name")
        identityCode = value.text("identity_code", "identitycode")
        staffId = value.text("staff_id", "id")
        staffGroupId = value.text("staff_groupid", "staff_group_id", "group_id")
        balanceFen = value.fen("balance_fen", "balance", "money")
        couponCount = value.number("cash_coupon_count", "coupon_count")
    }

    /// 新返回的字段优先，没给的保留原来的。
    func merged(_ next: WhxinnaUser) -> WhxinnaUser {
        var user = self
        user.id = next.id.or(id); user.phone = next.phone.or(phone); user.name = next.name.or(name)
        user.nickname = next.nickname.or(nickname); user.identityCode = next.identityCode.or(identityCode)
        user.staffId = next.staffId.or(staffId); user.staffGroupId = next.staffGroupId.or(staffGroupId)
        return user
    }
}

struct WhxinnaProject: Codable, Equatable, Identifiable {
    var serverAddr = "", address = "", serverAppid = "", serverId = "", name = "", projectId = "", appSecret = "", sessionSecret = ""
    var areaName = ""
    var id: String { projectId }

    init(serverAddr: String = "", serverAppid: String = "", serverId: String = "", name: String = "", projectId: String = "",
         appSecret: String = "", sessionSecret: String = "") {
        self.serverAddr = serverAddr; self.serverAppid = serverAppid; self.serverId = serverId; self.name = name
        self.projectId = projectId; self.appSecret = appSecret; self.sessionSecret = sessionSecret
    }

    init(_ value: RawJSON, id fallback: String = "") {
        serverAddr = value.text("server_addr", "address")
        address = value.text("address", "server_addr")
        serverAppid = value.text("server_appid", "pid")
        serverId = value.text("server_id", "appid")
        name = value.text("projectname", "project_name", "name")
        projectId = value.text("project_id", "id").or(fallback)
        appSecret = value.text("appsecret", "app_secret")
        sessionSecret = value.text("session_secret")
        areaName = value.text("area_name", "area")
    }

    /// 选择学校用的列表里，`id` 才是项目编号。
    static func choice(_ value: RawJSON) -> WhxinnaProject {
        var project = WhxinnaProject(value)
        project.projectId = value.text("id", "project_id")
        project.name = value.text("name", "projectname", "project_name").or(value.text("address")).or("项目 \(project.projectId)")
        return project
    }

    var server: String {
        var text = serverAddr.or(address).trimmed
        while text.hasSuffix("/") { text.removeLast() }
        return text
    }
    var secret: String { sessionSecret.or(appSecret) }
}

struct WhxinnaSession: Codable, Equatable {
    var token = ""
    var user = WhxinnaUser()
    var project = WhxinnaProject()
    var isLoggedIn: Bool { !token.isBlank }
    var hasProject: Bool { !project.server.isBlank }
}

struct WhxinnaDevice: Equatable {
    var id = "", name = "", building = "", floor = "", room = "", mac = "", netModule = "", consumeType = ""
    var buildingId = "", floorId = "", roomId = ""
    var status = 0, consumeStatus = 0, appointmentStatus = 0, repairStatus = 0, netType = 0, primaryNet = 0
    var groupId = 0, deviceType = 0
    var projectConfirmed = false, typeReported = false, statusConfirmed = false, statusMalformed = false

    init(_ value: RawJSON) {
        id = value.text("device_id", "id")
        name = value.text("device_name", "name")
        building = value.text("building_name"); floor = value.text("floor_name"); room = value.text("room_name")
        buildingId = value.text("building_id", "buildingid"); floorId = value.text("floor_id", "floorid"); roomId = value.text("room_id", "roomid")
        mac = value.text("ble_mac", "mac"); netModule = value.text("net_module"); consumeType = value.text("consume_type", "type")
        status = value.number("status"); consumeStatus = value.number("consume_status")
        appointmentStatus = value.number("appointment_status"); repairStatus = value.number("repair_status")
        netType = value.number("net_type", "primary_consume_net_type"); primaryNet = value.number("primary_consume_net_type")
        groupId = value.number("group_id"); deviceType = value.number("device_type"); typeReported = value["device_type"]?.int != nil
        // 老控制器不返回预约和维修字段，null 也算没返回；但写坏的字段不能当成没有。
        statusConfirmed = ["status", "consume_status"].allSatisfy { value[$0]?.int != nil }
        statusMalformed = ["status", "consume_status", "repair_status", "appointment_status"].contains { value.has($0) && value[$0] != .null && value[$0]?.int == nil }
    }

    var netModules: [Int] { netModule.split(separator: ",").compactMap { Int(String($0).trimmed) } }
    var statusText: String {
        if status == 6 { return "维护" }
        if repairStatus == 1 { return "维修" }
        if status == 3, netType != 4 { return "离线" }
        if appointmentStatus == 2 { return "占用" }
        return consumeStatus == 2 ? "繁忙" : "正常"
    }
}

struct WhxinnaRule {
    var id: String, deviceId: String, consumeType: String, unit: String
    var unitPriceFen: Int, preDeductFen: Int, minBalanceFen: Int
    var echoedDevice: Bool

    init(_ value: RawJSON, device: String) {
        id = value.text("id", "rule_id"); consumeType = value.text("consume_type")
        echoedDevice = value.text("device_id") == device
        deviceId = value.text("device_id").or(device)
        unitPriceFen = value.ruleFen("unit_price_fen", "unit_price", "price")
        preDeductFen = value.ruleFen("pre_deduct_fen", "pre_deduct", "freeze_money")
        minBalanceFen = value.ruleFen("min_balance_fen", "min_balance")
        unit = value.text("billing_unit", "unit")
    }
}

struct WhxinnaPayMethod { var channel: String; var balanceFen: Int; var enabled: Bool; var cardNo: String; var consumeMode: Int }

struct WhxinnaOrder: Equatable {
    var id = "", device = "", type = "", status = "", channel = "", createdAt = "", startCommand = ""
    var net = 0
    /// 账单没写或写坏时是 nil，不能当成 0 元。
    var payFen: Int?

    init(_ value: RawJSON, id fallbackId: String = "", device fallbackDevice: String = "", net fallbackNet: Int = 0) {
        id = value.text("order_id", "id", "bill_id").or(fallbackId)
        device = value.text("device_id").or(fallbackDevice)
        // 有的订单只写数字的设备类型，0 就是水控。
        type = value.text("consume_type", "type").or(value.text("device_type") == "0" ? "bath" : "")
        status = value.text("status", "order_status")
        channel = value.text("pay_channel", "pay_channel_name")
        createdAt = value.text("create_at", "create_time", "start_time")
        startCommand = value.text("ble_start_cmd", "cmd", "start_cmd")
        let reported = value.number("net_type")
        net = reported != 0 ? reported : fallbackNet
        payFen = value.billFen
    }

    var isTerminal: Bool { ["finished", "cancled", "refund"].contains(status) }
}

struct UnconfirmedResponse: Error {}

extension RawJSON {
    /// 计费规则里的金额都是整数分。缺失、负数、小数或互相矛盾时返回 -1。
    func ruleFen(_ keys: String...) -> Int {
        var found = Set<Int>()
        for key in keys where has(key) {
            guard let value = self[key]?.int, value >= 0 else { return -1 }
            found.insert(value)
        }
        return found.count == 1 ? found.first! : -1
    }

    /// 只接受精确金额，不四舍五入。
    func exactFen(_ keys: String...) -> Int? {
        var found = Set<Int>()
        for key in keys where has(key) {
            guard let text = self[key]?.content, text.matches(#"[0-9]{1,12}(?:[.][0-9]{1,6})?"#), let amount = Decimal(string: text) else { return nil }
            var value = key.hasSuffix("_fen") ? amount : amount * 100
            var rounded = Decimal()
            NSDecimalRound(&rounded, &value, 0, .plain)
            guard rounded == value else { return nil }
            found.insert(NSDecimalNumber(decimal: rounded).intValue)
        }
        return found.count == 1 ? found.first : nil
    }

    func list(_ keys: String...) -> [RawJSON] {
        items ?? keys.lazy.compactMap { self[$0]?.items }.first ?? []
    }

    /// 认不出来的订单列表不能当成“没有订单”。
    func orderRows(_ name: String = "orders") throws -> [RawJSON] {
        let rows: [RawJSON]
        if let items { rows = items } else {
            guard isObject else { throw UnconfirmedResponse() }
            let lists = ["rows", "list", name].compactMap { self[$0] }
            if lists.isEmpty { rows = [self] } else {
                guard lists.count == 1, let found = lists[0].items, !["id", "order_id", "bill_id"].contains(where: has) else { throw UnconfirmedResponse() }
                for key in ["total", "count"] where has(key) { guard self[key]?.int == found.count else { throw UnconfirmedResponse() } }
                rows = found
            }
        }
        for row in rows {
            guard row.isObject, ["order_id", "id", "bill_id"].contains(where: { !(row[$0]?.content ?? "").isBlank }) else { throw UnconfirmedResponse() }
        }
        return rows
    }

    /// 返回内容里只要有一处编号和当前账号、项目对不上，就整份作废。
    func checkScope(_ session: WhxinnaSession) throws {
        if let items { for item in items { try item.checkScope(session) }; return }
        guard isObject else { return }
        func match(_ field: String, _ expected: String) throws {
            if has(field), expected.isBlank || self[field]?.content != expected { throw UnconfirmedResponse() }
        }
        try match("project_id", session.project.projectId)
        try match("pid", session.project.serverAppid)
        try match("appid", session.project.serverId)
        try match("server_appid", session.project.serverAppid)
        try match("server_id", session.project.serverId)
        try match("user_id", session.user.id)
        try match("staff_id", session.user.effectiveStaffId)
        if has("order_id") || has("bill_id") {
            if has("order_id"), has("bill_id"), self["order_id"]?.content != self["bill_id"]?.content { throw UnconfirmedResponse() }
            if has("order_status"), has("status"), self["status"]?.content != self["order_status"]?.content { throw UnconfirmedResponse() }
            if has("pay_channel"), has("pay_channel_name"),
               ["1", "balance"].contains(self["pay_channel"]?.content) != (self["pay_channel_name"]?.content == "balance") { throw UnconfirmedResponse() }
        }
        for name in ["rows", "list", "devices", "orders", "records", "methods", "pay_methods"] { try self[name]?.checkScope(session) }
    }

    /// 只认本次查到的住理余额；隐藏、停用、绑卡或金额矛盾的一律不算。
    var bathBalance: Int? {
        func usable(_ value: RawJSON) -> Bool {
            (!value.has("enabled") || ["true", "1"].contains(value["enabled"]?.content))
                && (!value.has("is_hidden") || ["false", "0"].contains(value["is_hidden"]?.content))
                && (value["card_no"]?.content ?? "").isBlank
        }
        guard usable(self), self["consume_mode"]?.content == "0" else { return nil }
        if has("pay_channel_name"), self["pay_channel_name"]?.content != "balance" { return nil }
        if has("pay_channel"), !["1", "balance"].contains(self["pay_channel"]?.content) { return nil }
        var sources = [self]
        if let extensions = self["extensions"] {
            guard extensions.isObject, usable(extensions) else { return nil }
            sources.append(extensions)
        }
        var found = Set<Int>()
        for source in sources where source.has("balance_fen") || source.has("balance") || source.has("money") {
            guard let fen = source.exactFen("balance_fen", "balance", "money") else { return nil }
            found.insert(fen)
        }
        return found.count == 1 ? found.first : nil
    }
}
