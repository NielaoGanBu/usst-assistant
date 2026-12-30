import Foundation
import Testing
@testable import UsstCore

@MainActor @Suite struct BathControlTests {
    let f = BathFixture()
    func done() { #expect(f.problems == []) }

    @Test func passiveChecksNeverStartOrStop() async throws {
        try await f.inspect()
        f.control.leave()
        f.hook = { _ in throw URLError(.networkConnectionLost) }
        await f.control.checkOrder()
        #expect(f.state.use == nil && f.state.problem == nil)
        await f.control.checkOrder(manual: true)
        #expect(f.state.problem == .network)
        f.hook = nil
        for rows in ["[]", "[\(f.record("finished"))]", "[\(f.record("cancelled"))]", "[\(f.record("refund"))]"] {
            f.active = rows
            await f.control.checkOrder()
            #expect(f.state.use == nil && f.state.problem == nil && f.vault.water.isEmpty)
        }
        #expect(f.starts == 0 && f.ends == 0)
        done()
    }

    @Test func scanningOnlyReadsAndQuotes() async throws {
        let preview = try await f.inspect()
        #expect(preview.device.id == f.deviceId)
        #expect(preview.terms == BathTerms(unitPriceFen: 6, unit: "升", preDeductFen: 300, minimumFen: 200, balanceFen: 625))
        #expect(f.calls == ["get_staff_consumeing", "get_by_id", "get_user_detail_by_id", "get", "query_pay_method", "query_pending_order"])
        #expect(f.vault.water.isEmpty)
        done()
    }

    @Test func oneOrderSettlesOnce() async throws {
        let preview = try await f.inspect()
        await f.control.start(preview) { true }
        let use = try #require(f.state.use)
        #expect(use.stage == .active && use.feeFen == nil && use.walletPayment && !f.vault.water.isEmpty)
        await f.control.start(preview) { true }
        #expect(f.starts == 1)
        f.active = "[\(f.record("consuming"))]"
        f.hook = { [f] in if $0 == "remote_end_order" { f.detail = f.record("finished", #","pay_money":"1.27""#) } }
        await f.control.end(use) { true }
        await f.control.end(use) { true }
        #expect(f.ends == 1 && f.state.use?.stage == .finished && f.state.use?.feeFen == 127 && f.vault.water.isEmpty)
        f.control.leave()
        #expect(f.state.use?.stage == .finished)
        f.control.leave(dismissReceipt: true)
        #expect(f.state.use == nil)
        done()
    }

    @Test func acknowledgementsAreNotProof() async throws {
        f.create = #"{"order_id":"test-order"}"#
        f.detail = f.record("")
        try await f.begin()
        #expect(f.state.use?.stage == .startUnknown && f.state.use?.canEnd == false)
        f.detail = f.record("waiting_start")
        await f.control.checkOrder()
        #expect(f.state.use?.stage == .waitingStart)
        f.detail = f.record("consuming")
        f.active = "[\(f.detail)]"
        await f.control.checkOrder()
        await f.control.end(f.state.use!) { true }
        #expect(f.state.use?.stage == .endUnknown && f.ends == 1)
        await f.control.checkOrder()
        #expect(f.state.use?.canEnd == false)
        await f.control.checkOrder(manual: true)
        #expect(f.state.use?.canEnd == true && f.ends == 1)
        f.detail = f.record("finished")
        await f.control.checkOrder()
        #expect(f.state.use?.stage == .settling && !f.vault.water.isEmpty)
        f.detail = f.record("finished", #","pay_money_fen":0"#)
        await f.control.checkOrder()
        #expect(f.state.use?.feeFen == 0 && f.state.use?.stage == .finished)
        done()
    }

    @Test func doubleTapsCannotRepeatACommand() async throws {
        let preview = try await f.inspect()
        let another = f.restored()
        let otherPreview = try await f.inspect(another)
        let entered = Gate(), resume = Gate()
        f.hook = { if $0 == "create_order" { entered.open(); try await resume.wait() } }
        let first = Task { await f.control.start(preview) { true } }
        try await entered.wait()
        await f.control.start(preview) { true }
        await f.control.checkOrder()
        await another.start(otherPreview) { true }
        #expect(another.state.use?.stage == .startUnknown)
        resume.open()
        await first.value
        #expect(f.starts == 1 && f.state.use?.canEnd == true)
        f.active = "[\(f.detail)]"
        let ending = Gate(), finish = Gate()
        f.hook = { if $0 == "remote_end_order" { ending.open(); try await finish.wait() } }
        let use = f.state.use!
        let stop = Task { await f.control.end(use) { true } }
        try await ending.wait()
        await f.control.end(use) { true }
        finish.open()
        await stop.value
        #expect(f.ends == 1)
        done()
    }

    @Test func lostStartSurvivesSignOutAndIsNeverRetried() async throws {
        f.hook = { if $0 == "create_order" { throw URLError(.networkConnectionLost) } }
        try await f.begin()
        #expect(f.starts == 1 && f.state.use?.stage == .startUnknown && f.state.problem == .network && f.state.fault?.code == "START-CONNECT")
        f.account.signOut()
        f.vault.session = BathFixture.session
        let next = f.restored()
        await next.checkOrder()
        await next.inspect(f.ref)
        #expect(next.state.preview == nil && next.state.use?.stage == .startUnknown && f.starts == 1)
        f.active = #"{"rows":[\#(f.detail)]}"#
        await next.checkOrder(manual: true)
        #expect(next.state.use?.canEnd == true && f.starts == 1 && f.ends == 0)
        done()
    }

    @Test func timeoutWhileStoppingIsNotFinished() async throws {
        let client = f.restored(timeout: 0.4)
        await client.start(try await f.inspect(client)) { true }
        f.active = "[\(f.detail)]"
        f.hook = { if $0 == "remote_end_order" { try await Task.sleep(nanoseconds: 1_500_000_000) } }
        await client.end(client.state.use!) { true }
        #expect(client.state.use?.stage == .endUnknown && !client.state.busy && client.state.problem == .timeout && client.state.fault?.code == "STOP-TIMEOUT")
        let recovered = f.restored()
        await recovered.checkOrder()
        #expect(recovered.state.use?.stage == .endUnknown)
        f.active = "[]"
        f.detail = f.record("finished", #","pay_money_fen":219"#)
        await recovered.checkOrder()
        #expect(recovered.state.use?.stage == .finished && recovered.state.use?.feeFen == 219 && f.ends == 1 && f.starts == 1)
        done()
    }

    @Test func cancelledStartKeepsItsMarker() async throws {
        let preview = try await f.inspect()
        let entered = Gate()
        f.hook = { if $0 == "create_order" { entered.open(); try await Task.sleep(nanoseconds: 5_000_000_000) } }
        let job = Task { await f.control.start(preview) { true } }
        try await entered.wait()
        job.cancel()
        await job.value
        f.control.leave()
        await f.control.checkOrder()
        #expect(f.state.use?.stage == .startUnknown && !f.state.busy && !f.vault.water.isEmpty && f.starts == 1)
        done()
    }

    @Test func runningOrderComesFirst() async throws {
        f.active = "[\(f.detail)]"
        await f.control.inspect(f.ref)
        #expect(f.state.use?.stage == .active && f.state.preview == nil && !f.calls.contains("get_by_id"))
        #expect(f.starts == 0 && f.ends == 0)
        // 这一单自己的账单显示在用水，列表怎么写都不能挡住停水。
        f.active = "[\(f.detail.swap("test-order", "another"))]"
        await f.control.end(f.state.use!) { true }
        #expect(f.ends == 1 && f.state.unresolved && f.state.problem == nil)
        done()
    }

    @Test func orderAppearingJustBeforeCreateStopsIt() async throws {
        f.hook = { [f] in if $0 == "collect_gprs_device_status" { f.active = "[\(f.detail)]" } }
        try await f.begin()
        #expect(f.state.use?.stage == .active && f.starts == 0)
        done()
    }

    @Test func conflictingBillsNeverSettle() async throws {
        try await f.begin()
        let valid = f.record("finished", #","pay_money_fen":220"#)
        for bad in [valid.swap("test-order", "another"), valid.swap(f.deviceId, "other"), valid.swap("bath", "laundry"),
                    valid.swap(#""net_type":1"#, #""net_type":4"#), valid.swap(#""order_id":"test-order","#, ""),
                    f.record("finished", #","project_id":"other","pay_money_fen":10"#), f.record("finished", #","staff_id":"another","pay_money_fen":10"#),
                    f.record("finished", #","bill_id":"another","pay_money_fen":10"#), f.record("finished", #","order_status":"consuming","pay_money_fen":10"#),
                    f.record("finished", #","pay_channel_name":"card","pay_money_fen":10"#)] {
            f.detail = bad
            await f.control.checkOrder()
            #expect(f.state.unresolved, "\(bad)")
            await f.control.end(f.state.use!) { true }
            #expect(f.ends == 0 && !f.vault.water.isEmpty)
        }
    }

    @Test func missingFeeIsNotZero() async throws {
        try await f.begin()
        for fields in ["", #","amount_fen":999"#, #","pay_money":"-1""#, #","pay_money":"0.00001""#, #","pay_money_fen":1.1"#,
                       #","pay_money_fen":null"#, #","pay_money":1,"pay_money_fen":55"#] {
            f.detail = f.record("finished", fields)
            await f.control.checkOrder()
            #expect(f.state.use?.stage == .settling && f.state.use?.feeFen == nil && f.state.unresolved, "\(fields)")
        }
    }

    @Test func unpaidOrderBlocksAnother() async throws {
        f.detail = f.record("waiting_pay", #","pay_money":"1.50""#)
        try await f.begin()
        await f.control.inspect(f.ref)
        #expect(f.state.use?.stage == .needPay && f.state.use?.canEnd == false && f.state.preview == nil && f.starts == 1)
        f.detail = f.record("cancled")
        await f.control.checkOrder()
        #expect(f.state.use?.stage == .cancelled && f.state.use?.feeFen == nil && f.vault.water.isEmpty)
    }

    @Test func reviewedReceiptNeedsThePersonAndAgrees() async throws {
        f.hook = { if $0 == "create_order" { throw URLError(.networkConnectionLost) } }
        try await f.begin()
        f.hook = nil
        f.now += 120
        f.detail = f.record("finished", #","pay_money_fen":88,"create_at":"1970-01-01 08:00:12""#)
        f.history = "[\(f.detail)]"
        await f.control.checkOrder(manual: true)
        let use = try #require(f.state.use)
        #expect(use.stage == .reviewReceipt && use.feeFen == 88 && !f.vault.water.isEmpty)
        await f.control.confirmReceipt(use)
        #expect(f.state.use?.stage == .finished && f.vault.water.isEmpty)
        done()
    }
}
