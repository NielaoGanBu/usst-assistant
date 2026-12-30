package top.nyqking.tronclasslite.ui

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.EnterExitState
import androidx.compose.animation.EnterTransition
import androidx.compose.animation.ExitTransition
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.drawscope.clipPath
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.core.net.toUri
import kotlinx.coroutines.launch
import top.nyqking.kb.ui.BathScanHandoff
import top.nyqking.kb.ui.LocalBathHandoff
import top.nyqking.kb.ui.ScannedBath
import top.nyqking.tronclasslite.data.AnswerOutcome
import top.nyqking.tronclasslite.data.SessionExpiredException

/** Resolve a generic web page first so a verified app link cannot route back into this activity. */
internal fun browserIntent(context: Context, url: String): Intent {
    val page = url.toUri()
    require(page.scheme in setOf("http", "https") && !page.host.isNullOrBlank())
    val generic = Intent(Intent.ACTION_VIEW, "https://example.invalid/".toUri())
        .addCategory(Intent.CATEGORY_BROWSABLE)
    val browser = generic.resolveActivity(context.packageManager)
    return Intent(Intent.ACTION_VIEW, page).addCategory(Intent.CATEGORY_BROWSABLE).apply {
        if (browser != null && browser.packageName != "android") setPackage(browser.packageName)
        else selector = generic
    }
}

internal fun scanSwipe(distance: Float, width: Int): Boolean =
    width > 0 && distance >= width * .16f

@Composable
internal fun Modifier.scanSwipeBack(onBack: () -> Unit): Modifier {
    val back by rememberUpdatedState(onBack)
    var drag by remember { mutableFloatStateOf(0f) }
    return pointerInput(Unit) {
        detectHorizontalDragGestures(
            onDragStart = { drag = 0f },
            onHorizontalDrag = { change, delta -> change.consume(); drag += delta },
            onDragCancel = { drag = 0f },
            onDragEnd = {
                if (scanSwipe(drag, size.width)) back()
                drag = 0f
            },
        )
    }.graphicsLayer { translationX = drag * .12f }
}

/** Reveal from the scan button. The closing layer cannot read frames or consume a second back. */
@Composable
internal fun ScanReveal(visible: Boolean, content: @Composable () -> Unit) {
    val density = LocalDensity.current
    val bottom = WindowInsets.navigationBars.getBottom(density)
    AnimatedVisibility(visible, enter = EnterTransition.None, exit = ExitTransition.None, label = "scan") {
        val reveal by transition.animateFloat(
            transitionSpec = { tween(if (targetState == EnterExitState.Visible) 420 else 280) },
            label = "scan radius",
        ) { if (it == EnterExitState.Visible) 1f else 0f }
        val path = remember { Path() }
        Box(Modifier.fillMaxSize().then(if (visible) Modifier else Modifier.clearAndSetSemantics {})
            .drawWithContent {
                if (reveal >= 1f) drawContent()
                else {
                    val initial = LiteSize.dock.toPx() / 2f
                    val center = Offset((size.width + minOf(size.width, 480.dp.toPx())) / 2 - 16.dp.toPx() - initial,
                        size.height - bottom - 10.dp.toPx() - initial)
                    val radius = initial + (center.getDistance() - initial) * reveal
                    path.reset()
                    path.addOval(Rect(center, radius))
                    clipPath(path) { this@drawWithContent.drawContent() }
                }
            }) { content() }
    }
}

