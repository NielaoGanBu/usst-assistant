package top.nyqking.tronclasslite.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import top.nyqking.kb.CampusSession
import top.nyqking.kb.ui.SchedulePages
import top.nyqking.kb.ui.schoolAutofillAvailable
import top.nyqking.kb.ui.segmentShadow
import top.nyqking.tronclasslite.BuildConfig
import top.nyqking.tronclasslite.R
import top.nyqking.tronclasslite.data.SchoolSession
import top.nyqking.tronclasslite.data.Store
import top.nyqking.tronclasslite.data.accountKey

@Composable
private fun AppVersion(app: AppState, updateSource: () -> Unit) {
    val p = LocalLiteColors.current
    Surface(
        shape = RoundedCornerShape(18.dp),
        color = p.card,
    ) {
        Column(
            modifier = Modifier.fillMaxWidth().padding(16.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Column(modifier = Modifier.weight(1f)) {
                    Text(
                        text = "${stringResource(R.string.app_name)} v${BuildConfig.VERSION_NAME} (${BuildConfig.VERSION_CODE})",
                        style = MaterialTheme.typography.titleSmall,
                        color = p.ink,
                    )
                    Spacer(Modifier.height(2.dp))
                    Text(
                        text = app.lastUpdateStatus ?: "点击检查最新版",
                        style = MaterialTheme.typography.bodySmall,
                        color = if (app.availableUpdate != null) p.accent else p.ink3,
                    )
                }
                if (app.availableUpdate != null) {
                    GlassBadge("有新版", p.accent, p.accentSoft)
                }
            }
            HorizontalDivider(color = p.line)
            Row(
                Modifier.fillMaxWidth().heightIn(min = 52.dp)
                    .toggleable(app.receivePreviews, role = Role.Switch, onValueChange = app::changePreviewPreference),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Column(Modifier.weight(1f).padding(end = 12.dp), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                    Text("接收测试版", color = p.ink, fontSize = 16.sp, lineHeight = 22.sp, fontWeight = FontWeight.Medium)
                    val sourceHint = if (app.updateUrl == Store.DEFAULT_UPDATE_URL) "" else "仅检查当前自定义源。"
                    Text("${sourceHint}测试版可能不稳定。关闭后不降级，等待更高版本的正式版。",
                        color = p.ink2, fontSize = 13.sp, lineHeight = 18.sp)
                }
                Switch(app.receivePreviews, onCheckedChange = null,
                    colors = top.nyqking.kb.ui.campusSwitchColors(p.dark, p.primary))
            }
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                Box(
                    modifier = Modifier
                        .weight(1.3f).heightIn(min = 48.dp)
                        .clip(RoundedCornerShape(10.dp))
                        .background(p.primary)
                        .springClickable(enabled = !app.checkingUpdate) {
                            if (app.availableUpdate != null) {
                                app.showUpdateSheet = true
                            } else {
                                app.checkUpdate(silent = false)
                            }
                        }
                        .padding(vertical = 9.dp),
                    contentAlignment = Alignment.Center,
                ) {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        if (app.checkingUpdate) {
                            CircularProgressIndicator(
                                modifier = Modifier.size(13.dp),
                                strokeWidth = 1.7.dp,
                                color = p.onPrimary,
                            )
                            Spacer(Modifier.width(6.dp))
                        }
                        Text(
                            text = when {
                                app.checkingUpdate -> "检查中…"
                                app.availableUpdate != null -> "升级 v${app.availableUpdate!!.versionName}"
                                else -> "检查最新版"
                            },
                            color = p.onPrimary,
                            fontSize = 12.5.sp,
                            fontWeight = FontWeight.SemiBold,
                        )
                    }
                }
                Surface(
                    shape = RoundedCornerShape(10.dp),
                    color = p.cardAlt,
                    modifier = Modifier
                        .weight(1f).heightIn(min = 48.dp)
                        .springClickable { updateSource() },
                ) {
                    Box(
                        modifier = Modifier.padding(vertical = 9.dp),
                        contentAlignment = Alignment.Center,
                    ) {
                        Text(
                            text = "更新源设置",
                            color = p.ink2,
                            fontSize = 12.5.sp,
                            fontWeight = FontWeight.Medium,
                        )
                    }
                }
            }
        }
    }

}

internal fun AppState.profileName(campus: SchedulePages): String = when {
    campus.demo -> "演示数据"
    user == null -> "离线模式"
    else -> SchoolSession.salutation(user, store.userId, campus.studentName)
}

