import AVFoundation
import CoreImage
import SwiftUI
#if canImport(PhotosUI)
import PhotosUI
#endif
#if canImport(VisionKit)
import VisionKit
#endif

// MARK: - 相册图片二维码识别（CoreImage CIDetector）

enum LunaPhotoQRCodeDetector {
    static func detectQRCode(in imageData: Data) -> String? {
        guard let ciImage = CIImage(data: imageData) else { return nil }
        let context = CIContext(options: [.useSoftwareRenderer: false])
        let detector = CIDetector(ofType: CIDetectorTypeQRCode, context: context, options: [CIDetectorAccuracy: CIDetectorAccuracyHigh])
        let features = detector?.features(in: ciImage) as? [CIQRCodeFeature] ?? []
        return features.compactMap { $0.messageString?.trimmingCharacters(in: .whitespacesAndNewlines) }.first { !$0.isEmpty }
    }
}

// MARK: - 内嵌 280×280 实时扫码取景框（支持手电筒、四角瞄准光效、权限原地激活）

#if os(iOS)
struct LunaEmbeddedQRScannerView: View {
    let isLockedOnTarget: Bool
    let isPaused: Bool
    @Binding var isTorchOn: Bool
    let onFound: (String) -> Void
    let onDenied: () -> Void
    let onPickFromAlbum: () -> Void
    let onOpenAdvanced: () -> Void

    @Environment(\.scenePhase) private var phase
    @Environment(\.openURL) private var openURL
    @State private var access: Access = .checking
    @State private var pulseRing = false

    private enum Access { case checking, notDetermined, ready, denied, unavailable }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(Color(red: 0.086, green: 0.086, blue: 0.090))

            switch access {
            case .checking:
                ProgressView()
                    .tint(.white)
            case .notDetermined:
                VStack(spacing: 16) {
                    ZStack {
                        Circle()
                            .stroke(LunaColors.accent.opacity(pulseRing ? 0.15 : 0.45), lineWidth: 2)
                            .frame(width: pulseRing ? 92 : 68, height: pulseRing ? 92 : 68)
                        Image(systemName: "qrcode.viewfinder")
                            .font(.system(size: 36, weight: .medium))
                            .foregroundStyle(LunaColors.accent)
                    }
                    .onAppear {
                        withAnimation(.easeInOut(duration: 1.6).repeatForever(autoreverses: true)) {
                            pulseRing = true
                        }
                    }

                    Button {
                        Task { await requestCameraAccess() }
                    } label: {
                        Text("开启相机，扫一扫直连")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .frame(height: 50)
                            .background(LunaColors.accent, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, 20)
                    .accessibilityIdentifier("onboarding.requestCamera")

                    Text("仅用于扫描电脑二维码，不会保存画面")
                        .font(.caption)
                        .foregroundStyle(LunaColors.secondaryText)
                }
                .padding(16)
            case .ready:
                CameraScanner(isPaused: isPaused, isTorchOn: isTorchOn, found: onFound, failed: { access = .unavailable })
                    .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                    .accessibilityLabel("二维码取景框")
                    .accessibilityIdentifier("pair.camera")
            case .denied:
                let err = LunaErrorCatalog.error(for: .cameraDenied)
                VStack(spacing: 12) {
                    Image(systemName: "camera.fill")
                        .font(.system(size: 30))
                        .foregroundStyle(LunaColors.warning)
                    Text(err.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                    Text(err.detail)
                        .font(.caption)
                        .foregroundStyle(LunaColors.secondaryText)
                        .multilineTextAlignment(.center)
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        Button {
                            openURL(url)
                        } label: {
                            Text(err.primaryButtonTitle)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity)
                                .frame(height: 40)
                                .background(LunaColors.accent, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                    HStack(spacing: 12) {
                        Button("从相册选二维码", action: onPickFromAlbum).font(.caption.weight(.medium))
                        Button("高级连接", action: onOpenAdvanced).font(.caption.weight(.medium)).foregroundStyle(LunaColors.secondaryText)
                    }
                }
                .padding(20)
            case .unavailable:
                VStack(spacing: 12) {
                    Image(systemName: "qrcode")
                        .font(.system(size: 32))
                        .foregroundStyle(LunaColors.secondaryText)
                    Text("当前设备暂无法开启相机")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                    Button("从相册选二维码", action: onPickFromAlbum)
                        .buttonStyle(.borderedProminent).tint(LunaColors.accent)
                    Button("高级连接", action: onOpenAdvanced)
                        .font(.caption).foregroundStyle(LunaColors.secondaryText)
                }
                .padding(20)
            }

            // 四角瞄准框（识别瞬间收紧变苹果绿 #30D158）
            if access == .ready {
                ScannerCornerBrackets(color: isLockedOnTarget ? LunaColors.success : LunaColors.accent)
                    .padding(isLockedOnTarget ? 18 : 12)
                    .animation(.spring(response: 0.28, dampingFraction: 0.8), value: isLockedOnTarget)
                    .allowsHitTesting(false)
            }
        }
        .frame(width: 280, height: 280)
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .stroke(isLockedOnTarget ? LunaColors.success : Color.white.opacity(0.12), lineWidth: isLockedOnTarget ? 2 : 1)
        )
        .task(id: phase) {
            guard phase == .active else { return }
            refreshAccessState()
        }
    }

