import SwiftUI
import UIKit
import UniformTypeIdentifiers

// MARK: - 系统分享扩展（com.apple.share-services · 微信/小红书/Safari/相册一键发给 Luna）

@objc(LunaShareViewController)
final class LunaShareViewController: UIViewController {
    private var hostController: UIHostingController<LunaShareExtensionRootView>?

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear

        let rootView = LunaShareExtensionRootView(
            extensionContext: extensionContext,
            onOpenURL: { [weak self] url in
                self?.openHostApp(url: url)
            },
            onCancel: { [weak self] in
                self?.extensionContext?.cancelRequest(withError: NSError(domain: "LunaShareExtension", code: 0))
            }
        )
        let host = UIHostingController(rootView: rootView)
        host.view.backgroundColor = .clear
        addChild(host)
        view.addSubview(host.view)
        host.view.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            host.view.topAnchor.constraint(equalTo: view.topAnchor),
            host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        ])
        host.didMove(toParent: self)
        hostController = host
    }

    private func openHostApp(url: URL) {
        var responder: UIResponder? = self
        while let current = responder {
            if let app = current as? UIApplication {
                app.open(url, options: [:], completionHandler: nil)
                break
            }
            responder = current.next
        }
        extensionContext?.completeRequest(returningItems: nil, completionHandler: nil)
    }
}

private struct LunaShareExtractedPayload {
    var text: String = ""
    var urlString: String = ""
    var imageCount: Int = 0
}

private struct LunaShareExtensionRootView: View {
    let extensionContext: NSExtensionContext?
    let onOpenURL: (URL) -> Void
    let onCancel: () -> Void

    @State private var payload = LunaShareExtractedPayload()
    @State private var userNote: String = ""
    @State private var selectedPreset: String = ""
    @State private var isLoading = true

    private let quickPresets = ["帮我总结", "存进知识库", "拆成待办"]

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 14) {
                if isLoading {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text("正在读取分享内容…")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 24)
                } else {
                    VStack(alignment: .leading, spacing: 6) {
                        Label("分享内容预览", systemImage: "square.and.arrow.up")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        if !payload.urlString.isEmpty {
                            Text(payload.urlString)
                                .font(.footnote.weight(.medium))
                                .foregroundStyle(.blue)
                                .lineLimit(2)
                        }
                        if !payload.text.isEmpty {
                            Text(payload.text)
                                .font(.subheadline)
                                .lineLimit(4)
                        }
                        if payload.imageCount > 0 {
                            Text("已附 \(payload.imageCount) 张图片")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(.green)
                        }
                        if payload.text.isEmpty && payload.urlString.isEmpty && payload.imageCount == 0 {
                            Text("已收到分享条目，点下方即可发给 Luna 主助手。")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(UIColor.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                    HStack(spacing: 8) {
                        ForEach(quickPresets, id: \.self) { preset in
                            let active = selectedPreset == preset
                            Button {
                                selectedPreset = active ? "" : preset
                            } label: {
                                Text(preset)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(active ? .white : .primary)
                                    .padding(.horizontal, 11)
                                    .padding(.vertical, 6)
                                    .background(active ? Color.accentColor : Color(UIColor.secondarySystemBackground), in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    TextField("补充一句给主助手的指令（可选）…", text: $userNote, axis: .vertical)
                        .lineLimit(1...3)
                        .font(.subheadline)
                        .padding(11)
                        .background(Color(UIColor.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                    Button {
                        sendToLuna()
                    } label: {
                        Label("发给 Luna 主助手", systemImage: "paperplane.fill")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                    }
                    .buttonStyle(.borderedProminent)
                }

                Spacer(minLength: 0)
            }
            .padding(16)
            .navigationTitle("发给 Luna")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { onCancel() }
                }
            }
        }
        .task {
            await extractSharedItems()
        }
    }

    private func sendToLuna() {
        var parts: [String] = []
        let cleanPreset = selectedPreset.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanNote = userNote.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanPreset.isEmpty { parts.append(cleanPreset) }
        if !cleanNote.isEmpty { parts.append(cleanNote) }
        if !payload.urlString.isEmpty { parts.append(payload.urlString) }
        if !payload.text.isEmpty && payload.text != payload.urlString {
            parts.append(String(payload.text.prefix(1200)))
        }
        if payload.imageCount > 0 {
            parts.append("（附 \(payload.imageCount) 张分享图片）")
        }
        let combined = parts.joined(separator: "\n")
        var comps = URLComponents()
        comps.scheme = "luna-agent"
        comps.host = "share"
        comps.queryItems = [
            URLQueryItem(name: "text", value: combined.isEmpty ? "收到一条系统分享内容" : combined),
            URLQueryItem(name: "autoSend", value: "1")
        ]
        if let url = comps.url {
            onOpenURL(url)
        } else {
            onCancel()
        }
    }

    private func extractSharedItems() async {
        defer { isLoading = false }
        guard let items = extensionContext?.inputItems as? [NSExtensionItem] else { return }
        var extracted = LunaShareExtractedPayload()

        for item in items {
            if let attrText = item.attributedContentText?.string.trimmingCharacters(in: .whitespacesAndNewlines),
               !attrText.isEmpty, extracted.text.isEmpty {
                extracted.text = attrText
            }
            for provider in item.attachments ?? [] {
                if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
                    if let url = await loadURL(provider) {
                        extracted.urlString = url.absoluteString
                    }
                } else if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
                    if let str = await loadText(provider), !str.isEmpty {
                        if extracted.text.isEmpty {
                            extracted.text = str
                        } else if !extracted.text.contains(str) {
                            extracted.text += "\n" + str
                        }
                    }
                } else if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
                    extracted.imageCount += 1
                }
            }
        }
        payload = extracted
    }

    private func loadURL(_ provider: NSItemProvider) async -> URL? {
        await withCheckedContinuation { cont in
            provider.loadItem(forTypeIdentifier: UTType.url.identifier, options: nil) { item, _ in
                if let url = item as? URL { cont.resume(returning: url) }
                else if let str = item as? String, let url = URL(string: str) { cont.resume(returning: url) }
                else { cont.resume(returning: nil) }
            }
        }
    }

    private func loadText(_ provider: NSItemProvider) async -> String? {
        await withCheckedContinuation { cont in
            provider.loadItem(forTypeIdentifier: UTType.plainText.identifier, options: nil) { item, _ in
                cont.resume(returning: (item as? String)?.trimmingCharacters(in: .whitespacesAndNewlines))
            }
        }
    }
}
