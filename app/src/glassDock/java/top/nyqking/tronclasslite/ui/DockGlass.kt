package top.nyqking.tronclasslite.ui

import android.os.Build
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.BlendMode
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.GraphicsLayerScope
import androidx.compose.ui.graphics.LinearGradientShader
import androidx.compose.ui.graphics.Shader
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.translate
import androidx.compose.ui.graphics.layer.drawLayer
import androidx.compose.ui.graphics.rememberGraphicsLayer
import androidx.compose.ui.layout.LayoutCoordinates
import androidx.compose.ui.layout.positionInRoot
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.DpOffset
import androidx.compose.ui.unit.dp
import com.kyant.backdrop.Backdrop
import com.kyant.backdrop.RuntimeShaderCache
import com.kyant.backdrop.backdrops.rememberCanvasBackdrop
import com.kyant.backdrop.drawBackdrop
import com.kyant.backdrop.effects.blur
import com.kyant.backdrop.effects.lens
import com.kyant.backdrop.highlight.Highlight
import com.kyant.backdrop.highlight.HighlightStyle
import com.kyant.backdrop.shadow.InnerShadow
import top.nyqking.kb.ui.WeekToolbarSurface
import top.nyqking.kb.ui.segmentShadow
import top.nyqking.tronclasslite.BuildConfig

internal val previewDock: DockRenderer? = if (liquidGlassDockPreviewEnabled(
        BuildConfig.DEBUG, BuildConfig.VERSION_NAME, BuildConfig.VERSION_CODE,
    )
) GlassDock else null

private object GlassDock : DockRenderer {
    override fun labelContrast(palette: LitePalette) = Modifier.dockContrast(palette)

    @Composable
    override fun Track(
        modifier: Modifier,
        tabs: List<DockPage>,
        selected: DockItem,
        externalProgress: Float?,
        onSelect: (DockItem) -> Unit,
        content: @Composable (Float) -> Unit,
    ) = PreviewDockTrack(modifier, tabs, selected, externalProgress, onSelect, content)

    @Composable
    override fun Scanner() {
        Spacer(Modifier.fillMaxSize().glassPane(rememberPagerBackdrop(), scanner = true))
    }

    @Composable
    override fun attendance() = Modifier.glassPane(rememberPagerBackdrop(), toolbar = true)

    @Composable
    override fun calendarSwitch(): Modifier {
        // The switch is INSIDE the pager. Its header is stationary. Sampling the
        // pager here would feed its own display list back into the renderer.
        val p = LocalLiteColors.current
        val header = rememberCanvasBackdrop { drawRect(p.cardAlt) }
        val shape = RoundedCornerShape(12.dp)
        return Modifier.segmentShadow(shape).glassPane(header, shape, toolbar = true)
    }

    @Composable
    override fun weekToolbar(): WeekToolbarSurface {
        // Record the grid once, before the toolbar. HomeSurface then references
        // this display list, just as it references other children of the pager.
        val page = if (Build.VERSION.SDK_INT >= 31 && LocalView.current.isHardwareAccelerated) {
            val layer = rememberGraphicsLayer()
            remember(layer) { GlassBackdrop(layer) }
        } else null
        val bar = Modifier.segmentShadow(CircleShape)
            .glassPane(rememberPagerBackdrop(page), toolbar = true)
        return WeekToolbarSurface(page?.capture ?: Modifier, bar)
    }
}

// HomeSurface already records the scrolling pager for the app bars. Adapt that
// display list to Backdrop once, without recording a second fullscreen layer.
@Composable
internal fun rememberPagerBackdrop(source: GlassBackdrop? = LocalBackdrop.current): Backdrop {
    val page = source.takeIf { LocalView.current.isHardwareAccelerated }
    val canvas = LocalLiteColors.current.canvas
    return remember(page, canvas) {
        object : Backdrop {
            override val isCoordinatesDependent = true

            override fun DrawScope.drawBackdrop(
                density: Density,
                coordinates: LayoutCoordinates?,
                layerBlock: (GraphicsLayerScope.() -> Unit)?,
            ) {
                drawRect(canvas, alpha = if (page == null) .87f else 1f)
                if (page == null || coordinates?.isAttached != true) return
                val delta = page.origin - coordinates.positionInRoot()
                translate(delta.x, delta.y) { drawLayer(page.layer) }
            }
        }
    }
}

@Composable
internal fun Modifier.glassPane(
    page: Backdrop,
    shape: Shape = CircleShape,
    scanner: Boolean = false,
    toolbar: Boolean = false,
): Modifier {
    val p = LocalLiteColors.current
    val hardware = LocalView.current.isHardwareAccelerated
    val modern = hardware && Build.VERSION.SDK_INT >= 33
    val style = remember { DockHighlight() }
    val veil = remember(p, toolbar) {
        val center = p.canvas.copy(alpha = if (toolbar) .66f else if (p.dark) .35f else .44f)
        val edge = p.canvas.copy(alpha = if (toolbar) .20f else .08f)
        Brush.verticalGradient(0f to edge, .23f to center, .78f to center, 1f to edge)
    }
    return drawBackdrop(
        backdrop = page,
        shape = { shape },
        effects = {
            if (hardware) {
                blur(if (toolbar || !modern) 3.dp.toPx() else 2.65.dp.toPx())
                val depth = if (toolbar) 10.dp.toPx() else 17.dp.toPx()
                lens(depth, depth * .82f, depthEffect = true, chromaticAberration = true)
            }
        },
        highlight = {
            Highlight(width = .72.dp, blurRadius = .33.dp, style = style)
        },
        shadow = null, // The host owns the shadow which extends into the navigation inset.
        innerShadow = {
            InnerShadow(
                radius = 4.dp, offset = DpOffset((-1).dp, (-2.4).dp),
                color = Color(0xFF07132B).copy(alpha = if (p.dark) .53f else .28f),
            )
        },
        onDrawSurface = {
            drawRect(veil)
            if (scanner) drawRect(p.primary, alpha = .08f)
        },
    )
}

// Backdrop's Default highlight puts RuntimeShader directly on a Paint. That
// throws on software screenshots of hardware views (e.g. drawToBitmap).
// Its HighlightStyle extension accepts the platform gradient on both canvases.
internal class DockHighlight : HighlightStyle {
    override val color = Color.White.copy(alpha = .78f)
    override val blendMode = BlendMode.SrcOver
    private var lastSize = Size.Zero
    private var gradient: Shader? = null

    override fun DrawScope.createShader(shape: Shape, runtimeShaderCache: RuntimeShaderCache): Shader {
        if (size == lastSize) gradient?.let { return it }
        lastSize = size
        return LinearGradientShader(
            from = Offset.Zero, to = Offset(size.width * .32f, size.height),
            colors = listOf(Color.White, Color(0xA8D4EDFF), Color(0x281C2E4D), Color(0xCEFDF6E9)),
            colorStops = listOf(0f, .26f, .68f, 1f),
        ).also { gradient = it }
    }
}
