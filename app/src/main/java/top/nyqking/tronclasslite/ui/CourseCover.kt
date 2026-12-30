package top.nyqking.tronclasslite.ui

import androidx.compose.animation.EnterExitState
import androidx.compose.animation.ExperimentalSharedTransitionApi
import androidx.compose.animation.core.animateDpAsState
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicText
import androidx.compose.foundation.text.TextAutoSize
import androidx.compose.foundation.text.modifiers.TextAutoSizeLayoutScope
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.clipPath
import androidx.compose.ui.graphics.shadow.DropShadowPainter
import androidx.compose.ui.graphics.shadow.Shadow
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.DpOffset
import androidx.compose.ui.unit.TextUnit
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.em
import androidx.compose.ui.unit.sp
import kotlin.math.hypot
import kotlinx.coroutines.delay
import top.nyqking.kb.ui.segmentShadow
import top.nyqking.tronclasslite.data.Course
import top.nyqking.tronclasslite.data.courseMotif

@Composable
internal fun CourseViewSwitch(grid: Boolean, onChange: (Boolean) -> Unit) {
    val p = LocalLiteColors.current
    val shape = RoundedCornerShape(999.dp)
    val offset = animateDpAsState(if (grid) 68.dp else 0.dp, spring(1f, 360f), label = "course_view")
    Box(Modifier.selectableGroup().background(p.cardAlt, shape).padding(3.dp)) {
        Box(Modifier.offset { androidx.compose.ui.unit.IntOffset(offset.value.roundToPx(), 0) }.size(68.dp, 48.dp).segmentShadow(shape).background(p.card, shape))
        Row {
            listOf(false, true).forEach { tile ->
                val selected = grid == tile
                val tint = if (selected) p.primary else p.ink2
                Row(
                    modifier = Modifier.size(68.dp, 48.dp).clip(shape)
                        .selectable(selected, role = Role.RadioButton, onClick = { if (!selected) onChange(tile) }),
                    horizontalArrangement = Arrangement.spacedBy(4.dp, Alignment.CenterHorizontally),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    if (androidx.compose.ui.platform.LocalDensity.current.fontScale <= 1.4f) LiteIconView(if (tile) LiteIcon.Grid else LiteIcon.List, tint, size = 16.dp)
                    Text(if (tile) "方块" else "列表", color = tint, fontSize = 13.sp,
                        fontWeight = if (selected) FontWeight.Bold else FontWeight.Medium, maxLines = 1)
                }
            }
        }
    }
}

@Composable
internal fun CourseGlyph(courseId: Long, title: String, size: Dp = 40.dp) {
    val tone = courseToneOf(courseId)
    val radius = if (size == 48.dp) 14.dp else size * .28f
    Box(
        Modifier.size(size).clip(RoundedCornerShape(radius))
            .courseCover(courseId, tone, LocalLiteColors.current.dark, CoverKind.Mini, radius),
        contentAlignment = Alignment.Center,
    ) {
        Text(title.firstOrNull { it.isLetter() }?.uppercase() ?: title.take(1), color = tone.ink,
            fontSize = if (size == 48.dp) 20.sp else (size.value * .42f).sp, fontWeight = FontWeight.Bold, maxLines = 1)
    }
}

internal enum class CoverKind(val bookmarkX: Dp, val bookmarkWidth: Dp, val bookmarkHeight: Dp) {
    Tile(16.dp, 10.dp, 18.dp), Mini(8.dp, 6.dp, 10.dp), Hero(20.dp, 12.dp, 20.dp),
}

