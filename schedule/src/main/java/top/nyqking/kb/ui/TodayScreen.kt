package top.nyqking.kb.ui

import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Checkbox
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.layout.boundsInWindow
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.layout.positionInRoot
import androidx.compose.ui.platform.LocalWindowInfo
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import java.time.Duration
import java.time.LocalDate
import java.time.LocalTime
import java.time.ZonedDateTime
import kotlinx.coroutines.flow.drop
import top.nyqking.kb.Agenda
import top.nyqking.kb.AgendaItem
import top.nyqking.kb.ClassDeadline
import top.nyqking.kb.SCHOOL_ZONE
import top.nyqking.kb.Schedule
import top.nyqking.kb.ScheduleStore
import top.nyqking.kb.TimelineRow
import top.nyqking.kb.TimelineRow.Event
import top.nyqking.kb.TodayDay
import top.nyqking.kb.nextExamOutsideDay
import top.nyqking.kb.schoolTime
import top.nyqking.kb.todayTimeline
import top.nyqking.kb.todayWeek

data class ClassAttendance(
    val signed: Boolean,
    val label: String,
    val count: Int,
    val id: Long? = null,
    val visibility: (Boolean) -> Unit = {},
    val open: () -> Unit,
)

@Composable
private fun calendarWidth() = with(LocalDensity.current) { LocalWindowInfo.current.containerSize.width.toDp() }

// Record the measured strip, including any horizontal scrolling of a wide week.
// Reusing screen coordinates keeps the date above its column at any font or rail width.
private class DateStripMotion(val previous: Map<LocalDate, Float>, val centers: MutableMap<LocalDate, Float>) {
    val align = Animatable(if (previous.isEmpty()) 1f else 0f)
    val body = Animatable(if (previous.isEmpty()) 1f else 0f)
}

private val LocalStripMotion = staticCompositionLocalOf<DateStripMotion?> { null }

@Composable
fun CalendarTransition(week: Boolean, content: @Composable () -> Unit) {
    val centers = remember { mutableMapOf<LocalDate, Float>() }
    val motion = remember(week) { DateStripMotion(centers.toMap(), centers) }
    LaunchedEffect(motion) { motion.align.animateTo(1f, spring(1f, 260f)) }
    LaunchedEffect(motion) { motion.body.animateTo(1f, tween(300)) }
    CompositionLocalProvider(LocalStripMotion provides motion, content = content)
}

@Composable
internal fun Modifier.calendarBody(): Modifier {
    val motion = LocalStripMotion.current ?: return this
    return graphicsLayer {
        alpha = motion.body.value
        scaleX = .97f + .03f * alpha
        scaleY = scaleX
    }
}

