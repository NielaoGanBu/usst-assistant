import SwiftUI
import WebKit

struct ZhuliView: View {
    @ObservedObject var account: WhxinnaAccount
    var body: some View {
        Group {
            if let connection = account.login.connection { Wallet(account: account, connection: connection, control: account.water(connection)).id(ObjectIdentifier(connection)) } else {
                Page { ZhuliSignIn(account: account) }
            }
        }
        .navigationTitle("住理生活").navigationBarTitleDisplayMode(.inline)
    }
}

private struct Wallet: View {
    let account: WhxinnaAccount
    let connection: WalletConnection
    @ObservedObject var control: BathController
    @EnvironmentObject private var model: AppModel
    @State private var balance: WalletBalance?
    @State private var problem = ""
    @State private var leaving = false
    @State private var charging = false

    private var watering: Bool { control.state.busy || control.state.use.map { !$0.terminal } == true }

    var body: some View {
        Page {
            if let use = control.state.use, !use.terminal {
                NavigationLink { BathRoute(reference: nil, account: account) } label: {
                    HStack { VStack(alignment: .leading, spacing: 2) { Text(use.title).font(.headline); Text(use.feeText).font(.subheadline).monospacedDigit() }; Spacer(); Text(use.canEnd ? "查看并结束" : "核对用水").font(.subheadline.weight(.semibold)); Image(systemName: "chevron.right").font(.footnote.weight(.semibold)) }
                        .foregroundStyle(Ink.signalText).padding(16).background(Ink.signalSoft, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
                }
                .buttonStyle(CardButton())
            } else if control.state.problem == .storage { Notice(text: BathProblem.storage.hint) }
            VStack(alignment: .leading, spacing: 6) {
                Text(connection.projectName).font(.subheadline.weight(.medium)).foregroundStyle(Ink.onHeroMuted)
                if let balance {
                    Text("¥\(Fmt.money(balance.availableFen))").font(.system(size: 40, weight: .bold)).monospacedDigit()
                    Text(["可用余额", balance.giftFen > 0 ? "含赠送 ¥\(Fmt.money(balance.giftFen))" : "", balance.frozenFen > 0 ? "冻结 ¥\(Fmt.money(balance.frozenFen))" : ""].filter { !$0.isEmpty }.joined(separator: " · ")).font(.subheadline).foregroundStyle(Ink.onHeroMuted)
                } else if problem.isEmpty { ProgressView().tint(.white).padding(.vertical, 12) } else { Text(problem).font(.subheadline).padding(.vertical, 8) }
            }
            .foregroundStyle(.white).padding(20).frame(maxWidth: .infinity, alignment: .leading).background(Ink.hero, in: RoundedRectangle(cornerRadius: Radius.hero, style: .continuous))
            Button { model.scanning = .water } label: { Label("扫码洗浴", systemImage: "qrcode.viewfinder") }.buttonStyle(FilledButton())
            if model.alipay != nil {
                RechargeButton(control: account.recharge(connection), blocked: watering) { charging = true }
            }
            Text(model.alipay == nil ? "扫码只核对设备和价格，确认后才会开水。充值请使用官方住理生活。" : watering ? "用水订单结清后才能充值。" : "扫码只核对设备和价格，确认后才会开水。").font(.footnote).foregroundStyle(Ink.muted)
            Button("退出住理") { leaving = true }.buttonStyle(SoftButton(ink: Ink.signalText, fill: Ink.card)).padding(.top, 8)
        }
        .refreshable { await load() }
        .navigationDestination(isPresented: $charging) {
            if let alipay = model.alipay { RechargeView(control: account.recharge(connection), alipay: alipay, balance: balance?.availableFen) { await load() } }
        }
        .task { await load() }
        .confirmationDialog("退出住理？", isPresented: $leaving, titleVisibility: .visible) { Button("退出", role: .destructive) { account.signOut() } } message: {
            Text(control.state.unresolved ? "还有用水订单没有结清，退出不会停水。请先结束用水。" : "学校账号和课表不受影响。")
        }
    }

    private func load() async {
        await control.checkOrder()
        do { balance = try await account.balance(connection); problem = "" } catch is CancellationError {} catch {
            problem = "\(BathProblem(error).title)，余额没有更新"
        }
    }
}

private struct RechargeButton: View {
    @ObservedObject var control: RechargeController
    let blocked: Bool
    let open: () -> Void
    var body: some View {
        if control.state.unresolved {
            Button(action: open) { Label("充值待核对", systemImage: "exclamationmark.circle") }.buttonStyle(SoftButton(ink: Ink.signalText, fill: Ink.signalSoft))
        } else {
            Button(action: open) { Label("余额充值", systemImage: "yensign.circle") }.buttonStyle(SoftButton()).disabled(blocked)
        }
    }
}

/// 支付宝授权，或手机号加住理密码登录。密码用完即弃，不保存。
struct ZhuliSignIn: View {
    @ObservedObject var account: WhxinnaAccount
    @EnvironmentObject private var model: AppModel
    @State private var authorizing = false
    @State private var authProblem = ""
    @State private var phone = ""
    @State private var password = ""
    @State private var captcha = ""
    @State private var picture: String?
    @State private var problem = ""
    @State private var busy = false
    @FocusState private var focus: Int?