@Composable
internal fun IdentityFace(name: String, large: Boolean = false) {
    val p = LocalLiteColors.current
    val size = if (large) 68.dp else 36.dp
    val initial = name.takeIf { it !in setOf("同学", "离线模式", "演示数据") }?.firstOrNull()
    Box(Modifier.size(size).background(p.primarySoft, CircleShape)
        .border(1.5.dp, p.primary.copy(alpha = .24f), CircleShape), contentAlignment = Alignment.Center) {
        if (initial != null) Text(initial.toString(), color = p.primary,
            fontSize = if (large) 28.sp else 16.sp, fontWeight = FontWeight.Bold, maxLines = 1)
        else androidx.compose.foundation.Canvas(Modifier.size(size * .58f)) {
            val w = this.size.width
            val stroke = androidx.compose.ui.graphics.drawscope.Stroke(w * .083f)
            drawCircle(p.primary, w * .18f, androidx.compose.ui.geometry.Offset(w * .5f, w * .3f), style = stroke)
            drawArc(p.primary, 180f, 180f, false, androidx.compose.ui.geometry.Offset(.15f * w, .6f * w),
                androidx.compose.ui.geometry.Size(.7f * w, .58f * w), style = stroke)
        }
    }
}

@Composable
private fun Group(title: String, content: @Composable ColumnScope.() -> Unit) {
    val p = LocalLiteColors.current
    if (title.isNotEmpty()) Text(title, Modifier.padding(start = 4.dp, top = 16.dp),
        color = p.ink2, fontSize = 15.sp, fontWeight = FontWeight.SemiBold)
    Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(18.dp)).background(p.card), content = content)
}

