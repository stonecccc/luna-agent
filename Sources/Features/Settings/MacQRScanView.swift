#if os(macOS)
import AppKit
import AVFoundation
import CoreImage
import SwiftUI
import UniformTypeIdentifiers

struct MacQRScanContentView: View {
    let found: (String) -> Void
    let manual: () -> Void

    @State private var cameraAccess: MacCameraAccess = .checking
    @State private var pastedLink: String = ""
    @State private var errorHint: String? = nil
    @State private var isDropTargeted = false

    private enum MacCameraAccess { case checking, ready, denied, unavailable }

    var body: some View {
        VStack(spacing: 14) {
            Text("扫码或粘贴配对链接").font(.headline)

            Group {
                switch cameraAccess {
                case .checking:
                    ZStack {
                        RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.black.opacity(0.08))
                        ProgressView("正在准备摄像头…")
                    }
                case .ready:
                    MacCameraQRScannerRepresentable(onFound: found)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(
                                    isDropTargeted ? Color.accentColor : Color.secondary.opacity(0.25),
                                    lineWidth: isDropTargeted ? 2 : 1
                                )
                        )
                case .denied, .unavailable:
                    VStack(spacing: 8) {
                        Image(systemName: "qrcode.viewfinder").font(.system(size: 36)).foregroundStyle(.secondary)
                        Text(cameraAccess == .denied ? "未开启摄像头权限" : "未检测到可用摄像头")
                            .font(.subheadline.weight(.semibold))
                        Text("可直接拖入二维码截图、点击下方选择图片，或粘贴配对链接连接。")
                            .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(
                                isDropTargeted ? Color.accentColor : Color.secondary.opacity(0.25),
                                style: StrokeStyle(lineWidth: 1.5, dash: [6])
                            )
                    )
                }
            }
            .frame(width: 300, height: 220)
            .onDrop(of: [.fileURL, .image], isTargeted: $isDropTargeted) { providers in
                handleDroppedProviders(providers)
            }

            HStack(spacing: 8) {
                TextField("粘贴 luna://pair 链接或配对码…", text: $pastedLink)
                    .textFieldStyle(.roundedBorder)
                Button("连接") {
                    let clean = pastedLink.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !clean.isEmpty { found(clean) }
                }
                .buttonStyle(.borderedProminent)
                .disabled(pastedLink.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .frame(maxWidth: 360)

            if let errorHint, !errorHint.isEmpty {
                Text(errorHint).font(.caption).foregroundStyle(.red)
            }

            HStack(spacing: 12) {
                Button { pickImageAndDecodeQR() } label: {
                    Label("选择二维码图片", systemImage: "photo.on.rectangle")
                }
                .buttonStyle(.bordered)

                Button("高级连接", action: manual)
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("pair.camera.manual")
            }
        }
        .padding(20)
        .frame(minWidth: 420, minHeight: 400)
        .task { await prepareCamera() }
    }

    private func prepareCamera() async {
        guard AVCaptureDevice.default(for: .video) != nil else {
            cameraAccess = .unavailable
            return
        }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            cameraAccess = .ready
        case .notDetermined:
            let granted = await AVCaptureDevice.requestAccess(for: .video)
            cameraAccess = granted ? .ready : .denied
        default:
            cameraAccess = .denied
        }
    }

    private func pickImageAndDecodeQR() {
        errorHint = nil
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url, let data = try? Data(contentsOf: url) else { return }
        if let raw = LunaPhotoQRCodeDetector.detectQRCode(in: data) {
            found(raw)
        } else {
            errorHint = "这张图片里没有识别出二维码，请换一张清晰的截图。"
        }
    }

    private func handleDroppedProviders(_ providers: [NSItemProvider]) -> Bool {
        guard let provider = providers.first else { return false }
        errorHint = nil
        if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                guard let urlData = item as? Data,
                      let url = URL(dataRepresentation: urlData, relativeTo: nil),
                      let data = try? Data(contentsOf: url) else { return }
                Task { @MainActor in
                    if let raw = LunaPhotoQRCodeDetector.detectQRCode(in: data) {
                        found(raw)
                    } else {
                        errorHint = "拖入的图片中未识别出二维码。"
                    }
                }
            }
            return true
        }
        return false
    }
}

private struct MacCameraQRScannerRepresentable: NSViewRepresentable {
    let onFound: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onFound: onFound) }

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 220))
        view.wantsLayer = true
        context.coordinator.start(in: view)
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.updateFrame(nsView.bounds)
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        coordinator.stop()
    }

    final class Coordinator: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
        private let onFound: (String) -> Void
        private let session = AVCaptureSession()
        private let queue = DispatchQueue(label: "ai.luna.mac.qr.scanner")
        private let detector = CIDetector(
            ofType: CIDetectorTypeQRCode,
            context: nil,
            options: [CIDetectorAccuracy: CIDetectorAccuracyLow]
        )
        private var previewLayer: AVCaptureVideoPreviewLayer?
        private var didEmit = false
        private var lastScanAt: CFAbsoluteTime = 0

        init(onFound: @escaping (String) -> Void) { self.onFound = onFound }

        func start(in view: NSView) {
            guard let device = AVCaptureDevice.default(for: .video),
                  let input = try? AVCaptureDeviceInput(device: device),
                  session.canAddInput(input) else { return }
            session.beginConfiguration()
            session.sessionPreset = .medium
            session.addInput(input)
            let output = AVCaptureVideoDataOutput()
            output.alwaysDiscardsLateVideoFrames = true
            output.setSampleBufferDelegate(self, queue: queue)
            if session.canAddOutput(output) { session.addOutput(output) }
            session.commitConfiguration()

            let layer = AVCaptureVideoPreviewLayer(session: session)
            layer.videoGravity = .resizeAspectFill
            layer.frame = view.bounds
            layer.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
            view.layer?.addSublayer(layer)
            previewLayer = layer

            queue.async { [session] in session.startRunning() }
        }

        func updateFrame(_ bounds: CGRect) {
            previewLayer?.frame = bounds
        }

        func stop() {
            queue.async { [session] in
                if session.isRunning { session.stopRunning() }
            }
        }

        func captureOutput(
            _ output: AVCaptureOutput,
            didOutput sampleBuffer: CMSampleBuffer,
            from connection: AVCaptureConnection
        ) {
            let now = CFAbsoluteTimeGetCurrent()
            guard !didEmit, now - lastScanAt >= 0.25 else { return }
            lastScanAt = now
            guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
            let ciImage = CIImage(cvPixelBuffer: pixelBuffer)
            guard let features = detector?.features(in: ciImage) as? [CIQRCodeFeature],
                  let msg = features.compactMap({ $0.messageString?.trimmingCharacters(in: .whitespacesAndNewlines) })
                      .first(where: { !$0.isEmpty }) else { return }
            didEmit = true
            session.stopRunning()
            DispatchQueue.main.async { [onFound] in onFound(msg) }
        }
    }
}
#endif
