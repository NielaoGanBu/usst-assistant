package top.nyqking.tronclasslite.ui

import androidx.compose.animation.core.animateDpAsState
import androidx.compose.animation.core.spring
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalWindowInfo
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.input.nestedscroll.NestedScrollConnection
import androidx.compose.ui.input.nestedscroll.NestedScrollSource
import androidx.compose.ui.input.nestedscroll.nestedScroll
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.Velocity
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import java.time.Instant
import top.nyqking.kb.Schedule
import top.nyqking.kb.ui.CalendarTransition
import top.nyqking.kb.ui.ClassAttendance
import top.nyqking.kb.ui.SchedulePages
import top.nyqking.kb.ui.floatingShadow
import top.nyqking.kb.ui.glassEdge
import top.nyqking.kb.ui.segmentShadow
import top.nyqking.tronclasslite.R
import top.nyqking.tronclasslite.data.Course
import top.nyqking.tronclasslite.data.Fmt
import top.nyqking.tronclasslite.data.RollcallItem
import top.nyqking.tronclasslite.data.RollcallKind

@Composable
internal fun CampusMark(size: Dp) {
    Box(Modifier.size(size).clip(RoundedCornerShape(26))) {
        Image(painterResource(R.drawable.ic_launcher_background), null, Modifier.matchParentSize())
        Image(
            painterResource(R.drawable.ic_launcher_foreground), null,
            Modifier.requiredSize(size * 1.42f),
        )
    }
}

internal fun AppState.matchedCall(slot: Schedule.Slot, now: Instant = Instant.now()): RollcallItem? {
    if (user == null || rollcallError != null || now < slot.startInstant || now >= slot.endInstant) return null
    val current = semesters.firstOrNull { it.isActive }?.id
    if (current != null && current != selectedSemesterId) return null
    val course = findClassroomCourse(slot.originalCourse, courses) ?: return null
    return rollcalls.singleOrNull { it.courseId == course.id && Fmt.attendanceBucket(it) == Fmt.AttendanceBucket.IN_PROGRESS }
}

internal fun AppState.slotAttendance(slot: Schedule.Slot, now: Instant): ClassAttendance? {
    if (user == null || rollcallError != null) return null
    val call = matchedCall(slot, now)
    if (call == null) {
        val current = semesters.firstOrNull { it.isActive }?.id
        if (current != null && current != selectedSemesterId) return null
        val course = findClassroomCourse(slot.originalCourse, courses) ?: return null
        val signed = rollcalls.any { record ->
            val at = Fmt.parseInstant(record.startAt)
            record.courseId == course.id && at != null && at >= slot.startInstant && at < slot.endInstant &&
                Fmt.attendanceBucket(record) == Fmt.AttendanceBucket.ON_CALL
        }
        return if (signed) ClassAttendance(true, "查看记录", 0) { openRollcall() } else null
    }
    val label = when (call.kind) {
        RollcallKind.NUMBER -> "数字口令"
        RollcallKind.QR -> "扫码"
        RollcallKind.RADAR -> "定位"
        RollcallKind.SELF_REGISTRATION -> "自主签到"
        else -> ""
    }
    return ClassAttendance(false, label, 1, id = call.id, visibility = { shown ->
        if (shown) inlineRollcallId = call.id else if (inlineRollcallId == call.id) inlineRollcallId = null
    }) { quickRollcall(call) }
}

