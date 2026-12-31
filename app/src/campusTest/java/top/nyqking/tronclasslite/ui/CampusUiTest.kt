package top.nyqking.tronclasslite.ui

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import androidx.activity.ComponentActivity
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.assertCountEquals
import androidx.compose.ui.test.assertHasClickAction
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsEnabled
import androidx.compose.ui.test.assertIsOff
import androidx.compose.ui.test.assertIsOn
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.assertIsSelected
import androidx.compose.ui.test.hasAnyAncestor
import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.hasSetTextAction
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.isDisplayed
import androidx.compose.ui.test.isToggleable
import androidx.compose.ui.test.performSemanticsAction
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.test.isDialog
import androidx.compose.ui.test.junit4.AndroidComposeTestRule
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onAllNodesWithContentDescription
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.onRoot
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performTextInput
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.test.swipe
import androidx.compose.ui.test.swipeLeft
import androidx.compose.ui.test.swipeRight
import androidx.compose.ui.unit.Density
import androidx.core.view.drawToBitmap
import java.io.File
import java.security.MessageDigest
import java.time.Instant
import kotlinx.coroutines.Job
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode
import top.nyqking.kb.ScheduleStore
import top.nyqking.kb.CampusSession
import top.nyqking.wallet.*
import top.nyqking.tronclasslite.data.ActivityItem
import top.nyqking.tronclasslite.data.Course
import top.nyqking.tronclasslite.data.CourseHubData
import top.nyqking.tronclasslite.data.CourseStats
import top.nyqking.tronclasslite.data.HomeSnapshot
import top.nyqking.tronclasslite.data.HomeworkDetail
import top.nyqking.tronclasslite.data.RollcallItem
import top.nyqking.tronclasslite.data.RollcallKind
import top.nyqking.tronclasslite.data.Store
import top.nyqking.tronclasslite.data.TodoItem
import top.nyqking.tronclasslite.data.UserInfo
import top.nyqking.tronclasslite.data.accountKey

