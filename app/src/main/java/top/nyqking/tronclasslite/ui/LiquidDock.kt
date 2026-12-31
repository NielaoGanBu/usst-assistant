package top.nyqking.tronclasslite.ui

import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.WindowInsetsSides
import androidx.compose.foundation.layout.only
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.lerp
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.unit.Density
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.foundation.layout.requiredSize
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.onClick
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlin.math.abs
import kotlin.math.roundToInt
import kotlin.math.sin
import kotlinx.coroutines.launch
import top.nyqking.kb.ui.floatingShadow
import top.nyqking.kb.ui.glassEdge
import top.nyqking.kb.ui.WeekToolbarSurface
import top.nyqking.tronclasslite.data.UpdatePolicy

enum class LiteTab(val label: String, val icon: LiteIcon) {
    Today("今天", LiteIcon.Today),
    Schedule("课表", LiteIcon.Calendar),
    Rollcall("签到", LiteIcon.Radar),
    Tasks("作业", LiteIcon.Task),
    Courses("课程", LiteIcon.Book),
    Tools("校园", LiteIcon.Tools);

    val academic get() = this == Today || this == Schedule || this == Tools
}

/** 扫码只占一个按钮，不分配 Pager 页码，预加载、拖动和外部通知都不能打开相机。 */
internal sealed interface DockItem {
    val label: String
    val icon: LiteIcon
    data object Scan : DockItem {
        override val label = "扫码"
        override val icon = LiteIcon.Scan
    }
}

internal enum class DockPage(
    val section: LiteTab, override val label: String = section.label, override val icon: LiteIcon = section.icon,
) : DockItem {
    Today(LiteTab.Today),

    Study(LiteTab.Tasks, "学习", LiteIcon.Book),
    Campus(LiteTab.Tools),
    Rollcall(LiteTab.Rollcall),
    Tasks(LiteTab.Tasks),
    Courses(LiteTab.Courses);

    operator fun contains(tab: LiteTab) = tab == section || (this == Today && tab == LiteTab.Schedule) || (this == Study && tab == LiteTab.Courses)

    fun target(previous: LiteTab): LiteTab =
        if (previous in this) previous else section

    companion object {
        private val campus = listOf(Today, Study, Campus)
        private val classroom = listOf(Rollcall, Tasks, Courses)
        fun pages(usst: Boolean) = if (usst) campus else classroom
        fun dock(usst: Boolean) = pages(usst)
    }
}

/** 相机始终在滑动轨道之外。 */
internal fun List<DockItem>.dragDestination(position: Float): Int =
    position.roundToInt().coerceIn(0, indexOfLast { it is DockPage })

// The pointer is measured from the leading edge. The animated index is measured
// from the first icon's centre. Without the half-slot correction each centre
// lands on the following tab after rounding.
internal fun dockLensPointerPosition(pointerX: Float, slotWidth: Float, count: Int): Float =
    (pointerX / slotWidth - .5f).coerceIn(0f, (count - 1).toFloat())

internal fun liquidGlassDockPreviewEnabled(debug: Boolean, versionName: String, code: Int): Boolean =
    debug || UpdatePolicy.previewCode(versionName) == code

internal interface DockRenderer {
    fun labelContrast(palette: LitePalette): Modifier

    @Composable
    fun calendarSwitch(): Modifier

    @Composable
    fun weekToolbar(): WeekToolbarSurface

    @Composable
    fun attendance(): Modifier

    @Composable
    fun Track(
        modifier: Modifier,
        tabs: List<DockPage>,
        selected: DockItem,
        externalProgress: Float?,
        onSelect: (DockItem) -> Unit,
        content: @Composable (Float) -> Unit,
    )

    @Composable
    fun Scanner()
}

internal val previewGlass get() = previewDock != null

/**
 * 全应用共用的悬浮底栏。
 * - 支持直接点击、沿底栏横向跟手拖拽、以及与全屏 HorizontalPager 1:1 实时联动；
 * - 滑动过程产生果冻弹性拉伸形变，切格时触发轻触觉刻度反馈。
 */