    private func refreshAccessState() {
        guard DataScannerViewController.isSupported,
              Bundle.main.object(forInfoDictionaryKey: "NSCameraUsageDescription") != nil else {
            access = .unavailable
            return
        }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            access = DataScannerViewController.isAvailable ? .ready : .unavailable
        case .notDetermined:
            access = .notDetermined
        default:
            access = .denied
            onDenied()
        }
    }

    private func requestCameraAccess() async {
        let granted = await AVCaptureDevice.requestAccess(for: .video)
        guard !Task.isCancelled else { return }
        if granted {
            access = DataScannerViewController.isAvailable ? .ready : .unavailable
        } else {
            access = .denied
            onDenied()
        }
    }
}

private struct ScannerCornerBrackets: View {
    let color: Color
    private let length: CGFloat = 26
    private let lineWidth: CGFloat = 3.5

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            Path { p in
                // Top-left
                p.move(to: CGPoint(x: 0, y: length)); p.addLine(to: CGPoint(x: 0, y: 0)); p.addLine(to: CGPoint(x: length, y: 0))
                // Top-right
                p.move(to: CGPoint(x: w - length, y: 0)); p.addLine(to: CGPoint(x: w, y: 0)); p.addLine(to: CGPoint(x: w, y: length))
                // Bottom-left
                p.move(to: CGPoint(x: 0, y: h - length)); p.addLine(to: CGPoint(x: 0, y: h)); p.addLine(to: CGPoint(x: length, y: h))
                // Bottom-right
                p.move(to: CGPoint(x: w - length, y: h)); p.addLine(to: CGPoint(x: w, y: h)); p.addLine(to: CGPoint(x: w, y: h - length))
            }
            .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round))
        }
    }
}
#endif

// MARK: - 通用扫码弹窗（兼容设置页/根页/Vaultwarden 等调用，补齐相册选码 + 消灭死按钮）

struct QRScanView: View {
    @Environment(\.scenePhase) private var phase
    @Environment(\.openURL) private var openURL
    @State private var access: Access = .checking
    @State private var isTorchOn = false
    @State private var selectedPhotoItem: PhotosPickerItem? = nil
    @State private var photoError: String? = nil
    let found: (String) -> Void
    let manual: () -> Void

    private enum Access { case checking, ready, denied, unavailable }