/** 同一门课的缩略图、方块和头图共用色位及纹样，外层负责裁切圆角。 */
internal fun Modifier.courseCover(
    id: Long, tone: CourseTone, dark: Boolean, kind: CoverKind, radius: Dp, compact: Boolean = false,
) = drawWithCache {
    val w = size.width
    val h = size.height
    val mini = kind == CoverKind.Mini
    val gradient = Brush.linearGradient(
        0f to tone.wash0, .26f to tone.wash0, (if (mini) .62f else 1f) to tone.wash1,
        start = Offset.Zero, end = Offset(w * .37f, h),
    )
    val highlight = Brush.radialGradient(
        0f to Color.White.copy(alpha = if (dark) .07f else .75f), .58f to Color.White.copy(alpha = 0f),
        center = Offset.Zero, radius = maxOf(w, h) * 1.1f,
    )
    val motif = courseMotif(id)
    val unit = if (mini) w / 173f else 1.dp.toPx()
    val stroke = Stroke(unit.coerceAtLeast(1f))
    fun line(alpha: Float) = tone.pattern.copy(alpha = (alpha * 1.2f).coerceAtMost(if (compact) .18f else .22f))
    val ribbon = Path().apply {
        val x = kind.bookmarkX.toPx()
        val width = kind.bookmarkWidth.toPx()
        val y = kind.bookmarkHeight.toPx()
        moveTo(x, 0f)
        lineTo(x + width, 0f)
        lineTo(x + width, y)
        lineTo(x + width * .5f, y * .76f)
        lineTo(x, y)
        close()
    }
    val corner = Path().apply {
        moveTo(w - h * .55f, h)
        lineTo(w, h * .45f)
        lineTo(w, h)
        close()
    }
    onDrawBehind {
        if (compact) drawRect(tone.wash1) else {
            drawRect(gradient)
            drawRect(highlight)
        }
        if (!mini || w >= 29.dp.toPx()) when (motif) {
            0 -> {
                val center = Offset(w - h * .09f, h * .88f)
                listOf(.18f, .16f, .14f, .11f, .08f).forEachIndexed { i, alpha ->
                    drawCircle(line(alpha), h * (.21f + i * .065f), center, style = stroke)
                }
                drawCircle(tone.pattern.copy(alpha = if (compact) .32f else .8f), 3.5f * unit, Offset(w - 7 * unit, h * .67f))
            }
            1 -> {
                val step = 12 * unit
                val extent = h * .85f
                for (i in 0..(extent / step).toInt()) for (j in 0..(extent / step).toInt()) {
                    val dx = (i + .5f) * step
                    val dy = (j + .5f) * step
                    val strength = (1f - hypot(dx, dy) / extent).coerceAtLeast(0f)
                    if (strength > 0f) {
                        drawCircle(line(.30f * strength), (.9f * unit).coerceAtLeast(.6f), Offset(w - dx, h - dy))
                    }
                }
            }
            2 -> clipPath(corner) {
                repeat(6) {
                    val offset = (it - 2.5f) * 28f * unit
                    drawLine(line(.08f), Offset(w + offset, h), Offset(w + offset - h, 0f), 10 * unit)
                }
            }
            3 -> {
                val span = if (compact) minOf(h * .60f, w * .36f) else h
                val center = if (compact) Offset(w - .8f * span, h + .15f * span) else Offset(w - 1.2f * h, 1.15f * h)
                repeat(4) {
                    drawCircle(line(.14f), span * (.55f + it * .15f), center, style = stroke)
                }
            }
        }
        // 紧凑方块的标题从顶部开始，沿用同一课程纹样，留出标题和置顶标记的位置。
        if (compact) return@onDrawBehind
        if (w >= 36.dp.toPx()) drawPath(ribbon, tone.mark)
        val edge = 1.dp.toPx()
        if (!dark) drawRoundRect(
            tone.mark.copy(alpha = .16f), Offset(edge / 2, edge / 2), Size(w - edge, h - edge),
            CornerRadius(radius.toPx() - edge / 2), style = Stroke(edge),
        )
        drawRect(Color.White.copy(alpha = if (dark) .09f else .85f), size = Size(w, edge))
    }
}

/**
 * 学习页紧凑方块的投影，须放在 clip 之外。模糊结果由 painter 缓存，淡入淡出只改绘制透明度。
 * 布局切换的入场和共享转场都会给方块套半透明图层，并裁掉边界外的内容，所以等落定后再淡入。
 * 入场状态随列表项保存，滚动回来的方块不会重复淡入。
 */
