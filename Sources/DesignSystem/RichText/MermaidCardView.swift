import SwiftUI
import WebKit
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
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
            Bundle.main.url(forResource: "mermaid.min", withExtension: "js", subdirectory: "Resources")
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

// MARK: - 2. 全屏 Mermaid 视图桥接控制器（驱动缩放/复位/导出高清图片）

@MainActor
@Observable
final class LunaMermaidWebController {
    var relativeZoom: CGFloat = 1.0
    var isExportingImage = false
    fileprivate weak var webView: WKWebView?
    fileprivate var exportCompletion: ((Data?) -> Void)?

    func zoomIn() {
        webView?.evaluateJavaScript("window.__lunaMermaidZoomIn && window.__lunaMermaidZoomIn();", completionHandler: nil)
    }

    func zoomOut() {
        webView?.evaluateJavaScript("window.__lunaMermaidZoomOut && window.__lunaMermaidZoomOut();", completionHandler: nil)
    }

    func resetZoom() {
        webView?.evaluateJavaScript("window.__lunaMermaidReset && window.__lunaMermaidReset();", completionHandler: nil)
    }

    func exportPNGData() async -> Data? {
        guard let webView else { return nil }
        isExportingImage = true
        defer { isExportingImage = false }

        let svgExported: Data? = await withCheckedContinuation { continuation in
            var resumed = false
            let finish: (Data?) -> Void = { data in
                guard !resumed else { return }
                resumed = true
                self.exportCompletion = nil
                continuation.resume(returning: data)
            }
            self.exportCompletion = finish
            webView.evaluateJavaScript("window.__lunaMermaidExportPNG && window.__lunaMermaidExportPNG();") { _, err in
                if err != nil {
                    finish(nil)
                }
            }
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(3))
                finish(nil)
            }
        }
        if let svgExported, !svgExported.isEmpty {
            return svgExported
        }
        return await snapshotFallbackPNG(from: webView)
    }

    private func snapshotFallbackPNG(from webView: WKWebView) async -> Data? {
        await withCheckedContinuation { continuation in
            let config = WKSnapshotConfiguration()
            config.afterScreenUpdates = true
            webView.takeSnapshot(with: config) { image, _ in
                #if os(iOS)
                continuation.resume(returning: image?.pngData())
                #elseif os(macOS)
                if let image,
                   let tiff = image.tiffRepresentation,
                   let rep = NSBitmapImageRep(data: tiff) {
                    continuation.resume(returning: rep.representation(using: .png, properties: [:]))
                } else {
                    continuation.resume(returning: nil)
                }
                #endif
            }
        }
    }
}

// MARK: - 3. Mermaid 流程图卡片视图（默认自动渲染 + 点击任意区域或右上角按钮直达全屏）

struct LunaMermaidCardView: View {
    let code: String
    let blockId: Int
    @Binding var copiedCodeId: Int?
    let onCopy: (String) -> Void
    var isFullScreen: Bool = false
    var externalController: LunaMermaidWebController? = nil

    @Environment(\.colorScheme) private var colorScheme
    @State private var showSource = false
    @State private var isRendering = true
    @State private var renderFailed = false
    @State private var isLargeDiagram = false
    @State private var contentHeight: CGFloat = 240
    @State private var reloadNonce = 0
    @State private var isHovered = false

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

