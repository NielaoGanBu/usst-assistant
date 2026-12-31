package top.nyqking.tronclasslite.ui

import androidx.activity.ComponentActivity
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.hapticfeedback.HapticFeedback
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [26, 35], qualifiers = "zh-rCN-w400dp-h860dp-xhdpi")
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class DockLensCampusUiTest {
    @get:Rule val ui = createAndroidComposeRule<ComponentActivity>()
    private val selections = mutableListOf<DockItem>()
    private var presses = 0
    private var selected by mutableStateOf(DockPage.Campus)
    private val today get() = ui.onNodeWithText("今天").fetchSemanticsNode().boundsInRoot.center
    private val study get() = ui.onNodeWithText("学习").fetchSemanticsNode().boundsInRoot.center
    private val campus get() = ui.onNodeWithText("校园").fetchSemanticsNode().boundsInRoot.center

    @Before fun showDock() {
        val feedback = object : HapticFeedback {
            override fun performHapticFeedback(hapticFeedbackType: HapticFeedbackType) {
                if (hapticFeedbackType == HapticFeedbackType.LongPress) presses++
            }
        }
        val pages = DockPage.pages(true)
        ui.setContent {
            CompositionLocalProvider(LocalHapticFeedback provides feedback) {
                Box(Modifier.fillMaxSize(), contentAlignment = Alignment.BottomCenter) {
                    LiquidGlassDock(
                        selected, liveRollcallCount = 0, todoCount = 12, tabs = pages,
                        externalProgress = pages.indexOf(selected).toFloat(),
                        onSelect = {
                            selections += it
                            if (it is DockPage) selected = it
                        },
                    )
                }
            }
        }
        ui.onNodeWithText("校园").assertIsSelected()
    }

    private fun hold(point: Offset) {
        val before = presses
        ui.onRoot().performTouchInput { down(point) }
        // No MOVE or UP. Only the independent timeout may generate this haptic.
        ui.mainClock.advanceTimeBy(900)
        ui.runOnIdle { assertEquals(before + 1, presses) }
    }

    @Test fun stationaryHoldCrossesTwoTabsAndCommitsOnlyTheFingerSlotOnce() {
        val first = today
        val middle = study
        val last = campus
        hold(last)
        ui.onRoot().performTouchInput { moveTo(middle) }
        ui.mainClock.advanceTimeBy(300)
        ui.onNodeWithText("校园").assertIsSelected()
        ui.onRoot().performTouchInput { moveTo(first) }
        ui.mainClock.advanceTimeBy(300)
        assertTrue(selections.isEmpty())
        ui.onRoot().performTouchInput { up() }
        ui.onNodeWithText("今天").assertIsSelected()
        assertEquals(listOf(DockPage.Today), selections)

        // Press on a different item from the selected one and reverse mid-drag.
        hold(last)
        ui.onRoot().performTouchInput { moveTo(first); moveTo(middle); up() }
        ui.onNodeWithText("学习").assertIsSelected()
        assertEquals(listOf(DockPage.Today, DockPage.Study), selections)
    }

    @Test fun cancelVerticalExitSecondPointerAndReleaseOverScanNeverNavigate() {
        val first = today
        val last = campus
        val camera = ui.onNodeWithContentDescription("扫码").fetchSemanticsNode().boundsInRoot.center
        hold(last)
        ui.onRoot().performTouchInput { moveTo(first); cancel() }
        hold(last)
        ui.onRoot().performTouchInput { moveTo(first); moveTo(camera); up() }
        hold(last)
        ui.onRoot().performTouchInput { moveTo(first); down(1, last); up(1); up() }
        hold(last)
        ui.onRoot().performTouchInput { moveTo(first); moveBy(Offset(0f, -250f)); up() }
        ui.onRoot().performTouchInput { down(first); moveBy(Offset(0f, -250f)) }
        ui.mainClock.advanceTimeBy(900)
        ui.onRoot().performTouchInput { up() }
        ui.onNodeWithText("校园").assertIsSelected()
        assertEquals(4, presses)
        assertTrue(selections.isEmpty())
    }

    @Test fun tapReselectShortDragAndAccessibleActionsStayIndependent() {
        val first = today
        val middle = study
        ui.onRoot().performTouchInput { click(first); click(first) }
        ui.onRoot().performTouchInput { swipe(first, middle, 160) }
        ui.onNodeWithContentDescription("学习，12 项作业待交").assertIsSelected()
        ui.onNodeWithText("校园").performClick()
        ui.onNodeWithContentDescription("扫码").performClick()
        assertEquals(0, presses)
        assertEquals(listOf(DockPage.Today, DockPage.Today, DockPage.Study, DockPage.Campus, DockItem.Scan), selections)
    }
}
