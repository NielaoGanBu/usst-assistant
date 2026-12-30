@preconcurrency import AVFoundation
import PhotosUI
import SwiftUI
import Vision

/// 签到码和洗浴码共用一个相机。扫到签到码直接签到；扫到水控只核对设备，不会开水。
struct ScanView: View {
    var target = AppModel.Scan.any
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @StateObject private var camera = Camera()
    @State private var photo: PhotosPickerItem?
    @State private var bath: BathReference?
    @State private var call: Call?
    @State private var hint = ""
    @State private var typing = false

    private struct Call: Equatable {
        var title: String
        var outcome: AnswerOutcome?
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if camera.state == .ready { CameraPreview(session: camera.session).ignoresSafeArea() }
            VStack(spacing: 18) {
                Spacer()
                if camera.state == .ready || camera.state == .starting {
                    RoundedRectangle(cornerRadius: 28, style: .continuous).stroke(.white.opacity(0.9), lineWidth: 3).frame(width: 250, height: 250).accessibilityHidden(true)
                } else { blocked }
                if !hint.isEmpty || camera.state == .ready || camera.state == .starting { Text(hint.or(target == .water ? "对准机器屏幕上的二维码" : "对准课堂签到码或洗浴水控屏幕上的二维码")).font(.subheadline.weight(.medium)).foregroundStyle(.white).multilineTextAlignment(.center)
                    .padding(.horizontal, 16).padding(.vertical, 10).background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 20, style: .continuous)) }
                Spacer()
                if let call { result(call) } else { tools }
            }
            .padding(.horizontal, 20).padding(.bottom, 12)
        }
        .navigationTitle(target == .water ? "扫码洗浴" : "扫码").navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar).toolbarColorScheme(.dark, for: .navigationBar)
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() }.foregroundStyle(.white) } }
        .navigationDestination(item: $bath) { BathRoute(reference: $0, account: model.account) }
        .modifier(GateSheet(active: true)).modifier(ToastLayer())
        .onAppear { camera.found = handle; resume() }
        .onDisappear { camera.stop() }
        .onChange(of: phase) { _, next in if next == .active { resume() } else { camera.stop() } }
        .onChange(of: bath) { _, next in if next == nil { resume() } }
        .onChange(of: photo) { _, item in if let item { photo = nil; Task { await read(item) } } }
        .sheet(isPresented: $typing) {
            DeviceNumberSheet { reference in typing = false; hint = ""; bath = reference }
        }
    }

    private var tools: some View {
        HStack(spacing: 12) {
            PhotosPicker(selection: $photo, matching: .images) { tool("photo", "相册") }
            Button { typing = true } label: { tool("keyboard", "设备编号") }
            if camera.hasTorch { Button { camera.toggleTorch() } label: { tool(camera.torch ? "flashlight.on.fill" : "flashlight.off.fill", "手电筒") } }
        }
        .buttonStyle(CardButton())
    }

    private func tool(_ icon: String, _ title: String) -> some View {
        VStack(spacing: 5) { Image(systemName: icon).font(.title3); Text(title).font(.footnote.weight(.medium)) }
            .foregroundStyle(.white).frame(maxWidth: .infinity, minHeight: 64).background(.white.opacity(0.16), in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
    }

    @ViewBuilder private var blocked: some View {
        VStack(spacing: 14) {
            Image(systemName: "camera").font(.largeTitle).accessibilityHidden(true)
            Text(camera.state == .denied ? "没有相机权限" : "这台设备没有可用的相机").font(.headline)
            Text(camera.state == .denied ? "可以到系统设置里允许，也可以从相册选图或输入设备编号。" : "可以从相册选图，或输入设备编号。").font(.subheadline).multilineTextAlignment(.center).opacity(0.85)
            if camera.state == .denied { Button("打开系统设置") { UIApplication.shared.open(URL(string: UIApplication.openSettingsURLString)!) }.buttonStyle(SoftButton(wide: false)) }
        }
        .foregroundStyle(.white).padding(24)
    }

    private func result(_ call: Call) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                if let outcome = call.outcome {
                    Image(systemName: outcome.ok ? "checkmark.circle.fill" : "xmark.circle.fill").font(.title).foregroundStyle(outcome.ok ? Ink.good : Ink.signalText)
                } else { ProgressView() }
                VStack(alignment: .leading, spacing: 2) {
                    Text(call.title).font(.headline).foregroundStyle(Ink.text)
                    Text(call.outcome?.message ?? "正在签到…").font(.subheadline).foregroundStyle(Ink.muted)
                }
            }
            if let outcome = call.outcome {
                if !model.signedIn || model.learningExpired { Button("登录学校账号") { model.gate = .learning }.buttonStyle(FilledButton()) }
                else if outcome.ok { Button("完成") { dismiss() }.buttonStyle(FilledButton()) }
                Button("继续扫码") { self.call = nil; resume() }.buttonStyle(SoftButton())
            }
        }
        .card(18)
    }

    private func resume() { if call == nil, bath == nil { camera.start() } }

    private func read(_ item: PhotosPickerItem) async {
        guard let data = try? await item.loadTransferable(type: Data.self) else { hint = "没有读到这张图片"; return }
        let codes = await Task.detached { QRReader.codes(in: data) }.value
        guard let code = codes.first else { hint = "图片里没有找到二维码"; return }
        handle(code)
    }

    private func handle(_ raw: String) {
        guard call == nil, bath == nil else { return }
        let code = RollcallQR(raw)
        if target == .water, code != nil { hint = "这是课堂签到码，请对准水控屏幕上的二维码"; return }
        if let code {
            camera.stop()
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            answer(code)
        } else if let reference = target == .water ? BathReference.parse(raw) : BathReference.display(raw) {
            camera.stop()
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            hint = ""
            bath = reference
        } else {
            hint = target == .water ? "未识别为住理水控码，请对准机器屏幕上的二维码" : "这不是课堂签到码或洗浴水控码"
        }
    }

    private func answer(_ code: RollcallQR) {
        let known = model.rollcalls.first { $0.id == code.rollcallId }
        call = Call(title: (known?.courseName ?? "").or(model.courses.first { $0.id == code.courseId }?.name ?? "").or("课堂点名"))
        guard model.signedIn else { call?.outcome = AnswerOutcome(ok: false, message: "请先登录学校账号，再重新扫码"); return }
        Task {
            do {
                let outcome = try await model.learning.answerQR(code)
                call?.outcome = outcome
                UINotificationFeedbackGenerator().notificationOccurred(outcome.ok ? .success : .error)
                await model.answered(outcome)
            } catch { call?.outcome = AnswerOutcome(ok: false, message: model.explain(error) ?? "已取消") }
        }
    }
}

