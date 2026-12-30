package top.nyqking.tronclasslite.ui

import android.graphics.Bitmap
import android.graphics.Color
import androidx.activity.ComponentActivity
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.core.view.drawToBitmap
import java.io.File
import kotlin.math.abs
import org.junit.After
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode
import top.nyqking.tronclasslite.data.*

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], qualifiers = "zh-rCN-w400dp-h860dp-xhdpi")
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class HomeMotionCampusUiTest {
    @get:Rule val ui = createAndroidComposeRule<ComponentActivity>()
    private lateinit var app: AppState
    private fun tab(label: String) = ui.onNode(hasText(label) and
        SemanticsMatcher.expectValue(SemanticsProperties.Role, Role.Tab))

    @After fun dispose() {
        ui.mainClock.autoAdvance = true
        ui.runOnIdle { app.dispose() }
    }

    private fun demo() {
        app = AppState(Store(ui.activity.applicationContext)).apply { booting = false }
        ui.setContent { ClassroomContent(app) }
        ui.waitUntil(10_000) { ui.onAllNodesWithText("学校统一登录").fetchSemanticsNodes().isNotEmpty() }
        ui.onNodeWithContentDescription("更多选项").performClick()
        ui.onNodeWithText("加载演示数据").performClick()
        ui.waitUntil(10_000) { ui.onAllNodesWithText("周").fetchSemanticsNodes().isNotEmpty() }
        ui.runOnIdle { app.user = UserInfo(1, "演示同学") }
        tab("日").assertIsSelected()
    }

    @Test fun studyDragCanReverseAfterCrossingHalfwayAndReturnWithoutChangingTheDate() {
        demo()
        ui.onRoot().performTouchInput { swipeLeft() }
        ui.onNodeWithText("明天").assertIsDisplayed()
        tab("学习").performClick()
        tab("学习").assertIsSelected()
        ui.mainClock.autoAdvance = false
        ui.onRoot().performTouchInput {
            down(Offset(72f, centerY))
            moveBy(Offset(70f, 0f))
            moveBy(Offset(482f, 3f))
        }
        ui.mainClock.advanceTimeBy(208)
        // 保持按下。若在 currentPage 越过半屏时关停父 Pager，已经无法往回拖。
        ui.onRoot().performTouchInput {
            moveBy(Offset(-255f, 0f))
            moveBy(Offset(-275f, 0f))
            advanceEventTime(128)
            up()
        }
        ui.mainClock.autoAdvance = true
        tab("学习").assertIsSelected()
        ui.onRoot().performTouchInput { swipeRight() }
        tab("今天").assertIsSelected()
        ui.onNodeWithText("明天").assertIsDisplayed()
        ui.onRoot().performTouchInput { swipeRight() }
        ui.onNodeWithText("回今天").assertDoesNotExist()
        assertEquals(LiteTab.Today, app.tab)
    }

    @Test fun verticalDiagonalAndDockCancellationDoNotResetCalendarOrOpenScan() {
        demo()
        ui.onRoot().performTouchInput { swipeLeft() }
        ui.onRoot().performTouchInput { swipe(Offset(540f, 1080f), Offset(350f, 320f), 340) }
        val day = tab("今天").fetchSemanticsNode().boundsInRoot.center
        val study = tab("学习").fetchSemanticsNode().boundsInRoot.center
        ui.onRoot().performTouchInput { swipe(day, day + Offset(160f, -500f), 250) }
        ui.onRoot().performTouchInput { down(day); moveTo(study); cancel() }
        ui.onRoot().performTouchInput { down(day); moveTo(study); moveTo(day); up() }
        tab("今天").assertIsSelected()
        ui.onNodeWithText("明天").assertExists()
        tab("周").performClick()
        ui.onRoot().performTouchInput { swipeLeft() }
        tab("周").assertIsSelected()
        ui.onNodeWithText("回本周").assertIsDisplayed()
        ui.onRoot().performTouchInput { swipe(day, study, 250) }
        tab("学习").assertIsSelected()
        ui.onRoot().performTouchInput { swipeRight() }
        tab("周").assertIsSelected()
        ui.onNodeWithText("回本周").assertIsDisplayed()
        ui.onNodeWithContentDescription("手动加课").performClick()
        ui.onRoot().performTouchInput { swipe(Offset(720f, 380f), Offset(40f, 392f), 150) }
        ui.onNodeWithText("添加到课表").assertIsDisplayed()
        ui.onNodeWithContentDescription("扫码").assertDoesNotExist()
        assertEquals(LiteTab.Schedule, app.tab)
        assertEquals(Route.Home, app.currentRoute)
    }

    @Test fun weekBoundaryFlingAndImmediateReversalKeepTheCalendarSelected() {
        demo()
        tab("周").performClick()
        // 演示课表从第 6 周开始，课程持续到第 16 周。
        repeat(10) { ui.onNodeWithContentDescription("下一周").performClick() }
        ui.onNodeWithText("第 16 周").assertExists()
        ui.onRoot().performTouchInput { swipeLeft() }
        tab("今天").assertIsSelected()
        ui.onNodeWithText("第 16 周").assertExists()
        ui.onRoot().performTouchInput { swipeRight() }
        ui.onNodeWithText("第 15 周").assertExists()
        ui.mainClock.autoAdvance = false
        ui.onRoot().performTouchInput { swipeRight() }
        ui.mainClock.advanceTimeBy(48)
        ui.onRoot().performTouchInput { swipeLeft() }
        ui.mainClock.autoAdvance = true
        tab("周").assertIsSelected()
        tab("今天").assertIsSelected()
        assertEquals(LiteTab.Schedule, app.tab)
    }

    @Test fun compactStudyGridUsesAllFourCoursePatternsInBothThemes() {
        val names = listOf("工程光学", "机械制图", "程序设计基础", "大学物理")
        val staff = listOf("陈老师", "赵老师", "张老师", "许老师")
        val courses = names.mapIndexed { i, name ->
            val id = (1L..200L).first { courseMotif(it) == i }
            Course(id, name, name, instructors = listOf(staff[i]))
        }
        app = AppState(Store(ui.activity.applicationContext), HomeSnapshot(courses = courses)).apply {
            booting = false
            user = UserInfo(1, "演示同学")
            tab = LiteTab.Tasks
        }
        ui.setContent { ClassroomContent(app) }
        ui.waitUntil(10_000) { ui.onAllNodesWithText("方块").fetchSemanticsNodes().isNotEmpty() }
        val directory = File(checkNotNull(System.getProperty("campus.artifacts"))).apply { mkdirs() }
        for (theme in listOf("light", "dark")) {
            ui.runOnIdle { app.themeMode = theme }
            ui.onNodeWithText("方块").assertIsSelected()
            val image = ui.runOnIdle { ui.activity.window.decorView.drawToBitmap() }
            try {
                File(directory, "study-grid-$theme.png").outputStream().use { image.compress(Bitmap.CompressFormat.PNG, 100, it) }
                for (course in courses) {
                    val bounds = ui.onNodeWithContentDescription(course.name).assertIsDisplayed().fetchSemanticsNode().boundsInRoot
                    val spec = CourseToneSpecs[app.courseTones.slot(course.id)]
                    val base = (if (theme == "dark") spec.dark else spec.light).wash1.toArgb()
                    // 空白右下角只包含纹样，不取标题、教师名、圆角或边框。
                    var accents = 0
                    for (x in (bounds.left + bounds.width * .48f).toInt() until bounds.right.toInt() - 18)
                        for (y in (bounds.top + bounds.height * .66f).toInt() until bounds.bottom.toInt() - 18) {
                            val pixel = image.getPixel(x, y)
                            val delta = maxOf(abs(Color.red(pixel) - Color.red(base)),
                                abs(Color.green(pixel) - Color.green(base)), abs(Color.blue(pixel) - Color.blue(base)))
                            if (delta in 5..60) accents++
                        }
                    assertTrue("$theme ${course.name}: $accents decorated pixels", accents > 20)
                }
            } finally {
                image.recycle()
            }
        }
        ui.onNodeWithText("列表").performClick()
        ui.onNodeWithText("列表").assertIsSelected()
        courses.forEach { ui.onNodeWithText(it.name).assertIsDisplayed() }
    }
}