/** Share the selected date with the week grid. The strip stays put during a horizontal drag. */
@Composable
fun TodayScreen(
    saved: ScheduleStore.Saved,
    now: ZonedDateTime,
    classroomSummary: @Composable (LocalDate?) -> Unit,
    onOpenSlot: (Schedule.Slot) -> Unit,
    onRefresh: () -> Unit,
    agenda: List<AgendaItem> = emptyList(),
    onOpenExams: () -> Unit = {},
    onOpenAgenda: (AgendaItem?) -> Unit = {},
    onToggleDone: (AgendaItem) -> Unit = {},
    selectedDate: LocalDate = now.toLocalDate(),
    onPickDay: (LocalDate) -> Unit = {},
    deadlines: List<ClassDeadline> = emptyList(),
    attendance: (Schedule.Slot) -> ClassAttendance? = { null },
    onFreeRooms: () -> Unit = {},
    bottom: Dp = 0.dp,
) {
    val colors = LocalKbColors.current
    val schedule = saved.schedule
    val today = now.toLocalDate()
    val side = if (calendarWidth() < 360.dp) 12.dp else 16.dp
    val dayIndex = selectedDate.toEpochDay().toInt()
    val pager = rememberPagerState(initialPage = dayIndex) { 1_000_000 }
    val pick by rememberUpdatedState(onPickDay)
    LaunchedEffect(dayIndex) {
        if (pager.currentPage != dayIndex) {
            if (kotlin.math.abs(pager.currentPage - dayIndex) < 8) pager.animateScrollToPage(dayIndex)
            else pager.scrollToPage(dayIndex)
        }
    }
    LaunchedEffect(pager) {
        snapshotFlow { if (pager.isScrollInProgress) null else pager.currentPage }
            .drop(1)
            .collect { index -> if (index != null && index == pager.currentPage) pick(LocalDate.ofEpochDay(index.toLong())) }
    }
    val date = LocalDate.ofEpochDay(pager.currentPage.toLong())
    val week = remember(schedule, date, now.zone) { todayWeek(schedule, date, now.zone) }
    val due = remember(deadlines, now.zone) { deadlines.groupingBy { it.due.atZone(now.zone).toLocalDate() }.eachCount() }
    Column(Modifier.fillMaxSize()) {
        Row(Modifier.fillMaxWidth().padding(horizontal = side, vertical = 4.dp)) {
            week.forEach { day ->
                val info = schedule.dayInfo(day.date).takeIf { now.offset == SCHOOL_ZONE }
                val flag = when {
                    info?.off == true -> "休"
                    info?.asDate != null -> "补"
                    else -> ""
                }
                DateCell(day.date, day.date == date, day.date == today, day.slots.size,
                    due[day.date] ?: 0, day.exams.size, flag, Modifier.weight(1f)) { pick(day.date) }
            }
        }
        HorizontalPager(state = pager, modifier = Modifier.weight(1f).calendarBody(), verticalAlignment = Alignment.Top) { page ->
            val local = LocalDate.ofEpochDay(page.toLong())
            val day = remember(schedule, local, now.zone) {
                (week.firstOrNull { it.date == local } ?: todayWeek(schedule, local, now.zone)[local.dayOfWeek.value - 1])
            }
            val rows = remember(day, agenda, now, deadlines) { todayTimeline(day, agenda, now, deadlines) }
            val focus = if (local == today) schedule.liveAt(now.toInstant()) ?: schedule.nextAfter(now.toInstant()) else null
            val isLive = focus != null && now.toInstant() >= focus.startInstant
            val notice = remember(saved, today) { termNotice(schedule, saved.savedAt, now.schoolTime().toLocalDate()) }
            val hasEvents = rows.any { it is Event }
            val scroll = rememberScrollState()
            Column(Modifier.scrollBehindControls(bottom).fillMaxSize()
                .then(if (page == pager.settledPage) Modifier else Modifier.clearAndSetSemantics {})
                .verticalScroll(scroll).padding(horizontal = side).padding(top = 12.dp)) {
                if (local != today) Text("回今天", color = colors.link, fontWeight = FontWeight.SemiBold,
                    modifier = Modifier.align(Alignment.End).bouncyClick(role = Role.Button) { pick(today) }.padding(12.dp))
                if (schedule.periodSource == Schedule.PeriodSource.UNCONFIRMED) {
                    Text("作息待确认 · 缺失节次按估算时间显示，提醒和日历也将使用估算时间。", color = colors.mustInk,
                        fontSize = 13.sp, modifier = Modifier.padding(bottom = 12.dp))
                }
                if (notice != null) TermNoticeCard(notice, onRefresh)
                if (day.slots.isEmpty()) {
                    val off = schedule.dayInfo(local)?.takeIf { it.off && now.offset == SCHOOL_ZONE }
                    Text(off?.name?.ifBlank { "放假" } ?: if (local == today) "今天没课" else "这天没课",
                        fontSize = 20.sp, fontWeight = FontWeight.Bold, color = colors.text, modifier = Modifier.padding(12.dp))
                }
                val visibleRows = if (!hasEvents) emptyList() else rows.filterNot {
                    it == TimelineRow.Now && isLive || it is TimelineRow.Gap && Duration.between(it.start, it.end).toMinutes() < 60
                }
                visibleRows.forEachIndexed { index, row ->
                    val first = index == 0
                    val last = index == visibleRows.lastIndex
                    when (row) {
                        TimelineRow.Now -> AxisItem(now.toLocalTime().hm(), "", colors.must, true, first, last,
                            current = true) { Spacer(Modifier.height(44.dp)) }
                        is TimelineRow.Gap -> AxisItem("", "", colors.muted, false, first, last,
                            gap = true, past = row.start <= now.toInstant()) {
                            val wrap = calendarWidth() < 360.dp || LocalDensity.current.fontScale >= 1.3f
                            val label = "空 ${minutesText(Duration.between(row.start, row.end).toMinutes())}"
                            Row(Modifier.fillMaxWidth().bouncyClick(role = Role.Button, onClick = onFreeRooms)
                                .heightIn(min = 50.dp).padding(horizontal = 12.dp, vertical = 6.dp),
                                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                                MenuIcon(MenuGlyph.FREE_ROOM, colors.muted, 16.dp)
                                if (wrap) Column(Modifier.weight(1f)) {
                                    Text(label, fontSize = 13.sp, color = colors.muted)
                                    Text("找空教室", fontSize = 13.sp, color = colors.link, fontWeight = FontWeight.SemiBold)
                                } else {
                                    Text(label, fontSize = 13.sp, color = colors.muted, modifier = Modifier.weight(1f, fill = false))
                                    Text("找空教室", fontSize = 13.sp, color = colors.link, fontWeight = FontWeight.SemiBold)
                                }
                            }
                        }
                        is Event -> DayEvent(row, now, schedule, first, last, focus, attendance, onOpenSlot,
                            onOpenExams, onOpenAgenda, onToggleDone)
                    }
                }
                if (day.slots.isNotEmpty() && local == today && day.slots.all { it.endInstant <= now.toInstant() })
                    Text("今天的课上完了", color = colors.muted, modifier = Modifier.padding(12.dp))
                if (focus != null && focus !in day.slots) {
                    Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(18.dp)).background(colors.surface)
                        .bouncyClick(role = Role.Button) { onOpenSlot(focus) }.padding(16.dp),
                        verticalAlignment = Alignment.CenterVertically) {
                        val next = focus.startInstant.atZone(now.zone)
                        Column(Modifier.weight(1f)) {
                            Text("下一节 · ${next.toLocalDate().withWeekday()} ${next.toLocalTime().hm()}", color = colors.muted, fontSize = 13.sp)
                            Text(listOf(focus.course.name, focus.course.room).joinToString("  "), color = colors.text, fontWeight = FontWeight.SemiBold)
                        }
                        IconChevron(false, colors.muted)
                    }
                }
                classroomSummary(local)
                PlannerSummary(schedule, day, agenda, now, onOpenExams, onOpenAgenda)
                saved.savedAt?.atZone(now.zone)?.let { stamp ->
                    Text(if (saved.username.isBlank()) "演示课表 · 仅使用本机示例数据"
                        else "课表更新于 ${stamp.toLocalDate().md()} ${stamp.toLocalTime().hm()} · 已离线缓存",
                        fontSize = 12.sp, color = colors.muted, style = TabNumStyle,
                        modifier = Modifier.align(Alignment.CenterHorizontally).padding(vertical = 18.dp))
                }
                Spacer(Modifier.height(bottom + 16.dp))
            }
        }
    }
}

