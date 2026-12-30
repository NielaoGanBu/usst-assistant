package top.nyqking.kb

import java.time.DayOfWeek
import java.time.Duration
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.ZonedDateTime

/** One device-local day. A class spanning local midnight belongs to both days. */
internal data class TodayDay(
    val date: LocalDate,
    val slots: List<Schedule.Slot>,
    val exams: List<Schedule.Exam>,
    val cancelled: List<Schedule.Slot> = emptyList(),
)

internal fun todayWeek(schedule: Schedule, today: LocalDate, zone: ZoneId): List<TodayDay> {
    val monday = today.with(DayOfWeek.MONDAY)
    // weekView also contains cancellations, which intentionally never appear in liveAt or nextAfter.
    val cancelled = buildList {
        val start = monday.atStartOfDay(zone).toInstant().atZone(SCHOOL_ZONE).toLocalDate()
        val end = monday.plusWeeks(1).atStartOfDay(zone).toInstant().minusNanos(1).atZone(SCHOOL_ZONE).toLocalDate()
        val weeks = generateSequence(start) { it.plusDays(1) }.takeWhile { it <= end }
            .mapNotNull { schedule.weekOf(it) }.distinct().filter { it in 1..schedule.maxWeek }
        for (week in weeks) for (item in schedule.weekView(week).items) {
            if (!item.cancelled) continue
            val date = schedule.dateOf(week, item.column) ?: continue
            val time = schedule.timesOf(item.displayCourse)
            add(Schedule.Slot(item.displayCourse, date, item.week, time.start, time.end, item.course, item.overridden))
        }
    }
    return List(7) { index ->
        val date = monday.plusDays(index.toLong())
        val from = date.atStartOfDay(zone).toInstant()
        val until = date.plusDays(1).atStartOfDay(zone).toInstant()
        val exams = schedule.exams.filter { exam ->
            val start = exam.startInstant ?: return@filter false
            start < until && (start >= from || (exam.endInstant ?: start) > from)
        }
        TodayDay(date, schedule.slotsBetween(from, until), exams, cancelled.filter { it.startInstant >= from && it.startInstant < until })
    }
}

/** A classroom deadline is an instant, independent of the device or school time zone. */
data class ClassDeadline(val title: String, val course: String, val due: Instant, val open: () -> Unit)

internal sealed interface TimelineRow {
    sealed class Event(val start: Instant, val end: Instant) : TimelineRow {
        class Class(val slot: Schedule.Slot, val cancelled: Boolean = false) : Event(slot.startInstant, slot.endInstant)
        class Exam(val exam: Schedule.Exam) : Event(
            requireNotNull(exam.startInstant), requireNotNull(exam.endInstant),
        )
        class Deadline(val task: ClassDeadline) : Event(task.due, task.due)
        class Personal(val item: AgendaItem, start: Instant, end: Instant) : Event(start, end)
    }

    data class Gap(val start: Instant, val end: Instant) : TimelineRow {
        val label: String get() {
            val minutes = Duration.between(start, end).toMinutes()
            return when {
                minutes < 60 -> "${minutes}m"
                minutes % 60 == 0L -> "${minutes / 60}h"
                else -> "${minutes / 60}h ${minutes % 60}m"
            }
        }
    }

    data object Now : TimelineRow
}

internal fun todayTimeline(day: TodayDay, agenda: List<AgendaItem>, now: ZonedDateTime,
    deadlines: List<ClassDeadline> = emptyList(),
): List<TimelineRow> {
    val events = buildList {
        for (task in deadlines) {
            if (task.due.atZone(now.zone).toLocalDate() == day.date) add(TimelineRow.Event.Deadline(task))
        }
        day.slots.forEach { add(TimelineRow.Event.Class(it)) }
        day.cancelled.forEach { add(TimelineRow.Event.Class(it, cancelled = true)) }
        day.exams.forEach { add(TimelineRow.Event.Exam(it)) }
        // Recurrences use the selected occurrence's local date, retaining the original item for editing.
        for ((date, item) in Agenda.inRange(agenda, day.date, day.date)) {
            val start = date.atTime(item.start).atZone(now.zone).toInstant()
            val end = item.end?.takeIf { item.kind == AgendaItem.Kind.EVENT }
                ?.let { date.atTime(it).atZone(now.zone).toInstant() } ?: start
            add(TimelineRow.Event.Personal(item, start, maxOf(start, end)))
        }
    }.sortedBy { it.start }

    return buildList {
        var pendingNow = day.date == now.toLocalDate()
        var busyUntil: Instant? = null
        fun markBefore(time: Instant) {
            if (pendingNow && now.toInstant() < time) {
                add(TimelineRow.Now)
                pendingNow = false
            }
        }
        for (event in events) {
            // Track the union of overlapping intervals, including deadlines inside a longer class.
            // A deadline is a point on the axis. It does not create a free classroom interval.
            if (event is TimelineRow.Event.Deadline || event is TimelineRow.Event.Class && event.cancelled) {
                markBefore(event.start)
                add(event)
                continue
            }
            val end = busyUntil
            if (end != null && Duration.between(end, event.start).toMinutes() >= 30) {
                markBefore(end)
                add(TimelineRow.Gap(end, event.start))
            }
            markBefore(event.start)
            add(event)
            busyUntil = maxOf(end ?: event.start, event.end)
        }
        if (pendingNow) add(TimelineRow.Now)
    }
}

internal fun nextExamOutsideDay(schedule: Schedule, day: TodayDay, now: ZonedDateTime): Schedule.Exam? =
    schedule.upcomingExams(now.toInstant()).firstOrNull { exam ->
        val date = exam.startInstant?.atZone(now.zone)?.toLocalDate() ?: return@firstOrNull false
        exam !in day.exams && date <= now.toLocalDate().plusDays(21)
    }
