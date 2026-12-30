package top.nyqking.kb.ui

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.Trace
import androidx.activity.compose.BackHandler
import androidx.activity.compose.LocalActivity
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutVertically
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.boundsInWindow
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.content.ContextCompat
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleOwner
import java.time.ZonedDateTime
import java.time.temporal.ChronoUnit
import kotlin.math.abs
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.drop
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import top.nyqking.kb.Agenda
import top.nyqking.kb.AgendaItem
import top.nyqking.kb.AppearanceSettings
import top.nyqking.kb.AppearanceStore
import top.nyqking.kb.BuildConfig
import top.nyqking.kb.CalendarExport
import top.nyqking.kb.CampusSession
import top.nyqking.kb.ClassReminders
import top.nyqking.kb.CourseDraft
import top.nyqking.kb.CourseEditor
import top.nyqking.kb.DormEndpoint
import top.nyqking.kb.DormNetwork
import top.nyqking.kb.DormNetworkStore
import top.nyqking.kb.Friends
import top.nyqking.kb.GradesMath
import top.nyqking.kb.GradesStore
import top.nyqking.kb.KeepAlive
import top.nyqking.kb.MustAlarm
import top.nyqking.kb.NextClassTile
import top.nyqking.kb.Schedule
import top.nyqking.kb.ScheduleAccount
import top.nyqking.kb.ScheduleApi
import top.nyqking.kb.ScheduleDiff
import top.nyqking.kb.ScheduleStore
import top.nyqking.kb.SchoolCalendar
import top.nyqking.kb.SelectionScope
import top.nyqking.kb.SelectionStore
import top.nyqking.kb.ThemeMode
import top.nyqking.kb.UsstPortal
import top.nyqking.kb.WidgetHealth
import top.nyqking.kb.schoolTime

/** 宿主只提供一套顶栏、分页和设置。编辑器、提醒和弹层在分页外持有，不随滑动销毁。 */
class SchedulePages internal constructor(
    val ready: Boolean,
    val cached: Boolean,
    val demo: Boolean,
    val syncing: Boolean,
    val editing: Boolean,
    val hasOverlay: Boolean,
    val noticesHeld: Boolean,
    val date: String,
    val timeMillis: Long,
    val summary: String,
    val studentName: String?,
    val error: String?,
    val today: @Composable (bottom: Dp) -> Unit,
    val week: @Composable (bottom: Dp) -> Unit,
    val tools: @Composable (bottom: Dp, onSignIn: () -> Unit) -> Unit,
    val profile: ScheduleProfile,
    val dayTitle: String,
    val dayDescription: String,
    val weekTitle: String,
    val weekDescription: String,
    val resetDate: () -> Unit,
    val nextClasses: List<Schedule.Slot>,
    val refresh: () -> Unit,
    val restore: () -> Unit,
    val importLink: () -> Unit,
    val about: () -> Unit,
    val loadDemo: (() -> Unit)?,
    val confirmLogout: () -> Unit,
    val dismissForNavigation: () -> Unit,
    val openSelection: () -> Unit,
)

/** 课表、标记或校历变了以后：小组件、课前提醒、上课状态、系统日历全部跟上 */
private suspend fun afterDataChanged(app: Context, syncCalendar: Boolean = true) = withContext(Dispatchers.IO) {
    KeepAlive.resyncAll(app)
    if (syncCalendar) CalendarExport.resyncIfEnabled(app)
}

internal data class LocalSchedule(
    val saved: ScheduleStore.Saved?,
    val appearance: AppearanceSettings,
    val reminders: ClassReminders.Settings,
    val agenda: List<AgendaItem>,
)

internal suspend fun readLocalSchedule(context: Context) = withContext(Dispatchers.IO) {
    Trace.beginSection("USST.readLocalSchedule")
    try {
        LocalSchedule(ScheduleStore.read(context), AppearanceStore.load(context),
            ClassReminders.readSettings(context), Agenda.load(context))
    } finally {
        Trace.endSection()
    }
}