@Composable
internal fun DateCell(date: LocalDate, active: Boolean, today: Boolean, classes: Int,
    deadlines: Int, exams: Int, flag: String, modifier: Modifier, onClick: () -> Unit) {
    val c = LocalKbColors.current
    val due = deadlines > 0 || exams > 0
    val ink = if (active) (if (today) c.onAccent else c.surface) else if (today) c.accent else c.text
    val bg by androidx.compose.animation.animateColorAsState(if (active) (if (today) c.accent else c.text) else Color.Transparent, label = "day")
    val motion = LocalStripMotion.current
    val from = motion?.previous?.get(date)
    var center by remember(date) { mutableFloatStateOf(Float.NaN) }
    DisposableEffect(date, motion) { onDispose { motion?.centers?.remove(date) } }
    Box(modifier.onGloballyPositioned {
        center = it.positionInRoot().x + it.size.width / 2f
        motion?.centers?.set(date, center)
    }, contentAlignment = Alignment.Center) {
        Column(Modifier.widthIn(max = 48.dp).fillMaxWidth().heightIn(min = 62.dp)
            .graphicsLayer {
                if (motion != null && from != null && !center.isNaN()) translationX = (from - center) * (1f - motion.align.value)
            }
            .clip(RoundedCornerShape(14.dp)).background(bg)
            .semantics {
                selected = active
                contentDescription = listOfNotNull(date.withWeekday(), "今天".takeIf { today }, flag.ifBlank { null },
                    "$classes 门课".takeIf { classes > 0 }, "$deadlines 项作业截止".takeIf { deadlines > 0 },
                    "$exams 场考试".takeIf { exams > 0 }).joinToString("，")
            }.bouncyClick(role = Role.Button, onClick = onClick).padding(vertical = 4.dp),
            horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center) {
            Text(Schedule.DAY_NAMES[date.dayOfWeek.value].last().toString(), fontSize = 12.sp, lineHeight = 16.sp,
                color = if (active || today) ink else c.muted, fontWeight = FontWeight.Medium)
            Text(date.dayOfMonth.toString(), fontSize = (19f / (LocalDensity.current.fontScale / 1.4f).coerceAtLeast(1f)).sp,
                lineHeight = 25.sp,
                color = ink, style = TabNumStyle, fontWeight = FontWeight.Bold, maxLines = 1)
            Box(Modifier.height(with(LocalDensity.current) { 13.sp.toDp() }), contentAlignment = Alignment.Center) {
                if (flag.isNotBlank()) Text(flag, color = if (active) ink else if (flag == "休") Color(if (c.dark) 0xFF5BD097 else 0xFF146B40) else c.must, fontSize = 11.sp, lineHeight = 13.sp)
                else Box(Modifier.size(4.dp).background(when {
                    due && !active -> c.must
                    classes > 0 || due -> ink.copy(alpha = if (active) 1f else .54f)
                    else -> Color.Transparent
                }, CircleShape))
            }
        }
    }
}

