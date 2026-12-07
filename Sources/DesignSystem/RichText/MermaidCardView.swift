import SwiftUI

// MARK: - 轻量沙盒 Mermaid 流程图卡片（复用 LunaSandboxWebView）

struct LunaMermaidCardView: View {
    let code: String, blockId: Int
    @Binding var copiedCodeId: Int?
    let onCopy: (String) -> Void
    var isFullScreen: Bool = false

    @Environment(\.colorScheme) private var colorScheme
    @State private var showSource = false
    @State private var isDiagramMounted = false
    @State private var renderFailed = false
    @State private var contentHeight: CGFloat = 240

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !isFullScreen {
                HStack(spacing: 6) {
                    Image(systemName: "point.3.connected.trianglepath.dotted").font(.caption.weight(.semibold)).foregroundStyle(LunaColors.accent)
                    Text("流程图").font(.caption.weight(.semibold)).foregroundStyle(LunaColors.primaryText)
                    if renderFailed { Text("· 已切换原文").font(.caption2).foregroundStyle(LunaColors.warning) }
                    Spacer()
                    Button {
                        showSource.toggle(); isDiagramMounted = !showSource
                    } label: {
                        Text(showSource ? "看图" : "原文").font(.caption2.weight(.medium)).foregroundStyle(LunaColors.secondaryText)
                            .padding(.horizontal, 7).padding(.vertical, 4).background(LunaColors.surfaceElevated.opacity(0.7), in: Capsule())
                    }.buttonStyle(.plain)
                    LunaFullScreenPillButton(accessibilityLabel: "全屏查看流程图") {
                        LunaVisualFullScreenPresenter.shared.present(.mermaid(id: "mermaid-\(blockId)-\(code.hashValue)", code: code))
                    }
                }
                .padding(.horizontal, 12).padding(.vertical, 8).background(LunaColors.surfacePrimary)
                Divider().overlay(LunaColors.separator.opacity(0.55))
            }

            if showSource || renderFailed {
                ScrollView([.horizontal, .vertical], showsIndicators: true) {
                    Text(code).font(.system(.caption, design: .monospaced)).foregroundStyle(LunaColors.primaryText)
                        .textSelection(.enabled).padding(12).frame(maxWidth: .infinity, alignment: .leading)
                }
            } else if isFullScreen || isDiagramMounted {
                LunaSandboxWebView(
                    handlerName: "lunaMermaid",
                    documentHTML: LunaMermaidHTMLBuilder.buildHTML(code: code, isDark: colorScheme == .dark),
                    cacheKey: "\(colorScheme == .dark)|\(code)",
                    isFullScreen: isFullScreen,
                    allowLinkOpen: false,
                    maxInlineZoom: 2.0,
                    contentHeight: $contentHeight,
                    renderFailed: $renderFailed
                )
                .frame(maxWidth: .infinity, maxHeight: isFullScreen ? .infinity : nil)
                .frame(height: isFullScreen ? nil : min(max(contentHeight, 180), 480))
                .onDisappear { if !isFullScreen { isDiagramMounted = false } }
            } else {
                HStack(spacing: 10) {
                    Image(systemName: "point.3.connected.trianglepath.dotted").font(.title3).foregroundStyle(LunaColors.accent)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("流程图已就绪").font(.subheadline.weight(.semibold)).foregroundStyle(LunaColors.primaryText)
                        Text("共 \(code.components(separatedBy: .newlines).count) 行 · 点右侧展开或全屏横屏看").font(.caption2).foregroundStyle(LunaColors.secondaryText)
                    }
                    Spacer()
                    Button {
                        LunaHaptics.light(); renderFailed = false; isDiagramMounted = true
                    } label: {
                        Text("展开看图").font(.caption.weight(.semibold)).foregroundStyle(.white)
                            .padding(.horizontal, 11).padding(.vertical, 6).background(LunaColors.accent, in: Capsule())
                    }.buttonStyle(.plain)
                }.padding(12)
            }
        }
        .background(isFullScreen ? LunaColors.background : LunaColors.surfacePrimary, in: RoundedRectangle(cornerRadius: isFullScreen ? 0 : 12, style: .continuous))
        .overlay { if !isFullScreen { RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(LunaColors.separator.opacity(0.75), lineWidth: 0.75) } }
        .clipShape(RoundedRectangle(cornerRadius: isFullScreen ? 0 : 12, style: .continuous))
    }
}

private enum LunaMermaidHTMLBuilder {
    static func buildHTML(code: String, isDark: Bool) -> String {
        let escaped = code.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
        let bg = isDark ? "#1C1C1E" : "#FFFFFF", fg = isDark ? "#F2F2F7" : "#1C1C1E", theme = isDark ? "dark" : "default"
        return """
        <!doctype html><html><head><meta charset="utf-8" /><meta name="viewport" content="width=device-width,initial-scale=1.0,maximum-scale=2.0" /><meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'unsafe-inline' https://cdn.jsdelivr.net; style-src 'unsafe-inline'; img-src data:; font-src data:;" /><style>html,body{margin:0;padding:8px;background:\(bg);color:\(fg);font-family:-apple-system,BlinkMacSystemFont,sans-serif;overflow-x:auto;}#diagram{display:flex;justify-content:center;}#diagram svg{max-width:100%;height:auto;}</style></head><body><div id="diagram"><pre class="mermaid">\(escaped)</pre></div><script src="https://cdn.jsdelivr.net/npm/mermaid@11/dist/mermaid.min.js" onerror="window.webkit?.messageHandlers?.lunaMermaid?.postMessage({type:'error'})"></script><script>(async function(){try{if(!window.mermaid){window.webkit?.messageHandlers?.lunaMermaid?.postMessage({type:'error'});return;}mermaid.initialize({startOnLoad:false,securityLevel:'strict',theme:'\(theme)'});await mermaid.run({querySelector:'.mermaid'});const h=Math.ceil(document.documentElement.scrollHeight||document.body.scrollHeight||200);window.webkit?.messageHandlers?.lunaMermaid?.postMessage({type:'height',value:h});}catch(e){window.webkit?.messageHandlers?.lunaMermaid?.postMessage({type:'error'});}})();</script></body></html>
        """
    }
}
