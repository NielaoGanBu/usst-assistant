package top.nyqking.tronclasslite.ui

import android.graphics.Bitmap
import androidx.activity.ComponentActivity
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsOff
import androidx.compose.ui.test.assertIsOn
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.core.view.drawToBitmap
import java.io.File
import kotlin.coroutines.Continuation
import kotlin.coroutines.resume
import kotlin.coroutines.suspendCoroutine
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode
import top.nyqking.tronclasslite.data.AppUpdateInfo
import top.nyqking.tronclasslite.data.Store
import top.nyqking.tronclasslite.data.UpdateCheckResult

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], qualifiers = "zh-rCN-w400dp-h860dp-xhdpi")
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class UpdateCampusUiTest {
    @get:Rule val ui = createAndroidComposeRule<ComponentActivity>()
    private val preview = AppUpdateInfo(330, "3.2.3-preview.330", "https://example.test/app.apk", prerelease = true)
    private val current = UpdateCheckResult.UpToDate("3.2.2", 329)

    @Test fun aboutOptInPersistsAndManualAndStartupChecksRespectTheSameChannel() {
        val context = ui.activity.applicationContext
        val store = Store(context)
        assertFalse(store.receivePreviews)
        store.ignoredUpdateVersion = preview.versionName
        val calls = mutableListOf<Boolean>()
        val app = AppState(store) { source, enabled ->
            assertEquals(Store.DEFAULT_UPDATE_URL, source)
            calls += enabled
            if (enabled) UpdateCheckResult.Available(preview) else current
        }.apply { booting = false }
        try {
            ui.setContent { ClassroomContent(app) }
            fun await(text: String) = ui.waitUntil(12_000) { ui.onAllNodesWithText(text).fetchSemanticsNodes().isNotEmpty() }
            await("学校统一登录")
            ui.onNodeWithContentDescription("更多选项").performClick()
            ui.onNodeWithText("加载演示数据").performClick()
            await("周")
            ui.onNodeWithContentDescription("个人中心").performClick()
            ui.onNodeWithText("关于上理助手").performScrollTo().performClick()
            val toggle = ui.onNode(hasText("接收测试版") and
                SemanticsMatcher.expectValue(SemanticsProperties.Role, Role.Switch) and
                hasText("测试版可能不稳定。关闭后不降级", substring = true))
            toggle.performScrollTo().assertIsDisplayed().assertIsOff()
            capture("channel-off")
            ui.onNodeWithText("检查最新版").performClick()
            ui.runOnIdle { assertEquals(listOf(false), calls) }
            toggle.performClick().assertIsOn()
            ui.runOnIdle {
                assertTrue(Store(context).receivePreviews)
                assertEquals(preview, app.availableUpdate)
                assertFalse(app.showUpdateSheet)
                app.themeMode = "dark"
            }
            ui.onNodeWithText("发现测试版 v${preview.versionName}").assertIsDisplayed()
            capture("channel-on")
            ui.onNodeWithText("升级 v${preview.versionName}").performClick()
            ui.onNodeWithText("测试版").assertIsDisplayed()
            ui.onNodeWithText("测试版可能不稳定。安装后", substring = true).assertIsDisplayed()
            ui.onNodeWithText("跳过此版本").performClick()
            toggle.performClick().assertIsOff()
            ui.runOnIdle {
                assertFalse(Store(context).receivePreviews)
                assertNull(app.availableUpdate)
                assertFalse(app.showUpdateSheet)
                assertEquals(listOf(false, true, false), calls)
            }
            ui.onNodeWithText("有新版").assertDoesNotExist()
        } finally {
            ui.runOnIdle { app.dispose() }
        }
    }

    @Test fun lateResultsNeverRestorePreviewOrResetAnInFlightStableOrCustomRequest() {
        val context = ui.activity.applicationContext
        val store = Store(context)
        store.receivePreviews = true
        val requests = mutableListOf<Pair<String, Boolean>>()
        val pending = mutableListOf<Continuation<UpdateCheckResult>>()
        val app = AppState(Store(context)) { url, enabled ->
            requests += url to enabled
            // Deliberately non-cancellable so a late response exercises the generation guard too.
            suspendCoroutine { pending += it }
        }
        val custom = "https://example.test/alternate.json"
        ui.runOnIdle {
            try {
                app.checkUpdate(silent = true)
                pending.single().resume(UpdateCheckResult.Available(preview))
                assertTrue(app.showUpdateSheet)
                app.checkUpdate()
                app.changePreviewPreference(false)
                assertFalse(app.showUpdateSheet)
                assertNull(app.availableUpdate)
                assertNull(app.lastUpdateStatus)
                pending[1].resume(UpdateCheckResult.Available(preview))
                assertTrue(app.checkingUpdate)
                assertNull(app.availableUpdate)
                app.updateSourceUrl(custom)
                app.checkUpdate()
                pending[2].resume(UpdateCheckResult.Failed("过期请求"))
                assertTrue(app.checkingUpdate)
                assertNull(app.notice)
                pending[3].resume(current)
                assertFalse(app.checkingUpdate)
                assertEquals("已是最新版 v3.2.2", app.lastUpdateStatus)
                assertEquals(custom, Store(context).updateUrl)
                assertEquals(listOf(Store.DEFAULT_UPDATE_URL to true, Store.DEFAULT_UPDATE_URL to true,
                    Store.DEFAULT_UPDATE_URL to false, custom to false), requests)
            } finally {
                app.dispose()
            }
        }
    }

    private fun capture(name: String) {
        val path = File(System.getProperty("campus.artifacts"), "$name.png")
        path.parentFile?.mkdirs()
        val bitmap = ui.runOnIdle { ui.activity.window.decorView.drawToBitmap() }
        path.outputStream().use { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) }
    }
}