private fun minutesText(mins: Long): String = when {
    mins <= 0 -> "不到 1 分"
    mins < 60 -> "$mins 分"
    mins % 60 == 0L -> "${mins / 60} 小时"
    else -> "${mins / 60} 小时 ${mins % 60} 分"
}

/** 40dp 时间栏，两侧各留 12dp，节点直径 12dp。大字时只拓宽时间栏。 */
@Composable
private fun AxisItem(start: String, end: String, ink: Color, filled: Boolean, first: Boolean, last: Boolean,
    current: Boolean = false, gap: Boolean = false, deadline: Boolean = false, live: String? = null, progress: Float = 0f,
    past: Boolean = false, firstLineTop: androidx.compose.ui.unit.Dp = 14.dp,
    firstLine: String = "", firstLineSize: Int = 14, firstLineHeight: Int = 20,
    content: @Composable () -> Unit) {
    val c = LocalKbColors.current
    val narrow = calendarWidth() < 360.dp
    val half = if (narrow) 15.dp else 18.dp
    val density = LocalDensity.current
    val ruler = androidx.compose.ui.text.rememberTextMeasurer()
    val digits = ruler.measure("88:88", style = TabNumStyle.copy(fontSize = 14.sp, lineHeight = 20.sp,
        fontWeight = FontWeight.SemiBold))
    // Chinese fallback glyphs and tabular digits have different ascent and descent, even at equal line height.
    val heading = if (firstLine.isEmpty()) digits else ruler.measure(firstLine, maxLines = 1,
        style = androidx.compose.material3.LocalTextStyle.current.copy(
            fontSize = firstLineSize.sp, lineHeight = firstLineHeight.sp,
            fontWeight = if (firstLineSize == 15) FontWeight.Normal else FontWeight.SemiBold))
    val time = with(density) { maxOf(if (narrow) 38.dp else 40.dp, digits.size.width.toDp() + 1.dp) }
    val axis = time + half
    val line = if (past) c.accent else c.divider
    val center = with(density) { firstLineTop + heading.size.height.toDp() / 2 }
    val timeTop = (center - with(density) { digits.size.height.toDp() / 2 }).coerceAtLeast(0.dp)
    var height by remember { mutableStateOf(0.dp) }
    val lastTime = height - center - 12.dp
    val liveAt = center + (lastTime - center) * progress
    val spacing = with(density) { 20.sp.toDp() }
    val hideStart = live != null && liveAt - center < spacing
    val hideEnd = live != null && lastTime - liveAt < spacing
    Box(Modifier.fillMaxWidth().onSizeChanged { height = with(density) { it.height.toDp() } }.drawBehind {
        val x = axis.toPx()
        val y = center.toPx()
        val base = if (first) y else 0f
        val bottom = if (last) y else size.height
        val middle = liveAt.toPx()
        if (live != null || current) drawLine(c.accent, Offset(x, base), Offset(x, middle), 2.dp.toPx())
        if (live == null || !last) drawLine(line, Offset(x, if (live != null || current) middle else base),
            Offset(x, bottom), 2.dp.toPx(), pathEffect = if (gap) PathEffect.dashPathEffect(floatArrayOf(4.dp.toPx(), 4.dp.toPx())) else null)
    }) {
        Column(Modifier.fillMaxWidth().padding(start = axis + half, bottom = 12.dp)) { content() }
        if (!gap) {
            if (!hideStart) Column(Modifier.width(time).padding(top = timeTop), horizontalAlignment = Alignment.End) {
                Text(start, style = TabNumStyle, color = if (current) c.must else c.text, fontSize = 14.sp,
                    lineHeight = 20.sp, maxLines = 1, fontWeight = FontWeight.SemiBold,
                    modifier = if (current) Modifier.semantics { contentDescription = "现在 $start" } else Modifier)
                if (end.isNotBlank() && live == null) Text(end, style = TabNumStyle, color = c.muted,
                    fontSize = 12.sp, lineHeight = 19.sp, maxLines = 1)
            }
            val shape = if (deadline) RoundedCornerShape(3.dp) else CircleShape
            if (!hideStart) Box(Modifier.offset(x = axis - 6.dp, y = center - 6.dp).size(12.dp)
                .testTag("time-dot-$start").rotate(if (deadline) 45f else 0f).background(if (filled) ink else c.bg, shape).border(2.dp, ink, shape))
        }
        if (live != null) {
            Row(Modifier.offset(y = liveAt - with(density) { 10.sp.toDp() }).height(with(density) { 20.sp.toDp() }).semantics { contentDescription = "现在 $live" },
                verticalAlignment = Alignment.CenterVertically) {
                Text(live, Modifier.width(time), style = TabNumStyle, color = c.must, fontSize = 14.sp,
                    lineHeight = 20.sp, textAlign = androidx.compose.ui.text.style.TextAlign.End, fontWeight = FontWeight.Bold, maxLines = 1)
                Box(Modifier.padding(start = half - 9.dp).background(c.bg, CircleShape).padding(3.dp).size(12.dp).background(c.must, CircleShape))
            }
            if (!hideEnd) Text(end, Modifier.width(time).align(Alignment.BottomStart).padding(bottom = 18.dp), color = c.muted,
                textAlign = androidx.compose.ui.text.style.TextAlign.End, fontSize = 12.sp, maxLines = 1, style = TabNumStyle)
        }
    }
}

