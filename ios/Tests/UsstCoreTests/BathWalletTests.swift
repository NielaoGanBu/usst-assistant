import Foundation
import Testing
@testable import UsstCore

/// 现在的住理应答：设备不写用水类型，账单不写设备。数值都是编的。
@MainActor @Suite struct BathWalletTests {
    let f = BathFixture()
    let order = "20261229120000" + "0000000042" + "00000001"
    static let refusedRule = #"{"result":false,"err_msg":"error_staff_groupid","msg":""}"#

    init() {
        f.device = #"{"device_id":"0000042","device_name":"201","device_type":0,"net_type":64,"net_module":"4,1","status":0,"consume_status":1,"group_id":1001,"primary_consume_net_type":1,"building_name":"1号楼"}"#
        f.wallet = profile([rule(0), rule(1001, "0.05")])
        f.online = "null"
        f.refreshed = "null"
        f.methods = "[]"
        f.payChannel = nil
        f.orderType = nil
        f.orderId = order
        f.create = #"{"order_id":"\#(order)","status":"created","balance":"12.4900"}"#
        f.detail = bill("consuming")
        answer([:])
    }

    /// 账单不写归属，原样返回；其余没指定的走正常应答。
    func answer(_ replies: [String: String]) { f.raw = { replies[$0] ?? ($0 == "get" ? Self.refusedRule : nil) } }

    func rule(_ group: Int, _ price: String = "0.07", type: Int = 0) -> String {
        #"{"device_type":\#(type),"device_group_id":\#(group),"charge_option":"metering","charge_money":5.0,"charge_units":[{"price":\#(price),"value":1}]}"#
    }
    func profile(_ rules: [String], balance: String = "17.4900", coupons: Int = 0) -> String {
        #"{"id":"test-user","project_id":"other-numbering","balance":"\#(balance)","cash_coupon_count":\#(coupons),"ChargeRules":[\#(rules.joined(separator: ","))]}"#
    }
    func bill(_ status: String, _ money: String = "0.0") -> String {
        #"{"order_id":"\#(order)","consume_type":"bath","status":"\#(status)","consume_money":\#(money),"charge_money":5.0,"pay_channel":0}"#
    }
    func finishOnStop(_ money: String = "0.14") {
        let next = bill("finished", money)
        f.hook = { [f] in if $0 == "remote_end_order" { f.detail = next } }
    }
    var billReads: Int { f.calls.filter { $0 == "get_bill_detail_by_id" }.count }

    @Test func tariffOfTheGroupComesFromTheAccount() async throws {
        let preview = try await f.inspect()
        #expect(preview.terms == BathTerms(unitPriceFen: 5, unit: "升", preDeductFen: 500, minimumFen: 0, balanceFen: 1749))
        #expect(preview.device.status == "正常" && !f.calls.contains("get") && f.starts == 0 && f.problems == [])
    }

    @Test func unlistedGroupNeverShowsAGuessedPrice() async {
        f.device = f.device.swap("1001", "7")
        await f.control.inspect(f.ref)
        #expect(f.state.preview?.block == .price && f.state.preview?.fault?.code == "RULE-T0-G7-N2")
        f.wallet = profile([rule(0), rule(1001)])
        await f.control.inspect(f.ref)
        #expect(f.state.preview?.terms?.unitPriceFen == 7)
        f.wallet = profile([rule(0, type: 3)])
        await f.control.inspect(f.ref)
        #expect(f.state.preview?.fault?.code == "RULE-T0-G7-N0")
    }

    @Test func malformedTariffsAreNeverFree() async throws {
        for price in ["0", "-1", "null", #""x""#] {
            f.wallet = profile([rule(1001, price), rule(3, type: 3)])
            await f.control.inspect(f.ref)
            #expect(f.state.preview?.block == .price, "\(price)")
        }
        f.wallet = profile([rule(1001, "0.0355")])
        #expect(try await f.inspect().terms?.exactPrice == "0.0355")
        f.wallet = profile([rule(1001, "0.0500")])
        #expect(try await f.inspect().terms?.exactPrice == nil)
    }

    @Test func startStopAndSettleWithoutDeviceOnTheBill() async throws {
        f.detail = bill("created")
        try await f.begin()
        #expect(f.starts == 1 && f.state.use?.stage == .waitingStart)
        f.detail = bill("consuming", "0.05")
        await f.control.checkOrder()
        #expect(f.state.use?.canEnd == true)
        finishOnStop("0.1449")
        await f.control.end(f.state.use!) { true }
        #expect(f.ends == 1 && f.state.use?.stage == .finished && f.state.use?.feeFen == 14 && f.vault.water.isEmpty && f.problems == [])
    }

