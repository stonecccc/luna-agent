import AVFoundation
import SwiftUI
#if canImport(VisionKit)
import VisionKit
#endif

struct QRScanView: View {
    @Environment(\.scenePhase) private var phase
    @Environment(\.openURL) private var openURL
    @State private var access: Access = .checking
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
                CameraScanner(found: found, failed: { access = .unavailable }).accessibilityLabel("二维码取景框").accessibilityIdentifier("pair.camera")
                Text("将二维码放进取景框，识别后会自动继续。").font(.footnote)
            case .denied, .unavailable:
                Spacer()
                Image(systemName: "camera").font(.largeTitle).accessibilityHidden(true)
                Text(access == .denied ? "相机权限未开启" : "当前无法使用相机").font(.headline)
                Text("也可以用 Mac 上复制的配对内容继续。").foregroundStyle(.secondary)
                if access == .denied, let url = URL(string: UIApplication.openSettingsURLString) { Button("打开系统设置") { openURL(url) } }
                Spacer()
            }
            Button("手动粘贴配对内容", action: manual).buttonStyle(.bordered).accessibilityIdentifier("pair.camera.manual")
        }
        .padding(.bottom)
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
            Text("macOS 端请直接粘贴配对内容或手动填写").font(.headline)
            Text("可在配对页输入服务器地址与配对凭证完成连接。").foregroundStyle(.secondary)
            Spacer()
            Button("手动粘贴配对内容", action: manual).buttonStyle(.borderedProminent).accessibilityIdentifier("pair.camera.manual")
        }
        .padding(24)
        #endif
    }
}

#if os(iOS)
private struct CameraScanner: UIViewControllerRepresentable {
    let found: (String) -> Void
    let failed: () -> Void
    func makeUIViewController(context: Context) -> ScannerHost { ScannerHost(found: found, failed: failed) }
    func updateUIViewController(_ controller: ScannerHost, context: Context) {}
}

private final class ScannerHost: UIViewController, DataScannerViewControllerDelegate {
    private let scanner = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])], recognizesMultipleItems: false, isGuidanceEnabled: true, isHighlightingEnabled: true)
    private let found: (String) -> Void
    private let failed: () -> Void
    private var finished = false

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
        guard !finished else { return }
        do { try scanner.startScanning() } catch { finish(nil) }
    }
    override func viewWillDisappear(_ animated: Bool) { super.viewWillDisappear(animated); scanner.stopScanning() }
    func dataScanner(_ dataScanner: DataScannerViewController, didAdd addedItems: [RecognizedItem], allItems: [RecognizedItem]) {
        for case let .barcode(code) in addedItems {
            if let raw = code.payloadStringValue, !raw.isEmpty { finish(raw); return }
        }
    }
    func dataScanner(_ dataScanner: DataScannerViewController, becameUnavailableWithError error: DataScannerViewController.ScanningUnavailable) { finish(nil) }
    private func finish(_ raw: String?) {
        guard !finished else { return }
        finished = true; scanner.stopScanning()
        if let raw { found(raw) } else { failed() }
    }
}
#endif
