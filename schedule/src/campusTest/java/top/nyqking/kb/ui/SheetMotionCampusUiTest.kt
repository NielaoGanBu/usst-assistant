package top.nyqking.kb.ui

import android.graphics.Bitmap
import android.graphics.Canvas
import android.view.WindowManager
import androidx.activity.ComponentActivity
import androidx.activity.ComponentDialog
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ModalBottomSheetProperties
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.SecureFlagPolicy
import java.io.File
import kotlin.math.abs
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode
import org.robolectric.shadows.ShadowDialog

/** Sample the actual dialog, including its scrim. The blue surface edge locates the sheet independently of its state. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], qualifiers = "zh-rCN-w400dp-h800dp-xhdpi")
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@OptIn(ExperimentalMaterial3Api::class)
class SheetMotionCampusUiTest {
    @get:Rule val ui = createAndroidComposeRule<ComponentActivity>()
    private var shown by mutableStateOf(false)
    private var dismissals = 0
    private val directory = File(checkNotNull(System.getProperty("campus.artifacts")))
    private fun handle() = ui.onNodeWithTag("handle", useUnmergedTree = true)
    private data class Frame(val visible: Int, val scrim: Int, val shadow: Int)

    private fun mount(partial: Boolean = false) {
        ui.setContent {
            if (shown) CampusModalBottomSheet(
                onDismissRequest = { shown = false; dismissals++ },
                skipPartiallyExpanded = !partial,
                properties = ModalBottomSheetProperties(securePolicy = SecureFlagPolicy.SecureOn),
                containerColor = Color(0xff3399ff),
                scrimColor = Color(0x60000000),
                dragHandle = { Box(Modifier.fillMaxWidth().height(42.dp).testTag("handle")) },
            ) { dismiss ->
                Box(Modifier.fillMaxWidth().height(if (partial) 558.dp else 220.dp)) {
                    TextButton(onClick = dismiss) { Text("完成") }
                }
            }
        }
        ui.waitForIdle()
        directory.mkdirs()
        ui.mainClock.autoAdvance = false
        ui.runOnIdle { shown = true }
    }

    private fun sample(name: String? = null): Frame {
        ui.mainClock.advanceTimeByFrame()
        return ui.runOnIdle {
            val dialog = ShadowDialog.getLatestDialog()
            if (dialog == null || !dialog.isShowing) return@runOnIdle Frame(0, 0, 0)
            val window = checkNotNull(dialog.window)
            assertTrue(window.attributes.flags and WindowManager.LayoutParams.FLAG_SECURE != 0)
            val view = window.decorView
            if (view.height == 0) return@runOnIdle Frame(0, 0, 0)
            val image = Bitmap.createBitmap(view.width, view.height, Bitmap.Config.ARGB_8888)
            try {
                image.eraseColor(android.graphics.Color.WHITE)
                view.draw(Canvas(image))
                if (name != null) File(directory, "$name.png").outputStream().use {
                    image.compress(Bitmap.CompressFormat.PNG, 100, it)
                }
                val x = view.width / 2
                fun red(y: Int) = android.graphics.Color.red(image.getPixel(x, y))
                val edge = (0 until view.height).firstOrNull { y ->
                    android.graphics.Color.blue(image.getPixel(x, y)) - red(y) > 100
                } ?: view.height
                val far = red(20)
                assertTrue("Detached shadow above panel at $edge", abs(red(edge - 144) - far) <= 2)
                Frame(view.height - edge, 255 - far, far - red(edge - 6))
            } finally {
                image.recycle()
            }
        }
    }

    @Test fun shadowAndScrimTrackOpeningCancelledDragAndButtonClose() {
        mount()
        try {
            val opening = List(32) { sample(if (it == 6) "sheet-opening" else null) }
            val full = opening.last()
            assertTrue("Opening $opening", full.visible > 400 && full.shadow > 8)
            assertEquals(96, full.scrim)
            ui.mainClock.autoAdvance = true
            ui.waitForIdle()
            handle().performTouchInput { down(center); repeat(8) { moveBy(Offset(0f, 20f)) } }
            ui.waitForIdle()
            ui.mainClock.autoAdvance = false
            val dragged = sample("sheet-drag")
            handle().performTouchInput { cancel() }
            val rebound = List(32) { sample() }
            assertTrue("Drag $dragged", dragged.visible in 1 until full.visible - 40)
            assertEquals(full, rebound.last())
            assertEquals(0, dismissals)
            ui.onNodeWithText("完成").performClick()
            val closing = List(32) { sample(if (it == 2) "sheet-closing" else null) }
            assertEquals(1, dismissals)
            assertFalse(ShadowDialog.getLatestDialog().isShowing)
            assertEquals(Frame(0, 0, 0), closing.last())
            val trace = opening + dragged + rebound + closing
            File(directory, "sheet-motion.csv").writeText("visible_px,scrim,shadow\n" +
                trace.joinToString("\n") { "${it.visible},${it.scrim},${it.shadow}" })
            for (frames in listOf(opening, closing)) {
                assertTrue("$frames", frames.count { it.visible in 1 until full.visible } >= 3)
            }
            for (frame in trace) {
                val progress = frame.visible.toFloat() / full.visible
                assertEquals("Scrim $frame", full.scrim * progress, frame.scrim.toFloat(), 2f)
                assertEquals("Shadow $frame", full.shadow * progress, frame.shadow.toFloat(), 4f)
            }
        } finally {
            ui.mainClock.autoAdvance = true
        }
    }

    @Test fun tallSheetKeepsItsShadowWhenBackCollapsesToTheHalfHeightAnchor() {
        mount(partial = true)
        try {
            val half = List(32) { sample() }.last()
            assertEquals(800, half.visible)
            assertEquals(96, half.scrim)
            assertTrue(half.shadow > 8)
            ui.mainClock.autoAdvance = true
            handle().performTouchInput { swipe(center, center - Offset(0f, 610f), 300) }
            ui.waitForIdle()
            ui.mainClock.autoAdvance = false
            val full = sample()
            assertTrue(full.visible > half.visible + 200)
            fun back() = ui.runOnIdle {
                (ShadowDialog.getLatestDialog() as ComponentDialog).onBackPressedDispatcher.onBackPressed()
            }
            back()
            val collapse = List(32) { sample() }
            assertEquals(half, collapse.last())
            assertEquals(0, dismissals)
            assertTrue(collapse.all { it.scrim >= 94 && it.shadow > 8 })
            back()
            val closing = List(32) { sample() }
            assertTrue(closing.any { it.visible in 1 until half.visible && it.shadow > 0 })
            assertEquals(Frame(0, 0, 0), closing.last())
            assertEquals(1, dismissals)
        } finally {
            ui.mainClock.autoAdvance = true
        }
    }

    @Test fun backAndOutsideTapWaitForHiddenBeforeUnmount() {
        mount()
        try {
            repeat(2) { index ->
                val full = List(32) { sample() }.last()
                if (index == 0) {
                    ui.runOnIdle { (ShadowDialog.getLatestDialog() as ComponentDialog).onBackPressedDispatcher.onBackPressed() }
                } else {
                    handle().performTouchInput { click(Offset(center.x, -180f)) }
                }
                val closing = List(32) { sample() }
                assertTrue("Close $index $closing", closing.any { it.visible in 1 until full.visible && it.shadow > 0 })
                assertEquals(index + 1, dismissals)
                assertEquals(Frame(0, 0, 0), closing.last())
                if (index == 0) ui.runOnIdle { shown = true }
            }
        } finally {
            ui.mainClock.autoAdvance = true
        }
    }
}
