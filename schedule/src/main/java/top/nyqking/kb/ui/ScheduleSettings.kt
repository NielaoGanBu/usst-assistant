package top.nyqking.kb.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import top.nyqking.kb.NextClassTile

class ScheduleProfile internal constructor(
    val dormStatus: String,
    val studentId: String?,
    val lastSync: java.time.Instant?,
    val missing: Int,
    val leadMinutes: Int?,
    val restricted: Boolean,
    val reminderPage: @Composable () -> Unit,
    val backgroundPage: @Composable () -> Unit,
    val aboutPage: @Composable () -> Unit,
    val onAppearance: () -> Unit,
    val onCalendar: () -> Unit,
)

@Composable
internal fun ScheduleStatus(syncing: Boolean, error: String?, refresh: () -> Unit) {
    val colors = LocalKbColors.current
    Column(
        Modifier.fillMaxWidth().padding(horizontal = 24.dp, vertical = 28.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        if (syncing) CircularProgressIndicator(Modifier.size(28.dp), color = colors.accent)
        else MenuIcon(MenuGlyph.EXAM, colors.muted, size = 32.dp)
        Text(
            if (syncing) "正在同步教务数据" else "尚未同步课表",
            color = colors.text, style = MaterialTheme.typography.titleMedium,
        )
        Text(
            if (syncing) "可先查看签到、作业和课程" else error ?: "使用当前学校会话获取本学期课表、考试与成绩",
            color = colors.muted, style = MaterialTheme.typography.bodyMedium,
        )
        if (!syncing) FilledTonalButton(onClick = refresh, Modifier.heightIn(min = 48.dp)) { Text("重新同步") }
    }
}

@Composable
internal fun WidgetPreview(schedule: top.nyqking.kb.Schedule?, now: java.time.ZonedDateTime, addTile: () -> Unit) {
    val colors = LocalKbColors.current
    Text("桌面小组件", Modifier.padding(start = 4.dp), color = colors.muted, fontSize = 15.sp, fontWeight = FontWeight.SemiBold)
    val countdown = top.nyqking.kb.WidgetModels.countdown(schedule, now.withZoneSameInstant(top.nyqking.kb.SCHOOL_ZONE).toLocalDateTime(), now.zone)
    Box(Modifier.fillMaxWidth().background(colors.accentSoft, RoundedCornerShape(22.dp)).padding(18.dp)) {
        Column(Modifier.fillMaxWidth().previewShadow().background(colors.surface, RoundedCornerShape(18.dp)).padding(16.dp),
            verticalArrangement = Arrangement.spacedBy(6.dp)) {
            Text(listOf(countdown.label, countdown.staticText).filter { it.isNotBlank() }.joinToString(" · "), color = colors.muted, fontSize = 13.sp)
            Text(countdown.title, color = colors.text, fontSize = 24.sp, fontWeight = FontWeight.Bold)
            Text(countdown.subtitle, color = colors.text, fontSize = 15.sp)
        }
    }
    Text("长按桌面空白处，在小组件中找到上理助手，选择需要的样式。", color = colors.muted, fontSize = 13.sp)
    if (NextClassTile.canAskToAdd()) {
        FilledTonalButton(onClick = addTile, modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp)) {
            Text("添加下拉快捷开关")
        }
    }
}