    var body: some View {
        switch account.login {
        case .chooseProject(let list): projects(list)
        case .bindPhone: PhoneBinding(account: account)
        default:
            if let alipay = model.alipay { authorization(alipay) }
            form
        }
    }

    private func authorization(_ alipay: AlipayGateway) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("在支付宝里确认授权后自动登录住理。这一步只用于登录，不会扣款。").font(.subheadline).foregroundStyle(Ink.muted)
            if !authProblem.isEmpty { Notice(text: authProblem) }
            Button {
                focus = nil
                authorizing = true
                authProblem = ""
                Task { authProblem = await account.signIn(with: alipay) ?? ""; authorizing = false }
            } label: { if authorizing { HStack { ProgressView().tint(.white); Text("等待支付宝授权…") } } else { Text("支付宝授权登录") } }
                .buttonStyle(FilledButton()).disabled(authorizing || busy)
        }
        .card(18)
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(model.alipay == nil ? "使用住理生活的手机号和密码。不需要学校密码，也不需要支付宝支付密码。" : "也可以使用住理生活的手机号和密码。不需要学校密码，也不需要支付宝支付密码。").font(.subheadline).foregroundStyle(Ink.muted)
            Field(title: "住理手机号") { TextField("11 位手机号", text: $phone).keyboardType(.phonePad).textContentType(.telephoneNumber).focused($focus, equals: 0) }
            Field(title: "住理密码") { SecureField("在官方 App 里设置的密码", text: $password).textContentType(.password).focused($focus, equals: 1) }
            if let picture {
                Field(title: "图形验证码") {
                    HStack {
                        TextField("图中的字符", text: $captcha).textInputAutocapitalization(.never).autocorrectionDisabled().focused($focus, equals: 2)
                        CaptchaImage(source: picture).frame(width: 110, height: 40).clipShape(RoundedRectangle(cornerRadius: 6)).accessibilityLabel("图形验证码")
                        Button { Task { await loadCaptcha() } } label: { Image(systemName: "arrow.clockwise").frame(width: 36, height: 44) }.accessibilityLabel("换一张")
                    }
                }
            }
            if !problem.isEmpty { Notice(text: problem) }
            Button { Task { await signIn() } } label: { if busy { HStack { ProgressView().tint(.white); Text("正在登录…") } } else { Text("登录住理") } }
                .buttonStyle(FilledButton()).disabled(busy || authorizing || phone.isBlank || password.isBlank || (picture != nil && captcha.isBlank))
            Text("还没有设置密码？请先在官方住理生活里设置，再回来登录。\n第三方学习项目，未获厂商授权。").font(.footnote).foregroundStyle(Ink.muted)
        }
        .card(18)
    }

    private func signIn() async {
        focus = nil
        busy = true
        defer { busy = false }
        switch await account.signIn(phone: phone, password: password, captcha: captcha) {
        case .connected: password = ""; problem = ""
        case .captcha:
            problem = picture == nil ? "需要填写图形验证码" : "验证码不正确，已换一张"
            await loadCaptcha()
        case .rejected(let reason):
            problem = reason
            if picture != nil { await loadCaptcha() }
        case .network: problem = "暂时无法连接住理，请稍后重试"
        }
    }

    private func loadCaptcha() async {
        captcha = ""
        do { picture = try await account.captcha(phone: phone.trimmed); focus = 2 } catch { problem = "验证码加载失败，请再试一次" }
    }

    private func projects(_ list: [WhxinnaProject]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("选择住理项目").font(.title3.weight(.bold)).foregroundStyle(Ink.text)
            Text("请核对学校和校区，余额和洗浴都会使用所选项目。").font(.subheadline).foregroundStyle(Ink.muted)
            if list.isEmpty { Text("暂无可关联的项目").foregroundStyle(Ink.muted) }
            ForEach(list) { project in
                Button {
                    busy = true
                    Task {
                        defer { busy = false }
                        do { try await account.choose(project) } catch { problem = (error as? WhxinnaError)?.message ?? "没有选择成功，请重试" }
                    }
                } label: { EntryRow(icon: "building.2", title: project.name.or("未命名项目"), detail: project.areaName) }
                    .buttonStyle(CardButton()).disabled(busy)
            }
            if !problem.isEmpty { Notice(text: problem) }
            Button("退出住理") { account.signOut() }.buttonStyle(SoftButton())
        }
        .card(18)
    }
}

