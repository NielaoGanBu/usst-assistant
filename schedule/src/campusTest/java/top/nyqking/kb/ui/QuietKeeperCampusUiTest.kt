package top.nyqking.kb.ui

import android.content.ComponentName
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.provider.Settings
import androidx.activity.ComponentActivity
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.unit.dp
import androidx.core.view.drawToBitmap
import java.io.File
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode
import org.robolectric.shadows.ShadowDialog
import top.nyqking.kb.KeepAlive
import top.nyqking.kb.QuietKeeper
import top.nyqking.kb.ShizukuGuard
import top.nyqking.kb.ShizukuGuard.State

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], qualifiers = "zh-rCN-w400dp-h860dp-xhdpi")
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class QuietKeeperCampusUiTest {
    @get:Rule val ui = createAndroidComposeRule<ComponentActivity>()
    private val app get() = ui.activity.applicationContext
    private var state by mutableStateOf(State.MISSING)
    private var on by mutableStateOf(false)
    private var busy by mutableStateOf(false)

    private fun capture(name: String, dialog: Boolean = false) {
        val file = File(System.getProperty("campus.artifacts"), "$name.png")
        file.parentFile?.mkdirs()
        ui.waitForIdle()
        val bitmap = ui.runOnIdle {
            val window = if (dialog) checkNotNull(ShadowDialog.getLatestDialog().window) else ui.activity.window
            window.decorView.drawToBitmap()
        }
        file.outputStream().use { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) }
    }

    @Test fun eachStateOffersItsOwnNextStep() {
        var turnedOn = 0
        var turnedOff = 0
        ui.setContent {
            KbTheme {
                Column(Modifier.fillMaxSize().padding(20.dp)) {
                    QuietKeeperCard(state, on, busy, { turnedOn++ }, { turnedOff++ })
                }
            }
        }
        for ((next, label) in listOf(
            State.MISSING to "了解", State.STOPPED to "打开", State.OUTDATED to "打开",
            State.UNAUTHORIZED to "授权并开启", State.READY to "开启",
        )) {
            ui.runOnIdle { state = next; turnedOn = 0 }
            ui.onNodeWithText("不读取任何通知", substring = true).assertExists()
            ui.onNodeWithText(label).performClick()
            assertEquals(1, turnedOn)
        }
        ui.runOnIdle { busy = true; turnedOn = 0 }
        ui.onNodeWithText("处理中").performClick()
        assertEquals(0, turnedOn)
        // 授权之后与 Shizuku 是否还在无关
        ui.runOnIdle { busy = false; state = State.MISSING; on = true }
        ui.onNodeWithText("关闭").performClick()
        assertEquals(1, turnedOff)
    }

    @Test fun cardStatesAreReadable() {
        ui.setContent {
            KbTheme {
                Column(
                    Modifier.fillMaxSize().background(LocalKbColors.current.surface).padding(20.dp),
                    verticalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    QuietKeeperCard(State.STOPPED, false, false, {}, {})
                    QuietKeeperCard(State.UNAUTHORIZED, false, false, {}, {})
                    QuietKeeperCard(State.READY, false, true, {}, {})
                    QuietKeeperCard(State.MISSING, true, false, {}, {})
                }
            }
        }
        capture("quiet-states")
    }

    @Test fun theSheetWorksWithoutShizuku() {
        ui.setContent { KbTheme { KeepAliveSheet(0, false, {}, {}) } }
        ui.onNodeWithText("自动保活").performScrollTo()
        ui.waitForIdle()
        capture("quiet-sheet", dialog = true)
        ui.onNodeWithText("了解").performClick()
        val opened = checkNotNull(shadowOf(ui.activity.application).nextStartedActivity)
        assertEquals("https://shizuku.rikka.app/", opened.dataString)
    }

    @Test fun messagesFollowTheSystemsAnswer() {
        val ok = KeepAlive.Status(true, true, true, false, false, false, false, false, quietKeeper = true)
        assertTrue(setUpMessage(ok).contains("不再需要 Shizuku"))
        assertTrue(setUpMessage(ok.copy(backgroundRestricted = true)).contains("电池请在"))
        assertTrue(setUpMessage(ok.copy(quietKeeper = false)).startsWith("系统没有允许"))
        assertTrue(setUpMessage(null).startsWith("没有设置成功"))
        assertEquals(4, ok.score)
        assertEquals(3, ok.copy(quietKeeper = false).score)
    }

    @Test fun theSystemGrantDecidesAndTurningOffDisablesTheService() {
        val component = ComponentName(app, QuietKeeper::class.java)
        fun setting() = app.packageManager.getComponentEnabledSetting(component)
        assertFalse(QuietKeeper.isEnabled(app))
        QuietKeeper.prepare(app)
        assertEquals(PackageManager.COMPONENT_ENABLED_STATE_ENABLED, setting())
        assertFalse(QuietKeeper.isEnabled(app))
        Settings.Secure.putString(app.contentResolver, "enabled_notification_listeners", component.flattenToString())
        assertTrue(KeepAlive.status(app).quietKeeper)

        ui.setContent { KbTheme { KeepAliveSheet(0, false, {}, {}) } }
        ui.onNodeWithText("自动保活已开启").performScrollTo()
        ui.onNodeWithText("关闭").performClick()
        ui.waitForIdle()
        assertEquals(PackageManager.COMPONENT_ENABLED_STATE_DEFAULT, setting())
        ui.onNodeWithText("自动保活").assertExists()
    }

    @Test fun theKeeperAsksForNoNotificationContent() {
        val info = app.packageManager.getServiceInfo(
            ComponentName(app, QuietKeeper::class.java), PackageManager.GET_META_DATA or PackageManager.MATCH_DISABLED_COMPONENTS,
        )
        assertEquals(android.Manifest.permission.BIND_NOTIFICATION_LISTENER_SERVICE, info.permission)
        assertEquals(
            setOf("conversations", "alerting", "silent", "ongoing"),
            info.metaData.getString("android.service.notification.disabled_filter_types")!!.split("|").toSet(),
        )
        assertTrue(QuietKeeper::class.java.declaredMethods.none { it.name.startsWith("onNotification") })
    }
}
