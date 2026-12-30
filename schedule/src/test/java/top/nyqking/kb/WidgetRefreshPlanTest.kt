package top.nyqking.kb

import java.time.LocalDate
import java.time.LocalDateTime
import java.time.LocalTime
import java.time.ZoneId
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import top.nyqking.kb.WidgetRefreshPlan.Update

class WidgetRefreshPlanTest {
    private val monday = LocalDate.parse("2026-09-07")
    private val schedule = Schedule(
        listOf(
            Schedule.Course("高数", "101", "", 1, 3, 4, setOf(1, 2)), // 09:45–11:10
            Schedule.Course("英语", "202", "", 3, 6, 7, setOf(1, 2)),
        ),
        emptyMap(), monday, emptyMap(), emptyMap(),
    )

    private fun time(hm: String) = monday.atTime(LocalTime.parse(hm))
    private fun ms(hm: String) = time(hm).toInstant(SCHOOL_ZONE).toEpochMilli()
    private fun plan(
        hm: String,
        ruler: Boolean = false,
        week: Boolean = false,
        progress: Boolean = false,
        extra: List<LocalDateTime> = emptyList(),
    ) = WidgetRefreshPlan.create(schedule, time(hm), extra, ruler, week, progress)

    @Test fun rulerStartsAtFirstSchoolPeriodEvenWhenFirstCourseIsLater() {
        val early = plan("06:42", ruler = true)
        assertEquals(ms("08:00"), early.nextProgress(early.renderedAt, true))
        assertEquals(Update.NONE, early.due(ms("07:59"), true))
        assertEquals(Update.PROGRESS, early.due(ms("08:00"), true))
        val before = plan("09:17:43", ruler = true)
        assertEquals(ms("09:18"), before.nextProgress(before.renderedAt, true))
        assertEquals(ms("09:45"), before.boundaryAt)
        assertEquals(Update.ALL, before.due(ms("09:45"), true))
    }

    @Test fun gridContinuesAfterLastClassAndClearsLineOnce() {
        val afternoon = plan("13:14", week = true)
        assertEquals(ms("13:15"), afternoon.nextProgress(afternoon.renderedAt, true))
        assertEquals(Update.PROGRESS, afternoon.due(ms("20:10"), true))
        val last = plan("20:10", week = true)
        assertEquals(ms("20:11"), last.nextProgress(last.renderedAt, true))
        assertEquals(Update.PROGRESS, last.due(ms("20:11"), true))
        assertEquals(Update.PROGRESS, last.due(ms("21:02"), true)) // 熄屏错过擦除
        val cleared = last.copy(renderedAt = ms("21:02"))
        assertEquals(Update.NONE, cleared.due(ms("21:03"), true))
        assertNull(cleared.nextProgress(cleared.renderedAt, true))
        val preview = WidgetUpdater.Content.of(schedule, time("13:14").atZone(SCHOOL_ZONE))
        assertNull(preview.ruler?.now) // 下节课在周三，预告尺不能画周一的线
    }

    @Test fun freeWeekdayStillHasGridLineButWeekendPreviewDoesNot() {
        fun grid(days: Long) = WidgetRefreshPlan.create(
            schedule, time("10:00").plusDays(days), emptyList(), false, true, false,
        )
        assertTrue(grid(1).weekVisible)
        assertFalse(grid(5).weekVisible)
        assertNull(grid(5).timeline)
        assertNull(grid(14).timeline)
    }

    @Test fun staticWidgetsAndHostChronometerDoNotRequestMinuteRepaints() {
        val static = plan("10:00")
        val before = plan("08:00", progress = true)
        val after = plan("11:10", progress = true)
        for (p in listOf(static, before, after)) {
            assertNull(p.nextProgress(p.renderedAt, true))
            assertEquals(Update.NONE, p.due(p.renderedAt + 60_000, true))
        }
        val live = plan("10:00", progress = true)
        assertEquals(Update.PROGRESS, live.due(ms("10:01"), true))
        assertFalse(live.timelineChanges(ms("10:01")))
    }

    @Test fun countdownStartsOnItsScheduledBoundaryWithoutAnotherMinuteRepaint() {
        val start = time("09:45")
        val enter = start.minusHours(WidgetModels.TICK_WINDOW_HOURS)
        assertNull(WidgetModels.countdown(schedule, enter.minusMinutes(1)).targetAt)
        assertEquals(start, WidgetModels.countdown(schedule, enter).targetAt)
    }

    @Test fun endBoundaryPreemptsMotionAndLateDeliveryUsesCurrentState() {
        val live = plan("11:09", week = true, progress = true)
        assertEquals(ms("11:10"), live.boundaryAt)
        assertNull(live.nextProgress(live.renderedAt, true))
        assertEquals(Update.ALL, live.due(ms("11:10"), false))
        assertEquals(Update.ALL, live.due(ms("11:10"), true))
        assertEquals(Update.ALL, live.due(ms("11:42"), true))
        val after = plan("11:10", week = true, progress = true)
        assertEquals(Update.NONE, after.due(ms("11:10"), true))
        assertFalse(after.liveProgress)
        assertFalse(WidgetUpdater.Content.of(schedule, time("11:10").atZone(SCHOOL_ZONE)).state.contains("正在上课"))
        assertEquals(WidgetModels.Countdown.Kind.NEXT, WidgetModels.countdown(schedule, time("11:10")).kind)
    }

    @Test fun screenOffSkipsProgressAndUnlockCatchesUpWithoutThreeMinuteGrace() {
        val live = plan("10:15", week = true)
        assertEquals(Update.NONE, live.due(ms("10:16"), false))
        assertTrue(live.nextProgress(live.renderedAt, false)!! > ms("10:16"))
        assertEquals(Update.PROGRESS, live.due(ms("10:16"), true))
        val updated = live.copy(renderedAt = ms("10:16"))
        assertEquals(Update.NONE, updated.due(ms("10:16"), true))
        assertEquals(Update.ALL, updated.due(ms("10:12"), true))
    }

    @Test fun extraBoundaryAndLocalMidnightAreComparedAsSchoolInstants() {
        val midnight = monday.atStartOfDay(ZoneId.of("America/Los_Angeles")).schoolTime()
        val afternoon = plan("13:12", week = true, extra = listOf(midnight, time("13:10")))
        assertEquals(ms("15:00"), afternoon.boundaryAt)
        val beforeEvent = plan("13:12", week = true, extra = listOf(midnight, time("13:13")))
        assertNull(beforeEvent.nextProgress(beforeEvent.renderedAt, true))
        assertEquals(Update.ALL, beforeEvent.due(ms("13:13"), true))
        assertEquals(monday.plusDays(1).atStartOfDay().toInstant(SCHOOL_ZONE).toEpochMilli(), plan("23:59").boundaryAt)
    }
}
