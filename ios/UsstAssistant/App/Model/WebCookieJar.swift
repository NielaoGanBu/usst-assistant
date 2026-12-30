import Foundation
import WebKit

/// 学校登录状态。接口请求只用 App 自己保存的这一份，不向 WebKit 现取：
/// WebKit 的网络进程空闲后会被系统挂起，那时读 Cookie 可能拖几秒，甚至一直不返回。
/// 学校网页打开前把这一份放进 WebKit，打开期间和关闭时再取回来。
@MainActor final class WebCookieJar: NSObject, CookieJar, WKHTTPCookieStoreObserver {
    private static let key = "school.cookies"
    private var store: WKHTTPCookieStore { WKWebsiteDataStore.default().httpCookieStore }
    private lazy var shelf = CookieShelf(data: (try? Keychain.read(Self.key)) ?? nil)
    private var pages = 0
    private var ready = false
    private var epoch = 0
    private var pulling: Task<Void, Never>?

    private func persist() { if let data = shelf.data { try? Keychain.write(Self.key, data) } }

    /// WebKit 没有按时回应时返回 nil，绝不让界面一直等下去。
    private func limited<T>(_ seconds: Double = 3, _ ask: (@escaping (T) -> Void) -> Void) async -> T? {
        let once = Once()
        return await withCheckedContinuation { (next: CheckedContinuation<T?, Never>) in
            func finish(_ value: T?) { if !once.done { once.done = true; next.resume(returning: value) } }
            ask { value in MainActor.assumeIsolated { finish(value) } }
            Task { try? await Task.sleep(nanoseconds: UInt64(seconds * 1e9)); finish(nil) }
        }
    }

    private func webCookies() async -> [HTTPCookie]? { await limited { done in store.getAllCookies { done($0) } } }
    private func put(_ cookie: HTTPCookie) async { _ = await limited { done in store.setCookie(cookie) { done(true) } } }
    private func drop(_ cookie: HTTPCookie) async { _ = await limited { done in store.delete(cookie) { done(true) } } }

    // MARK: 接口请求

    func header(for url: URL) async -> String { shelf.header(for: url) }

    func save(_ headers: [String: String], from url: URL) async {
        guard shelf.absorb(headers, from: url) else { return }
        persist()
        if pages > 0, ready { await push() }
    }

    func forget(host: String) async {
        shelf.forget(host: host)
        persist()
        if pages > 0, ready { await push() }
    }

    // MARK: 学校网页

    /// 网页加载前调用。
    func open() async {
        pages += 1
        if pages == 1 {
            await push()
            ready = true
            if pages > 0 { store.add(self) }
        }
    }

    func close() async {
        await pull()
        pages = max(0, pages - 1)
        if pages == 0 { ready = false; store.remove(self) }
    }

    private func push() async {
        guard let present = await webCookies() else { return }
        for cookie in present where CookieShelf.isSchool(cookie) && !shelf.has(cookie) { await drop(cookie) }
        for cookie in shelf.cookies where !present.contains(cookie) { await put(cookie) }
    }

    func pull() async {
        guard ready else { return }
        let mark = epoch
        guard let present = await webCookies(), mark == epoch else { return }
        shelf.replace(with: present)
        persist()
    }

    nonisolated func cookiesDidChange(in cookieStore: WKHTTPCookieStore) {
        Task { @MainActor in
            pulling?.cancel()
            pulling = Task {
                try? await Task.sleep(nanoseconds: 200_000_000)
                if !Task.isCancelled { await pull() }
            }
        }
    }

    /// 退出登录。本机这份立刻清掉；WebKit 里没来得及清的，下次打开网页前也会按空的来对齐。
    func clear() async {
        epoch += 1
        shelf = CookieShelf()
        try? Keychain.delete(Self.key)
        await push()
        let types = WKWebsiteDataStore.allWebsiteDataTypes(), site = WKWebsiteDataStore.default()
        guard let all: [WKWebsiteDataRecord] = await limited(3, { done in site.fetchDataRecords(ofTypes: types) { done($0) } }) else { return }
        let records = all.filter { $0.displayName.hasSuffix("usst.edu.cn") }
        if !records.isEmpty { _ = await limited { done in site.removeData(ofTypes: types, for: records) { done(true) } } }
    }
}

private final class Once { var done = false }
