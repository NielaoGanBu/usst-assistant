package top.nyqking.tronclasslite.ui

import android.graphics.Bitmap
import android.graphics.Color
import android.graphics.Insets
import android.view.View
import android.view.WindowInsets
import androidx.activity.ComponentActivity
import androidx.activity.enableEdgeToEdge
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.core.view.WindowCompat
import androidx.core.view.drawToBitmap
import java.io.File
import kotlin.math.abs
import org.junit.After
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode
import top.nyqking.tronclasslite.data.*
import top.nyqking.tronclasslite.useHomeNavigationBar

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], qualifiers = "zh-rCN-w400dp-h860dp-xhdpi")
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class HomeInsetsCampusUiTest {
    @get:Rule val ui = createAndroidComposeRule<ComponentActivity>()
    private lateinit var app: AppState
    private lateinit var compose: View
    private val directory = File(checkNotNull(System.getProperty("campus.artifacts")))

    @After fun dispose() {
        if (::app.isInitialized) ui.runOnIdle { app.dispose() }
    }

    private fun tab(label: String) = ui.onNode(hasText(label) and
        SemanticsMatcher.expectValue(SemanticsProperties.Role, Role.Tab))

    private fun mount(signedIn: Boolean = true) {
        ui.runOnIdle { ui.activity.enableEdgeToEdge() }
        val courses = (1L..26L).map { Course(it, "课程$it", "课程$it", instructors = listOf("王老师")) }
        app = AppState(Store(ui.activity.applicationContext), HomeSnapshot(courses = courses)).apply {
            booting = false
            themeMode = "light"
        }
        ui.setContent {
            compose = LocalView.current
            ClassroomContent(app)
        }
        ui.waitUntil(10_000) { ui.onAllNodesWithText("学校统一登录").fetchSemanticsNodes().isNotEmpty() }
        ui.onNodeWithContentDescription("更多选项").performClick()
        ui.onNodeWithText("加载演示数据").performClick()
        ui.waitUntil(10_000) { ui.onAllNodesWithText("周").fetchSemanticsNodes().isNotEmpty() }
        if (signedIn) ui.runOnIdle {
            app.store.activate(app.store.sessionEpoch.capture(), 1)
            app.user = UserInfo(1, "演示同学")
        }
        tab("日").assertIsSelected()
        directory.mkdirs()
    }

    private fun insets(bottom: Int, side: Int = 0, ime: Int = 0) {
        ui.runOnIdle {
            val nav = Insets.of(0, 0, side, bottom)
            val bars = WindowInsets.Builder()
                .setInsets(WindowInsets.Type.navigationBars(), nav)
                .setInsetsIgnoringVisibility(WindowInsets.Type.navigationBars(), nav)
                .setVisible(WindowInsets.Type.navigationBars(), bottom + side > 0)
                .setInsets(WindowInsets.Type.tappableElement(), if (bottom == 96 || side > 0) nav else Insets.NONE)
                .setInsets(WindowInsets.Type.ime(), Insets.of(0, 0, 0, ime))
                .setVisible(WindowInsets.Type.ime(), ime > 0)
                .build()
            compose.dispatchApplyWindowInsets(bars)
        }
        ui.waitForIdle()
    }

    private fun verticalList() = ui.onNode(SemanticsMatcher.keyIsDefined(SemanticsProperties.VerticalScrollAxisRange))

    private fun scrollToEnd() {
        // 带松手的真实滑动让弹性列表正常回弹，避免单次超长 ScrollBy 留在拉伸状态。
        repeat(10) {
            val axis = verticalList().fetchSemanticsNode().config[SemanticsProperties.VerticalScrollAxisRange]
            if (axis.value() >= axis.maxValue()) return
            verticalList().performTouchInput { swipeUp() }
            ui.waitForIdle()
        }
        fail("List did not reach its end")
    }

    private fun capture(name: String, nav: Int) {
        val bounds = ui.onNodeWithContentDescription("扫码").fetchSemanticsNode().boundsInRoot
        val list = verticalList().fetchSemanticsNode()
        val viewport = list.boundsInRoot
        val drawnTo = list.positionInRoot.y + list.size.height
        val image = ui.runOnIdle { compose.drawToBitmap() }
        try {
            File(directory, "$name.png").outputStream().use { image.compress(Bitmap.CompressFormat.PNG, 100, it) }
            val seam = image.height - nav
            val x = bounds.center.x.toInt()
            val readings = (-3..3).map { Color.blue(image.getPixel(x, seam + it)) }
            File(directory, "insets.txt").appendText("$name size=${image.width}x${image.height} scan=$bounds nav=$nav " +
                "values=$readings viewport=$viewport drawnTo=$drawnTo contrast=${ui.activity.window.isNavigationBarContrastEnforced}\n")
            assertEquals(seam - 20f, bounds.bottom, 1f)
            assertEquals("$name scroll measurement", image.height.toFloat(), drawnTo, 1f)
            assertTrue("$name positioning bounds", viewport.bottom <= bounds.top)
            assertFalse(ui.activity.window.isNavigationBarContrastEnforced)
            assertEquals(app.themeMode == "light",
                WindowCompat.getInsetsController(ui.activity.window, compose).isAppearanceLightNavigationBars)
            for (column in listOf(x, tab("学习").fetchSemanticsNode().boundsInRoot.center.x.toInt())) {
                fun blue(row: Int) = Color.blue(image.getPixel(column, row))
                assertTrue("$name x=$column $readings", abs(blue(seam - 1) - blue(seam)) <= 1)
                // 阴影可以延伸进系统栏，色差随距离逐渐缩小，系统按钮的底色保持高对比度。
                val canvas = Color.blue(image.getPixel(2, 2))
                assertTrue("$name x=$column $readings", blue(seam) < canvas)
                assertTrue(abs(blue(image.height - 1) - canvas) <= 2)
                for (y in seam until image.height) {
                    assertTrue(if (app.themeMode == "light") blue(y) > 200 else blue(y) < 50)
                }
            }
        } finally {
            image.recycle()
        }
    }

    @Test fun navigationBoundary() {
        mount()
        File(directory, "insets.txt").writeText("")
        for ((theme, nav) in listOf("light" to 96, "dark" to 48)) {
            ui.runOnIdle { app.themeMode = theme }
            insets(nav)
            tab("今天").performClick()
            tab("日").performClick()
            capture("day-$theme", nav)
            tab("周").performClick()
            capture("week-$theme", nav)
            tab("学习").performClick()
            capture("study-$theme", nav)
            // Dock 和扫码之间的窄缝下方也有可点击的课程卡，不能点穿。
            val scan = ui.onNodeWithContentDescription("扫码").fetchSemanticsNode().boundsInRoot
            ui.onRoot().performTouchInput { click(androidx.compose.ui.geometry.Offset(scan.left - 10f, scan.center.y)) }
            tab("学习").assertIsSelected()
            assertEquals(Route.Home, app.currentRoute)
            tab("校园").performClick()
            capture("campus-$theme", nav)
        }
    }

    @Test fun footerAndLastRowsStayAboveDockAndAttendance() {
        mount()
        insets(96)
        ui.runOnIdle {
            app.rollcalls = listOf(RollcallItem(7, 12, "演示课程", "签到", RollcallKind.NUMBER, status = "in_progress"))
            app.hasLoadedRollcalls = true
        }
        val strip = ui.onNodeWithContentDescription("签到，1 项进行中").assertIsDisplayed()
        val top = strip.fetchSemanticsNode().boundsInRoot.top
        fun above(node: SemanticsNodeInteraction, limit: Float = top) {
            val bounds = node.assertIsDisplayed().fetchSemanticsNode().boundsInRoot
            assertTrue("Last row $bounds exceeds $limit", bounds.bottom <= limit)
        }
        scrollToEnd()
        above(ui.onNodeWithText("演示课表", substring = true))
        tab("周").performClick()
        val add = ui.onNodeWithContentDescription("手动加课")
        above(add)
        scrollToEnd()
        above(ui.onNodeWithText("点空白处加课", substring = true), add.fetchSemanticsNode().boundsInRoot.top)
        tab("学习").performClick()
        scrollToEnd()
        above(ui.onNodeWithContentDescription("课程26"))
        tab("校园").performClick()
        val last = ui.onNodeWithText("放假与调休")
        scrollToEnd()
        above(last)
        last.performTouchInput { click() }
        ui.onNode(isDialog()).assertExists()
    }

    @Test fun keyboardReplacesDockAndRestoresWindowContrastProtection() {
        mount()
        insets(96)
        tab("学习").performClick()
        insets(96, ime = 620)
        ui.onNodeWithContentDescription("扫码").assertDoesNotExist()
        assertTrue(ui.activity.window.isNavigationBarContrastEnforced)
        scrollToEnd()
        val last = ui.onNodeWithContentDescription("课程26").assertIsDisplayed().fetchSemanticsNode().boundsInRoot
        assertEquals(compose.height - 620f - 32f, last.bottom, 2f)
        insets(96)
        ui.onNodeWithContentDescription("扫码").assertIsDisplayed()
        assertFalse(ui.activity.window.isNavigationBarContrastEnforced)
        ui.onNodeWithContentDescription("个人中心").performClick()
        ui.waitForIdle()
        assertTrue(ui.activity.window.isNavigationBarContrastEnforced)
    }

    @Test fun offlineLoginRestoresContrastEvenWhenRouteStaysHome() {
        mount(signedIn = false)
        insets(96)
        tab("学习").performClick()
        assertFalse(ui.activity.window.isNavigationBarContrastEnforced)
        ui.onNodeWithText("登录后签到").performClick()
        // 旧会话清理和 Cookie 写回在 Compose 时钟之外完成，期间仍是加载页。
        val title = ui.onNodeWithText("学校统一身份认证")
        ui.waitUntil("学校统一身份认证标题可见", timeoutMillis = 12_000) { title.isDisplayed() }
        title.assertIsDisplayed()
        assertEquals(Route.Home, app.currentRoute)
        assertTrue(ui.activity.window.isNavigationBarContrastEnforced)
        ui.runOnIdle { ui.activity.onBackPressedDispatcher.onBackPressed() }
        tab("学习").assertIsSelected()
        assertFalse(ui.activity.window.isNavigationBarContrastEnforced)
    }

    @Test @Config(qualifiers = "zh-rCN-w860dp-h400dp-land-xhdpi")
    fun landscapeReservesSideNavigationOnceAndDoesNotAddABottomGap() {
        mount()
        insets(0, side = 96)
        tab("校园").performClick()
        val scan = ui.onNodeWithContentDescription("扫码").assertIsDisplayed().fetchSemanticsNode().boundsInRoot
        assertEquals(compose.height - 20f, scan.bottom, 1f)
        assertEquals((compose.width - 96f) / 2 + 480f - 32f, scan.right, 1f)
        val image = ui.runOnIdle { compose.drawToBitmap() }
        try {
            File(directory, "landscape.png").outputStream().use { image.compress(Bitmap.CompressFormat.PNG, 100, it) }
            val canvas = image.getPixel(2, 2)
            for (y in 0 until image.height step 8) assertEquals(canvas, image.getPixel(image.width - 2, y))
        } finally {
            image.recycle()
        }
        scrollToEnd()
        val last = ui.onNodeWithText("放假与调休").assertIsDisplayed().fetchSemanticsNode().boundsInRoot
        assertTrue(last.bottom < scan.top)
    }
}

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [26, 34])
class LegacyHomeInsetsCampusUiTest {
    @Test @Suppress("DEPRECATION")
    fun homeRestoresTheOriginalNavigationProtection() {
        Robolectric.buildActivity(ComponentActivity::class.java).setup().use { activity ->
            activity.get().enableEdgeToEdge()
            val window = activity.get().window
            val original = window.navigationBarColor
            val restore = window.useHomeNavigationBar()
            assertEquals(Color.TRANSPARENT, window.navigationBarColor)
            if (android.os.Build.VERSION.SDK_INT >= 29) assertFalse(window.isNavigationBarContrastEnforced)
            restore()
            assertEquals(original, window.navigationBarColor)
            if (android.os.Build.VERSION.SDK_INT >= 29) assertTrue(window.isNavigationBarContrastEnforced)
            else assertNotEquals(Color.TRANSPARENT, original)
        }
    }
}