/** API 35 真正渲染 Compose 和合并后的资源，不需要学校账号或联网。 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], qualifiers = "zh-rCN-w400dp-h860dp-xhdpi")
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class CampusUiTest {
    @get:Rule val ui = createAndroidComposeRule<ComponentActivity>()

    @Test fun missingSubmissionHistoryRequiresRetryAndFormalSubmissionNeedsConfirmation() {
        val state = AppState(Store(ui.activity.applicationContext))
        val task = ActivityItem(
            id = 17, courseId = 43, courseName = "工程光学", type = "homework",
            title = "光路分析实验报告", description = "请说明实验步骤，并附上光路图。",
            deadline = Instant.now().plusSeconds(43_200).toString(),
        )
        var loads = 0
        try {
            ui.setContent {
                TronClassLiteTheme("light", state.courseTones) {
                    ActivityDetailScreen(
                        state, task.id, task.courseId, task.courseName, initialActivity = task,
                        loadActivity = { _, _ -> task },
                        loadHomework = { _, _ ->
                            if (++loads == 1) error("网络连接中断")
                            HomeworkDetail(task)
                        },
                        onBack = {},
                    )
                }
            }
            ui.onNodeWithText("网络连接中断").performScrollTo().assertIsDisplayed()
            ui.onNodeWithText("上传附件并提交作业").assertDoesNotExist()
            ui.onNodeWithText("重试").performScrollTo().performClick()
            ui.onNodeWithText("我的作业").assertIsDisplayed()
            ui.onNodeWithText("截止时间").assertIsDisplayed()
            ui.onNodeWithText("要求与附件").assertIsDisplayed()
            ui.capture("homework-detail")
            ui.onNodeWithText("上传附件并提交作业").performClick()
            ui.onNodeWithText("正式提交").assertIsNotEnabled()
            ui.onNode(hasSetTextAction()).performTextInput("见实验步骤")
            ui.onNodeWithText("正式提交").assertIsEnabled().performClick()
            ui.onNodeWithText("将提交 0 个附件和文字说明到「光路分析实验报告」。").assertIsDisplayed()
            ui.onNodeWithText("再检查一下").performClick()
            ui.onNodeWithText("见实验步骤").assertIsDisplayed()
            ui.onNodeWithText("作业已提交").assertDoesNotExist()
            assertEquals(2, loads)
        } finally {
            ui.runOnIdle { state.dispose() }
        }
    }

    @Test
    fun singleSchoolLoginWithNoSecondLauncherOrPasswordField() {
        val state = AppState(Store(ui.activity.applicationContext))
        try {
            state.booting = false
            ui.setContent { ClassroomContent(state) }
            ui.awaitText("上理助手")
            ui.onNodeWithText("学校统一登录").assertIsDisplayed()
            ui.onNodeWithText("打开课表").assertDoesNotExist()
            ui.onNodeWithText("登录畅课").assertDoesNotExist()
            ui.onAllNodes(hasSetTextAction()).assertCountEquals(0)
            ui.capture("welcome")
            ui.onNodeWithText("学校统一登录").performClick()
            ui.awaitText("学校统一身份认证")
            assertEquals(null, shadowOf(ui.activity).nextStartedActivity)
        } finally {
            ui.runOnIdle { state.dispose() }
        }
    }

    @Test
    @Config(qualifiers = "zh-rCN-w320dp-h568dp-night-xhdpi")
    fun compactNightLayoutKeepsUnifiedLoginReachable() {
        val state = AppState(Store(ui.activity.applicationContext))
        try {
            state.booting = false
            state.themeMode = "dark"
            ui.setContent {
                CompositionLocalProvider(LocalDensity provides Density(2f, 1.35f)) { ClassroomContent(state) }
            }
            ui.awaitText("学校统一登录")
            ui.onNodeWithText("学校统一登录").performScrollTo().assertIsDisplayed()
            ui.onNodeWithText("打开课表").assertDoesNotExist()
            ui.capture("compact-dark")
        } finally {
            ui.runOnIdle { state.dispose() }
        }
    }

    @Test
    @Config(qualifiers = "zh-rCN-w320dp-h600dp-xhdpi")
    fun classroomHeaderAtLargeFontScale() {
        val context = ui.activity.applicationContext
        val state = AppState(Store(context), HomeSnapshot(courses = listOf(Course(8, "材料力学")))).apply {
            booting = false
            user = UserInfo(1, "示例同学")
            tab = LiteTab.Courses
            rollcalls = listOf(RollcallItem(1, 8, "材料力学", "课堂签到", RollcallKind.NUMBER, status = "in_progress"))
        }
        try {
            ui.setContent {
                CompositionLocalProvider(LocalDensity provides Density(2f, 1.3f)) { ClassroomContent(state) }
            }
            ui.awaitCampusHome()
            ui.tab("今天").assertIsDisplayed()
            ui.onNodeWithContentDescription("扫一扫").assertDoesNotExist()
            ui.onNodeWithContentDescription("扫码").assertIsDisplayed()
            ui.onNodeWithContentDescription("签到，1 项进行中").assertIsDisplayed()
            ui.tab("作业").assertDoesNotExist()
            ui.tab("课程").assertDoesNotExist()
            ui.tab("学习").assertIsSelected()
            ui.onNodeWithText("课程").assertIsDisplayed()
            ui.onNodeWithText("待交作业").assertExists()
            val actions = ui.onNode(hasText("学习") and SemanticsMatcher.keyIsDefined(SemanticsActions.CustomActions))
                .assertIsDisplayed().fetchSemanticsNode().config[SemanticsActions.CustomActions]
            assertEquals(listOf("刷新"), actions.map { it.label })
            ui.onNodeWithContentDescription("个人中心").assertIsDisplayed()
            ui.capture("compact-courses")
        } finally {
            ui.runOnIdle { state.dispose() }
        }
    }

    @Test fun coldWidgetDoesNotGetOverwrittenByTheInitialPager() {
        val state = AppState(Store(ui.activity.applicationContext)).apply {
            booting = false
            user = UserInfo(1, "示例同学")
        }
        val request = mutableStateOf<LiteTab?>(LiteTab.Schedule)
        try {
            ui.setContent { ClassroomContent(state, requestedPage = request.value, onPageHandled = { request.value = null }) }
            ui.awaitCampusHome()
            ui.tab("周").assertIsSelected()
            assertEquals(LiteTab.Schedule, state.tab)
            assertEquals(null, request.value)
            ui.tab("校园").performClick()
            ui.onNodeWithText("同步课表").assertIsDisplayed()
            ui.onNodeWithText("查询余额").assertDoesNotExist()
            ui.onNodeWithText("刷新电费").assertDoesNotExist()
            ui.capture("campus-before-verification")
        } finally {
            ui.runOnIdle { state.dispose() }
        }
    }

    // This fixture can only report a balance. It has no credential, network, or cashier implementation.
    private class ExampleWallet(override val profile: String) : WalletAccess {
        private val owner = WalletId("test", "demo", "sample", "merchant")
        override val login = kotlinx.coroutines.flow.MutableStateFlow<WalletLogin>(
            WalletLogin.Connected(owner, ProjectItem("demo", "示例校区")))
        override suspend fun balance(owner: WalletId): Balance {
            assertEquals(this.owner, owner)
            return Balance(owner, 3860L)
        }
        override suspend fun signIn(activity: android.app.Activity) = error("Unexpected sign-in")
        override suspend fun verifyPhone(activity: android.app.Activity) = error("Unexpected verification")
        override suspend fun bindProject(projectId: String) = error("Unexpected binding")
        override suspend fun disconnect() = error("Unexpected disconnect")
        override suspend fun create(purchase: Purchase) = error("Unexpected purchase")
        override suspend fun receipt(order: Order) = error("Unexpected receipt")
    }

    @Test fun isolatedVerifiedIdentityAndConnectedWalletUseTheSameOwner() {
        val context = ui.activity.applicationContext
        val student = "0000123456"
        val profile = accountKey(Store.DEFAULT_BASE_URL, 777)
        val owner = MessageDigest.getInstance("SHA-256").digest("usst/dorm/v1|$profile|$student".toByteArray()).toHexString()
        context.getSharedPreferences("usst_sso", 0).edit().putBoolean("verified_school_session", true)
            .putString("classroom_profile", profile).putString("verified_dorm_owner", owner)
            .putString("last_dorm_reading", "${System.currentTimeMillis() - 120_000}|36.50|57.40|12.00|18.87").apply()
        context.getSharedPreferences("school_calendar", 0).edit().putLong("checked_at", System.currentTimeMillis()).apply()
        ScheduleStore.save(context, top.nyqking.kb.ScheduleApi.demo(context), student)
        val wallet = ExampleWallet(profile)
        // The verified identity is internal to the schedule module. Keep its fixture in the test process.
        val nameClass = CampusSession::class.java.declaredClasses.single { it.simpleName == "VerifiedName" }
        @Suppress("UNCHECKED_CAST")
        val names = CampusSession::class.java.getDeclaredField("academicName").apply { isAccessible = true }
            .get(null) as kotlinx.coroutines.flow.MutableStateFlow<Any?>
        fun verifiedName(key: String, name: String) = nameClass.getDeclaredConstructor(
            String::class.java, String::class.java, String::class.java).newInstance(key, student, name)
        val state = AppState(Store(context)).apply {
            booting = false
            // Exercise the real owner check and watch attachment without starting the login/sync workers.
            AppState::class.java.getDeclaredMethod("activateAccount", Long::class.javaPrimitiveType,
                UserInfo::class.java, String::class.java).apply { isAccessible = true }
                .invoke(this, store.sessionEpoch.capture(), UserInfo(777, "林小雨"), null)
            tab = LiteTab.Tools
        }
        try {
            names.value = verifiedName(profile, "林小雨")
            ui.setContent { ClassroomContent(state, relayDigest = "", walletProvider = { wallet }) }
            ui.awaitText("38.60 元")
            ui.onNodeWithText("可用余额").assertIsDisplayed()
            ui.onNodeWithText("38.60 元").assertIsDisplayed()
            ui.onNodeWithText(student, substring = true).assertDoesNotExist()
            ui.capture("connected-wallet")
            ui.onNodeWithContentDescription("个人中心").performClick()
            ui.onNodeWithText("学号 00••••3456").assertIsDisplayed()
            ui.onNodeWithText(student, substring = true).assertDoesNotExist()
            val vibration = ui.onNodeWithText("新点名震动")
            fun assertInactive(saved: Boolean) {
                vibration.assertIsDisplayed().assertIsNotEnabled()
                if (saved) vibration.assertIsOn() else vibration.assertIsOff()
                val config = vibration.fetchSemanticsNode().config
                assertEquals(Role.Switch, config[SemanticsProperties.Role])
                assertEquals(if (saved) "偏好已开启" else "偏好已关闭", config[SemanticsProperties.StateDescription])
                assertTrue(config[SemanticsProperties.Text].any { it.text == "未生效" })
                assertEquals(saved, state.store.vibrateOnRollcall)
                ui.onNodeWithText("未生效", useUnmergedTree = true).assertIsDisplayed()
            }
            ui.capture("verified-profile")
            vibration.performScrollTo().assertIsDisplayed()
            assertInactive(saved = true)
            ui.onNodeWithText("上课防漏签").assertIsDisplayed()
            shadowOf(ui.activity.application).grantPermissions(android.Manifest.permission.POST_NOTIFICATIONS)
            ui.onNodeWithText("上课防漏签").performClick()
            ui.onNodeWithText("仅提醒本次登录后新出现的未签到点名").assertIsDisplayed()
            vibration.assertIsEnabled().assertIsOn()
            ui.capture("verified-reminders")
            vibration.performClick()
            vibration.assertIsOff()
            ui.onNodeWithText("上课防漏签").performClick()
            ui.onNodeWithText("开启上课防漏签后可调整").assertIsDisplayed()
            assertInactive(saved = false)
            ui.onNodeWithText("上课防漏签").performClick()
            vibration.assertIsEnabled().assertIsOff().performClick()
            ui.onNodeWithText("上课防漏签").performClick()
            assertInactive(saved = true)
            ui.onNodeWithText("学校账号").performScrollTo().performClick()
            ui.capture("verified-account")
            ui.onNodeWithContentDescription("返回").performClick()
            ui.runOnIdle { names.value = verifiedName("other", "其他人") }
            ui.onNodeWithText("学号 ", substring = true).assertDoesNotExist()
            ui.onNodeWithContentDescription("返回").performClick()
            ui.runOnIdle { state.user = UserInfo(888, "另一位示例同学") }
            ui.onNodeWithText("38.60 元").assertDoesNotExist()
        } finally {
            ui.runOnIdle {
                names.value = null
                state.dispose()
            }
        }
    }

    @Test fun settingsGreetOnlyTheVerifiedAccountAndForgetAfterSwitch() {
        val state = AppState(Store(ui.activity.applicationContext)).apply {
            booting = false
            store.activate(store.sessionEpoch.capture(), 110)
            user = UserInfo(110, "林小雨")
        }
        try {
            ui.setContent { ClassroomContent(state) }
            ui.awaitCampusHome()
            ui.onNodeWithContentDescription("个人中心").performClick()
            ui.onNodeWithText("林小雨同学").assertIsDisplayed()
            ui.capture("settings-name")
            ui.runOnIdle {
                state.store.activate(state.store.sessionEpoch.capture(), 220)
                state.user = UserInfo(220, "2026000123")
            }
            ui.onNodeWithContentDescription("个人中心").performClick()
            ui.onNodeWithText("同学").assertIsDisplayed()
            ui.onNodeWithText("林小雨同学").assertDoesNotExist()
            ui.onNodeWithText("2026000123同学").assertDoesNotExist()
        } finally {
            ui.runOnIdle { state.dispose() }
        }
    }

    @Test fun customClassroomCannotReachTheDormOrOtherUsstServices() {
        val state = AppState(Store(ui.activity.applicationContext)).apply {
            booting = false
            changeSite("https://example.invalid")
            user = UserInfo(1, "示例同学")
        }
        try {
            ui.setContent { ClassroomContent(state) }
            ui.tab("签到").assertIsSelected()
            for (label in listOf("作业", "课程")) ui.tab(label).performClick()
            for (label in listOf("校园", "今天", "课表", "学习")) ui.tab(label).assertDoesNotExist()
            ui.onNodeWithText("宿舍电费").assertDoesNotExist()
            ui.onNodeWithText("住理生活").assertDoesNotExist()
            ui.onNodeWithText("电费网络").assertDoesNotExist()
        } finally {
            ui.runOnIdle { state.dispose() }
        }
    }

    @Test fun appRendersOnlyTheVerifiedOwnersReadingAndClearsItOnSchoolLogout() {
        val context = ui.activity.applicationContext
        val student = "00003108"
        val profile = accountKey(Store.DEFAULT_BASE_URL, 777)
        val owner = MessageDigest.getInstance("SHA-256").digest("usst/dorm/v1|$profile|$student".toByteArray()).toHexString()
        val prefs = context.getSharedPreferences("usst_sso", 0)
        val wallet = context.getSharedPreferences("zhuli_local", 0)
        val connection = context.getSharedPreferences("dorm_transport", 0)
        prefs.edit().putBoolean("verified_school_session", true)
            .putString("classroom_profile", profile)
            .putString("verified_dorm_owner", owner)
            .putString("last_dorm_reading", "${System.currentTimeMillis() - 120_000}|36.50|57.40|12.00|18.87").apply()
        // 预置校历时钟，示例课表无需访问任何外部站点。
        context.getSharedPreferences("school_calendar", 0).edit().putLong("checked_at", System.currentTimeMillis()).apply()
        ScheduleStore.save(context, top.nyqking.kb.ScheduleApi.demo(context), student)
        val state = AppState(Store(context)).apply {
            booting = false
            store.activate(store.sessionEpoch.capture(), 777)
            user = UserInfo(777, "示例同学")
            tab = LiteTab.Tools
        }
        try {
            // 这条用例固定验证未配置校外通道的直连模式，避免受构建时注入的公开摘要影响。
            ui.setContent { ClassroomContent(state, relayDigest = "") }
            ui.awaitText("刷新电费")
            ui.tab("校园").assertIsSelected()
            ui.onNodeWithText("36.50 元").assertIsDisplayed()
            ui.onNodeWithText("剩余 18.87 度").assertIsDisplayed()
            ui.onNodeWithText("上次读数", substring = true).assertIsDisplayed()
            ui.onNodeWithText(student, substring = true).assertDoesNotExist()
            ui.onNodeWithText("电费网络").assertIsDisplayed()
            ui.onNodeWithText("学校直连").assertIsDisplayed()
            ui.onNodeWithText("住理生活").assertIsDisplayed()
            ui.onNodeWithText("钱包未连接", substring = true).assertIsDisplayed()
            // Beta 6 ships the real in-app account entry instead of the old local-only placeholder.
            ui.onNodeWithText("支付宝授权登录住理").assertIsDisplayed()
            ui.onNodeWithText("确认并前往支付宝").assertDoesNotExist()
            ui.onNodeWithText("充值").assertDoesNotExist()
            ui.capture("campus-cached")
            ui.onNodeWithText("更多").performClick()
            ui.onNodeWithText("记余额").performClick()
            ui.onNode(hasSetTextAction()).performTextInput("26.30")
            ui.onNodeWithText("保存手动余额").performClick()
            ui.onNodeWithText("更多").performClick()
            ui.onNodeWithText("26.30 元").assertIsDisplayed()
            ui.onNodeWithText("非实时", substring = true).assertIsDisplayed()
            ui.onNodeWithText("返回钱包").performClick()
            ui.onNodeWithText("钱包未连接", substring = true).assertIsDisplayed()
            ui.runOnIdle { state.notice = null }
            ui.waitForIdle()
            ui.capture("campus-wallet")
            ui.runOnIdle { state.user = UserInfo(888, "另一位示例同学") }
            ui.onNodeWithText("36.50 元").assertDoesNotExist()
            ui.onNodeWithText("更多").performClick()
            ui.onNodeWithText("26.30 元").assertDoesNotExist()
            ui.onNodeWithText("返回钱包").performClick()
            ui.onNodeWithText("同步课表").assertIsDisplayed()
            ui.runOnIdle { state.user = UserInfo(777, "示例同学") }
            ui.onNodeWithText("36.50 元").assertIsDisplayed()
            ui.onNodeWithText("更多").performClick()
            ui.onNodeWithText("26.30 元").assertIsDisplayed()
            ui.onNodeWithText("返回钱包").performClick()
            ui.onNodeWithContentDescription("个人中心").performClick()
            ui.onNodeWithText("学校账号").performClick()
            ui.onNodeWithText("退出学校账号").performScrollTo().performClick()
            ui.onNodeWithText("确认退出").performClick()
            ui.awaitText("学校统一登录")
            assertTrue(!prefs.contains("last_dorm_reading") && !prefs.contains("verified_dorm_owner"))
            assertTrue(wallet.all.isEmpty() && connection.all.isEmpty())
        } finally {
            ui.runOnIdle { state.dispose() }
            ScheduleStore.clear(context)
        }
    }

    @Test fun offCampusEntryIsVisibleBeforeFirstImport() {
        val context = ui.activity.applicationContext
        val state = AppState(Store(context)).apply {
            booting = false
            store.activate(store.sessionEpoch.capture(), 911)
            user = UserInfo(911, "示例同学")
            tab = LiteTab.Tools
        }
        try {
            ui.setContent { ClassroomContent(state, relayDigest = "a".repeat(64)) }
            ui.awaitText("校外查询")
            ui.onNodeWithText("校外查询").assertIsDisplayed()
            ui.capture("release-campus")
            ui.onNodeWithText("校外查询").performClick()
            ui.onNodeWithText("导入校外查询配置").assertIsDisplayed()
            ui.onNodeWithText("申请校外查询").assertDoesNotExist()
        } finally {
            ui.runOnIdle { state.dispose() }
        }
    }

    @Test fun personalBuildOnlyUsesThePreviouslyConsentedServiceForThatAccount() {
        val context = ui.activity.applicationContext
        val profile = accountKey(Store.DEFAULT_BASE_URL, 911)
        val address = mutableStateOf("8.8.8.8")
        val host = "relay.example.org"
        context.getSharedPreferences("dorm_transport", 0).edit()
            .putBoolean("automatic", true).putString("owner", profile)
            .putString("host", host).putString("address", address.value).apply()
        context.getSharedPreferences("zhuli_local", 0).edit().putString("owner", profile)
            .putString("entries", "BALANCE|1780|${System.currentTimeMillis() - 300_000}|SCREENSHOT").apply()
        val state = AppState(Store(context)).apply {
            booting = false
            store.activate(store.sessionEpoch.capture(), 911)
            user = UserInfo(911, "示例同学")
            tab = LiteTab.Tools
        }
        try {
            ui.setContent { ClassroomContent(state, relayHost = host, relayIp = address.value) }
            ui.awaitCampusHome()
            ui.onNodeWithText("校外已启用").assertIsDisplayed()
            ui.onNodeWithText("更多").performClick()
            ui.onNodeWithText("17.80 元").assertIsDisplayed()
            ui.onNodeWithText("截图核对", substring = true).assertIsDisplayed()
            ui.onNodeWithText("返回钱包").performClick()
            ui.onNodeWithText("同步课表").assertIsDisplayed()
            ui.capture("campus-personal")
            ui.runOnIdle { address.value = "8.8.4.4" }
            ui.onNodeWithText("校外查询").assertIsDisplayed()
            ui.onNodeWithText("校外已启用").assertDoesNotExist()
            ui.onNodeWithText("电费网络").performClick()
            ui.tab("自动配对").performClick()
            ui.onNodeWithText("申请校外查询").assertIsDisplayed()
            ui.onNodeWithText("一次性配对码（可选）").assertDoesNotExist()
            ui.onNodeWithText("使用一次性配对码").performClick()
            ui.onNodeWithText("一次性配对码（可选）").assertIsDisplayed()
            assertEquals(null, shadowOf(ui.activity).nextStartedActivity)
        } finally {
            ui.runOnIdle { state.dispose() }
        }
    }

    @Test
    fun listHeroSurvivesFastResponseAndRefresh() = verifyCourseTransition(grid = false, failure = false)

    @Test
    fun gridHeroSurvivesFailureRetryAndRefresh() = verifyCourseTransition(grid = true, failure = true)

    private fun verifyCourseTransition(grid: Boolean, failure: Boolean) {
        val context = ui.activity.applicationContext
        val course = Course(43, "工程光学", "工程光学基础与应用", "OPT-101", "光电学院", listOf("示例教师"))
        val state = AppState(Store(context), HomeSnapshot(courses = listOf(course))).apply {
            booting = false
            user = UserInfo(1, "演示同学")
            tab = LiteTab.Courses
        }
        context.getSharedPreferences("course_view", 0).edit().putBoolean("grid", grid).apply()
        val pending = Job()
        val page = state.browsing.page(course).also {
            it.loading = true
            it.request = pending // 拦住首次加载，以固定的动画时间模拟返回，完全不访问教务或畅课。
        }
        val prefix = if (grid) "grid" else "list"
        try {
            ui.setContent { ClassroomContent(state) }
            ui.awaitCampusHome()
            ui.tab("今天").assertIsDisplayed()
            ui.capture("$prefix-courses")
            ui.mainClock.autoAdvance = false
            if (grid) ui.onNodeWithContentDescription(course.fullName).performClick()
            else ui.onNodeWithText(course.name).performClick()
            ui.mainClock.advanceTimeBy(176)
            assertEquals(grid, (state.currentRoute as Route.CoursePage).originGrid)
            fun hero() = ui.onNodeWithText(course.department, useUnmergedTree = true).fetchSemanticsNode()
            val id = hero().id
            // 固定蓝色样本（课程 43），取标题与进度环之间的一小块背景。节点在但共享层
            // 被空裁切的帧也必须报错。每帧复用位图，避免测试本身放大分配和回收开销。
            val frame = Bitmap.createBitmap(800, 1720, Bitmap.Config.ARGB_8888)
            val canvas = Canvas(frame)
            val samples = mutableListOf("time_ms,red,green,blue")
            fun advanceAndCheck(frames: Int) {
                repeat(frames) {
                    ui.mainClock.advanceTimeByFrame()
                    assertEquals(id, hero().id)
                    val color = ui.runOnIdle {
                        frame.eraseColor(Color.TRANSPARENT)
                        ui.activity.window.decorView.draw(canvas)
                        frame.getPixel(490, 300)
                    }
                    samples += "${ui.mainClock.currentTime},${Color.red(color)},${Color.green(color)},${Color.blue(color)}"
                    // 记录之前能复现空白的交接帧，便于人工对照。
                    if (samples.size == 30) {
                        File(System.getProperty("campus.artifacts"), "$prefix-sample-${samples.size}.png").outputStream().use {
                            frame.compress(Bitmap.CompressFormat.PNG, 100, it)
                        }
                    }
                }
            }
            ui.capture("$prefix-enter")
            if (failure) {
                ui.runOnIdle { page.error = "离线"; page.loading = false }
                advanceAndCheck(4)
                ui.onNodeWithText("重试").assertIsDisplayed()
                assertEquals(id, hero().id)
                ui.runOnIdle { page.error = null; page.loading = true }
                advanceAndCheck(3)
                assertEquals(id, hero().id)
            }
            ui.runOnIdle {
                page.hub = CourseHubData(stats = CourseStats(completeness = 78))
                page.loading = false
            }
            advanceAndCheck(2)
            assertEquals(id, hero().id)
            ui.capture("$prefix-arrived")
            advanceAndCheck(40)
            File(System.getProperty("campus.artifacts"), "$prefix-frames.csv")
                .writeText(samples.joinToString("\n", postfix = "\n"))
            frame.recycle()
            samples.drop(1).forEach { sample ->
                val (_, red, _, blue) = sample.split(',').map(String::toInt)
                assertTrue("共享头图缺帧 $sample", blue - red > 16)
            }
            val settled = hero().boundsInRoot
            assertEquals(id, hero().id)
            ui.capture("$prefix-loaded")
            ui.runOnIdle { page.loading = true }
            ui.mainClock.advanceTimeBy(120)
            assertEquals(id, hero().id)
            assertEquals(settled, hero().boundsInRoot)
            ui.runOnIdle {
                page.hub = CourseHubData(stats = CourseStats(completeness = 83))
                page.loading = false
            }
            ui.mainClock.advanceTimeBy(480)
            assertEquals(id, hero().id)
            assertEquals(settled, hero().boundsInRoot)
            ui.onNodeWithText("83%").assertIsDisplayed()
            if (grid) {
                ui.onRoot().performTouchInput { swipe(Offset(4f, 480f), Offset(580f, 480f), 260) }
            } else {
                ui.onNodeWithContentDescription("返回").performClick()
            }
            ui.mainClock.advanceTimeBy(1200)
            assertEquals(Route.Home, state.currentRoute)
        } finally {
            ui.mainClock.autoAdvance = true
            pending.cancel()
            ui.runOnIdle { state.dispose() }
        }
    }
}

private val tabRole = SemanticsMatcher.expectValue(SemanticsProperties.Role, Role.Tab)

private fun AndroidComposeTestRule<*, *>.tab(label: String) = onNode(hasText(label) and tabRole)

// ScheduleHost 在 IO 线程读取课表。等 Dock 可见后再交互或冻结时钟，不预设选中的页面。
private fun AndroidComposeTestRule<*, *>.awaitCampusHome() {
    waitUntil("上理首页的今天标签可见", timeoutMillis = 12_000) { tab("今天").isDisplayed() }
}

private fun AndroidComposeTestRule<*, *>.capture(name: String, dialog: Boolean = false): Bitmap {
    val output = File(System.getProperty("campus.artifacts"), "$name.png")
    output.parentFile?.mkdirs()
    val bitmap = runOnIdle {
        val root = activity.window.decorView.drawToBitmap()
        if (dialog) {
            val window = checkNotNull(org.robolectric.shadows.ShadowDialog.getLatestDialog().window)
            // Robolectric supplies separate decor views. Draw the real modal over its host, including its own scrim.
            window.decorView.draw(Canvas(root))
        }
        root
    }
    output.outputStream().use { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) }
    return bitmap
}

// At xhdpi the two controls end 20px above the window edge. Verify both penumbras fade into the canvas.
private fun Bitmap.assertDockAndScanShadows() {
    val canvas = Color.blue(getPixel(2, 2))
    for (x in listOf(143 * 2, 312 * 2)) {
        val near = Color.blue(getPixel(x, height - 14))
        val far = Color.blue(getPixel(x, height - 2))
        assertTrue("Expected a fading shadow at x=$x, got $near, $far and canvas $canvas", near < far && far < canvas)
    }
}

private fun AndroidComposeTestRule<*, *>.awaitText(text: String) {
    waitUntil(timeoutMillis = 12_000) { onAllNodesWithText(text).fetchSemanticsNodes().isNotEmpty() }
}

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], qualifiers = "zh-rCN-w400dp-h860dp-xhdpi")
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class ScheduleCampusUiTest {
    @get:Rule val ui = createAndroidComposeRule<ComponentActivity>()
    private lateinit var state: AppState
    private val request = mutableStateOf<LiteTab?>(null)
    private val notification = mutableIntStateOf(0)
    private var refreshes = 0
    private val clock = mutableStateOf<java.time.Clock?>(null)
    private val scale = mutableStateOf(1f)
    private val schoolZone = java.time.ZoneOffset.ofHours(8)
    private val studyStart = java.time.LocalDate.now(schoolZone).with(java.time.DayOfWeek.WEDNESDAY)
        .atTime(10, 0).atZone(schoolZone)

    @Before fun startUnifiedHome() {
        val courses = listOf(
            Course(43, "工程光学", "工程光学基础与应用", "OPT-101", "光电学院", listOf("陈老师")),
            Course(62, "大学物理", "大学物理 A", "PHY-201", "理学院", listOf("许老师")),
            Course(37, "机械制图", "机械制图", "ME-302", "机械工程学院", listOf("赵老师")),
            Course(91, "程序设计基础", "程序设计基础", "CS-101", "计算机学院", listOf("张老师")),
            Course(56, "大学英语", "大学英语", "EN-210", "外语学院", listOf("林老师")),
        )
        val homework = listOf(
            TodoItem(1, "光路分析实验报告", courseId = 43, courseName = "工程光学", endTime = studyStart.plusHours(12).toInstant().toString()),
            TodoItem(2, "第四章习题", courseId = 62, courseName = "大学物理", endTime = studyStart.plusDays(2).toInstant().toString()),
        )
        state = AppState(Store(ui.activity.applicationContext), HomeSnapshot(courses = courses, todos = homework))
            .apply { booting = false }
        ui.setContent {
            CompositionLocalProvider(LocalDensity provides Density(LocalDensity.current.density, scale.value)) {
                ClassroomContent(
                    state, rollcallRequest = notification.intValue, requestedPage = request.value,
                    onPageHandled = { request.value = null }, onNotificationRefresh = { refreshes++ }, clock = clock.value,
                )
            }
        }
        ui.awaitText("学校统一登录")
    }

    @After fun releaseState() {
        ui.runOnIdle { state.dispose() }
    }

    private fun loadDemo(signedIn: Boolean = true) {
        ui.onNodeWithContentDescription("更多选项").performClick()
        ui.onNodeWithText("加载演示数据").performClick()
        ui.awaitText("周")
        if (signedIn) {
            ui.runOnIdle {
                state.store.activate(state.store.sessionEpoch.capture(), 1)
                state.user = UserInfo(1, "演示同学")
                state.rollcalls = listOf(
                    RollcallItem(1, 43, "工程光学", "课堂签到", RollcallKind.NUMBER, status = "in_progress"),
                    RollcallItem(2, 62, "大学物理", "课堂签到", RollcallKind.QR, status = "on_call"),
                )
                state.hasLoadedRollcalls = true
            }
        }
        ui.tab("今天").assertIsSelected()
    }

    private fun openTool(label: String) {
        loadDemo()
        ui.tab("校园").performClick()
        // 弹性位移中的卡片不能反复以自身位置作为 scrollTo 目标。按用户实际操作滑动后再断言。
        ui.onRoot().performTouchInput { swipe(Offset(280f, 980f), Offset(280f, 440f), 340) }
        ui.onNode(hasText(label) and hasClickAction()).assertIsDisplayed().performClick()
    }

    @Test
    @Config(qualifiers = "zh-rCN-w320dp-h600dp-night-xhdpi")
    fun compactDarkSchedule() {
        loadDemo()
        ui.onNodeWithContentDescription("返回畅课").assertDoesNotExist()
        ui.capture("compact-today")
        ui.tab("周").performClick()
        ui.onNodeWithContentDescription("手动加课").assertIsDisplayed()
        assertDarkSelection(ui.capture("compact-week"), "周", "日")
        ui.tab("校园").performClick()
        ui.onNodeWithText("宿舍电费").assertIsDisplayed()
        ui.capture("compact-dorm")
        ui.onRoot().performTouchInput { swipe(Offset(280f, height * .64f), Offset(280f, 180f), 300) }
        ui.onNodeWithText("自主选课").assertIsDisplayed()
        ui.capture("selection-campus-dark")
        ui.onRoot().performTouchInput { swipe(Offset(280f, height * .64f), Offset(280f, 180f), 300) }
        ui.onNodeWithText("放假与调休").assertIsDisplayed()
        ui.capture("compact-tools")
    }

    @Test fun selectionWatchDemoIsReachableWithoutSchoolLogin() {
        loadDemo(signedIn = false)
        ui.tab("校园").performClick()
        ui.onRoot().performTouchInput { swipe(Offset(280f, 980f), Offset(280f, 440f), 340) }
        ui.onNode(hasText("自主选课") and hasClickAction()).assertIsDisplayed().performClick()
        ui.onNodeWithText("余量监测").assertIsDisplayed().performClick()
        ui.onNodeWithText("有余量时自动选课").assertIsDisplayed()
        ui.onNodeWithText("官网选课").assertDoesNotExist()
    }

    @Test fun selectionLivesInsideCampusAndDoesNotReplaceTheWeekOrPager() {
        openTool("自主选课")
        ui.onNodeWithText("选课清单").assertIsDisplayed()
        ui.onNodeWithText("官网选课").assertDoesNotExist()
        ui.onNodeWithText("预排课表").performClick()
        ui.onNodeWithContentDescription("添加预排").assertIsDisplayed()
        ui.onNodeWithContentDescription("返回校园").performClick()
        ui.tab("校园").assertIsSelected()
        ui.onNodeWithText("自主选课").assertIsDisplayed()
        ui.capture("selection-campus")
        ui.tab("今天").performClick()
        ui.tab("周").performClick()
        ui.onNodeWithContentDescription("手动加课").assertIsDisplayed()
        ui.runOnIdle { request.value = LiteTab.Tools }
        ui.onNodeWithText("选课清单").assertIsDisplayed()
        ui.runOnIdle { request.value = LiteTab.Today }
        ui.onNodeWithText("选课清单").assertDoesNotExist()
        ui.tab("今天").assertIsSelected()
    }

    @Test fun sharedPagerSupportsThreeTabsAndDayWeekSwipesWithoutLosingRollcall() {
        loadDemo()
        for (name in listOf("今天", "学习", "校园", "日", "周")) ui.tab(name).assertIsDisplayed()
        for (name in listOf("签到", "作业", "课程", "工具", "扫码", "课表")) ui.tab(name).assertDoesNotExist()
        ui.onNodeWithContentDescription("扫码").assertIsDisplayed()
        ui.onRoot().performTouchInput { swipeLeft() }
        ui.tab("今天").assertIsSelected()
        ui.tab("日").assertIsSelected()
        ui.onNodeWithText("明天").assertIsDisplayed()
        ui.onNodeWithText("回今天").assertIsDisplayed()
        ui.onRoot().performTouchInput { swipeRight() }
        ui.onNodeWithText("回今天").assertDoesNotExist()
        ui.tab("周").performClick()
        ui.onRoot().performTouchInput { swipeLeft() }
        ui.tab("周").assertIsSelected()
        ui.onNodeWithText("回本周").assertIsDisplayed().performClick()
        ui.tab("日").performClick()
        for (name in listOf("学习", "校园", "今天")) {
            ui.tab(name).performClick()
            ui.tab(name).assertIsSelected()
            ui.onNodeWithContentDescription("签到，1 项进行中").assertIsDisplayed()
            ui.onAllNodesWithContentDescription("个人中心").assertCountEquals(1)
        }
        assertEquals(null, shadowOf(ui.activity).nextStartedActivity)
    }

    @Test fun dockDragSummaryAndWidgetRequestsShareOnePager() {
        loadDemo()
        ui.runOnIdle { clock.value = java.time.Clock.fixed(studyStart.toInstant(), schoolZone) }
        ui.onNodeWithContentDescription("学习，2 项作业待交").assertIsDisplayed()
        ui.onNodeWithContentDescription("签到，1 项进行中").assertIsDisplayed()
        ui.tab("学习").performClick()
        ui.tab("学习").assertIsSelected()
        ui.onNodeWithText("待交作业").assertIsDisplayed()
        ui.onNodeWithText("光路分析实验报告").assertIsDisplayed()
        ui.onNodeWithText("第四章习题").assertIsDisplayed()
        val secondDeadline = studyStart.plusDays(2).format(java.time.format.DateTimeFormatter.ofPattern("MM-dd HH:mm"))
        ui.onNode(hasText("光路分析实验报告") and hasText("今天 22:00") and hasText("剩 12 小时")).assertIsDisplayed()
        ui.onNode(hasText("第四章习题") and hasText(secondDeadline) and hasText("剩 2 天")).assertIsDisplayed()
        ui.onNodeWithText("2 项待交，最早今天 22:00").assertIsDisplayed()
        ui.onNodeWithText("课堂签到").assertIsDisplayed()
        ui.onNodeWithText("1 场进行中").assertIsDisplayed()
        ui.onNodeWithText("课程").assertIsDisplayed()
        ui.capture("home-tasks")
        ui.runOnIdle { request.value = LiteTab.Schedule }
        ui.tab("周").assertIsSelected()
        ui.tab("今天").assertIsSelected()
        assertEquals(null, request.value)
        ui.runOnIdle { request.value = LiteTab.Today }
        ui.tab("今天").assertIsSelected()
        ui.tab("日").assertIsSelected()
        ui.tab("学习").performClick()
        ui.onNodeWithText("课堂签到").performClick()
        ui.onNodeWithText("输入数字口令签到").assertIsDisplayed()
        assertEquals(Route.RollcallPage, state.currentRoute)
        ui.onNode(hasText("学习") and hasClickAction()).assertIsDisplayed()
        ui.onNodeWithContentDescription("刷新").assertIsDisplayed()
        ui.capture("home-rollcall")
        ui.onNodeWithContentDescription("返回").performClick()
        ui.tab("学习").assertIsSelected()
        ui.onNodeWithContentDescription("工程光学基础与应用").assertIsDisplayed()
        ui.capture("home-courses")
        val from = ui.tab("学习").fetchSemanticsNode().boundsInRoot.center
        val to = ui.tab("今天").fetchSemanticsNode().boundsInRoot.center
        ui.onRoot().performTouchInput { swipe(from, to, 300) }
        ui.tab("今天").assertIsSelected()
        ui.tab("日").assertIsSelected()
        assertEquals(null, shadowOf(ui.activity).nextStartedActivity)
    }

    @Test fun rapidChangesKeepFinalPageAndSharedToolbar() {
        loadDemo()
        ui.mainClock.autoAdvance = false
        try {
            for (name in listOf("学习", "校园", "今天")) {
                ui.tab(name).performClick()
                ui.mainClock.advanceTimeBy(48)
            }
            ui.mainClock.advanceTimeBy(1000)
            ui.tab("周").performClick()
            ui.mainClock.advanceTimeBy(500)
            ui.tab("周").assertIsSelected()
            assertEquals(LiteTab.Schedule, state.tab)
            ui.onAllNodesWithContentDescription("个人中心").assertCountEquals(1)
        } finally {
            ui.mainClock.autoAdvance = true
        }
    }

    @Test fun unifiedStudyKeepsCourseAndAssignmentFilterAfterAFullPageSwipe() {
        loadDemo()
        ui.tab("学习").performClick()
        ui.tab("学习").assertIsSelected()
        ui.onNodeWithText("课程").assertIsDisplayed()
        ui.onNode(hasSetTextAction()).performTextInput("光学")
        ui.onNodeWithContentDescription("大学物理 A").assertDoesNotExist()
        ui.onNodeWithText("第四章习题").assertDoesNotExist()
        ui.onNodeWithText("光路分析实验报告").assertIsDisplayed()
        ui.onNodeWithContentDescription("工程光学基础与应用").assertIsDisplayed()
        ui.onNodeWithText("光学").assertIsDisplayed()
        ui.onRoot().performTouchInput { swipeLeft() }
        ui.tab("校园").assertIsSelected()
        ui.onRoot().performTouchInput { swipeRight() }
        ui.tab("学习").assertIsSelected()
        ui.onNodeWithText("课程").assertIsDisplayed()
        ui.onNodeWithText("光学").assertIsDisplayed()
        ui.onNodeWithContentDescription("大学物理 A").assertDoesNotExist()
        ui.tab("今天").performClick()
        ui.tab("学习").performClick()
        ui.onNodeWithText("待交作业").assertIsDisplayed()
        ui.onNodeWithContentDescription("清除搜索").performClick()
        ui.onNodeWithText("第四章习题").assertIsDisplayed()
    }

    @Test fun courseDetailKeepsPendingWorkAndAllSixReorderedModules() {
        loadDemo()
        val course = state.courses.first()
        val order = CourseSection.entries.reversed()
        ui.runOnIdle {
            state.browsing.page(course).hub = CourseHubData(stats = CourseStats(completeness = 71))
            // loadDemo uses a local user. Attach that user's real preference store without a school sign-in.
            org.robolectric.util.ReflectionHelpers.setField(state, "account", state.store.accountPreferences())
            state.updateSectionOrder(order)
            assertEquals(order.map { it.id }, state.store.accountPreferences().sectionOrder())
        }
        ui.tab("学习").performClick()
        ui.onNodeWithContentDescription("工程光学基础与应用").performClick()
        ui.onNodeWithText("光路分析实验报告").assertIsDisplayed()
        ui.onNodeWithText("课堂出勤率").assertIsDisplayed()
        val positions = order.map { ui.tab(it.label).fetchSemanticsNode().positionInRoot.y }
        assertTrue(positions.zipWithNext().all { (first, second) -> first < second })
        ui.onNode(hasText("学习") and hasClickAction()).assertIsDisplayed()
        ui.onNodeWithContentDescription("课程管理与配色").assertIsDisplayed()
        ui.onNodeWithContentDescription("打开网页版").assertIsDisplayed()
        ui.onNodeWithContentDescription("刷新").assertIsDisplayed()
        ui.capture("course-detail")
        order.forEach { tile ->
            ui.tab(tile.label).performScrollTo().performClick()
            ui.tab(tile.label).assertIsSelected()
            ui.runOnIdle { assertEquals(tile, state.browsing.page(course).section) }
        }
        ui.onNodeWithText("该分类下暂无章节内容").assertIsDisplayed()
        ui.onNodeWithContentDescription("返回").performClick()
        ui.tab("学习").assertIsSelected()
    }

    @Test fun rollcallNotificationPopsBackToTheSameCourseAndNeverStacksDuplicates() {
        loadDemo()
        val selected = state.courses.first()
        ui.runOnIdle { state.browsing.page(selected).hub = CourseHubData(stats = CourseStats(completeness = 71)) }
        ui.tab("学习").performClick()
        ui.onNodeWithContentDescription("工程光学基础与应用").performClick()
        ui.onNodeWithText("71%").assertIsDisplayed()
        ui.runOnIdle { notification.intValue++ }
        ui.onNodeWithText("输入数字口令签到").assertIsDisplayed()
        assertEquals(1, refreshes)
        ui.runOnIdle { notification.intValue++ }
        ui.waitForIdle()
        assertEquals(2, refreshes)
        assertEquals(1, state.backStack.count { it == Route.RollcallPage })
        ui.onRoot().performTouchInput { swipe(Offset(4f, 550f), Offset(640f, 560f), 270) }
        ui.onNodeWithText("71%").assertIsDisplayed()
        ui.onNodeWithContentDescription("返回").performClick()
        ui.tab("学习").assertIsSelected()
        ui.onNodeWithText("课程").assertIsDisplayed()
    }

    @Test fun rollcallRemainsAvailableWhileAddingACourseAndPreservesTheDraft() {
        loadDemo()
        ui.tab("周").performClick()
        ui.onNodeWithContentDescription("下一周").performClick()
        ui.onNodeWithContentDescription("手动加课").performClick()
        ui.onNodeWithText("添加到课表").assertIsDisplayed()
        ui.onNodeWithContentDescription("签到，1 项进行中").performClick()
        ui.onNodeWithText("输入数字口令签到").assertIsDisplayed()
        ui.onNodeWithText("添加到课表").assertDoesNotExist()
        ui.runOnIdle { ui.activity.onBackPressedDispatcher.onBackPressed() }
        ui.onNodeWithText("添加到课表").assertIsDisplayed()
        ui.runOnIdle { ui.activity.onBackPressedDispatcher.onBackPressed() }
        ui.tab("周").assertIsSelected()
        ui.onNodeWithText("回本周").assertIsDisplayed()
    }

    @Test fun weekAndTodayWidgetsClearTemporaryOverlaysEvenFromRollcall() {
        loadDemo()
        ui.tab("校园").performClick()
        ui.onNodeWithText("考试安排").performClick()
        ui.onNodeWithText("高等数学").assertIsDisplayed()
        ui.runOnIdle { request.value = LiteTab.Schedule }
        ui.tab("周").assertIsSelected()
        ui.onNodeWithContentDescription("手动加课").assertIsDisplayed()
        ui.onNodeWithContentDescription("签到，1 项进行中").performClick()
        ui.onNodeWithContentDescription("数字口令，已输入 0 位").assertIsDisplayed()
        ui.runOnIdle { request.value = LiteTab.Today }
        ui.tab("今天").assertIsSelected()
        assertEquals(listOf(Route.Home), state.backStack)
        ui.onNodeWithContentDescription("签到，1 项进行中").assertIsDisplayed()
        ui.onNodeWithContentDescription("数字口令，已输入 0 位").assertDoesNotExist()
    }

    @Test fun incomingSharePreviewsWithoutSigningInOrSaving() {
        val demo = top.nyqking.kb.ScheduleApi.demo(ui.activity)
        val sample = top.nyqking.kb.Schedule.parse(org.json.JSONObject().put("data", demo))
        val payload = top.nyqking.kb.ShareCodec.encode(top.nyqking.kb.ShareCodec.courses(sample, "示例同学"))
        ui.runOnIdle { state.pendingScheduleShare = payload }
        ui.awaitText("示例同学 的整学期课表")
        assertEquals(null, state.pendingScheduleShare)
        assertTrue(top.nyqking.kb.Friends.load(ui.activity).isEmpty())
        assertEquals(null, state.user)
        ui.runOnIdle { ui.activity.onBackPressedDispatcher.onBackPressed() }
        ui.onNodeWithText("示例同学 的整学期课表").assertDoesNotExist()
        ui.onNodeWithText("学校统一登录").assertIsDisplayed()
        assertTrue(top.nyqking.kb.Friends.load(ui.activity).isEmpty())
    }

    @Test fun announcementPreferencesAreReachableBeforeAndAfterLoginWithoutOptingIn() {
        ui.onNodeWithContentDescription("更多选项").performClick()
        ui.onNodeWithText("消息中心").performClick()
        ui.onNodeWithText("订阅应用通知").assertIsDisplayed()
        ui.onNodeWithContentDescription("关闭消息中心").performClick()
        loadDemo()
        ui.onNodeWithContentDescription("个人中心").performClick()
        ui.onNodeWithText("消息中心").performScrollTo().assertIsDisplayed().performClick()
        ui.onNodeWithText("订阅应用通知").assertIsDisplayed()
        assertTrue(!state.messages.inbox.value.subscribed)
        ui.onNodeWithContentDescription("关闭消息中心").performClick()
        ui.onNodeWithContentDescription("返回").performClick()
        ui.tab("今天").assertIsSelected()
    }

    private fun assertDarkSelection(bitmap: Bitmap, active: String, inactive: String) {
        // Sample away from text and the shadow at the rounded edge. All qualifiers here are xhdpi.
        fun sample(label: String): Float {
            val bounds = ui.tab(label).fetchSemanticsNode().boundsInRoot
            return Color.luminance(bitmap.getPixel(bounds.left.toInt() + 18, bounds.center.y.toInt()))
        }
        val contrast = (sample(active) + .05f) / (sample(inactive) + .05f)
        assertTrue("Selected $active must be lighter than $inactive, got $contrast", contrast >= 3f)
    }

    @Test fun commonThemeAppliesAcrossAllTabs() {
        loadDemo()
        ui.onNodeWithContentDescription("个人中心").performClick()
        for ((label, mode) in listOf("浅色" to "light", "深色" to "dark", "系统" to "auto", "纯黑" to "oled")) {
            ui.onNodeWithText(label).performScrollTo().performClick()
            ui.onNodeWithText(label).assertIsSelected()
            assertEquals(mode, state.themeMode)
            if (mode == "dark") assertDarkSelection(ui.capture("profile-dark"), "深色", "浅色")
            if (mode == "oled") assertDarkSelection(ui.capture("profile-oled"), "纯黑", "浅色")
        }
        ui.waitForIdle()
        assertEquals("oled", state.themeMode)
        assertEquals("oled", top.nyqking.kb.AppearanceStore.load(ui.activity).themeMode.name.lowercase())
        ui.onNodeWithText("关于上理助手").performScrollTo().performClick()
        ui.onNodeWithText("Kieran Nie").assertIsDisplayed()
        ui.onNodeWithText("复制邮箱").assertIsDisplayed()
        ui.onNodeWithText("开源许可与署名").performScrollTo().assertIsDisplayed()
        ui.onNodeWithText("course-schedule", substring = true).assertDoesNotExist()
        ui.onNodeWithText("whxinna-kmp", substring = true).assertDoesNotExist()
        ui.onNodeWithText("Copyright (c) 2026 NielaoGanBu", substring = true).assertExists()
        ui.onNodeWithText("Copyright (c) 2026 KazemiyaMione", substring = true).assertExists()
        ui.onAllNodesWithText("MIT License", substring = true).assertCountEquals(3)
        ui.onAllNodesWithText("Shizuku API", substring = true).assertCountEquals(1)
    }

    @Test fun offlineTabsDoNotExposeClassroomData() {
        loadDemo(signedIn = false)
        ui.tab("学习").performClick()
        ui.onNodeWithText("作业需要学校会话").assertIsDisplayed()
        ui.onNodeWithText("光路分析实验报告").assertDoesNotExist()
        ui.onNodeWithContentDescription("工程光学基础与应用").assertDoesNotExist()
        ui.runOnIdle { request.value = LiteTab.Courses }
        ui.onNodeWithText("课程需要学校会话").assertIsDisplayed()
        ui.onNodeWithText("学校统一登录").assertIsDisplayed()
        ui.tab("今天").performClick()
        ui.tab("周").performClick()
        ui.onNodeWithContentDescription("手动加课").assertIsDisplayed()
    }

    @Test fun offlineRollcallActionResumesInRollcallAfterAuthentication() {
        loadDemo(signedIn = false)
        ui.tab("学习").performClick()
        ui.onNodeWithText("登录后签到").performClick()
        ui.awaitText("学校统一身份认证")
        ui.runOnIdle {
            state.store.activate(state.store.sessionEpoch.capture(), 9)
            state.user = UserInfo(9, "模拟登录")
        }
        ui.awaitText("扫一扫点名二维码")
        assertEquals(Route.RollcallPage, state.currentRoute)
        ui.onNodeWithContentDescription("返回").performClick()
        ui.tab("学习").assertIsSelected()
    }

    @Test fun reauthenticationCancellationDoesNotLeaveAPendingRollcall() {
        loadDemo(signedIn = false)
        ui.tab("学习").performClick()
        ui.onNodeWithText("登录后签到").performClick()
        ui.awaitText("学校统一身份认证")
        ui.runOnIdle { ui.activity.onBackPressedDispatcher.onBackPressed() }
        ui.tab("学习").assertIsSelected()
        ui.runOnIdle {
            state.store.activate(state.store.sessionEpoch.capture(), 9)
            state.user = UserInfo(9, "模拟登录")
        }
        ui.tab("学习").assertIsSelected()
        assertEquals(Route.Home, state.currentRoute)
    }

    @Test @Config(qualifiers = "zh-rCN-w360dp-h800dp-xhdpi")
    fun actualCourseMatchingAndRepeatedClockUpdatesMoveAttendanceOnlyWhenJustified() {
        loadDemo()
        val zone = java.time.ZoneOffset.ofHours(8)
        val wednesday = java.time.LocalDate.now(zone).with(java.time.DayOfWeek.WEDNESDAY)
        fun at(hour: Int, minute: Int) {
            ui.runOnIdle { clock.value = java.time.Clock.fixed(wednesday.atTime(hour, minute).toInstant(zone), zone) }
            ui.waitForIdle()
        }
        at(12, 0)
        ui.onNodeWithText("下一节").assertIsDisplayed()
        ui.onNodeWithText("还有 1 小时").assertIsDisplayed()
        at(12, 40)
        ui.onNodeWithText("还有 20 分").assertIsDisplayed()
        at(13, 36)
        ui.onNodeWithText("正在上课").assertIsDisplayed()
        ui.onNodeWithText("正在签到").assertIsDisplayed()
        ui.onNodeWithContentDescription("签到，1 项进行中").assertIsDisplayed().assertHasClickAction()
        ui.capture("attendance-light")
        ui.onNodeWithText("数字口令").assertDoesNotExist()
        val match = RollcallItem(3, 91, "程序设计基础", "点名", RollcallKind.NUMBER, status = "in_progress")
        ui.runOnIdle { state.rollcalls = listOf(match) }
        ui.onNodeWithText("数字口令").assertIsDisplayed()
        ui.onNodeWithText("正在签到").assertDoesNotExist()
        ui.onAllNodesWithText("去签到").assertCountEquals(1)
        ui.capture("live-home").assertDockAndScanShadows()
        val windowWidth = ui.runOnIdle { ui.activity.window.decorView.width }
        fun centerOf(label: String) = ui.onAllNodesWithText(label, useUnmergedTree = true).fetchSemanticsNodes()
            .single { it.boundsInRoot.width > 0f && it.boundsInRoot.left < windowWidth }.boundsInRoot.center.y
        for ((time, text) in listOf("08:00" to "大学物理", "13:00" to "正在上课", "22:00" to "光路分析实验报告")) {
            val dot = ui.onNodeWithTag("time-dot-$time", useUnmergedTree = true).fetchSemanticsNode().boundsInRoot.center.y
            assertEquals("First line of $time and $text", centerOf(time), centerOf(text), 2f)
            assertEquals("Dot of $time and $text", dot, centerOf(text), 2f)
        }
        ui.runOnIdle { state.rollcalls += match.copy(id = 4, courseId = 43, courseName = "工程光学") }
        ui.onNodeWithText("另有 1 场签到").assertIsDisplayed()
        ui.tab("周").performClick()
        ui.onNodeWithText("2 场签到进行中").assertIsDisplayed()
        ui.tab("日").performClick()
        ui.runOnIdle { state.rollcalls = listOf(match); state.themeMode = "dark"; scale.value = 1.3f }
        ui.onNodeWithText("还有 49 分").assertIsDisplayed()
        ui.capture("live-home-dark").assertDockAndScanShadows()
        assertEquals(centerOf("08:00"), centerOf("大学物理"), 2f)
        assertEquals(centerOf("13:00"), centerOf("正在上课"), 2f)
        at(14, 25)
        ui.onNodeWithText("正在上课").assertDoesNotExist()
        ui.onNodeWithText("正在签到").assertIsDisplayed()
        ui.onNodeWithContentDescription("签到，1 项进行中").assertIsDisplayed().assertHasClickAction()
        ui.capture("attendance-dark")
        ui.onNodeWithText("✓ 已签到").assertDoesNotExist()
        at(23, 59)
        ui.runOnIdle { clock.value = java.time.Clock.fixed(wednesday.plusDays(1).atStartOfDay(zone).toInstant(), zone) }
        ui.onNodeWithText("回今天").assertDoesNotExist()
        ui.onNodeWithContentDescription("现在 00:00").assertIsDisplayed()
    }

    private fun assertDockLabels() {
        val labels = listOf("今天", "学习", "校园")
        val baselines = labels.map { label ->
            val parent = ui.tab(label).assertIsDisplayed().fetchSemanticsNode().boundsInRoot
            val node = ui.onNode(hasText(label) and hasAnyAncestor(tabRole), useUnmergedTree = true)
            val layout = mutableListOf<TextLayoutResult>()
            node.performSemanticsAction(SemanticsActions.GetTextLayoutResult) { it(layout) }
            val bounds = node.fetchSemanticsNode().boundsInRoot
            assertTrue("$label clipped: $bounds in $parent", bounds.bottom <= parent.bottom && bounds.height >= layout.single().size.height - 1)
            val text = layout.single()
            assertTrue("$label ${text.size} w=${text.didOverflowWidth} h=${text.didOverflowHeight} ${text.multiParagraph.height}",
                !text.hasVisualOverflow)
            bounds.top + layout.single().firstBaseline
        }
        assertTrue("Mismatched baselines $baselines", baselines.max() - baselines.min() <= 2f)
        ui.onNodeWithContentDescription("学习，2 项作业待交").assertIsDisplayed()
    }

    private fun verifyWeek(width: Int) {
        loadDemo()
        ui.runOnIdle {
            clock.value = java.time.Clock.fixed(studyStart.withHour(13).withMinute(36).toInstant(), schoolZone)
            state.rollcalls = emptyList()
        }
        ui.onNodeWithText("正在上课").assertIsDisplayed()
        ui.tab("周").performClick()
        for (count in listOf(5, 7)) {
            if (count == 7) ui.onNodeWithText("显示周末").performClick()
            ui.capture("live-week-$width-$count")
            val current = "正在上课，程序设计基础，基础楼 306"
            ui.onNodeWithContentDescription(current).assertIsDisplayed()
            val course = ui.onNode(hasText("程序设计基础") and hasAnyAncestor(hasContentDescription(current)),
                useUnmergedTree = true)
            val title = mutableListOf<TextLayoutResult>()
            course.performSemanticsAction(SemanticsActions.GetTextLayoutResult) { it(title) }
            val result = title.single()
            assertTrue("$width/$count live title: ${result.size}, ${result.lineCount} lines", !result.hasVisualOverflow &&
                result.lineCount <= 3 && !result.isLineEllipsized(result.lineCount - 1))
            val monday = studyStart.toLocalDate().with(java.time.DayOfWeek.MONDAY)
            fun shortDate(date: java.time.LocalDate) = "${date.monthValue}/${date.dayOfMonth}"
            val range = "${shortDate(monday)} – ${shortDate(monday.plusDays(6))} · 演示"
            val subtitle = ui.onNodeWithText(range, useUnmergedTree = true).assertIsDisplayed()
            val subtitleRight = subtitle.fetchSemanticsNode().boundsInRoot.right
            val segmentLeft = ui.tab("日").fetchSemanticsNode().boundsInRoot.left
            assertTrue("Week subtitle reaches switch: $subtitleRight / $segmentLeft", segmentLeft - subtitleRight >= 16f)
            for (number in listOf("306", "302", "205")) {
                val nodes = ui.onAllNodesWithText(number, substring = true, useUnmergedTree = true)
                val matches = nodes.fetchSemanticsNodes()
                assertTrue(matches.isNotEmpty())
                matches.indices.forEach { idx ->
                    val layouts = mutableListOf<TextLayoutResult>()
                    nodes[idx].performSemanticsAction(SemanticsActions.GetTextLayoutResult) { it(layouts) }
                    val layout = layouts.single()
                    assertTrue("$width/$count $number: ${layout.layoutInput.text} ${layout.size} w=${layout.didOverflowWidth} h=${layout.didOverflowHeight} ${layout.multiParagraph.height}",
                        !layout.hasVisualOverflow && !layout.isLineEllipsized(layout.lineCount - 1))
                    assertTrue(layout.layoutInput.style.fontSize.value >= 11f)
                }
            }
        }
    }

    @Test @Config(qualifiers = "zh-rCN-w320dp-h800dp-xhdpi")
    fun liveWeekNarrow() = verifyWeek(320)

    @Test @Config(qualifiers = "zh-rCN-w360dp-h800dp-xhdpi")
    fun liveWeekStandard() = verifyWeek(360)

    @Test fun profileChildrenAtNightAndReminderEnabled() {
        shadowOf(ui.activity.application).grantPermissions(android.Manifest.permission.POST_NOTIFICATIONS)
        loadDemo()
        ui.onNodeWithContentDescription("个人中心").performClick()
        for ((label, name) in listOf("学校账号" to "account", "课前提醒" to "reminder",
            "后台运行与小组件" to "background", "关于上理助手" to "about")) {
            ui.onNodeWithText(label).performScrollTo().performClick()
            ui.onNodeWithText(label).assertIsDisplayed()
            if (name == "reminder") {
                ui.onNodeWithText("开启上课前提醒").assertIsDisplayed()
                ui.onAllNodes(isToggleable())[0].performClick()
                ui.onNodeWithText("提前提醒时间").assertIsDisplayed()
            }
            for (mode in listOf("light", "dark")) {
                ui.runOnIdle { state.themeMode = mode }
                ui.onNodeWithText(label).assertIsDisplayed()
                val headings = when (name) {
                    "account" -> listOf("签到、作业和教务同步共用学校账号", "独立账号")
                    "background" -> listOf("系统权限", "保持运行")
                    "about" -> listOf("学生制作的非官方应用")
                    else -> emptyList()
                }
                for (text in headings + label) {
                    val start = ui.onNodeWithText(text, useUnmergedTree = true).fetchSemanticsNode().boundsInRoot.left
                    assertEquals("$mode $text", 40f, start, 1f)
                }
                ui.capture("settings-$name-$mode")
            }
            if (name == "background") {
                ui.onNodeWithText("长按桌面空白处", substring = true).performScrollTo().assertIsDisplayed()
                assertEquals(40f, ui.onNodeWithText("桌面小组件").fetchSemanticsNode().boundsInRoot.left, 1f)
                ui.capture("settings-widget-dark")
                ui.onNodeWithText("添加到桌面").assertDoesNotExist()
            }
            ui.onNodeWithContentDescription("返回").performClick()
            assertEquals(Route.Profile.Main, state.currentRoute)
        }
    }

    @Test @Config(qualifiers = "zh-rCN-w320dp-h600dp-xhdpi")
    fun doubleFontKeepsTabsProfileAndCampusReachable() {
        loadDemo()
        ui.runOnIdle {
            scale.value = 2f
            clock.value = java.time.Clock.fixed(studyStart.withHour(13).withMinute(36).toInstant(), schoolZone)
        }
        ui.capture("double-today")
        assertDockLabels()
        ui.onNodeWithText("基础楼 306").performScrollTo().assertIsDisplayed()
        ui.capture("double-today-live")
        ui.tab("周").assertIsDisplayed().performClick()
        ui.onNodeWithContentDescription("手动加课").assertIsDisplayed()
        assertDockLabels()
        ui.capture("double-week")
        val rail = ui.onNodeWithText("08:00", useUnmergedTree = true)
        val x = rail.assertIsDisplayed().fetchSemanticsNode().boundsInRoot.left
        val grid = ui.onNode(hasText("大学物理") and hasAnyAncestor(
            androidx.compose.ui.test.hasContentDescription("第一教学楼 101", substring = true)), useUnmergedTree = true)
        val before = grid.fetchSemanticsNode().positionInRoot.x
        ui.onRoot().performTouchInput { swipe(Offset(550f, 512f), Offset(240f, 512f), 450) }
        assertEquals(x, rail.assertIsDisplayed().fetchSemanticsNode().boundsInRoot.left, 1f)
        assertTrue(grid.fetchSemanticsNode().positionInRoot.x < before)
        ui.capture("double-week-scrolled")
        ui.tab("学习").assertIsDisplayed().performClick()
        ui.onNodeWithText("待交作业").assertIsDisplayed()
        assertDockLabels()
        ui.capture("double-study")
        ui.tab("校园").performClick()
        assertDockLabels()
        ui.capture("double-campus")
        ui.onNodeWithText("电费网络").performScrollTo().assertIsDisplayed()
        ui.onNodeWithText("放假与调休").performScrollTo().assertIsDisplayed()
        val finalRow = ui.onNodeWithText("放假与调休").fetchSemanticsNode().boundsInRoot
        val strip = ui.onNodeWithContentDescription("签到，1 项进行中").fetchSemanticsNode().boundsInRoot
        assertTrue("Last row $finalRow overlaps strip $strip", finalRow.bottom <= strip.top)
        ui.capture("double-campus-end")
        ui.onNodeWithContentDescription("个人中心").performClick()
        ui.onNodeWithText("学校账号").performScrollTo().assertIsDisplayed()
        ui.capture("double-profile")
        ui.onNodeWithText("后台运行与小组件").performScrollTo().performClick()
        ui.onNodeWithText("桌面小组件").performScrollTo().assertIsDisplayed()
    }

    @Test @Config(qualifiers = "zh-rCN-w411dp-h860dp-xhdpi")
    fun externalStudyTargetsAndSelectionHaveDistinctDestinations() {
        loadDemo()
        ui.runOnIdle { request.value = LiteTab.Courses }
        ui.tab("学习").assertIsSelected()
        ui.onNodeWithContentDescription("工程光学基础与应用").assertIsDisplayed()
        ui.runOnIdle { request.value = LiteTab.Tasks }
        ui.onNodeWithText("待交作业").assertIsDisplayed()
        ui.capture("study-wide")
        ui.runOnIdle { request.value = LiteTab.Tools }
        ui.onNodeWithText("选课清单").assertIsDisplayed()
        ui.onNodeWithContentDescription("返回校园").performClick()
        ui.tab("校园").assertIsSelected()
        ui.runOnIdle { request.value = LiteTab.Schedule }
        ui.tab("周").assertIsSelected()
        ui.onNodeWithText("显示周末").performClick()
        ui.onNodeWithText("收起周末").assertIsDisplayed()
        ui.capture("week-seven")
    }

    @Test fun avatarKeepsSourceAndEachProfilePageReturnsOneLevel() {
        loadDemo()
        fun goBack() = ui.runOnIdle { ui.activity.onBackPressedDispatcher.onBackPressed() }
        for (source in listOf("今天", "学习", "校园")) {
            ui.tab(source).performClick()
            ui.onNodeWithContentDescription("个人中心").performClick()
            ui.onNode(hasText(source) and hasClickAction()).assertIsDisplayed()
            ui.onNodeWithText("上海理工大学").assertIsDisplayed()
            ui.onNodeWithText("学号 ", substring = true).assertDoesNotExist()
            ui.onNodeWithContentDescription("返回").performClick()
            ui.tab(source).assertIsSelected()
        }
        ui.onNodeWithContentDescription("个人中心").performClick()
        ui.capture("profile")
        val pages = listOf("学校账号" to "account", "课前提醒" to "reminder",
            "后台运行与小组件" to "background", "关于上理助手" to "about")
        pages.forEachIndexed { index, (label, filename) ->
            ui.onNodeWithText(label).performScrollTo().performClick()
            ui.onNodeWithText(label).assertIsDisplayed()
            ui.onNode(hasText("个人中心") and hasClickAction()).assertIsDisplayed()
            ui.capture("profile-$filename")
            if (filename == "background") {
                ui.onNodeWithText("长按桌面空白处", substring = true).performScrollTo().assertIsDisplayed()
                ui.onNodeWithText("添加到桌面").assertDoesNotExist()
                ui.capture("profile-widget")
            }
            when (index) {
                0 -> goBack()
                1 -> ui.onRoot().performTouchInput { swipe(Offset(4f, 550f), Offset(640f, 560f), 270) }
                else -> ui.onNodeWithContentDescription("返回").performClick()
            }
            ui.onNodeWithText(label).assertIsDisplayed()
            assertEquals(Route.Profile.Main, state.currentRoute)
        }
        goBack()
        ui.tab("校园").assertIsSelected()
    }

    @Test fun notificationClosesProfileSubpageAndReturnsToTheSelectedWeek() {
        loadDemo()
        ui.tab("周").performClick()
        ui.onNodeWithContentDescription("下一周").performClick()
        ui.onNodeWithContentDescription("个人中心").performClick()
        ui.onNodeWithText("学校账号").performClick()
        ui.onNodeWithText("教务系统").assertIsDisplayed()
        ui.runOnIdle { notification.intValue++ }
        ui.onNodeWithText("输入数字口令签到").assertIsDisplayed()
        assertEquals(listOf(Route.Home, Route.RollcallPage), state.backStack)
        ui.onNodeWithContentDescription("返回").performClick()
        ui.tab("周").assertIsSelected()
        ui.onNodeWithText("回本周").assertIsDisplayed()
        assertEquals(1, refreshes)
    }

    @Test fun quickNumberPanelPreservesLeadingZeroAndDoesNotAutoSubmit() {
        loadDemo()
        ui.onNodeWithContentDescription("签到，1 项进行中").performClick()
        ui.onNodeWithText("确认签到").assertIsNotEnabled()
        "01234567".forEachIndexed { index, digit ->
            ui.onNode(hasClickAction() and hasText(digit.toString())).performClick()
            ui.onNodeWithContentDescription("数字口令，已输入 ${index + 1} 位").assertIsDisplayed()
            if (index == 3) ui.capture("number-entry", dialog = true)
            if (index >= 3) ui.onNodeWithText("确认签到").assertIsEnabled()
            else ui.onNodeWithText("确认签到").assertIsNotEnabled()
        }
        ui.onNodeWithContentDescription("退格").performClick()
        ui.onNodeWithContentDescription("数字口令，已输入 7 位").assertIsDisplayed()
        ui.onNodeWithText("清空").performClick()
        ui.onNodeWithText("确认签到").assertIsNotEnabled()
        ui.onNodeWithContentDescription("数字口令，已输入 0 位").assertIsDisplayed()
        assertEquals(Route.RollcallPage, state.currentRoute)
    }

    @Test fun multipleRollcallsRequireSelectionAndRetryDoesNotAnnounceAnEmptyList() {
        loadDemo()
        ui.runOnIdle { state.rollcalls = state.rollcalls.map { it.copy(status = "in_progress") } }
        ui.onNodeWithText("2 场签到进行中").assertIsDisplayed().performClick()
        ui.onNodeWithText("输入数字口令签到").assertIsDisplayed()
        ui.onNodeWithContentDescription("数字口令，已输入 0 位").assertDoesNotExist()
        ui.onNodeWithContentDescription("返回").performClick()
        ui.runOnIdle { state.rollcallError = "连接失败" }
        ui.onNodeWithText("签到同步失败").assertIsDisplayed()
        ui.onNodeWithText("重试").assertIsDisplayed()
        ui.capture("sync-error")
        ui.runOnIdle { state.themeMode = "oled" }
        ui.onNodeWithText("签到同步失败").assertIsDisplayed()
        ui.capture("sync-error-oled")
        ui.runOnIdle {
            state.rollcallError = null
            state.rollcalls = emptyList()
            clock.value = java.time.Clock.fixed(studyStart.withHour(13).withMinute(36).toInstant(), schoolZone)
        }
        ui.onNodeWithText("正在上课").assertIsDisplayed()
        ui.capture("live-oled")
    }

    @Test fun reminderSettingsAreReachable() {
        loadDemo()
        ui.onNodeWithContentDescription("个人中心").performClick()
        ui.onNodeWithText("课前提醒").performScrollTo().performClick()
        ui.onNodeWithText("课前提醒").assertIsDisplayed()
        ui.onNodeWithText("系统通知权限未开启 · 点此前往设置").assertIsDisplayed()
        ui.onNodeWithText("上课自动勿扰").assertDoesNotExist()
    }

    @Test fun remindersWithNotificationPermission() {
        shadowOf(ui.activity.application).grantPermissions(android.Manifest.permission.POST_NOTIFICATIONS)
        loadDemo()
        ui.onNodeWithContentDescription("个人中心").performClick()
        ui.onNodeWithText("课前提醒").performScrollTo().performClick()
        ui.onNodeWithText("实时进度与实况胶囊").assertIsDisplayed()
        ui.onNodeWithText("上课自动勿扰").performScrollTo().assertIsDisplayed()
    }

    @Test fun addCoursePanelAndDetails() {
        loadDemo()
        ui.tab("周").performClick()
        ui.onNodeWithContentDescription("手动加课").performClick()
        ui.onNodeWithText("添加到课表").assertIsDisplayed()
        ui.onNodeWithText("更多选项").assertIsDisplayed()
    }

    @Test fun scheduleOpensClassroomAndReturnsToTheSameWeek() {
        loadDemo()
        val course = state.courses.single { it.id == 62L }
        ui.runOnIdle { state.browsing.page(course).hub = CourseHubData(stats = CourseStats(completeness = 70)) }
        ui.tab("周").performClick()
        ui.onNodeWithContentDescription("下一周").performClick()
        ui.onNodeWithText("大学物理").performClick()
        ui.onNodeWithText("查看课程与课件").performClick()
        ui.onNodeWithText("70%").assertIsDisplayed()
        ui.onNodeWithText("章节课件").assertIsDisplayed()
        ui.onNodeWithContentDescription("返回").performClick()
        ui.tab("周").assertIsSelected()
        ui.onNodeWithText("回本周").assertIsDisplayed()
    }

    @Test fun openCourseAdjustment() {
        loadDemo()
        ui.tab("周").performClick()
        ui.onNodeWithText("大学物理").performClick()
        ui.onNodeWithText("临时调课 / 改教室", substring = true).performScrollTo().assertIsDisplayed()
        ui.onNodeWithText("临时调课 / 改教室", substring = true).performClick()
        ui.onNodeWithText("保存临时调整").performScrollTo().assertIsDisplayed()
    }

    @Test fun restoreIsAvailableBeforeLogin() {
        ui.onNodeWithContentDescription("更多选项").performClick()
        ui.onNodeWithText("从本地备份恢复").performClick()
        ui.onNodeWithText("从备份文件恢复").assertIsDisplayed()
        ui.onNodeWithText("发送给新手机").assertDoesNotExist()
    }

    @Test fun readsLocalGradesAndGpa() {
        openTool("成绩与 GPA")
        ui.onNodeWithText("演示数据").performClick()
        ui.awaitText("累计加权 GPA")
        ui.onNodeWithText("已获学分 9.0").assertIsDisplayed()
        assertEquals(3, top.nyqking.kb.GradesStore.load(ui.activity)?.items?.size)
    }

    @Test fun queriesRoomsAndClearsStaleResults() {
        openTool("空教室")
        ui.onNodeWithText("演示数据").performClick()
        ui.awaitText("找到 2 间空闲教室")
        ui.onNodeWithText("第一教学楼 102").assertIsDisplayed()
        ui.onNodeWithText("第 6 周").performClick()
        ui.onNodeWithText("找到 2 间空闲教室").assertDoesNotExist()
    }

    @Test fun campusTitlesTrackTheirFirstCardDuringOverscroll() {
        loadDemo()
        ui.tab("校园").performClick()
        ui.waitForIdle()
        fun y(label: String) = ui.onNodeWithText(label).fetchSemanticsNode().positionInRoot.y
        val pairs = listOf("教务" to "考试安排", "日程与分享" to "个人待办")
        val gaps = pairs.map { (title, row) -> y(row) - y(title) }
        val before = pairs.map { y(it.first) }
        ui.mainClock.autoAdvance = false
        try {
            ui.onRoot().performTouchInput {
                swipe(Offset(280f, height * .64f), Offset(280f, 180f), 300)
            }
            var maxStretch = 0f
            repeat(12) {
                ui.mainClock.advanceTimeByFrame()
                ui.waitForIdle()
                val deltas = pairs.mapIndexed { index, pair -> y(pair.first) - before[index] }
                maxStretch = maxOf(maxStretch, kotlin.math.abs(deltas[0] - deltas[1]))
                pairs.forEachIndexed { i, (title, row) ->
                    assertEquals(gaps[i], y(row) - y(title), 1.1f)
                }
            }
            assertTrue("expected elastic movement, got $maxStretch", maxStretch > 0.1f)
            ui.mainClock.advanceTimeBy(1200)
            pairs.forEachIndexed { i, (title, row) ->
                assertEquals(gaps[i], y(row) - y(title), 1.1f)
            }
        } finally { ui.mainClock.autoAdvance = true }
    }

    @Test fun examDetailsAreAvailableOffline() {
        openTool("考试安排")
        ui.onNodeWithText("高等数学").assertIsDisplayed()
        ui.onNodeWithText("大学物理").assertIsDisplayed()
    }

    @Test fun localTaskCanBeSaved() {
        openTool("个人待办")
        ui.onNodeWithText("＋ 添加作业或日程").performClick()
        ui.onNodeWithText("作业名称，如：第 5 章习题").performTextInput("模拟实验报告")
        ui.onNodeWithText("保存").performScrollTo().performClick()
        ui.awaitText("模拟实验报告")
        assertEquals("模拟实验报告", top.nyqking.kb.Agenda.load(ui.activity).single().title)
    }

    @Test fun pastedShareOpensOfflineWithoutSavingUntilConfirmed() {
        ui.onNodeWithContentDescription("更多选项").performClick()
        ui.onNodeWithText("打开课表分享链接").performClick()
        val demo = top.nyqking.kb.ScheduleApi.demo(ui.activity)
        val sample = top.nyqking.kb.Schedule.parse(org.json.JSONObject().put("data", demo))
        val link = top.nyqking.kb.ShareCodec.link(top.nyqking.kb.ShareCodec.courses(sample, "林同学"))
        ui.onNodeWithText("粘贴同学发来的课表链接").performTextInput(link)
        ui.onNodeWithText("预览").performClick()
        ui.awaitText("林同学 的整学期课表")
        assertTrue(top.nyqking.kb.Friends.load(ui.activity).isEmpty())
        ui.onNodeWithText("保存并对比空闲").performClick()
        assertEquals("林同学", top.nyqking.kb.Friends.load(ui.activity).single().name)
        ui.onNodeWithText("林同学 的整学期课表").assertDoesNotExist()
        ui.onNodeWithText("学校统一登录").assertIsDisplayed()
    }

    @Test fun unifiedLogoutKeepsPreferencesAndStopsScheduleJobs() {
        val marker = ui.activity.getSharedPreferences("tronclass_lite_store", 0)
        marker.edit().putString("theme", "dark").apply()
        loadDemo()
        ui.onNodeWithContentDescription("个人中心").performClick()
        ui.onNodeWithText("学校账号").performClick()
        ui.onNodeWithText("退出演示").performScrollTo().performClick()
        ui.onNode(hasText("退出演示") and hasAnyAncestor(isDialog())).performClick()
        ui.awaitText("学校统一登录")
        assertEquals("dark", marker.getString("theme", ""))
        assertEquals(null, ScheduleStore.read(ui.activity))
        val jobs = ui.activity.getSystemService(android.app.job.JobScheduler::class.java)
        assertEquals(null, jobs?.getPendingJob(top.nyqking.kb.KeepAlive.JOB_ID))
    }

    @Test
    fun offlineScheduleAndTools() {
        loadDemo()
        ui.tab("今天").assertIsSelected()
        ui.onNodeWithContentDescription("返回畅课").assertDoesNotExist()
        ui.capture("today")
        val saved = checkNotNull(ScheduleStore.read(ui.activity))
        assertTrue(saved.schedule.isUsst)
        assertTrue(saved.schedule.courses.size > 5)
        assertTrue(saved.schedule.exams.size >= 2)
        ui.tab("周").performClick()
        ui.tab("周").assertIsSelected()
        ui.onNodeWithContentDescription("手动加课").assertIsDisplayed()
        ui.capture("week")
        ui.onNodeWithContentDescription("下一周").performClick()
        ui.onNodeWithText("回本周").performClick()
        ui.onNodeWithText("显示周末").performClick()
        ui.onNodeWithText("收起周末").performClick()
        ui.tab("校园").performClick()
        ui.onNodeWithText("宿舍电费").assertIsDisplayed()
        ui.capture("campus")
        ui.onNodeWithText("照明").assertIsDisplayed()
        ui.onNodeWithText("空调").assertIsDisplayed()
        ui.onNodeWithText("36.50 元").assertIsDisplayed()
        ui.onNodeWithText("剩余 57.40 度").assertIsDisplayed()
        ui.onNodeWithText("12.00 元").assertIsDisplayed()
        ui.onNodeWithText("剩余 18.87 度").assertIsDisplayed()
        ui.onNodeWithText("考试安排").assertIsDisplayed()
        ui.onNodeWithText("自主选课").assertIsDisplayed()
        ui.onNodeWithText("成绩与 GPA").performScrollTo().assertIsDisplayed()
        ui.onNodeWithText("空教室").performScrollTo().assertIsDisplayed()
        ui.onRoot().performTouchInput { swipe(Offset(280f, 980f), Offset(280f, 440f), 340) }
        ui.onNode(hasText("个人待办") and hasClickAction()).assertIsDisplayed()
        ui.capture("tools")
        ui.tab("今天").performClick()
        ui.onNodeWithContentDescription("个人中心").performClick()
        ui.onNodeWithText("备份与换机迁移").performScrollTo().assertIsDisplayed()
        ui.onNodeWithText("课表配色").performScrollTo().assertIsDisplayed()
    }
}