@Composable
internal fun LiquidGlassDock(
    selected: DockItem,
    liveRollcallCount: Int,
    todoCount: Int,
    onSelect: (DockItem) -> Unit,
    modifier: Modifier = Modifier,
    externalProgress: Float? = null,
    tabs: List<DockPage>,
) {
    val scanButton = DockPage.Today in tabs
    val p = LocalLiteColors.current
    val select by rememberUpdatedState(onSelect)
    Row(
        modifier = modifier
            .widthIn(max = 480.dp)
            .fillMaxWidth()
            // 左右安全区由应用根布局消费，底部只移动按钮，保留向下扩散的投影。
            .windowInsetsPadding(WindowInsets.safeDrawing.only(WindowInsetsSides.Bottom))
            .padding(horizontal = if (scanButton) 16.dp else 28.dp, vertical = 10.dp),
        horizontalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        val track = Modifier.weight(1f).height(LiteSize.dock)
        val labels: @Composable (Float) -> Unit = { position ->
            DockLabels(tabs, selected, position, liveRollcallCount, todoCount, select)
        }
        if (previewDock != null) {
            previewDock.Track(track, tabs, selected, externalProgress, select, labels)
        } else {
            ClassicDockTrack(track, tabs, selected, externalProgress, select, labels)
        }

        if (scanButton) {
            Box(
                Modifier.size(LiteSize.dock).floatingShadow(p.dark)
                    .clip(CircleShape)
                    .then(if (previewGlass) Modifier else Modifier.background(p.primary).glassEdge(Color.White.copy(alpha = .22f)))
                    .semantics {
                        role = Role.Button
                        contentDescription = "扫码"
                    }
                    .springClickable { select(DockItem.Scan) },
                contentAlignment = Alignment.Center,
            ) {
                previewDock?.Scanner()
                val ink = when {
                    !previewGlass -> p.onPrimary
                    p.dark -> lerp(p.primary, p.ink, .35f)
                    else -> p.primaryPressed
                }
                LiteIconView(LiteIcon.Scan, ink, size = 27.dp, strokeWidthDp = if (previewGlass) 2.3f else 2f)
            }
        }
    }
}

