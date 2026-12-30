package top.nyqking.kb

import android.content.Context

/**
 * 持久化尚未完成的内容切换。完成整次更新后才会改约下一次，进度广播不能代替边界更新。
 * 三分钟宽限只用于后台限制提示，实际补刷由 WidgetRefreshPlan 在边界当分钟判断。
 */
object WidgetHealth {
    private const val PREFS = "widget_health"
    private const val EXPECTED = "expected_at"   // 约好的上课 / 下课刷新（毫秒）
    private const val SHOWN = "hint_shown_at"
    private const val OFF = "hint_off"
    private const val GRACE_MS = 3 * 60_000L
    private const val REMIND_MS = 24 * 3600_000L // 没点“不再提示”时，最多一天提醒一次

    private fun prefs(ctx: Context) = ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    fun expectTick(ctx: Context, at: Long) = prefs(ctx).edit().putLong(EXPECTED, at).apply()

    /** 进程冷启动时，其他已有闹钟可以直接判断是否需要顺带补刷。 */
    internal fun boundaryDue(ctx: Context, now: Long = System.currentTimeMillis()): Boolean {
        val expected = prefs(ctx).getLong(EXPECTED, 0)
        return expected > 0 && now >= expected
    }

    /** 桌面上有小组件，而约好的那次刷新过了 3 分钟还没完成 */
    fun missedTick(ctx: Context, now: Long = System.currentTimeMillis()): Boolean =
        boundaryDue(ctx, now - GRACE_MS) && WidgetUpdater.hasAnyWidget(ctx)

    /**
     * 在 App 回到前台、还没重新约刷新之前调用：漏了刷新、用户没关提示、一天内没提醒过，
     * 返回 true 并记下这次提醒，由界面弹出“后台运行”面板，告诉用户这台手机要改哪里。
     */
    fun shouldHint(ctx: Context): Boolean {
        val p = prefs(ctx)
        if (!missedTick(ctx) || p.getBoolean(OFF, false)) return false
        if (System.currentTimeMillis() - p.getLong(SHOWN, 0) < REMIND_MS) return false
        p.edit().putLong(SHOWN, System.currentTimeMillis()).apply()
        return true
    }

    fun isHintOff(ctx: Context): Boolean = prefs(ctx).getBoolean(OFF, false)

    fun setHintOff(ctx: Context, off: Boolean) = prefs(ctx).edit().putBoolean(OFF, off).apply()
}
