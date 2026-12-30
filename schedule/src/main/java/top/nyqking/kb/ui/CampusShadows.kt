package top.nyqking.kb.ui

import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.BottomSheetDefaults
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.ModalBottomSheetProperties
import androidx.compose.material3.SheetState
import androidx.compose.material3.SheetValue
import androidx.compose.material3.contentColorFor
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.draw.dropShadow
import androidx.compose.ui.draw.innerShadow
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.drawscope.translate
import androidx.compose.ui.graphics.shadow.Shadow
import androidx.compose.ui.graphics.shadow.ShadowContext
import androidx.compose.ui.layout.layout
import androidx.compose.ui.unit.DpOffset
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.toSize
import kotlinx.coroutines.launch

/** Apply outside clip/background so the penumbra can extend into the margins and the dock gap. */
fun Modifier.floatingShadow(dark: Boolean): Modifier {
    val tone = if (dark) Color.Black else Color(0xFF14203C)
    return dropShadow(CircleShape, Shadow(
        radius = if (dark) 32.dp else 30.dp,
        spread = (-8).dp,
        offset = DpOffset(0.dp, if (dark) 12.dp else 10.dp),
        color = tone.copy(alpha = if (dark) .60f else .22f),
    )).dropShadow(CircleShape, Shadow(
        radius = 6.dp,
        offset = DpOffset(0.dp, 2.dp),
        color = tone.copy(alpha = if (dark) .30f else .06f),
    ))
}

fun Modifier.glassEdge(color: Color): Modifier =
    innerShadow(CircleShape, Shadow(radius = 0.dp, offset = DpOffset(0.dp, 1.dp), color = color))

fun Modifier.segmentShadow(shape: Shape): Modifier =
    dropShadow(shape, Shadow(radius = 4.dp, offset = DpOffset(0.dp, 1.dp), color = Color(0x24101830)))

private val SheetShape = RoundedCornerShape(topStart = 28.dp, topEnd = 28.dp)

// 直接构造 DropShadowPainter 会在每次绘制时重新栅格化并模糊整个轮廓。
// 缓存随弹层释放，窗口和内容尺寸变化时只保留当前这一张蒙版。
private class SheetShadow(shape: Shape) {
    private val cache = ShadowContext()
    private val painter = cache.createDropShadowPainter(shape, Shadow(
        radius = 40.dp, offset = DpOffset(0.dp, (-10).dp), color = Color(0x2E0A1428),
    ))
    private var maskSize = Size.Unspecified

    fun painterFor(size: Size) = painter.also {
        if (size != maskSize) {
            cache.clearCache()
            maskSize = size
        }
    }
}

/**
 * Material 3 在调用方的 modifier 之后才放置可拖动的 Surface。绘制时读同一帧的锚点位移，
 * 用实际可见高度驱动遮罩和阴影，避免 Hidden 首尾帧、拖动回弹时独立动画抢跑。
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun Modifier.sheetShadow(state: SheetState, shape: Shape, scrim: Color, opaque: Boolean): Modifier {
    var viewport by remember { mutableStateOf(IntSize.Zero) }
    val shadow = remember(shape) { SheetShadow(shape) }
    return layout { measurable, constraints ->
        // 与 ModalBottomSheet 的 Hidden 锚点一致，包含宽屏限宽及输入法引起的可用空间变化。
        viewport = IntSize(constraints.maxWidth, constraints.maxHeight)
        val sheet = measurable.measure(constraints)
        layout(sheet.width, sheet.height) { sheet.place(0, 0) }
    }.drawBehind {
        if (!state.hasExpandedState || size.isEmpty()) return@drawBehind
        val top = state.requireOffset()
        val visible = viewport.height - top
        if (visible <= 0f) return@drawBehind
        val height = if (state.hasPartiallyExpandedState) viewport.height / 2f else size.height
        val progress = (visible / height).coerceIn(0f, 1f)
        drawRect(scrim, Offset((size.width - viewport.width) / 2f, 0f), viewport.toSize(), alpha = progress)
        // 不透明、铺满宽度的标准面板只有上沿可见。保留顶角和足够的模糊边距，
        // 让内部展开与键盘改变高度时仍可复用投影。宽屏两侧露出时保留完整轮廓。
        val maskSize = if (opaque && shape == SheetShape && size.width == viewport.width.toFloat()) {
            Size(size.width, minOf(size.height, 128.dp.toPx()))
        } else size
        translate(top = top) { with(shadow.painterFor(maskSize)) { draw(maskSize, alpha = progress) } }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun CampusModalBottomSheet(
    onDismissRequest: () -> Unit,
    containerColor: Color,
    contentColor: Color = contentColorFor(containerColor),
    scrimColor: Color = BottomSheetDefaults.ScrimColor,
    shape: Shape = SheetShape,
    properties: ModalBottomSheetProperties = ModalBottomSheetProperties(),
    skipPartiallyExpanded: Boolean = true,
    dragHandle: @Composable () -> Unit = { BottomSheetDefaults.DragHandle() },
    content: @Composable ColumnScope.(dismiss: () -> Unit) -> Unit,
) {
    val state = rememberModalBottomSheetState(skipPartiallyExpanded = skipPartiallyExpanded)
    val scope = rememberCoroutineScope()
    val onDismiss by rememberUpdatedState(onDismissRequest)
    var closing by remember { mutableStateOf(false) }
    var dismissed by remember { mutableStateOf(false) }
    fun finish() {
        if (dismissed || state.isVisible || state.targetValue != SheetValue.Hidden) return
        dismissed = true
        onDismiss()
    }
    fun dismiss() {
        if (closing || dismissed) return
        closing = true
        scope.launch {
            try {
                state.hide()
                finish()
            } finally {
                closing = false
            }
        }
    }
    ModalBottomSheet(
        modifier = Modifier.sheetShadow(state, shape, scrimColor, containerColor.alpha == 1f),
        sheetState = state,
        sheetGesturesEnabled = !closing,
        onDismissRequest = ::finish,
        properties = properties,
        shape = shape,
        containerColor = containerColor,
        contentColor = contentColor,
        // 透明但已指定的颜色保留 Material 遮罩的外部点击与无障碍关闭语义。
        scrimColor = Color.Transparent,
        dragHandle = dragHandle,
    ) { content(::dismiss) }
}

internal fun Modifier.previewShadow(): Modifier =
    dropShadow(RoundedCornerShape(18.dp),
        Shadow(radius = 24.dp, spread = (-10).dp, offset = DpOffset(0.dp, 10.dp), color = Color(0x660A142D)))
