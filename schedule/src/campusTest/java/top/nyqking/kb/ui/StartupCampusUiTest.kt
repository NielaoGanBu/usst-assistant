package top.nyqking.kb.ui

import android.content.Context
import android.content.ContextWrapper
import android.content.SharedPreferences
import android.os.Looper
import androidx.activity.ComponentActivity
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.MutableIntState
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onAllNodesWithText
import java.io.File
import java.time.Clock
import java.time.LocalDate
import java.time.LocalTime
import java.time.ZonedDateTime
import java.util.concurrent.CopyOnWriteArrayList
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import top.nyqking.kb.Agenda
import top.nyqking.kb.AgendaItem
import top.nyqking.kb.AppearanceSettings
import top.nyqking.kb.AppearanceStore
import top.nyqking.kb.ScheduleApi
import top.nyqking.kb.ScheduleStore
import top.nyqking.kb.ThemeMode

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], qualifiers = "zh-rCN-w360dp-h800dp-xhdpi")
class StartupCampusUiTest {
    @get:Rule val ui = createAndroidComposeRule<ComponentActivity>()
    private class RecordingContext(base: Context) : ContextWrapper(base) {
        val calls = CopyOnWriteArrayList<Pair<String, Boolean>>()
        private fun record(key: String) { calls += key to (Looper.myLooper() == Looper.getMainLooper()) }
        override fun getApplicationContext(): Context = this
        override fun getFilesDir(): File { record("files"); return super.getFilesDir() }
        override fun getNoBackupFilesDir(): File { record("schedule"); return super.getNoBackupFilesDir() }
        override fun getSharedPreferences(name: String, mode: Int): SharedPreferences {
            record(name)
            return super.getSharedPreferences(name, mode)
        }
        override fun getSystemService(name: String): Any? {
            if (name == APPWIDGET_SERVICE) record("widgets")
            return super.getSystemService(name)
        }
    }

    @Test fun localSnapshotRestoresPaletteAgendaAndCachedTimetableOffMain() {
        val app = ui.activity.applicationContext
        val palette = AppearanceSettings(themeMode = ThemeMode.DARK, courseColors = mapOf("大学物理" to 2))
        AppearanceStore.save(app, palette)
        val item = AgendaItem(kind = AgendaItem.Kind.TASK, title = "课程设计", date = LocalDate.now(), start = LocalTime.NOON)
        Agenda.upsert(app, item)
        val initial = ScheduleStore.save(app, ScheduleApi.demo(app), "")
        val context = RecordingContext(app)
        val snapshot = runBlocking { readLocalSchedule(context) }
        assertEquals(initial.savedAt, snapshot.saved?.savedAt)
        assertEquals(initial.schedule.courses, snapshot.saved?.schedule?.courses)
        assertEquals(palette, snapshot.appearance)
        assertEquals(listOf(item), snapshot.agenda)
        assertTrue(context.calls.toString(), context.calls.none { it.second })
    }

    private fun showHost(
        context: Context,
        resume: MutableIntState,
        clock: Clock? = null,
        content: @Composable (SchedulePages) -> Unit,
    ) {
        ui.setContent {
            CompositionLocalProvider(LocalContext provides context) {
                ScheduleHost(
                    enabled = true, relayDigest = "", relayHost = "", relayIp = "", classroomProfile = null,
                    offlineRestore = false, showingHome = true, allowSharePreview = true,
                    showingWeek = false, showingCampus = false, dark = false, themeMode = "auto",
                    onTheme = {}, requestedShare = null, onConsumeShare = {}, appVersion = "test",
                    onShowToast = {}, onLogout = {}, onNavigateWeek = {}, resumeCount = resume.intValue,
                    foreground = true, classroomSummary = {}, classroomCourse = { null },
                    clock = clock, content = content,
                )
            }
        }
    }

    @Test fun cachedScheduleChecksWidgetHealthOffMainAndSuppliesTheSameUpcomingClasses() {
        val app = ui.activity.applicationContext
        val saved = ScheduleStore.save(app, ScheduleApi.demo(app), "")
        val now = ZonedDateTime.now().with(LocalTime.NOON)
        val expected = saved.schedule.slotsBetween(now.toInstant(), now.plusDays(14).toInstant())
        assertTrue(expected.isNotEmpty())
        val context = RecordingContext(ui.activity)
        // 不触发 onAppStart，单独观测个人中心摘要的后台体检。
        showHost(context, mutableIntStateOf(0), Clock.fixed(now.toInstant(), now.zone)) { pages ->
            if (pages.ready && pages.nextClasses == expected) Text("schedule-ready")
        }
        ui.waitUntil(15_000) {
            ui.onAllNodesWithText("schedule-ready").fetchSemanticsNodes().isNotEmpty() &&
                context.calls.any { it.first == "widgets" }
        }
        assertTrue(context.calls.toString(), context.calls.none { it.second && it.first in setOf("widgets", "keep_alive") })
    }

    @Test fun firstForegroundReadsAgendaOnceAndLaterResumesRereadWithoutWidgetQueriesAtWelcome() {
        val context = RecordingContext(ui.activity)
        val resume = mutableIntStateOf(0)
        showHost(context, resume) { if (it.ready) Text("ready") }
        fun count(key: String) = context.calls.count { it.first == key }
        ui.waitUntil(15_000) { ui.onAllNodesWithText("ready").fetchSemanticsNodes().isNotEmpty() }
        fun resumeAndAwaitReconciliation() {
            val checks = count("calendar_export")
            ui.runOnIdle { resume.intValue++ }
            // 先让 Robolectric 应用重组并派发新的 LaunchedEffect，再观察 IO 线程的记录。
            ui.waitForIdle()
            ui.waitUntil(15_000) {
                ui.onAllNodesWithText("ready").fetchSemanticsNodes().isNotEmpty() && count("calendar_export") > checks
            }
        }
        resumeAndAwaitReconciliation()
        assertEquals(context.calls.toString(), 1, count("files"))
        assertEquals(0, count("widgets"))
        resumeAndAwaitReconciliation()
        assertEquals(context.calls.toString(), 2, count("files"))
        assertTrue(context.calls.toString(), context.calls.none { it.second && it.first in setOf("files", "appearance", "schedule", "widgets", "class_reminders", "calendar_export", "widget_health") })
    }
}
