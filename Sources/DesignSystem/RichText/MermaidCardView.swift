import CryptoKit
import SwiftUI
import WebKit
#if os(iOS)
    import UIKit

    typealias LunaMermaidPlatformImage = UIImage
#elseif os(macOS)
    import AppKit

    typealias LunaMermaidPlatformImage = NSImage
#endif

// MARK: - 1. 离线 Mermaid 引擎资源缓存（全局仅读取一次 Bundle，零网络延迟、离线可用）

@MainActor
enum LunaMermaidOfflineEngine {
    private static var cachedScriptSource: String?
    private static var cachedUserScript: WKUserScript?
    private static var didProbeBundle = false

    static var isOfflineBundleAvailable: Bool {
        loadScriptSource() != nil
    }

    static func userScript() -> WKUserScript? {
        if let cachedUserScript { return cachedUserScript }
        guard let source = loadScriptSource() else { return nil }
        let script = WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: true)
        cachedUserScript = script
        return script
    }

    private static func loadScriptSource() -> String? {
        if didProbeBundle { return cachedScriptSource }
        didProbeBundle = true
        let candidates: [URL?] = [
            Bundle.main.url(forResource: "mermaid.min", withExtension: "js"),
            Bundle.main.url(forResource: "mermaid.min", withExtension: "js", subdirectory: "Resources"),
        ]
        for candidate in candidates {
            if let url = candidate, let text = try? String(contentsOf: url, encoding: .utf8), !text.isEmpty {
                cachedScriptSource = text
                return text
            }
        }
        return nil
    }
}

// MARK: - 3. Mermaid 流程图卡片视图（列表内联走单例离屏缓存零白屏 + 全屏单实例 6x 矢量画布）

struct LunaMermaidCardView: View {
    let code: String
    let blockId: Int
    @Binding var copiedCodeId: Int?
    let onCopy: (String) -> Void
    var isFullScreen: Bool = false
    var externalController: LunaMermaidWebController?

    @Environment(\.colorScheme) private var colorScheme
    @State private var showSource = false
    @State private var isRendering = true
    @State private var renderFailed = false
    @State private var errorReason: String = "这张流程图暂时画不出来，已为你保留原文"
    @State private var isLargeDiagram = false
    @State private var contentHeight: CGFloat = 220
    @State private var reloadNonce = 0
    @State private var isHovered = false
    @State private var inlineSnapshot: LunaMermaidSnapshot? = nil

    private var effectiveShowSource: Bool {
        if isFullScreen, let ctrl = externalController {
            return ctrl.showSource
        }
        return showSource
    }

    private func openFullScreen() {
        LunaHaptics.light()
        LunaVisualFullScreenPresenter.shared.present(
            .mermaid(id: "mermaid-\(blockId)-\(code.hashValue)", code: code)
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !isFullScreen {
                headerBar
                Divider().overlay(LunaColors.separator.opacity(0.55))
            }

            if effectiveShowSource || renderFailed {
                sourceOrErrorView
            } else if isFullScreen {
                fullScreenVectorCanvasView
            } else {
                inlineSnapshotCanvasView
            }
        }
        .background(
            isFullScreen ? LunaColors.background : LunaColors.surfacePrimary,
            in: RoundedRectangle(cornerRadius: isFullScreen ? 0 : 12, style: .continuous)
        )
        .overlay {
            if !isFullScreen {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(LunaColors.separator.opacity(0.75), lineWidth: 0.75)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: isFullScreen ? 0 : 12, style: .continuous))
    }

