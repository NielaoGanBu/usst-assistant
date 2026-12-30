package top.nyqking.kb.ui

import android.content.Context
import android.content.ContextWrapper
import android.content.SharedPreferences
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Paint
import android.os.Looper
import androidx.activity.ComponentActivity
import androidx.activity.ComponentDialog
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.unit.dp
import java.io.File
import java.lang.management.ManagementFactory
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode
import org.robolectric.shadows.ShadowDialog
import top.nyqking.kb.Schedule
import top.nyqking.kb.ScheduleApi
import top.nyqking.kb.ScheduleStore

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], qualifiers = "zh-rCN-w400dp-h740dp-xhdpi")
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class CourseDetailMotionCampusUiTest {
    @get:Rule val ui = createAndroidComposeRule<ComponentActivity>()
    private val output = File(checkNotNull(System.getProperty("campus.artifacts"))).apply { mkdirs() }

    private class RecordingContext(base: Context) : ContextWrapper(base) {
        val storageOnMain = CopyOnWriteArrayList<Boolean>()
        val refreshes = CopyOnWriteArrayList<String>()
        @Volatile var beforeStorage: (() -> Unit)? = null
        override fun getApplicationContext(): Context = this
        override fun getNoBackupFilesDir(): File {
            storageOnMain += Looper.myLooper() == Looper.getMainLooper()
            beforeStorage?.invoke()
            return super.getNoBackupFilesDir()
        }
        override fun getSharedPreferences(name: String?, mode: Int): SharedPreferences {
            if (name == "class_reminders" || name == "calendar_export") refreshes += name
            return super.getSharedPreferences(name, mode)
        }
    }

    private fun week(mounted: () -> Boolean = { true }, onToast: (String) -> Unit = {}): RecordingContext {
        ScheduleStore.save(ui.activity, ScheduleApi.demo(ui.activity), "")
        val context = RecordingContext(ui.activity)
        ui.setContent {
            if (!mounted()) return@setContent
            CompositionLocalProvider(LocalContext provides context) {
                ScheduleHost(
                    enabled = true, relayDigest = "", relayHost = "", relayIp = "", classroomProfile = null,
                    offlineRestore = false, showingHome = true, allowSharePreview = true,
                    showingWeek = true, showingCampus = false, dark = false, themeMode = "light",
                    onTheme = {}, requestedShare = null, onConsumeShare = {}, appVersion = "test",
                    onShowToast = onToast, onLogout = {}, onNavigateWeek = {}, resumeCount = 0,
                    foreground = true, classroomSummary = {}, classroomCourse = { null },
                ) { if (it.ready) it.week(0.dp) }
            }
        }
        ui.waitUntil(12_000) { ui.onNodeWithText("大学物理").isDisplayed() }
        context.storageOnMain.clear()
        return context
    }

    // 只计与弹层等宽或更宽的阴影蒙版，忽略图标、文字和小按钮。仅保留最近一张的引用。
    private class Probe(image: Bitmap) : Canvas(image) {
        var draws = 0
        var builds = 0
        var bytes = 0L
        private var last: Bitmap? = null
        val maskHeight get() = checkNotNull(last).height
        override fun drawBitmap(bitmap: Bitmap, left: Float, top: Float, paint: Paint?) {
            if (bitmap.config == Bitmap.Config.ALPHA_8 && bitmap.width >= width) {
                draws++
                if (bitmap !== last) {
                    last = bitmap
                    builds++
                    bytes += bitmap.allocationByteCount
                }
            }
            super.drawBitmap(bitmap, left, top, paint)
        }
    }

    @OptIn(ExperimentalMaterial3Api::class)
    @Test fun translucentSheetKeepsTheFullShadowAndRebuildsOnlyWhenResized() {
        var height by mutableIntStateOf(240)
        var opaque by mutableStateOf(false)
        ui.setContent {
            CampusModalBottomSheet(
                onDismissRequest = {},
                containerColor = Color.Black.copy(alpha = if (opaque) 1f else 0.8f),
            ) { Spacer(Modifier.fillMaxWidth().height(height.dp)) }
        }
        val image = Bitmap.createBitmap(800, 1480, Bitmap.Config.ARGB_8888)
        val probe = Probe(image)
        fun measure() = ui.runOnIdle {
            val view = checkNotNull(ShadowDialog.getLatestDialog().window).decorView
            repeat(3) { view.draw(probe) }
            probe.maskHeight
        }
        try {
            val initial = measure()
            assertTrue(initial >= 480)
            ui.runOnIdle { height += 100 }
            assertEquals(initial + 200, measure())
            assertEquals(2, probe.builds)
            ui.runOnIdle { opaque = true }
            assertTrue(measure() < initial)
            assertEquals(3, probe.builds)
        } finally {
            image.recycle()
        }
    }

    @Test fun weekDetailReusesShadowDuringMotionAndScrolling() {
        val context = week()
        val image = Bitmap.createBitmap(800, 1480, Bitmap.Config.ARGB_8888)
        val canvas = Probe(image)
        val cpu = ManagementFactory.getThreadMXBean()
        val log = mutableListOf("phase,frame,draws,builds,bytes,cpu_ns")
        fun sample(phase: String, count: Int) {
            repeat(count) { index ->
                ui.mainClock.advanceTimeByFrame()
                ui.runOnIdle {
                    val dialog = ShadowDialog.getLatestDialog()
                    if (dialog == null || !dialog.isShowing) return@runOnIdle
                    val view = checkNotNull(dialog.window).decorView
                    image.eraseColor(android.graphics.Color.WHITE)
                    val start = cpu.currentThreadCpuTime
                    view.draw(canvas)
                    val elapsed = cpu.currentThreadCpuTime - start
                    log += "$phase,$index,${canvas.draws},${canvas.builds},${canvas.bytes},$elapsed"
                    if (index == 7 || index == count - 1) {
                        File(output, "detail-$phase-$index.png").outputStream().use {
                            image.compress(Bitmap.CompressFormat.PNG, 100, it)
                        }
                    }
                }
            }
        }
        ui.mainClock.autoAdvance = false
        try {
            ui.onNodeWithText("大学物理").performClick()
            sample("open", 36)
            val mark = ui.onNodeWithText("设为「不得翘课」").assertIsDisplayed()
            ui.onNodeWithText("课程轻档案与进度").assertExists()
            val restingTop = mark.fetchSemanticsNode().boundsInRoot.top
            ui.mainClock.autoAdvance = true
            ui.waitForIdle()
            mark.performTouchInput {
                down(center)
                repeat(8) { moveBy(Offset(0f, 24f)) }
            }
            ui.waitForIdle()
            ui.mainClock.autoAdvance = false
            sample("drag", 2)
            assertTrue(mark.fetchSemanticsNode().boundsInRoot.top > restingTop + 60f)
            mark.performTouchInput { cancel() }
            sample("rebound", 32)
            assertEquals(restingTop, mark.fetchSemanticsNode().boundsInRoot.top, 1f)
            mark.performClick()
            sample("edit", 32)
            ui.onNodeWithText("这门课每一节").performClick()
            sample("switch", 28)
            val edit = ui.onNodeWithText("不得翘课设置")
            val editTop = edit.fetchSemanticsNode().boundsInRoot.top
            val notes = ui.onNodeWithText("记备忘").assertIsNotDisplayed()
            ui.onNodeWithText("教师").performTouchInput {
                swipe(center, center - Offset(0f, 480f), 350)
            }
            sample("scroll", 12)
            notes.assertIsDisplayed()
            assertTrue(edit.fetchSemanticsNode().boundsInRoot.top < editTop - 80f)
            ui.mainClock.autoAdvance = true
            ui.waitForIdle()
            ui.mainClock.autoAdvance = false
            ui.onNodeWithText("取消").assertIsDisplayed().performClick()
            sample("collapse", 32)
            ui.runOnIdle { (ShadowDialog.getLatestDialog() as ComponentDialog).onBackPressedDispatcher.onBackPressed() }
            sample("close", 32)
            ui.onNode(isDialog()).assertDoesNotExist()
            assertFalse(context.storageOnMain.contains(true))
            assertTrue("Mask draws: ${canvas.draws}", canvas.draws > 60)
            assertTrue("Rebuilt ${canvas.builds} masks / ${canvas.draws} draws", canvas.builds <= 3)
        } finally {
            ui.mainClock.autoAdvance = true
            File(output, "detail-trace.csv").writeText(log.joinToString("\n"))
            image.recycle()
        }
    }

    @Test fun segmentedControlDoesNotRecomposeOptionsEverySpringFrame() {
        var reads = 0
        val options = object : AbstractList<String>() {
            override val size: Int get() { reads++; return 2 }
            override fun get(index: Int): String {
                return if (index == 0) "只这一节" else "这门课每一节"
            }
        }
        var choice by mutableIntStateOf(0)
        ui.setContent {
            KbTheme(darkTheme = false) {
                JellySegmentedControl(options, choice, { choice = it }, dangerActive = true)
            }
        }
        ui.mainClock.autoAdvance = false
        try {
            ui.onNodeWithText("这门课每一节").performClick()
            ui.mainClock.advanceTimeBy(64)
            ui.waitForIdle()
            assertEquals(1, choice)
            val before = reads
            var changedFrames = 0
            repeat(32) {
                val previous = reads
                ui.mainClock.advanceTimeByFrame()
                ui.waitForIdle()
                if (reads != previous) changedFrames++
            }
            File(output, "detail-option-reads.txt").writeText("before=$before reads=${reads - before} frames=$changedFrames")
            // 允许选中项本身更新一次，其余弹簧帧只需改图层。
            assertTrue("Option reads changed in $changedFrames frames", changedFrames <= 1)
        } finally {
            ui.mainClock.autoAdvance = true
        }
    }

    @Test fun confirmedMarkRefreshesRemindersAndCalendarEvenIfTheHostLeavesDuringStorage() {
        var mounted by mutableStateOf(true)
        val context = week(mounted = { mounted })
        ui.onNodeWithText("大学物理").performClick()
        ui.onNodeWithText("设为「不得翘课」").performClick()
        ui.onNodeWithText("这门课每一节").performClick()
        val entered = CountDownLatch(1)
        val resume = CountDownLatch(1)
        context.beforeStorage = {
            entered.countDown()
            check(resume.await(10, TimeUnit.SECONDS))
        }
        try {
            ui.onNodeWithText("保存").performClick()
            ui.waitUntil("保存进入存储线程", 5_000) { entered.count == 0L }
            ui.runOnIdle { mounted = false }
            ui.onNode(isDialog()).assertDoesNotExist()
            context.refreshes.clear()
        } finally {
            context.beforeStorage = null
            resume.countDown()
        }
        ui.waitUntil("已落盘标记触发提醒与日历刷新", 10_000) {
            context.refreshes.containsAll(listOf("class_reminders", "calendar_export"))
        }
        val schedule = checkNotNull(ScheduleStore.load(context))
        val course = schedule.courses.first { it.name == "大学物理" }
        assertEquals(false, schedule.markFor(course, 6)?.single)
    }

    @Test fun aDifferentTermCannotReceiveEditsEvenWithTheSameAccountTimestampAndCalendar() {
        val original = ScheduleStore.save(ui.activity, ScheduleApi.demo(ui.activity), "")
        val replacement = JSONObject(original.payload.toString())
        replacement.getJSONObject("data").getJSONObject("term").put("xqm", "12")
        ScheduleStore.clear(ui.activity)
        val next = ScheduleStore.restoreRaw(ui.activity, replacement)
        assertEquals(original.savedAt, next.savedAt)
        assertEquals(original.schedule.dateOf(1, 1), next.schedule.dateOf(1, 1))
        assertThrows(IllegalStateException::class.java) {
            ScheduleStore.saveNote(ui.activity, "大学物理", Schedule.CourseNote(memo = "旧学期"), original)
        }
        assertNull(ScheduleStore.read(ui.activity)?.schedule?.noteFor("大学物理"))
    }

    @Test fun aReplacedScheduleRejectsPendingEditsWithoutLosingTheDraft() {
        val messages = CopyOnWriteArrayList<String>()
        week { messages += it }
        val original = checkNotNull(ScheduleStore.read(ui.activity))
        ui.onNodeWithText("大学物理").performClick()
        ui.onNodeWithText("设为「不得翘课」").performClick()
        ui.onNode(hasSetTextAction()).performTextInput("旧账号的理由")
        ScheduleStore.clear(ui.activity)
        val other = ScheduleStore.save(ui.activity, ScheduleApi.demo(ui.activity), "new-owner")
        ui.onNodeWithText("保存").performClick()
        ui.waitUntil("拒绝过期标记", 10_000) { messages.contains("没能保存标记，请重试。") }
        ui.onNodeWithText("旧账号的理由").assertIsDisplayed()
        ui.onNodeWithText("不得翘课设置").assertIsDisplayed()
        assertThrows(IllegalStateException::class.java) {
            ScheduleStore.saveNote(ui.activity, "大学物理", Schedule.CourseNote(memo = "旧账号"), original)
        }
        val result = checkNotNull(ScheduleStore.read(ui.activity))
        assertEquals(other.username, result.username)
        assertNull(result.schedule.noteFor("大学物理"))
        assertNull(result.schedule.markFor(result.schedule.courses.first { it.name == "大学物理" }, 6))
    }

    @Test fun markingAndSavingCourseNotesKeepStorageOffTheUiThread() {
        val context = week()
        ui.onNodeWithText("大学物理").performClick()
        ui.onNodeWithText("设为「不得翘课」").performClick()
        ui.onNodeWithText("这门课每一节").performClick()
        ui.onNode(hasSetTextAction()).performTextInput("随堂测验")
        ui.onNodeWithText("保存").performClick()
        ui.waitUntil("已保存整门课的强提醒", 10_000) { ui.onNodeWithText("修改").isDisplayed() }
        ui.onNodeWithText("随堂测验").assertIsDisplayed()
        ui.onNodeWithText("这门课每一节").assertIsDisplayed()
        ui.onNodeWithText("修改").performClick()
        ui.onNodeWithText("取消").performClick()
        ui.onNodeWithText("随堂测验").assertIsDisplayed()
        ui.onNodeWithText("取消标记").performClick()
        ui.waitUntil("已取消标记", 10_000) { ui.onNodeWithText("设为「不得翘课」").isDisplayed() }
        ui.onNodeWithText("记备忘").performScrollTo().performClick()
        ui.onAllNodes(hasSetTextAction())[0].performTextInput("平时40%")
        ui.onNodeWithText("保存档案").performScrollTo().performClick()
        ui.waitUntil("课程档案保存完成", 10_000) {
            ui.onAllNodesWithText("考核比例：平时40%").fetchSemanticsNodes().isNotEmpty()
        }
        ui.onNodeWithText("考核比例：平时40%").performScrollTo().assertIsDisplayed()
        val calls = context.storageOnMain.toList()
        File(output, "detail-storage.txt").writeText("main=${calls.count { it }} background=${calls.count { !it }}")
        assertTrue(calls.toString(), calls.size >= 6)
        assertFalse(calls.toString(), calls.contains(true))
    }
}
