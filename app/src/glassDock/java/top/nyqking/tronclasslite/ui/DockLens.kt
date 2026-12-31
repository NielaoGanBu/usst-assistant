package top.nyqking.tronclasslite.ui

import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.spring
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import kotlin.math.abs
import kotlin.math.roundToInt
import kotlinx.coroutines.flow.first
import top.nyqking.kb.ui.floatingShadow

// Keep white text on a navy course card from competing with the glyphs.
// A fixed, feathered veil avoids a colour switch every time content scrolls.
internal fun Modifier.dockContrast(p: LitePalette) = drawWithCache {
    val veil = p.canvas.copy(alpha = if (p.dark) .14f else .19f)
    val light = Brush.radialGradient(
        0f to veil, .45f to veil, 1f to veil.copy(alpha = 0f), radius = size.minDimension * .5f,
    )
    onDrawBehind { drawRect(light) }
}

@Composable
internal fun PreviewDockTrack(
    modifier: Modifier,
    tabs: List<DockPage>,
    selected: DockItem,
    externalProgress: Float?,
    onSelect: (DockItem) -> Unit,
    content: @Composable (Float) -> Unit,
) {
    val p = LocalLiteColors.current
    val haptic = LocalHapticFeedback.current
    val rtl = LocalLayoutDirection.current == LayoutDirection.Rtl
    val select by rememberUpdatedState(onSelect)
    val selectedIndex by rememberUpdatedState(tabs.indexOf(selected).coerceAtLeast(0))
    val pager by rememberUpdatedState(externalProgress ?: selectedIndex.toFloat())
    var drag by remember(tabs) { mutableStateOf<Float?>(null) }
    var held by remember(tabs) { mutableStateOf(false) }
    var landing by remember(tabs) { mutableStateOf<Int?>(null) }

    val target = drag ?: landing?.toFloat() ?: pager
    val follow by animateFloatAsState(
        target, spring(if (drag != null) .94f else .76f, if (drag != null) 2300f else 540f),
        label = "dock_follow",
    )
    // Wait for both animations. The pager starts behind on a commit, while the
    // capsule starts behind on cancellation. Avoid a jump at either hand-off.
    LaunchedEffect(landing) {
        val destination = landing ?: return@LaunchedEffect
        kotlinx.coroutines.withTimeoutOrNull(850L) {
            snapshotFlow { abs(pager - destination) < .005f && abs(follow - destination) < .005f }
                .first { it }
        }
        landing = null
    }
    val position = if (drag == null && landing == null && externalProgress != null) pager else follow
    val pressure by animateFloatAsState(
        if (held) 1f else 0f, spring(.73f, if (held) 380f else 475f), label = "dock_pressure",
    )
    var lastTick by remember(tabs) { mutableIntStateOf(selectedIndex) }
    val nearest = tabs.dragDestination(target)
    LaunchedEffect(nearest) {
        if (lastTick != nearest && !held) haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
        lastTick = nearest
    }

    val lens = DockLensFrame(position, pressure.coerceIn(0f, 1.06f), tabs.size)
    GlassTrack(modifier.floatingShadow(p.dark), lens) {
        Box(
            Modifier.fillMaxSize()
                .padding(DockInset)
                .pointerInput(tabs, rtl) {
                    awaitEachGesture {
                        val down = awaitFirstDown()
                        val slot = size.width / tabs.size.toFloat()
                        fun indexAt(x: Float) = dockLensPointerPosition(
                            if (rtl) size.width - x else x, slot, tabs.size,
                        )
                        val start = indexAt(down.position.x).roundToInt()
                        val slop = viewConfiguration.touchSlop
                        // AwaitPointerEventScope owns this timeout. A stationary
                        // finger needs no synthetic MOVE, and jitter never rearms it.
                        val first = withTimeoutOrNull(viewConfiguration.longPressTimeoutMillis) {
                            var event = awaitPointerEvent()
                            while (event.changes.singleOrNull()?.let {
                                    it.id == down.id && it.pressed && !it.isConsumed &&
                                        (it.position - down.position).getDistance() <= slop
                                } == true
                            ) {
                                event = awaitPointerEvent()
                            }
                            event
                        }
                        val longPress = first == null
                        if (longPress) {
                            held = true
                            drag = start.toFloat()
                            landing = null
                            haptic.performHapticFeedback(HapticFeedbackType.LongPress)
                        }
                        try {
                            var event = first ?: awaitPointerEvent()
                            while (true) {
                                val change = event.changes.singleOrNull() ?: break
                                if (change.id != down.id || change.isConsumed) break
                                val point = change.position
                                if (point.y !in -slop..(size.height + slop)) break
                                val delta = point - down.position
                                if (drag == null && delta.getDistance() > slop) {
                                    if (abs(delta.y) >= abs(delta.x)) break
                                    landing = null
                                    drag = indexAt(point.x)
                                }
                                val moving = drag != null
                                if (moving) {
                                    val next = indexAt(point.x)
                                    if (longPress && next.roundToInt() != drag?.roundToInt()) {
                                        haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                                    }
                                    drag = next
                                }
                                change.consume()
                                if (!change.pressed) {
                                    // No navigation from finally. Cancellation, a
                                    // second finger or crossing onto Scan simply restores the pager.
                                    if (point.x !in -slop..(size.width + slop)) break
                                    val dest = if (moving) indexAt(point.x).roundToInt() else start
                                    landing = if (moving) dest else null
                                    if (!moving || dest != selectedIndex) select(tabs[dest])
                                    break
                                }
                                event = awaitPointerEvent()
                            }
                        } finally {
                            if (drag != null && landing == null) landing = selectedIndex
                            held = false
                            drag = null
                        }
                    }
                },
        ) {
            content(position)
        }
    }
}
