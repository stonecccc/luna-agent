import SwiftUI

// MARK: - 白板分支树显式 main 主线节点卡片（单仓 & 多仓各自 main 状态 + 近期主线提交）

struct LunaMindmapMainlineTreeCard: View {
    let branch: LunaMindmapBranch
    let isExpanded: Bool
    let onToggleExpand: () -> Void

    private var primaryMainline: LunaProjectMainline? {
        branch.mainline ?? branch.mainlineRepos.first?.mainline
    }

    private var mainlineRepos: [LunaProjectRepoSummary] {
        branch.mainlineRepos
    }

    private var accentColor: Color {
        hexColor(primaryMainline?.statusToneHex) ?? LunaColors.success
    }

    private var totalRecentCommitCount: Int {
        if mainlineRepos.count > 1 {
            return mainlineRepos.reduce(0) { $0 + ($1.mainline?.recentMergedSummaries.count ?? 0) }
        }
        return primaryMainline?.recentMergedSummaries.count ?? 0
    }

    var body: some View {
        let mainline = primaryMainline
        VStack(alignment: .leading, spacing: 8) {
            headerRow(mainline: mainline)

            if mainlineRepos.count > 1 {
                multiRepoMainlineSection
            } else if let mainline {
                singleRepoSummaryLine(mainline: mainline)
            }

            if totalRecentCommitCount > 0 {
                recentCommitsDisclosureSection
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(LunaColors.cardBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(alignment: .leading) {
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(accentColor)
                .frame(width: 3)
                .padding(.vertical, 7)
        }
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(accentColor.opacity(0.32), lineWidth: 0.8)
        )
    }

    // MARK: - 顶部标题行（主线名称 + Build + 仓库数 + 语义状态胶囊）

    @ViewBuilder
    private func headerRow(mainline: LunaProjectMainline?) -> some View {
        let presentation = LunaGitMetroPresentation.mainlinePresentation(for: mainline)

        HStack(alignment: .center, spacing: 6) {
            HStack(spacing: 4) {
                Image(systemName: presentation.hasConflict ? "exclamationmark.triangle.fill" : "checkmark.seal.fill")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(accentColor)
                Text(presentation.bilingualTitle)
                    .font(.system(size: 13.5, weight: .bold))
                    .foregroundStyle(LunaColors.primaryText)
                    .lineLimit(1)
            }

            if let buildBadge = presentation.buildBadge {
                Text(buildBadge)
                    .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                    .foregroundStyle(LunaColors.secondaryText)
                    .padding(.horizontal, 6.5)
                    .padding(.vertical, 2)
                    .background(LunaColors.secondaryBackground, in: Capsule())
                    .lineLimit(1)
            }

            if mainlineRepos.count > 1 {
                Text("\(mainlineRepos.count) 个仓库")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(LunaColors.secondaryText)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(LunaColors.secondaryBackground, in: Capsule())
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            HStack(spacing: 4) {
                Circle()
                    .fill(accentColor)
                    .frame(width: 6, height: 6)
                Text(presentation.bilingualStatusLabel)
                    .font(.system(size: 10.5, weight: .semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(accentColor)
            .padding(.horizontal, 7.5)
            .padding(.vertical, 2.5)
            .background(accentColor.opacity(0.13), in: Capsule())
        }
    }

    // MARK: - 单仓最新提交摘要行

    @ViewBuilder
    private func singleRepoSummaryLine(mainline: LunaProjectMainline) -> some View {
        let summaryText: String? = mainline.plainLatestSummary.map {
            LunaTaskMindmapBuilder.sanitizePlainLanguage($0, fallback: $0, maxLength: 48)
        }
        let updatedText = mainline.relativeUpdatedText()
        let unreleasedText = mainline.unreleasedSummaryText

        if summaryText != nil || updatedText != nil || unreleasedText != nil {
            HStack(alignment: .center, spacing: 6) {
                Text("╰─")
                    .font(.system(size: 12, weight: .medium, design: .monospaced))
                    .foregroundStyle(accentColor.opacity(0.75))

                if let summaryText, !summaryText.isEmpty {
                    Text(summaryText)
                        .font(.system(size: 13))
                        .foregroundStyle(LunaColors.secondaryText)
                        .lineLimit(2)
                } else {
                    Text("主线代码状态正常")
                        .font(.system(size: 13))
                        .foregroundStyle(LunaColors.secondaryText)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                if let updatedText {
                    Text(updatedText)
                        .font(.system(size: 11))
                        .foregroundStyle(LunaColors.tertiaryText)
                        .lineLimit(1)
                }
            }
        }
    }

    // MARK: - 多仓库各自 main 状态清单

    private var multiRepoMainlineSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(mainlineRepos) { repo in
                if let repoMainline = repo.mainline {
                    repoMainlineRow(repo: repo, mainline: repoMainline)
                }
            }
        }
    }

    private func repoMainlineRow(
        repo: LunaProjectRepoSummary,
        mainline: LunaProjectMainline
    ) -> some View {
        let tone = hexColor(mainline.statusToneHex) ?? LunaColors.success
        let repoTitle = repo.label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? repo.repoId : repo.label
        let summaryText = mainline.plainLatestSummary.map {
            LunaTaskMindmapBuilder.sanitizePlainLanguage($0, fallback: $0, maxLength: 42)
        }
        let updatedText = mainline.relativeUpdatedText()

        return VStack(alignment: .leading, spacing: 3) {
            repoMainlineHeader(repoTitle: repoTitle, mainline: mainline, tone: tone)
            if let summaryText, !summaryText.isEmpty {
                repoMainlineSubtitle(summaryText: summaryText, updatedText: updatedText)
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .background(
            LunaColors.secondaryBackground.opacity(0.75),
            in: RoundedRectangle(cornerRadius: 9, style: .continuous)
        )
    }

    private func repoMainlineHeader(
        repoTitle: String,
        mainline: LunaProjectMainline,
        tone: Color
    ) -> some View {
        HStack(alignment: .center, spacing: 6) {
            Circle()
                .fill(tone)
                .frame(width: 6.5, height: 6.5)
            Text(repoTitle)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(LunaColors.primaryText)
                .lineLimit(1)
            Text(mainline.branchName)
                .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                .foregroundStyle(LunaColors.secondaryText)
                .padding(.horizontal, 5)
                .padding(.vertical, 1)
                .background(LunaColors.cardBackground, in: Capsule())
            if let build = mainline.latestReleaseBuild, !build.isEmpty {
                Text("Build \(build)")
                    .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                    .foregroundStyle(LunaColors.secondaryText)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            Text(mainline.plainStatusLabel)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(tone)
                .lineLimit(1)
        }
    }

    private func repoMainlineSubtitle(summaryText: String, updatedText: String?) -> some View {
        HStack(spacing: 6) {
            Text(summaryText)
                .font(.system(size: 11.5))
                .foregroundStyle(LunaColors.secondaryText)
                .lineLimit(1)
            Spacer(minLength: 4)
            if let updatedText {
                Text(updatedText)
                    .font(.system(size: 10.5))
                    .foregroundStyle(LunaColors.tertiaryText)
                    .lineLimit(1)
            }
        }
        .padding(.leading, 12)
    }

    // MARK: - 近期主线提交折叠区（点按展开/收起）

    private var recentCommitsDisclosureSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                LunaHaptics.selection()
                onToggleExpand()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "clock.arrow.circlepath")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(accentColor)
                    Text("近期主线提交 · 共 \(totalRecentCommitCount) 条")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(LunaColors.primaryText)
                    Spacer(minLength: 4)
                    Text(isExpanded ? "收起" : "展开")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(LunaColors.secondaryText)
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(LunaColors.tertiaryText)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .background(
                    LunaColors.secondaryBackground.opacity(0.75),
                    in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isExpanded {
                expandedRecentCommitsList
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }

    @ViewBuilder
    private var expandedRecentCommitsList: some View {
        if mainlineRepos.count > 1 {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(mainlineRepos) { repo in
                    let commits = Array((repo.mainline?.recentMergedSummaries ?? []).prefix(4))
                    if !commits.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            let repoTitle = repo.label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                ? repo.repoId
                                : repo.label
                            Text("\(repoTitle) · \(repo.mainline?.branchName ?? repo.defaultBranch)")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(LunaColors.secondaryText)
                            ForEach(commits) { commit in
                                commitRow(commit)
                            }
                        }
                    }
                }
            }
            .padding(.leading, 4)
        } else if let commits = primaryMainline?.recentMergedSummaries, !commits.isEmpty {
            VStack(alignment: .leading, spacing: 5) {
                ForEach(Array(commits.prefix(5))) { commit in
                    commitRow(commit)
                }
            }
            .padding(.leading, 4)
        }
    }

    private func commitRow(_ commit: LunaMainlineMergedSummary) -> some View {
        let dotColor = commit.isInLatestRelease ? LunaColors.success : LunaColors.warning
        let badgeText = commit.isInLatestRelease ? "已发版" : "待发版"
        let cleanSummary = LunaTaskMindmapBuilder.sanitizePlainLanguage(
            commit.summary,
            fallback: commit.summary,
            maxLength: 52
        )
        let timeText = relativeCommitTime(ms: commit.updatedAtMs)

        return HStack(alignment: .top, spacing: 7) {
            Circle()
                .fill(dotColor)
                .frame(width: 6, height: 6)
                .padding(.top, 5)

            VStack(alignment: .leading, spacing: 2) {
                Text(cleanSummary.isEmpty ? "主线更新" : cleanSummary)
                    .font(.system(size: 12))
                    .foregroundStyle(LunaColors.primaryText)
                    .lineLimit(2)

                HStack(spacing: 6) {
                    Text(badgeText)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(dotColor)
                    if let timeText {
                        Text("· \(timeText)")
                            .font(.system(size: 10.5))
                            .foregroundStyle(LunaColors.tertiaryText)
                    }
                }
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5.5)
        .background(
            LunaColors.secondaryBackground.opacity(0.55),
            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
        )
    }

    private func relativeCommitTime(ms: Double?) -> String? {
        guard let ms, ms > 0 else { return nil }
        let deltaSec = max(0, Date().timeIntervalSince1970 - ms / 1000.0)
        let mins = Int(deltaSec / 60.0)
        if mins < 1 { return "刚刚" }
        if mins < 60 { return "\(mins) 分钟前" }
        let hours = mins / 60
        if hours < 24 { return "\(hours) 小时前" }
        let days = hours / 24
        return "\(days) 天前"
    }

    private func hexColor(_ hex: String?) -> Color? {
        LunaMindmapMainlineViewPalette.hexColor(hex)
    }
}

// MARK: - 折叠态项目顶部 main 主线基座条

struct LunaMindmapMainlineStrip: View {
    let mainline: LunaProjectMainline

    var body: some View {
        let tone = LunaMindmapMainlineViewPalette.hexColor(mainline.statusToneHex) ?? LunaColors.success
        let summaryText: String? = mainline.plainLatestSummary.map {
            LunaTaskMindmapBuilder.sanitizePlainLanguage($0, fallback: $0, maxLength: 48)
        }
        let updatedText = mainline.relativeUpdatedText()
        let unreleasedText = mainline.unreleasedSummaryText

        VStack(alignment: .leading, spacing: 5) {
            stripTopRow(tone: tone, unreleasedText: unreleasedText)
            if summaryText != nil || updatedText != nil {
                HStack(alignment: .center, spacing: 8) {
                    if let summaryText, !summaryText.isEmpty {
                        Text(summaryText).font(.system(size: 12)).foregroundStyle(LunaColors.secondaryText).lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    if let updatedText {
                        Text(updatedText).font(.system(size: 11)).foregroundStyle(LunaColors.tertiaryText).lineLimit(1)
                    }
                }
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 8.5)
        .background(
            LunaColors.secondaryBackground.opacity(0.85),
            in: RoundedRectangle(cornerRadius: 11, style: .continuous)
        )
        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(
            tone.opacity(0.24),
            lineWidth: 0.7
        ))
    }

    private func stripTopRow(tone: Color, unreleasedText: String?) -> some View {
        let presentation = LunaGitMetroPresentation.mainlinePresentation(for: mainline)
        return HStack(alignment: .center, spacing: 6) {
            HStack(spacing: 4) {
                Image(systemName: presentation.hasConflict ? "exclamationmark.triangle.fill" : "checkmark.seal.fill")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(tone)
                Text(presentation.bilingualTitle).font(.system(size: 11.5, weight: .bold))
                    .foregroundStyle(LunaColors.primaryText)
                    .lineLimit(1)
            }
            .padding(.horizontal, 7).padding(.vertical, 2.5).background(LunaColors.cardBackground, in: Capsule())

            if let buildBadge = presentation.buildBadge {
                Text(buildBadge).font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                    .foregroundStyle(LunaColors.secondaryText).lineLimit(1)
            }
            if let unreleasedText, !unreleasedText.isEmpty {
                Text(unreleasedText).font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                    .foregroundStyle(LunaColors.warning).padding(.horizontal, 6).padding(.vertical, 1.5)
                    .background(LunaColors.warning.opacity(0.14), in: Capsule()).lineLimit(1)
            }
            Spacer(minLength: 4)
            HStack(spacing: 4) {
                Circle().fill(tone).frame(width: 5.5, height: 5.5)
                Text(presentation.bilingualStatusLabel).font(.system(size: 10.5, weight: .semibold)).lineLimit(1)
            }
            .foregroundStyle(tone).padding(.horizontal, 7).padding(.vertical, 2).background(
                tone.opacity(0.13),
                in: Capsule()
            )
        }
    }
}

private enum LunaMindmapMainlineViewPalette {
    static func hexColor(_ hex: String?) -> Color? {
        guard var raw = hex?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }
        if raw.hasPrefix("#") { raw.removeFirst() }
        guard raw.count == 6, let value = UInt64(raw, radix: 16) else { return nil }
        let r = Double((value >> 16) & 0xFF) / 255.0
        let g = Double((value >> 8) & 0xFF) / 255.0
        let b = Double(value & 0xFF) / 255.0
        return Color(red: r, green: g, blue: b)
    }
}
