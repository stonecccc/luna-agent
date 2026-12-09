import SwiftUI

// MARK: - iPhone 竖屏单手「缩进连线树状导图」& Mac/iPad 画布降级原生树视图

struct LunaMindmapTreeView: View {
    let tree: LunaMindmapTree
    @Binding var collapsedBranchIds: Set<String>
    @Binding var groupingMode: LunaMindmapGroupingMode
    @Binding var onlyBlocked: Bool
    @Binding var timeWindow: LunaMindmapTimeWindow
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

                if let notice = tree.autoFallbackNotice {
                    HStack(spacing: 8) {
                        Image(systemName: "clock.arrow.circlepath")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(LunaColors.accent)
                        Text(notice)
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(LunaColors.secondaryText)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(LunaColors.secondaryBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }

                // 1 句大白话总览 + 按状态/按项目一键切换（无装饰大卡片）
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
                .fill(tree.blockedCount > 0 ? LunaColors.danger : (tree.inProgressCount > 0 ? LunaColors.accent : LunaColors.success))
                .frame(width: 8, height: 8)

            Text("\(tree.effectiveWindow.title)\(tree.rootSummary)")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(LunaColors.primaryText)
                .lineLimit(1)

            Spacer(minLength: 6)

            Button {
                LunaHaptics.selection()
                withAnimation(LunaMotion.snappy) {
                    groupingMode = groupingMode.toggled
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: groupingMode == .byStatus ? "line.3.horizontal.decrease.circle" : "folder")
                        .font(.system(size: 11.5, weight: .semibold))
                    Text(groupingMode.shortToggleTitle)
                        .font(.system(size: 12, weight: .semibold))
                    Image(systemName: "arrow.left.arrow.right")
                        .font(.system(size: 9.5, weight: .semibold))
                        .opacity(0.75)
                }
                .foregroundStyle(LunaColors.secondaryText)
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(LunaColors.secondaryBackground, in: Capsule())
                .overlay(Capsule().strokeBorder(LunaColors.separator.opacity(0.6), lineWidth: 0.5))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("切换分组方式，当前为\(groupingMode.title)")
        }
        .padding(.vertical, 2)
    }

    // MARK: - 4 大分支区块（可折叠缩进连线树）

    @ViewBuilder
    private func branchSection(_ branch: LunaMindmapBranch) -> some View {
        let isExpanded = !collapsedBranchIds.contains(branch.id)
        let accent = branchColor(for: branch.kind)

        VStack(alignment: .leading, spacing: 0) {
            // 分支标题行
            Button {
                LunaHaptics.selection()
                withAnimation(.spring(response: 0.28, dampingFraction: 0.84)) {
                    if isExpanded {
                        collapsedBranchIds.insert(branch.id)
                    } else {
                        collapsedBranchIds.remove(branch.id)
                    }
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(accent)
                        .frame(width: 14)

                    Circle()
                        .fill(accent)
                        .frame(width: 9, height: 9)

                    Text(branch.title)
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(LunaColors.primaryText)
                        .lineLimit(1)

                    Text("\(branch.count)")
                        .font(.system(size: 12, weight: .bold).monospacedDigit())
                        .foregroundStyle(accent)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(accent.opacity(0.14), in: Capsule())

                    if !isExpanded {
                        Text("· \(branch.subtitle)")
                            .font(.system(size: 12.5))
                            .foregroundStyle(LunaColors.secondaryText)
                            .lineLimit(1)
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

            // 展开后的缩进折线任务树
            if isExpanded {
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
                .padding(.top, 4)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }

    // MARK: - 任务节点卡片（干净原生实底 + 左侧 3pt 语义强调边 + 叶子折线卡因）

    private func taskTreeCard(task: LunaMindmapTaskNode, branchAccent: Color) -> some View {
        let statusAccent = statusColor(for: task.status)
        let isUrgent = task.status.isBlockedGroup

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

                        Spacer(minLength: 6)

                        Text(task.statusLabel)
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(statusAccent)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(statusAccent.opacity(0.13), in: Capsule())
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
            Image(systemName: onlyBlocked ? "checkmark.seal.fill" : "calendar.badge.clock")
                .font(.system(size: 32, weight: .light))
                .foregroundStyle(onlyBlocked ? LunaColors.success : LunaColors.tertiaryText)

            Text(onlyBlocked ? "目前没有卡住或等你拍板的任务" : "\(timeWindow.title)暂时还没派任务")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(LunaColors.primaryText)

            Text(onlyBlocked ? "所有任务都在顺利推进中，可以切回完整总览看进展。" : "可以切到「近 3 天」或「本周」回顾近期战果。")
                .font(.system(size: 13.5))
                .foregroundStyle(LunaColors.secondaryText)
                .multilineTextAlignment(.center)

            if onlyBlocked {
                Button("查看全部进展") {
                    withAnimation(LunaMotion.snappy) {
                        onlyBlocked = false
                    }
                }
                .buttonStyle(.borderedProminent)
            } else if timeWindow == .today {
                Button("看最近 3 天") {
                    withAnimation(LunaMotion.snappy) {
                        timeWindow = .last3Days
                    }
                }
                .buttonStyle(.borderedProminent)
            } else if timeWindow == .last3Days {
                Button("看本周任务") {
                    withAnimation(LunaMotion.snappy) {
                        timeWindow = .thisWeek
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
        case .blocked: return LunaColors.danger
        case .inProgress: return LunaColors.accent
        case .blackboard: return Color.indigo
        case .issues: return LunaColors.warning
        case .completed: return LunaColors.success
        case .project: return LunaColors.accent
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
                            Text(task.statusLabel)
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
}
