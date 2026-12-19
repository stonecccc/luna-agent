import Foundation

// MARK: - LunaProjectMainline 老板可读状态与相对时间推导扩展

public extension LunaProjectMainline {
    /// 老板可读主线基座状态标签
    var plainStatusLabel: String {
        if hasConflict || status == "conflict" {
            return "主线有冲突待处理"
        }
        let trimmed = statusLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            return trimmed
        }
        if mergedUnreleasedFeatureCount > 0 {
            return "有 \(mergedUnreleasedFeatureCount) 项已合待发版"
        }
        if unreleasedCommitCount > 0 {
            return "有 \(unreleasedCommitCount) 笔新合入 · 待发版"
        }
        if let build = latestReleaseBuild?.trimmingCharacters(in: .whitespacesAndNewlines), !build.isEmpty {
            return "已发版 · Build \(build)"
        }
        return "主线稳定"
    }

    /// 主线状态语义色（红=冲突、琥珀=有未发版合入、绿=已发版/稳定）
    var statusToneHex: String {
        if hasConflict || status == "conflict" { return "#FF3B30" }
        if status == "ready_to_release" || mergedUnreleasedFeatureCount > 0 || unreleasedCommitCount > 0 {
            return "#D97706"
        }
        return "#34C759"
    }

    /// 最近合入中文摘要（优先 latestCommitSummary，回退 recentMergedSummaries 首项）
    var plainLatestSummary: String? {
        if let summary = latestCommitSummary?.trimmingCharacters(in: .whitespacesAndNewlines), !summary.isEmpty {
            return summary
        }
        if let first = recentMergedSummaries.first?.summary.trimmingCharacters(in: .whitespacesAndNewlines),
           !first.isEmpty
        {
            return first
        }
        return nil
    }

    /// 未发版合入简短标签
    var unreleasedSummaryText: String? {
        if mergedUnreleasedFeatureCount > 0 {
            return "\(mergedUnreleasedFeatureCount) 项待发版"
        }
        if unreleasedCommitCount > 0 {
            return "\(unreleasedCommitCount) 笔待发版"
        }
        return nil
    }

    /// 相对更新时间（大白话）
    func relativeUpdatedText(now: Date = Date()) -> String? {
        guard let ms = updatedAtMs, ms > 0 else { return nil }
        let deltaSec = max(0, now.timeIntervalSince1970 - ms / 1000.0)
        let mins = Int(deltaSec / 60.0)
        if mins < 1 { return "刚刚更新" }
        if mins < 60 { return "\(mins) 分钟前" }
        let hours = mins / 60
        if hours < 24 { return "\(hours) 小时前" }
        let days = hours / 24
        return "\(days) 天前"
    }
}
