import Combine
import SwiftUI

struct RootView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.scenePhase) private var phase
    private let clock = Timer.publish(every: 15, on: .main, in: .common).autoconnect()

    /// 扫码不是一个页面：点它直接打开相机，不离开当前标签。
    private var selection: Binding<AppModel.Tab> {
        Binding { model.tab } set: { if $0 == .scan { model.scanning = .any } else { model.tab = $0 } }
    }

    var body: some View {
        TabView(selection: selection) {
            NavigationStack { TodayView() }.tabItem { Label("今天", systemImage: "sun.max") }.tag(AppModel.Tab.today)
            NavigationStack { WeekView() }.tabItem { Label("课表", systemImage: "calendar") }.tag(AppModel.Tab.week)
            Color.clear.tabItem { Label("扫码", systemImage: "qrcode.viewfinder") }.tag(AppModel.Tab.scan)
            NavigationStack { StudyView() }.tabItem { Label("学习", systemImage: "book") }.badge(model.pending.count).tag(AppModel.Tab.study)
            NavigationStack { CampusView() }.tabItem { Label("校园", systemImage: "building.2") }.tag(AppModel.Tab.campus)
        }
        .tint(Ink.accent)
        .sheet(item: $model.panel) { panel in
            NavigationStack {
                switch panel {
                case .rollcalls: RollcallsView()
                case .settings: SettingsView()
                }
            }
            .modifier(ToastLayer()).modifier(GateSheet(active: true))
        }
        .fullScreenCover(item: $model.scanning) { target in NavigationStack { ScanView(target: target) } }
        .modifier(GateSheet(active: model.panel == nil && model.scanning == nil))
        .modifier(ToastLayer())
        .onReceive(clock) { date in if !model.isDemo { model.now = date } }
        .onChange(of: phase) { _, next in
            guard next == .active, !model.isDemo else { return }
            Task { await model.refresh(quiet: true) }
        }
    }
}

/// 登录页要盖在当前最上面的一层，否则已经打开面板时弹不出来。
struct GateSheet: ViewModifier {
    @EnvironmentObject private var model: AppModel
    let active: Bool
    func body(content: Content) -> some View {
        content.sheet(item: Binding { active ? model.gate : nil } set: { model.gate = $0 }) { gate in
            NavigationStack { SchoolSignInView(gate: gate) }
        }
    }
}

struct ToastLayer: ViewModifier {
    @EnvironmentObject private var model: AppModel
    func body(content: Content) -> some View {
        content.overlay(alignment: .top) {
            if let text = model.toast {
                Text(text).font(.subheadline.weight(.medium)).foregroundStyle(.white).multilineTextAlignment(.center)
                    .padding(.horizontal, 18).padding(.vertical, 12).background(Color(0x1B2436, 0x33415C), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .padding(.horizontal, 24).padding(.top, 8).onTapGesture { model.toast = nil }
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .task(id: text) {
                        UIAccessibility.post(notification: .announcement, argument: text)
                        try? await Task.sleep(nanoseconds: 3_500_000_000)
                        if !Task.isCancelled { model.toast = nil }
                    }
            }
        }
        .animation(.snappy, value: model.toast)
    }
}

/// 四个主页面共用的页头：标题、说明、签到和设置。
struct RootHeader<Title: View>: ViewModifier {
    @EnvironmentObject private var model: AppModel
    @ViewBuilder var title: Title

    func body(content: Content) -> some View {
        content.safeAreaInset(edge: .top, spacing: 0) {
            HStack(spacing: 8) {
                title
                Spacer(minLength: 8)
                let live = model.liveRollcalls.count
                Button { model.panel = .rollcalls } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "dot.radiowaves.left.and.right").font(.subheadline.weight(.semibold))
                        Text(live > 0 ? "签到 \(live)" : "签到").font(.subheadline.weight(.semibold)).monospacedDigit().fixedSize()
                    }
                    .foregroundStyle(live > 0 ? .white : Ink.navyIcon).padding(.horizontal, 14).frame(minHeight: 40)
                    .background(live > 0 ? Ink.signal : Ink.accentSoft, in: Capsule())
                }
                .accessibilityLabel(live > 0 ? "课堂签到，\(live) 场进行中" : "课堂签到")
                Button { model.panel = .settings } label: {
                    Image(systemName: "gearshape").font(.system(size: 19, weight: .medium)).foregroundStyle(Ink.text).frame(width: 44, height: 44)
                }
                .accessibilityLabel("设置")
            }
            .buttonStyle(CardButton())
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .padding(.leading, 20).padding(.trailing, 8).padding(.vertical, 6).frame(maxWidth: .infinity)
            .background(Ink.page.ignoresSafeArea())
        }
        .toolbar(.hidden, for: .navigationBar)
    }
}

struct HeaderText: View {
    let title: String, detail: String
    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(.title2.weight(.bold)).foregroundStyle(Ink.text).accessibilityAddTraits(.isHeader)
            if !detail.isEmpty { Text(detail).font(.footnote).foregroundStyle(Ink.muted).monospacedDigit().lineLimit(1) }
        }
    }
}

/// 没登录或登录失效时，在页面顶部给出唯一的下一步。
struct SignInBanner: View {
    @EnvironmentObject private var model: AppModel
    var body: some View {
        if model.learningExpired || !model.signedIn {
            Button { model.gate = .learning } label: {
                EntryRow(icon: "person.badge.key", title: model.signedIn ? "学校登录已失效" : "登录学校账号",
                         detail: model.signedIn ? "重新登录后继续签到和查看作业" : "同步作业、课件和课堂签到", trailing: "登录").card(12)
            }
            .buttonStyle(CardButton())
        }
    }
}
