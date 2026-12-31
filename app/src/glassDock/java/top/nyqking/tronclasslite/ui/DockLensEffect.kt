package top.nyqking.tronclasslite.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.drawscope.scale
import androidx.compose.ui.layout.layout
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.DpOffset
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import com.kyant.backdrop.backdrops.layerBackdrop
import com.kyant.backdrop.backdrops.rememberLayerBackdrop
import com.kyant.backdrop.drawBackdrop
import com.kyant.backdrop.effects.lens
import com.kyant.backdrop.highlight.Highlight
import com.kyant.backdrop.shadow.InnerShadow
import kotlin.math.abs
import kotlin.math.min
import kotlin.math.roundToInt
import kotlin.math.sin

internal val DockInset = 4.dp

internal data class DockLensFrame(val position: Float, val amount: Float, val count: Int) {
    val travel = sin(abs(position - position.roundToInt()) * Math.PI).toFloat()
}

// Only the moving capsule overhangs. The bar, scan action and hit targets never move.
private fun Modifier.placeLens(frame: DockLensFrame) = layout { measurable, constraints ->
    val width = constraints.maxWidth
    val height = constraints.maxHeight
    val inset = DockInset.toPx()
    val slot = (width - 2f * inset) / frame.count
    val index = if (layoutDirection == LayoutDirection.Rtl) frame.count - 1 - frame.position else frame.position
    val center = inset + slot * (index + .5f)
    val travel = frame.travel
    val rx = min(
        (slot / 2 - 2.dp.toPx()) * (1f + .115f * travel + (.13f + .09f * travel) * frame.amount),
        min(center, width - center) + 7.dp.toPx(),
    )
    val ry = height / 2 - inset + 9.dp.toPx() * frame.amount - 1.5.dp.toPx() * travel
    val child = measurable.measure(Constraints.fixed((2 * rx).roundToInt(), (2 * ry).roundToInt()))
    layout(width, height) { child.place((center - rx).roundToInt(), (height - child.height) / 2) }
}

@Composable
internal fun GlassTrack(modifier: Modifier, frame: DockLensFrame, content: @Composable () -> Unit) {
    val p = LocalLiteColors.current
    val hardware = LocalView.current.isHardwareAccelerated
    val page = rememberPagerBackdrop()
    val track = rememberLayerBackdrop()
    val press = frame.amount
    val raised = press > .001f
    val tint = p.primary.copy(alpha = if (p.dark) .12f else .08f)
    Box(modifier) {
        Box(Modifier.fillMaxSize().then(if (raised) Modifier.layerBackdrop(track) else Modifier)) {
            Spacer(Modifier.fillMaxSize().glassPane(page))
            content()
        }
        val capsule = Modifier.matchParentSize().placeLens(frame)
        if (!raised) {
            Spacer(capsule.background(tint, CircleShape))
        } else {
            val style = remember { DockHighlight() }
            // The zoom draws from inside the track. The layer contains its
            // softened background and one row of glyphs, never the lens itself.
            Spacer(
                capsule.drawBackdrop(
                    backdrop = track,
                    shape = { CircleShape },
                    effects = {
                        if (hardware) lens(
                            12.dp.toPx() * press, 6.dp.toPx() * press * (1f - .32f * frame.travel),
                            chromaticAberration = true,
                        )
                    },
                    onDrawBackdrop = { draw ->
                        // Zoom peaks on a tab. Between two icons a large uniform
                        // scale would push both glyphs out through the curved rim.
                        scale(1f + (.29f - .265f * frame.travel * frame.travel) * press) { draw() }
                    },
                    highlight = {
                        Highlight(
                            width = 1.dp, alpha = press.coerceAtMost(1f), style = style,
                        )
                    },
                    shadow = null,
                    innerShadow = {
                        InnerShadow(
                            radius = 4.dp, offset = DpOffset(0.dp, 2.dp),
                            color = Color.Black.copy(alpha = .18f * press),
                        )
                    },
                    onDrawSurface = { drawRect(tint) },
                ),
            )
        }
    }
}
