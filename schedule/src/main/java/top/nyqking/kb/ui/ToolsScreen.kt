package top.nyqking.kb.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import java.time.ZonedDateTime
import java.time.temporal.ChronoUnit
import java.util.Locale
import top.nyqking.kb.AgendaItem
import top.nyqking.kb.GpaSummary
import top.nyqking.kb.Schedule
import top.nyqking.kb.schoolTime

/** 「校园」页的教务摘要，由调用方从本机数据算好 */
data class ToolsState(
    val gpa: GpaSummary?,
    val friendCount: Int,
)

/** 按宿舍、考试和教务用途组织，直接操作，不再经过工具目录。 */
@Composable
fun ToolsScreen(
    dormCard: @Composable () -> Unit,
    schedule: Schedule,
    now: ZonedDateTime,
    agenda: List<AgendaItem>,
    state: ToolsState,
    onOpenExams: () -> Unit,
    onOpenGrades: () -> Unit,
    onOpenAgenda: () -> Unit,
    onOpenFreeRooms: () -> Unit,
    onOpenCompare: () -> Unit,
    onOpenShare: () -> Unit,
    onOpenHolidays: () -> Unit,
    bottom: Dp = 0.dp,
    selection: @Composable () -> Unit = {},
) {
    val schoolDate = now.schoolTime().toLocalDate()

    val exam = remember(schedule, now) { examCard(schedule, now) }
    val openTasks = remember(agenda) { agenda.filter { it.kind == AgendaItem.Kind.TASK && !it.done }.sortedBy { it.dueAt } }
    val nextOff = remember(schedule, schoolDate) {
        (0L..150L).asSequence().map { schoolDate.plusDays(it) }.firstOrNull { schedule.calendar[it]?.off == true }
    }

    val gpa = state.gpa
    val offDays = nextOff?.let { ChronoUnit.DAYS.between(schoolDate, it) }
    val holiday = when {
        nextOff == null -> "近期没有放假"
        offDays == 0L -> "${schedule.calendar[nextOff]?.name?.ifBlank { null } ?: "放假"} · 今天"
        else -> "${schedule.calendar[nextOff]?.name?.ifBlank { null } ?: "放假"} · ${nextOff.withWeekday()} 起"
    }

    val scroll = rememberScrollState()
    val canvas = LocalKbColors.current.bg
    ElasticOverscrollBox(Modifier.fillMaxSize(), pullToRefresh = true) {
        Column(
            Modifier.scrollBehindControls(bottom).fillMaxSize().drawWithContent {
                drawContent()
                if (scroll.value > 0) {
                    val fade = 20.dp.toPx().coerceAtMost(size.height)
                    if (fade > 0f) drawRect(
                        brush = Brush.verticalGradient(0f to canvas, .18f to canvas, 1f to canvas.copy(alpha = 0f), endY = fade),
                        size = Size(size.width, fade),
                    )
                }
            }.verticalScroll(scroll).padding(horizontal = 16.dp).padding(top = 12.dp, bottom = bottom + 16.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            ElasticCard(index = 0, totalCount = 3) { dormCard() }
            ElasticCard(index = 1, totalCount = 3) {
                ToolGroup("教务") {
                    ToolRow(MenuGlyph.EXAM, "考试安排", exam.second, exam.first, exam.third, onOpenExams)
                    ToolDivider()
                    selection()
                    ToolDivider()
                    ToolRow(MenuGlyph.GRADES, "成绩与 GPA",
                        gpa?.let { String.format(Locale.CHINA, "绩点 %.2f · %s 学分", it.weightedGpa, trimCredits(it.passedCredits)) }
                            ?: "查成绩与绩点试算", onClick = onOpenGrades)
                    ToolDivider()
                    ToolRow(MenuGlyph.FREE_ROOM, "空教室", "按日期和节次查询", onClick = onOpenFreeRooms)
                }
            }
            ElasticCard(index = 2, totalCount = 3) {
                ToolGroup("日程与分享") {
                    ToolRow(MenuGlyph.TASK, "个人待办", openTasks.firstOrNull()?.let {
                        "${openTasks.size} 项 · ${countdownLabel(now.toLocalDateTime(), it.dueAt)}"
                    } ?: "记录日程和截止时间", onClick = onOpenAgenda)
                    ToolDivider()
                    ToolRow(MenuGlyph.COMPARE, "和同学对比",
                        if (state.friendCount > 0) "已导入 ${state.friendCount} 位同学" else "找共同空闲时间", onClick = onOpenCompare)
                    ToolDivider()
                    ToolRow(MenuGlyph.SHARE, "分享与锁屏壁纸", "生成课表链接、二维码或壁纸", onClick = onOpenShare)
                    if (schedule.isUsst) {
                        ToolDivider()
                        ToolRow(MenuGlyph.HOLIDAY, "放假与调休", holiday, onClick = onOpenHolidays)
                    }
                }
            }
        }
    }
}

@Composable
private fun ToolGroup(title: String, rows: @Composable () -> Unit) {
    val c = LocalKbColors.current
    Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Text(title, Modifier.padding(start = 4.dp, top = 6.dp), color = c.text,
            fontSize = 18.sp, fontWeight = FontWeight.Bold)
        Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(18.dp)).background(c.surface)) { rows() }
    }
}