@Composable
internal fun RollcallStrip(app: AppState, live: List<RollcallItem>, another: Boolean) {
    val p = LocalLiteColors.current
    val problem = app.rollcallError != null
    if (!problem && live.isEmpty()) return
    Row(Modifier.widthIn(max = 480.dp).fillMaxWidth().padding(horizontal = 16.dp)
        .floatingShadow(p.dark).clip(CircleShape).background(p.raised)
        .border(.5.dp, p.glassBorder, CircleShape).glassEdge(p.glassHighlight)
        .semantics { role = Role.Button; contentDescription = if (problem) "签到同步失败" else "签到，${live.size} 项进行中" }
        .springClickable { if (problem) app.loadRollcalls() else app.quickRollcall(live.singleOrNull()) }
        .heightIn(min = 52.dp).padding(start = 16.dp, end = 6.dp, top = 5.dp, bottom = 5.dp),
        horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
        Box(Modifier.size(8.dp).background(if (problem) p.amber else p.signal, CircleShape))
        Row(Modifier.weight(1f), horizontalArrangement = Arrangement.spacedBy(6.dp),
            verticalAlignment = Alignment.CenterVertically) {
            Text(when {
                problem -> "签到同步失败"
                another -> "另有 ${live.size} 场签到"
                live.size > 1 -> "${live.size} 场签到进行中"
                else -> live.first().courseName.ifBlank { "课堂签到" }
            }, Modifier.weight(1f, fill = false), color = p.ink, fontSize = 15.sp, fontWeight = FontWeight.SemiBold,
                maxLines = 1, overflow = TextOverflow.Ellipsis)
            if (!problem && live.size == 1 && !another && LocalDensity.current.fontScale <= 1.3f)
                Text("正在签到", color = p.ink2, fontSize = 13.sp)
        }
        Text(if (problem) "重试" else "去签到",
            Modifier.background(p.primary, CircleShape).padding(horizontal = 15.dp, vertical = 9.dp),
            color = p.onPrimary, fontSize = 15.sp, fontWeight = FontWeight.SemiBold)
    }
}

@Composable
private fun DayWeekSwitch(tab: LiteTab, app: AppState, enabled: Boolean) {
    val p = LocalLiteColors.current
    val position by animateDpAsState(if (tab == LiteTab.Today) 2.dp else 50.dp, spring(1f, 260f), label = "day-week")
    Box(Modifier.background(p.cardAlt, RoundedCornerShape(12.dp))) {
        Box(Modifier.offset { androidx.compose.ui.unit.IntOffset(position.roundToPx(), 2.dp.roundToPx()) }.size(44.dp).segmentShadow(RoundedCornerShape(10.dp))
            .background(p.segmentFill, RoundedCornerShape(10.dp)))
        Row {
            listOf(LiteTab.Today, LiteTab.Schedule).forEach { item ->
                Box(Modifier.size(48.dp).semantics { role = Role.Tab; selected = item == tab }
                    .springClickable(enabled = enabled) { app.tab = item }, contentAlignment = Alignment.Center) {
                    Text(if (item == LiteTab.Today) "日" else "周", fontSize = 15.sp, fontWeight = FontWeight.SemiBold,
                        color = if (item == tab) p.segmentInk else p.ink2)
                }
            }
        }
    }
}

// 日/周到边界时，不把剩余横向位移、惯性传给主分页。纵向列表和下拉刷新仍走原来的链路。
private object CalendarScrollBoundary : NestedScrollConnection {
    override fun onPostScroll(consumed: Offset, available: Offset, source: NestedScrollSource) =
        Offset(available.x, 0f)

