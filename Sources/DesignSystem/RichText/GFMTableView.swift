import SwiftUI

// MARK: - GFM 横向可滚原生表格组件与流式骨架占位

struct LunaMarkdownTableView: View {
    let headers: [String]
    let alignments: [LunaTableAlignment]
    let rows: [[String]]
    let isUser: Bool
    var isFullScreen: Bool = false

    private func columnWidth(for index: Int) -> CGFloat {
        let headerLen = index < headers.count ? headers[index].count : 0
        let maxLen = rows.reduce(headerLen) { max($0, index < $1.count ? $1[index].count : 0) }
        return min(max(CGFloat(maxLen) * (isFullScreen ? 10.5 : 9.5) + 24, isFullScreen ? 96 : 82), isFullScreen ? 280 : 210)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !isFullScreen && !isUser {
                HStack(spacing: 6) {
                    Image(systemName: "tablecells").font(.caption.weight(.semibold)).foregroundStyle(LunaColors.accent)
                    Text("数据表格 · \(rows.count)行×\(headers.count)列").font(.caption2.weight(.semibold)).foregroundStyle(LunaColors.secondaryText)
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
                    tableRow(cells: headers, isHeader: true)
                        .background(isUser ? Color.white.opacity(0.16) : LunaColors.accent.opacity(0.10))
                    Divider().overlay(isUser ? Color.white.opacity(0.22) : LunaColors.separator)
                    ForEach(rows.indices, id: \.self) { rIdx in
                        tableRow(cells: rows[rIdx], isHeader: false)
                            .background(rIdx % 2 == 1 ? (isUser ? Color.white.opacity(0.06) : LunaColors.background.opacity(0.45)) : .clear)
                        if rIdx < rows.count - 1 {
                            Divider().overlay(isUser ? Color.white.opacity(0.12) : LunaColors.separator.opacity(0.45))
                        }
                    }
                }
            }
        }
        .background(isUser ? Color.black.opacity(0.15) : LunaColors.surfacePrimary, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(isUser ? Color.white.opacity(0.2) : LunaColors.separator.opacity(0.75), lineWidth: 0.75))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func tableRow(cells: [String], isHeader: Bool) -> some View {
        HStack(spacing: 0) {
            ForEach(headers.indices, id: \.self) { idx in
                cellText(idx < cells.count ? cells[idx] : "", isHeader: isHeader)
                    .multilineTextAlignment(alignments[idx].textAlignment)
                    .frame(width: columnWidth(for: idx), alignment: alignments[idx].frameAlignment)
                    .padding(.horizontal, isFullScreen ? 12 : 10)
                    .padding(.vertical, isFullScreen ? (isHeader ? 10 : 9) : (isHeader ? 8 : 7))
            }
        }
    }

    @ViewBuilder
    private func cellText(_ raw: String, isHeader: Bool) -> some View {
        let cleaned = LunaMarkdownView.simplifyLocalFileLinks(raw)
        Group {
            if let attr = InlineMarkdownCache.shared.attributedString(for: cleaned) { Text(attr) }
            else { Text(InlineMarkdownCache.stripResidualMarkers(cleaned)) }
        }
        .font(isHeader ? .caption.weight(.bold) : .caption)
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