@Composable
fun ScheduleHost(
    enabled: Boolean,
    relayDigest: String,
    relayHost: String,
    relayIp: String,
    classroomProfile: String?,
    offlineRestore: Boolean,
    showingHome: Boolean,
    allowSharePreview: Boolean,
    showingWeek: Boolean,
    showingCampus: Boolean,
    dark: Boolean,
    themeMode: String,
    onTheme: (String) -> Unit,
    requestedShare: String?,
    onConsumeShare: () -> Unit,
    appVersion: String,
    onShowToast: (String) -> Unit,
    onLogout: () -> Unit,
    onNavigateWeek: () -> Unit,
    resumeCount: Int,
    foreground: Boolean,
    classroomSummary: @Composable (java.time.LocalDate?) -> Unit,
    classroomCourse: (Schedule.Course) -> (() -> Unit)?,
    deadlines: List<top.nyqking.kb.ClassDeadline> = emptyList(),
    attendance: (Schedule.Slot, java.time.Instant) -> ClassAttendance? = { _, _ -> null },
    clock: java.time.Clock? = null,
    onNavigateDay: () -> Unit = {},
    onNavigateReminder: (() -> Unit)? = null,
    campusUnderScanner: Boolean = false,
    content: @Composable (SchedulePages) -> Unit,
) {
    val context = LocalContext.current
    val appContext = context.applicationContext
    val scope = rememberCoroutineScope()
    var saved by remember(enabled) { mutableStateOf<ScheduleStore.Saved?>(null) }
    var ready by remember(enabled) { mutableStateOf(!enabled) }
    var appearance by remember(enabled) { mutableStateOf(AppearanceSettings()) }
    var reminderSettings by remember(enabled) { mutableStateOf(ClassReminders.Settings()) }
    var agenda by remember(enabled) { mutableStateOf(emptyList<AgendaItem>()) }
    val lifecycle = (LocalActivity.current as? LifecycleOwner)?.lifecycle
    val currentResume by rememberUpdatedState(resumeCount)
    var loadedAtResume by remember(enabled) { mutableIntStateOf(-1) }
    LaunchedEffect(enabled) {
        if (!enabled) return@LaunchedEffect
        // 已恢复的 Activity 新挂载宿主时，ON_RESUME 计数要等下一次重组才传入。
        val startedAt = if (currentResume == 0 && lifecycle?.currentState == Lifecycle.State.RESUMED) 1 else currentResume
        val local = readLocalSchedule(appContext)
        if (saved == null) saved = local.saved
        appearance = local.appearance
        reminderSettings = local.reminders
        agenda = local.agenda
        loadedAtResume = startedAt
        ready = true
    }
    val globalMode = when (themeMode) {
        "dark" -> ThemeMode.DARK
        "oled" -> ThemeMode.OLED
        "light" -> ThemeMode.LIGHT
        else -> ThemeMode.SYSTEM
    }
    val onUpdateAppearance: (AppearanceSettings) -> Unit = { updated ->
        appearance = AppearanceStore.save(appContext, updated.copy(themeMode = globalMode))
    }
    LaunchedEffect(globalMode, enabled, ready) {
        if (enabled && ready && appearance.themeMode != globalMode) onUpdateAppearance(appearance)
    }
    var chosenWeek by rememberSaveable { mutableStateOf<Int?>(null) }
    var detailSelection by remember(saved?.username, saved?.termKey, saved?.schedule?.scheduleId) {
        mutableStateOf<CourseSelection?>(null)
    }
    val detailWrites = remember { Mutex() }
    var showReminderSheet by remember { mutableStateOf(false) }
    var showLogoutConfirm by remember { mutableStateOf(false) }
    var loggingOut by remember { mutableStateOf(false) }
    var showAbout by remember { mutableStateOf(false) }
    var scheduleChanges by remember { mutableStateOf<List<ScheduleDiff.Change>?>(null) }
    var showCalendarSheet by remember { mutableStateOf(false) }
    var showHolidaySheet by remember { mutableStateOf(false) }
    var showExams by remember { mutableStateOf(false) }
    var showSelection by remember(enabled, classroomProfile) { mutableStateOf(false) }
    // 日程与作业：first 是要编辑的条目，second 是从课程详情带过来的课名
    var agendaSheet by remember { mutableStateOf<Pair<AgendaItem?, String?>?>(null) }
    var shareScope by remember { mutableStateOf<Int?>(null) }
    var showCompare by remember { mutableStateOf(false) }
    var importPayload by rememberSaveable { mutableStateOf<String?>(null) }
    var pasteShare by remember { mutableStateOf(false) }
    // v2.0 新弹层状态
    // 手动加课 / 编辑自定义课的草稿；面板顶部在屏幕上的位置，用来让周课表把虚线块滚到面板上方
    var courseDraft by remember { mutableStateOf<CourseDraft?>(null) }
    var panelTopPx by remember { mutableStateOf<Float?>(null) }
    var freshGroup by remember { mutableStateOf<String?>(null) }
    var undoAction by remember { mutableStateOf<UndoAction?>(null) }
    var overrideSelection by remember { mutableStateOf<Pair<Schedule.Course, Int>?>(null) }
    var showGrades by remember { mutableStateOf(false) }
    var showFreeRooms by remember { mutableStateOf(false) }
    var showAppearance by remember { mutableStateOf(false) }
    var showBackup by remember { mutableStateOf(false) }
    // 后台运行面板：null 关着；true 是“小组件没按时刷新”自动弹出的，false 是从设置中打开的
    var keepAliveSheet by remember { mutableStateOf<Boolean?>(null) }

    LaunchedEffect(requestedShare, enabled) {
        if (requestedShare != null) {
            if (enabled) importPayload = requestedShare
            onConsumeShare()
        }
    }

    fun agendaChanged() {
        agenda = Agenda.load(appContext)
        scope.launch { afterDataChanged(appContext, syncCalendar = false) }
    }

    // 回到前台时重读待办：小组件上勾掉的待办要马上反映到今天页
    LaunchedEffect(resumeCount, enabled, ready) {
        if (!enabled || !ready || resumeCount == 0) return@LaunchedEffect
        // 本轮已在启动快照中读取的日程不用再读。后续返回仍取小组件的最新勾选。
        if (loadedAtResume != resumeCount) {
            val before = agenda
            val latest = withContext(Dispatchers.IO) { Agenda.load(appContext) }
            if (agenda === before) agenda = latest
            loadedAtResume = resumeCount
        }
        val hint = withContext(Dispatchers.IO) {
            Trace.beginSection("USST.reconcileOnResume")
            try {
                SelectionStore.reconcile(appContext)
                val missed = WidgetHealth.shouldHint(appContext)
                KeepAlive.onAppStart(appContext)
                if (CalendarExport.isSynced(appContext)) CalendarExport.migrateTimeZone(appContext)
                missed
            } finally {
                Trace.endSection()
            }
        }
        if (hint && keepAliveSheet == null) keepAliveSheet = true
    }

    // 校历（放假 / 调休）每 12 小时最多联网更新一次，有变化就重读课表
    LaunchedEffect(saved?.username) {
        val account = saved?.username?.takeIf { it.isNotBlank() } ?: return@LaunchedEffect
        if (saved?.schedule?.isUsst != true) return@LaunchedEffect
        val changed = withContext(Dispatchers.IO) { runCatching { SchoolCalendar.refresh(appContext) }.getOrDefault(false) }
        if (changed && saved?.username == account) {
            // 始终取最新的本机课表，以免联网期间的编辑或退出登录被旧快照覆盖。
            detailWrites.withLock {
                val before = saved
                val fresh = withContext(Dispatchers.IO) { ScheduleStore.read(appContext) }
                if (saved === before && fresh?.username == account) saved = fresh
            }
            afterDataChanged(appContext)
        }
    }

    val sync by CampusSession.status.collectAsState()
    val academicName by CampusSession.academicName.collectAsState()
    var loadingDemo by remember { mutableStateOf(false) }
    var showSchoolLogin by remember { mutableStateOf(false) }
    val syncing = sync == CampusSession.Status.Syncing || loadingDemo
    var syncFailure by remember { mutableStateOf<String?>(null) }

    // 课表、点名、课件和待办共用一个前台时钟，应用退到后台就停。
    fun readTime() = if (clock == null) ZonedDateTime.now() else ZonedDateTime.now(clock)
    var currentTime by remember(clock) { mutableStateOf(readTime()) }
    val now = currentTime.truncatedTo(ChronoUnit.MINUTES)
    LaunchedEffect(foreground, clock) {
        if (!foreground) return@LaunchedEffect
        while (true) {
            currentTime = readTime()
            delay(60_000L - System.currentTimeMillis() % 60_000L + 50L)
        }
    }

    DisposableEffect(appContext, foreground, clock) {
        if (!foreground) return@DisposableEffect onDispose { }
        val filter = IntentFilter().apply {
            addAction(Intent.ACTION_TIME_CHANGED)
            addAction(Intent.ACTION_TIMEZONE_CHANGED)
            addAction(Intent.ACTION_DATE_CHANGED)
        }
        val receiver = object : BroadcastReceiver() {
            override fun onReceive(context: Context, intent: Intent) {
                currentTime = readTime()
            }
        }
        ContextCompat.registerReceiver(appContext, receiver, filter, ContextCompat.RECEIVER_NOT_EXPORTED)
        onDispose { appContext.unregisterReceiver(receiver) }
    }
    val schoolNow = now.schoolTime()

    // 先关闭当前弹层，保留宿主的选中分页。
    BackHandler(
        enabled = showingHome && (keepAliveSheet != null || showBackup || showAppearance || showFreeRooms || showGrades || overrideSelection != null || (courseDraft != null && showingWeek) ||
            showExams || agendaSheet != null || shareScope != null || showCompare || importPayload != null ||
            showReminderSheet || showCalendarSheet || showHolidaySheet || scheduleChanges != null || detailSelection != null),
    ) {
        when {
            keepAliveSheet != null -> keepAliveSheet = null
            showBackup -> showBackup = false
            showAppearance -> showAppearance = false
            showFreeRooms -> showFreeRooms = false
            showGrades -> showGrades = false
            overrideSelection != null -> overrideSelection = null
            // 返回键：先把整页编辑器收回快速面板（新课），再关掉
            courseDraft != null && showingWeek -> courseDraft = courseDraft?.let { d ->
                if (d.expanded && d.groupId == null) d.copy(expanded = false) else null
            }
            importPayload != null -> importPayload = null
            shareScope != null -> shareScope = null
            showCompare -> showCompare = false
            agendaSheet != null -> agendaSheet = null
            showExams -> showExams = false
            scheduleChanges != null -> scheduleChanges = null
            showHolidaySheet -> showHolidaySheet = false
            showCalendarSheet -> showCalendarSheet = false
            showReminderSheet -> showReminderSheet = false
            detailSelection != null -> detailSelection = null
        }
    }

    fun applySchedule(updated: ScheduleStore.Saved) {
        val previous = saved
        saved = updated
        chosenWeek = null
        undoAction = null
        syncFailure = null
        if (previous != null && previous.username == updated.username && previous.savedAt != updated.savedAt) {
            val diff = ScheduleDiff.compute(previous.schedule, updated.schedule)
            if (diff.isEmpty()) onShowToast("课表已更新，和上次相比没有变化") else scheduleChanges = diff
        }
    }

    // 统一认证异步完成后读取已经落盘的快照，不销毁当前分页。
    LaunchedEffect(sync, enabled, ready) {
        if (!enabled || !ready) return@LaunchedEffect
        val update = sync as? CampusSession.Status.Updated ?: return@LaunchedEffect
        if (loggingOut || saved?.savedAt?.toEpochMilli() == update.revision) return@LaunchedEffect
        val next = withContext(Dispatchers.IO) { ScheduleStore.read(appContext) }
        if (next != null && next.savedAt?.toEpochMilli() == update.revision) applySchedule(next)
    }

    fun fetch(afterWebLogin: Boolean = false, demo: Boolean = false) {
        if (syncing || loggingOut || !enabled) return
        val current = saved
        if (current != null && current.username.isBlank() && !demo) {
            onShowToast("正在使用本机演示数据，可在设置中退出演示")
            return
        }
        scope.launch {
            syncFailure = null
            try {
                if (demo) {
                    loadingDemo = true
                    val updated = withContext(Dispatchers.IO) {
                        ScheduleStore.save(appContext, ScheduleApi.demo(appContext), "")
                    }
                    applySchedule(updated)
                    afterDataChanged(appContext)
                } else {
                    val result = CampusSession.sync(appContext, current?.username, afterWebLogin = afterWebLogin)
                    if (result.partial) onShowToast("课表已同步，暂未读全考试或成绩，已保留上次记录")
                }
            } catch (e: CancellationException) {
                throw e
            } catch (_: UsstPortal.SignInRequired) {
                if (!afterWebLogin) showSchoolLogin = true
                else syncFailure = "教务会话尚未建立，请在校方页面完成认证后重试"
            } catch (e: ScheduleApi.Rejected) {
                syncFailure = e.message
            } catch (e: Exception) {
                syncFailure = CampusSession.academicFailure(e)
            } finally {
                loadingDemo = false
            }
        }
    }

    LaunchedEffect(syncFailure) {
        if (saved != null) syncFailure?.let(onShowToast)
    }
    if (showSchoolLogin && showingHome) {
        SchoolSignIn(
            onAuthenticated = { showSchoolLogin = false; fetch(afterWebLogin = true) },
            onDismiss = { showSchoolLogin = false },
        )
    }

    val currentSaved = saved
    val schedule = currentSaved?.schedule
    val syncError = syncFailure ?: (sync as? CampusSession.Status.Failed)?.reason
    val demo = currentSaved?.username?.isBlank() == true
    val selectionScope = remember(classroomProfile, demo, enabled) {
        SelectionScope.fromProfile(classroomProfile.takeIf { enabled && !demo })
    }
    val thisWeek = schedule?.weekOf(schoolNow.toLocalDate())?.takeIf { it in 1..schedule.maxWeek }
    val summary = listOfNotNull(
        thisWeek?.let { "第 $it 周" },
        when {
            demo -> "本机演示"
            syncing -> "同步中"
            syncError != null -> "同步未完成"
            schedule != null -> "已缓存"
            else -> "教务数据待同步"
        },
    ).joinToString(" · ")
    val today = now.toLocalDate()
    var picked by rememberSaveable(enabled, classroomProfile, today) { mutableStateOf<java.time.LocalDate?>(null) }
    val day = picked ?: today
    val dayWeek = schedule?.weekOf(day)?.takeIf { it in 1..schedule.maxWeek }
    val activeWeek = schedule?.let { (chosenWeek ?: dayWeek ?: it.currentDisplayWeek(schoolNow.toLocalDate())).coerceIn(1, it.maxWeek) }
    val monday = activeWeek?.let { schedule.dateOf(it, 1) }
    val classCount = remember(schedule, activeWeek) { activeWeek?.let { w -> schedule.weekView(w).items.count { !it.cancelled } } }
    fun pickDay(date: java.time.LocalDate) {
        picked = date.takeUnless { it == today }
        chosenWeek = null
    }
    var nextClasses by remember(schedule) { mutableStateOf(emptyList<Schedule.Slot>()) }
    LaunchedEffect(schedule, now) {
        if (schedule == null) return@LaunchedEffect
        nextClasses = withContext(Dispatchers.Default) {
            schedule.slotsBetween(now.toInstant(), now.plusDays(14).toInstant())
        }
    }
    val health by produceState<KeepAlive.Status?>(null, enabled, resumeCount, keepAliveSheet, showReminderSheet,
        schedule != null, showingHome) {
        value = if (enabled && schedule != null) withContext(Dispatchers.IO) { KeepAlive.status(appContext) } else null
    }
    val alerts = remember(reminderSettings.enabled, resumeCount) {
        reminderSettings.enabled && ClassReminders.hasNotificationPermission(appContext)
    }

    CampusPalette(dark, appearance) {
        val colors = LocalKbColors.current
        var profileRevision by remember { mutableStateOf(0) }
        val provisioned by androidx.compose.runtime.produceState<DormEndpoint?>(
            initialValue = if (enabled && relayIp.isNotBlank()) DormEndpoint.parse(relayHost, "9443", relayIp) else null,
            enabled, relayDigest, relayHost, relayIp, profileRevision,
        ) {
            value = when {
                !enabled -> null
                relayIp.isNotBlank() -> DormEndpoint.parse(relayHost, "9443", relayIp)
                else -> withContext(Dispatchers.IO) { DormNetworkStore.endpointFor(appContext, relayDigest) }
            }
        }
        var network by remember(enabled, classroomProfile, provisioned) {
            mutableStateOf(DormNetworkStore.read(appContext, classroomProfile.takeIf { enabled }, provisioned))
        }
        var networkSheet by remember(enabled, showingCampus, classroomProfile) { mutableStateOf(false) }
        var offerPairing by remember(showingCampus, classroomProfile) { mutableStateOf(false) }
        var openAutomatic by remember(showingCampus, classroomProfile) { mutableStateOf(false) }
        var retryAfterPairing by remember(showingCampus, classroomProfile) { mutableStateOf(false) }
        val connectivity = rememberCampusConnectivity(enabled && foreground && showingCampus && !offlineRestore && !demo)
        val canConfigure = classroomProfile != null && !offlineRestore && !demo
        val automatic = remember(provisioned, classroomProfile, canConfigure) {
            if (canConfigure) provisioned?.let { DormNetwork.Automatic(it, classroomProfile) } else null
        }
        val showOffCampus = automatic != null || relayDigest.isNotEmpty()
        val dorm = if (enabled) rememberDormPanel(
            student = currentSaved?.username, profile = classroomProfile, offline = offlineRestore,
            sync = sync, visible = showingCampus, onVerifyStudent = { fetch() }, network = network,
            foreground = foreground && !networkSheet,
            connectivity = connectivity,
            onPairingRequested = if (!showOffCampus || !canConfigure) null else ({
                if (foreground && showingCampus && !networkSheet) {
                    offerPairing = true
                    networkSheet = true
                }
            }),
            retryAfterPairing = retryAfterPairing,
            consumeRetry = { retryAfterPairing = false },
        ) else null
        val dormContent: @Composable (() -> Unit) -> Unit = { onSignIn ->
            if (dorm != null) Column {
                DormElectricityCard(dorm, onSignIn = onSignIn, networkRow = {
                    DormNetworkBar(network, showOffCampus) {
                        openAutomatic = showOffCampus && network == DormNetwork.Direct
                        offerPairing = false
                        networkSheet = true
                    }
                })
                Spacer(Modifier.height(12.dp))
                ZhuliWalletCard(
                    profile = classroomProfile, offline = offlineRestore, demo = demo, visible = showingCampus,
                    coveredByScanner = campusUnderScanner,
                    resumeCount = resumeCount, onSignIn = onSignIn, onNotice = onShowToast, foreground = foreground,
                    connectivity = connectivity,
                )
            }
        }
        if (enabled && networkSheet && showingCampus) {
            DormNetworkSheet(
                current = network,
                importDigest = relayDigest.takeIf { provisioned == null }.orEmpty(),
                onImported = { profileRevision++; openAutomatic = true },
                canConfigure = canConfigure,
                automatic = automatic,
                startPairing = offerPairing, preferAutomatic = openAutomatic,
                foreground = foreground,
                onChange = { choice ->
                    if (classroomProfile != null) {
                        DormNetworkStore.save(appContext, classroomProfile, choice)
                        network = choice
                        retryAfterPairing = choice is DormNetwork.Automatic && currentSaved != null
                        if (choice is DormNetwork.Automatic) onShowToast("个人通道已验证")
                        else onShowToast(if (choice == DormNetwork.Direct) "已切换到学校直连" else "已保存手动接入配置")
                    }
                    networkSheet = false
                },
                onDismiss = { networkSheet = false },
            )
        }
        fun addTile() {
            NextClassTile.askToAdd(context, ContextCompat.getMainExecutor(context)) { added ->
                when (added) {
                    true -> onShowToast("已添加「下一节课」快捷开关")
                    false -> Unit
                    null -> onShowToast("请在系统快捷开关中添加「下一节课」")
                }
            }
        }
        Box(Modifier.fillMaxSize()) {
            content(SchedulePages(
                ready = ready,
                cached = schedule != null,
                demo = demo,
                syncing = syncing,
                editing = courseDraft != null && showingWeek,
                noticesHeld = campusNoticesHeld(),
                hasOverlay = networkSheet || showSchoolLogin || showLogoutConfirm || showAbout || loggingOut ||
                    keepAliveSheet != null || showBackup || showAppearance || showFreeRooms || showGrades ||
                    overrideSelection != null || (courseDraft != null && showingWeek) || showExams ||
                    agendaSheet != null || shareScope != null || showCompare || importPayload != null || pasteShare ||
                    showReminderSheet || showCalendarSheet || showHolidaySheet || scheduleChanges != null ||
                    detailSelection != null || showSelection,
                date = now.toLocalDate().withWeekday(),
                timeMillis = currentTime.toInstant().toEpochMilli(),
                summary = summary,
                studentName = academicName?.takeIf {
                    enabled && !demo && !offlineRestore && it.profile == classroomProfile && it.student == currentSaved?.username
                }?.name,
                error = syncError,
                dayTitle = when (day) {
                    today -> "今天"
                    today.plusDays(1) -> "明天"
                    today.minusDays(1) -> "昨天"
                    else -> Schedule.DAY_NAMES[day.dayOfWeek.value]
                },
                dayDescription = listOfNotNull(day.withWeekday(), dayWeek?.let { "第 $it 周" }).joinToString(" · "),
                weekTitle = activeWeek?.let { "第 $it 周" } ?: "周课表",
                weekDescription = listOfNotNull(monday?.let { "${it.md()} 至 ${it.plusDays(6).md()}" },
                    classCount?.let { "$it 节课" }).joinToString(" · ").ifEmpty { summary },
                resetDate = { pickDay(today) },
                nextClasses = nextClasses,
                today = { bottom ->
                    if (currentSaved != null) {
                        TodayScreen(
                            bottom = bottom,
                            saved = currentSaved,
                            now = now,
                            onOpenSlot = { slot -> detailSelection = CourseSelection(slot) },
                            onRefresh = { fetch() },
                            classroomSummary = classroomSummary,
                            selectedDate = day,
                            onPickDay = ::pickDay,
                            deadlines = deadlines,
                            attendance = { attendance(it, currentTime.toInstant()) },
                            onFreeRooms = { showFreeRooms = true },
                            agenda = agenda,
                            onOpenExams = { showExams = true },
                            onOpenAgenda = { item -> agendaSheet = item to null },
                            onToggleDone = { item ->
                                runCatching { Agenda.setDone(appContext, item.id, !item.done) }
                                agendaChanged()
                            },
                        )
                    } else {
                        Column(Modifier.scrollBehindControls(bottom).fillMaxSize().verticalScroll(rememberScrollState())
                            .padding(16.dp).padding(bottom = bottom)) {
                            classroomSummary(null)
                            ScheduleStatus(syncing, syncError) { fetch() }
                        }
                    }
                },
                week = { bottom ->
                    if (schedule != null && activeWeek != null) {
                        val weeks = androidx.compose.foundation.pager.rememberPagerState(initialPage = activeWeek - 1) { schedule.maxWeek }
                        fun flip(week: Int) {
                            chosenWeek = week
                            picked = schedule.dateOf(week, day.dayOfWeek.value)?.takeUnless { it == today }
                        }
                        LaunchedEffect(activeWeek) {
                            if (weeks.currentPage != activeWeek - 1) weeks.animateScrollToPage(activeWeek - 1)
                        }
                        val selectWeek by androidx.compose.runtime.rememberUpdatedState(::flip)
                        LaunchedEffect(weeks) {
                            androidx.compose.runtime.snapshotFlow { if (weeks.isScrollInProgress) null else weeks.currentPage }
                                .drop(1).collect { page -> if (page != null) selectWeek(page + 1) }
                        }
                        androidx.compose.foundation.pager.HorizontalPager(weeks, Modifier.fillMaxSize(),
                            userScrollEnabled = courseDraft == null) { page ->
                            Box(Modifier.fillMaxSize().then(if (weeks.settledPage == page) Modifier else Modifier.clearAndSetSemantics {})) {
                                WeekScreen(
                                    bottom = bottom,
                                    schedule = schedule,
                                    week = page + 1,
                                    now = schoolNow,
                                    onChangeWeek = ::flip,
                                    onPickDay = { pickDay(it); onNavigateDay() },
                                    dueDates = deadlines.groupingBy { it.due.atZone(now.zone).toLocalDate() }.eachCount(),
                                    onOpenCourse = { c, w -> detailSelection = CourseSelection(c, w) },
                                    agenda = agenda,
                                    draft = courseDraft,
                                    onAddAt = { slot ->
                                        val d = courseDraft
                                        courseDraft = d?.withActive(slot)
                                            ?: CourseDraft(slots = listOf(slot), weeks = CourseEditor.defaultWeeks(schedule, schoolNow))
                                    },
                                    onQuickAdd = {
                                        val weeks = CourseEditor.defaultWeeks(schedule, schoolNow)
                                        courseDraft = CourseDraft(slots = listOf(CourseEditor.nextFreeSlot(schedule, schoolNow, weeks)), weeks = weeks)
                                    },
                                    // 面板展开成整页时盖住了整个课表，不用再滚
                                    obscuredFromY = panelTopPx.takeIf { courseDraft?.expanded == false },
                                    freshGroup = freshGroup,
                                )
                            }
                        }
                    } else Column(Modifier.scrollBehindControls(bottom).fillMaxSize().verticalScroll(rememberScrollState())
                        .padding(bottom = bottom)) {
                        ScheduleStatus(syncing, syncError) { fetch() }
                    }
                },
                tools = { bottom, onSignIn ->
                    val selectionEntry: @Composable () -> Unit = {
                        SelectionEntry(selectionScope, now.toInstant(), showSelection) { showSelection = true }
                    }
                    if (schedule != null) {
                        val toolsState by produceState(ToolsState(null, 0), showGrades, showCompare, importPayload, saved) {
                            value = withContext(Dispatchers.IO) {
                                ToolsState(
                                    gpa = GradesStore.load(appContext)?.items?.takeIf { it.isNotEmpty() }?.let { GradesMath.summarize(it) },
                                    friendCount = Friends.load(appContext).size,
                                )
                            }
                        }
                        ToolsScreen(
                            bottom = bottom,
                            dormCard = { dormContent(onSignIn) },
                            schedule = schedule,
                            now = now,
                            agenda = agenda,
                            state = toolsState,
                            onOpenExams = { showExams = true },
                            onOpenGrades = { showGrades = true },
                            onOpenAgenda = { agendaSheet = null to null },
                            onOpenFreeRooms = { showFreeRooms = true },
                            onOpenCompare = { showCompare = true },
                            onOpenShare = { shareScope = 0 },
                            onOpenHolidays = { showHolidaySheet = true },
                            selection = selectionEntry,
                        )
                    } else Column(Modifier.scrollBehindControls(bottom).fillMaxSize().verticalScroll(rememberScrollState())
                        .padding(16.dp).padding(bottom = bottom)) {
                        dormContent(onSignIn)
                        Spacer(Modifier.height(10.dp))
                        selectionEntry()
                        ScheduleStatus(syncing, syncError) { fetch() }
                    }
                },
                profile = ScheduleProfile(
                    dormStatus = when {
                        demo -> "演示数据"
                        dorm == null -> "未知"
                        offlineRestore || classroomProfile == null -> "未连接"
                        dorm.busy -> "核验中"
                        dorm.warning -> if (dorm.action == "学校认证") "需重新验证" else "查询异常"
                        dorm.snapshot == null -> "尚未读取"
                        dorm.cached -> "上次读数"
                        else -> "已读取"
                    },
                    studentId = currentSaved?.username?.takeIf { student ->
                        enabled && !demo && !offlineRestore && academicName?.let {
                            it.profile == classroomProfile && it.student == student
                        } == true
                    },
                    lastSync = currentSaved?.savedAt,
                    missing = if (schedule == null) 0 else health?.let { 4 - it.score } ?: 0,
                    leadMinutes = reminderSettings.leadMinutes.takeIf { alerts },
                    restricted = health?.essentialsOk == false,
                    reminderPage = {
                        ReminderSettingsSheet(
                            settings = reminderSettings,
                            onUpdateSettings = {
                                reminderSettings = it
                                ClassReminders.saveSettings(appContext, it)
                            },
                            onShowToast = onShowToast, onDismiss = {}, embedded = true,
                        )
                    },
                    backgroundPage = {
                        KeepAliveSheet(resumeCount, false, onShowToast, {}, embedded = true) {
                            WidgetPreview(schedule, now, ::addTile)
                        }
                    },
                    aboutPage = { SchoolAboutContent() },
                    onAppearance = { showAppearance = true },
                    onCalendar = { showCalendarSheet = true },
                ),
                refresh = { fetch() },
                restore = { showBackup = true },
                importLink = { pasteShare = true },
                about = { showAbout = true },
                loadDemo = if (enabled && ready && BuildConfig.DEBUG && currentSaved == null && !syncing && !loggingOut) {
                    { fetch(demo = true) }
                } else null,
                confirmLogout = { showLogoutConfirm = true },
                openSelection = { showSelection = true },
                dismissForNavigation = {
                    showSelection = false
                    networkSheet = false
                    // 组件直达根页，保留正在编辑的加课草稿，回课表可继续。
                    keepAliveSheet = null
                    showBackup = false
                    showAbout = false
                    showLogoutConfirm = false
                    showAppearance = false
                    showFreeRooms = false
                    showGrades = false
                    showSchoolLogin = false
                    overrideSelection = null
                    importPayload = null
                    pasteShare = false
                    shareScope = null
                    showCompare = false
                    agendaSheet = null
                    showExams = false
                    scheduleChanges = null
                    showHolidaySheet = false
                    showCalendarSheet = false
                    showReminderSheet = false
                    detailSelection = null
                },
            ))
            if (loggingOut) {
                Box(Modifier.fillMaxSize().background(colors.bg), contentAlignment = Alignment.Center) {
                    CircularProgressIndicator()
                }
            }
            if (showingHome && currentSaved != null && schedule != null) {
                // 保存草稿：写入本机课表，颜色和备注跟着课程名走；底部给一个“撤销”
                fun saveCourseDraft() {
                    val d = courseDraft ?: return
                    if (d.name.isBlank()) {
                        courseDraft = d.copy(shake = d.shake + 1)
                        return
                    }
                    if (d.weeks.isEmpty()) {
                        courseDraft = d.copy(expanded = true)
                        onShowToast("至少选一个周次")
                        return
                    }
                    val snapshot = runCatching { ScheduleStore.customSnapshot(appContext) }.getOrNull()
                    val result = runCatching { ScheduleStore.saveCustomGroup(appContext, d.groupId, d.toCourses()) }.getOrNull()
                    if (result == null) {
                        onShowToast("没能保存，请重试。")
                        return
                    }
                    var updated = result.first
                    val name = d.name.trim()
                    d.colorIndex?.let { onUpdateAppearance(AppearanceStore.setCourseColor(appContext, name, it)) }
                    val oldNote = updated.schedule.courseNotes[name] ?: Schedule.CourseNote()
                    if (d.note.trim() != oldNote.memo) {
                        val note = oldNote.copy(memo = d.note.trim())
                        runCatching { ScheduleStore.saveNote(appContext, name, note.takeIf { !it.isEmpty }) }.getOrNull()?.let { updated = it }
                    }
                    saved = updated
                    courseDraft = null
                    freshGroup = result.second
                    scope.launch {
                        afterDataChanged(appContext)
                        delay(1600)
                        freshGroup = null
                    }
                    val thisWeek = updated.schedule.weekOf(schoolNow.toLocalDate())
                    val suffix = when {
                        thisWeek == null || thisWeek in d.weeks -> ""
                        else -> d.weeks.filter { it > thisWeek }.minOrNull()?.let { "，第 $it 周开始" } ?: "，选的周次都已经过去了"
                    }
                    undoAction = UndoAction(
                        message = (if (d.groupId == null) "已添加「$name」" else "已保存「$name」") + suffix,
                        undo = snapshot?.let { snap ->
                            {
                                runCatching { ScheduleStore.restoreCustom(appContext, snap) }.getOrNull()?.let { saved = it }
                                scope.launch { afterDataChanged(appContext) }
                            }
                        },
                    )
                }

                fun deleteCourseGroup(d: CourseDraft) {
                    val group = d.groupId ?: return
                    val snapshot = runCatching { ScheduleStore.customSnapshot(appContext) }.getOrNull()
                    val updated = runCatching { ScheduleStore.deleteCustomGroup(appContext, group) }.getOrNull()
                    if (updated == null) {
                        onShowToast("没能删除，请重试。")
                        return
                    }
                    saved = updated
                    courseDraft = null
                    scope.launch { afterDataChanged(appContext) }
                    undoAction = UndoAction(
                        message = "已删除「${d.name.trim()}」",
                        undo = snapshot?.let { snap ->
                            {
                                runCatching { ScheduleStore.restoreCustom(appContext, snap) }.getOrNull()?.let { saved = it }
                                scope.launch { afterDataChanged(appContext) }
                            }
                        },
                    )
                }

                // 加课面板：贴底，不是模态弹层，打开时仍能点周课表的空白格子改时间
                val lastDraft = remember { mutableStateOf<CourseDraft?>(null) }
                SideEffect { if (courseDraft != null) lastDraft.value = courseDraft }
                LaunchedEffect(courseDraft == null) { if (courseDraft == null) panelTopPx = null }
                val roomSuggestions = remember(schedule) {
                    schedule.courses.map { it.room.trim() }.filter { hasValidRoom(it) }
                        .groupingBy { it }.eachCount().entries.sortedByDescending { it.value }.take(4).map { it.key }
                }
                AnimatedVisibility(
                    visible = courseDraft != null && showingWeek,
                    enter = slideInVertically(spring(dampingRatio = 0.86f, stiffness = 300f)) { it } + fadeIn(tween(120)),
                    exit = slideOutVertically(tween(220)) { it } + fadeOut(tween(180)),
                    modifier = Modifier.align(Alignment.BottomCenter),
                ) {
                    val d = courseDraft ?: lastDraft.value
                    if (d != null) {
                        val tintCount = colors.courseTints.size.coerceAtLeast(1)
                        val autoColor = appearance.courseColors[d.name.trim()]
                        ?: (abs(d.name.trim().hashCode().toLong()) % tintCount).toInt()
                        AddCoursePanel(
                            draft = d,
                            schedule = schedule,
                            roomSuggestions = roomSuggestions,
                            autoColorIndex = autoColor,
                            update = { f -> courseDraft = courseDraft?.let(f) },
                            onSave = { saveCourseDraft() },
                            onDelete = if (d.groupId != null) { { deleteCourseGroup(d) } } else null,
                            onDismiss = { courseDraft = null },
                            modifier = Modifier.onGloballyPositioned { panelTopPx = it.boundsInWindow().top },
                        )
                    }
                }

                UndoSnackbar(
                    action = undoAction,
                    onDone = { undoAction = null },
                    modifier = Modifier
                        .align(Alignment.BottomCenter)
                        .navigationBarsPadding()
                        .padding(bottom = 84.dp),
                )

                // 课程详情底部弹层
                detailSelection?.let { selection ->
                    val course = selection.originalCourse
                    val week = selection.week
                    val openCourse = classroomCourse(course)
                    // 宿主持有保存任务，关闭详情不丢失已经确认的编辑。连续保存按点击顺序落盘。
                    fun saveDetail(
                        error: String,
                        refreshReminders: Boolean,
                        write: () -> ScheduleStore.Saved,
                        onSaved: () -> Unit,
                    ) {
                        scope.launch {
                            detailWrites.withLock {
                                val before = saved ?: return@withLock
                                if (loggingOut || before.username != currentSaved.username ||
                                    before.savedAt != currentSaved.savedAt) return@withLock
                                // 一旦写入开始，即使页面销毁也要完成对应的提醒和日历刷新。
                                // 编辑器回调只交给仍在显示同一份课表的宿主。
                                withContext(NonCancellable) {
                                    val updated = withContext(Dispatchers.IO) { runCatching(write).getOrNull() }
                                    if (scope.isActive && saved === before && !loggingOut) {
                                        if (updated == null) onShowToast(error)
                                        else {
                                            saved = updated
                                            onSaved()
                                        }
                                    }
                                    if (updated != null && refreshReminders && !loggingOut) afterDataChanged(appContext)
                                }
                            }
                        }
                    }
                    CourseDetailSheet(
                        schedule = schedule,
                        selection = selection,
                        now = schoolNow,
                        reminderSettings = reminderSettings,
                        onOpenReminders = {
                            if (onNavigateReminder != null) onNavigateReminder()
                            else {
                                detailSelection = null
                                showReminderSheet = true
                            }
                        },
                        onSaveMark = { mark, done ->
                            saveDetail("没能保存标记，请重试。", refreshReminders = true, write = {
                                ScheduleStore.mark(appContext, course, week, mark, currentSaved)
                            }, onSaved = done)
                        },
                        onOpenClassroomCourse = openCourse?.let { open ->
                            {
                                detailSelection = null
                                open()
                            }
                        },
                        onAddTask = {
                            detailSelection = null
                            agendaSheet = null to course.name
                        },
                        onOpenTempOverride = {
                            detailSelection = null
                            overrideSelection = course to week
                        },
                        onEditCustomCourse = if (course.isCustom) {
                            {
                                detailSelection = null
                                onNavigateWeek()
                                courseDraft = CourseEditor.draftFor(schedule, course)
                            }
                        } else {
                            null
                        },
                        onSaveNote = { note, done ->
                            saveDetail("没能保存课程档案，请重试。", refreshReminders = false, write = {
                                ScheduleStore.saveNote(appContext, course.name, note, currentSaved)
                            }) {
                                done()
                                onShowToast(if (note == null) "已清空课程档案" else "已保存课程档案")
                            }
                        },
                        onPickColor = { idx ->
                            onUpdateAppearance(AppearanceStore.setCourseColor(appContext, course.name, idx))
                        },
                        onDismiss = { detailSelection = null },
                    )
                }

                overrideSelection?.let { (course, week) ->
                    SessionOverrideSheet(
                        course = course,
                        week = week,
                        current = schedule.overrideFor(course, week),
                        onSave = { ov ->
                            val updated = runCatching { ScheduleStore.saveOverride(appContext, course, week, ov) }.getOrNull()
                            if (updated != null) {
                                saved = updated
                                overrideSelection = null
                                scope.launch { afterDataChanged(appContext) }
                                onShowToast(if (ov == null) "已恢复教务原安排" else "已保存第 $week 周临时调课")
                            }
                        },
                        onDismiss = { overrideSelection = null },
                    )
                }

                if (showGrades) {
                    GradesSheet(
                        initialUsername = currentSaved.username,
                        onShowToast = onShowToast,
                        onDismiss = { showGrades = false },
                    )
                }

                if (showFreeRooms) {
                    FreeRoomsSheet(
                        schedule = schedule,
                        today = schoolNow.toLocalDate(),
                        initialUsername = currentSaved.username,
                        onShowToast = onShowToast,
                        onDismiss = { showFreeRooms = false },
                    )
                }

                if (showAppearance) {
                    AppearanceSheet(
                        settings = appearance,
                        onChange = onUpdateAppearance,
                        onDismiss = { showAppearance = false },
                    )
                }

                if (showExams) {
                    ExamsSheet(
                        schedule = schedule,
                        now = now,
                        checkedAt = currentSaved.savedAt,
                        onRefresh = {
                            showExams = false
                            fetch()
                        },
                        onDismiss = { showExams = false },
                    )
                }

                agendaSheet?.let { (item, course) ->
                    AgendaSheet(
                        schedule = schedule,
                        now = now.toLocalDateTime(),
                        editing = item,
                        prefillCourse = course,
                        onChanged = { agendaChanged() },
                        onShowToast = onShowToast,
                        onDismiss = { agendaSheet = null },
                    )
                }

                shareScope?.let { s ->
                    ShareSheet(
                        schedule = schedule,
                        agenda = agenda,
                        now = now,
                        initialScope = s,
                        onShowToast = onShowToast,
                        onDismiss = { shareScope = null },
                    )
                }

                if (showCompare) {
                    CompareSheet(
                        schedule = schedule,
                        now = schoolNow,
                        onPasteShare = { pasteShare = true },
                        onShareMine = {
                            showCompare = false
                            shareScope = 2
                        },
                        onShowToast = onShowToast,
                        onDismiss = { showCompare = false },
                    )
                }

                // 上课通知提醒设置底部弹层
                if (showReminderSheet) {
                    ReminderSettingsSheet(
                        settings = reminderSettings,
                        onUpdateSettings = { updated ->
                            reminderSettings = updated
                            ClassReminders.saveSettings(appContext, updated)
                        },
                        onShowToast = onShowToast,
                        onDismiss = { showReminderSheet = false },
                    )
                }

                if (showHolidaySheet && schedule.isUsst) {
                    HolidaySheet(
                        schedule = schedule,
                        today = schoolNow.toLocalDate(),
                        onChanged = {
                            saved = ScheduleStore.read(appContext)
                            scope.launch { afterDataChanged(appContext) }
                        },
                        onShowToast = onShowToast,
                        onDismiss = { showHolidaySheet = false },
                    )
                }

                if (showCalendarSheet) {
                    CalendarExportSheet(onShowToast = onShowToast, onDismiss = { showCalendarSheet = false })
                }

                keepAliveSheet?.let { fromHint ->
                    KeepAliveSheet(
                        resumeCount = resumeCount,
                        fromHint = fromHint,
                        onShowToast = onShowToast,
                        onDismiss = { keepAliveSheet = null },
                    )
                }

                scheduleChanges?.let { changes ->
                    ScheduleChangesSheet(changes = changes, onDismiss = { scheduleChanges = null })
                }
            }

            if (enabled && showingHome && showSelection && !loggingOut) {
                key(selectionScope, demo) {
                    SelectionDialog(
                        scope = selectionScope, demo = demo, offline = offlineRestore,
                        allowWatchDemo = classroomProfile == null,
                        foreground = foreground, resumeCount = resumeCount,
                        onDismiss = { showSelection = false },
                    )
                }
            }

            if (pasteShare && showingHome) {
                PasteShareDialog(
                    onPreview = {
                        pasteShare = false
                        showCompare = false
                        importPayload = it
                    },
                    onDismiss = { pasteShare = false },
                )
            }

            // 别人分享过来的课表链接（没登录也能看）
            importPayload?.takeIf { enabled && allowSharePreview }?.let { payload ->
                ImportShareSheet(
                    payload = payload,
                    onImported = {
                        importPayload = null
                        if (saved != null) showCompare = true else onShowToast("登录后就能在「和同学对比空闲」里对比")
                    },
                    onShowToast = onShowToast,
                    onDismiss = { importPayload = null },
                )
            }

            // 首次使用也能从旧上理版迁移，无需先联网登录。
            if (showBackup && showingHome) {
                BackupSheet(
                    onRestored = {
                        saved = ScheduleStore.read(appContext)
                        val restoredMode = AppearanceStore.load(appContext).themeMode
                        onTheme(if (restoredMode == ThemeMode.SYSTEM) "auto" else restoredMode.name.lowercase())
                        syncFailure = null
                        chosenWeek = null
                        undoAction = null
                        agenda = Agenda.load(appContext)
                        reminderSettings = ClassReminders.readSettings(appContext)
                        appearance = AppearanceStore.load(appContext)
                        scope.launch { afterDataChanged(appContext) }
                    },
                    onShowToast = onShowToast,
                    onDismiss = { showBackup = false },
                )
            }
            if (showAbout && showingHome) ScheduleAboutSheet(appVersion) { showAbout = false }

            // 弹簧玻璃退出确认弹窗
            if (showLogoutConfirm && showingHome) {
                SpringConfirmDialog(
                    title = if (demo) "退出演示？" else "退出学校账号？",
                    body = if (demo) "将清除本机演示数据，返回统一登录页。"
                        else "将退出学校账号，清除本机课表、选课清单与预排、成绩、电费读数与接入配置、住理本机记录、待办、同学课表及同步到系统日历的课程，并停止提醒。系统证书和官方钱包不受影响。选课清单不含在课表备份内。",
                    confirmText = if (demo) "退出演示" else "确认退出",
                    isDestructive = true,
                    onConfirm = {
                        showLogoutConfirm = false
                        loggingOut = true
                        agenda = emptyList()
                        MustAlarm.dismiss(appContext)
                        scope.launch {
                            val unlinked = withContext(NonCancellable + Dispatchers.IO) { ScheduleAccount.logout(appContext) }
                            onUpdateAppearance(AppearanceStore.load(appContext))
                            reminderSettings = ClassReminders.readSettings(appContext)
                            if (!unlinked) onShowToast("无法清理系统日历，请在日历中移除旧的上理助手课表")
                            loggingOut = false
                        }
                        saved = null
                        detailSelection = null
                        courseDraft = null
                        undoAction = null
                        syncFailure = null
                        scheduleChanges = null
                        showReminderSheet = false
                        chosenWeek = null
                        onLogout()
                    },
                    onDismiss = { showLogoutConfirm = false },
                )
            }
        }
    }
}

