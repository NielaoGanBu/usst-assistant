import AlipaySDK
import UIKit
import WebKit

/// 支付宝官方 SDK。授权必须装有支付宝；付款时没装的话，由 SDK 决定是否改用网页。
/// 只在用户点了授权或付款后才使用，一次只处理一件事。
@MainActor final class Alipay: AlipayGateway {
    /// 支付宝跳回来用的地址，要和 Info.plist 里登记的一致。
    static let scheme = "top.nyqking.usst.alipay"

    private typealias Done = @Sendable ([AnyHashable: Any]?) -> Void
    private enum Kind { case auth, pay }
    private struct Waiting { let id = UUID(); let kind: Kind; let finish: CheckedContinuation<AlipayReply, Never> }
    private var waiting: Waiting?
    private var watch: Task<Void, Never>?
    private var observer: NSObjectProtocol?

    func authorize(_ info: String) async -> AlipayReply {
        guard UIApplication.shared.canOpenURL(URL(string: "alipays://")!) else { return .notInstalled }
        return await begin(.auth) { AlipaySDK.defaultService().auth_V2(withInfo: info, fromScheme: Self.scheme, callback: $0) }
    }

    func pay(_ order: String) async -> AlipayReply {
        await begin(.pay) { AlipaySDK.defaultService().payOrder(order, fromScheme: Self.scheme, callback: $0) }
    }

    /// 从支付宝跳回来。别的 App 也能打开这个地址，所以没有在等结果时一律不理。
    func open(_ url: URL) {
        guard let waiting, url.scheme?.lowercased() == Self.scheme, url.host == "safepay" else { return }
        let done = reply(to: waiting.id)
        switch waiting.kind {
        case .auth: AlipaySDK.defaultService().processAuth_V2Result(url, standbyCallback: done)
        case .pay: AlipaySDK.defaultService().processOrder(withPaymentResult: url, standbyCallback: done)
        }
    }

    private func begin(_ kind: Kind, _ start: (@escaping Done) -> Void) async -> AlipayReply {
        guard waiting == nil else { return .missing }
        AlipaySDK.defaultService().targetWindow = Self.windows.first(where: \.isKeyWindow)
        return await withCheckedContinuation { continuation in
            let next = Waiting(kind: kind, finish: continuation)
            waiting = next
            observer = NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.expect(within: 3) }
            }
            expect(within: 20)
            start(reply(to: next.id))
        }
    }

    private func reply(to id: UUID) -> Done {
        { [weak self] result in
            let reply = AlipayReply(status: Self.text(result?["resultStatus"]), result: Self.text(result?["result"]))
            Task { @MainActor in self?.finish(id, reply) }
        }
    }

    /// 用户自己切回来时支付宝不会给结果，不能一直等。SDK 的网页还开着就继续等它。
    private func expect(within seconds: Double) {
        guard let id = waiting?.id else { return }
        watch?.cancel()
        watch = Task { [weak self] in
            while true {
                try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                if Task.isCancelled { return }
                // 还在支付宝里，回来时会重新计时。
                guard UIApplication.shared.applicationState == .active else { return }
                if !Self.windows.contains(where: Self.showsPage) { self?.finish(id, .missing); return }
            }
        }
    }

    private func finish(_ id: UUID, _ reply: AlipayReply) {
        guard let done = waiting, done.id == id else { return }
        waiting = nil
        watch?.cancel()
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        done.finish.resume(returning: reply)
    }

    private static var windows: [UIWindow] { UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows) }
    private static func showsPage(_ view: UIView) -> Bool { !view.isHidden && (view is WKWebView || view.subviews.contains(where: showsPage)) }

    nonisolated private static func text(_ value: Any?) -> String { value.map { $0 as? String ?? "\($0)" } ?? "" }
}
