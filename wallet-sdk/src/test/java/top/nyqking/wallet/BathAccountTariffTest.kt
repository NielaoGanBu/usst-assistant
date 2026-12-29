package top.nyqking.wallet

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Reply shapes of the current service: no water type on the device, no device on the bill. Values are synthetic. */
class BathAccountTariffTest {
    private val order = "20261229120000" + "0000000042" + "00000001"

    private fun rule(group: Int, price: String = "0.07", type: Int = 0) =
        """{"device_type":$type,"device_group_id":$group,"charge_option":"metering","charge_money":5.0,"charge_units":[{"price":$price,"value":1}]}"""

    private fun profile(vararg rules: String, balance: String = "17.4900", coupons: Int = 0) =
        """{"id":"test-user","project_id":"other-numbering","balance":"$balance","cash_coupon_count":$coupons,"ChargeRules":[${rules.joinToString(",")}]}"""

    private fun BathFixture.current(group: Int = 1001) {
        device = """{"device_id":"$deviceId","device_name":"201","device_type":0,"net_type":64,"net_module":"4,6","status":0,"consume_status":1,"group_id":$group,"primary_consume_net_type":1,"building_name":"1号楼"}"""
            .replace("\"net_module\":\"4,6\"", "\"net_module\":\"4,1\"")
        account = profile(rule(0), rule(1001, "0.05"))
        online = "null"
        refreshed = "null"
        methods = "[]"
        payChannel = null
        orderType = null
        orderId = order
        create = """{"order_id":"$order","status":"created","balance":"12.4900"}"""
        raw = { call ->
            when (call) {
                "get" -> """{"result":false,"err_msg":"error_staff_groupid","msg":""}"""
                "get_bill_detail_by_id" -> """{"result":true,"data":$detail}"""
                else -> null
            }
        }
    }

    private fun bill(status: String, money: String = "0.0") =
        """{"order_id":"$order","consume_type":"bath","status":"$status","consume_money":$money,"charge_money":5.0,"pay_channel":0}"""

    @Test fun theTariffOfTheDeviceGroupIsReadFromTheAccount() = bathTest {
        current()
        val preview = inspect()
        assertEquals(5, preview.terms?.unitPriceFen)
        assertEquals("升", preview.terms?.unit)
        assertEquals(500, preview.terms?.preDeductFen)
        assertEquals(1749, preview.terms?.balanceFen)
        assertEquals("正常", preview.device.status)
        assertFalse("get" in calls)
        assertEquals(0, starts)
    }

    @Test fun anUnlistedGroupNeverShowsAGuessedPriceAndNamesItself() = bathTest {
        current(group = 7)
        control.inspect(ref)
        assertEquals(BathProblem.PRICE, state.preview?.block)
        assertEquals("RULE-T0-G7-N2", state.preview?.fault?.code)
        account = profile(rule(0), rule(1001))
        control.inspect(ref)
        assertEquals(7, state.preview?.terms?.unitPriceFen)
        account = profile(rule(0, type = 3))
        control.inspect(ref)
        assertEquals("RULE-T0-G7-N0", state.preview?.fault?.code)
    }

    @Test fun malformedTariffsAreNeverFreeAndFractionsAreShownExactly() = bathTest {
        current()
        for (price in listOf("0", "-1", "null", "\"x\"")) {
            account = profile(rule(1001, price), rule(3, type = 3))
            control.inspect(ref)
            assertEquals(price, BathProblem.PRICE, state.preview?.block)
        }
        account = profile(rule(1001, "0.0355"))
        assertEquals("0.0355", inspect().terms?.exactPrice)
    }

