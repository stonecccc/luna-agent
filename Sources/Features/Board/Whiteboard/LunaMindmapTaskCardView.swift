import SwiftUI

// MARK: - 普通任务树节点卡片（从 LunaMindmapTreeView 抽离，控制巨石文件长度与函数复杂度）

struct LunaMindmapTaskCardView: View {
    let task: LunaMindmapTaskNode
    let branchAccent: Color
    let statusAccent: Color
    let isBranchesExpanded: Bool
    let onToggleFeatureBranches: ((String) -> Void)?
    let onSelectTask: (LunaMindmapTaskNode) -> Void
    let onPrimaryAction: (LunaMindmapTaskNode) -> Void

    private var isUrgent: Bool { task.status.isBlockedGroup }
    private var gitCapsuleColor: Color { hexColor(task.gitStatusToneHex) ?? statusAccent }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                LunaHaptics.selection()
                onSelectTask(task)
            } label: {
                VStack(alignment: .leading, spacing: 6) {
                    headerRow
                    ownerMetaRow
                    summaryOrLeavesRow
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if task.isProjectFeatureNode, !task.gitBranches.isEmpty {
                featureBranchesSection
            }

            if isUrgent || task.status == .issue {
                primaryActionRow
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

    private var headerRow: some View {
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
            statusBadge
        }
    }

    private var statusBadge: some View {
        let label = (task.gitStatusLabel?.isEmpty == false) ? task.gitStatusLabel! : task.statusLabel
        let color = (task.gitStatusLabel?.isEmpty == false) ? gitCapsuleColor : statusAccent
        return HStack(spacing: 4) {
            if task.status == .done {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 10.5, weight: .bold))
            } else {
                Circle()
                    .fill(color)
                    .frame(width: 6.5, height: 6.5)
            }
            Text(label)
                .font(.system(size: 11, weight: .semibold))
                .lineLimit(1)
        }
        .foregroundStyle(color)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(color.opacity(0.13), in: Capsule())
    }

    private var ownerMetaRow: some View {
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
    }

    @ViewBuilder
    private var summaryOrLeavesRow: some View {
        if task.isMultiBotCollab, task.leaves.count >= 2 {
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

    private var featureBranchesSection: some View {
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
                        branchRow(branch)
                    }
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }

    private func branchRow(_ branch: LunaGitBranchStatus) -> some View {
        let bColor = hexColor(branch.mergeStateToneHex) ?? LunaColors.accent
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Circle().fill(bColor).frame(width: 6.5, height: 6.5)
                Text(branch.resolvedDisplayTitle)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(LunaColors.primaryText)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text(LunaGitMetroPresentation.bilingualStatusLabel(for: branch))
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(bColor)
                    .padding(.horizontal, 6.5)
                    .padding(.vertical, 2)
                    .background(bColor.opacity(0.13), in: Capsule())
            }
            if !branch.lastCommitSummary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text(LunaTaskMindmapBuilder.sanitizePlainLanguage(
                    branch.lastCommitSummary,
                    fallback: branch.lastCommitSummary,
                    maxLength: 60
                ))
                .font(.system(size: 11.5))
                .foregroundStyle(LunaColors.secondaryText)
                .lineLimit(1)
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .background(
            LunaColors.secondaryBackground.opacity(0.75),
            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
        )
    }

    private var primaryActionRow: some View {
        HStack {
            Spacer()
            Button {
                LunaHaptics.selection()
                onPrimaryAction(task)
            } label: {
                HStack(spacing: 4) {
                    Text(task.actionLabel).font(.system(size: 13, weight: .semibold))
                    Image(systemName: "chevron.right").font(.system(size: 10.5, weight: .bold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(statusAccent, in: Capsule())
            }
            .buttonStyle(.plain)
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
