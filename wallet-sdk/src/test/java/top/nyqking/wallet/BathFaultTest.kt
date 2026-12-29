package top.nyqking.wallet

import org.junit.Assert.*
import org.junit.Test
import java.io.IOException
import java.net.SocketTimeoutException
import java.net.UnknownHostException

/** "Check your network" is reserved for a real transport failure. */
class BathFaultTest {
    private fun refuse(name: String, message: String = "设备繁忙,请稍后重试") = { call: String ->
        if (call == name) """{"result":false,"err_msg":"refused","msg":"$message"}""" else null
    }

    @Test fun eachLookupReportsTheServiceAnswerAndItsOwnStage() = bathTest {
        for ((call, code) in listOf("get_staff_consumeing" to "ORDERS", "get_by_id" to "DEVICE", "get" to "RULE",
            "query_pay_method" to "PAY", "query_pending_order" to "PENDING")) {
            raw = refuse(call)
            control.inspect(ref)
            assertEquals(BathProblem.REJECTED, state.problem)
            assertEquals("$code-REFUSED", state.fault?.code)
            assertTrue(state.fault!!.reply.contains("设备繁忙"))
        }
        assertEquals(0, starts)
        raw = null
        inspect()
        assertNull(state.fault)
    }

    @Test fun transportFailuresAreToldApart() = bathTest {
        for ((error, expected) in listOf(
            IOException("reset") to (BathProblem.NETWORK to "DEVICE-CONNECT"),
            UnknownHostException("host") to (BathProblem.NETWORK to "DEVICE-DNS"),
            SocketTimeoutException("slow") to (BathProblem.TIMEOUT to "DEVICE-TIMEOUT"),
        )) {
            hook = { if (it == "get_by_id") throw error }
            control.inspect(ref)
            assertEquals(expected, state.problem to state.fault?.code)
            assertEquals("", state.fault?.reply)
        }
    }

    @Test fun anUnknownDeviceIsNotANetworkFault() = bathTest {
        device = "null"
        control.inspect(ref)
        assertEquals(BathProblem.DEVICE, state.problem)
        assertEquals("DEVICE-DATA", state.fault?.code)
    }

    @Test fun anExpiredLoginIsNotANetworkFault() = bathTest {
        raw = { if (it == "get_by_id") """{"result":false,"err_msg":"login_timeout","msg":""}""" else null }
        control.inspect(ref)
        assertEquals(BathProblem.IDENTITY, state.problem)
        assertEquals(WalletLogin.SignedOut, access.login.value)
    }

    @Test fun repliesNeverExposeLongNumbers() = bathTest {
        raw = refuse("get", "用户13800000000的设备 0000042 未配置")
        control.inspect(ref)
        assertFalse(Regex("[0-9]{6}").containsMatchIn(state.fault!!.reply))
    }

    @Test fun aRefusedStartDoesNotBlockTheNextShower() = bathTest {
        raw = refuse("create_order")
        begin()
        assertEquals(1, starts)
        assertEquals(BathProblem.REJECTED, state.problem)
        assertEquals("START-REFUSED", state.fault?.code)
        assertNull(state.use)
        assertTrue(data.isEmpty())
        raw = null
        begin()
        assertEquals(BathStage.ACTIVE, state.use?.stage)
        assertEquals(2, starts)
    }

    @Test fun aRefusedStartKeepsItsMarkerWhileAnOrderIsRunningOrUnverified() = bathTest {
        val preview = inspect()
        raw = refuse("create_order")
        hook = { if (it == "create_order") active = "[$detail]" }
        control.start(preview) { true }
        assertTrue(state.unresolved)
        assertTrue(data.isNotEmpty())
        assertEquals(1, starts)
    }

    @Test fun aRefusedStartKeepsItsMarkerWhenTheOrderListIsUnreachable() = bathTest {
        val preview = inspect()
        var sent = false
        raw = refuse("create_order")
        hook = {
            if (it == "create_order") sent = true
            if (sent && it == "get_staff_consumeing") throw IOException("lost")
        }
        control.start(preview) { true }
        assertTrue(state.unresolved)
        assertTrue(data.isNotEmpty())
    }