@Composable
private fun ToolDivider() = HorizontalDivider(Modifier.padding(start = 48.dp), color = LocalKbColors.current.divider)

private fun trimCredits(v: Double): String = if (v % 1.0 == 0.0) v.toInt().toString() else v.toString()

/** 考试卡片：（大字，小字，是否今天要考） */
private fun examCard(schedule: Schedule, now: ZonedDateTime): Triple<String, String, Boolean> {
    if (!schedule.examsKnown) return Triple("没读到", "上次更新课表时没读到考试信息，点开重新读取", false)
    val upcoming = schedule.upcomingExams(now.toInstant())
    val next = upcoming.firstOrNull { it.startAt != null }
    val pending = upcoming.filter { it.startAt == null }
    return when {
        next != null -> {
            val start = checkNotNull(next.startInstant).atZone(now.zone)
            val days = ChronoUnit.DAYS.between(now.toLocalDate(), start.toLocalDate())
            val stat = when (days) {
                0L -> "今天 ${start.toLocalTime().hm()}"
                1L -> "明天 ${start.toLocalTime().hm()}"
                else -> "还有 $days 天"
            }
            val sub = listOfNotNull(
                next.name,
                "${start.toLocalDate().withWeekday()} ${start.toLocalTime().hm()}",
                next.room.takeIf { it.isNotBlank() },
            ).joinToString(" · ") + if (pending.isNotEmpty()) "；另有 ${pending.size} 门待公布" else ""
            Triple(stat, sub, days == 0L)
        }
        pending.isNotEmpty() -> Triple("${pending.size} 门待公布", pending.take(3).joinToString("、") { it.name } + " · 时间和考场还没公布", false)
        schedule.exams.isEmpty() -> Triple("还没排考试", "教务排好后会出现在这里，并自动提醒", false)
        else -> Triple("都考完了", "这学期的考试已经结束", false)
    }
}

@Composable
internal fun ToolRow(
    glyph: MenuGlyph,
    title: String,
    detail: String,
    status: String? = null,
    urgent: Boolean = false,
    onClick: () -> Unit,
) {
    val c = LocalKbColors.current
    val tint = if (urgent) c.mustInk else c.accent
    Row(
        Modifier.fillMaxWidth().heightIn(min = 58.dp)
            .bouncyClick(pressedScale = .98f, role = Role.Button, onClick = onClick)
            .padding(horizontal = 15.dp, vertical = 9.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(11.dp),
    ) {
        Box(
            Modifier.size(22.dp),
            contentAlignment = Alignment.Center,
        ) { MenuIcon(glyph, tint) }
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
                Text(title, color = c.text, fontWeight = FontWeight.SemiBold, fontSize = 16.sp, lineHeight = 21.sp, modifier = Modifier.weight(1f, fill = false))
                if (status != null) Text(status, Modifier.weight(1f, fill = false), color = tint, fontWeight = FontWeight.Bold, fontSize = 14.sp, lineHeight = 20.sp, style = TabNumStyle)
            }
            Text(detail, color = c.muted, fontSize = 13.sp, lineHeight = 18.sp, maxLines = 2, overflow = TextOverflow.Ellipsis)
        }
        IconChevron(left = false, color = c.muted, size = 12.dp)
    }
}
