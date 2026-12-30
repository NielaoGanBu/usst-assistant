package top.nyqking.tronclasslite.ui

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.provider.Settings
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Surface
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.text.font.FontWeight
import androidx.core.content.ContextCompat
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import top.nyqking.tronclasslite.RollcallWatch

@Composable
internal fun AttendanceSettings(watch: RollcallWatch) {
    val context = LocalContext.current
    val p = LocalLiteColors.current
    val active by RollcallWatch.running.collectAsStateWithLifecycle()
    var vibrate by remember(watch) { mutableStateOf(watch.store.vibrateOnRollcall) }
    var needsSettings by remember(watch) { mutableStateOf(false) }
    val permission = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { allowed ->
        needsSettings = !allowed || !watch.notificationsEnabled()
        if (!needsSettings) watch.start()
    }

    Surface(shape = RoundedCornerShape(14.dp), color = p.card) {
        Column(Modifier.fillMaxWidth().padding(horizontal = 16.dp)) {
            AttendanceSwitch(LiteIcon.Radar, "上课防漏签", "后台约每 18 秒检查一次，2 小时后自动停止", active?.watch === watch) { enable ->
                when {
                    !enable -> watch.stop()
                    Build.VERSION.SDK_INT >= 33 && ContextCompat.checkSelfPermission(
                        context, Manifest.permission.POST_NOTIFICATIONS,
                    ) != PackageManager.PERMISSION_GRANTED -> permission.launch(Manifest.permission.POST_NOTIFICATIONS)
                    !watch.notificationsEnabled() -> needsSettings = true
                    else -> {
                        needsSettings = false
                        watch.start()
                    }
                }
            }
            HorizontalDivider(Modifier.padding(start = 34.dp), color = p.line)
            val monitoring = active?.watch === watch
            AttendanceSwitch(LiteIcon.Bell, "新点名震动", if (monitoring) "仅提醒本次登录后新出现的未签到点名" else "开启上课防漏签后可调整",
                vibrate, enabled = monitoring) {
                watch.store.vibrateOnRollcall = it
                vibrate = it
            }
            if (needsSettings) {
                TextButton(onClick = {
                    context.startActivity(Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                        .putExtra(Settings.EXTRA_APP_PACKAGE, context.packageName))
                }) { Text("请允许通知后再开启 · 前往系统设置") }
            }
        }
    }
}

@Composable
private fun AttendanceSwitch(icon: LiteIcon, title: String, subtitle: String, checked: Boolean, enabled: Boolean = true, change: (Boolean) -> Unit) {
    val p = LocalLiteColors.current
    Row(
        Modifier.fillMaxWidth().semantics {
            if (!enabled) stateDescription = if (checked) "偏好已开启" else "偏好已关闭"
        }.toggleable(checked, enabled = enabled, role = Role.Switch, onValueChange = change)
            .padding(vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        LiteIconView(icon, p.accent, size = 21.dp)
        Column(Modifier.weight(1f).padding(start = 10.dp, end = 12.dp)) {
            Text(title, color = p.ink, fontSize = 16.sp, lineHeight = 22.sp, fontWeight = FontWeight.Medium)
            Text(subtitle, color = p.ink2, fontSize = 13.sp, lineHeight = 18.sp)
        }
        if (enabled) {
            Switch(checked, onCheckedChange = null, colors = top.nyqking.kb.ui.campusSwitchColors(p.dark, p.primary))
        } else {
            Text("未生效", color = p.ink2, fontSize = 14.sp, fontWeight = FontWeight.Medium)
        }
    }
}