enum QRReader {
    /// Vision 对歪斜和小码更准，但在部分环境会直接报错；读不到时再用 Core Image 试一次。
    static func codes(in data: Data) -> [String] {
        guard let image = CIImage(data: data, options: [.applyOrientationProperty: true]) else { return [] }
        let request = VNDetectBarcodesRequest()
        request.symbologies = [.qr]
        try? VNImageRequestHandler(ciImage: image).perform([request])
        let found = (request.results ?? []).compactMap(\.payloadStringValue)
        if !found.isEmpty { return found }
        let detector = CIDetector(ofType: CIDetectorTypeQRCode, context: nil, options: [CIDetectorAccuracy: CIDetectorAccuracyHigh])
        return (detector?.features(in: image) ?? []).compactMap { ($0 as? CIQRCodeFeature)?.messageString }
    }
}

/// 二维码扫不出来时手动输入。黑底上的系统弹窗看不清字，所以用普通面板。
private struct DeviceNumberSheet: View {
    let done: (BathReference) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var number = ""
    @State private var problem = ""
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            Page {
                VStack(alignment: .leading, spacing: 14) {
                    Field(title: "设备编号") {
                        TextField("水控屏幕上的编号", text: $number).keyboardType(.numbersAndPunctuation).autocorrectionDisabled().textInputAutocapitalization(.never)
                            .focused($focused).submitLabel(.go).onSubmit(check)
                    }
                    if !problem.isEmpty { Notice(text: problem) }
                    Button("核对设备", action: check).buttonStyle(FilledButton()).disabled(number.isBlank)
                    Text("只核对设备和价格，不会开水。").font(.footnote).foregroundStyle(Ink.muted)
                }
                .card(18)
            }
            .navigationTitle("输入设备编号").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
        .onAppear { focused = true }
        .onChange(of: number) { _, _ in problem = "" }
    }

    private func check() {
        if let reference = BathReference.parse(number) { done(reference) } else { problem = "没有识别出设备编号，请核对水控屏幕上的编号。" }
    }
}

extension BathReference: Hashable, Identifiable {
    var id: String { value }
    func hash(into hasher: inout Hasher) { hasher.combine(value) }
}

@MainActor final class Camera: NSObject, ObservableObject {
    enum State { case starting, ready, denied, missing }
    @Published private(set) var state = State.starting
    @Published private(set) var torch = false
    var found: (String) -> Void = { _ in }
    nonisolated(unsafe) let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "camera")
    private var device: AVCaptureDevice?
    private var wanted = false
    var hasTorch: Bool { state == .ready && device?.hasTorch == true }

    func start() {
        wanted = true
        Task {
            guard await AVCaptureDevice.requestAccess(for: .video) else { state = .denied; return }
            guard configure() else { state = .missing; return }
            guard wanted else { return }
            let session = session
            queue.async { if !session.isRunning { session.startRunning() } }
            state = .ready
        }
    }

    func stop() {
        wanted = false
        torch = false
        let session = session
        queue.async { if session.isRunning { session.stopRunning() } }
    }

    private func configure() -> Bool {
        if device != nil { return true }
        guard let camera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) ?? AVCaptureDevice.default(for: .video),
              let input = try? AVCaptureDeviceInput(device: camera), session.canAddInput(input) else { return false }
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        session.addInput(input)
        let output = AVCaptureMetadataOutput()
        guard session.canAddOutput(output) else { session.removeInput(input); return false }
        session.addOutput(output)
        output.setMetadataObjectsDelegate(self, queue: .main)
        guard output.availableMetadataObjectTypes.contains(.qr) else { session.removeOutput(output); session.removeInput(input); return false }
        output.metadataObjectTypes = [.qr]
        device = camera
        return true
    }

    func toggleTorch() {
        guard let device, device.hasTorch, (try? device.lockForConfiguration()) != nil else { return }
        torch.toggle()
        device.torchMode = torch ? .on : .off
        device.unlockForConfiguration()
    }
}

extension Camera: AVCaptureMetadataOutputObjectsDelegate {
    nonisolated func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput objects: [AVMetadataObject], from connection: AVCaptureConnection) {
        guard let text = objects.compactMap({ ($0 as? AVMetadataMachineReadableCodeObject)?.stringValue }).first else { return }
        MainActor.assumeIsolated { if wanted { found(text) } }
    }
}

private struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession
    final class Surface: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var preview: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    }
    func makeUIView(context: Context) -> Surface {
        let view = Surface()
        view.preview.session = session
        view.preview.videoGravity = .resizeAspectFill
        return view
    }
    func updateUIView(_ view: Surface, context: Context) {}
}