// 正式版和独立 beta 保留原有的玻璃、点击（含重复点击今天）和拖动。
@Composable
private fun ClassicDockTrack(
    modifier: Modifier,
    tabs: List<DockPage>,
    selected: DockItem,
    externalProgress: Float?,
    onSelect: (DockItem) -> Unit,
    content: @Composable (Float) -> Unit,
) {
    val p = LocalLiteColors.current
    val select by rememberUpdatedState(onSelect)
    val haptic = LocalHapticFeedback.current
    val scope = rememberCoroutineScope()
    val selectedIndex by rememberUpdatedState(tabs.indexOf(selected as? DockPage))
    val count = tabs.size
    val selectedIdx = tabs.indexOf(selected as? DockPage).coerceAtLeast(0)
    val shape = RoundedCornerShape(999.dp)

    val pillPos = remember { Animatable(selectedIdx.toFloat()) }
    var dragging by remember { mutableStateOf(false) }
    var dragSpeed by remember { mutableFloatStateOf(0f) }
    var lastHapticIndex by remember { mutableIntStateOf(selectedIdx) }

    LaunchedEffect(externalProgress, dragging) {
        if (!dragging && externalProgress != null) {
            val clamped = externalProgress.coerceIn(0f, (count - 1).toFloat())
            pillPos.snapTo(clamped)
            val nearest = clamped.roundToInt().coerceIn(0, count - 1)
            if (nearest != lastHapticIndex) {
                lastHapticIndex = nearest
                haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
            }
        }
    }

    LaunchedEffect(selectedIdx) {
        if (!dragging && externalProgress == null) {
            pillPos.animateTo(
                targetValue = selectedIdx.toFloat(),
                animationSpec = spring(dampingRatio = 1f, stiffness = 340f),
            )
            lastHapticIndex = selectedIdx
        }
    }

    val current = if (!dragging && externalProgress != null) {
        externalProgress.coerceIn(-0.08f, (count - 1) + 0.08f)
    } else {
        pillPos.value
    }
    val fractional = abs(current - current.roundToInt()).coerceIn(0f, 0.5f)
    val velocityBoost = (abs(pillPos.velocity) / 14f).coerceIn(0f, 0.35f)
    val dragBoost = (abs(dragSpeed) / 45f).coerceIn(0f, 0.25f)
    val jellyEnergy = (sin(fractional * Math.PI).toFloat() * 0.92f + velocityBoost + dragBoost).coerceIn(0f, 1f)

    val stretchX = 1f + jellyEnergy * 0.16f
    val squishY = 1f - jellyEnergy * 0.10f

    Surface(
        modifier = modifier.floatingShadow(p.dark),
        shape = shape,
        color = Color.Transparent,
        border = BorderStroke(.5.dp, p.glassBorder),
    ) {
        Box {
            if (android.os.Build.VERSION.SDK_INT >= 31 && androidx.compose.ui.platform.LocalView.current.isHardwareAccelerated) {
                GlassBackdropPane()
            } else Spacer(Modifier.matchParentSize().background(p.card))
            BoxWithConstraints(
                modifier = Modifier
                    .fillMaxSize()
                    .background(p.card.copy(alpha = .97f))
                    .background(Brush.verticalGradient(listOf(p.glassTop, p.glassBottom)))
                    .glassEdge(p.glassHighlight)
                    .padding(4.dp)
                    .pointerInput(tabs) {
                        // 一次按下只提交一次。纵向移出、多指和取消均不当作点按或换页。
                        awaitEachGesture {
                            val down = awaitFirstDown()
                            val slot = size.width / count.toFloat()
                            val start = (down.position.x / slot).toInt().coerceIn(tabs.indices)
                            var target = selectedIndex
                            try {
                                while (true) {
                                    val change = awaitPointerEvent().changes.singleOrNull() ?: break
                                    if (change.id != down.id || change.isConsumed) break
                                    val delta = change.position - down.position
                                    if (!dragging && delta.getDistance() > viewConfiguration.touchSlop) {
                                        if (abs(delta.y) >= abs(delta.x)) break
                                        dragging = true
                                    }
                                    if (dragging) {
                                        val position = (start + delta.x / slot).coerceIn(-.14f, (count - 1) + .14f)
                                        dragSpeed = change.position.x - change.previousPosition.x
                                        scope.launch { pillPos.snapTo(position) }
                                        val nearest = tabs.dragDestination(position)
                                        if (nearest != lastHapticIndex) {
                                            lastHapticIndex = nearest
                                            haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                                        }
                                        change.consume()
                                    }
                                    if (!change.pressed) {
                                        target = if (dragging) tabs.dragDestination(start + delta.x / slot) else start
                                        if (!dragging) haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                                        if (!dragging || target != selectedIndex) select(tabs[target])
                                        break
                                    }
                                }
                            } finally {
                                if (dragging) {
                                    dragging = false
                                    dragSpeed = 0f
                                    scope.launch { pillPos.animateTo(target.toFloat(), spring(.8f, 340f)) }
                                }
                            }
                        }
                    },
            ) {
                val slotWidth = maxWidth / count
                val density = LocalDensity.current
                val offsetPx = with(density) { (slotWidth * current).toPx() }

                // 跟手果冻滑动液态玻璃透镜胶囊
                Box(
                    modifier = Modifier
                        .offset { IntOffset(offsetPx.roundToInt(), 0) }
                        .width(slotWidth)
                        .fillMaxHeight()
                        .padding(horizontal = 2.dp)
                        .graphicsLayer {
                            scaleX = stretchX
                            scaleY = squishY
                        }
                        .clip(shape)
                        .background(p.primary.copy(alpha = if (p.dark) .16f else .10f)),
                )

                content(current)
            }
        }
    }
}