    private var headerBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "point.3.connected.trianglepath.dotted")
                .font(.caption.weight(.semibold))
                .foregroundStyle(LunaColors.accent)
            Text("流程图")
                .font(.caption.weight(.semibold))
                .foregroundStyle(LunaColors.primaryText)
            if renderFailed {
                Text("· 已切原文")
                    .font(.caption2)
                    .foregroundStyle(LunaColors.warning)
            }
            Spacer(minLength: 4)
            Button {
                LunaHaptics.selection()
                if showSource {
                    showSource = false
                    if renderFailed {
                        renderFailed = false
                        isRendering = true
                        reloadNonce += 1
                    }
                } else {
                    showSource = true
                }
            } label: {
                Text(showSource ? "看图" : "原文")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(LunaColors.secondaryText)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(LunaColors.surfaceElevated.opacity(0.75), in: Capsule())
            }
            .buttonStyle(.plain)

            Button {
                openFullScreen()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.caption2.weight(.semibold))
                    Text("全屏查看")
                        .font(.caption2.weight(.semibold))
                }
                .foregroundStyle(LunaColors.accent)
                .padding(.horizontal, 9)
                .padding(.vertical, 4.5)
                .background(LunaColors.accentSoft, in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("全屏查看流程图")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(LunaColors.surfacePrimary)
    }

    private func inlineTargetHeight(for snapshot: LunaMermaidSnapshot, availableWidth: CGFloat) -> CGFloat {
        let usableW = max(200, availableWidth - 20)
        let ratio = snapshot.naturalSize.height / max(1, snapshot.naturalSize.width)
        let ideal = ceil(usableW * ratio) + 20
        return min(max(ideal, 100), 420)
    }

    @ViewBuilder
    private var inlineSnapshotCanvasView: some View {
        let isDark = colorScheme == .dark
        let cached = inlineSnapshot ?? LunaMermaidRenderPool.shared.cachedSnapshot(for: code, isDark: isDark)
        let taskKey = "\(isDark)|\(reloadNonce)|\(code)"

        Group {
            if let snap = cached {
                let estimatedH = inlineTargetHeight(for: snap, availableWidth: 340)
                ZStack {
                    #if os(iOS)
                        Image(uiImage: snap.image)
                            .resizable()
                            .interpolation(.high)
                            .aspectRatio(contentMode: .fit)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .padding(8)
                    #elseif os(macOS)
                        Image(nsImage: snap.image)
                            .resizable()
                            .interpolation(.high)
                            .aspectRatio(contentMode: .fit)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .padding(8)
                    #endif

                    // 内联预览层叠加透明点击热区：外层文档丝滑滑动零冲突，轻点任意位置立刻进全屏矢量画布
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture {
                            openFullScreen()
                        }
                    #if os(macOS)
                        .onHover { hovering in
                            isHovered = hovering
                        }
                    #endif
                        .overlay(alignment: .bottomTrailing) {
                            if snap.isWide || snap.naturalSize.width > 520 || isHovered {
                                HStack(spacing: 4) {
                                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                                        .font(.system(size: 10, weight: .semibold))
                                    Text(snap.isWide || snap.naturalSize.width > 520 ? "轻点放大看全图" : "查看全图")
                                        .font(.caption2.weight(.medium))
                                }
                                .foregroundStyle(LunaColors.primaryText)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 5)
                                .background(.regularMaterial, in: Capsule())
                                .overlay(
                                    Capsule()
                                        .strokeBorder(LunaColors.separator.opacity(0.6), lineWidth: 0.5)
                                )
                                .padding(10)
                                .allowsHitTesting(false)
                            }
                        }
                }
                .frame(maxWidth: .infinity)
                .frame(height: estimatedH)
            } else {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text("正在绘制流程图…")
                        .font(.caption)
                        .foregroundStyle(LunaColors.secondaryText)
                }
                .frame(maxWidth: .infinity)
                .frame(height: 150)
            }
        }
        .task(id: taskKey) {
            let force = reloadNonce > 0
            if !force, let hit = LunaMermaidRenderPool.shared.cachedSnapshot(for: code, isDark: isDark) {
                inlineSnapshot = hit
                isRendering = false
                renderFailed = false
                isLargeDiagram = hit.isWide || hit.naturalSize.width > 520
                return
            }
            isRendering = true
            let result = await LunaMermaidRenderPool.shared.render(code: code, isDark: isDark, forceRefresh: force)
            guard !Task.isCancelled else { return }
            switch result {
            case let .snapshot(snap):
                inlineSnapshot = snap
                isRendering = false
                renderFailed = false
                isLargeDiagram = snap.isWide || snap.naturalSize.width > 520
            case let .failed(reason):
                isRendering = false
                renderFailed = true
                errorReason = reason
            }
        }
    }

    @ViewBuilder
    private var fullScreenVectorCanvasView: some View {
        let html = LunaMermaidHTMLBuilder.buildHTML(
            code: code,
            isDark: colorScheme == .dark,
            isFullScreen: true,
            hasOfflineBundle: LunaMermaidOfflineEngine.isOfflineBundleAvailable
        )
        let cacheKey = "\(colorScheme == .dark)|true|\(reloadNonce)|\(code)"

        ZStack {
            LunaMermaidWebView(
                documentHTML: html,
                cacheKey: cacheKey,
                isFullScreen: true,
                controller: externalController,
                onReady: { _, isLarge, isWide in
                    isRendering = false
                    renderFailed = false
                    isLargeDiagram = isLarge
                    externalController?.isWideDiagram = isWide
                },
                onError: { reason in
                    isRendering = false
                    renderFailed = true
                    if let reason, !reason.isEmpty {
                        errorReason = reason
                    }
                }
            )
            .opacity(isRendering ? 0.01 : 1.0)
            .animation(.easeOut(duration: 0.18), value: isRendering)

            if isRendering {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text("正在绘制流程图…")
                        .font(.caption)
                        .foregroundStyle(LunaColors.secondaryText)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var sourceOrErrorView: some View {
        VStack(alignment: .leading, spacing: 8) {
            if renderFailed {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(LunaColors.warning)
                    Text(errorReason)
                        .font(.caption)
                        .foregroundStyle(LunaColors.secondaryText)
                        .lineLimit(2)
                    Spacer(minLength: 4)
                    Button("重试") {
                        LunaHaptics.light()
                        renderFailed = false
                        showSource = false
                        externalController?.showSource = false
                        isRendering = true
                        inlineSnapshot = nil
                        reloadNonce += 1
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(LunaColors.accent)
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 12)
                .padding(.top, 10)
            }

            ScrollView([.horizontal, .vertical], showsIndicators: true) {
                Text(code)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(LunaColors.primaryText)
                    .textSelection(.enabled)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: isFullScreen ? .infinity : 260)

            HStack {
                Spacer()
                Button {
                    onCopy(code)
                    copiedCodeId = blockId
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(1500))
                        if copiedCodeId == blockId { copiedCodeId = nil }
                    }
                } label: {
                    Label(
                        copiedCodeId == blockId ? "已复制" : "复制原文",
                        systemImage: copiedCodeId == blockId ? "checkmark" : "doc.on.doc"
                    )
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(copiedCodeId == blockId ? LunaColors.success : LunaColors.secondaryText)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 10)
        }
    }
}