    override suspend fun onPostFling(consumed: Velocity, available: Velocity) = Velocity(available.x, 0f)
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun SchoolPage(tab: LiteTab, app: AppState, campus: SchedulePages, browse: HomeBrowseState,
    offline: Boolean, showCall: Boolean, unread: Int, modifier: Modifier, onSignIn: (LiteTab) -> Unit) {
    val p = LocalLiteColors.current
    val width = with(LocalDensity.current) { LocalWindowInfo.current.containerSize.width.toDp() }
    val compact = width < 360.dp
    val large = LocalDensity.current.fontScale >= 1.5f
    val study = tab in DockPage.Study
    val calendar = tab in DockPage.Today
    val error = if (study) app.todoError ?: app.courseError else campus.error
    val busy = if (study) app.loadingCore else campus.syncing
    val next = nextDeadline(app.todos, campus.timeMillis)
    val title = when (tab) {
        LiteTab.Today -> campus.dayTitle
        LiteTab.Schedule -> campus.weekTitle
        LiteTab.Tools -> "校园"
        else -> "学习"
    }
    val desc = when {
        offline && study -> "离线模式"
        busy -> if (study) "正在同步" else "正在同步教务数据"
        error != null -> "同步未完成，点按重试"
        study -> if (app.todos.isEmpty()) "作业都交了" else "${app.todos.size} 项待交" +
            (next?.takeUnless { large }?.let { "，最早" + Fmt.shortDateTime(it.endTime, campus.timeMillis) } ?: "")
        tab == LiteTab.Tools -> when {
            campus.demo -> "本机演示"
            offline -> "离线 · 校园工具"
            else -> "宿舍与教务工具"
        }
        else -> {
            val date = if (tab == LiteTab.Schedule) campus.weekDescription else campus.dayDescription
            val short = compact || LocalDensity.current.fontScale > 1.15f ||
                (tab == LiteTab.Schedule && width < 395.dp)
            val range = when {
                tab == LiteTab.Schedule && short -> date.substringBefore(" · ")
                    .replace("月", "/").replace("日", "").replace(" 至 ", " – ")
                short || (campus.demo && (tab == LiteTab.Schedule || width < 395.dp)) -> date.substringBefore(" · ")
                else -> date
            }
            range + when {
                campus.demo && short -> " · 演示"
                campus.demo -> " · 本机演示"
                offline -> " · 离线"
                else -> ""
            }
        }
    }
    fun refresh() {
        if (campus.editing) return
        if (!study) campus.refresh()
        if (!offline && (study || tab == LiteTab.Today)) app.refreshAll(userInitiated = true)
    }
    val actions: @Composable RowScope.() -> Unit = {
        if (calendar) DayWeekSwitch(tab, app, !campus.editing)
        if (campus.editing) {
            val live = app.rollcalls.count { Fmt.attendanceBucket(it) == Fmt.AttendanceBucket.IN_PROGRESS }
            if (live > 0) Box(Modifier.size(48.dp).semantics { contentDescription = "签到，$live 项进行中" }
                .springClickable { app.openRollcall() }, contentAlignment = Alignment.Center) {
                LiteIconView(LiteIcon.Radar, p.signal)
            }
        } else {
            val alert = campus.profile.restricted && campus.cached
            Box(Modifier.padding(start = 6.dp).size(48.dp).semantics {
                role = Role.Button
                contentDescription = "个人中心"
                stateDescription = listOfNotNull(
                    if (alert) "${campus.profile.missing} 项待设置" else null,
                    if (unread > 0) "$unread 条未读消息" else null,
                    if (app.availableUpdate != null) "有新版" else null,
                ).joinToString("，")
            }.springClickable { app.push(Route.Profile.Main) }, contentAlignment = Alignment.Center) {
                IdentityFace(app.profileName(campus))
                if (alert || unread > 0 || app.availableUpdate != null) Box(Modifier.align(Alignment.TopEnd).padding(5.dp)
                    .size(12.dp).background(if (alert) p.amberFill else p.accent, CircleShape).border(2.dp, p.canvas, CircleShape))
            }
        }
    }
    Box(Modifier.fillMaxSize(), contentAlignment = Alignment.TopCenter) {
        Column(Modifier.widthIn(max = 560.dp).fillMaxSize().statusBarsPadding().navigationBarsPadding()) {
            Column(modifier.padding(start = if (compact) 14.dp else 20.dp, end = 10.dp, top = 8.dp, bottom = 4.dp)) {
                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    Column(Modifier.weight(1f).padding(end = if (tab == LiteTab.Schedule) 8.dp else 0.dp)
                        .semantics(mergeDescendants = true) {
                            customActions = listOf(CustomAccessibilityAction("刷新") { refresh(); true })
                        }.then(if (error != null) Modifier.springClickable { refresh() } else Modifier)) {
                        Text(title, color = p.ink, fontWeight = FontWeight.Bold, fontSize = if (large && calendar) 24.sp else 30.sp,
                            lineHeight = if (large && calendar) 30.sp else 36.sp, letterSpacing = (-.4).sp,
                            maxLines = 1, overflow = TextOverflow.Ellipsis)
                        if (!large || !calendar) Text(desc, color = if (error != null) p.amber else p.ink2, fontSize = 13.sp,
                            lineHeight = 18.sp, style = MaterialTheme.typography.bodySmall, maxLines = 2, overflow = TextOverflow.Ellipsis)
                    }
                    actions()
                }
                if (large && calendar) Text(desc, color = if (error != null) p.amber else p.ink2,
                    fontSize = 13.sp, lineHeight = 18.sp, maxLines = 1, overflow = TextOverflow.Ellipsis,
                    modifier = if (error == null) Modifier else Modifier.springClickable { refresh() }.heightIn(min = 48.dp))
            }
            val bottom = if (campus.editing) 0.dp else if (showCall) (if (large) 166.dp else 146.dp) else 84.dp
            when {
                study && offline -> Column(Modifier.weight(1f).fillMaxWidth().padding(bottom = bottom),
                    horizontalAlignment = Alignment.CenterHorizontally) {
                    Box(Modifier.weight(1f)) { OfflineClassroom(tab, app.restoreFailed) { onSignIn(tab) } }
                    androidx.compose.material3.TextButton(onClick = { onSignIn(LiteTab.Rollcall) }) { Text("登录后签到") }
                }
                study -> CoursesScreen(app, browse, campus, bottom)
                else -> PullToRefreshBox(
                    isRefreshing = busy, onRefresh = ::refresh,
                    modifier = Modifier.weight(1f).fillMaxWidth().padding(bottom = bottom)
                        .then(if (calendar) Modifier.nestedScroll(CalendarScrollBoundary) else Modifier)
                        .then(if (tab == LiteTab.Schedule) Modifier else Modifier.drawWithContent {
                            drawContent()
                            val start = (size.height - 30.dp.toPx()).coerceAtLeast(0f)
                            if (size.height > start) drawRect(
                                Brush.verticalGradient(listOf(p.canvas.copy(alpha = 0f), p.canvas), start, size.height),
                                topLeft = androidx.compose.ui.geometry.Offset(0f, start),
                                size = androidx.compose.ui.geometry.Size(size.width, size.height - start),
                            )
                        }),
                ) {
                    if (tab == LiteTab.Tools) campus.tools { onSignIn(LiteTab.Tools) }
                    else {
                        val states = androidx.compose.runtime.saveable.rememberSaveableStateHolder()
                        CalendarTransition(week = tab == LiteTab.Schedule) {
                            states.SaveableStateProvider(tab.name) {
                                if (tab == LiteTab.Schedule) campus.week() else campus.today()
                            }
                        }
                    }
                }
            }
        }
    }
}

