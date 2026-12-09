#if os(macOS)
import SwiftUI

// MARK: - macOS 出版级 Markdown 渲染视图（复用 LunaMarkdownView.parseBlocks，清零横线/引用外框/表格厚灰顶栏）

struct MacMarkdownView: View, Equatable {
    static func == (lhs: MacMarkdownView, rhs: MacMarkdownView) -> Bool {
        lhs.text == rhs.text
            && lhs.isUser == rhs.isUser
            && lhs.isStreaming == rhs.isStreaming
            && lhs.fontScale == rhs.fontScale
    }

    let text: String
    let isUser: Bool
    var isStreaming: Bool = false
    var fontScale: Double = AppRouter.shared.macFontScale

    private var blocks: [LunaRichBlock] {
        RichMarkdownBlockCache.shared.blocks(for: text, isStreaming: isStreaming, parser: LunaMarkdownView.parseBlocks)
    }

    var body: some View {
        let resolvedBlocks = blocks
        VStack(alignment: .leading, spacing: 10) {
            ForEach(resolvedBlocks) { block in
                MacMarkdownBlockRow(block: block, isUser: isUser, fontScale: fontScale)
                    .equatable()
            }
        }
        .tint(Color.accentColor)
        .textSelection(.enabled)
    }
}

private struct MacMarkdownBlockRow: View, Equatable {
    static func == (lhs: MacMarkdownBlockRow, rhs: MacMarkdownBlockRow) -> Bool {
        lhs.block == rhs.block && lhs.isUser == rhs.isUser && lhs.fontScale == rhs.fontScale
    }

    let block: LunaRichBlock
    let isUser: Bool
    let fontScale: Double

    @Environment(\.colorScheme) private var scheme
    @State private var copiedCodeId: Int? = nil
    @State private var isCodeExpanded = false
    @State private var isTableHovered = false

    private static let longCodeCollapseThresholdLines = 30
    private static let longCodePreviewLineCount = 20