@Composable
private fun DayEvent(event: Event, now: ZonedDateTime, schedule: Schedule, first: Boolean, last: Boolean,
    focus: Schedule.Slot?, attendance: (Schedule.Slot) -> ClassAttendance?, onOpenSlot: (Schedule.Slot) -> Unit,
    onOpenExams: () -> Unit, onOpenAgenda: (AgendaItem?) -> Unit, onToggleDone: (AgendaItem) -> Unit) {
    val colors = LocalKbColors.current
    val task = (event as? Event.Personal)?.item?.takeIf { it.kind == AgendaItem.Kind.TASK }
    val must = (event as? Event.Class)?.let { schedule.mustReason(it.slot) }
    val instant = now.toInstant()
    val live = instant >= event.start && instant < event.end
    val ended = task?.done ?: (instant >= event.end)
    val alert = (event is Event.Exam && event.start.atZone(now.zone).toLocalDate() == now.toLocalDate()) || must != null || (task != null && !task.done && instant > event.start)
    val title: String
    val details: String
    val click: () -> Unit
    when (event) {
        is Event.Deadline -> {
            title = event.task.title
            details = event.task.course
            click = event.task.open
        }
        is Event.Class -> {
            val course = event.slot.course
            title = course.name
            details = listOf(course.room.ifBlank { "未排地点" }, course.sectionsText(), shortTeachers(course.teacher))
                .filter { it.isNotBlank() }.joinToString(" · ")
            click = { onOpenSlot(event.slot) }
        }
        is Event.Exam -> {
            val exam = event.exam
            title = exam.name
            details = listOf("考试", exam.room.ifBlank { "考场待定" }, exam.seat.takeIf { it.isNotBlank() }?.let { "座位 $it" })
                .filterNotNull().joinToString(" · ")
            click = onOpenExams
        }
        is Event.Personal -> {
            val item = event.item
            title = item.title
            val kind = when {
                task == null -> "日程"
                task.done -> "作业已完成"
                instant > event.start -> "作业已逾期"
                else -> "作业截止"
            }
            details = listOf(kind, item.place, item.course).filter { it.isNotBlank() }.joinToString(" · ")
            click = { onOpenAgenda(item) }
        }
    }

    val slot = (event as? Event.Class)?.slot
    val cancelled = event is Event.Class && event.cancelled
    val hero = !cancelled && slot != null && slot == focus
    val action = if (cancelled) null else slot?.let(attendance)
    val start = event.start.atZone(now.zone)
    val end = event.end.atZone(now.zone)
    val due = event is Event.Deadline
    val deadlineInk = if (ended || event.start <= now.plusHours(24).toInstant()) colors.must else colors.text
    val timeLeft = if (!due) null else if (ended) "已逾期"
        else "剩 ${minutesText(Duration.between(instant, event.start).toMinutes())}"
    val width = calendarWidth()
    val stacked = width < 360.dp || LocalDensity.current.fontScale > 1.2f ||
        (due && title.length >= 8 && width < 390.dp)
    val compactClass = slot != null && (ended || cancelled)
    AxisItem(start.toLocalTime().hm(), if (due) "截止" else if (event.end > event.start) end.toLocalTime().hm() else "",
        if (due) deadlineInk else if (alert) colors.must else if (hero || ended) colors.accent else colors.muted,
        ((hero && live) || ended) && !due, first, last, deadline = due || event is Event.Exam,
        past = event.end <= instant,
        firstLineTop = if (hero) 16.dp else if (compactClass) 14.dp else 12.dp,
        firstLine = if (hero) (if (live) "正在上课" else "下一节") else title,
        firstLineSize = if (hero) 13 else if (compactClass) 15 else 16,
        firstLineHeight = if (hero) 18 else if (compactClass) 20 else 22,
        progress = (Duration.between(event.start, instant).seconds.toFloat() /
            Duration.between(event.start, event.end).seconds.coerceAtLeast(1)).coerceIn(0f, 1f),
        live = if (hero && live) now.toLocalTime().hm() else null) {
        when {
            slot != null && hero -> LessonCard(slot, now, live, must, action, click)
            slot != null && (ended || cancelled) -> Row(
                Modifier.fillMaxWidth().bouncyClick(role = Role.Button, onClick = click)
                    .heightIn(min = 48.dp).padding(start = 16.dp, top = 14.dp, end = 4.dp, bottom = 8.dp),
                verticalAlignment = Alignment.Top, horizontalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                Column(Modifier.weight(1f)) {
                    Text(title, color = colors.muted, lineHeight = 20.sp,
                        textDecoration = if (cancelled) androidx.compose.ui.text.style.TextDecoration.LineThrough else null,
                        fontSize = 15.sp, maxLines = 2, overflow = TextOverflow.Ellipsis)
                    if (hasValidRoom(slot.course.room)) Text(slot.course.room, fontSize = 13.sp, lineHeight = 18.sp,
                        color = colors.muted)
                }
                if (cancelled) Text("本节停课", fontSize = 12.sp, color = colors.must)
                else if (action?.signed != true) Text("已结束", fontSize = 12.sp, color = colors.muted)
                else Text("✓ 已签到", fontSize = 12.sp,
                    color = if (colors.dark) Color(0xFF5BD097) else Color(0xFF146B40))
            }
            else -> Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(18.dp)).background(colors.surface)
                .bouncyClick(role = Role.Button, onClick = click).heightIn(min = 66.dp)
                .padding(horizontal = 16.dp, vertical = 12.dp), verticalAlignment = Alignment.Top) {
                Column(Modifier.weight(1f)) {
                    Text(title, fontWeight = FontWeight.SemiBold, color = colors.text, fontSize = 16.sp, lineHeight = 22.sp, maxLines = 2, overflow = TextOverflow.Ellipsis)
                    Text(details, color = if (alert) colors.must else colors.muted, fontSize = 13.sp, lineHeight = 19.sp)
                    if (start.toLocalDate() != end.toLocalDate() || start.offset != end.offset)
                        Text(clockRange(event.start, event.end, now.zone), color = colors.muted, fontSize = 12.sp)
                    if (must != null) Text(if (must.isBlank()) "不得翘课" else "不得翘课 · $must", color = colors.must, fontSize = 12.sp)
                    if (stacked && timeLeft != null) Text(timeLeft, color = deadlineInk, fontSize = 13.sp)
                }
                if (!stacked && timeLeft != null) Text(timeLeft, color = deadlineInk, fontSize = 13.sp,
                    modifier = Modifier.padding(start = 8.dp), fontWeight = FontWeight.Medium)
                if (task != null) Checkbox(checked = task.done, onCheckedChange = { onToggleDone(task) },
                    modifier = Modifier.semantics { contentDescription = "作业完成状态，${task.title}" })
            }
        }
    }
}

