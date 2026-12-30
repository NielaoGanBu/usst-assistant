package top.nyqking.kb

import java.time.LocalDateTime
import java.time.temporal.ChronoUnit

/**
 * 两次内容切换之间，只有当天的时间线、课中进度会随分钟变化。
 * 所有时刻均为校时对应的 Unix 毫秒，和手机的时区、夏令时无关。
 */
internal data class WidgetRefreshPlan(
    val renderedAt: Long,
    val boundaryAt: Long,
    val timeline: LongRange?,
    val todayRuler: Boolean,
    val weekVisible: Boolean,
    val liveProgress: Boolean,
) {
    enum class Update { NONE, PROGRESS, ALL }

    // 课表末节结束的那一分钟仍有线，再画一次才能擦掉。跨过整个窗口时无需补画。
    fun timelineChanges(at: Long): Boolean =
        timeline != null && (at in timeline || renderedAt in timeline)

    fun due(at: Long, interactive: Boolean): Update = when {
        at >= boundaryAt || at < renderedAt -> Update.ALL
        !interactive || at == renderedAt -> Update.NONE
        liveProgress || timelineChanges(at) -> Update.PROGRESS
        else -> Update.NONE
    }

    /** 前台靠整分钟广播，非唤醒闹钟还能在进程被回收后重建监听。熄屏仅保留稀疏的机会。 */
    fun nextProgress(at: Long, interactive: Boolean): Long? {
        val next = at + if (interactive) MINUTE else 15 * MINUTE
        val target = when {
            liveProgress -> next
            timeline != null && next <= timeline.last + MINUTE -> maxOf(next, timeline.first)
            else -> return null
        }
        // 边界更新也会画进度，不能让两条闹钟竞争同一时刻。
        return target.takeIf { it < boundaryAt }
    }

    companion object {
        const val MINUTE = 60_000L

        fun create(
            schedule: Schedule,
            now: LocalDateTime,
            extra: List<LocalDateTime>,
            todayRuler: Boolean,
            weekGrid: Boolean,
            progress: Boolean,
        ): WidgetRefreshPlan {
            val today = now.toLocalDate()
            val weekVisible = weekGrid && schedule.currentDisplayWeek(today).let { week ->
                schedule.weekOf(today) == week && today.dayOfWeek.value <= schedule.weekView(week).columns
            }
            val periods = schedule.periodList()
            val timeline = if ((weekVisible || todayRuler) && periods.isNotEmpty()) {
                val start = today.atTime(periods.first().second.start)
                val end = today.atTime(periods.last().second.end)
                (millis(start)..millis(end)).takeIf { it.first < it.last }
            } else null
            val boundary = (extra.filter { it > now } + schedule.nextChangeAfter(now)).min()
            return WidgetRefreshPlan(
                renderedAt = millis(now.truncatedTo(ChronoUnit.MINUTES)),
                boundaryAt = millis(boundary),
                timeline = timeline,
                todayRuler = todayRuler,
                weekVisible = weekVisible,
                liveProgress = progress && schedule.liveAt(now) != null,
            )
        }

        private fun millis(t: LocalDateTime) = t.toInstant(SCHOOL_ZONE).toEpochMilli()
    }
}