    var body: some View {
        switch block {
        case .heading(_, let level, let content):
            headingView(level: level, content: content)

        case .table(_, let headers, let alignments, let rows):
            tableView(headers: headers, alignments: alignments, rows: rows)

        case .callout(_, let kind, let title, let content):
            calloutView(kind: kind, title: title, content: content)

        case .bullet(_, let level, let marker, let content):
            bulletView(level: level, marker: marker, content: content)

        case .checklist(_, let level, let checked, let content):
            checklistView(level: level, checked: checked, content: content)

        case .quote(_, let content):
            quoteView(content: content)

        case .divider:
            Rectangle()
                .fill(MacNativeColors.separator.opacity(0.65))
                .frame(height: 0.5)
                .padding(.vertical, 6)

        case .chart(let id, let rawJSON, let spec, let streaming):
            if let spec {
                LunaNativeChartCard(spec: spec)
            } else if streaming {
                streamingPlaceholder("正在绘制图表…")
            } else {
                codeBlockView(id: id, lang: "chart", code: rawJSON)
            }

        case .htmlView(let id, let html, let title, let streaming):
            if streaming {
                streamingPlaceholder("正在渲染交互视图…")
            } else {
                LunaHTMLChartCardView(html: html, title: title, blockId: id, copiedCodeId: $copiedCodeId) {
                    LunaClipboard.copy($0)
                }
            }

        case .mermaid(let id, let code, let streaming):
            if streaming {
                streamingPlaceholder("正在绘制流程图…")
            } else {
                LunaMermaidCardView(code: code, blockId: id, copiedCodeId: $copiedCodeId) {
                    LunaClipboard.copy($0)
                }
            }

        case .code(let id, let lang, let code, _):
            codeBlockView(id: id, lang: lang, code: code)

        case .paragraph(_, let content):
            inlineText(content)
                .font(MacTypography.body)
                .lineSpacing(6.0)
                .foregroundStyle(MacNativeColors.label)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - 无横线印刷级标题（用字号差 + 慷慨段前留白建立层级）

    private func headingView(level: Int, content: String) -> some View {
        let font: Font = {
            switch level {
            case 1: return MacTypography.heading1
            case 2: return MacTypography.heading2
            case 3: return MacTypography.heading3
            default: return MacTypography.heading4
            }
        }()
        let topPad: CGFloat = level == 1 ? 20 : (level == 2 ? 16 : (level == 3 ? 12 : 8))
        let bottomPad: CGFloat = level == 1 ? 4 : (level == 2 ? 3 : 2)

        return inlineText(content)
            .font(font)
            .foregroundStyle(MacNativeColors.label)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, topPad)
            .padding(.bottom, bottomPad)
    }

    // MARK: - 无序 / 有序列表（柔和次级项目符号 + 等宽右对齐序号）

    private func bulletView(level: Int, marker: String, content: String) -> some View {
        let isOrdered = marker.hasSuffix(".") || marker.hasSuffix(")")
        let indent = CGFloat(min(level, 4)) * 18
        return HStack(alignment: .firstTextBaseline, spacing: 8) {
            if isOrdered {
                Text(marker)
                    .font(MacTypography.body.monospacedDigit())
                    .foregroundStyle(MacNativeColors.secondaryLabel)
                    .frame(minWidth: 18, alignment: .trailing)
            } else {
                Text("•")
                    .font(MacTypography.body)
                    .foregroundStyle(MacNativeColors.secondaryLabel)
                    .frame(width: 12, alignment: .center)
            }
            inlineText(content)
                .font(MacTypography.body)
                .lineSpacing(5.5)
                .foregroundStyle(MacNativeColors.label)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.leading, indent)
    }

    private func checklistView(level: Int, checked: Bool, content: String) -> some View {
        let indent = CGFloat(min(level, 4)) * 18
        return HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: checked ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 13.5))
                .foregroundStyle(checked ? MacNativeColors.systemGreen : MacNativeColors.tertiaryLabel)
            inlineText(content)
                .font(MacTypography.body)
                .lineSpacing(5.5)
                .foregroundStyle(checked ? MacNativeColors.secondaryLabel : MacNativeColors.label)
                .strikethrough(checked, color: MacNativeColors.tertiaryLabel)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.leading, indent)
    }

    // MARK: - 纯净无外框引用块（Apple Notes / Bear 风格）

    private func quoteView(content: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            RoundedRectangle(cornerRadius: 1.25, style: .continuous)
                .fill(MacNativeColors.separator)
                .frame(width: 2.5)
                .padding(.vertical, 2)

            inlineText(content)
                .font(MacTypography.quote)
                .lineSpacing(5.5)
                .foregroundStyle(MacNativeColors.secondaryLabel)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 2)
    }

    // MARK: - 克制 Callout（极淡底 + 3pt 竖条 + 10pt 圆角，无重描边）

    private func calloutView(kind: LunaCalloutKind, title: String?, content: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                .fill(kind.tint)
                .frame(width: 3)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Image(systemName: kind.icon)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(kind.tint)
                    Text(title?.isEmpty == false ? title! : kind.label)
                        .font(MacTypography.controlLabel.weight(.semibold))
                        .foregroundStyle(kind.tint)
                }
                inlineText(content)
                    .font(MacTypography.body)
                    .lineSpacing(MacSpacing.bodyLineSpacing)
                    .foregroundStyle(MacNativeColors.label)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(kind.tint.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    // MARK: - 极简代码块（10pt 圆角 + 默认语法高亮 + 共用底色 30pt 顶栏）

    private func codeBlockView(id: Int, lang: String, code: String) -> some View {
        let lines = code.split(separator: "\n", omittingEmptySubsequences: false)
        let isVeryLong = lines.count > Self.longCodeCollapseThresholdLines
        let shouldCollapse = isVeryLong && !isCodeExpanded
        let visibleCode = shouldCollapse ? lines.prefix(Self.longCodePreviewLineCount).joined(separator: "\n") : code
        let surface = MacNativeColors.codeSurfaceFill(scheme)

        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Text(lang.isEmpty ? "text" : lang.lowercased())
                    .font(MacTypography.scaled(12.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(MacNativeColors.secondaryLabel)
                if isVeryLong {
                    Text("· \(lines.count) 行")
                        .font(MacTypography.metadata.monospacedDigit())
                        .foregroundStyle(MacNativeColors.tertiaryLabel)
                }
                Spacer()
                Button {
                    LunaClipboard.copy(code)
                    copiedCodeId = id
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(1500))
                        if copiedCodeId == id { copiedCodeId = nil }
                    }
                } label: {
                    Label(copiedCodeId == id ? "已复制" : "复制", systemImage: copiedCodeId == id ? "checkmark" : "doc.on.doc")
                        .font(MacTypography.metadataMedium)
                        .foregroundStyle(copiedCodeId == id ? MacNativeColors.systemGreen : MacNativeColors.secondaryLabel)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 4)
                        .macNativeHover(cornerRadius: 6)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 12)
            .frame(height: 34)

            Rectangle()
                .fill(MacNativeColors.separator.opacity(0.55))
                .frame(height: 0.5)

            ScrollView(.horizontal, showsIndicators: true) {
                Text(LunaFastCodeHighlighter.highlight(visibleCode, language: lang))
                    .font(MacTypography.code)
                    .lineSpacing(MacSpacing.codeLineSpacing)
                    .textSelection(.enabled)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            if isVeryLong {
                Rectangle()
                    .fill(MacNativeColors.separator.opacity(0.45))
                    .frame(height: 0.5)
                Button {
                    withAnimation(.easeOut(duration: 0.16)) {
                        isCodeExpanded.toggle()
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: isCodeExpanded ? "chevron.up" : "chevron.down")
                            .font(.system(size: 12, weight: .semibold))
                        Text(isCodeExpanded ? "收起代码" : "展开其余 \(lines.count - Self.longCodePreviewLineCount) 行")
                            .font(MacTypography.metadataMedium)
                    }
                    .foregroundStyle(MacNativeColors.secondaryLabel)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .background(surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(MacNativeColors.separator.opacity(0.55), lineWidth: 0.5)
        )
    }

    // MARK: - 极净 GFM 表格（无厚灰顶栏、无竖线、Hover 浮现全屏按钮）

    private func tableView(headers: [String], alignments: [LunaTableAlignment], rows: [[String]]) -> some View {
        let colCount = max(headers.count, rows.map(\.count).max() ?? 0)
        return ZStack(alignment: .topTrailing) {
            ScrollView(.horizontal, showsIndicators: true) {
                Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 0) {
                    if !headers.isEmpty {
                        GridRow {
                            ForEach(0..<colCount, id: \.self) { col in
                                let align = col < alignments.count ? alignments[col] : .leading
                                let text = col < headers.count ? headers[col] : ""
                                inlineText(text)
                                    .font(MacTypography.tableHeader.monospacedDigit())
                                    .foregroundStyle(MacNativeColors.secondaryLabel)
                                    .multilineTextAlignment(align.textAlignment)
                                    .frame(minWidth: 72, maxWidth: 260, alignment: align.frameAlignment)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 8)
                            }
                        }
                        .background(Color.primary.opacity(scheme == .dark ? 0.05 : 0.035))

                        Rectangle()
                            .fill(MacNativeColors.separator.opacity(0.65))
                            .frame(height: 0.5)
                    }

                    ForEach(Array(rows.enumerated()), id: \.offset) { rowIdx, row in
                        GridRow {
                            ForEach(0..<colCount, id: \.self) { col in
                                let align = col < alignments.count ? alignments[col] : .leading
                                let cell = col < row.count ? row[col] : ""
                                inlineText(cell)
                                    .font(MacTypography.tableCell.monospacedDigit())
                                    .foregroundStyle(MacNativeColors.label)
                                    .multilineTextAlignment(align.textAlignment)
                                    .frame(minWidth: 72, maxWidth: 260, alignment: align.frameAlignment)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 7.5)
                            }
                        }
                        if rowIdx < rows.count - 1 {
                            Rectangle()
                                .fill(MacNativeColors.separator.opacity(0.4))
                                .frame(height: 0.5)
                        }
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(MacNativeColors.separator.opacity(0.55), lineWidth: 0.5)
            )

            if isTableHovered {
                Button {
                    LunaVisualFullScreenPresenter.shared.present(
                        .table(id: "mac-table-\(block.id)", headers: headers, alignments: alignments, rows: rows)
                    )
                } label: {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(MacNativeColors.secondaryLabel)
                        .frame(width: 28, height: 28)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .strokeBorder(MacNativeColors.separator.opacity(0.5), lineWidth: 0.5)
                        )
                }
                .buttonStyle(.plain)
                .help("全屏查看表格")
                .padding(6)
                .transition(.opacity)
            }
        }
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.1)) {
                isTableHovered = hovering
            }
        }
    }

    private func streamingPlaceholder(_ title: String) -> some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.mini)
            Text(title)
                .font(.system(size: 12.5))
                .foregroundStyle(MacNativeColors.secondaryLabel)
        }
        .padding(.vertical, 6)
    }

    @ViewBuilder
    private func inlineText(_ raw: String) -> some View {
        let cleaned = raw.contains("file://") ? LunaMarkdownView.simplifyLocalFileLinks(raw) : raw
        if let attr = InlineMarkdownCache.shared.attributedString(
            for: cleaned,
            highlightStatusKeywords: !isUser,
            cacheResult: true,
            isStreamingTail: false
        ) {
            Text(attr)
        } else {
            Text(InlineMarkdownCache.stripResidualMarkers(cleaned))
        }
    }
}
#endif