    var body: some View {
        #if os(iOS)
        VStack(spacing: 18) {
            switch access {
            case .checking:
                Spacer(); ProgressView("正在打开相机…"); Spacer()
            case .ready:
                ZStack(alignment: .topTrailing) {
                    CameraScanner(isPaused: false, isTorchOn: isTorchOn, found: found, failed: { access = .unavailable })
                        .accessibilityLabel("二维码取景框").accessibilityIdentifier("pair.camera")
                    Button { isTorchOn.toggle() } label: {
                        Image(systemName: isTorchOn ? "flashlight.on.fill" : "flashlight.off.fill")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 44, height: 44)
                            .background(.ultraThinMaterial, in: Circle())
                    }
                    .padding(14)
                    .accessibilityLabel("手电筒")
                }
                Text("对准电脑上的二维码，3 秒自动直连。").font(.footnote).foregroundStyle(.secondary)
            case .denied, .unavailable:
                let err = LunaErrorCatalog.error(for: .cameraDenied)
                Spacer()
                Image(systemName: "camera").font(.largeTitle).accessibilityHidden(true)
                Text(access == .denied ? err.title : "当前无法使用相机").font(.headline)
                Text(access == .denied ? err.detail : "可以从相册选择二维码，或点下方高级连接继续。").foregroundStyle(.secondary).multilineTextAlignment(.center).padding(.horizontal, 24)
                if access == .denied, let url = URL(string: UIApplication.openSettingsURLString) {
                    Button(err.primaryButtonTitle) { openURL(url) }.buttonStyle(.borderedProminent)
                }
                Spacer()
            }

            if let photoError, !photoError.isEmpty {
                Text(photoError).font(.caption).foregroundStyle(LunaColors.danger).multilineTextAlignment(.center).padding(.horizontal, 20)
            }

            HStack(spacing: 12) {
                PhotosPicker(selection: $selectedPhotoItem, matching: .images) {
                    Label("从相册选二维码", systemImage: "photo.on.rectangle")
                        .font(.subheadline.weight(.medium))
                }
                .buttonStyle(.bordered)
                Button("高级连接", action: manual)
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("pair.camera.manual")
            }
        }
        .padding(.bottom)
        .onChange(of: selectedPhotoItem) { _, item in
            guard let item else { return }
            photoError = nil
            Task {
                if let data = try? await item.loadTransferable(type: Data.self),
                   let raw = LunaPhotoQRCodeDetector.detectQRCode(in: data) {
                    found(raw)
                } else {
                    photoError = "这张图片里没认出二维码，请换一张清晰的电脑二维码截图。"
                }
                selectedPhotoItem = nil
            }
        }
        .task(id: phase) {
            guard phase == .active else { return }
            guard DataScannerViewController.isSupported, Bundle.main.object(forInfoDictionaryKey: "NSCameraUsageDescription") != nil else { access = .unavailable; return }
            let allowed: Bool
            switch AVCaptureDevice.authorizationStatus(for: .video) {
            case .authorized: allowed = true
            case .notDetermined: allowed = await AVCaptureDevice.requestAccess(for: .video)
            default: allowed = false
            }
            guard !Task.isCancelled else { return }
            access = allowed ? (DataScannerViewController.isAvailable ? .ready : .unavailable) : .denied
        }
        #else
        VStack(spacing: 18) {
            Spacer()
            Image(systemName: "qrcode").font(.system(size: 40)).foregroundStyle(.secondary)
            Text("电脑端可直接粘贴配对码或手动填写").font(.headline)
            Text("点击下方「高级连接」输入地址与口令即可完成连接。").foregroundStyle(.secondary)
            Spacer()
            Button("高级连接", action: manual).buttonStyle(.borderedProminent).accessibilityIdentifier("pair.camera.manual")
        }
        .padding(24)
        #endif
    }
}

#if os(iOS)
private struct CameraScanner: UIViewControllerRepresentable {
    let isPaused: Bool
    let isTorchOn: Bool
    let found: (String) -> Void
    let failed: () -> Void

    func makeUIViewController(context: Context) -> ScannerHost { ScannerHost(found: found, failed: failed) }
    func updateUIViewController(_ controller: ScannerHost, context: Context) {
        controller.setPaused(isPaused)
        controller.setTorch(enabled: isTorchOn)
    }
}

private final class ScannerHost: UIViewController, DataScannerViewControllerDelegate {
    private let scanner = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])], recognizesMultipleItems: false, isGuidanceEnabled: false, isHighlightingEnabled: true)
    private let found: (String) -> Void
    private let failed: () -> Void
    private var isPaused = false

    init(found: @escaping (String) -> Void, failed: @escaping () -> Void) {
        self.found = found; self.failed = failed
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        scanner.delegate = self; addChild(scanner)
        scanner.view.frame = view.bounds; scanner.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(scanner.view); scanner.didMove(toParent: self)
    }
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard !isPaused else { return }
        do { try scanner.startScanning() } catch { failed() }
    }
    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        setTorch(enabled: false)
        scanner.stopScanning()
    }
    func setPaused(_ paused: Bool) {
        guard isPaused != paused else { return }
        isPaused = paused
        if paused {
            scanner.stopScanning()
        } else if isViewLoaded && view.window != nil {
            try? scanner.startScanning()
        }
    }
    func setTorch(enabled: Bool) {
        guard let device = AVCaptureDevice.default(for: .video), device.hasTorch else { return }
        let target: AVCaptureDevice.TorchMode = enabled ? .on : .off
        guard device.torchMode != target else { return }
        try? device.lockForConfiguration()
        device.torchMode = target
        device.unlockForConfiguration()
    }
    func dataScanner(_ dataScanner: DataScannerViewController, didAdd addedItems: [RecognizedItem], allItems: [RecognizedItem]) {
        guard !isPaused else { return }
        for case let .barcode(code) in addedItems {
            if let raw = code.payloadStringValue, !raw.isEmpty {
                isPaused = true
                scanner.stopScanning()
                found(raw)
                return
            }
        }
    }
    func dataScanner(_ dataScanner: DataScannerViewController, becameUnavailableWithError error: DataScannerViewController.ScanningUnavailable) {
        failed()
    }
}
#endif
