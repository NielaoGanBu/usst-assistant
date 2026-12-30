package top.nyqking.tronclasslite

import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.os.Build
import android.os.Bundle
import android.os.Trace
import android.view.Window
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.lifecycle.lifecycleScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import top.nyqking.kb.ScheduleNavigation
import top.nyqking.kb.ShareCodec
import top.nyqking.tronclasslite.data.NoticeCenter
import top.nyqking.tronclasslite.data.NoticeDelivery
import top.nyqking.tronclasslite.data.Store
import top.nyqking.tronclasslite.ui.LiteTab
import top.nyqking.tronclasslite.ui.StartupSplash
import top.nyqking.tronclasslite.ui.TronClassLiteRoot

/** 对外动作绑定语义目标，分页顺序与底栏数量改变时保持兼容。 */
internal fun campusAction(action: String?): LiteTab? = when (action) {
    MainActivity.OPEN_ROLLCALL -> LiteTab.Rollcall
    ScheduleNavigation.TODAY -> LiteTab.Today
    ScheduleNavigation.WEEK -> LiteTab.Schedule
    ScheduleNavigation.SELECTION -> LiteTab.Tools
    else -> null
}

/** 首次打开偏好文件、创建目录和解码本地收件箱都在后台完成。这里不等待任何网络请求。 */
internal suspend fun openLocalStore(context: Context): Store = withContext(Dispatchers.IO) {
    Trace.beginSection("USST.openLocalStore")
    try {
        val store = Store(context)
        store.themeMode // 等首次偏好加载完成，避免首帧在主线程等待 XML。
        NoticeCenter.get(context)
        store
    } finally {
        Trace.endSection()
    }
}

/** Dock 自行提供导航键底色。离开主页时恢复 enableEdgeToEdge 设置的保护。 */
@Suppress("DEPRECATION")
internal fun Window.useHomeNavigationBar(): () -> Unit {
    // Android 10 起默认开启三键对比度遮罩，早期版本由 AndroidX 直接给导航栏上色。
    val contrast = Build.VERSION.SDK_INT >= 29 && isNavigationBarContrastEnforced
    val color = if (Build.VERSION.SDK_INT < 35) navigationBarColor else Color.TRANSPARENT
    val divider = if (Build.VERSION.SDK_INT in 28..34) navigationBarDividerColor else Color.TRANSPARENT
    if (Build.VERSION.SDK_INT >= 29) isNavigationBarContrastEnforced = false
    if (Build.VERSION.SDK_INT < 35) navigationBarColor = Color.TRANSPARENT
    if (Build.VERSION.SDK_INT in 28..34) navigationBarDividerColor = Color.TRANSPARENT
    return {
        if (Build.VERSION.SDK_INT >= 29) isNavigationBarContrastEnforced = contrast
        if (Build.VERSION.SDK_INT < 35) navigationBarColor = color
        if (Build.VERSION.SDK_INT in 28..34) navigationBarDividerColor = divider
    }
}

class MainActivity : ComponentActivity() {
    companion object {
        const val OPEN_ROLLCALL = "top.nyqking.tronclasslite.OPEN_ROLLCALL"
    }

    private var rootMounted = false
    private var rollcallRequest by mutableIntStateOf(0)
    private var rollcallSequence = 0
    private var requestedPage by mutableStateOf<LiteTab?>(null)
    private var sharedSchedule by mutableStateOf<String?>(null)
    private var noticeTarget by mutableStateOf<Long?>(null)

    private fun route(request: Intent) {
        // 只识别本机导航动作和白名单内的课表分享，不接收外部传来的账号或地址。
        noticeTarget = null
        if (request.action == NoticeDelivery.ACTION) {
            val id = request.getLongExtra(NoticeDelivery.ID, 0L)
            if (id == 0L) return
            requestedPage = null
            rollcallRequest = 0
            sharedSchedule = null
            noticeTarget = id
            return
        }
        when (val page = campusAction(request.action)) {
            LiteTab.Rollcall -> {
                requestedPage = null
                sharedSchedule = null
                rollcallRequest = ++rollcallSequence
            }
            null -> if (request.action == Intent.ACTION_VIEW) {
                val payload = ShareCodec.payloadOf(request.data)
                if (payload == null) {
                    android.widget.Toast.makeText(this, "课表分享链接无效或不完整", android.widget.Toast.LENGTH_SHORT).show()
                } else {
                    requestedPage = null
                    rollcallRequest = 0
                    sharedSchedule = payload
                }
            }
            else -> {
                rollcallRequest = 0
                sharedSchedule = null
                requestedPage = page
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        route(intent)
    }

    override fun onSaveInstanceState(outState: Bundle) {
        super.onSaveInstanceState(outState)
        // 本机数据加载期间旋转屏幕时，保留已过滤、还未交给 Compose 的目标。不要重放已消费的 Intent。
        if (!rootMounted) {
            outState.putString("startup.page", requestedPage?.name)
            outState.putString("startup.share", sharedSchedule)
            noticeTarget?.let { outState.putLong("startup.notice", it) }
            outState.putBoolean("startup.rollcall", rollcallRequest != 0)
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        var prepared by mutableStateOf<Store?>(null)
        lifecycleScope.launch { prepared = openLocalStore(applicationContext) }
        if (savedInstanceState == null) route(intent) else {
            requestedPage = savedInstanceState.getString("startup.page")?.let { name -> LiteTab.entries.find { it.name == name } }
            sharedSchedule = savedInstanceState.getString("startup.share")
            noticeTarget = savedInstanceState.getLong("startup.notice").takeIf { it != 0L }
            if (savedInstanceState.getBoolean("startup.rollcall")) rollcallRequest = ++rollcallSequence
        }
        enableEdgeToEdge()

        setContent {
            val store = prepared
            if (store == null) {
                StartupSplash(connecting = false, themeReady = false)
                return@setContent
            }
            SideEffect { rootMounted = true }
            TronClassLiteRoot(
                store = store,
                rollcallRequest = rollcallRequest,
                requestedPage = requestedPage,
                onPageHandled = { requestedPage = null },
                sharedSchedule = sharedSchedule,
                onShareHandled = { sharedSchedule = null },
                noticeTarget = noticeTarget, onNoticeHandled = { noticeTarget = null },
            )
        }
    }
}