    /// STOP-ORDERS-1：列表里那一行和账单写得不一样，旧版因此不肯停水。
    @Test func nothingInTheOpenListKeepsTheWaterOn() async throws {
        let running = bill("consuming"), base = String(running.dropLast())
        let past = #"{"order_id":"past","consume_type":"bath","status":"finished"}"#
        for list in ["[]", "[\(running)]", "[\(past),\(running)]", "[\(past)]", "[{}]", "[\(base),\"net_type\":64}]", "[\(base),\"device_id\":\"42\"}]",
                     "[\(base),\"cmd\":\"0\"}]", "[\(running.swap("consuming", "created"))]", "[\(running.swap(#""bath""#, #""0""#))]",
                     "[\(running.swap(order, "another")),\(running)]"] {
            f.vault.water = [:]
            f.calls = []
            f.active = "[]"
            f.detail = running
            f.hook = nil
            let fresh = f.restored()
            await fresh.start(try await f.inspect(fresh)) { true }
            f.active = list
            finishOnStop()
            await fresh.end(try #require(fresh.state.use)) { true }
            #expect(f.ends == 1 && fresh.state.use?.stage == .finished && fresh.state.problem == nil && f.vault.water.isEmpty, "\(list)")
        }
    }

    @Test func stopIsFollowedUntilSettledAndSentOnce() async throws {
        try await f.begin()
        var reads = 0
        let empty = bill("finished", "null"), settled = bill("finished", "0.14")
        f.hook = { [f] name in
            guard f.ends > 0, name == "get_bill_detail_by_id" else { return }
            reads += 1
            if reads == 3 { f.detail = empty }
            if reads == 5 { f.detail = settled }
        }
        await f.control.end(f.state.use!) { true }
        #expect(f.ends == 1 && f.state.use?.stage == .finished && f.state.use?.feeFen == 14 && reads == 5)
    }

    @Test func unsettledStopEndsItsLookupsAndCanBeRepeated() async throws {
        try await f.begin()
        let before = billReads
        await f.control.end(f.state.use!) { true }
        #expect(f.state.use?.stage == .endUnknown && !f.state.busy && billReads - before == 8)
        await f.control.checkOrder(manual: true)
        await f.control.end(f.state.use!) { true }
        #expect(f.ends == 2)
    }

    @Test func leavingEndsTheLookupsButNotTheRecord() async throws {
        try await f.begin()
        let away = Gate(), before = billReads
        f.hook = { if $0 == "remote_end_order" { away.open() } }
        await f.control.end(f.state.use!) { !away.isOpen }
        #expect(billReads - before == 2 && f.state.use?.stage == .endUnknown && f.vault.water.count == 1)
    }

    @Test func stopRefusedBecauseItHadEndedShowsTheBill() async throws {
        try await f.begin()
        answer(["remote_end_order": #"{"result":false,"msg":"订单已结束"}"#])
        finishOnStop()
        await f.control.end(f.state.use!) { true }
        #expect(f.state.use?.stage == .finished && f.state.problem == nil && f.vault.water.isEmpty)
    }

    @Test func refusedStopIsReportedUnlessTheBillSaysItEnded() async throws {
        try await f.begin()
        answer(["remote_end_order": #"{"result":false,"msg":"设备繁忙"}"#])
        for status in ["consuming", "created"] {
            f.hook = nil
            f.detail = bill("consuming")
            await f.control.checkOrder(manual: true)
            let next = bill(status)
            f.hook = { [f] in if $0 == "remote_end_order" { f.detail = next } }
            await f.control.end(f.state.use!) { true }
            #expect(f.state.fault?.code == "STOP-REFUSED" && f.vault.water.count == 1, "\(status)")
        }
    }

    @Test func unusableOpenRowNamesTheField() async {
        f.active = #"[{"order_id":"\#(order)","consume_type":"laundry","status":"consuming"}]"#
        await f.control.inspect(f.ref)
        #expect(f.state.fault?.code == "ORDERS-OTHER-1-DEVICE-TYPE" && f.starts == 0)
    }

    @Test func anotherOrderDeviceOrTypeIsStillRejected() async throws {
        try await f.begin()
        let good = f.detail
        for bad in [good.swap(order, "another-order"), good.dropLast() + #","device_id":"0000043"}"#, good.swap(#""bath""#, #""laundry""#), good.dropLast() + #","net_type":5}"#] {
            f.detail = bad
            await f.control.checkOrder(manual: true)
            #expect(f.state.use?.canEnd == false && f.vault.water.count == 1, "\(bad)")
        }
        f.detail = good
        await f.control.checkOrder(manual: true)
        #expect(f.state.use?.canEnd == true)
    }

    @Test func declinedWakeStillNeedsAnIdleRecord() async throws {
        let idle = f.device, busy = #"{"result":false,"err_msg":"device_busy"}"#
        answer(["collect_gprs_device_status": busy, "refresh_device_status": busy])
        f.hook = { [f] in if $0 == "collect_gprs_device_status" { f.device = idle.swap(#""consume_status":1"#, #""consume_status":2"#) } }
        try await f.begin()
        #expect(f.starts == 0 && f.state.problem == .busy && f.state.fault?.code == "DEVICE-S0-C2-A0-R0" && f.vault.water.isEmpty)
        f.hook = nil
        f.device = idle
        try await f.begin()
        #expect(f.starts == 1)
    }

    @Test func noAnswerToTheWakeCanStopAnIdleShower() async throws {
        for wake in [#"{"result":true,"data":null}"#, #"{"result":true,"data":"设备已唤醒"}"#, #"{"result":true,"data":"ok!"}"#, #"{"result":true}"#, "<html>",
                     #"{"result":false,"msg":"无响应"}"#, #"{"result":true,"data":{"status":"success"}}"#, #"{"result":true,"data":{"id":"77","status":3}}"#] {
            f.vault.water = [:]
            f.calls = []
            answer(["collect_gprs_device_status": wake])
            let fresh = f.restored()
            await fresh.start(try await f.inspect(fresh)) { true }
            #expect(fresh.state.use?.stage == .active && f.starts == 1 && !f.calls.contains("refresh_device_status")
                && f.calls.filter { $0 == "collect_gprs_device_status" }.count == 1, "\(wake)")
        }
    }

    @Test func expiredLoginDuringTheWakeStops() async throws {
        let preview = try await f.inspect()
        answer(["collect_gprs_device_status": #"{"result":false,"err_msg":"login_timeout","msg":""}"#])
        await f.control.start(preview) { true }
        #expect(f.starts == 0 && f.state.problem == .identity && f.vault.water.isEmpty)
    }

    @Test func payChannelIsNamedOnlyWhenThereIsAChoice() async throws {
        f.methods = #"[{"name":"balance"}]"#
        try await f.begin()
        #expect(f.starts == 1 && f.problems == [])
        let g = BathWalletTests().f
        for listed in [#"[{"name":"balance","extensions":{"is_hidden":true}}]"#, #"[{"name":"alipay_withhold"}]"#] {
            g.methods = #"{"pay_methods":\#(listed)}"#
            await g.control.inspect(g.ref)
            #expect(g.state.preview?.block == .payment && g.state.preview?.fault?.code == "PAY-BALANCE")
        }
        g.methods = #"{"pay_methods":[{"name":"balance"},{"name":"alipay_withhold"}]}"#
        g.payChannel = "balance"
        try await g.begin()
        #expect(g.starts == 1 && g.problems == [])
    }

    @Test func orderUsesTheChannelOfTheServiceApplication() async throws {
        let base = f.device
        func device(_ net: Int, _ modules: String, _ primary: String) -> String {
            base.swap(#""net_type":64,"net_module":"4,1""#, #""net_type":\#(net),"net_module":"\#(modules)""#).swap(#""primary_consume_net_type":1"#, #""primary_consume_net_type":\#(primary)"#)
        }
        for (next, channel) in [(device(6, "4,6", "0"), "6"), (device(4, "4,6", "4"), "6"), (device(6, "7,6", "null"), "1"), (device(6, "5,6", "0"), "6"), (device(64, "4,1", "16"), "16")] {
            f.vault.water = [:]
            f.calls = []
            f.network = channel
            f.device = next
            let fresh = f.restored()
            await fresh.start(try await f.inspect(fresh)) { true }
            #expect(f.starts == 1 && f.problems == [], "\(next)")
        }
        f.vault.water = [:]
        f.device = device(4, "4", "0")
        let bluetooth = f.restored()
        await bluetooth.inspect(f.ref)
        #expect(bluetooth.state.preview?.fault?.code == "DEVICE-NET-P0-N4-M4")
    }

    @Test func couponsCanPayWhenTheBalanceIsEmpty() async throws {
        f.wallet = profile([rule(1001)], balance: "0.0000")
        await f.control.inspect(f.ref)
        #expect(f.state.preview?.block == .insufficient)
        f.wallet = profile([rule(1001)], balance: "0.0000", coupons: 2)
        #expect(try await f.inspect().terms?.coupons == 2)
    }

    @Test func anotherKindOfDeviceIsNotAShower() async {
        f.device = f.device.swap(#""device_type":0"#, #""device_type":3"#)
        await f.control.inspect(f.ref)
        #expect(f.state.preview?.block == .unsupported && f.state.preview?.terms == nil)
    }

    @Test func lostStartIsMatchedThroughTheDeviceInItsOrderNumber() async throws {
        f.create = "{}"
        try await f.begin()
        #expect(f.state.use?.stage == .startUnknown)
        f.now += 120
        f.detail = bill("finished", "0.14").dropLast() + #","create_at":"1970-01-01 08:00:20"}"#
        let row = f.detail.swap(#","pay_channel":0"#, "")
        f.history = "[\(row.swap(order, order.swap("0000000042", "0000000043")))]"
        await f.control.checkOrder(manual: true)
        #expect(f.state.use?.stage == .startUnknown)
        f.history = "[\(row)]"
        await f.control.checkOrder(manual: true)
        #expect(f.state.use?.stage == .reviewReceipt && f.starts == 1)
    }
}
