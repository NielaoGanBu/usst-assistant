package top.nyqking.kb;

/** 由 Shizuku 以 shell 身份运行的服务。只做固定的一件事，不提供执行任意命令的入口。 */
interface IShellGuard {
    /** Shizuku 约定的销毁事务号 */
    void destroy() = 16777114;

    /** 放行通知、精确闹钟、电池、后台限制，并允许系统保持 QuietKeeper */
    void allow(String packageName, int uid) = 1;
}
