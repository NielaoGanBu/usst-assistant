import SwiftUI
import WebKit

/// 学校自己的登录网页。账号、密码和验证码只在校方页面里输入，App 不读取也不保存。
struct SchoolSignInView: View {
    let gate: AppModel.Gate
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var status = ""
    @State private var checking = false
    @State private var pending: Task<Void, Never>?
    @State private var reload = 0

    private var address: URL {
        switch gate {
        case .learning: return URL(string: LearningAPI.site + "/login")!
        case .academic: return URL(string: SchoolPortal.Service.academic.entry)!
        case .dorm: return URL(string: SchoolPortal.dormLogin)!
        }
    }

    private var title: String {
        switch gate {
        case .learning: return "登录学校账号"
        case .academic: return "登录教务系统"
        case .dorm: return "登录宿舍系统"
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                if checking { ProgressView() } else { Image(systemName: "lock.shield").foregroundStyle(Ink.good) }
                Text(status.or("这是学校官方网页，密码不会经过本应用")).font(.footnote).foregroundStyle(Ink.muted)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16).padding(.vertical, 10).background(Ink.well)
            SchoolWebView(address: address, reload: reload, arrived: arrived)
        }
        .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
            ToolbarItem(placement: .primaryAction) { Button("我已登录") { check(manual: true) }.disabled(checking) }
            ToolbarItem(placement: .primaryAction) { Button { reload += 1 } label: { Image(systemName: "arrow.clockwise") }.accessibilityLabel("重新加载") }
        }
        .onDisappear { pending?.cancel() }
    }

    /// 网页到达学校的目标站点后自动核实，不用再点一次。
    private func arrived(_ url: URL) {
        let onLogin = url.path.split(separator: "/").contains { ["login", "auth", "authserver"].contains($0.lowercased()) || $0.contains("login_slogin") }
        let home: Bool
        switch gate {
        case .learning: home = LearningAPI.sameSite(url)
        case .academic: home = url.host == SchoolPortal.Service.academic.host
        case .dorm: home = url.host == SchoolPortal.Service.dorm.host
        }
        if home, !onLogin { check(manual: false) }
    }

    private func check(manual: Bool) {
        guard !checking else { return }
        pending?.cancel()
        pending = Task {
            if !manual { try? await Task.sleep(nanoseconds: 250_000_000) }
            guard !Task.isCancelled else { return }
            checking = true
            status = "正在同步学校会话…"
            defer { checking = false }
            do {
                try await model.confirm(gate)
                guard !Task.isCancelled else { return }
                dismiss()
            } catch is CancellationError {} catch is SignInRequired {
                status = manual ? "请先在下面完成学校登录" : ""
            } catch let error as ServiceError {
                status = error.message
            } catch { status = "验证失败，请检查网络后点「我已登录」重试" }
        }
    }
}

struct SchoolWebView: UIViewRepresentable {
    let address: URL
    let reload: Int
    var arrived: (URL) -> Void = { _ in }
    @EnvironmentObject private var model: AppModel

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> WKWebView {
        let web = WKWebView(frame: .zero, configuration: WKWebViewConfiguration())
        web.customUserAgent = SchoolHTTP.userAgent
        web.navigationDelegate = context.coordinator
        web.uiDelegate = context.coordinator
        web.allowsBackForwardNavigationGestures = true
        context.coordinator.reload = reload
        let jar = model.jar, address = address
        context.coordinator.jar = jar
        Task { await jar?.open(); web.load(URLRequest(url: address)) }
        return web
    }

    func updateUIView(_ web: WKWebView, context: Context) {
        context.coordinator.parent = self
        guard context.coordinator.reload != reload else { return }
        context.coordinator.reload = reload
        if web.url == nil { web.load(URLRequest(url: address)) } else { web.reload() }
    }

    static func dismantleUIView(_ web: WKWebView, coordinator: Coordinator) {
        web.stopLoading()
        // 先取回 Cookie 再放开网页，期间网页要活着。
        Task { await coordinator.jar?.close(); _ = web }
    }

    @MainActor final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        var parent: SchoolWebView
        var reload = 0
        var jar: WebCookieJar?
        init(_ parent: SchoolWebView) { self.parent = parent }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            guard let url = action.request.url, let scheme = url.scheme?.lowercased() else { return .cancel }
            if ["about", "data", "blob"].contains(scheme) { return .allow }
            if scheme == "https" { return .allow }
            // 学校入口偶尔跳到自己站点的明文地址，发出前换成 HTTPS。
            if scheme == "http", (action.request.httpMethod ?? "GET") == "GET", action.targetFrame?.isMainFrame ?? true,
               let safe = SchoolPortal.navigation(url.absoluteString).flatMap(URL.init) { webView.load(URLRequest(url: safe)) }
            return .cancel
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { if let url = webView.url { parent.arrived(url) } }

        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction,
                     windowFeatures: WKWindowFeatures) -> WKWebView? {
            webView.load(action.request)
            return nil
        }
    }
}

/// 没有原生页面的学校功能，在应用内打开学校网页，沿用当前登录。
struct SchoolPage: View {
    let title: String, address: URL
    @State private var reload = 0
    var body: some View {
        SchoolWebView(address: address, reload: reload).ignoresSafeArea(edges: .bottom)
            .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
            .toolbar { Button { reload += 1 } label: { Image(systemName: "arrow.clockwise") }.accessibilityLabel("重新加载") }
    }
}
