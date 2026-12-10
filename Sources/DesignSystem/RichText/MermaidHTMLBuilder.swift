import Foundation

// MARK: - 4. Mermaid HTML 构建器（高对比浅深色主题 + 复杂语法容错 + 全屏 6x 矢量缩放平移画布）

enum LunaMermaidHTMLBuilder {
    static func jsonEncodedString(_ raw: String) -> String {
        let base: String
        if let data = try? JSONSerialization.data(withJSONObject: [raw], options: []),
           let str = String(data: data, encoding: .utf8),
           str.count >= 2
        {
            // 去掉外层 [ ]，得到标准双引号转义 JS 字符串字面量
            base = String(str.dropFirst().dropLast())
        } else {
            let escaped = raw
                .replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "\"", with: "\\\"")
                .replacingOccurrences(of: "\n", with: "\\n")
                .replacingOccurrences(of: "\r", with: "\\r")
            base = "\"\(escaped)\""
        }
        // 堵死 </script> 提前闭合脚本标签及 JS 行分隔符语法错误
        return base
            .replacingOccurrences(of: "</", with: "<\\/")
            .replacingOccurrences(of: "\u{2028}", with: "\\u2028")
            .replacingOccurrences(of: "\u{2029}", with: "\\u2029")
    }

    private struct ThemePalette {
        let bg, fg, nodeFill, nodeBorder, lineColor: String
        let secondaryFill, tertiaryFill, clusterBg, clusterBorder, edgeLabelBg, noteBg, noteBorder: String

        init(isDark: Bool) {
            bg = isDark ? "#1C1C1E" : "#FFFFFF"
            fg = isDark ? "#F2F2F7" : "#111827"
            nodeFill = isDark ? "#2C2C2E" : "#F3F6FA"
            nodeBorder = isDark ? "#60A5FA" : "#3B82F6"
            lineColor = isDark ? "#A1A1AA" : "#475569"
            secondaryFill = isDark ? "#242426" : "#EEF2FF"
            tertiaryFill = isDark ? "#1F2937" : "#F8FAFC"
            clusterBg = isDark ? "#232326" : "#F8FAFC"
            clusterBorder = isDark ? "#48484A" : "#CBD5E1"
            edgeLabelBg = isDark ? "#1C1C1E" : "#FFFFFF"
            noteBg = isDark ? "#3A311D" : "#FEF9C3"
            noteBorder = isDark ? "#CA8A04" : "#EAB308"
        }
    }

    static func themeConfigJS(isDark: Bool) -> String {
        let p = ThemePalette(isDark: isDark)
        return """
        {
          startOnLoad: false,
          securityLevel: 'strict',
          htmlLabels: false,
          theme: 'base',
          themeVariables: {
            fontFamily: '-apple-system, BlinkMacSystemFont, "SF Pro Text", "PingFang SC", "Hiragino Sans GB", sans-serif',
            fontSize: '14px',
            background: '\(p.bg)',
            mainBkg: '\(p.nodeFill)',
            primaryColor: '\(p.nodeFill)',
            primaryTextColor: '\(p.fg)',
            primaryBorderColor: '\(p.nodeBorder)',
            secondaryColor: '\(p.secondaryFill)',
            secondaryTextColor: '\(p.fg)',
            secondaryBorderColor: '\(p.nodeBorder)',
            tertiaryColor: '\(p.tertiaryFill)',
            tertiaryTextColor: '\(p.fg)',
            tertiaryBorderColor: '\(p.clusterBorder)',
            lineColor: '\(p.lineColor)',
            textColor: '\(p.fg)',
            clusterBkg: '\(p.clusterBg)',
            clusterBorder: '\(p.clusterBorder)',
            edgeLabelBackground: '\(p.edgeLabelBg)',
            actorBkg: '\(p.nodeFill)',
            actorBorder: '\(p.nodeBorder)',
            actorTextColor: '\(p.fg)',
            actorLineColor: '\(p.lineColor)',
            signalColor: '\(p.lineColor)',
            signalTextColor: '\(p.fg)',
            noteBkgColor: '\(p.noteBg)',
            noteBorderColor: '\(p.noteBorder)',
            noteTextColor: '\(p.fg)'
          },
          flowchart: { htmlLabels: false, curve: 'basis', padding: 14, nodeSpacing: 34, rankSpacing: 42, useMaxWidth: false },
          sequence: { useMaxWidth: false, actorMargin: 40, messageMargin: 32 },
          gantt: { useMaxWidth: false }
        }
        """
    }

    static var sharedSanitizeAndErrorJS: String {
        """
          function sanitizeCode(src) {
            let s = String(src || '')
              .replace(/^\\uFEFF/, '')
              .replace(/\\r\\n/g, '\\n')
              .replace(/\\r/g, '\\n')
              .trim();
            // 剥离残留的 YAML frontmatter
            s = s.replace(/^---\\s*\\n[\\s\\S]*?\\n---\\s*\\n/, '').trim();
            // 剥离外层或孤立的 Markdown 代码围栏
            s = s.replace(/^```(?:mermaid)?\\s*\\n?/i, '').replace(/\\n?```\\s*$/, '').trim();
            // 修复常见中文标点与误用箭头
            s = s
              .replace(/——>/g, '-->')
              .replace(/—>/g, '-->')
              .replace(/→/g, '-->')
              .replace(/；/g, ';')
              .replace(/\\u3000/g, ' ')
              .replace(/\\\\+\\n/g, '\\n')
              .replace(/<br\\s*\\/?>/gi, '<br/>');
            // 自动给未加引号、但内部含特殊字符 ( ) : / & < > " 的方括号节点加双引号
            s = s.replace(/([A-Za-z0-9_\\u4e00-\\u9fa5-]+)\\[([^\\]\\n]+)\\]/g, function(full, id, inner, offset, whole) {
              const prev = offset > 0 ? whole[offset - 1] : '';
              const next = whole[offset + full.length] || '';
              if (prev === '[' || next === ']') return full;
              const trimmed = inner.trim();
              if (!trimmed) return full;
              if ((trimmed.startsWith('"') && trimmed.endsWith('"')) || (trimmed.startsWith("'") && trimmed.endsWith("'"))) {
                return full;
              }
              // 保留 Mermaid 梯形/平行四边形/圆柱等特殊图形语法
              if ((trimmed.startsWith('/') && trimmed.endsWith('/')) ||
                  (trimmed.startsWith('\\\\') && trimmed.endsWith('\\\\')) ||
                  (trimmed.startsWith('/') && trimmed.endsWith('\\\\')) ||
                  (trimmed.startsWith('\\\\') && trimmed.endsWith('/')) ||
                  (trimmed.startsWith('(') && trimmed.endsWith(')'))) {
                return full;
              }
              if (/[():\\/&<>"]/.test(trimmed)) {
                const safeInner = trimmed.replace(/"/g, "'");
                return id + '["' + safeInner + '"]';
              }
              return full;
            });
            return s;
          }

          function formatFriendlyError(err) {
            const raw = String((err && (err.message || err.str)) || err || '');
            const lineMatch = raw.match(/line\\s+(\\d+)/i);
            if (lineMatch) {
              return '第 ' + lineMatch[1] + ' 行内容格式有冲突，已为你保留原文';
            }
            return '这张流程图暂时画不出来，已为你保留原文';
          }
        """
    }

    private static func mermaidScriptTagsAndCSP(hasOfflineBundle: Bool) -> (cdnTag: String, csp: String) {
        let cdnTag = hasOfflineBundle
            ? ""
            : "<script src=\"https://cdn.jsdelivr.net/npm/mermaid@11/dist/mermaid.min.js\"></script>"
        let csp = hasOfflineBundle
            ? "default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; img-src data: blob:; font-src data:;"
            : "default-src 'none'; script-src 'unsafe-inline' https://cdn.jsdelivr.net; style-src 'unsafe-inline'; img-src data: blob:; font-src data:;"
        return (cdnTag, csp)
    }

    static func buildHTML(code: String, isDark: Bool, isFullScreen: Bool, hasOfflineBundle: Bool) -> String {
        let jsCodeLiteral = jsonEncodedString(code)
        let bg = isDark ? "#1C1C1E" : "#FFFFFF"
        let fg = isDark ? "#F2F2F7" : "#111827"
        let themeJS = themeConfigJS(isDark: isDark)
        let tags = mermaidScriptTagsAndCSP(hasOfflineBundle: hasOfflineBundle)
        let cssBlock = stageViewportCSS(isDark: isDark, isFullScreen: isFullScreen, bg: bg, fg: fg)
        let renderBlock = renderDiagramJS(themeJS: themeJS)

        return """
        <!doctype html>
        <html>
        <head>
        <meta charset="utf-8" />
        <meta name="viewport" content="width=device-width,initial-scale=1.0,maximum-scale=1.0,user-scalable=no" />
        <meta http-equiv="Content-Security-Policy" content="\(tags.csp)" />
        \(cssBlock)
        </head>
        <body>
        <div id="viewport"><div id="stage"></div></div>
        \(tags.cdnTag)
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

        \(sharedSanitizeAndErrorJS)

        \(viewportTransformAndExportJS)

        \(fullscreenGesturesAndResizeJS)

        \(renderBlock)
        })();
        </script>
        </body>
        </html>
        """
    }

    static func buildPoolHostHTML(hasOfflineBundle: Bool) -> String {
        let lightThemeJS = themeConfigJS(isDark: false)
        let darkThemeJS = themeConfigJS(isDark: true)
        let tags = mermaidScriptTagsAndCSP(hasOfflineBundle: hasOfflineBundle)

        return """
        <!doctype html>
        <html>
        <head>
        <meta charset="utf-8" />
        <meta http-equiv="Content-Security-Policy" content="\(tags.csp)" />
        \(poolHostCSS)
        </head>
        <body>
        <div id="pool-stage"></div>
        \(tags.cdnTag)
        <script>
        (function() {
          const LIGHT_CFG = \(lightThemeJS);
          const DARK_CFG = \(darkThemeJS);
          const stage = document.getElementById('pool-stage');

          function post(payload) {
            try { window.webkit?.messageHandlers?.lunaMermaidPool?.postMessage(payload); } catch (_) {}
          }

        \(sharedSanitizeAndErrorJS)

        \(poolRenderFunctionJS)

          post({ type: 'poolHostReady' });
        })();
        </script>
        </body>
        </html>
        """
    }
}
