package top.nyqking.kb

import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.os.Build
import android.service.notification.NotificationListenerService
import android.util.Log
import androidx.core.app.NotificationManagerCompat

/**
 * 静默保活。拥有通知使用权的服务由系统自己保持连接：开机时拉起，被清理后重连，不需要常驻通知，
 * 也不再依赖 Shizuku。这里只借用这个连接，不读取通知：没有重写任何接收通知的方法，
 * 清单里还排除了全部通知类型（Android 12 起由系统执行）。
 */
class QuietKeeper : NotificationListenerService() {
    private var lastCheck = 0L

    private val screen = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            val now = System.currentTimeMillis()
            if (now - lastCheck in 0 until 60_000L) return
            lastCheck = now
            val app = context.applicationContext
            // 亮屏时小组件的约定刷新已经错过，就地补上
            Thread { if (WidgetHealth.missedTick(app)) KeepAlive.resyncAll(app) }.start()
        }
    }

    override fun onCreate() {
        super.onCreate()
        val filter = IntentFilter(Intent.ACTION_SCREEN_ON)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            registerReceiver(screen, filter, Context.RECEIVER_NOT_EXPORTED)
        } else {
            registerReceiver(screen, filter)
        }
    }

    override fun onDestroy() {
        connected = null
        runCatching { unregisterReceiver(screen) }
        super.onDestroy()
    }

    override fun onListenerConnected() {
        connected = this
        val app = applicationContext
        Thread { KeepAlive.onAppStart(app) }.start()
    }

    override fun onListenerDisconnected() {
        connected = null
    }

    companion object {
        private const val TAG = "QuietKeeper"

        @Volatile
        private var connected: QuietKeeper? = null

        private fun component(ctx: Context) = ComponentName(ctx.packageName, QuietKeeper::class.java.name)

        /**
         * 以系统状态为准，用户在系统设置里收回授权后也随之显示为关闭。
         * 停用组件后，系统的授权名单可能晚一些才更新，所以两项都要看。
         */
        fun isEnabled(ctx: Context) = runCatching {
            ctx.packageManager.getComponentEnabledSetting(component(ctx)) == PackageManager.COMPONENT_ENABLED_STATE_ENABLED &&
                ctx.packageName in NotificationManagerCompat.getEnabledListenerPackages(ctx)
        }.getOrDefault(false)

        /** 清单里默认停用，没用过这项功能的人不会在系统的通知使用权列表里看到它 */
        internal fun prepare(ctx: Context) = setComponent(ctx, PackageManager.COMPONENT_ENABLED_STATE_ENABLED)

        /** 停用后系统立即断开，并收回通知使用权，不需要 Shizuku。再次开启要重新授权 */
        fun turnOff(ctx: Context) = setComponent(ctx, PackageManager.COMPONENT_ENABLED_STATE_DEFAULT)

        private fun setComponent(ctx: Context, state: Int) =
            ctx.packageManager.setComponentEnabledSetting(component(ctx), state, PackageManager.DONT_KILL_APP)

        /** 授权还在却没有连上时，请系统重新连接。App 启动、开机、定时检查和下拉快捷面板时都会走到 */
        internal fun connect(ctx: Context) {
            if (connected != null || !isEnabled(ctx)) return
            runCatching { requestRebind(component(ctx)) }.onFailure { Log.w(TAG, "rebind failed", it) }
        }
    }
}