    @Test fun serverErrorAfterStartIsStillAnUnknownResult() = bathTest {
        raw = { if (it == "create_order") "not json" else null }
        begin()
        assertEquals(BathStage.START_UNKNOWN, state.use?.stage)
        assertTrue(data.isNotEmpty())
    }

    @Test fun aRefusedStopCanBeRepeatedByThePerson() = bathTest {
        begin()
        active = "[$detail]"
        raw = refuse("remote_end_order")
        control.end(state.use!!) { true }
        assertEquals(1, ends)
        assertEquals("STOP-REFUSED", state.fault?.code)
        assertTrue(state.use!!.canEnd)
        raw = null
        hook = { if (it == "remote_end_order") detail = record("finished", ""","pay_money_fen":88""") }
        control.end(state.use!!) { true }
        assertEquals(2, ends)
        assertEquals(BathStage.FINISHED, state.use?.stage)
    }

    @Test fun everyStartThatStopsHasACode() = bathTest {
        val idle = device
        online = "null"
        suspend fun code(expected: String, problem: BathProblem, change: () -> Unit) {
            device = idle
            create = """{"order_id":"test-order","status":"consuming"}"""
            data.clear()
            hook = {}
            val controller = restored()
            val preview = inspect(controller)
            change()
            controller.start(preview) { true }
            assertEquals(expected, problem to expected, controller.state.value.problem to controller.state.value.fault?.code)
        }
        fun afterWake(change: () -> Unit): () -> Unit = { hook = { if (it == "collect_gprs_device_status") change() } }
        code("DEVICE-S3-C1-A1-R0", BathProblem.OFFLINE, afterWake { device = idle.replace(""""status":1""", """"status":3""") })
        code("DEVICE-S6-C1-A1-R0", BathProblem.MAINTENANCE, afterWake { device = idle.replace(""""status":1""", """"status":6""") })
        code("DEVICE-S9-C1-A1-R0", BathProblem.UNAVAILABLE, afterWake { device = idle.replace(""""status":1""", """"status":9""") })
        code("LIVE-NET", BathProblem.CHANGED, afterWake { device = idle.replace(""""net_type":1""", """"net_type":5""") })
        code("DEVICE-DATA", BathProblem.DEVICE, afterWake { device = "null" })
        code("DEVICE-CONNECT", BathProblem.NETWORK, afterWake {
            hook = { if (it == "get_by_id") throw IOException("lost") } })
        code("QUOTE-TERMS", BathProblem.CHANGED) { price = price.replace(":6,", ":8,") }
        code("QUOTE-EXPIRED", BathProblem.CHANGED) { now += 100_000 }
        code("ORDERS-OTHER-2", BathProblem.OTHER_ORDER) { active = "[$detail,$detail]" }
        active = "[]"
        code("STORE-WRITE-IllegalStateException", BathProblem.STORAGE) { persist = false }
        persist = true
        assertEquals(0, starts)
        code("START-REPLY-ORDER", BathProblem.UNCONFIRMED) { create = "null" }
        code("START-REPLY-DEVICE", BathProblem.UNCONFIRMED) { create = """{"order_id":"test-order","device_id":"other1"}""" }
        code("START-REPLY-TYPE", BathProblem.UNCONFIRMED) { create = """{"order_id":"test-order","type":"laundry"}""" }
        code("BILL-MISMATCH-ORDER", BathProblem.UNCONFIRMED) { detail = record("consuming").replace("test-order", "another") }
    }

    @Test fun aPageThatStaysOpenIsToldWhyNothingWasOrdered() = bathTest {
        val preview = inspect()
        var front = true
        hook = { if (it == "collect_gprs_device_status") front = false }
        control.start(preview) { front }
        assertEquals("START-LEFT", state.fault?.code)
        assertEquals(0, starts)
    }

    @Test fun aSlowControllerDoesNotUseUpTheTimeThatThePersonTookToDecide() = bathTest {
        val preview = inspect()
        now += 80_000
        hook = { if (it == "collect_gprs_device_status") now += 30_000 }
        control.start(preview) { true }
        assertEquals(1, starts)
    }

    @Test fun aRecordWithoutAStatusIsLeftToTheService() = bathTest {
        online = "null"
        device = device.replace(""""consume_status":1,""", "")
        begin()
        assertEquals(1, starts)
        assertEquals(BathStage.ACTIVE, state.use?.stage)
    }
}
