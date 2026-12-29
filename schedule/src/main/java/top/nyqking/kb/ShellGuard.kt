package top.nyqking.kb

import android.os.Build
import androidx.annotation.Keep
import java.io.File
import java.util.concurrent.TimeUnit
import kotlin.system.exitProcess

/** 交给 shell 执行的固定命令。参数只有本应用的包名和系统用户号，不经过 sh 解析。 */
internal object ShellCommands {
    private val PACKAGE = Regex("[A-Za-z][A-Za-z0-9_]*(\\.[A-Za-z][A-Za-z0-9_]*)+")

    /**
     * 这些设置都由系统长期保存，手机重启、Shizuku 停止或卸载后仍然有效。
     */
    fun allow(pkg: String, uid: Int, sdk: Int = Build.VERSION.SDK_INT): List<List<String>> {
        val user = user(pkg, uid)
        fun op(name: String) = listOf("cmd", "appops", "set", "--user", user, pkg, name, "allow")
        return buildList {
            add(listOf("cmd", "deviceidle", "whitelist", "+$pkg"))
            add(op("RUN_IN_BACKGROUND"))
            if (sdk >= 28) add(op("RUN_ANY_IN_BACKGROUND"))
            // 33 起使用安装时即授予的 USE_EXACT_ALARM
            if (sdk in 31..32) add(op("SCHEDULE_EXACT_ALARM"))
            if (sdk >= 33) add(listOf("pm", "grant", "--user", user, pkg, "android.permission.POST_NOTIFICATIONS"))
            add(listOf("cmd", "notification", "allow_listener", "$pkg/${QuietKeeper::class.java.name}", user))
            // 小米自己增加的“自启动”开关。没有公开文档，体检里不据此打勾
            if (KeepAlive.brand() == "xiaomi") add(op("10008"))
        }
    }

    private fun user(pkg: String, uid: Int): String {
        require(pkg.length < 200 && PACKAGE.matches(pkg)) { "bad package" }
        require(uid % 100_000 in 10_000..19_999) { "bad uid" }
        return "${uid / 100_000}"
    }
}

/** 运行在 Shizuku 临时创建的 shell 进程里，用完即退出。这里不能使用依赖 Context 的接口。 */
@Keep
class ShellGuard : IShellGuard.Stub() {
    override fun destroy() {
        exitProcess(0)
    }

    override fun allow(packageName: String, uid: Int) = ShellCommands.allow(packageName, uid).forEach(::exec)

    /** 单条命令失败不影响其余几条。是否生效由 App 向系统查询，不看命令输出 */
    private fun exec(command: List<String>) {
        runCatching {
            val process = ProcessBuilder(command).redirectErrorStream(true).redirectOutput(File("/dev/null")).start()
            process.outputStream.close()
            if (!process.waitFor(10, TimeUnit.SECONDS)) process.destroy()
        }
    }
}
