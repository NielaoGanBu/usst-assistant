package top.nyqking.kb.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.launch
import top.nyqking.kb.KeepAlive
import top.nyqking.kb.QuietKeeper
import top.nyqking.kb.ShizukuGuard
import top.nyqking.kb.ShizukuGuard.State

/** 自动保活：用 Shizuku 授权一次，之后由系统保持运行。[onChanged] 让外层重新体检 */
@Composable
internal fun QuietKeeperSection(
    resumeCount: Int,
    status: KeepAlive.Status,
    onShowToast: (String) -> Unit,
    onChanged: () -> Unit,
) {
    val context = LocalContext.current
    val app = context.applicationContext
    val activity = remember(context) { context.findActivity() }
    val scope = rememberCoroutineScope()
    var tick by remember { mutableIntStateOf(0) }
    var busy by remember { mutableStateOf(false) }
    val state = remember(resumeCount, tick) { ShizukuGuard.state(app) }

    fun work(block: suspend () -> Unit) {
        if (busy) return
        busy = true
        scope.launch {
            try {
                block()
            } finally {
                busy = false
                tick++
                onChanged()
            }
        }
    }

    fun setUp() = work {
        onShowToast(setUpMessage(ShizukuGuard.setUp(app).getOrNull()))
    }

    DisposableEffect(Unit) {
        // 同意授权后直接完成设置，不用再点一次
        val stop = ShizukuGuard.observe(onChange = { tick++ }, onAnswer = { ok -> if (ok) setUp() else tick++ })
        onDispose { stop() }
    }

    QuietKeeperCard(
        state = state,
        on = status.quietKeeper,
        busy = busy,
        onTurnOn = {
            when {
                state == State.READY -> setUp()
                state == State.UNAUTHORIZED -> if (!ShizukuGuard.requestPermission()) {
                    activity?.let(ShizukuGuard::openManager)
                    onShowToast("请在 Shizuku 的“已授权应用”里打开上理助手，再回来开启")
                }
                activity == null || !ShizukuGuard.openManager(activity) -> onShowToast("打不开 Shizuku，请手动打开")
            }
        },
        onTurnOff = {
            QuietKeeper.turnOff(app)
            onShowToast("自动保活已关闭")
            onChanged()
        },
    )
}

/** 按放行后的实际体检结果说明，不凭命令是否发出下结论 */
internal fun setUpMessage(status: KeepAlive.Status?): String {
    if (status == null) return "没有设置成功，请确认 Shizuku 正在运行"
    if (!status.quietKeeper) return "系统没有允许自动保活，请重试一次"
    val left = buildList {
        if (!status.notifications) add("通知")
        if (!status.exactAlarms) add("闹钟和提醒")
        if (!status.batteryUnrestricted || status.backgroundRestricted) add("电池")
    }
    return if (left.isEmpty()) "自动保活已开启，以后不再需要 Shizuku" else "自动保活已开启。${left.joinToString("、")}请在上面的清单里手动设置"
}

@Composable
internal fun QuietKeeperCard(
    state: State,
    on: Boolean,
    busy: Boolean,
    onTurnOn: () -> Unit,
    onTurnOff: () -> Unit,
) {
    val colors = LocalKbColors.current
    val quiet = on || state == State.MISSING
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(16.dp))
            .background(colors.surfaceSubtle)
            .border(1.dp, colors.border, RoundedCornerShape(16.dp))
            .padding(horizontal = 14.dp, vertical = 12.dp),
    ) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Column(Modifier.weight(1f)) {
                Text(if (on) "自动保活已开启" else "自动保活", fontSize = 14.sp, fontWeight = FontWeight.SemiBold, color = colors.text)
                Spacer(Modifier.height(2.dp))
                Text(
                    when {
                        on -> "开机自动启动，被清理后由系统重新拉起，不再需要 Shizuku。手机有“自启动”开关的，也请打开一次。"
                        else -> when (state) {
                            State.MISSING -> "用 Shizuku 授权一次即可长期生效，之后不再依赖它。没有安装也不影响，按上面的清单设置就行。"
                            State.STOPPED -> "用 Shizuku 授权一次即可长期生效。Shizuku 还没有运行，请先打开它并启动服务。"
                            State.OUTDATED -> "Shizuku 版本太旧，请先更新。"
                            State.UNAUTHORIZED, State.READY -> "用 Shizuku 授权一次即可长期生效，之后不再依赖它。"
                        }
                    },
                    fontSize = 12.sp, lineHeight = 16.sp, color = colors.muted,
                )
            }
            Spacer(Modifier.width(10.dp))
            Box(
                modifier = Modifier
                    .clip(RoundedCornerShape(999.dp))
                    .background(if (quiet) colors.surface else colors.accent)
                    .border(1.dp, if (quiet) colors.border else colors.accent, RoundedCornerShape(999.dp))
                    .bouncyClick(enabled = !busy, role = Role.Button, onClick = if (on) onTurnOff else onTurnOn)
                    .heightIn(min = 32.dp)
                    .padding(horizontal = 12.dp, vertical = 7.dp),
                contentAlignment = Alignment.Center,
            ) {
                Text(
                    when {
                        busy -> "处理中"
                        on -> "关闭"
                        state == State.READY -> "开启"
                        state == State.MISSING -> "了解"
                        state == State.UNAUTHORIZED -> "授权并开启"
                        else -> "打开"
                    },
                    fontSize = 12.sp,
                    fontWeight = FontWeight.SemiBold,
                    color = if (quiet) colors.text else colors.onAccent,
                )
            }
        }
        // 占用的是一项敏感权限，开启前先说清楚
        if (!on) {
            Spacer(Modifier.height(8.dp))
            Text(
                "开启时会放行通知、闹钟和电池，并使用系统的“通知使用权”保持运行，但不读取任何通知。",
                fontSize = 12.sp, lineHeight = 16.sp, color = colors.muted,
            )
        }
    }
}
