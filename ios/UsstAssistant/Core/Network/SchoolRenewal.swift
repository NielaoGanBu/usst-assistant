import Foundation

/// 畅课会话过期后的后台续登。只重走一遍学校统一认证的跳转，不接触密码。
/// 同时失败的请求只续一次；学校明确要求重新输密码后不再反复尝试，等用户登录后再恢复。
actor SchoolRenewal {
    private var generation = 0
    private var denied = false
    private var running: Task<Void, Error>?
    /// 当前应当登录的账号。续回来的是别人就不能用。
    private var owner: Int64?

    init(owner: Int64? = nil) { self.owner = owner }

    /// 发请求前取一次；失败时用它判断别的请求是否已经续好了。
    var mark: Int { generation }

    func renew(after mark: Int, _ work: @escaping @Sendable (Int64?) async throws -> Void) async throws {
        if mark != generation { return }
        if denied { throw SignInRequired() }
        if let running { return try await running.value }
        let owner = owner
        let task = Task {
            do {
                try await work(owner)
                try Task.checkCancellation()
                generation += 1
                running = nil
            } catch {
                if !Task.isCancelled {
                    if error is SignInRequired { denied = true }
                    running = nil
                }
                throw error
            }
        }
        running = task
        try await task.value
    }

    /// 用户刚登录过，重新允许续登。
    func reset(owner: Int64?) {
        self.owner = owner
        denied = false
        generation += 1
    }

    /// 退出登录：正在进行的续登不能再写回任何东西。
    func stop() {
        running?.cancel()
        running = nil
        owner = nil
        denied = true
        generation += 1
    }
}
