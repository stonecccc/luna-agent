import SwiftUI

// MARK: - GFM 横向可滚原生表格组件、后台列宽预计算与流式骨架占位

public struct LunaPrecomputedTableLayout: Equatable, Sendable {
    public let columnWidths: [CGFloat]
    public let headerCells: [AttributedString]
    public let rowCells: [[AttributedString]]

    public init(columnWidths: [CGFloat], headerCells: [AttributedString], rowCells: [[AttributedString]]) {
        self.columnWidths = columnWidths
        self.headerCells = headerCells
        self.rowCells = rowCells
    }

    /// 单趟 O(R * C) 预计算所有列宽，彻底消除主线程 body 内 O(R^2 * C) 重复扫描。
    public nonisolated static func computeColumnWidths(headers: [String], rows: [[String]], isFullScreen: Bool) -> [CGFloat] {
        let colCount = headers.count
        guard colCount > 0 else { return [] }
        var maxLens = headers.map(\.count)
        for row in rows {
            let limit = min(colCount, row.count)
            for idx in 0..<limit {
                let c = row[idx].count
                if c > maxLens[idx] { maxLens[idx] = c }
            }
        }
        #if os(macOS)
        let charFactor: CGFloat = isFullScreen ? 12.0 : 11.5
        let minWidth: CGFloat = isFullScreen ? 108 : 96
        let maxWidth: CGFloat = isFullScreen ? 320 : 260
        #else
        let charFactor: CGFloat = isFullScreen ? 10.5 : 9.5
        let minWidth: CGFloat = isFullScreen ? 96 : 82
        let maxWidth: CGFloat = isFullScreen ? 280 : 210
        #endif
        return maxLens.map { len in
            min(max(CGFloat(len) * charFactor + 24, minWidth), maxWidth)
        }
    }

    /// 后台预编译列宽与单元格富文本（不写入全局 600 条聊天缓存）。
    public nonisolated static func precompute(headers: [String], rows: [[String]], isFullScreen: Bool = false) -> LunaPrecomputedTableLayout {
        let widths = computeColumnWidths(headers: headers, rows: rows, isFullScreen: isFullScreen)
        let compiledHeaders = headers.map { raw -> AttributedString in
            let cleaned = raw.contains("file://") ? LunaMarkdownView.simplifyLocalFileLinks(raw) : raw
            return InlineMarkdownCache.buildAttributedString(for: cleaned, highlightStatusKeywords: false)
        }
        let compiledRows = rows.map { row -> [AttributedString] in
            row.map { raw -> AttributedString in
                let cleaned = raw.contains("file://") ? LunaMarkdownView.simplifyLocalFileLinks(raw) : raw
                return InlineMarkdownCache.buildAttributedString(for: cleaned, highlightStatusKeywords: false)
            }
        }
        return LunaPrecomputedTableLayout(columnWidths: widths, headerCells: compiledHeaders, rowCells: compiledRows)
    }
}

struct LunaMarkdownTableView: View, Equatable {
    nonisolated static let defaultCollapsedRowLimit = 15

    static func == (lhs: LunaMarkdownTableView, rhs: LunaMarkdownTableView) -> Bool {
        lhs.headers == rhs.headers
            && lhs.alignments == rhs.alignments
            && lhs.rows == rhs.rows
            && lhs.isUser == rhs.isUser
            && lhs.isFullScreen == rhs.isFullScreen
            && lhs.isStreaming == rhs.isStreaming
            && lhs.precomputedLayout == rhs.precomputedLayout
    }

    let headers: [String]
    let alignments: [LunaTableAlignment]
    let rows: [[String]]
    let isUser: Bool
    var isFullScreen: Bool = false
    var isStreaming: Bool = false
    var precomputedLayout: LunaPrecomputedTableLayout? = nil

    @State private var isExpandedAllRows = false

    private var resolvedColumnWidths: [CGFloat] {
        if isStreaming && !isFullScreen {
            // P1-1：流式期间锁定固定等宽列宽，彻底根治表格每吐一字左右横向拉扯与频繁重换行
            return Array(repeating: CGFloat(116), count: headers.count)
        }
        if let pre = precomputedLayout, pre.columnWidths.count == headers.count {
            return pre.columnWidths
        }
        return LunaPrecomputedTableLayout.computeColumnWidths(headers: headers, rows: rows, isFullScreen: isFullScreen)
    }

    private var shouldCollapseRows: Bool {
        !isFullScreen && !isExpandedAllRows && rows.count > Self.defaultCollapsedRowLimit
    }

    private var visibleRowCount: Int {
        shouldCollapseRows ? Self.defaultCollapsedRowLimit : rows.count
    }

