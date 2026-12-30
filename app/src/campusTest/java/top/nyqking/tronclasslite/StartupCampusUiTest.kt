package top.nyqking.tronclasslite

import android.app.Application
import android.content.Context
import android.content.SharedPreferences
import android.os.Looper
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsSelected
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.junit4.createEmptyComposeRule
import androidx.compose.ui.test.onAllNodesWithContentDescription
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.test.core.app.ActivityScenario
import androidx.test.core.app.ApplicationProvider
import java.io.File
import java.util.concurrent.CopyOnWriteArrayList
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode
import top.nyqking.kb.ScheduleApi
import top.nyqking.kb.ScheduleNavigation
import top.nyqking.kb.ScheduleStore
import top.nyqking.tronclasslite.data.Store
import top.nyqking.tronclasslite.ui.AppState

/** Exercise the real ComponentActivity, including the asynchronous local bootstrap and lifecycle. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], qualifiers = "zh-rCN-w360dp-h800dp-xhdpi")
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class StartupCampusUiTest {
    @get:Rule val ui = createAndroidComposeRule<MainActivity>()

    @Test fun firstInstallReachesWelcomeThenRecreationRestoresLocalScheduleWithoutAccount() {
        fun await(text: String) = ui.waitUntil(15_000) { ui.onAllNodesWithText(text).fetchSemanticsNodes().isNotEmpty() }
        await("学校统一登录")
        ui.onNodeWithText("正在连接学校…").assertDoesNotExist()
        ui.onNodeWithContentDescription("更多选项").performClick()
        ui.onNodeWithText("加载演示数据").performClick()
        await("周")
        ui.onNodeWithText("周").performClick()
        ui.onNodeWithContentDescription("手动加课").assertIsDisplayed()
        ui.activityRule.scenario.recreate()
        ui.waitUntil(15_000) {
            ui.onAllNodesWithText("周").fetchSemanticsNodes().isNotEmpty()
        }
        ui.onNodeWithContentDescription("手动加课").assertIsDisplayed()
        ui.onNodeWithText("学校统一登录").assertDoesNotExist()
        val restored = Store(ui.activity)
        assertNull(runBlocking { restored.expectedUser() })
    }

    @Test fun startupDirectoriesAndPreferencesAreOpenedOffTheMainLooper() {
        val calls = CopyOnWriteArrayList<Pair<String, Boolean>>()
        val app = ui.activity.applicationContext
        val ctx = object : Application() {
            init { attachBaseContext(app) }
            override fun getApplicationContext(): Context = this
            private fun record(key: String) { calls += key to (Looper.myLooper() == Looper.getMainLooper()) }
            override fun getFilesDir(): File { record("files"); return super.getFilesDir() }
            override fun getCacheDir(): File { record("cache"); return super.getCacheDir() }
            override fun getSharedPreferences(name: String, mode: Int): SharedPreferences {
                record(name)
                return super.getSharedPreferences(name, mode)
            }
        }
        val old = Store(app)
        old.themeMode = "oled"
        val loaded = runBlocking { openLocalStore(ctx) }
        ui.runOnIdle {
            val state = AppState(loaded)
            try {
                assertEquals("oled", state.themeMode)
            } finally {
                state.dispose()
            }
        }
        assertTrue(calls.toString(), calls.map { it.first }.containsAll(listOf("files", "cache", "tronclass_lite_store", "course_tone")))
        assertTrue(calls.toString(), calls.none { it.second })
    }
}

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], qualifiers = "zh-rCN-w360dp-h800dp-xhdpi")
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class WidgetStartupCampusUiTest {
    @get:Rule val ui = createEmptyComposeRule()

    @Test fun widgetStartsOnCachedWeekThenRecreationDoesNotReplayConsumedWeek() {
        val app = ApplicationProvider.getApplicationContext<Application>()
        ScheduleStore.save(app, ScheduleApi.demo(app), "")
        ActivityScenario.launch<MainActivity>(ScheduleNavigation.intent(app, week = true)).use { scenario ->
            ui.waitUntil(15_000) {
                ui.onAllNodesWithContentDescription("手动加课").fetchSemanticsNodes().isNotEmpty()
            }
            ui.onNodeWithContentDescription("手动加课").assertIsDisplayed()
            val tabRole = SemanticsMatcher.expectValue(SemanticsProperties.Role, Role.Tab)
            ui.onNode(hasText("周") and tabRole).assertIsSelected()
            ui.onNode(hasText("日") and tabRole).performClick()
            ui.onNodeWithContentDescription("手动加课").assertDoesNotExist()
            scenario.recreate()
            ui.waitUntil(15_000) { ui.onAllNodesWithText("周").fetchSemanticsNodes().isNotEmpty() }
            ui.onNode(hasText("日") and tabRole).assertIsDisplayed().assertIsSelected()
            ui.onNodeWithContentDescription("手动加课").assertDoesNotExist()
        }
    }
}
