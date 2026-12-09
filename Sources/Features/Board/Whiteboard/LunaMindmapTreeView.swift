import SwiftUI

// MARK: - iPhone 竖屏单手「缩进连线树状导图」& Mac/iPad 画布降级原生树视图

struct LunaMindmapTreeView: View {
    let tree: LunaMindmapTree
    let collapsedBranchIds: Set<String>
    let onToggleBranch: (String) -> Void
    var expandedFeatureIds: Set<String> = []
    var onToggleFeatureBranches: ((String) -> Void)? = nil
    @Binding var groupingMode: LunaMindmapGroupingMode
    @Binding var onlyBlocked: Bool
    var fallbackReasonBanner: String? = nil
    var onRetryCanvas: (() -> Void)? = nil
    let onSelectTask: (LunaMindmapTaskNode) -> Void
    let onPrimaryAction: (LunaMindmapTaskNode) -> Void
    var onRefresh: (() async -> Void)? = nil
    var topContentInset: CGFloat = 12

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                if let fallbackReasonBanner {
                    fallbackNoticeBanner(text: fallbackReasonBanner)
                }

                // 1 句大白话总览（无装饰大卡片）
                overviewHeaderLine

                if tree.branches.isEmpty {
                    emptyTreeStateCard
                } else {
                    ForEach(tree.branches) { branch in
                        branchSection(branch)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, topContentInset)
            .padding(.bottom, 28)
        }
        .refreshable {
            if let onRefresh {
                await onRefresh()
            }
        }
    }

    // MARK: - 1 句大白话总览行

    private var overviewHeaderLine: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(tree.blockedCount > 0 ? LunaColors.warning : (tree.inProgressCount > 0 ? LunaColors.accent : LunaColors.success))
                .frame(width: 8, height: 8)

            Text(tree.rootSummary)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(LunaColors.primaryText)
                .lineLimit(1)

            Spacer(minLength: 6)

            if onlyBlocked {
                Button {
                    LunaHaptics.selection()
                    withAnimation(LunaMotion.snappy) {
                        onlyBlocked = false
                    }
                } label: {
                    Text("显示全部")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(LunaColors.accent)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(LunaColors.accent.opacity(0.12), in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 2)
    }

    // MARK: - 业务维度分支区块（按项目 / 按时间，可折叠缩进连线树）

    @ViewBuilder
    private func branchSection(_ branch: LunaMindmapBranch) -> some View {
        let isExpanded = !collapsedBranchIds.contains(branch.id)
        let accent = branchColor(for: branch.kind)

        VStack(alignment: .leading, spacing: 0) {
            // 分支标题行：项目/时间名 + 总进度 + 待拍板数
            Button {
                onToggleBranch(branch.id)
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(accent)
                        .frame(width: 14)

                    if let icon = branch.projectIcon, !icon.isEmpty {
                        Image(systemName: icon)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(branch.isAllCompleted ? LunaColors.success : accent)
                    } else if branch.isAllCompleted {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(LunaColors.success)
                    } else {
                        Circle()
                            .fill(accent)
                            .frame(width: 9, height: 9)
                    }

                    Text(branch.title)
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(LunaColors.primaryText)
                        .lineLimit(1)

                    if let build = branch.latestReleaseBuild, !build.isEmpty {
                        Text("Build \(build)")
                            .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                            .foregroundStyle(LunaColors.secondaryText)
                            .padding(.horizontal, 6.5)
                            .padding(.vertical, 2)
                            .background(LunaColors.secondaryBackground, in: Capsule())
                            .lineLimit(1)
                    }

                    Text(branch.progressText)
                        .font(.system(size: 11.5, weight: .bold).monospacedDigit())
                        .foregroundStyle(accent)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(accent.opacity(0.14), in: Capsule())

                    if branch.pendingDecisionCount > 0 {
                        HStack(spacing: 3) {
                            Circle()
                                .fill(LunaColors.warning)
                                .frame(width: 6, height: 6)
                            Text("\(branch.pendingDecisionCount) 待拍板")
                                .font(.system(size: 11, weight: .semibold).monospacedDigit())
                        }
                        .foregroundStyle(LunaColors.warning)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(LunaColors.warning.opacity(0.14), in: Capsule())
                    }

                    Spacer(minLength: 4)

                    Text(isExpanded ? "收起" : "展开")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(LunaColors.tertiaryText)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(
                    isExpanded
                        ? Color.clear
                        : LunaColors.cardBackground,
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(isExpanded ? Color.clear : LunaColors.separator.opacity(0.65), lineWidth: 0.6)
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            // 项目顶部固定 main 主线基座条（后端返回 mainline 时渲染；旧后端无此字段时静默跳过）
            if let mainline = branch.mainline {
                projectMainlineStrip(mainline)
                    .padding(.top, 6)
            }

            // 展开后的缩进折线任务树（与上方主线基座条清晰区分）
            if isExpanded && !branch.tasks.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(branch.tasks.enumerated()), id: \.element.id) { idx, task in
                        let isLast = idx == branch.tasks.count - 1
                        HStack(alignment: .top, spacing: 0) {
                            TreeBranchConnector(
                                color: accent.opacity(0.45),
                                isLast: isLast
                            )
                            .frame(width: 24)

                            taskTreeCard(task: task, branchAccent: accent)
                        }
                    }
                }
                .padding(.leading, 8)
                .padding(.top, branch.mainline != nil ? 8 : 4)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }

    // MARK: - 项目顶部 main 主线基座条（最新稳定 Build + 最近合入摘要 + 更新时间 + 未发版合入数 + 状态胶囊）

    private func projectMainlineStrip(_ mainline: LunaProjectMainline) -> some View {
        let tone = hexColor(mainline.statusToneHex) ?? LunaColors.success
        let summaryText: String? = {
            guard let raw = mainline.plainLatestSummary, !raw.isEmpty else { return nil }
            return LunaTaskMindmapBuilder.sanitizePlainLanguage(raw, fallback: raw, maxLength: 48)
        }()
        let updatedText = mainline.relativeUpdatedText()
        let unreleasedText = mainline.unreleasedSummaryText

        return VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .center, spacing: 6) {
                HStack(spacing: 4) {
                    Image(systemName: mainline.hasConflict ? "exclamationmark.triangle.fill" : "checkmark.shield.fill")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(tone)
                    Text("主线 \(mainline.branchName)")
                        .font(.system(size: 11.5, weight: .bold))
                        .foregroundStyle(LunaColors.primaryText)
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 2.5)
                .background(LunaColors.cardBackground, in: Capsule())

                if let build = mainline.latestReleaseBuild, !build.isEmpty {
                    Text("Build \(build)")
                        .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                        .foregroundStyle(LunaColors.secondaryText)
                        .lineLimit(1)
                }

                if let unreleasedText, !unreleasedText.isEmpty {
                    Text(unreleasedText)
                        .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                        .foregroundStyle(LunaColors.warning)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(LunaColors.warning.opacity(0.14), in: Capsule())
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                HStack(spacing: 4) {
                    Circle()
                        .fill(tone)
                        .frame(width: 5.5, height: 5.5)
                    Text(mainline.plainStatusLabel)
                        .font(.system(size: 10.5, weight: .semibold))
                        .lineLimit(1)
                }
                .foregroundStyle(tone)
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(tone.opacity(0.13), in: Capsule())
            }

            if summaryText != nil || updatedText != nil {
                HStack(alignment: .center, spacing: 8) {
                    if let summaryText {
                        Text(summaryText)
                            .font(.system(size: 12))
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
        .padding(.horizontal, 11)
        .padding(.vertical, 8.5)
        .background(LunaColors.secondaryBackground.opacity(0.85), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(tone.opacity(0.24), lineWidth: 0.7)
        )
    }

    // MARK: - 任务节点卡片（干净原生实底 + 左侧 3pt 语义强调边 + 叶子折线卡因）

    private func taskTreeCard(task: LunaMindmapTaskNode, branchAccent: Color) -> some View {
        let statusAccent = statusColor(for: task.status)
        let isUrgent = task.status.isBlockedGroup
        let gitCapsuleColor = hexColor(task.gitStatusToneHex) ?? statusAccent
        let isBranchesExpanded = expandedFeatureIds.contains(task.id)

        return VStack(alignment: .leading, spacing: 8) {
            // 主体区域：点按弹出原生详情抽屉
            Button {
                LunaHaptics.selection()
                onSelectTask(task)
            } label: {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .center, spacing: 6) {
                        Text(task.title)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(LunaColors.primaryText)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)

                        if task.missingDescription {
                            Text("缺描述")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(LunaColors.tertiaryText)
                                .padding(.horizontal, 5.5)
                                .padding(.vertical, 1.5)
                                .background(LunaColors.tertiaryText.opacity(0.12), in: Capsule())
                        }

                        Spacer(minLength: 6)

                        if let gitLabel = task.gitStatusLabel, !gitLabel.isEmpty {
                            HStack(spacing: 4) {
                                if task.status == .done {
                                    Image(systemName: "checkmark.circle.fill")
                                        .font(.system(size: 10.5, weight: .bold))
                                } else {
                                    Circle()
                                        .fill(gitCapsuleColor)
                                        .frame(width: 6.5, height: 6.5)
                                }
                                Text(gitLabel)
                                    .font(.system(size: 11, weight: .semibold))
                                    .lineLimit(1)
                            }
                            .foregroundStyle(gitCapsuleColor)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(gitCapsuleColor.opacity(0.13), in: Capsule())
                        } else {
                            HStack(spacing: 4) {
                                if task.status == .done {
                                    Image(systemName: "checkmark.circle.fill")
                                        .font(.system(size: 11, weight: .bold))
                                } else {
                                    Circle()
                                        .fill(statusAccent)
                                        .frame(width: 6.5, height: 6.5)
                                }
                                Text(task.statusLabel)
                                    .font(.system(size: 11.5, weight: .semibold))
                            }
                            .foregroundStyle(statusAccent)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(statusAccent.opacity(0.13), in: Capsule())
                        }
                    }

                    // 负责专员 + 滞留时长（卡点/遗留问题直出）
                    HStack(spacing: 6) {
                        Text(task.botInitial)
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 18, height: 18)
                            .background(statusAccent, in: Circle())

                        Text(task.isMultiBotCollab ? "\(task.specialistCount) 位专员协作" : task.botName)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(LunaColors.secondaryText)

                        if let duration = task.durationText, !duration.isEmpty {
                            Text("· \(duration)")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(isUrgent ? LunaColors.danger : LunaColors.warning)
                        }

                        if task.hasBlackboard {
                            Spacer(minLength: 4)
                            HStack(spacing: 4) {
                                Image(systemName: "rectangle.and.text.magnifyingglass")
                                    .font(.system(size: 10.5, weight: .semibold))
                                Text(task.blackboardDocCount > 0 ? "协同黑板 · \(task.blackboardDocCount)份" : "协同黑板")
                                    .font(.system(size: 11, weight: .semibold))
                            }
                            .foregroundStyle(LunaColors.accent)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2.5)
                            .background(LunaColors.accent.opacity(0.12), in: Capsule())
                        } else if task.artifactCount > 0 {
                            Spacer(minLength: 4)
                            Label("\(task.artifactCount)", systemImage: "doc.text")
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(LunaColors.secondaryText)
                        }
                    }

                    // 叶子节点区：多专员列现况 / 单任务直接亮卡因
                    if task.isMultiBotCollab && task.leaves.count >= 2 {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(Array(task.leaves.prefix(3).enumerated()), id: \.element.id) { lIdx, leaf in
                                let isLastLeaf = lIdx == min(task.leaves.count, 3) - 1
                                HStack(alignment: .top, spacing: 6) {
                                    Text(isLastLeaf ? "╰─" : "├─")
                                        .font(.system(size: 12, weight: .medium, design: .monospaced))
                                        .foregroundStyle(LunaColors.tertiaryText)
                                    Text(leaf.text)
                                        .font(.system(size: 13))
                                        .foregroundStyle(LunaColors.secondaryText)
                                        .lineLimit(1)
                                    Spacer(minLength: 0)
                                }
                            }
                        }
                        .padding(.top, 2)
                    } else {
                        HStack(alignment: .top, spacing: 6) {
                            Text("╰─")
                                .font(.system(size: 12, weight: .medium, design: .monospaced))
                                .foregroundStyle(statusAccent.opacity(0.75))
                            Text(task.plainSummary)
                                .font(.system(size: 13.5, weight: isUrgent ? .medium : .regular))
                                .foregroundStyle(isUrgent ? LunaColors.primaryText : LunaColors.secondaryText)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                            Spacer(minLength: 0)
                        }
                        .padding(.top, 1)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            // Level 3：多 Git 分支下钻展开（点击展开/收起该功能关联的每条分支实时合入与发版状态）
            if task.isProjectFeatureNode && !task.gitBranches.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Button {
                        LunaHaptics.selection()
                        if let onToggleFeatureBranches {
                            onToggleFeatureBranches(task.id)
                        } else {
                            onSelectTask(task)
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "arrow.triangle.branch")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(gitCapsuleColor)
                            let mergedCount = task.gitBranches.filter(\.isMergedToMain).count
                            Text("\(task.gitBranches.count) 条分支 · \(mergedCount) 已合主干")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(LunaColors.secondaryText)
                            Spacer(minLength: 4)
                            Image(systemName: isBranchesExpanded ? "chevron.up" : "chevron.down")
                                .font(.system(size: 10.5, weight: .bold))
                                .foregroundStyle(LunaColors.tertiaryText)
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 6)
                        .background(LunaColors.secondaryBackground, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                    .buttonStyle(.plain)

                    if isBranchesExpanded {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(task.gitBranches.prefix(10)) { branch in
                                let bColor = hexColor(branch.mergeStateToneHex) ?? LunaColors.accent
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(spacing: 6) {
                                        Circle()
                                            .fill(bColor)
                                            .frame(width: 6.5, height: 6.5)
                                        Text(branch.resolvedDisplayTitle)
                                            .font(.system(size: 12.5, weight: .semibold))
                                            .foregroundStyle(LunaColors.primaryText)
                                            .lineLimit(1)
                                            .truncationMode(.tail)
                                        if branch.missingDescription {
                                            Text("缺描述")
                                                .font(.system(size: 9.5, weight: .medium))
                                                .foregroundStyle(LunaColors.tertiaryText)
                                                .padding(.horizontal, 5)
                                                .padding(.vertical, 1.5)
                                                .background(LunaColors.tertiaryText.opacity(0.12), in: Capsule())
                                        }
                                        Spacer(minLength: 4)
                                        Text(branch.plainStatusLabel)
                                            .font(.system(size: 10.5, weight: .semibold))
                                            .foregroundStyle(bColor)
                                            .padding(.horizontal, 6.5)
                                            .padding(.vertical, 2)
                                            .background(bColor.opacity(0.13), in: Capsule())
                                    }

                                    HStack(spacing: 6) {
                                        if !branch.repoLabel.isEmpty {
                                            Text(branch.repoLabel)
                                                .font(.system(size: 11, weight: .medium))
                                                .foregroundStyle(LunaColors.tertiaryText)
                                        }
                                        if let wt = branch.worktreePlainLabel {
                                            Text("· \(wt)")
                                                .font(.system(size: 11, weight: .medium))
                                                .foregroundStyle(LunaColors.accent)
                                        }
                                        if let bot = branch.ownerBotName, !bot.isEmpty {
                                            Text("· \(bot)")
                                                .font(.system(size: 11))
                                                .foregroundStyle(LunaColors.tertiaryText)
                                        }
                                    }

                                    if !branch.lastCommitSummary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                        Text(LunaTaskMindmapBuilder.sanitizePlainLanguage(branch.lastCommitSummary, fallback: branch.lastCommitSummary, maxLength: 60))
                                            .font(.system(size: 11.5))
                                            .foregroundStyle(LunaColors.secondaryText)
                                            .lineLimit(1)
                                    }
                                }
                                .padding(.horizontal, 9)
                                .padding(.vertical, 7)
                                .background(LunaColors.secondaryBackground.opacity(0.75), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            }
                        }
                        .transition(.opacity.combined(with: .move(edge: .top)))
                    }
                }
            }

            // 唯一语境主按钮（卡点/遗留问题直出，一点直达会话或续跑）
            if isUrgent || task.status == .issue {
                HStack {
                    Spacer()
                    Button {
                        LunaHaptics.selection()
                        onPrimaryAction(task)
                    } label: {
                        HStack(spacing: 4) {
                            Text(task.actionLabel)
                                .font(.system(size: 13, weight: .semibold))
                            Image(systemName: "chevron.right")
                                .font(.system(size: 10.5, weight: .bold))
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(statusAccent, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 11)
        .background(LunaColors.cardBackground, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay(alignment: .leading) {
            UnevenRoundedRectangle(
                topLeadingRadius: 13,
                bottomLeadingRadius: 13,
                bottomTrailingRadius: 0,
                topTrailingRadius: 0
            )
            .fill(isUrgent ? statusAccent : branchAccent.opacity(0.6))
            .frame(width: isUrgent ? 3.5 : 2.5)
        }
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder(
                    isUrgent ? statusAccent.opacity(0.35) : LunaColors.separator.opacity(0.65),
                    lineWidth: isUrgent ? 0.9 : 0.6
                )
        )
    }

    // MARK: - 降级提示条 & 温和空状态

    private func fallbackNoticeBanner(text: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "info.circle.fill")
                .foregroundStyle(LunaColors.accent)
            Text(text)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(LunaColors.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            if let onRetryCanvas {
                Button("重试全景") {
                    onRetryCanvas()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .padding(11)
        .background(LunaColors.secondaryBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var emptyTreeStateCard: some View {
        VStack(spacing: 12) {
            Image(systemName: onlyBlocked ? "checkmark.seal.fill" : "point.3.connected.trianglepath.dotted")
                .font(.system(size: 32, weight: .light))
                .foregroundStyle(onlyBlocked ? LunaColors.success : LunaColors.tertiaryText)

            Text(onlyBlocked ? "目前没有等你拍板或受阻的任务" : "暂时还没派任务")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(LunaColors.primaryText)

            Text(onlyBlocked ? "所有任务都在顺利推进中，可以切回完整总览看进展。" : "在对话中交代任务后，这里会自动按项目或时间整理成导图。")
                .font(.system(size: 13.5))
                .foregroundStyle(LunaColors.secondaryText)
                .multilineTextAlignment(.center)

            if onlyBlocked {
                Button("查看全部任务") {
                    withAnimation(LunaMotion.snappy) {
                        onlyBlocked = false
                    }
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 48)
        .padding(.horizontal, 24)
    }

    // MARK: - 语义色映射

    private func branchColor(for kind: LunaMindmapBranchKind) -> Color {
        switch kind {
        case .blocked: return LunaColors.warning
        case .project: return LunaColors.accent
        case .timeBucket: return Color.indigo
        case .completed: return LunaColors.success
        }
    }

    private func statusColor(for status: LunaMindmapNodeStatus) -> Color {
        switch status {
        case .interrupted: return LunaColors.danger
        case .decision: return LunaColors.warning
        case .working: return LunaColors.accent
        case .issue: return LunaColors.warning
        case .todo: return LunaColors.secondaryText
        case .done: return LunaColors.success
        }
    }

    private func hexColor(_ hex: String?) -> Color? {
        guard let hex else { return nil }
        let cleaned = hex.trimmingCharacters(in: CharacterSet(charactersIn: "# "))
        guard cleaned.count == 6, let val = UInt32(cleaned, radix: 16) else { return nil }
        return Color(
            red: Double((val >> 16) & 0xFF) / 255.0,
            green: Double((val >> 8) & 0xFF) / 255.0,
            blue: Double(val & 0xFF) / 255.0
        )
    }
}

// MARK: - 圆角折线树连接符

private struct TreeBranchConnector: View {
    let color: Color
    let isLast: Bool

    var body: some View {
        GeometryReader { geo in
            Path { path in
                let midX: CGFloat = 8
                let anchorY: CGFloat = 22
                path.move(to: CGPoint(x: midX, y: 0))
                if isLast {
                    path.addLine(to: CGPoint(x: midX, y: anchorY - 6))
                    path.addQuadCurve(
                        to: CGPoint(x: midX + 6, y: anchorY),
                        control: CGPoint(x: midX, y: anchorY)
                    )
                    path.addLine(to: CGPoint(x: geo.size.width, y: anchorY))
                } else {
                    path.addLine(to: CGPoint(x: midX, y: geo.size.height + 10))
                    path.move(to: CGPoint(x: midX, y: anchorY - 6))
                    path.addQuadCurve(
                        to: CGPoint(x: midX + 6, y: anchorY),
                        control: CGPoint(x: midX, y: anchorY)
                    )
                    path.addLine(to: CGPoint(x: geo.size.width, y: anchorY))
                }
            }
            .stroke(color, style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
        }
    }
}

// MARK: - Mac / iPad 宽屏右侧原生详情抽屉（单击节点展开，不丢全局视野）

struct LunaMindmapSideDetailDrawer: View {
    let task: LunaMindmapTaskNode
    let artifacts: [LunaCollabArtifactItem]
    var isLoadingBlackboard: Bool = false
    var openingArtifactId: String? = nil
    var artifactErrorMessage: String? = nil
    var onPreviewArtifact: ((LunaCollabArtifactItem) -> Void)? = nil
    var onRetryPreviewArtifact: (() -> Void)? = nil
    let onClose: () -> Void
    var onJumpToConversation: (() -> Void)? = nil
    var onOpenFullDetail: (() -> Void)? = nil
    let onResumeGroup: (() -> Void)?

    private var statusAccent: Color {
        switch task.status {
        case .interrupted: return LunaColors.danger
        case .decision: return LunaColors.warning
        case .working: return LunaColors.accent
        case .issue: return LunaColors.warning
        case .todo: return LunaColors.secondaryText
        case .done: return LunaColors.success
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // 顶部栏
            HStack {
                Text("节点详情")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(LunaColors.secondaryText)
                Spacer()
                Button {
                    onClose()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(LunaColors.secondaryText)
                        .frame(width: 26, height: 26)
                        .background(LunaColors.secondaryBackground, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("关闭节点详情")
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    // 标题 + 负责专员 + 状态胶囊
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            Text(task.botInitial)
                                .font(.system(size: 11.5, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 24, height: 24)
                                .background(statusAccent, in: Circle())
                            Text(task.isMultiBotCollab ? "\(task.specialistCount) 位专员协作" : task.botName)
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundStyle(LunaColors.primaryText)
                            Spacer()
                            Text(task.gitStatusLabel ?? task.statusLabel)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(statusAccent)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 3)
                                .background(statusAccent.opacity(0.14), in: Capsule())
                        }

                        Text(task.title)
                            .font(.system(size: 17, weight: .bold))
                            .foregroundStyle(LunaColors.primaryText)
                            .fixedSize(horizontal: false, vertical: true)

                        if let duration = task.durationText, !duration.isEmpty {
                            Label(duration, systemImage: "clock.fill")
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(task.status.isBlockedGroup ? LunaColors.danger : LunaColors.warning)
                        }
                    }

                    // 卡在哪 / 当前进展
                    VStack(alignment: .leading, spacing: 6) {
                        Text(task.status.isBlockedGroup ? "卡在哪" : (task.status == .issue ? "待关注问题" : "当前进展"))
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(LunaColors.secondaryText)
                        Text(task.plainSummary)
                            .font(.system(size: 14))
                            .foregroundStyle(LunaColors.primaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(LunaColors.secondaryBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                    // Level 3：关联分支与交付状态（展示每条 Git 分支名、合入状态、工作副本与最近提交摘要）
                    if !task.gitBranches.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 6) {
                                Image(systemName: "arrow.triangle.branch")
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .foregroundStyle(LunaColors.accent)
                                Text("分支与交付状态")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(LunaColors.primaryText)
                                Spacer()
                                let merged = task.gitBranches.filter(\.isMergedToMain).count
                                Text("\(merged)/\(task.gitBranches.count) 已合主干")
                                    .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                                    .foregroundStyle(LunaColors.secondaryText)
                            }

                            VStack(alignment: .leading, spacing: 8) {
                                ForEach(task.gitBranches) { branch in
                                    let bColor = branchToneColor(branch.mergeStateToneHex)
                                    VStack(alignment: .leading, spacing: 4) {
                                        HStack(spacing: 6) {
                                            Circle()
                                                .fill(bColor)
                                                .frame(width: 7, height: 7)
                                            Text(branch.resolvedDisplayTitle)
                                                .font(.system(size: 12.5, weight: .semibold))
                                                .foregroundStyle(LunaColors.primaryText)
                                                .lineLimit(1)
                                                .truncationMode(.tail)
                                            if branch.missingDescription {
                                                Text("缺描述")
                                                    .font(.system(size: 9.5, weight: .medium))
                                                    .foregroundStyle(LunaColors.tertiaryText)
                                                    .padding(.horizontal, 5)
                                                    .padding(.vertical, 1.5)
                                                    .background(LunaColors.tertiaryText.opacity(0.12), in: Capsule())
                                            }
                                            Spacer(minLength: 4)
                                            Text(branch.plainStatusLabel)
                                                .font(.system(size: 10.5, weight: .semibold))
                                                .foregroundStyle(bColor)
                                                .padding(.horizontal, 7)
                                                .padding(.vertical, 2)
                                                .background(bColor.opacity(0.14), in: Capsule())
                                        }

                                        HStack(spacing: 6) {
                                            if !branch.repoLabel.isEmpty {
                                                Text(branch.repoLabel)
                                                    .font(.system(size: 11, weight: .medium))
                                                    .foregroundStyle(LunaColors.tertiaryText)
                                            }
                                            if let wt = branch.worktreePlainLabel {
                                                Text("· \(wt)")
                                                    .font(.system(size: 11, weight: .medium))
                                                    .foregroundStyle(LunaColors.accent)
                                            }
                                            if let owner = branch.ownerBotName, !owner.isEmpty {
                                                Text("· \(owner)")
                                                    .font(.system(size: 11))
                                                    .foregroundStyle(LunaColors.tertiaryText)
                                            }
                                        }

                                        if !branch.lastCommitSummary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                            Text(LunaTaskMindmapBuilder.sanitizePlainLanguage(branch.lastCommitSummary, fallback: branch.lastCommitSummary, maxLength: 72))
                                                .font(.system(size: 12))
                                                .foregroundStyle(LunaColors.secondaryText)
                                                .fixedSize(horizontal: false, vertical: true)
                                        }
                                    }
                                    .padding(9)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(LunaColors.cardBackground, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                                }
                            }
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(LunaColors.secondaryBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }

                    // 团队协同黑板（有黑板数据时展示，无数据时静默隐藏）
                    if task.hasBlackboard || !artifacts.isEmpty || isLoadingBlackboard {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 6) {
                                Image(systemName: "rectangle.and.text.magnifyingglass")
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .foregroundStyle(LunaColors.accent)
                                Text("团队协同黑板")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(LunaColors.primaryText)
                                Spacer()
                                if isLoadingBlackboard {
                                    ProgressView()
                                        .controlSize(.small)
                                } else if !artifacts.isEmpty {
                                    Text("\(artifacts.count) 份报告")
                                        .font(.system(size: 11.5, weight: .medium))
                                        .foregroundStyle(LunaColors.secondaryText)
                                }
                            }

                            if let bbSummary = task.blackboardSummary,
                               !bbSummary.isEmpty,
                               bbSummary != task.plainSummary {
                                Text(bbSummary)
                                    .font(.system(size: 13))
                                    .foregroundStyle(LunaColors.secondaryText)
                                    .fixedSize(horizontal: false, vertical: true)
                            }

                            // 专员分工状态
                            if !task.blackboardMembers.isEmpty {
                                VStack(alignment: .leading, spacing: 6) {
                                    Text("专员分工")
                                        .font(.system(size: 11.5, weight: .semibold))
                                        .foregroundStyle(LunaColors.tertiaryText)
                                    ForEach(task.blackboardMembers.prefix(8)) { member in
                                        HStack(alignment: .top, spacing: 8) {
                                            Text(member.botInitial)
                                                .font(.system(size: 10, weight: .bold))
                                                .foregroundStyle(.white)
                                                .frame(width: 20, height: 20)
                                                .background(memberStatusColor(member.status), in: Circle())
                                                .padding(.top, 1)
                                            VStack(alignment: .leading, spacing: 2) {
                                                HStack(spacing: 6) {
                                                    Text(member.botName)
                                                        .font(.system(size: 12.5, weight: .semibold))
                                                        .foregroundStyle(LunaColors.primaryText)
                                                    Text(member.statusLabel)
                                                        .font(.system(size: 10.5, weight: .semibold))
                                                        .foregroundStyle(memberStatusColor(member.status))
                                                        .padding(.horizontal, 6)
                                                        .padding(.vertical, 1.5)
                                                        .background(memberStatusColor(member.status).opacity(0.13), in: Capsule())
                                                }
                                                Text(member.summary)
                                                    .font(.system(size: 12))
                                                    .foregroundStyle(LunaColors.secondaryText)
                                                    .lineLimit(2)
                                                    .fixedSize(horizontal: false, vertical: true)
                                            }
                                            Spacer(minLength: 0)
                                        }
                                    }
                                }
                            }

                            if let err = artifactErrorMessage, !err.isEmpty {
                                HStack(spacing: 8) {
                                    Image(systemName: "exclamationmark.triangle.fill")
                                        .font(.system(size: 12))
                                        .foregroundStyle(LunaColors.warning)
                                    Text(err)
                                        .font(.system(size: 12))
                                        .foregroundStyle(LunaColors.primaryText)
                                        .fixedSize(horizontal: false, vertical: true)
                                    Spacer(minLength: 4)
                                    if let onRetryPreviewArtifact {
                                        Button("重试") {
                                            onRetryPreviewArtifact()
                                        }
                                        .buttonStyle(.bordered)
                                        .controlSize(.mini)
                                    }
                                }
                                .padding(8)
                                .background(LunaColors.cardBackground, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            }

                            // 黑板报告文档列表（一键原生 Markdown 预览）
                            if !artifacts.isEmpty {
                                VStack(alignment: .leading, spacing: 6) {
                                    Text("黑板报告与交付物")
                                        .font(.system(size: 11.5, weight: .semibold))
                                        .foregroundStyle(LunaColors.tertiaryText)
                                    ForEach(artifacts.prefix(8)) { art in
                                        let isOpening = openingArtifactId == art.id
                                        Button {
                                            if let onPreviewArtifact {
                                                onPreviewArtifact(art)
                                            } else {
                                                onOpenFullDetail?()
                                            }
                                        } label: {
                                            HStack(spacing: 8) {
                                                Image(systemName: art.isImageLike ? "photo" : "doc.text.fill")
                                                    .font(.system(size: 13))
                                                    .foregroundStyle(LunaColors.accent)
                                                VStack(alignment: .leading, spacing: 2) {
                                                    Text(art.resolvedTitle)
                                                        .font(.system(size: 13, weight: .medium))
                                                        .foregroundStyle(LunaColors.primaryText)
                                                        .lineLimit(1)
                                                    HStack(spacing: 4) {
                                                        if let bot = art.botName, !bot.isEmpty {
                                                            Text(bot)
                                                            Text("·")
                                                        }
                                                        Text(art.sourceLabel)
                                                    }
                                                    .font(.system(size: 11))
                                                    .foregroundStyle(LunaColors.secondaryText)
                                                    .lineLimit(1)
                                                }
                                                Spacer()
                                                if isOpening {
                                                    ProgressView()
                                                        .controlSize(.small)
                                                } else {
                                                    Text("预览")
                                                        .font(.system(size: 11.5, weight: .semibold))
                                                        .foregroundStyle(LunaColors.accent)
                                                    Image(systemName: "chevron.right")
                                                        .font(.system(size: 10.5))
                                                        .foregroundStyle(LunaColors.tertiaryText)
                                                }
                                            }
                                            .padding(9)
                                            .background(LunaColors.cardBackground, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                                        }
                                        .buttonStyle(.plain)
                                        .disabled(openingArtifactId != nil)
                                    }
                                }
                            }
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(LunaColors.secondaryBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    } else if task.isMultiBotCollab && task.leaves.count >= 2 {
                        // 无黑板数据时的旧版多专员分支现状（100% 向后兼容）
                        VStack(alignment: .leading, spacing: 8) {
                            Text("协作专员进展")
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(LunaColors.secondaryText)
                            ForEach(task.leaves) { leaf in
                                HStack(alignment: .top, spacing: 8) {
                                    Circle()
                                        .fill(leaf.status.isBlockedGroup ? LunaColors.danger : LunaColors.accent)
                                        .frame(width: 6, height: 6)
                                        .padding(.top, 5)
                                    Text(leaf.text)
                                        .font(.system(size: 13))
                                        .foregroundStyle(LunaColors.primaryText)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(LunaColors.secondaryBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                }
                .padding(16)
            }

            // 底部主操作区（严格 ≤ 2 主按钮 + 可选续跑；纯黑板节点无对应会话时自动收起）
            if onJumpToConversation != nil || onOpenFullDetail != nil || (task.isInterrupted && onResumeGroup != nil) {
                Divider()

                VStack(spacing: 8) {
                    if let onJumpToConversation {
                        Button {
                            onJumpToConversation()
                        } label: {
                            Label("进入对应会话", systemImage: "bubble.left.and.bubble.right.fill")
                                .font(.system(size: 14, weight: .semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 8)
                        }
                        .buttonStyle(.borderedProminent)
                    }

                    if let onOpenFullDetail {
                        Button {
                            onOpenFullDetail()
                        } label: {
                            Label("查看完整详情与成果", systemImage: "doc.text.magnifyingglass")
                                .font(.system(size: 13.5, weight: .medium))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 7)
                        }
                        .buttonStyle(.bordered)
                    }

                    if task.isInterrupted, let onResumeGroup {
                        Button {
                            onResumeGroup()
                        } label: {
                            Label("一键续跑中断任务", systemImage: "play.fill")
                                .font(.system(size: 13.5, weight: .semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 7)
                        }
                        .buttonStyle(.bordered)
                        .tint(LunaColors.warning)
                    }
                }
                .padding(14)
            }
        }
        .background(LunaColors.cardBackground)
    }

    private func memberStatusColor(_ status: LunaMindmapNodeStatus) -> Color {
        switch status {
        case .interrupted: return LunaColors.danger
        case .decision: return LunaColors.warning
        case .working: return LunaColors.accent
        case .issue: return LunaColors.warning
        case .todo: return LunaColors.secondaryText
        case .done: return LunaColors.success
        }
    }

    private func branchToneColor(_ hex: String) -> Color {
        let cleaned = hex.trimmingCharacters(in: CharacterSet(charactersIn: "# "))
        guard cleaned.count == 6, let val = UInt32(cleaned, radix: 16) else { return LunaColors.accent }
        return Color(
            red: Double((val >> 16) & 0xFF) / 255.0,
            green: Double((val >> 8) & 0xFF) / 255.0,
            blue: Double(val & 0xFF) / 255.0
        )
    }
}