/// 这个支付宝第一次登录住理时，绑定一个手机号。
private struct PhoneBinding: View {
    @ObservedObject var account: WhxinnaAccount
    @State private var bySMS = true
    @State private var phone = ""
    @State private var code = ""
    @State private var password = ""
    @State private var problem = ""
    @State private var busy = false
    @State private var wait = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("绑定手机号").font(.title3.weight(.bold)).foregroundStyle(Ink.text)
            Text("这个支付宝第一次登录住理，需要绑定手机号。用过住理的话，请填写原来的手机号。").font(.subheadline).foregroundStyle(Ink.muted)
            Picker("验证方式", selection: $bySMS) { Text("短信验证码").tag(true); Text("住理密码").tag(false) }.pickerStyle(.segmented)
            Field(title: "手机号") { TextField("11 位手机号", text: $phone).keyboardType(.phonePad).textContentType(.telephoneNumber) }
            if bySMS {
                Field(title: "短信验证码") {
                    HStack {
                        TextField("短信里的数字", text: $code).keyboardType(.numberPad).textContentType(.oneTimeCode)
                        Button(wait > 0 ? "\(wait) 秒后可重发" : "获取验证码") { run { let text = await account.sendBindCode(phone: phone); if text == nil { wait = 60 }; return text } }
                            .font(.subheadline.weight(.semibold)).disabled(busy || wait > 0 || phone.isBlank).frame(minHeight: 44)
                    }
                }
            }
            Field(title: bySMS ? "设置住理密码（可不填）" : "住理密码") { SecureField(bySMS ? "以后可用手机号加密码登录" : "在官方 App 里设置的密码", text: $password).textContentType(bySMS ? .newPassword : .password) }
            if !problem.isEmpty { Notice(text: problem) }
            Button {
                run { let text = await account.bindPhone(phone, sms: bySMS ? code : nil, password: password); if text == nil { password = "" }; return text }
            } label: { if busy { HStack { ProgressView().tint(.white); Text("正在处理…") } } else { Text("绑定并登录") } }
                .buttonStyle(FilledButton()).disabled(busy || phone.isBlank || (bySMS ? code.isBlank : password.isBlank))
            Button("取消") { account.signOut() }.buttonStyle(SoftButton()).disabled(busy)
        }
        .card(18)
        .onChange(of: bySMS) { _, _ in password = ""; problem = "" }
        .task(id: wait) { if wait > 0 { try? await Task.sleep(nanoseconds: 1_000_000_000); if !Task.isCancelled { wait -= 1 } } }
    }

    private func run(_ work: @escaping () async -> String?) {
        busy = true
        problem = ""
        Task { problem = await work() ?? ""; busy = false }
    }
}

/// 住理的验证码可能是 SVG，也可能是 Base64 图片。SVG 在禁用脚本的网页里画。
private struct CaptchaImage: View {
    let source: String
    var body: some View {
        if source.contains("<svg") { SVGView(source: source) } else if let data = Data(base64Encoded: source.replacing(regex: "^data:[^,]*,", with: ""), options: .ignoreUnknownCharacters), let image = UIImage(data: data) {
            Image(uiImage: image).resizable().scaledToFit()
        } else { Text("无法显示").font(.footnote).foregroundStyle(Ink.muted) }
    }

    private struct SVGView: UIViewRepresentable {
        let source: String
        func makeUIView(context: Context) -> WKWebView {
            let config = WKWebViewConfiguration()
            config.websiteDataStore = .nonPersistent()
            config.defaultWebpagePreferences.allowsContentJavaScript = false
            let web = WKWebView(frame: .zero, configuration: config)
            web.scrollView.isScrollEnabled = false
            web.isUserInteractionEnabled = false
            return web
        }
        func updateUIView(_ web: WKWebView, context: Context) {
            web.loadHTMLString("<meta name=viewport content='width=device-width'><style>body{margin:0;background:#fff}svg{width:100%;height:100vh}</style>\(source)", baseURL: nil)
        }
    }
}