@Composable
internal fun OfflineClassroom(tab: LiteTab, restoreFailed: Boolean, onSignIn: () -> Unit) {
    EmptyPlaceholder(
        icon = tab.icon,
        title = "${tab.label}需要学校会话",
        subtitle = if (restoreFailed) "联网后可重新验证。课表、考试和成绩仍可离线查看。"
            else "登录后即可同步课堂数据，已缓存的教务内容仍可查看。",
        actionLabel = if (restoreFailed) "重新验证" else "学校统一登录",
        onAction = onSignIn,
    )
}

/** 只做确定匹配，不能用封面缩写、前缀或模糊词把课表带进另一个教学班。 */
internal fun findClassroomCourse(slot: Schedule.Course, courses: List<Course>): Course? {
    if (slot.isCustom || slot.name.isBlank()) return null
    val sameName = courses.filter { course ->
        course.name.trim() == slot.name.trim() || course.fullName.trim() == slot.name.trim()
    }
    val match = sameName.singleOrNull() ?: return null
    if (slot.code.isNotBlank() && match.code.isNotBlank() && slot.code != match.code) return null
    if (slot.teacher.isNotBlank() && match.instructors.isNotEmpty()) {
        val listed = slot.teacher.split('、', ',', '，', ';', '；').map { it.trim() }
        if (match.instructors.none { it.trim() in listed }) return null
    }
    return match
}

@Composable
internal fun DeadlineFooter(app: AppState, date: java.time.LocalDate?) {
    if (app.user == null) return
    val p = LocalLiteColors.current
    if (app.todoError != null) StudyRetry("作业同步失败") { app.refreshAll(userInitiated = true) }
    val now = minuteClock()
    val next = nextDeadline(app.todos, now) ?: return
    val due = Fmt.parseInstant(next.endTime) ?: return
    if (due.atZone(java.time.ZoneId.systemDefault()).toLocalDate() == date) return
    val past = due.toEpochMilli() < now
    Row(Modifier.padding(top = 8.dp).fillMaxWidth().clip(RoundedCornerShape(18.dp)).background(p.card)
        .springClickable { app.openActivity(next.id, next.courseId, next.courseName) }
        .heightIn(min = 58.dp).padding(horizontal = 16.dp, vertical = 10.dp),
        horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
        Column {
            Text(if (past) "已逾期" else "最近截止", color = if (past) p.signal else p.ink2, fontSize = 13.sp)
            Text(Fmt.shortDateTime(next.endTime), color = p.ink2, style = MaterialTheme.typography.bodySmall)
        }
        Text(next.title, Modifier.weight(1f), color = p.ink, fontWeight = FontWeight.SemiBold, fontSize = 15.sp,
            maxLines = 2, overflow = TextOverflow.Ellipsis)
        LiteIconView(LiteIcon.ChevronRight, p.ink3, size = 14.dp)
    }
}
