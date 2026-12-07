import SwiftUI
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

// MARK: - 集中成果交付区（单列表 + 分类型图标 + 单行 ≥ 56pt + 空态极轻提示）

struct CollabDeliverablesSection: View {
    let deliverables: [LunaCollabArtifactItem]
    let openingArtifactId: String?
    let onOpen: (LunaCollabArtifactItem) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if deliverables.isEmpty {
                Text("成果产出后会自动归集到这里")
                    .font(.system(size: 12))
                    .foregroundStyle(LunaColors.tertiaryText)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 8)
            } else {
                HStack(alignment: .firstTextBaseline) {
                    Text("本任务成果")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(LunaColors.primaryText)
                    Spacer(minLength: 6)
                    Text("共 \(deliverables.count) 项")
                        .font(.system(size: 12, weight: .medium).monospacedDigit())
                        .foregroundStyle(LunaColors.secondaryText)
                }

                VStack(spacing: 0) {
                    ForEach(Array(deliverables.enumerated()), id: \.element.id) { idx, item in
                        deliverableRow(item)
                        if idx < deliverables.count - 1 {
                            Divider()
                                .padding(.leading, 48)
                                .opacity(0.5)
                        }
                    }
                }
                .lunaCardSurface(cornerRadius: 22)
            }
        }
    }

    private func deliverableRow(_ item: LunaCollabArtifactItem) -> some View {
        let kind = CollabDeliverableKind.detect(from: item)
        let isOpening = openingArtifactId == item.id
        let subtitle: String = {
            var parts: [String] = []
            if let bot = item.botName?.trimmingCharacters(in: .whitespacesAndNewlines), !bot.isEmpty {
                parts.append(LunaCollabMember.makeShortName(bot))
            }
            if let sum = item.summary?.trimmingCharacters(in: .whitespacesAndNewlines), !sum.isEmpty {
                parts.append(sum)
            } else {
                parts.append(item.sourceLabel)
            }
            return parts.joined(separator: " · ")
        }()

        return Button {
            LunaHaptics.selection()
            onOpen(item)
        } label: {
            HStack(spacing: 12) {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(iconTint(for: kind).opacity(0.14))
                    .frame(width: 34, height: 34)
                    .overlay(
                        Image(systemName: kind.symbolName)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(iconTint(for: kind))
                    )

                VStack(alignment: .leading, spacing: 3) {
                    Text(item.resolvedTitle)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(LunaColors.primaryText)
                        .lineLimit(1)

                    Text(subtitle)
                        .font(.system(size: 12))
                        .foregroundStyle(LunaColors.secondaryText)
                        .lineLimit(1)
                }

                Spacer(minLength: 6)

                if isOpening {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(LunaColors.tertiaryText)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(LunaTactileButtonStyle(scale: 0.99))
        .disabled(isOpening)
    }

    private func iconTint(for kind: CollabDeliverableKind) -> Color {
        switch kind {
        case .document: return LunaColors.accent
        case .image: return LunaColors.success
        case .link: return LunaColors.accent
        case .package: return LunaColors.warning
        }
    }
}

// MARK: - 成果图片全屏预览 Sheet（带鉴权下载、重试与跨平台支持）

struct CollabImageArtifactPreviewSheet: View {
    let request: LunaCollabImagePreviewRequest
    let gatewayBaseURL: String
    let token: String
    let onDismiss: () -> Void

    @State private var loadedData: Data? = nil
    @State private var isLoading = true
    @State private var loadFailed = false
    @State private var zoomScale: CGFloat = 1.0

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()

                if isLoading {
                    ProgressView("正在加载图片…")
                        .tint(.white)
                        .foregroundStyle(.white)
                } else if loadFailed || loadedData == nil {
                    VStack(spacing: 14) {
                        Image(systemName: "photo.badge.exclamationmark")
                            .font(.system(size: 36))
                            .foregroundStyle(.white.opacity(0.75))
                        Text("这份内容暂时打不开，可能是网络波动")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(.white.opacity(0.88))
                        Button {
                            LunaHaptics.light()
                            Task { await fetchImage() }
                        } label: {
                            Text("重新加载")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 18)
                                .frame(minHeight: 44)
                                .background(LunaColors.accent, in: Capsule())
                        }
                        .buttonStyle(LunaTactileButtonStyle(scale: 0.96))
                    }
                    .padding(24)
                } else if let data = loadedData {
                    imageView(from: data)
                        .scaleEffect(zoomScale)
                        .gesture(
                            MagnificationGesture()
                                .onChanged { val in
                                    zoomScale = min(max(val, 1.0), 4.0)
                                }
                        )
                        .onTapGesture(count: 2) {
                            withAnimation(LunaMotion.snappy) {
                                zoomScale = zoomScale > 1.2 ? 1.0 : 2.2
                            }
                        }
                }
            }
            .navigationTitle(request.title)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭", action: onDismiss)
                        .foregroundStyle(.white)
                }
            }
        }
        .task(id: request.id) {
            await fetchImage()
        }
    }

    @ViewBuilder
    private func imageView(from data: Data) -> some View {
        #if canImport(UIKit)
        if let uiImg = UIImage(data: data) {
            Image(uiImage: uiImg)
                .resizable()
                .scaledToFit()
                .padding(8)
        } else {
            Text("图片格式暂不支持预览")
                .foregroundStyle(.white.opacity(0.8))
        }
        #elseif canImport(AppKit)
        if let nsImg = NSImage(data: data) {
            Image(nsImage: nsImg)
                .resizable()
                .scaledToFit()
                .padding(8)
        } else {
            Text("图片格式暂不支持预览")
                .foregroundStyle(.white.opacity(0.8))
        }
        #endif
    }

    private func fetchImage() async {
        isLoading = true
        loadFailed = false
        defer { isLoading = false }
        let req = APIClient.makeSameOriginBearerRequest(
            url: request.url,
            gatewayBaseURL: gatewayBaseURL,
            method: "GET",
            token: token,
            timeout: 20
        )
        do {
            let (data, resp) = try await APIClient.shared.data(for: req)
            if let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                loadFailed = true
                return
            }
            loadedData = data
        } catch {
            loadFailed = true
        }
    }
}
