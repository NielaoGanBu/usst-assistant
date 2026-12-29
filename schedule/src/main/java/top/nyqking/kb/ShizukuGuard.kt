package top.nyqking.kb

import android.app.Activity
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.ServiceConnection
import android.content.pm.PackageManager
import android.os.IBinder
import android.os.Process
import android.util.Log
import androidx.core.net.toUri
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.TimeoutCancellationException
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeout
import rikka.shizuku.Shizuku

/**
 * 用 Shizuku 一次性放行后台限制并授权 [QuietKeeper]。只在用户点击时使用一次，
 * 写入的都是系统长期保存的设置，之后 Shizuku 停止、手机重启都不影响。
 */
object ShizukuGuard {
    private const val TAG = "ShizukuGuard"
    private const val MANAGER = "moe.shizuku.privileged.api"
    private const val HOME = "https://shizuku.rikka.app/"
    private const val REQUEST = 4302

    enum class State { MISSING, STOPPED, OUTDATED, UNAUTHORIZED, READY }

    fun state(ctx: Context): State = runCatching {
        when {
            !Shizuku.pingBinder() -> if (launcher(ctx) == null) State.MISSING else State.STOPPED
            Shizuku.isPreV11() -> State.OUTDATED
            Shizuku.checkSelfPermission() == PackageManager.PERMISSION_GRANTED -> State.READY
            else -> State.UNAUTHORIZED
        }
    }.getOrDefault(State.STOPPED)

    private fun launcher(ctx: Context) = ctx.packageManager.getLaunchIntentForPackage(MANAGER)

    /** 打开 Shizuku；没装就打开它的官网 */
    fun openManager(activity: Activity): Boolean = runCatching {
        activity.startActivity(launcher(activity) ?: Intent(Intent.ACTION_VIEW, HOME.toUri()))
    }.isSuccess

    /** 弹出 Shizuku 的授权框。返回 false 表示之前选过“不再询问”，只能到 Shizuku 里改 */
    fun requestPermission(): Boolean = runCatching {
        if (Shizuku.shouldShowRequestPermissionRationale()) return false
        Shizuku.requestPermission(REQUEST)
        true
    }.getOrDefault(false)

    /** [onChange] 在 Shizuku 启动或停止时回调，[onAnswer] 在用户答复授权框后回调。返回取消监听的函数 */
    fun observe(onChange: () -> Unit, onAnswer: (Boolean) -> Unit): () -> Unit {
        val received = Shizuku.OnBinderReceivedListener { onChange() }
        val dead = Shizuku.OnBinderDeadListener { onChange() }
        val permission = Shizuku.OnRequestPermissionResultListener { code, result ->
            if (code == REQUEST) onAnswer(result == PackageManager.PERMISSION_GRANTED)
        }
        Shizuku.addBinderReceivedListener(received)
        Shizuku.addBinderDeadListener(dead)
        Shizuku.addRequestPermissionResultListener(permission)
        return {
            Shizuku.removeBinderReceivedListener(received)
            Shizuku.removeBinderDeadListener(dead)
            Shizuku.removeRequestPermissionResultListener(permission)
        }
    }

    /** 命令是否生效以系统自己的查询结果为准，返回放行后的体检结果 */
    suspend fun setUp(ctx: Context): Result<KeepAlive.Status> = withContext(Dispatchers.IO) {
        QuietKeeper.prepare(ctx)
        remote(ctx) { it.allow(ctx.packageName, Process.myUid()) }.map {
            // 系统保存通知使用权有短暂延迟
            repeat(15) { if (!QuietKeeper.isEnabled(ctx)) delay(200) }
            KeepAlive.status(ctx)
        }.also { if (!QuietKeeper.isEnabled(ctx)) QuietKeeper.turnOff(ctx) }
    }

    private suspend fun remote(ctx: Context, block: (IShellGuard) -> Unit): Result<Unit> {
        val connected = CompletableDeferred<IBinder>()
        val connection = object : ServiceConnection {
            override fun onServiceConnected(name: ComponentName?, service: IBinder?) {
                if (service != null) connected.complete(service)
            }

            override fun onServiceDisconnected(name: ComponentName?) {
                connected.completeExceptionally(IllegalStateException("service disconnected"))
            }
        }
        val args = Shizuku.UserServiceArgs(ComponentName(ctx.packageName, ShellGuard::class.java.name))
            .daemon(false).tag("setup").processNameSuffix("setup")
            .version(@Suppress("DEPRECATION") ctx.packageManager.getPackageInfo(ctx.packageName, 0).versionCode)
        return try {
            Shizuku.bindUserService(args, connection)
            block(IShellGuard.Stub.asInterface(withTimeout(20_000) { connected.await() }))
            Result.success(Unit)
        } catch (e: TimeoutCancellationException) {
            Result.failure(e)
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            Log.w(TAG, "shizuku call failed", e)
            Result.failure(e)
        } finally {
            withContext(NonCancellable) { runCatching { Shizuku.unbindUserService(args, connection, true) } }
        }
    }
}