@OptIn(ExperimentalSharedTransitionApi::class)
@Composable
private fun Modifier.tileShadow(dark: Boolean): Modifier {
    val transition = LocalCoverTransition.current
    var entered by rememberSaveable { mutableStateOf(false) }
    LaunchedEffect(Unit) {
        // CourseLayoutMotion 的各行在约 145 ms 内变为不透明。
        if (!entered) delay(160)
        entered = true
    }
    val settled = entered && (transition == null || !transition.scope.isTransitionActive &&
        transition.visibility.transition.run {
            currentState == EnterExitState.Visible && targetState == EnterExitState.Visible
        })
    val alpha = animateFloatAsState(if (settled) 1f else 0f, tween(if (settled) 160 else 60), label = "tile_shadow")
    val shadow = remember(dark) {
        DropShadowPainter(RoundedCornerShape(LiteSize.hero), Shadow(
            radius = 12.dp, spread = (-2).dp, offset = DpOffset(0.dp, 4.dp),
            color = if (dark) Color.Black.copy(alpha = .55f) else Color(0xFF14203C).copy(alpha = .14f),
        ))
    }
    return drawBehind { with(shadow) { draw(size, alpha = alpha.value) } }
}

@Composable
internal fun CourseCover(course: Course, pinned: Boolean, onChooseTone: () -> Unit, onClick: () -> Unit,
    compact: Boolean = false, nextLesson: String? = null) {
    val title = remember(course) { course.coverTitle() }
    val full = course.fullName.ifBlank { course.name }.ifBlank { title }
    val byline = course.instructors.joinToString("、").ifBlank { course.department }
    val tone = courseToneOf(course.id)
    val dark = LocalLiteColors.current.dark
    Column(
        Modifier.courseBounds(course.id, tiles = true).fillMaxWidth()
            .then(if (compact) Modifier.heightIn(min = 104.dp).tileShadow(dark) else Modifier.aspectRatio(1f))
            .clip(RoundedCornerShape(LiteSize.hero))
            .springClickable(
                scaleTarget = .97f, pressedColor = tone.ink.copy(alpha = .06f),
                onLongClick = onChooseTone, onLongClickLabel = "课程管理与配色", onClick = onClick,
            )
            .semantics { role = Role.Button }
            .courseCover(course.id, tone, dark, CoverKind.Tile, LiteSize.hero, compact)
            .padding(start = 16.dp, end = 12.dp, top = if (compact) 14.dp else 32.dp, bottom = 12.dp),
    ) {
        if (compact) {
            Text(course.name.ifBlank { full }, color = tone.ink, fontWeight = FontWeight.Bold, fontSize = 16.sp,
                lineHeight = 22.sp, maxLines = 2, overflow = TextOverflow.Ellipsis,
                modifier = Modifier.clearAndSetSemantics { contentDescription = full })
        } else BasicText(
            text = remember(title) { title.keepCoverGroups() },
            modifier = Modifier.weight(1f).fillMaxWidth().clearAndSetSemantics { contentDescription = full },
            style = MaterialTheme.typography.titleLarge.copy(
                color = tone.ink,
                fontWeight = FontWeight.Bold,
                lineHeight = 1.24.em,
            ),
            autoSize = CourseTitleSize,
            maxLines = 4,
            overflow = TextOverflow.Ellipsis,
        )
        Spacer(Modifier.size(8.dp))
        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.spacedBy(8.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Text(
                text = byline,
                modifier = Modifier.weight(1f),
                style = MaterialTheme.typography.labelMedium,
                color = tone.inkSoft,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            if (pinned) PinnedMark(tone.ink)
            else if (!compact) LiteIconView(LiteIcon.ChevronRight, tint = tone.inkSoft, size = 14.dp)
        }
        if (nextLesson != null) Text(nextLesson, color = tone.inkSoft, style = MaterialTheme.typography.labelMedium,
            modifier = Modifier.padding(top = 12.dp), maxLines = 1, overflow = TextOverflow.Ellipsis)
    }
}

@Composable
internal fun PinnedMark(tint: Color) {
    LiteIconView(LiteIcon.Thumbtack, tint, Modifier.semantics { contentDescription = "已置顶" }, size = 16.dp)
}

/** 先按真实字形试排，尽量避免末行落单；极长标题在 14sp 时由 BasicText 截断。 */
private data object CourseTitleSize : TextAutoSize {
    override fun TextAutoSizeLayoutScope.getFontSize(constraints: Constraints, text: AnnotatedString): TextUnit {
        for (size in listOf(20.sp, 18.sp, 16.sp)) {
            val result = performLayout(constraints, text, size)
            val last = result.lineCount - 1
            if (last < 0 || result.hasVisualOverflow || result.isLineEllipsized(last)) continue
            if (last == 0 || text.text.substring(result.getLineStart(last)).count { it != '\u2060' } > 1) return size
        }
        return 14.sp
    }
}