@Composable
private fun Option(icon: LiteIcon, title: String, value: String = "", hint: String = "",
    arrow: Boolean = true, action: (() -> Unit)? = null) {
    val p = LocalLiteColors.current
    Row(Modifier.fillMaxWidth().then(if (action == null) Modifier else Modifier.springClickable(onClick = action))
        .heightIn(min = 58.dp).padding(horizontal = 16.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        LiteIconView(icon, p.accent, size = 21.dp)
        Column(Modifier.weight(1.5f)) {
            Text(title, color = p.ink, fontSize = 16.sp, lineHeight = 22.sp, fontWeight = FontWeight.Medium)
            if (hint.isNotEmpty()) Text(hint, color = p.ink2, fontSize = 13.sp, lineHeight = 18.sp)
        }
        if (value.isNotEmpty()) Text(value, Modifier.weight(1f), textAlign = androidx.compose.ui.text.style.TextAlign.End, color = if (arrow) p.ink2 else p.accent,
            fontSize = 14.sp, fontWeight = FontWeight.Medium)
        if (arrow && action != null) LiteIconView(LiteIcon.ChevronRight, p.ink3, size = 14.dp)
    }
}

@Composable
private fun DividerLine() = HorizontalDivider(Modifier.padding(start = 50.dp), color = LocalLiteColors.current.line)

@Composable
internal fun SchoolAutofillOption(profile: String?, resumeCount: Int) {
    val context = LocalContext.current
    val p = LocalLiteColors.current
    var enabled by remember(profile, resumeCount) { mutableStateOf(CampusSession.schoolAutofillEnabled(context, profile)) }
    var verified by remember(profile, resumeCount) { mutableStateOf(CampusSession.canManageSchoolAutofill(context, profile)) }
    DisposableEffect(context, profile, resumeCount) {
        val stop = CampusSession.observeSchoolAutofill(context) {
            verified = CampusSession.canManageSchoolAutofill(context, profile)
            enabled = CampusSession.schoolAutofillEnabled(context, profile)
        }
        onDispose(stop)
    }
    val available = remember(resumeCount) { schoolAutofillAvailable(context) }
    val status = when {
        !verified -> "登录并核验本校账号后可开启。"
        !available -> "系统自动填充未启用或不受支持，当前不会填充。"
        else -> "是否提示取决于系统、密码管理器和校方网页。"
    }
    Group("校方认证") {
        Row(Modifier.fillMaxWidth().heightIn(min = 58.dp)
            .toggleable(enabled, enabled = verified, role = Role.Switch) { requested ->
                enabled = CampusSession.setSchoolAutofill(context, profile, requested)
            }.padding(horizontal = 16.dp, vertical = 12.dp), verticalAlignment = Alignment.CenterVertically) {
            Column(Modifier.weight(1f).padding(end = 12.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Text("允许系统密码管理器填充", color = p.ink, fontSize = 16.sp, lineHeight = 22.sp, fontWeight = FontWeight.Medium)
                Text("仅限校方统一认证页。学校账号和密码由系统管理，应用不读取或保存密码。$status",
                    color = p.ink2, fontSize = 13.sp, lineHeight = 18.sp)
            }
            Switch(enabled, onCheckedChange = null, enabled = verified,
                colors = top.nyqking.kb.ui.campusSwitchColors(p.dark, p.primary))
        }
    }
}

@Composable
internal fun ProfileScreen(page: Route.Profile, app: AppState, campus: SchedulePages,
    usst: Boolean, offline: Boolean, signIn: () -> Unit, updateSource: () -> Unit) {
    val p = LocalLiteColors.current
    val profile = campus.profile
    val home = DockPage.pages(usst).firstOrNull { app.tab in it }?.label ?: app.tab.label
    val parent = if (page == Route.Profile.Main || Route.Profile.Main !in app.backStack) home else "个人中心"
    val name = app.profileName(campus)
    val session = when {
        campus.demo -> "演示数据"
        offline && app.restoreFailed -> "需验证"
        offline -> "离线"
        app.sessionExpired -> "需验证"
        app.unverified -> "缓存待验证"
        else -> "已登录"
    }
    val title = when (page) {
        Route.Profile.Main -> "个人中心"
        Route.Profile.Account -> "学校账号"
        Route.Profile.Reminder -> "课前提醒"
        Route.Profile.Background -> "后台运行与小组件"
        Route.Profile.About -> "关于上理助手"
    }
    Box(Modifier.fillMaxSize().background(p.canvas), contentAlignment = Alignment.TopCenter) {
        Column(Modifier.widthIn(max = 560.dp).fillMaxSize()) {
            DetailTopBar(parent, onBack = { app.pop() })
            if (page != Route.Profile.Main) Text(title, Modifier.padding(horizontal = 20.dp, vertical = 10.dp),
                color = p.ink, fontSize = 26.sp, lineHeight = 34.sp, fontWeight = FontWeight.Bold)
            when (page) {
                Route.Profile.Reminder -> profile.reminderPage()
                Route.Profile.Background -> profile.backgroundPage()
                else -> Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).navigationBarsPadding()
                    .padding(horizontal = 16.dp).padding(bottom = 32.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    when (page) {
                        Route.Profile.Account -> {
                            Text(if (usst) "签到、作业和教务同步共用学校账号" else app.site, Modifier.padding(start = 4.dp),
                                color = p.ink2, fontSize = 14.sp)
                            Group("") {
                                Option(LiteIcon.Book, "畅课", session, "签到、作业与课件")
                                if (usst) {
                                    DividerLine()
                                    Option(LiteIcon.Calendar, "教务系统", when {
                                        campus.syncing -> "同步中"
                                        campus.error != null -> "同步未完成"
                                        campus.cached -> "已缓存"
                                        else -> "未同步"
                                    }, "课表、考试与成绩")
                                    DividerLine()
                                    Option(LiteIcon.Bolt, "宿舍用电", profile.dormStatus, "照明与空调余量") {
                                        app.closeProfile()
                                        app.tab = LiteTab.Tools
                                    }
                                }
                            }
                            if (usst && !campus.demo) {
                                val key = remember(app.site, app.user?.id, app.offlineProfile) {
                                    app.user?.id?.takeIf { it > 0 }?.let { accountKey(app.site, it) } ?: app.offlineProfile
                                }
                                SchoolAutofillOption(key, app.resumeCount)
                            }
                            if (usst) Group("独立账号") {
                                Option(LiteIcon.Water, "住理生活", hint = "洗浴与钱包，单独授权登录") {
                                    app.closeProfile()
                                    app.tab = LiteTab.Tools
                                }
                            }
                            if (offline && !campus.demo) Button(onClick = signIn, Modifier.fillMaxWidth().heightIn(min = 50.dp)) {
                                Text("学校统一登录")
                            }
                            TextButton(onClick = { if (usst) campus.confirmLogout() else app.logout() },
                                modifier = Modifier.fillMaxWidth().heightIn(min = 50.dp).background(p.card, RoundedCornerShape(16.dp))) {
                                Text(if (campus.demo) "退出演示" else "退出学校账号", color = p.signal)
                            }
                        }
                        Route.Profile.About -> {
                            Text("学生制作的非官方应用", Modifier.padding(start = 4.dp), color = p.ink2)
                            AppVersion(app, updateSource)
                            if (!offline) AccountDiagnostics(app, device = true)
                            if (usst) profile.aboutPage() else top.nyqking.kb.ui.AuthorCard()
                        }
                        else -> {
                            Row(Modifier.fillMaxWidth().padding(horizontal = 4.dp, vertical = 12.dp),
                                horizontalArrangement = Arrangement.spacedBy(16.dp), verticalAlignment = Alignment.CenterVertically) {
                                IdentityFace(name, large = true)
                                Column(Modifier.weight(1f)) {
                                    Text(name, color = p.ink, fontSize = 26.sp, lineHeight = 34.sp, fontWeight = FontWeight.Bold)
                                    Text(if (usst) "上海理工大学" else app.site, color = p.ink2, fontSize = 14.sp)
                                    profile.studentId?.takeIf { !offline && app.user?.id == app.store.userId }?.let { id ->
                                        var revealed by remember(id) { mutableStateOf(false) }
                                        Row(Modifier.heightIn(min = 48.dp).springClickable { revealed = !revealed },
                                            verticalAlignment = Alignment.CenterVertically) {
                                            val masked = if (id.length > 6) id.take(2) + "••••" + id.takeLast(4) else "••••"
                                            Text("学号 " + if (revealed) id else masked, Modifier.weight(1f, fill = false), color = p.ink2, fontSize = 14.sp)
                                            Text(if (revealed) "  隐藏" else "  显示", color = p.accent, fontSize = 14.sp)
                                        }
                                    }
                                }
                            }
                            if (usst && campus.cached && profile.restricted) {
                                Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(18.dp)).background(p.amberSoft)
                                    .springClickable { app.push(Route.Profile.Background) }.padding(16.dp),
                                    verticalAlignment = Alignment.CenterVertically) {
                                    Column(Modifier.weight(1f)) {
                                        Text("后台还有 ${profile.missing} 项待设置", color = p.amber, fontWeight = FontWeight.SemiBold, fontSize = 16.sp)
                                        Text("小组件可能停在上一节课", color = p.amber, fontSize = 13.sp)
                                    }
                                    LiteIconView(LiteIcon.ChevronRight, p.amber, size = 16.dp)
                                }
                            }
                            if (offline && !campus.demo) Button(onClick = signIn, Modifier.fillMaxWidth()) { Text("学校统一登录") }
                            Group("账号与同步") {
                                Option(LiteIcon.School, "学校账号", session) { app.push(Route.Profile.Account) }
                                if (usst) {
                                    DividerLine()
                                    val update = when {
                                        campus.syncing -> "正在同步教务数据"
                                        campus.error != null -> "同步未完成"
                                        campus.demo -> "本机演示"
                                        else -> profile.lastSync?.let { top.nyqking.tronclasslite.data.Fmt.shortDateTime(it.toString()) + " 更新" } ?: "尚未同步"
                                    }
                                    Option(LiteIcon.Refresh, "同步教务数据", if (campus.syncing) "同步中" else "同步",
                                        update, false, if (campus.syncing) null else campus.refresh)
                                    DividerLine()
                                    Option(LiteIcon.Upload, "备份与换机迁移", action = campus.restore)
                                }
                            }
                            Group("通知与提醒") {
                                if (usst && campus.cached) Option(LiteIcon.Bell, "课前提醒",
                                    profile.leadMinutes?.let { "提前 $it 分钟" } ?: "已关闭") { app.push(Route.Profile.Reminder) }
                                if (usst && campus.cached) DividerLine()
                                app.watch?.let {
                                    AttendanceSettings(it)
                                    DividerLine()
                                }
                                val inbox by app.messages.inbox.collectAsState()
                                NoticeSettingsRow(inbox) { app.messageTarget = 0L }
                            }
                            if (usst && campus.cached) Group("后台与小组件") {
                                Option(LiteIcon.Grid, "后台运行与小组件", if (profile.missing == 0) "已就绪" else "${profile.missing} 项待设置") {
                                    app.push(Route.Profile.Background)
                                }
                            }
                            if (usst) Group("课表") {
                                if (campus.cached) {
                                    Option(LiteIcon.Palette, "课表配色", action = profile.onAppearance)
                                    DividerLine()
                                    Option(LiteIcon.Calendar, "导出到系统日历", action = profile.onCalendar)
                                    DividerLine()
                                }
                                Option(LiteIcon.Share, "打开课表分享链接", action = campus.importLink)
                            }
                            Group("外观与存储") {
                                Text("外观主题", Modifier.padding(start = 16.dp, top = 14.dp), color = p.ink, fontSize = 16.sp)
                                Row(Modifier.fillMaxWidth().padding(12.dp).background(p.cardAlt, RoundedCornerShape(12.dp)).padding(2.dp)) {
                                    listOf("auto" to "系统", "light" to "浅色", "dark" to "深色", "oled" to "纯黑").forEach { (mode, label) ->
                                        val active = app.themeMode == mode
                                        Box(Modifier.weight(1f).heightIn(min = 48.dp)
                                            .then(if (active) Modifier.segmentShadow(RoundedCornerShape(10.dp))
                                                .background(p.segmentFill, RoundedCornerShape(10.dp)) else Modifier)
                                            .semantics { selected = active; role = Role.Tab }.springClickable { app.updateTheme(mode) },
                                            contentAlignment = Alignment.Center) {
                                            Text(label, color = if (active) p.segmentInk else p.ink2, fontSize = 14.sp, fontWeight = FontWeight.Medium)
                                        }
                                    }
                                }
                                if (!offline) AccountDiagnostics(app)
                            }
                            Group("") {
                                Option(LiteIcon.Info, "关于上理助手", if (app.availableUpdate != null) "有新版" else BuildConfig.VERSION_NAME) {
                                    app.push(Route.Profile.About)
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