@Composable
private fun LessonCard(slot: Schedule.Slot, now: ZonedDateTime, live: Boolean, reason: String?,
    action: ClassAttendance?, onClick: () -> Unit) {
    val c = LocalKbColors.current
    val navy = Color(if (c.dark) 0xFF24427A else 0xFF1F3B6E)
    val course = slot.course
    val room = hasValidRoom(course.room)
    val minutes = Duration.between(now.toInstant(), if (live) slot.endInstant else slot.startInstant).toMinutes()
    val strong = live || minutes <= 30
    val muted = if (strong) Color(0xFFC9D5EC) else c.muted
    val ink = if (strong) Color.White else c.text
    Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(22.dp)).background(if (strong) navy else c.surface)
        .bouncyClick(pressedScale = .98f, role = Role.Button, onClick = onClick).padding(16.dp)) {
        val stacked = LocalDensity.current.fontScale > 1.4f
        if (stacked) {
            Text(if (live) "正在上课" else "下一节", color = muted, fontSize = 13.sp, lineHeight = 18.sp)
            Text("还有 ${minutesText(minutes)}", color = muted, style = TabNumStyle, fontSize = 13.sp, lineHeight = 18.sp)
        } else Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Text(if (live) "正在上课" else "下一节", Modifier.weight(1f), color = muted, fontSize = 13.sp,
                lineHeight = 18.sp, fontWeight = FontWeight.SemiBold)
            Text("还有 ${minutesText(minutes)}", color = muted, style = TabNumStyle, fontSize = 13.sp, lineHeight = 18.sp,
                fontWeight = FontWeight.SemiBold, textAlign = androidx.compose.ui.text.style.TextAlign.End, modifier = Modifier.weight(1.6f).semantics {
                    stateDescription = if (live) "距离下课" else "距离上课"
                })
        }
        Spacer(Modifier.height(8.dp))
        val small = !room || course.room.length > 10 || LocalDensity.current.fontScale > 1.3f
        Text(if (room) course.room else "未排地点", color = ink, maxLines = 2, overflow = TextOverflow.Ellipsis,
            fontSize = if (small) 20.sp else if (strong) 32.sp else 24.sp,
            lineHeight = if (small) 28.sp else if (strong) 40.sp else 32.sp, fontWeight = FontWeight.Bold)
        Text(course.name, color = ink, fontSize = 17.sp, lineHeight = 24.sp, fontWeight = FontWeight.SemiBold,
            maxLines = 2, overflow = TextOverflow.Ellipsis)
        Text(listOf(course.sectionsText(), shortTeachers(course.teacher)).filter { it.isNotBlank() }.joinToString(" · "),
            color = muted, fontSize = 13.sp, lineHeight = 19.sp)
        if (reason != null) Text("不得翘课 $reason", color = ink, fontSize = 13.sp)
        if (live) {
            val progress = Duration.between(slot.startInstant, now.toInstant()).seconds.toFloat() /
                Duration.between(slot.startInstant, slot.endInstant).seconds.coerceAtLeast(1)
            Spacer(Modifier.height(14.dp))
            Box(Modifier.fillMaxWidth().height(4.dp).background(Color.White.copy(.22f), CircleShape)) {
                Box(Modifier.fillMaxWidth(progress.coerceIn(0f, 1f)).height(4.dp).background(Color.White, CircleShape))
            }
        }
        if (action != null) {
            Spacer(Modifier.height(14.dp))
            var visible by remember { mutableStateOf(false) }
            DisposableEffect(action.id, visible) {
                action.visibility(visible)
                onDispose { action.visibility(false) }
            }
            Row(Modifier.fillMaxWidth().onGloballyPositioned {
                val bounds = it.boundsInWindow()
                visible = bounds.height >= it.size.height * .6f && bounds.width >= it.size.width * .8f
            }.clip(RoundedCornerShape(14.dp)).background(Color.White)
                .semantics { contentDescription = if (action.signed) "已签到" else "签到，${action.count} 项进行中" }
                .bouncyClick(role = Role.Button, onClick = action.open).heightIn(min = 48.dp).padding(horizontal = 14.dp),
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Box(Modifier.size(8.dp).background(if (action.signed) Color(0xFF146B40) else Color(0xFFC1331A), CircleShape))
                Column(Modifier.weight(1f).padding(vertical = 8.dp)) {
                    Text(if (action.signed) "已签到" else "去签到", fontWeight = FontWeight.Bold,
                        color = Color(0xFF1F3B6E), fontSize = 16.sp, lineHeight = 22.sp)
                    if (stacked) Text(action.label, color = Color(0xFF465065), fontSize = 13.sp, lineHeight = 18.sp)
                }
                if (!stacked) Text(action.label, color = Color(0xFF465065), fontSize = 13.sp)
            }
        }
    }
}

