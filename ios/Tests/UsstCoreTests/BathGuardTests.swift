import Foundation
import Testing
@testable import UsstCore

@MainActor @Suite struct BathGuardTests {
    let f = BathFixture()

    func blocked(_ note: String = "") async {
        await f.control.inspect(f.ref)
        let preview = f.state.preview
        #expect(preview?.ready != true, "\(note)")
        if let preview { await f.control.start(preview) { true } }
        #expect(f.starts == 0 && f.ends == 0 && !f.calls.contains("collect_gprs_device_status"), "\(note)")
    }

    @Test func deviceMustMatchTypeAndProject() async {
        let good = f.device
        for bad in [good.swap(f.deviceId, "other1"), good.swap("campus", "other"), good.swap(#""project_id":"campus""#, #""project_id":null"#),
                    good.swap(#""project_id":"campus""#, #""pid":"other""#), good.swap(#""project_id":"campus""#, #""pid":"test-app","server_appid":"other""#),
                    good.swap(#""project_id":"campus""#, #""server_id":"unrelated""#), good.swap("bath", "washer"), good.swap(#""status":1"#, #""status":6"#),
                    good.swap(#""status":1"#, #""status":99"#), good.swap(#""appointment_status":1"#, #""appointment_status":2"#),
                    good.swap(#""repair_status":0"#, #""repair_status":2"#), good.swap(#""appointment_status":1"#, #""appointment_status":"x""#),
                    good.swap(#""repair_status":0"#, #""repair_status":false"#), good.swap(#""net_type":1"#, #""net_type":4"#),
                    good.swap(#""net_type":1"#, #""net_type":99"#), good.swap(#""net_type":1"#, #""net_type":1,"primary_consume_net_type":4"#),
                    good.swap(#""net_type":1,"#, "")] {
            f.device = bad
            await blocked(bad)
        }
        #expect(!f.calls.contains("get"))
    }

    @Test func staleBusyIsRecheckedLive() async throws {
        f.online = f.device
        f.device = f.device.swap(#""consume_status":1"#, #""consume_status":2"#)
        let preview = try await f.inspect()
        #expect(preview.device.status.contains("繁忙") && !f.calls.contains("collect_gprs_device_status"))
        await f.control.start(preview) { true }
        #expect(f.state.use?.stage == .active && f.starts == 1)
    }

    @Test func oldBusyRecordIsRefreshedOnceAfterConfirmation() async throws {
        f.online = #"{"device_id":"0000042","status":1}"#
        f.refreshed = f.device
        f.device = f.device.swap(#""consume_status":1"#, #""consume_status":2"#)
        let preview = try await f.inspect()
        #expect(!f.calls.contains("refresh_device_status"))
        await f.control.start(preview) { true }
        #expect(f.starts == 1 && f.calls.filter { $0 == "refresh_device_status" }.count == 1 && f.calls.filter { $0 == "collect_gprs_device_status" }.count == 1)
    }

    @Test func recordWithoutStatusIsLeftToTheService() async throws {
        f.online = "null"
        f.device = f.device.swap(#""consume_status":1,"#, "")
        try await f.begin()
        #expect(f.starts == 1 && f.state.use?.stage == .active)
    }

    @Test func maintenanceOnRecheckStopsBeforeProbe() async throws {
        let original = f.device
        f.device = original.swap(#""status":1"#, #""status":3"#)
        let preview = try await f.inspect()
        f.device = original.swap(#""status":1"#, #""status":6"#)
        await f.control.start(preview) { true }
        #expect(f.state.preview?.block == .maintenance && !f.calls.contains("collect_gprs_device_status") && f.starts == 0)
    }

    @Test func leavingDuringRefreshPreventsOrdering() async throws {
        f.online = "null"
        f.refreshed = f.device
        f.device = f.device.swap(#""consume_status":1"#, #""consume_status":2"#)
        f.hook = { [f] in if $0 == "refresh_device_status" { f.control.leave() } }
        try await f.begin()
        #expect(f.calls.contains("refresh_device_status") && f.starts == 0 && f.vault.water.isEmpty)
    }

    @Test func refreshAboutAnotherDeviceCannotFreeABusyShower() async throws {
        f.online = "null"
        let idle = f.device
        f.device = idle.swap(#""consume_status":1"#, #""consume_status":2"#)
        for bad in [idle.swap(f.deviceId, "other1"), idle.swap("campus", "other"), idle.swap("bath", "washer")] {
            f.refreshed = bad
            try await f.begin()
            #expect(f.starts == 0 && f.state.problem == .busy && f.vault.water.isEmpty, "\(bad)")
        }
    }

    @Test func liveStatesAreToldApart() async throws {
        f.refreshed = f.device
        let cases: [(String, String, BathProblem)] = [(#""status":1"#, #""status":3"#, .offline), (#""status":1"#, #""status":6"#, .maintenance),
            (#""consume_status":1"#, #""consume_status":2"#, .busy), (#""appointment_status":1"#, #""appointment_status":2"#, .reserved),
            (#""repair_status":0"#, #""repair_status":1"#, .repair)]
        for (old, new, reason) in cases {
            f.online = f.device.swap(old, new)
            try await f.begin()
            #expect(f.state.problem == reason && f.state.fault?.code.hasPrefix("LIVE-S") == true && f.starts == 0 && !f.calls.contains("refresh_device_status"), "\(new)")
        }
    }

    @Test func projectWithoutEchoStillNeedsRouting() async throws {
        f.device = f.device.swap(#""project_id":"campus","#, "")
        try await f.begin()
        #expect(f.starts == 1)
        let other = BathFixture()
        other.device = f.device
        other.vault.session!.project.serverAppid = ""
        other.vault.session!.project.projectId = ""
        let control = other.restored()
        await control.inspect(other.ref)
        #expect(control.state.preview?.block == .project && !other.calls.contains("get") && other.starts == 0)
    }

    @Test func missingTypeNeedsProof() async throws {
        f.device = f.device.swap(#""consume_type":"bath","#, "")
        await blocked()
        let valid = f.price.swap("{", #"{"consume_type":"bath","#)
        f.price = valid.swap(#""device_id":"0000042","#, "")
        await blocked()
        f.price = valid.swap("bath", "washer")
        await blocked()
        f.price = valid
        try await f.begin()
        #expect(f.starts == 1)
    }

    @Test func roomListCanProveTheType() async throws {
        f.device = f.device.swap(#""project_id":"campus","consume_type":"bath""#, #""building_id":"b","floor_id":"f","room_id":"r""#)
        let row = #"{"device_id":"0000042","room_id":"r"}"#
        for bad in ["[]", "[\(row),\(row)]", "[\(row)]".swap(f.deviceId, "other1"), #"[{"device_id":"0000042","consume_type":"washer"}]"#,
                    #"{"devices":[{"device_id":"0000042","project_id":"other"}]}"#, #"[{"device_id":"0000042","room_id":"other"}]"#] {
            f.showers = bad
            await blocked(bad)
        }
        f.showers = #"{"devices":[\#(row)]}"#
        try await f.begin()
        #expect(f.starts == 1 && f.problems == [])
    }

    @Test func unclearTariffsAreRefused() async {
        let good = f.price
        for bad in [good.swap(f.deviceId, "different1"), "[\(good),\(good)]", "{}", good.swap("元/升", ""), good.swap("元/升", "未知"), good.swap(":6,", ":-1,"),
                    good.swap(":6,", ":0,"), good.swap(":6,", ":0.7,"), good.swap(#""pre_deduct_fen":300,"#, ""), good.swap(":200}", ":null}"),
                    good.swap(#""unit_price_fen":6"#, #""unit_price_fen":6,"price":15"#)] {
            f.price = bad
            await blocked(bad)
        }
        #expect(!f.calls.contains("query_pay_method"))
    }

    @Test func onlyTheVerifiedBalanceMayPay() async {
        let good = f.methods, mode = #""consume_mode":0"#
        for bad in [good.swap("balance", "card"), good.swap(#""is_hidden":false"#, #""is_hidden":true"#), good.swap("6.25", "0"), good.swap("6.25", "2.99"),
                    good.swap("6.25", "1.234"), good.swap("6.25", "null"), good.swap(mode + ",", ""), good.swap(mode, #""consume_mode":5"#),
                    good.swap(mode, mode + #","enabled":0"#), good.swap(mode, mode + #","balance_fen":999"#), good.swap(mode, mode + #","is_hidden":1"#),
                    good.swap(#""balance":6.25"#, #""balance":6.25,"enabled":false"#), good.swap(mode, mode + #","pay_channel":2"#),
                    good.swap(mode, mode + #","card_no":"example""#), good.swap(mode, mode + #","device_id":"different1""#),
                    #"[{"name":"balance","balance_fen":900,"consume_mode":0},{"name":"balance","balance_fen":900,"consume_mode":0}]"#] {
            f.methods = bad
            await blocked(bad)
        }
        f.methods = good
        f.pending = #"{"orders":[{"order_id":"pending"}]}"#
        await blocked()
        #expect(f.state.preview?.block == .pendingPay)
    }

    @Test func orderListsMustBeRecognised() async {
        for broken in ["{}", "null", #"{"rows":null}"#, #"{"rows":[],"orders":[]}"#, "[null]", "[{}]", #"{"result":true}"#, #"{"list":[42]}"#,
                       #"{"order_id":""}"#, #"{"total":1,"orders":[]}"#, #"{"count":"invalid","rows":[]}"#] {
            f.active = broken
            await blocked(broken)
            f.active = "[]"
            f.pending = broken
            await blocked(broken)
            f.pending = "[]"
        }
        for broken in ["no response", "{}", #"{"result":false,"data":[]}"#, #"{"data":[]}"#, #"{"result":true}"#, #"{"result":true,"data":null}"#] {
            f.raw = { $0 == "get_staff_consumeing" ? broken : nil }
            await blocked(broken)
        }
    }

    @Test func otherOrdersNeverYieldAStop() async {
        for bad in ["[\(f.detail),\(f.detail)]", "[\(f.detail.swap("bath", "laundry"))]", #"[{"order_id":"unknown"}]"#, "[\(f.detail.swap(#""net_type":1"#, #""net_type":4"#))]"] {
            f.active = bad
            await blocked(bad)
            #expect(f.state.use?.stage == .other && f.state.use?.canEnd == false)
        }
    }

    @Test func changesAndExpiryNeedANewDecision() async throws {
        let first = try await f.inspect()
        f.price = f.price.swap(":6,", ":8,")
        await f.control.start(first) { true }
        #expect(f.state.problem == .changed && f.state.preview?.terms?.unitPriceFen == 8)
        let refreshed = f.state.preview!
        await f.control.start(first) { true }
        f.now += 100
        await f.control.start(refreshed) { true }
        #expect(f.state.problem == .changed)
        await f.control.start(BathPreview(device: refreshed.device, terms: refreshed.terms)) { true }
        #expect(f.starts == 0 && !f.calls.contains("collect_gprs_device_status"))
        let current = f.state.preview!
        f.methods = f.methods.swap("6.25", "7.50")
        await f.control.start(current) { true }
        #expect(f.starts == 0 && f.state.problem == .changed && f.state.preview?.terms?.balanceFen == 750)
    }

    @Test func backgroundingInvalidatesTaps() async throws {
        let first = try await f.inspect()
        f.control.leave()
        await f.control.start(first) { true }
        #expect(f.starts == 0)
        let second = try await f.inspect()
        await f.control.start(second) { false }
        #expect(!f.calls.contains("collect_gprs_device_status"))
        let away = Gate()
        f.hook = { if $0 == "collect_gprs_device_status" { away.open() } }
        await f.control.start(second) { !away.isOpen }
        #expect(away.isOpen && f.starts == 0 && f.vault.water.isEmpty)
    }

    @Test func oldQuotesDieWithTheLogin() async throws {
        let first = try await f.inspect()
        f.account.signOut()
        await f.control.start(first) { true }
        f.vault.session = BathFixture.session
        let fresh = f.restored()
        await fresh.start(first) { true }
        #expect(f.starts == 0 && !f.calls.contains("collect_gprs_device_status"))
        let preview = try await f.inspect(fresh)
        var other = BathFixture.session
        other.user.id = "other-user"
        f.api.use(other)
        await fresh.start(preview) { true }
        #expect(f.starts == 0)
    }

    @Test func leavingDuringTheWriteRollsBackOnlyUnsentActions() async throws {
        let away = Gate()
        f.vault.onCommit = { away.open() }
        await f.control.start(try await f.inspect()) { !away.isOpen }
        #expect(f.starts == 0 && f.vault.water.isEmpty && !f.state.unresolved)
        f.vault.onCommit = nil
        try await f.begin()
        let stored = f.vault.water
        f.active = "[\(f.detail)]"
        let gone = Gate()
        f.vault.onCommit = { gone.open() }
        await f.control.end(f.state.use!) { !gone.isOpen }
        #expect(f.ends == 0 && f.vault.water == stored)
        await f.control.checkOrder()
        #expect(f.state.use?.canEnd == true)
    }

    @Test func storageFailureIsNeverAnEmptyJournal() async throws {
        f.vault.persists = false
        try await f.begin()
        #expect(f.starts == 0 && f.state.problem == .storage)
        f.vault.water[f.account.login.connection!.owner] = "damaged"
        await f.control.inspect(f.ref)
        #expect(f.state.problem == .storage && f.state.preview == nil)
    }

    @Test func lostWakeIsNoReasonToRefuseButAStatedOneIs() async throws {
        for (old, new) in [(#""status":1"#, #""status":3"#), (#""consume_status":1"#, #""consume_status":2"#)] {
            f.online = f.device.swap(old, new)
            try await f.begin()
            #expect(f.starts == 0 && f.vault.water.isEmpty)
        }
        f.online = nil
        f.hook = { if $0 == "collect_gprs_device_status" { throw URLError(.notConnectedToInternet) } }
        try await f.begin()
        #expect(f.starts == 1)
    }

    @Test func insecureProjectsAreRefused() async {
        for change in [{ (p: inout WhxinnaProject) in p.serverAddr = "http://project.invalid" }, { $0.serverAddr = "https://else@project.invalid" }, { $0.sessionSecret = "" }] {
            var session = BathFixture.session
            change(&session.project)
            f.vault.session = session
            let other = f.restored()
            await other.inspect(f.ref)
            #expect(other.state.preview == nil)
        }
        #expect(f.calls.isEmpty)
    }

    @Test func unidentifiableCreateBlocksRetry() async throws {
        f.create = #"{"status":"consuming","order_id":"test-order","device_id":"other1"}"#
        try await f.begin()
        #expect(f.state.use?.stage == .startUnknown)
        await f.control.checkOrder(manual: true)
        await f.control.inspect(f.ref)
        #expect(f.starts == 1 && !f.vault.water.isEmpty && !f.calls.contains("get_bill_detail_by_id") && f.state.preview == nil && f.state.unresolved)
    }

    // MARK: 错误说明

    func refuse(_ name: String, _ message: String = "设备繁忙,请稍后重试") { f.raw = { $0 == name ? #"{"result":false,"err_msg":"refused","msg":"\#(message)"}"# : nil } }

    @Test func everyStepNamesItself() async throws {
        for (call, code) in ["get_staff_consumeing": "ORDERS", "get_by_id": "DEVICE", "get": "RULE", "query_pay_method": "PAY", "query_pending_order": "PENDING"] {
            refuse(call)
            await f.control.inspect(f.ref)
            #expect(f.state.problem == .rejected && f.state.fault?.code == "\(code)-REFUSED" && f.state.fault?.reply.contains("设备繁忙") == true)
        }
        f.raw = nil
        try await f.inspect()
        #expect(f.state.fault == nil)
    }

    @Test func transportFailuresAreToldApart() async {
        for (error, problem, code) in [(URLError(.networkConnectionLost), BathProblem.network, "CONNECT"), (URLError(.cannotFindHost), .network, "DNS"),
                                       (URLError(.timedOut), .timeout, "TIMEOUT"), (URLError(.secureConnectionFailed), .network, "TLS"),
                                       (URLError(.badServerResponse), .unconfirmed, "DATA")] {
            f.hook = { if $0 == "get_by_id" { throw error } }
            await f.control.inspect(f.ref)
            #expect(f.state.problem == problem && f.state.fault?.code == "DEVICE-\(code)" && f.state.fault?.reply == "")
        }
    }

    @Test func unknownDeviceAndExpiredLoginAreNotNetworkFaults() async {
        f.device = "null"
        await f.control.inspect(f.ref)
        #expect(f.state.problem == .device && f.state.fault?.code == "DEVICE-DATA")
        f.raw = { $0 == "get_by_id" ? #"{"result":false,"err_msg":"login_timeout","msg":""}"# : nil }
        await f.control.inspect(f.ref)
        #expect(f.state.problem == .identity && f.account.login.connection == nil)
    }

    @Test func repliesHideLongNumbers() async {
        refuse("get", "用户13800000000的设备 0000042 未配置")
        await f.control.inspect(f.ref)
        #expect(f.state.fault!.reply.groups("[0-9]{6}") == nil)
    }

    @Test func refusedStartDoesNotBlockTheNext() async throws {
        refuse("create_order")
        try await f.begin()
        #expect(f.starts == 1 && f.state.problem == .rejected && f.state.fault?.code == "START-REFUSED" && f.state.use == nil && f.vault.water.isEmpty)
        f.raw = nil
        try await f.begin()
        #expect(f.state.use?.stage == .active && f.starts == 2)
    }

    @Test func refusedStartKeepsItsMarkerWhenUnverified() async throws {
        let preview = try await f.inspect()
        refuse("create_order")
        f.hook = { [f] in if $0 == "create_order" { f.active = "[\(f.detail)]" } }
        await f.control.start(preview) { true }
        #expect(f.state.unresolved && !f.vault.water.isEmpty && f.starts == 1)

        let g = BathFixture()
        let second = try await g.inspect()
        let sent = Gate()
        g.raw = { $0 == "create_order" ? #"{"result":false,"err_msg":"refused","msg":"x"}"# : nil }
        g.hook = {
            if $0 == "create_order" { sent.open() }
            if sent.isOpen, $0 == "get_staff_consumeing" { throw URLError(.networkConnectionLost) }
        }
        await g.control.start(second) { true }
        #expect(g.state.unresolved && !g.vault.water.isEmpty)
    }

    @Test func brokenReplyAfterStartIsUnknown() async throws {
        f.raw = { $0 == "create_order" ? "not json" : nil }
        try await f.begin()
        #expect(f.state.use?.stage == .startUnknown && !f.vault.water.isEmpty)
    }

    @Test func refusedStopCanBeRepeated() async throws {
        try await f.begin()
        f.active = "[\(f.detail)]"
        refuse("remote_end_order")
        await f.control.end(f.state.use!) { true }
        #expect(f.ends == 1 && f.state.fault?.code == "STOP-REFUSED" && f.state.use?.canEnd == true)
        f.raw = nil
        f.hook = { [f] in if $0 == "remote_end_order" { f.detail = f.record("finished", #","pay_money_fen":88"#) } }
        await f.control.end(f.state.use!) { true }
        #expect(f.ends == 2 && f.state.use?.stage == .finished)
    }

    @Test func everyStartThatStopsHasACode() async throws {
        let idle = f.device
        f.online = "null"
        func code(_ expected: String, _ problem: BathProblem, wake: ((BathFixture) -> Void)? = nil, _ change: (BathFixture) -> Void = { _ in }) async throws {
            f.device = idle
            f.create = #"{"order_id":"test-order","status":"consuming"}"#
            f.vault.water = [:]
            f.hook = nil
            let control = f.restored()
            let preview = try await f.inspect(control)
            change(f)
            if let wake { f.hook = { [f] in if $0 == "collect_gprs_device_status" { wake(f) } } }
            await control.start(preview) { true }
            #expect(control.state.problem == problem && control.state.fault?.code == expected, "\(expected) \(String(describing: control.state.fault))")
        }
        let status = #""status":1"#
        try await code("DEVICE-S3-C1-A1-R0", .offline, wake: { $0.device = idle.swap(status, #""status":3"#) })
        try await code("DEVICE-S6-C1-A1-R0", .maintenance, wake: { $0.device = idle.swap(status, #""status":6"#) })
        try await code("DEVICE-S9-C1-A1-R0", .unavailable, wake: { $0.device = idle.swap(status, #""status":9"#) })
        try await code("LIVE-NET", .changed, wake: { $0.device = idle.swap(#""net_type":1"#, #""net_type":5"#) })
        try await code("DEVICE-DATA", .device, wake: { $0.device = "null" })
        try await code("DEVICE-CONNECT", .network, wake: { $0.hook = { if $0 == "get_by_id" { throw URLError(.networkConnectionLost) } } })
        try await code("QUOTE-TERMS", .changed) { $0.price = $0.price.swap(":6,", ":8,") }
        try await code("QUOTE-EXPIRED", .changed) { $0.now += 100 }
        try await code("ORDERS-OTHER-2", .otherOrder) { $0.active = "[\($0.detail),\($0.detail)]" }
        f.active = "[]"
        try await code("STORE-WRITE", .storage) { $0.vault.persists = false }
        f.vault.persists = true
        #expect(f.starts == 0)
        try await code("START-REPLY-ORDER", .unconfirmed) { $0.create = "null" }
        try await code("START-REPLY-DEVICE", .unconfirmed) { $0.create = #"{"order_id":"test-order","device_id":"other1"}"# }
        try await code("START-REPLY-TYPE", .unconfirmed) { $0.create = #"{"order_id":"test-order","type":"laundry"}"# }
        try await code("BILL-MISMATCH-ORDER", .unconfirmed) { $0.detail = $0.record("consuming").swap("test-order", "another") }
    }

    @Test func openPageIsToldWhyNothingWasOrdered() async throws {
        let preview = try await f.inspect(), away = Gate()
        f.hook = { if $0 == "collect_gprs_device_status" { away.open() } }
        await f.control.start(preview) { !away.isOpen }
        #expect(f.state.fault?.code == "START-LEFT" && f.starts == 0)
    }

    @Test func slowControllerDoesNotUseUpTheDecisionTime() async throws {
        let preview = try await f.inspect()
        f.now += 80
        f.hook = { [f] in if $0 == "collect_gprs_device_status" { f.now += 30 } }
        await f.control.start(preview) { true }
        #expect(f.starts == 1)
    }
}