/** 底部“已添加 · 撤销”提示 */
private data class UndoAction(
    val message: String,
    val undo: (() -> Unit)?,
    val id: Long = System.nanoTime(),
)

@Composable
private fun UndoSnackbar(action: UndoAction?, onDone: () -> Unit, modifier: Modifier = Modifier) {
    val colors = LocalKbColors.current
    val last = remember { mutableStateOf<UndoAction?>(null) }
    SideEffect { if (action != null) last.value = action }
    LaunchedEffect(action?.id) {
        if (action != null) {
            delay(4500)
            onDone()
        }
    }
    AnimatedVisibility(
        visible = action != null,
        enter = slideInVertically(spring(dampingRatio = 0.72f, stiffness = 520f)) { it / 2 } + fadeIn(tween(160)),
        exit = slideOutVertically(tween(200)) { it / 2 } + fadeOut(tween(160)),
        modifier = modifier,
    ) {
        val a = action ?: last.value ?: return@AnimatedVisibility
        Row(
            modifier = Modifier
                .padding(horizontal = 18.dp)
                .fillMaxWidth()
                .shadow(16.dp, RoundedCornerShape(16.dp))
                .clip(RoundedCornerShape(16.dp))
                .background(colors.text)
                .padding(start = 16.dp, end = 6.dp, top = 6.dp, bottom = 6.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Text(a.message, fontSize = 13.5.sp, color = colors.surface, maxLines = 2, modifier = Modifier.weight(1f).padding(vertical = 8.dp))
            val undo = a.undo
            if (undo != null) {
                Box(
                    modifier = Modifier
                        .clip(RoundedCornerShape(12.dp))
                        .bouncyClick(pressedScale = 0.92f) {
                            undo()
                            onDone()
                        }
                        .padding(horizontal = 14.dp, vertical = 10.dp),
                ) {
                    Text("撤销", fontSize = 14.sp, fontWeight = FontWeight.Bold, color = if (colors.dark) Color(0xFF2556D8) else Color(0xFF8EB3FF))
                }
            }
        }
    }
}