@Composable
private fun PlannerSummary(
    schedule: Schedule,
    day: TodayDay,
    agenda: List<AgendaItem>,
    now: ZonedDateTime,
    onOpenExams: () -> Unit,
    onOpenAgenda: (AgendaItem?) -> Unit,
) {
    val colors = LocalKbColors.current
    val exam = nextExamOutsideDay(schedule, day, now)
    val unpublished = schedule.unpublishedExams.size
    val tasks = Agenda.openTasks(agenda, now.toLocalDate().plusDays(7).atTime(LocalTime.MAX))
        .filter { it.date != day.date }
    Column(Modifier.padding(top = 10.dp).fillMaxWidth().clip(RoundedCornerShape(KbShape.card)).background(colors.surface)) {
        if (exam != null || unpublished > 0) {
            val start = exam?.startInstant?.atZone(now.zone)
            Row(
                Modifier.fillMaxWidth().bouncyClick(role = Role.Button, onClick = onOpenExams)
                    .heightIn(min = 50.dp).padding(horizontal = 16.dp, vertical = 12.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text("考试", fontSize = 14.sp, fontWeight = FontWeight.SemiBold,
                    color = if (start?.toLocalDate() == now.toLocalDate()) colors.must else colors.text)
                Text(
                    if (start != null) "${start.toLocalDate().md()} ${start.toLocalTime().hm()} · ${exam.name}"
                    else "${unpublished} 门待公布时间",
                    modifier = Modifier.weight(1f).padding(horizontal = 10.dp),
                    fontSize = 13.sp, color = colors.text, style = TabNumStyle, maxLines = 1, overflow = TextOverflow.Ellipsis,
                )
                if (start != null && unpublished > 0) {
                    Text("${unpublished} 门待公布", Modifier.padding(end = 6.dp), color = colors.muted, fontSize = 12.sp)
                }
                IconChevron(left = false, color = colors.tickMajor)
            }
            Spacer(Modifier.fillMaxWidth().padding(horizontal = 16.dp).height(1.dp).background(colors.divider))
        }
        Row(
            Modifier.fillMaxWidth().bouncyClick(role = Role.Button) { onOpenAgenda(null) }.heightIn(min = 50.dp)
                .padding(horizontal = 16.dp, vertical = 12.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Text("个人待办", color = colors.text, fontSize = 14.sp, fontWeight = FontWeight.SemiBold)
            val overdue = tasks.count { it.dueAt.atZone(now.zone).toInstant() < now.toInstant() }
            val summary = when {
                overdue > 0 -> "$overdue 项已逾期"
                tasks.isNotEmpty() -> "7 天内 ${tasks.size} 项待交"
                else -> ""
            }
            Text(summary, Modifier.weight(1f).padding(horizontal = 10.dp), color = if (overdue > 0) colors.must else colors.muted,
                fontSize = 13.sp)
            Text("＋ 添加", fontSize = 13.sp, color = colors.accent, fontWeight = FontWeight.SemiBold)
        }
    }
}
