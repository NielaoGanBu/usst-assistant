package top.nyqking.kb

import android.app.AlarmManager
import android.appwidget.AppWidgetManager
import android.content.ComponentName
import android.content.Intent
import android.content.IntentFilter
import android.os.PowerManager
import android.widget.TextView
import java.time.Clock
import java.time.LocalDate
import java.time.LocalTime
import org.json.JSONArray
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotSame
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.shadows.ShadowAlarmManager

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35])
class WidgetRefreshIntegrationTest {
    private val app get() = RuntimeEnvironment.getApplication()
    private val host get() = shadowOf(AppWidgetManager.getInstance(app))
    private val alarms get() = shadowOf(app.getSystemService(AlarmManager::class.java)).scheduledAlarms
    private val power get() = shadowOf(app.getSystemService(PowerManager::class.java))
    private val monday = LocalDate.parse("2032-09-06")
    private fun at(hm: String) = monday.atTime(LocalTime.parse(hm)).toInstant(SCHOOL_ZONE)
    private fun tick(hm: String, reconnect: Boolean = false) =
        WidgetUpdater.onTick(app, reconnect, Clock.fixed(at(hm), SCHOOL_ZONE))

    @Before fun prepareHost() {
        val launcher = ComponentName(app.packageName, "org.example.LauncherActivity")
        shadowOf(app.packageManager).apply {
            addActivityIfNotPresent(launcher)
            addIntentFilterForActivity(launcher, IntentFilter(Intent.ACTION_MAIN).apply {
                addCategory(Intent.CATEGORY_LAUNCHER)
            })
        }
        host.setAlwaysRecreateViewsDuringUpdate(true)
        power.setIsInteractive(true)
        ShadowAlarmManager.setCanScheduleExactAlarms(true)
    }

    private fun login() {
        val course = JSONObject().put("name", "高数").put("day", 1)
            .put("startSection", 3).put("endSection", 4).put("weeks", JSONArray(listOf(1)))
        val data = JSONObject().put("calendar", JSONObject().put("start", monday.toString()))
            .put("term", JSONObject().put("xnm", "2032").put("xqm", "3"))
            .put("courses", JSONArray().put(course))
        ScheduleStore.save(app, data, "synthetic")
    }

    @After fun cleanup() {
        ScheduleStore.clear(app)
        WidgetUpdater.updateAll(app)
    }

    @Test fun recoveredMinuteRefreshesOnlyChangingWidgetsAndBoundaryUpdatesAll() {
        val square = host.createWidget(SquareNextWidget::class.java, R.layout.kb_widget_square)
        val obsidian = host.createWidget(ObsidianNextWidget::class.java, R.layout.kb_widget_obsidian)
        val ring = host.createWidget(ProgressRingWidget::class.java, R.layout.kb_widget_ring)
        login()
        tick("09:42:56", reconnect = true)
        val staticView = host.getViewFor(square)
        val ruler = host.getViewFor(obsidian)
        val idleRing = host.getViewFor(ring)
        assertEquals(at("09:43").toEpochMilli(), alarms.single { it.type == AlarmManager.RTC }.triggerAtMs)
        assertEquals(at("09:45").toEpochMilli(), alarms.single { it.type == AlarmManager.RTC_WAKEUP }.triggerAtMs)
        power.setIsInteractive(false)
        tick("09:43")
        assertSame(ruler, host.getViewFor(obsidian))
        assertTrue(alarms.none { it.type == AlarmManager.RTC })
        power.setIsInteractive(true)
        tick("09:43:25")
        assertNotSame(ruler, host.getViewFor(obsidian))
        assertSame(staticView, host.getViewFor(square))
        assertSame(idleRing, host.getViewFor(ring))
        val refreshed = host.getViewFor(obsidian)
        tick("09:43:26")
        assertSame(refreshed, host.getViewFor(obsidian))
        assertFalse(WidgetHealth.boundaryDue(app, at("09:44:59").toEpochMilli()))
        assertTrue(WidgetHealth.boundaryDue(app, at("09:45").toEpochMilli()))
        assertEquals(WidgetUpdater.TickResult.UPDATED, tick("09:45"))
        assertFalse(WidgetHealth.boundaryDue(app, at("09:45").toEpochMilli()))
        assertNotSame(staticView, host.getViewFor(square))
        val liveRing = host.getViewFor(ring)
        fun status() = host.getViewFor(square).findViewById<TextView>(R.id.kb_sq_state).text.toString()
        assertTrue(status().contains("正在上课"))
        tick("09:46")
        assertNotSame(liveRing, host.getViewFor(ring))
        assertEquals(WidgetUpdater.TickResult.UPDATED, tick("11:10"))
        assertFalse(status().contains("正在上课"))
        assertTrue(alarms.none { it.type == AlarmManager.RTC })
    }

    @Test fun delayedStaticWidgetRecoversOneTimeAndAdvancesExpectedBoundary() {
        val square = host.createWidget(SquareNextWidget::class.java, R.layout.kb_widget_square)
        login()
        tick("10:00")
        assertEquals(AlarmManager.RTC_WAKEUP, alarms.single().getType())
        assertFalse(WidgetHealth.missedTick(app, at("11:12:59").toEpochMilli()))
        assertTrue(WidgetHealth.missedTick(app, at("11:13").toEpochMilli()))
        assertEquals(WidgetUpdater.TickResult.RECOVERED, tick("11:14", reconnect = true))
        val recovered = host.getViewFor(square)
        assertFalse(recovered.findViewById<TextView>(R.id.kb_sq_state).text.contains("正在上课"))
        assertFalse(WidgetHealth.boundaryDue(app, at("11:14").toEpochMilli()))
        assertEquals(WidgetUpdater.TickResult.NO_FULL_UPDATE, tick("11:14:05"))
        assertSame(recovered, host.getViewFor(square))
    }

    @Test fun inexactAlarmsReconnectOnceAndLogoutRemovesAllWork() {
        ShadowAlarmManager.setCanScheduleExactAlarms(false)
        login()
        tick("09:10", reconnect = true)
        assertTrue(alarms.isEmpty())
        ScheduleStore.clear(app)
        host.createWidget(ObsidianNextWidget::class.java, R.layout.kb_widget_obsidian)
        login()
        tick("09:10", reconnect = true)
        assertTrue(alarms.all { it.windowLengthMs != ShadowAlarmManager.WINDOW_EXACT })
        val am = app.getSystemService(AlarmManager::class.java)!!
        alarms.toList().forEach { am.cancel(checkNotNull(it.operation)) }
        assertTrue(alarms.isEmpty())
        repeat(2) { tick("09:10", reconnect = true) }
        assertEquals(2, alarms.size)
        assertEquals(at("09:11").toEpochMilli(), alarms.single { it.type == AlarmManager.RTC }.triggerAtMs)
        assertEquals(at("09:45").toEpochMilli(), alarms.single { it.type == AlarmManager.RTC_WAKEUP }.triggerAtMs)
        val actions = listOf(Intent.ACTION_USER_PRESENT, Intent.ACTION_SCREEN_ON, Intent.ACTION_TIME_TICK)
        fun count(action: String) = shadowOf(app).getReceiversForIntent(Intent(action)).count { it === WidgetClock }
        actions.forEach { assertEquals(1, count(it)) }
        ScheduleStore.clear(app)
        WidgetUpdater.updateAll(app)
        assertTrue(alarms.isEmpty())
        assertFalse(WidgetHealth.boundaryDue(app, Long.MAX_VALUE))
        actions.forEach { assertEquals(0, count(it)) }
    }
}