    var body: some View {
        let widths = resolvedColumnWidths
        let displayCount = visibleRowCount
        let hiddenCount = max(0, rows.count - displayCount)

        VStack(alignment: .leading, spacing: 0) {
            if !isFullScreen && !isUser {
                HStack(spacing: 6) {
                    Image(systemName: "tablecells").font(LunaTypography.metaSemibold).foregroundStyle(LunaColors.accent)
                    Text("数据表格 · \(rows.count)行×\(headers.count)列").font(LunaTypography.metaMedium).foregroundStyle(LunaColors.secondaryText)
                    Spacer()
                    LunaFullScreenPillButton(accessibilityLabel: "全屏查看表格") {
                        LunaVisualFullScreenPresenter.shared.present(
                            .table(id: "table-\(headers.joined(separator: "|").hashValue)-\(rows.count)", headers: headers, alignments: alignments, rows: rows)
                        )
                    }
                }
                .padding(.horizontal, 12).padding(.vertical, 7).background(LunaColors.surfacePrimary)
                Divider().overlay(LunaColors.separator.opacity(0.55))
            }

            ScrollView(.horizontal, showsIndicators: true) {
                VStack(alignment: .leading, spacing: 0) {
                    tableRow(
                        cells: headers,
                        precomputedCells: precomputedLayout?.headerCells,
                        widths: widths,
                        isHeader: true
                    )
                    .background(isUser ? Color.white.opacity(0.16) : LunaColors.accent.opacity(0.10))
                    Divider().overlay(isUser ? Color.white.opacity(0.22) : LunaColors.separator)
                    ForEach(0..<displayCount, id: \.self) { rIdx in
                        let preRow = (precomputedLayout != nil && rIdx < precomputedLayout!.rowCells.count)
                            ? precomputedLayout!.rowCells[rIdx]
                            : nil
                        tableRow(
                            cells: rows[rIdx],
                            precomputedCells: preRow,
                            widths: widths,
                            isHeader: false
                        )
                        .background(rIdx % 2 == 1 ? (isUser ? Color.white.opacity(0.06) : LunaColors.background.opacity(0.45)) : .clear)
                        if rIdx < displayCount - 1 {
                            Divider().overlay(isUser ? Color.white.opacity(0.12) : LunaColors.separator.opacity(0.45))
                        }
                    }
                }
            }

            if !isFullScreen && rows.count > Self.defaultCollapsedRowLimit {
                Divider().overlay(LunaColors.separator.opacity(0.5))
                HStack(spacing: 8) {
                    Button {
                        LunaHaptics.selection()
                        withAnimation(.easeInOut(duration: 0.18)) {
                            isExpandedAllRows.toggle()
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: isExpandedAllRows ? "chevron.up" : "chevron.down")
                                .font(LunaTypography.microSemibold)
                            Text(isExpandedAllRows ? "收起表格" : "展开其余 \(hiddenCount) 行")
                                .font(LunaTypography.metaSemibold)
                        }
                        .foregroundStyle(LunaColors.accent)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(LunaColors.accentSoft, in: Capsule())
                    }
                    .buttonStyle(.plain)

                    Spacer()

                    if !isUser {
                        Button {
                            LunaHaptics.light()
                            LunaVisualFullScreenPresenter.shared.present(
                                .table(id: "table-\(headers.joined(separator: "|").hashValue)-\(rows.count)", headers: headers, alignments: alignments, rows: rows)
                            )
                        } label: {
                            Text("全屏看完整表格")
                                .font(LunaTypography.metaMedium)
                                .foregroundStyle(LunaColors.secondaryText)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(LunaColors.surfacePrimary)
            }
        }
        .background(isUser ? Color.black.opacity(0.15) : LunaColors.surfacePrimary, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(isUser ? Color.white.opacity(0.2) : LunaColors.separator.opacity(0.75), lineWidth: 0.75))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func tableRow(cells: [String], precomputedCells: [AttributedString]?, widths: [CGFloat], isHeader: Bool) -> some View {
        HStack(spacing: 0) {
            ForEach(headers.indices, id: \.self) { idx in
                let preAttr = (precomputedCells != nil && idx < precomputedCells!.count) ? precomputedCells![idx] : nil
                let width = idx < widths.count ? widths[idx] : (isFullScreen ? 120 : 100)
                let align = idx < alignments.count ? alignments[idx] : .leading
                cellText(idx < cells.count ? cells[idx] : "", precomputed: preAttr, isHeader: isHeader)
                    .multilineTextAlignment(align.textAlignment)
                    .frame(width: width, alignment: align.frameAlignment)
                    #if os(macOS)
                    .padding(.horizontal, 12)
                    .padding(.vertical, isHeader ? 9 : 9)
                    #else
                    .padding(.horizontal, isFullScreen ? 12 : 10)
                    .padding(.vertical, isFullScreen ? (isHeader ? 10 : 9) : (isHeader ? 8 : 7))
                    #endif
            }
        }
    }

    @ViewBuilder
    private func cellText(_ raw: String, precomputed: AttributedString?, isHeader: Bool) -> some View {
        Group {
            if let precomputed {
                Text(precomputed)
            } else {
                let cleaned = raw.contains("file://") ? LunaMarkdownView.simplifyLocalFileLinks(raw) : raw
                if let attr = InlineMarkdownCache.shared.attributedString(for: cleaned) { Text(attr) }
                else { Text(InlineMarkdownCache.stripResidualMarkers(cleaned)) }
            }
        }
        .font(isHeader ? LunaTypography.tableHeader : LunaTypography.tableCell)
        .foregroundStyle(isUser ? Color.white : LunaColors.primaryText)
        .fixedSize(horizontal: false, vertical: true)
    }
}

struct LunaSkeletonMediaCard: View {
    let title: String, icon: String
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: icon).font(.subheadline.weight(.semibold)).foregroundStyle(LunaColors.accent)
                Text(title).font(.caption.weight(.semibold)).foregroundStyle(LunaColors.primaryText)
                Spacer()
                ProgressView().controlSize(.mini)
            }
            HStack(alignment: .bottom, spacing: 10) {
                ForEach([0.45, 0.85, 0.62, 0.95, 0.55], id: \.self) { ratio in
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(LunaColors.separator.opacity(0.28))
                        .frame(height: 76 * ratio).frame(maxWidth: .infinity)
                }
            }
            .frame(height: 80, alignment: .bottom)
        }
        .padding(12)
        .background(LunaColors.background.opacity(0.75), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(LunaColors.separator.opacity(0.6), lineWidth: 0.75))
    }
}