            if showSource || renderFailed {
                sourceOrErrorView
            } else {
                diagramCanvasView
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

    @ViewBuilder
    private var diagramCanvasView: some View {
        let html = LunaMermaidHTMLBuilder.buildHTML(
            code: code,
            isDark: colorScheme == .dark,
            isFullScreen: isFullScreen,
            hasOfflineBundle: LunaMermaidOfflineEngine.isOfflineBundleAvailable
        )
        let cacheKey = "\(colorScheme == .dark)|\(isFullScreen)|\(reloadNonce)|\(code)"

        ZStack {
            LunaMermaidWebView(
                documentHTML: html,
                cacheKey: cacheKey,
                isFullScreen: isFullScreen,
                controller: externalController,
                onReady: { height, isLarge in
                    isRendering = false
                    renderFailed = false
                    isLargeDiagram = isLarge
                    if !isFullScreen, height > 60 {
                        let clamped = min(max(height, 180), 440)
                        if abs(contentHeight - clamped) > 4 {
                            contentHeight = clamped
                        }
                    }
                },
                onError: {
                    isRendering = false
                    renderFailed = true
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

            if !isFullScreen && !isRendering {
                // 内联预览层叠加透明点击热区：既保证外层文档丝滑滑动不冲突，又实现点任意位置立刻看全图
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
                        if isLargeDiagram || isHovered {
                            HStack(spacing: 4) {
                                Image(systemName: "arrow.up.left.and.arrow.down.right")
                                    .font(.system(size: 10, weight: .semibold))
                                Text(isLargeDiagram ? "轻点放大看全图" : "查看全图")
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
        }
        .frame(maxWidth: .infinity, maxHeight: isFullScreen ? .infinity : nil)
        .frame(height: isFullScreen ? nil : min(max(contentHeight, 180), 440))
    }

    private var sourceOrErrorView: some View {
        VStack(alignment: .leading, spacing: 8) {
            if renderFailed {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(LunaColors.warning)
                    Text("这张流程图暂时画不出来，已为你保留原文")
                        .font(.caption)
                        .foregroundStyle(LunaColors.secondaryText)
                        .lineLimit(2)
                    Spacer(minLength: 4)
                    Button("重试") {
                        LunaHaptics.light()
                        renderFailed = false
                        showSource = false
                        isRendering = true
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

// MARK: - 4. Mermaid HTML 构建器（高对比浅深色主题 + 复杂语法容错 + 全屏 6x 矢量缩放平移画布）

enum LunaMermaidHTMLBuilder {
    static func jsonEncodedString(_ raw: String) -> String {
        if let data = try? JSONSerialization.data(withJSONObject: [raw], options: [.withoutEscapingSlashes]),
           let str = String(data: data, encoding: .utf8),
           str.count >= 2 {
            // 去掉外层 [ ]，得到标准双引号转义 JS 字符串字面量
            return String(str.dropFirst().dropLast())
        }
        let escaped = raw
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "\\n")
            .replacingOccurrences(of: "\r", with: "\\r")
        return "\"\(escaped)\""
    }

    static func buildHTML(code: String, isDark: Bool, isFullScreen: Bool, hasOfflineBundle: Bool) -> String {
        let jsCodeLiteral = jsonEncodedString(code)
        let bg = isDark ? "#1C1C1E" : "#FFFFFF"
        let fg = isDark ? "#F2F2F7" : "#111827"
        let nodeFill = isDark ? "#2C2C2E" : "#F3F6FA"
        let nodeBorder = isDark ? "#60A5FA" : "#3B82F6"
        let lineColor = isDark ? "#A1A1AA" : "#475569"
        let secondaryFill = isDark ? "#242426" : "#EEF2FF"
        let tertiaryFill = isDark ? "#1F2937" : "#F8FAFC"
        let clusterBg = isDark ? "#232326" : "#F8FAFC"
        let clusterBorder = isDark ? "#48484A" : "#CBD5E1"
        let edgeLabelBg = isDark ? "#1C1C1E" : "#FFFFFF"
        let noteBg = isDark ? "#3A311D" : "#FEF9C3"
        let noteBorder = isDark ? "#CA8A04" : "#EAB308"

        let cdnFallbackTag = hasOfflineBundle
            ? ""
            : "<script src=\"https://cdn.jsdelivr.net/npm/mermaid@11/dist/mermaid.min.js\"></script>"

        let csp = hasOfflineBundle
            ? "default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; img-src data: blob:; font-src data:;"
            : "default-src 'none'; script-src 'unsafe-inline' https://cdn.jsdelivr.net; style-src 'unsafe-inline'; img-src data: blob:; font-src data:;"

        return """
        <!doctype html>
        <html>
        <head>
        <meta charset="utf-8" />
        <meta name="viewport" content="width=device-width,initial-scale=1.0,maximum-scale=1.0,user-scalable=no" />
        <meta http-equiv="Content-Security-Policy" content="\(csp)" />
        <style>
          :root { color-scheme: \(isDark ? "dark" : "light"); }
          html, body {
            margin: 0;
            padding: 0;
            width: 100%;
            height: 100%;
            background: \(bg);
            color: \(fg);
            font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", "PingFang SC", "Hiragino Sans GB", sans-serif;
            overflow: hidden;
            -webkit-user-select: none;
            user-select: none;
            touch-action: none;
          }
          #viewport {
            position: relative;
            width: 100%;
            height: 100%;
            overflow: hidden;
            display: flex;
            align-items: center;
            justify-content: center;
            \(isFullScreen ? "cursor: grab;" : "cursor: pointer;")
          }
          #viewport.dragging { cursor: grabbing; }
          #stage {
            transform-origin: 0 0;
            will-change: transform;
            display: inline-block;
          }
          #stage svg {
            display: block;
            overflow: visible;
          }
          #stage svg text,
          #stage svg .nodeLabel,
          #stage svg .edgeLabel,
          #stage svg .label {
            font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", "PingFang SC", "Hiragino Sans GB", sans-serif !important;
          }
        </style>
        </head>
        <body>
        <div id="viewport"><div id="stage"></div></div>
        \(cdnFallbackTag)
        <script>
        (function() {
          const IS_FULLSCREEN = \(isFullScreen ? "true" : "false");
          const BG_COLOR = "\(bg)";
          const RAW_CODE = \(jsCodeLiteral);
          const viewport = document.getElementById('viewport');
          const stage = document.getElementById('stage');

          function post(payload) {
            try { window.webkit?.messageHandlers?.lunaMermaid?.postMessage(payload); } catch (_) {}
          }

          function sanitizeCode(src) {
            let s = String(src || '')
              .replace(/^\\uFEFF/, '')
              .replace(/\\r\\n/g, '\\n')
              .replace(/\\r/g, '\\n')
              .trim();
            s = s.replace(/^```(?:mermaid)?\\s*/i, '').replace(/```\\s*$/, '').trim();
            // 修复常见全角分号与行尾孤立反斜杠
            s = s.replace(/；/g, ';').replace(/\\\\+\\n/g, '\\n');
            return s;
          }

          let naturalW = 600;
          let naturalH = 360;
          let fitScale = 1.0;
          let currentScale = 1.0;
          let tx = 0;
          let ty = 0;
          const MIN_REL = 0.5;
          const MAX_REL = 6.0;

          function applyTransform(animated) {
            stage.style.transition = animated ? 'transform 0.18s cubic-bezier(0.22, 1, 0.36, 1)' : 'none';
            stage.style.transform = 'translate3d(' + tx.toFixed(2) + 'px,' + ty.toFixed(2) + 'px,0) scale(' + currentScale.toFixed(4) + ')';
            if (IS_FULLSCREEN && fitScale > 0) {
              post({ type: 'zoom', scale: currentScale / fitScale });
            }
          }

          function clampPan() {
            const vw = viewport.clientWidth || window.innerWidth || 320;
            const vh = viewport.clientHeight || window.innerHeight || 240;
            const sw = naturalW * currentScale;
            const sh = naturalH * currentScale;
            const margin = 48;
            if (sw <= vw) {
              tx = (vw - sw) * 0.5;
            } else {
              tx = Math.min(margin, Math.max(vw - sw - margin, tx));
            }
            if (sh <= vh) {
              ty = (vh - sh) * 0.5;
            } else {
              ty = Math.min(margin, Math.max(vh - sh - margin, ty));
            }
          }

          function fitToViewport(animated) {
            const vw = Math.max(160, viewport.clientWidth || window.innerWidth || 320);
            const vh = Math.max(160, viewport.clientHeight || window.innerHeight || 240);
            const pad = IS_FULLSCREEN ? 28 : 16;
            const availW = Math.max(80, vw - pad * 2);
            const availH = Math.max(80, vh - pad * 2);

            if (IS_FULLSCREEN) {
              fitScale = Math.min(availW / naturalW, availH / naturalH, 1.8);
              fitScale = Math.max(0.12, fitScale);
              currentScale = fitScale;
              tx = (vw - naturalW * currentScale) * 0.5;
              ty = (vh - naturalH * currentScale) * 0.5;
              applyTransform(!!animated);
            } else {
              const inlineScale = Math.min(availW / naturalW, 1.0);
              const fittedH = Math.ceil(naturalH * inlineScale + pad * 2);
              const targetBoxH = Math.min(Math.max(fittedH, 180), 440);
              const finalScale = Math.min(availW / naturalW, (targetBoxH - pad * 2) / naturalH, 1.0);
              fitScale = finalScale;
              currentScale = finalScale;
              tx = (vw - naturalW * currentScale) * 0.5;
              ty = (targetBoxH - naturalH * currentScale) * 0.5;
              applyTransform(false);
              post({
                type: 'ready',
                height: fittedH,
                width: naturalW,
                isLarge: finalScale < 0.72
              });
            }
          }

          function zoomAround(newScale, cx, cy, animated) {
            const minS = fitScale * MIN_REL;
            const maxS = fitScale * MAX_REL;
            const clamped = Math.min(maxS, Math.max(minS, newScale));
            const ratio = clamped / currentScale;
            tx = cx - (cx - tx) * ratio;
            ty = cy - (cy - ty) * ratio;
            currentScale = clamped;
            clampPan();
            applyTransform(animated);
          }

          window.__lunaMermaidZoomIn = function() {
            const vw = viewport.clientWidth || window.innerWidth;
            const vh = viewport.clientHeight || window.innerHeight;
            zoomAround(currentScale * 1.3, vw * 0.5, vh * 0.5, true);
          };
          window.__lunaMermaidZoomOut = function() {
            const vw = viewport.clientWidth || window.innerWidth;
            const vh = viewport.clientHeight || window.innerHeight;
            zoomAround(currentScale / 1.3, vw * 0.5, vh * 0.5, true);
          };
          window.__lunaMermaidReset = function() {
            fitToViewport(true);
          };

          window.__lunaMermaidExportPNG = function() {
            try {
              const svg = stage.querySelector('svg');
              if (!svg) { post({ type: 'exportFallback' }); return; }
              const clone = svg.cloneNode(true);
              clone.setAttribute('xmlns', 'http://www.w3.org/2000/svg');
              clone.setAttribute('width', String(Math.ceil(naturalW)));
              clone.setAttribute('height', String(Math.ceil(naturalH)));
              const pad = 24;
              const outW = Math.ceil(naturalW + pad * 2);
              const outH = Math.ceil(naturalH + pad * 2);
              const scale = Math.min(3, Math.max(1.5, Math.floor(2800 / Math.max(outW, outH)) || 2));
              const serializer = new XMLSerializer();
              const svgStr = serializer.serializeToString(clone);
              const img = new Image();
              img.onload = function() {
                try {
                  const canvas = document.createElement('canvas');
                  canvas.width = Math.ceil(outW * scale);
                  canvas.height = Math.ceil(outH * scale);
                  const ctx = canvas.getContext('2d');
                  ctx.fillStyle = BG_COLOR;
                  ctx.fillRect(0, 0, canvas.width, canvas.height);
                  ctx.scale(scale, scale);
                  ctx.drawImage(img, pad, pad, naturalW, naturalH);
                  const dataUrl = canvas.toDataURL('image/png');
                  post({ type: 'export', dataUrl: dataUrl });
                } catch (_) {
                  post({ type: 'exportFallback' });
                }
              };
              img.onerror = function() { post({ type: 'exportFallback' }); };
              img.src = 'data:image/svg+xml;charset=utf-8,' + encodeURIComponent(svgStr);
            } catch (_) {
              post({ type: 'exportFallback' });
            }
          };

          if (IS_FULLSCREEN) {
            // 1) 鼠标拖拽平移 + 滚轮/触控板缩放 + 双击缩放复位
            let dragging = false;
            let lastX = 0, lastY = 0;

            viewport.addEventListener('mousedown', function(e) {
              if (e.button !== 0) return;
              dragging = true;
              lastX = e.clientX;
              lastY = e.clientY;
              viewport.classList.add('dragging');
            });
            window.addEventListener('mousemove', function(e) {
              if (!dragging) return;
              tx += (e.clientX - lastX);
              ty += (e.clientY - lastY);
              lastX = e.clientX;
              lastY = e.clientY;
              clampPan();
              applyTransform(false);
            });
            window.addEventListener('mouseup', function() {
              dragging = false;
              viewport.classList.remove('dragging');
            });

            viewport.addEventListener('wheel', function(e) {
              e.preventDefault();
              const rect = viewport.getBoundingClientRect();
              const cx = e.clientX - rect.left;
              const cy = e.clientY - rect.top;
              if (e.ctrlKey || e.metaKey || Math.abs(e.deltaY) >= Math.abs(e.deltaX)) {
                const factor = Math.exp(-e.deltaY * (e.ctrlKey ? 0.012 : 0.0025));
                zoomAround(currentScale * factor, cx, cy, false);
              } else {
                tx -= e.deltaX;
                ty -= e.deltaY;
                clampPan();
                applyTransform(false);
              }
            }, { passive: false });

            // macOS 触控板双指捏合（WebKit gesture 事件兼容）
            let gestureStartScale = 1.0;
            viewport.addEventListener('gesturestart', function(e) {
              e.preventDefault();
              gestureStartScale = currentScale;
            }, { passive: false });
            viewport.addEventListener('gesturechange', function(e) {
              e.preventDefault();
              const rect = viewport.getBoundingClientRect();
              const cx = (typeof e.clientX === 'number' && e.clientX > 0) ? (e.clientX - rect.left) : (rect.width * 0.5);
              const cy = (typeof e.clientY === 'number' && e.clientY > 0) ? (e.clientY - rect.top) : (rect.height * 0.5);
              zoomAround(gestureStartScale * (e.scale || 1), cx, cy, false);
            }, { passive: false });
            viewport.addEventListener('gestureend', function(e) {
              e.preventDefault();
            }, { passive: false });

            viewport.addEventListener('dblclick', function(e) {
              const rect = viewport.getBoundingClientRect();
              const cx = e.clientX - rect.left;
              const cy = e.clientY - rect.top;
              if (currentScale > fitScale * 1.15) {
                fitToViewport(true);
              } else {
                zoomAround(fitScale * 2.4, cx, cy, true);
              }
            });

            // 2) iOS / 触屏：单指平移 + 双指捏合无级缩放 + 双击自适应/放大
            let touchMode = 'none';
            let prevDist = 0;
            let prevMidX = 0, prevMidY = 0;
            let lastTapTime = 0, lastTapX = 0, lastTapY = 0;
            let movedDuringTouch = false;

            function touchDist(t0, t1) {
              return Math.hypot(t1.clientX - t0.clientX, t1.clientY - t0.clientY);
            }

            viewport.addEventListener('touchstart', function(e) {
              if (e.touches.length === 1) {
                touchMode = 'pan';
                movedDuringTouch = false;
                lastX = e.touches[0].clientX;
                lastY = e.touches[0].clientY;
              } else if (e.touches.length === 2) {
                touchMode = 'pinch';
                movedDuringTouch = true;
                prevDist = Math.max(10, touchDist(e.touches[0], e.touches[1]));
                prevMidX = (e.touches[0].clientX + e.touches[1].clientX) * 0.5;
                prevMidY = (e.touches[0].clientY + e.touches[1].clientY) * 0.5;
              }
            }, { passive: true });

            viewport.addEventListener('touchmove', function(e) {
              e.preventDefault();
              if (touchMode === 'pan' && e.touches.length === 1) {
                const dx = e.touches[0].clientX - lastX;
                const dy = e.touches[0].clientY - lastY;
                if (Math.abs(dx) > 3 || Math.abs(dy) > 3) movedDuringTouch = true;
                tx += dx;
                ty += dy;
                lastX = e.touches[0].clientX;
                lastY = e.touches[0].clientY;
                clampPan();
                applyTransform(false);
              } else if (e.touches.length === 2) {
                touchMode = 'pinch';
                const d = Math.max(10, touchDist(e.touches[0], e.touches[1]));
                const midX = (e.touches[0].clientX + e.touches[1].clientX) * 0.5;
                const midY = (e.touches[0].clientY + e.touches[1].clientY) * 0.5;
                const factor = d / prevDist;
                tx += (midX - prevMidX);
                ty += (midY - prevMidY);
                const rect = viewport.getBoundingClientRect();
                zoomAround(currentScale * factor, midX - rect.left, midY - rect.top, false);
                prevDist = d;
                prevMidX = midX;
                prevMidY = midY;
              }
            }, { passive: false });

            viewport.addEventListener('touchend', function(e) {
              if (e.touches.length === 0) {
                if (touchMode === 'pan' && !movedDuringTouch && e.changedTouches.length === 1) {
                  const now = Date.now();
                  const t = e.changedTouches[0];
                  if (now - lastTapTime < 320 && Math.hypot(t.clientX - lastTapX, t.clientY - lastTapY) < 40) {
                    const rect = viewport.getBoundingClientRect();
                    if (currentScale > fitScale * 1.15) {
                      fitToViewport(true);
                    } else {
                      zoomAround(fitScale * 2.5, t.clientX - rect.left, t.clientY - rect.top, true);
                    }
                    lastTapTime = 0;
                  } else {
                    lastTapTime = now;
                    lastTapX = t.clientX;
                    lastTapY = t.clientY;
                  }
                }
                touchMode = 'none';
              } else if (e.touches.length === 1) {
                touchMode = 'pan';
                lastX = e.touches[0].clientX;
                lastY = e.touches[0].clientY;
              }
            }, { passive: true });
          }

          window.addEventListener('resize', function() {
            if (naturalW > 0 && naturalH > 0) fitToViewport(false);
          });

          async function renderDiagram() {
            const timeoutId = setTimeout(function() {
              if (!stage.querySelector('svg')) post({ type: 'error', reason: 'timeout' });
            }, 8000);
            try {
              if (!window.mermaid) {
                clearTimeout(timeoutId);
                post({ type: 'error', reason: 'no_engine' });
                return;
              }
              mermaid.initialize({
                startOnLoad: false,
                securityLevel: 'strict',
                theme: 'base',
                themeVariables: {
                  fontFamily: '-apple-system, BlinkMacSystemFont, "SF Pro Text", "PingFang SC", "Hiragino Sans GB", sans-serif',
                  fontSize: '14px',
                  background: BG_COLOR,
                  mainBkg: '\(nodeFill)',
                  primaryColor: '\(nodeFill)',
                  primaryTextColor: '\(fg)',
                  primaryBorderColor: '\(nodeBorder)',
                  secondaryColor: '\(secondaryFill)',
                  secondaryTextColor: '\(fg)',
                  secondaryBorderColor: '\(nodeBorder)',
                  tertiaryColor: '\(tertiaryFill)',
                  tertiaryTextColor: '\(fg)',
                  tertiaryBorderColor: '\(clusterBorder)',
                  lineColor: '\(lineColor)',
                  textColor: '\(fg)',
                  clusterBkg: '\(clusterBg)',
                  clusterBorder: '\(clusterBorder)',
                  edgeLabelBackground: '\(edgeLabelBg)',
                  actorBkg: '\(nodeFill)',
                  actorBorder: '\(nodeBorder)',
                  actorTextColor: '\(fg)',
                  actorLineColor: '\(lineColor)',
                  signalColor: '\(lineColor)',
                  signalTextColor: '\(fg)',
                  noteBkgColor: '\(noteBg)',
                  noteBorderColor: '\(noteBorder)',
                  noteTextColor: '\(fg)'
                },
                flowchart: { htmlLabels: true, curve: 'basis', padding: 14, nodeSpacing: 34, rankSpacing: 42, useMaxWidth: false },
                sequence: { useMaxWidth: false, actorMargin: 40, messageMargin: 32 },
                gantt: { useMaxWidth: false }
              });

              let rendered = null;
              try {
                rendered = await mermaid.render('luna-mermaid-svg', RAW_CODE);
              } catch (_) {
                const cleaned = sanitizeCode(RAW_CODE);
                rendered = await mermaid.render('luna-mermaid-svg-fallback', cleaned);
              }

              clearTimeout(timeoutId);
              if (!rendered || !rendered.svg) {
                post({ type: 'error', reason: 'empty' });
                return;
              }

              stage.innerHTML = rendered.svg;
              const svg = stage.querySelector('svg');
              if (!svg) {
                post({ type: 'error', reason: 'no_svg' });
                return;
              }

              svg.removeAttribute('style');
              let vb = svg.viewBox && svg.viewBox.baseVal;
              if (vb && vb.width > 0 && vb.height > 0) {
                naturalW = vb.width;
                naturalH = vb.height;
              } else {
                const box = svg.getBBox ? svg.getBBox() : { x: 0, y: 0, width: 600, height: 360 };
                naturalW = Math.max(120, box.width + 20);
                naturalH = Math.max(80, box.height + 20);
                svg.setAttribute('viewBox', (box.x - 10) + ' ' + (box.y - 10) + ' ' + naturalW + ' ' + naturalH);
              }
              svg.setAttribute('width', String(Math.ceil(naturalW)));
              svg.setAttribute('height', String(Math.ceil(naturalH)));

              requestAnimationFrame(function() {
                fitToViewport(false);
                if (IS_FULLSCREEN) {
                  post({ type: 'ready', height: naturalH, width: naturalW, isLarge: false });
                }
              });
            } catch (err) {
              clearTimeout(timeoutId);
              post({ type: 'error', reason: 'render_failed' });
            }
          }

          if (document.readyState === 'loading') {
            document.addEventListener('DOMContentLoaded', renderDiagram);
          } else {
            renderDiagram();
          }
        })();
        </script>
        </body>
        </html>
        """
    }
}

// MARK: - 5. 跨平台 Mermaid 专属 WKWebView（注入离线 UserScript + 双向通信）

private final class LunaMermaidWebCoordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
    var onReady: (CGFloat, Bool) -> Void
    var onError: () -> Void
    weak var controller: LunaMermaidWebController?
    var lastKey = ""
    var lastHTML = ""
    private var recoveryAttempts = 0

    init(
        controller: LunaMermaidWebController?,
        onReady: @escaping (CGFloat, Bool) -> Void,
        onError: @escaping () -> Void
    ) {
        self.controller = controller
        self.onReady = onReady
        self.onError = onError
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any], let type = body["type"] as? String else { return }
        let height = (body["height"] as? NSNumber)?.doubleValue ?? 0
        let isLarge = (body["isLarge"] as? Bool) ?? false
        let scale = (body["scale"] as? NSNumber)?.doubleValue
        let dataUrl = body["dataUrl"] as? String

        Task { @MainActor [weak self] in
            guard let self else { return }
            switch type {
            case "ready":
                self.recoveryAttempts = 0
                self.onReady(CGFloat(height), isLarge)
            case "zoom":
                if let scale, let ctrl = self.controller {
                    let next = CGFloat(scale)
                    if abs(ctrl.relativeZoom - next) > 0.01 {
                        ctrl.relativeZoom = next
                    }
                }
            case "export":
                if let dataUrl,
                   let comma = dataUrl.firstIndex(of: ",") {
                    let b64 = String(dataUrl[dataUrl.index(after: comma)...])
                    let data = Data(base64Encoded: b64)
                    self.controller?.exportCompletion?(data)
                } else {
                    self.controller?.exportCompletion?(nil)
                }
            case "exportFallback":
                self.controller?.exportCompletion?(nil)
            case "error":
                self.onError()
            default:
                break
            }
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        Task { @MainActor [weak self] in self?.onError() }
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            if self.recoveryAttempts < 2, !self.lastHTML.isEmpty {
                self.recoveryAttempts += 1
                webView.loadHTMLString(self.lastHTML, baseURL: nil)
            } else {
                self.onError()
            }
        }
    }

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
    ) {
        decisionHandler(navigationAction.navigationType == .other ? .allow : .cancel)
    }
}

#if os(iOS)
private struct LunaMermaidWebView: UIViewRepresentable {
    let documentHTML: String
    let cacheKey: String
    let isFullScreen: Bool
    let controller: LunaMermaidWebController?
    let onReady: (CGFloat, Bool) -> Void
    let onError: () -> Void

    func makeCoordinator() -> LunaMermaidWebCoordinator {
        LunaMermaidWebCoordinator(controller: controller, onReady: onReady, onError: onError)
    }

    func makeUIView(context: Context) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        cfg.processPool = LunaSharedWebProcessPool.shared
        cfg.websiteDataStore = .nonPersistent()
        cfg.userContentController.add(context.coordinator, name: "lunaMermaid")
        if let script = LunaMermaidOfflineEngine.userScript() {
            cfg.userContentController.addUserScript(script)
        }
        let wv = WKWebView(frame: .zero, configuration: cfg)
        wv.navigationDelegate = context.coordinator
        wv.isOpaque = false
        wv.backgroundColor = .clear
        wv.scrollView.isScrollEnabled = false
        wv.scrollView.bounces = false
        wv.scrollView.pinchGestureRecognizer?.isEnabled = false
        wv.isUserInteractionEnabled = isFullScreen
        controller?.webView = wv
        context.coordinator.lastKey = cacheKey
        context.coordinator.lastHTML = documentHTML
        wv.loadHTMLString(documentHTML, baseURL: nil)
        return wv
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        context.coordinator.controller = controller
        context.coordinator.onReady = onReady
        context.coordinator.onError = onError
        controller?.webView = uiView
        if context.coordinator.lastKey != cacheKey {
            context.coordinator.lastKey = cacheKey
            context.coordinator.lastHTML = documentHTML
            uiView.loadHTMLString(documentHTML, baseURL: nil)
        }
    }

    static func dismantleUIView(_ uiView: WKWebView, coordinator: LunaMermaidWebCoordinator) {
        if coordinator.controller?.webView === uiView {
            coordinator.controller?.webView = nil
        }
        uiView.stopLoading()
        uiView.navigationDelegate = nil
        uiView.configuration.userContentController.removeAllScriptMessageHandlers()
        uiView.configuration.userContentController.removeAllUserScripts()
        uiView.loadHTMLString("", baseURL: nil)
    }
}
#elseif os(macOS)
private final class LunaMacMermaidWKWebView: WKWebView {
    var passThroughInput = false

    override func hitTest(_ point: NSPoint) -> NSView? {
        passThroughInput ? nil : super.hitTest(point)
    }

    override func scrollWheel(with event: NSEvent) {
        if passThroughInput {
            nextResponder?.scrollWheel(with: event)
        } else {
            super.scrollWheel(with: event)
        }
    }
}

private struct LunaMermaidWebView: NSViewRepresentable {
    let documentHTML: String
    let cacheKey: String
    let isFullScreen: Bool
    let controller: LunaMermaidWebController?
    let onReady: (CGFloat, Bool) -> Void
    let onError: () -> Void

    func makeCoordinator() -> LunaMermaidWebCoordinator {
        LunaMermaidWebCoordinator(controller: controller, onReady: onReady, onError: onError)
    }

    func makeNSView(context: Context) -> LunaMacMermaidWKWebView {
        let cfg = WKWebViewConfiguration()
        cfg.processPool = LunaSharedWebProcessPool.shared
        cfg.websiteDataStore = .nonPersistent()
        cfg.userContentController.add(context.coordinator, name: "lunaMermaid")
        if let script = LunaMermaidOfflineEngine.userScript() {
            cfg.userContentController.addUserScript(script)
        }
        let wv = LunaMacMermaidWKWebView(frame: .zero, configuration: cfg)
        wv.passThroughInput = !isFullScreen
        wv.navigationDelegate = context.coordinator
        wv.allowsMagnification = false
        wv.setValue(false, forKey: "drawsBackground")
        controller?.webView = wv
        context.coordinator.lastKey = cacheKey
        context.coordinator.lastHTML = documentHTML
        wv.loadHTMLString(documentHTML, baseURL: nil)
        return wv
    }

    func updateNSView(_ nsView: LunaMacMermaidWKWebView, context: Context) {
        nsView.passThroughInput = !isFullScreen
        context.coordinator.controller = controller
        context.coordinator.onReady = onReady
        context.coordinator.onError = onError
        controller?.webView = nsView
        if context.coordinator.lastKey != cacheKey {
            context.coordinator.lastKey = cacheKey
            context.coordinator.lastHTML = documentHTML
            nsView.loadHTMLString(documentHTML, baseURL: nil)
        }
    }

    static func dismantleNSView(_ nsView: LunaMacMermaidWKWebView, coordinator: LunaMermaidWebCoordinator) {
        if coordinator.controller?.webView === nsView {
            coordinator.controller?.webView = nil
        }
        nsView.stopLoading()
        nsView.navigationDelegate = nil
        nsView.configuration.userContentController.removeAllScriptMessageHandlers()
        nsView.configuration.userContentController.removeAllUserScripts()
        nsView.loadHTMLString("", baseURL: nil)
    }
}
#endif