@Composable
internal fun UnifiedScanPage(
    app: AppState,
    foreground: Boolean,
    onLeave: (DockPage?) -> Unit,
    actions: ScanActions = app.scanActions,
) {
    val p = LocalLiteColors.current
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val route = remember { app.currentRoute }
    val frames = remember { ScanFrames() }
    val connection = LocalBathHandoff.current
    var owner by remember { mutableStateOf<BathScanHandoff?>(null) }
    var result by remember { mutableStateOf<ScanCode?>(null) }
    var answer by remember { mutableStateOf<AnswerOutcome?>(null) }
    var webStatus by remember { mutableStateOf("") }
    var previous by remember { mutableStateOf<String?>(null) }
    var emptyFrames by remember { mutableIntStateOf(0) }
    var leaving by remember { mutableStateOf<(() -> Unit)?>(null) }
    val active by rememberUpdatedState(foreground)
    fun live() = active && app.currentRoute === route && leaving == null
    fun leave(page: DockPage?) {
        frames.pause()
        if (result is ScanCode.Bath && owner?.needsOrderCheck() == true) {
            leaving = { onLeave(page) }
        } else onLeave(page)
    }
    fun resume() {
        answer = null
        owner = null
        webStatus = ""
        result = null
    }
    fun read(raw: String): Boolean {
        if (!live() || result != null) return true
        emptyFrames = 0
        if (previous == raw) return false
        previous = raw
        val code = classifyScan(raw)
        result = code
        when (code) {
            is ScanCode.Attendance -> scope.launch {
                if (!live() || result !== code) return@launch
                try {
                    answer = app.signScanned(code.qr, actions)
                } catch (_: SessionExpiredException) {
                    if (app.currentRoute === route) app.handleExpired()
                }
            }
            is ScanCode.Bath -> owner = connection.takeIf { app.user != null }
            is ScanCode.Web -> webStatus = "网址"
            is ScanCode.Plain -> Unit
        }
        return true
    }
    BackHandler(enabled = app.currentRoute === route) { leave(null) }
    val code = result
    Surface(Modifier.fillMaxSize().pauseScanOnTouch(frames), color = if (code == null) Color(0xFF0C111C) else p.canvas) {
        Box {
            Box(Modifier.fillMaxSize().scanSwipeBack { leave(null) }) {
                if (code == null) {
                    ImmersiveBars()
                    ScanViewfinder(
                        frames, foreground, "扫一扫",
                        parentHandlesTouch = true,
                        hint = if (previous == null) "对准二维码，自动识别签到、洗浴或网址\n签到将直接提交，洗浴需确认后开水"
                            else "请移开上一个二维码，或对准新码",
                        onClose = { leave(null) },
                        onEmpty = { if (previous != null && ++emptyFrames >= 3) previous = null },
                        onRead = ::read,
                    )
                } else {
                    Column(Modifier.fillMaxSize().statusBarsPadding().navigationBarsPadding()) {
                        Row(Modifier.fillMaxWidth().height(LiteSize.bar).padding(horizontal = 12.dp),
                            verticalAlignment = Alignment.CenterVertically) {
                            GlassIconButton(LiteIcon.Close, { leave(null) }, label = "关闭扫码")
                            Text(if (code is ScanCode.Bath) "扫码洗浴" else "扫码结果",
                                style = MaterialTheme.typography.titleMedium, color = p.ink)
                        }
                        Column(Modifier.fillMaxWidth().weight(1f).verticalScroll(rememberScrollState()).padding(16.dp),
                            horizontalAlignment = Alignment.CenterHorizontally) {
                            Surface(Modifier.widthIn(max = 520.dp).fillMaxWidth(),
                                shape = RoundedCornerShape(LiteSize.section), color = p.card) {
                                Column(Modifier.padding(20.dp), verticalArrangement = Arrangement.spacedBy(14.dp)) {
                                    when (code) {
                                        is ScanCode.Bath -> {
                                            val login = owner
                                            if (login == null || login !== connection) {
                                                ResultHeading(LiteIcon.Tools, "住理洗浴设备")
                                                Text("设备编号  " + code.reference.value, color = p.ink)
                                                Text(if (connection == null) "请先在校园页登录住理生活，登录后再扫一次即可核对价格并开水。"
                                                    else "住理登录状态已变化，请重新扫码。", color = p.ink2,
                                                    style = MaterialTheme.typography.bodyLarge)
                                                if (connection == null) {
                                                    Button({ leave(DockPage.Campus) }, shape = RoundedCornerShape(LiteSize.card),
                                                        modifier = Modifier.fillMaxWidth().heightIn(min = 50.dp)) {
                                                        Text("去校园页登录", fontWeight = FontWeight.Bold)
                                                    }
                                                    TextButton(::resume, Modifier.fillMaxWidth()) { Text("继续扫码") }
                                                } else ContinueScan(::resume)
                                            } else ScannedBath(login, code.reference, foreground, ::live, ::resume)
                                        }
                                        is ScanCode.Attendance -> {
                                            val qr = code.qr
                                            val name = app.rollcalls.firstOrNull { it.id == qr.rollcallId }?.courseName
                                                ?: app.courses.firstOrNull { it.id == qr.courseId }?.name
                                            val outcome = answer
                                            ResultHeading(if (outcome?.ok == true) LiteIcon.Check else LiteIcon.Radar,
                                                outcome?.message ?: "正在签到…", outcome?.ok)
                                            Text(name?.takeIf { it.isNotBlank() } ?: "点名 #" + qr.rollcallId, color = p.ink2)
                                            if (outcome == null) LinearProgressIndicator(Modifier.fillMaxWidth())
                                            else ContinueScan(::resume)
                                        }
                                        is ScanCode.Web -> {
                                            ResultHeading(LiteIcon.External, webStatus)
                                            CopyableText(code.url)
                                            Button({
                                                if (live()) webStatus = actions.open(code) {
                                                    context.startActivity(browserIntent(context, it))
                                                }
                                            }, modifier = Modifier.fillMaxWidth().heightIn(min = 50.dp)) { Text("打开网址") }
                                            TextButton(::resume, Modifier.fillMaxWidth()) { Text("继续扫码") }
                                        }
                                        is ScanCode.Plain -> {
                                            ResultHeading(LiteIcon.Clip, "二维码内容")
                                            CopyableText(code.raw)
                                            ContinueScan(::resume)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
    leaving?.let { exit ->
        AlertDialog(
            onDismissRequest = { leaving = null },
            title = { Text("用水订单待核对") },
            text = { Text("离开页面不会结束用水。请确认现场水流并核对结算，也可稍后在住理生活继续处理。") },
            confirmButton = { TextButton({ leaving = null }) { Text("继续核对") } },
            dismissButton = { TextButton({ leaving = null; exit() }) { Text("离开扫码") } },
        )
    }
}

@Composable
private fun ResultHeading(icon: LiteIcon, title: String, ok: Boolean? = null) {
    val p = LocalLiteColors.current
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        val tint = when (ok) { true -> p.ok; false -> p.amber; null -> p.primary }
        Box(Modifier.size(44.dp).background(tint.copy(alpha = .1f), CircleShape), contentAlignment = Alignment.Center) {
            LiteIconView(icon, tint, size = 22.dp)
        }
        Text(title, style = MaterialTheme.typography.titleLarge, color = p.ink,
            modifier = Modifier.semantics { liveRegion = LiveRegionMode.Polite })
    }
}

@Composable
private fun CopyableText(value: String) {
    val p = LocalLiteColors.current
    val context = LocalContext.current
    var label by remember(value) { mutableStateOf("复制内容") }
    Text(value, Modifier.fillMaxWidth().background(p.cardAlt, RoundedCornerShape(14.dp)).padding(14.dp), color = p.ink)
    OutlinedButton(onClick = {
        label = runCatching {
            context.getSystemService(ClipboardManager::class.java)!!.setPrimaryClip(ClipData.newPlainText("二维码内容", value))
            "已复制"
        }.getOrDefault("复制失败，请重试")
    }, modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp)) { Text(label) }
}

@Composable
private fun ContinueScan(onClick: () -> Unit) {
    Button(onClick, modifier = Modifier.fillMaxWidth().heightIn(min = 50.dp), shape = RoundedCornerShape(LiteSize.card)) {
        Text("继续扫码", fontWeight = FontWeight.Bold)
    }
}