@Composable
private fun DockLabels(
    tabs: List<DockPage>,
    selected: DockItem,
    current: Float,
    liveRollcallCount: Int,
    todoCount: Int,
    select: (DockItem) -> Unit,
) {
    val p = LocalLiteColors.current
    val density = LocalDensity.current
    val active = when {
        !previewGlass -> p.primary
        p.dark -> lerp(p.primary, p.ink, .16f)
        else -> p.primaryPressed
    }
    val inactive = if (previewGlass) lerp(p.ink2, p.ink, if (p.dark) .30f else .50f) else p.ink2
    Row(modifier = Modifier.fillMaxSize()) {
        tabs.forEachIndexed { idx, tab ->
            val proximity = (1f - abs(current - idx)).coerceIn(0f, 1f)
            val tint by animateColorAsState(
                targetValue = if (proximity > 0.5f) active else inactive,
                animationSpec = tween(140),
                label = "dock_tint_$idx",
            )
            val badgeCount = when (tab) {
                DockPage.Rollcall -> liveRollcallCount
                DockPage.Study, DockPage.Tasks -> todoCount
                else -> 0
            }

            Box(
                modifier = Modifier
                    .weight(1f)
                    .semantics(mergeDescendants = true) {
                        role = Role.Tab
                        this.selected = selected == tab
                        if (badgeCount > 0) contentDescription = if (tab == DockPage.Rollcall)
                            "签到，$badgeCount 项进行中" else "${tab.label}，$badgeCount 项作业待交"
                        onClick { select(tab); true }
                    }
                    .fillMaxHeight()
                    .then(previewDock?.labelContrast(p) ?: Modifier),
                contentAlignment = Alignment.Center,
            ) {
                Column(
                    horizontalAlignment = Alignment.CenterHorizontally,
                    verticalArrangement = Arrangement.Center,
                ) {
                    // Keep badge measure and tab selection scale out of the label baseline.
                    val iconSize = if (density.fontScale > 1.5f) 22.dp else 24.dp
                    Box(Modifier.size(iconSize).graphicsLayer {
                        val scale = .95f + .07f * proximity
                        scaleX = scale
                        scaleY = scale
                    }) {
                        LiteIconView(
                            icon = tab.icon,
                            tint = tint,
                            size = iconSize,
                            strokeWidthDp = when {
                                proximity <= .5f -> 1.7f
                                previewGlass -> 2.2f
                                else -> 2f
                            },
                        )
                        if (badgeCount > 0) {
                            val scale = remember(badgeCount) { Animatable(.8f) }
                            LaunchedEffect(scale) { scale.animateTo(1f, spring(.46f, 420f)) }
                            val signal = tab == DockPage.Rollcall
                            val width = when {
                                signal -> 11.dp
                                badgeCount > 99 -> 31.dp
                                badgeCount > 9 -> 24.dp
                                else -> 19.dp
                            }
                            Box(
                                Modifier.align(Alignment.TopCenter).offset(x = 16.dp, y = (-3).dp)
                                    .requiredSize(width, if (signal) width else 19.dp)
                                    .clearAndSetSemantics {}
                                    .graphicsLayer { scaleX = scale.value; scaleY = scale.value }
                                    .background(p.raised, CircleShape).padding(1.5.dp)
                                    .background(if (signal) Color.Transparent else p.signal, CircleShape),
                                contentAlignment = Alignment.Center,
                            ) {
                                if (signal) SignalDot(8.dp)
                                else CompositionLocalProvider(LocalDensity provides Density(density.density, 1f)) {
                                    Text(
                                        if (badgeCount > 99) "99+" else badgeCount.toString(),
                                        color = p.onSignal, fontWeight = FontWeight.Bold,
                                        style = MaterialTheme.typography.labelMedium.copy(fontSize = 11.sp, lineHeight = 13.sp),
                                        maxLines = 1, softWrap = false,
                                    )
                                }
                            }
                        }
                    }
                    if (density.fontScale <= 1.5f) Spacer(Modifier.height(2.dp))
                    Text(
                        text = tab.label,
                        modifier = Modifier.fillMaxWidth(),
                        textAlign = androidx.compose.ui.text.style.TextAlign.Center,
                        color = tint,
                        style = MaterialTheme.typography.labelSmall,
                        lineHeight = 14.sp,
                        fontWeight = if (proximity > 0.5f) FontWeight.Bold else FontWeight.Medium,
                        maxLines = 1,
                    )
                }
            }
        }
    }
}