    @Test fun aShowerCanBeStartedStoppedAndSettledWithoutDeviceOnTheBill() = bathTest {
        current()
        detail = bill("created")
        begin()
        assertEquals(1, starts)
        assertEquals(BathStage.WAITING_START, state.use?.stage)
        detail = bill("consuming", "0.05")
        control.checkOrder()
        assertTrue(state.use!!.canEnd)
        hook = { if (it == "remote_end_order") detail = bill("finished", "0.1449") }
        control.end(state.use!!) { true }
        assertEquals(1, ends)
        assertEquals(BathStage.FINISHED, state.use?.stage)
        assertEquals(14L, state.use?.feeFen)
        assertTrue(data.isEmpty())
    }

    @Test fun nothingInTheOpenListKeepsTheWaterOn() = bathTest {
        current()
        val running = bill("consuming")
        val past = """{"order_id":"past","consume_type":"bath","status":"finished"}"""
        val base = running.dropLast(1)
        // STOP-ORDERS-1: the row of the running order names some values differently from its bill.
        for (list in listOf("[]", "[$running]", "[$past,$running]", "[$past]", "[{}]",
            "[$base,\"net_type\":64}]", "[$base,\"device_id\":\"42\"}]", "[$base,\"cmd\":\"0\"}]",
            "[${running.replace("consuming", "created")}]", "[${running.replace("\"bath\"", "\"0\"")}]",
            "[${running.replace(order, "another")},$running]")) {
            data.clear()
            calls.clear()
            active = "[]"
            detail = running
            hook = {}
            val fresh = restored()
            fresh.start(inspect(fresh)) { true }
            active = list
            hook = { if (it == "remote_end_order") detail = bill("finished", "0.14") }
            fresh.end(fresh.state.value.use!!) { true }
            assertEquals(list, 1, ends)
            assertEquals(list, BathStage.FINISHED, fresh.state.value.use?.stage)
            assertNull(fresh.state.value.problem)
            assertTrue(data.isEmpty())
        }
    }

    @Test fun aStopIsFollowedUntilItsBillIsSettledAndIsSentOnce() = bathTest {
        current()
        detail = bill("consuming")
        begin()
        var reads = 0
        hook = { name ->
            if (ends > 0 && name == "get_bill_detail_by_id") {
                reads++
                if (reads == 3) detail = bill("finished", "null")
                if (reads == 5) detail = bill("finished", "0.14")
            }
        }
        control.end(state.use!!) { true }
        assertEquals(1, ends)
        assertEquals(BathStage.FINISHED, state.use?.stage)
        assertEquals(14L, state.use?.feeFen)
        assertEquals(5, reads)
    }

    @Test fun aStopWithoutSettlementEndsItsLookupsAndCanBeRepeatedAfterACheck() = bathTest {
        current()
        detail = bill("consuming")
        begin()
        val before = calls.count { it == "get_bill_detail_by_id" }
        control.end(state.use!!) { true }
        assertEquals(BathStage.END_UNKNOWN, state.use?.stage)
        assertFalse(state.busy)
        assertEquals(8, calls.count { it == "get_bill_detail_by_id" } - before)
        control.checkOrder(manual = true)
        control.end(state.use!!) { true }
        assertEquals(2, ends)
    }

    @Test fun leavingThePageEndsTheLookupsButNotTheRecord() = bathTest {
        current()
        detail = bill("consuming")
        begin()
        var front = true
        hook = { if (it == "remote_end_order") front = false }
        val before = calls.count { it == "get_bill_detail_by_id" }
        control.end(state.use!!) { front }
        assertEquals(2, calls.count { it == "get_bill_detail_by_id" } - before)
        assertEquals(BathStage.END_UNKNOWN, state.use?.stage)
        assertEquals(1, data.size)
    }

    @Test fun aStopRefusedBecauseTheShowerHadEndedShowsTheBill() = bathTest {
        current()
        detail = bill("consuming")
        begin()
        val answers = raw
        raw = { if (it == "remote_end_order") """{"result":false,"msg":"订单已结束"}""" else answers?.invoke(it) }
        hook = { if (it == "remote_end_order") detail = bill("finished", "0.14") }
        control.end(state.use!!) { true }
        assertEquals(BathStage.FINISHED, state.use?.stage)
        assertNull(state.problem)
        assertTrue(data.isEmpty())
    }

    @Test fun aRefusedStopIsReportedUnlessTheBillSaysThatItEnded() = bathTest {
        current()
        detail = bill("consuming")
        begin()
        val answers = raw
        raw = { if (it == "remote_end_order") """{"result":false,"msg":"设备繁忙"}""" else answers?.invoke(it) }
        for (status in listOf("consuming", "created")) {
            detail = bill("consuming")
            control.checkOrder(manual = true)
            hook = { if (it == "remote_end_order") detail = bill(status) }
            control.end(state.use!!) { true }
            assertEquals(status, "STOP-REFUSED", state.fault?.code)
            assertEquals(1, data.size)
        }
    }

    @Test fun anUnusableOpenRowNamesTheField() = bathTest {
        current()
        active = """[{"order_id":"$order","consume_type":"laundry","status":"consuming"}]"""
        control.inspect(ref)
        assertEquals("ORDERS-OTHER-1-DEVICE-TYPE", state.fault?.code)
        assertEquals(0, starts)
    }

    @Test fun anotherOrderDeviceOrTypeOnTheBillIsStillRejected() = bathTest {
        current()
        detail = bill("consuming")
        begin()
        val good = detail
        for (bad in listOf(good.replace(order, "another-order"), good.dropLast(1) + ",\"device_id\":\"0000043\"}",
            good.replace("\"bath\"", "\"laundry\""), good.dropLast(1) + ",\"net_type\":5}")) {
            detail = bad
            control.checkOrder(manual = true)
            assertFalse(bad, state.use!!.canEnd)
            assertEquals(1, data.size)
        }
        detail = good
        control.checkOrder(manual = true)
        assertTrue(state.use!!.canEnd)
    }

    @Test fun aDeclinedWakeStillNeedsAnIdleDeviceRecord() = bathTest {
        current()
        val idle = device
        detail = bill("consuming")
        val answers = raw!!
        raw = { if (it == "collect_gprs_device_status" || it == "refresh_device_status")
            """{"result":false,"err_msg":"device_busy"}""" else answers(it) }
        hook = { if (it == "collect_gprs_device_status") device = idle.replace("\"consume_status\":1", "\"consume_status\":2") }
        begin()
        assertEquals(0, starts)
        assertEquals(BathProblem.BUSY, state.problem)
        assertEquals("DEVICE-S0-C2-A0-R0", state.fault?.code)
        assertTrue(data.isEmpty())
        hook = {}
        device = idle
        begin()
        assertEquals(1, starts)
    }

    @Test fun noAnswerToTheWakeCanStopAnIdleShower() = bathTest {
        current()
        detail = bill("consuming")
        val answers = raw!!
        // A sentence instead of data is what used to end here, without any code.
        for (wake in listOf("""{"result":true,"data":null}""", """{"result":true,"data":"设备已唤醒"}""",
            """{"result":true,"data":"ok!"}""", """{"result":true}""", "<html>", """{"result":false,"msg":"无响应"}""",
            """{"result":true,"data":{"status":"success"}}""", """{"result":true,"data":{"id":"77","status":3}}""")) {
            data.clear()
            calls.clear()
            raw = { if (it == "collect_gprs_device_status") wake else answers(it) }
            restored().let { fresh ->
                fresh.start(inspect(fresh)) { true }
                assertEquals(wake, BathStage.ACTIVE, fresh.state.value.use?.stage)
            }
            assertEquals(wake, 1, starts)
            assertEquals(1, calls.count { it == "collect_gprs_device_status" })
            assertFalse("refresh_device_status" in calls)
        }
    }

    @Test fun aSoleBalanceIsNotNamedInTheOrder() = bathTest {
        current()
        methods = """[{"name":"balance"}]"""
        detail = bill("consuming")
        begin()
        assertEquals(1, starts)
    }

    @Test fun theOrderUsesTheChannelOfTheServiceApplication() = bathTest {
        current()
        detail = bill("consuming")
        val base = device
        for ((fields, channel) in listOf(
            """"net_type":6,"net_module":"4,6","primary_consume_net_type":0""" to "6",
            """"net_type":4,"net_module":"4,6","primary_consume_net_type":4""" to "6",
            """"net_type":6,"net_module":"7,6","primary_consume_net_type":null""" to "1",
            """"net_type":6,"net_module":"5,6"""" to "6",
            """"net_type":64,"net_module":"4,1","primary_consume_net_type":16""" to "16",
        )) {
            data.clear()
            calls.clear()
            network = channel
            device = base.replace(Regex("\"net_type\".*?\"4,1\""), fields.substringBefore(",\"primary"))
                .replace("\"primary_consume_net_type\":1", "\"primary_consume_net_type\":" +
                    fields.substringAfter("primary_consume_net_type\":", "0"))
            restored().let { it.start(inspect(it)) { true } }
            assertEquals(fields, 1, starts)
        }
        data.clear()
        device = base.replace("\"net_module\":\"4,1\"", "\"net_module\":\"4\"")
            .replace("\"net_type\":64", "\"net_type\":4").replace("\"primary_consume_net_type\":1", "\"primary_consume_net_type\":0")
        restored().let {
            it.inspect(ref)
            assertEquals("DEVICE-NET-P0-N4-M4", it.state.value.preview?.fault?.code)
        }
    }

    @Test fun hiddenBalanceIsNotReplacedByAnotherPayment() = bathTest {
        current()
        for (listed in listOf("""[{"name":"balance","extensions":{"is_hidden":true}}]""", """[{"name":"alipay_withhold"}]""")) {
            methods = """{"pay_methods":$listed}"""
            control.inspect(ref)
            assertEquals(BathProblem.PAYMENT, state.preview?.block)
        }
        methods = """{"pay_methods":[{"name":"balance"},{"name":"alipay_withhold"}]}"""
        payChannel = "balance"
        detail = bill("consuming")
        begin()
        assertEquals(1, starts)
    }

    @Test fun couponsCanPayWhenTheBalanceIsEmpty() = bathTest {
        current()
        account = profile(rule(1001), balance = "0.0000")
        control.inspect(ref)
        assertEquals(BathProblem.INSUFFICIENT, state.preview?.block)
        account = profile(rule(1001), balance = "0.0000", coupons = 2)
        assertEquals(2, inspect().terms?.coupons)
    }

    @Test fun anotherKindOfDeviceIsNotAShower() = bathTest {
        current()
        device = device.replace("\"device_type\":0", "\"device_type\":3")
        control.inspect(ref)
        assertEquals(BathProblem.UNSUPPORTED, state.preview?.block)
        assertNull(state.preview?.terms)
    }

    @Test fun aLostStartIsMatchedThroughTheDeviceInItsOrderNumber() = bathTest {
        current()
        create = "{}"
        begin()
        assertEquals(BathStage.START_UNKNOWN, state.use?.stage)
        now += 120_000
        val at = "1970-01-01 08:00:20"
        detail = bill("finished", "0.14").dropLast(1) + ",\"create_at\":\"$at\"}"
        history = "[" + detail.replace(",\"pay_channel\":0", "").replace(order, order.replace("0000000042", "0000000043")) + "]"
        control.checkOrder(manual = true)
        assertEquals(BathStage.START_UNKNOWN, state.use?.stage)
        history = "[" + detail.replace(",\"pay_channel\":0", "") + "]"
        control.checkOrder(manual = true)
        assertEquals(BathStage.REVIEW_RECEIPT, state.use?.stage)
        assertEquals(1, starts)
    }
}
