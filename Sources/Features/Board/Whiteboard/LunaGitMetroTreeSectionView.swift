import SwiftUI

// MARK: - iPhone 竖屏原生「Git 地铁轨道树」（左侧 3pt 笔直主干道 + 平行施工支路 + 虚线并回 + 红灯断线置顶 + 大白话与专业术语并存）

struct LunaGitMetroTreeSectionView: View {
    let branch: LunaMindmapBranch
    let expandedFeatureIds: Set<String>
    let onToggleFeatureBranches: ((String) -> Void)?
    let onSelectTask: (LunaMindmapTaskNode) -> Void
    let onPrimaryAction: (LunaMindmapTaskNode) -> Void

    @State private var showReleasedHistory = false

    private var sections: [(lane: LunaGitMetroLaneKind, tasks: [LunaMindmapTaskNode])] {
        LunaGitMetroPresentation.groupedSections(from: branch.tasks)
    }

    private var activeSections: [(lane: LunaGitMetroLaneKind, tasks: [LunaMindmapTaskNode])] {
        sections.filter { $0.lane != .released }
    }

    private var releasedTasks: [LunaMindmapTaskNode] {
        sections.first(where: { $0.lane == .released })?.tasks ?? []
    }

    private var spineColor: Color {
        hexColor(branch.mainline?.statusToneHex) ?? LunaColors.success
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if branch.hasMainlineTreeNode {
                HStack(alignment: .top, spacing: 0) {
                    MetroSpineAnchorRail(
                        color: spineColor,
                        continuesDown: !activeSections.isEmpty || !releasedTasks.isEmpty
                    )
                    .frame(width: 26)

                    LunaMindmapMainlineTreeCard(
                        branch: branch,
                        isExpanded: expandedFeatureIds.contains(branch.mainlineNodeId),
                        onToggleExpand: { onToggleFeatureBranches?(branch.mainlineNodeId) }
                    )
                }
            }

            ForEach(Array(activeSections.enumerated()), id: \.element.lane) { sIdx, group in
                let hasMoreBelow = sIdx < activeSections.count - 1 || !releasedTasks.isEmpty
                metroLaneGroup(lane: group.lane, tasks: group.tasks, continuesDown: hasMoreBelow)
            }

            if !releasedTasks.isEmpty {
                releasedHistoryDisclosure
            }
        }
        .padding(.leading, 6)
        .padding(.top, 6)
    }

    // MARK: - 单个地铁轨道分组（红灯置顶 / 琥珀待并入 / 蓝色施工 / 青绿已并入）

    private func metroLaneGroup(
        lane: LunaGitMetroLaneKind,
        tasks: [LunaMindmapTaskNode],
        continuesDown: Bool
    ) -> some View {
        let laneColor = hexColor(lane.toneHex) ?? LunaColors.accent
        return VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .center, spacing: 0) {
                MetroLaneHeaderRail(spineColor: spineColor, laneColor: laneColor, lane: lane)
                    .frame(width: 26, height: 22)

                HStack(spacing: 5) {
                    Image(systemName: lane.symbolName)
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(laneColor)
                    Text("\(lane.sectionBilingualTitle) · \(tasks.count)")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(lane == .conflict ? laneColor : LunaColors.secondaryText)
                        .lineLimit(1)
                }
            }

            ForEach(Array(tasks.enumerated()), id: \.element.id) { idx, task in
                let isLastRow = !continuesDown && idx == tasks.count - 1
                HStack(alignment: .top, spacing: 0) {
                    MetroBranchTrackRail(
                        spineColor: spineColor,
                        laneColor: laneColor,
                        lane: lane,
                        isLast: isLastRow
                    )
                    .frame(width: 26)

                    metroFeatureCard(task: task, laneColor: laneColor)
                }
            }
        }
    }

    // MARK: - 1 条分支 = 1 张功能卡片（正面严格 ≤ 3 项核心信息 + 大白话与专业术语并存）

    private func metroFeatureCard(task: LunaMindmapTaskNode, laneColor: Color) -> some View {
        let badge = LunaGitMetroPresentation.cardBadge(for: task)
        let isConflict = badge.lane == .conflict
        let isBranchesExpanded = expandedFeatureIds.contains(task.id)

        return VStack(alignment: .leading, spacing: 7) {
            Button {
                LunaHaptics.selection()
                onSelectTask(task)
            } label: {
                VStack(alignment: .leading, spacing: 6) {
                    metroCardHeaderRow(task: task, badge: badge, laneColor: laneColor)
                    metroCardMetaRow(task: task, badge: badge, laneColor: laneColor, isConflict: isConflict)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if task.gitBranches.count > 1 {
                multiBranchDisclosure(task: task, laneColor: laneColor, isExpanded: isBranchesExpanded)
            }

            if let actionTitle = badge.primaryActionLabel {
                metroCardActionRow(task: task, actionTitle: actionTitle, laneColor: laneColor, isConflict: isConflict)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(LunaColors.cardBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(alignment: .leading) {
            UnevenRoundedRectangle(
                topLeadingRadius: 12,
                bottomLeadingRadius: 12,
                bottomTrailingRadius: 0,
                topTrailingRadius: 0
            )
            .fill(laneColor)
            .frame(width: isConflict ? 3.5 : 2.5)
        }
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(
                    isConflict ? laneColor.opacity(0.42) : LunaColors.separator.opacity(0.65),
                    lineWidth: isConflict ? 1.0 : 0.6
                )
        )
    }

    private func metroCardHeaderRow(
        task: LunaMindmapTaskNode,
        badge: LunaGitMetroCardBadge,
        laneColor: Color
    ) -> some View {
        HStack(alignment: .center, spacing: 6) {
            Text(task.title)
                .font(.system(size: 14.5, weight: .semibold))
                .foregroundStyle(LunaColors.primaryText)
                .lineLimit(2)
                .multilineTextAlignment(.leading)

            if task.missingDescription {
                Text("缺描述")
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(LunaColors.tertiaryText)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1.5)
                    .background(LunaColors.tertiaryText.opacity(0.12), in: Capsule())
            }

            Spacer(minLength: 4)
            metroStatusPill(label: badge.bilingualStatusLabel, color: laneColor, lane: badge.lane)
        }
    }

    private func metroCardMetaRow(
        task: LunaMindmapTaskNode,
        badge: LunaGitMetroCardBadge,
        laneColor: Color,
        isConflict: Bool
    ) -> some View {
        HStack(spacing: 6) {
            Text(task.botInitial)
                .font(.system(size: 9.5, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 17, height: 17)
                .background(laneColor, in: Circle())

            Text(task.isMultiBotCollab ? "\(task.specialistCount) 位专员协作" : task.botName)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(LunaColors.secondaryText)
                .lineLimit(1)

            if let behind = badge.behindNoticeLabel {
                Text(behind)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(LunaColors.warning)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1.5)
                    .background(LunaColors.warning.opacity(0.14), in: Capsule())
                    .lineLimit(1)
            } else if let ref = badge.gitBranchRef, badge.lane != .developing {
                Text(ref)
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundStyle(LunaColors.tertiaryText)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer(minLength: 2)

            if let duration = task.durationText, !duration.isEmpty {
                Text(duration)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(isConflict ? LunaColors.danger : LunaColors.tertiaryText)
                    .lineLimit(1)
            }
        }
    }

    private func metroCardActionRow(
        task: LunaMindmapTaskNode,
        actionTitle: String,
        laneColor: Color,
        isConflict: Bool
    ) -> some View {
        HStack {
            if isConflict {
                Text("改动已保护，点开选留哪一版")
                    .font(.system(size: 11.5))
                    .foregroundStyle(LunaColors.secondaryText)
                    .lineLimit(1)
            }
            Spacer(minLength: 6)
            Button {
                LunaHaptics.selection()
                onPrimaryAction(task)
            } label: {
                HStack(spacing: 4) {
                    Text(actionTitle).font(.system(size: 12, weight: .semibold))
                    Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 11)
                .padding(.vertical, 5.5)
                .background(laneColor, in: Capsule())
            }
            .buttonStyle(.plain)
        }
    }

    private func metroStatusPill(label: String, color: Color, lane: LunaGitMetroLaneKind) -> some View {
        HStack(spacing: 4) {
            if lane == .released {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 10, weight: .bold))
            } else if lane == .conflict {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 9.5, weight: .bold))
            } else {
                Circle()
                    .fill(color)
                    .frame(width: 6, height: 6)
            }
            Text(label)
                .font(.system(size: 10.5, weight: .semibold))
                .lineLimit(1)
        }
        .foregroundStyle(color)
        .padding(.horizontal, 7.5)
        .padding(.vertical, 2.5)
        .background(color.opacity(0.13), in: Capsule())
    }

    private func multiBranchDisclosure(
        task: LunaMindmapTaskNode,
        laneColor: Color,
        isExpanded: Bool
    ) -> some View {
        VStack(alignment: .leading, spacing: 5) {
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
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(laneColor)
                    let mergedCount = task.gitBranches.filter(\.isMergedToMain).count
                    Text("\(task.gitBranches.count) 条支路（Branch）· \(mergedCount) 已并入")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(LunaColors.secondaryText)
                    Spacer(minLength: 4)
                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(LunaColors.tertiaryText)
                }
                .padding(.horizontal, 8.5)
                .padding(.vertical, 5.5)
                .background(LunaColors.secondaryBackground, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            .buttonStyle(.plain)

            if isExpanded {
                ForEach(task.gitBranches.prefix(8)) { gb in
                    multiBranchRow(gb)
                }
            }
        }
    }

    private func multiBranchRow(_ gb: LunaGitBranchStatus) -> some View {
        let gbLane = LunaGitMetroPresentation.lane(for: gb)
        let gbColor = hexColor(gbLane.toneHex) ?? LunaColors.accent
        return HStack(spacing: 6) {
            Circle().fill(gbColor).frame(width: 6, height: 6)
            Text(gb.resolvedDisplayTitle)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(LunaColors.primaryText)
                .lineLimit(1)
            Spacer(minLength: 4)
            Text(LunaGitMetroPresentation.bilingualStatusLabel(for: gb))
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(gbColor)
                .padding(.horizontal, 6)
                .padding(.vertical, 1.5)
                .background(gbColor.opacity(0.13), in: Capsule())
                .lineLimit(1)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5.5)
        .background(
            LunaColors.secondaryBackground.opacity(0.75),
            in: RoundedRectangle(cornerRadius: 7, style: .continuous)
        )
    }

    // MARK: - 底部默认折叠「近期已上线（Released）」历史胶囊

    private var releasedHistoryDisclosure: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 0) {
                MetroBranchTrackRail(
                    spineColor: spineColor,
                    laneColor: LunaColors.success,
                    lane: .released,
                    isLast: !showReleasedHistory
                )
                .frame(width: 26, height: 34)

                Button {
                    LunaHaptics.selection()
                    withAnimation(LunaMotion.snappy) {
                        showReleasedHistory.toggle()
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(LunaColors.success)
                        Text("近期已上线（Released）· \(releasedTasks.count) 项")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(LunaColors.primaryText)
                        Spacer(minLength: 4)
                        Text(showReleasedHistory ? "收起" : "点开看战果")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(LunaColors.secondaryText)
                        Image(systemName: showReleasedHistory ? "chevron.down" : "chevron.right")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(LunaColors.tertiaryText)
                    }
                    .padding(.horizontal, 11)
                    .padding(.vertical, 8)
                    .background(
                        LunaColors.secondaryBackground,
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            if showReleasedHistory {
                ForEach(Array(releasedTasks.enumerated()), id: \.element.id) { idx, task in
                    HStack(alignment: .top, spacing: 0) {
                        MetroBranchTrackRail(
                            spineColor: spineColor,
                            laneColor: LunaColors.success,
                            lane: .released,
                            isLast: idx == releasedTasks.count - 1
                        )
                        .frame(width: 26)

                        metroFeatureCard(task: task, laneColor: LunaColors.success)
                    }
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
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

// MARK: - 地铁轨道绘制组件（3pt 主干实线 + 分叉实线 + 琥珀虚线并回 + 红灯断线）

private struct MetroSpineAnchorRail: View {
    let color: Color
    let continuesDown: Bool

    var body: some View {
        GeometryReader { geo in
            let spineX: CGFloat = 9
            let anchorY: CGFloat = 22
            Path { path in
                if continuesDown {
                    path.move(to: CGPoint(x: spineX, y: anchorY))
                    path.addLine(to: CGPoint(x: spineX, y: geo.size.height + 12))
                }
            }
            .stroke(color.opacity(0.75), style: StrokeStyle(lineWidth: 3, lineCap: .round))

            Circle()
                .fill(color)
                .frame(width: 10, height: 10)
                .position(x: spineX, y: anchorY)
        }
    }
}

private struct MetroLaneHeaderRail: View {
    let spineColor: Color
    let laneColor: Color
    let lane: LunaGitMetroLaneKind

    var body: some View {
        GeometryReader { geo in
            let spineX: CGFloat = 9
            let midY = geo.size.height / 2
            Path { path in
                path.move(to: CGPoint(x: spineX, y: -10))
                path.addLine(to: CGPoint(x: spineX, y: geo.size.height + 10))
            }
            .stroke(spineColor.opacity(0.65), style: StrokeStyle(lineWidth: 3, lineCap: .round))

            Path { path in
                path.move(to: CGPoint(x: spineX, y: midY))
                path.addLine(to: CGPoint(x: geo.size.width - 3, y: midY))
            }
            .stroke(
                laneColor,
                style: StrokeStyle(
                    lineWidth: lane == .conflict ? 2.5 : 2,
                    lineCap: .round,
                    dash: (lane == .conflict || lane == .readyToMerge) ? [4, 3] : []
                )
            )
        }
    }
}

private struct MetroBranchTrackRail: View {
    let spineColor: Color
    let laneColor: Color
    let lane: LunaGitMetroLaneKind
    let isLast: Bool

    var body: some View {
        GeometryReader { geo in
            let spineX: CGFloat = 9
            let anchorY: CGFloat = 22
            Path { path in
                path.move(to: CGPoint(x: spineX, y: -8))
                path.addLine(to: CGPoint(x: spineX, y: isLast ? anchorY : geo.size.height + 12))
            }
            .stroke(spineColor.opacity(0.65), style: StrokeStyle(lineWidth: 3, lineCap: .round))

            Path { path in
                path.move(to: CGPoint(x: spineX, y: anchorY - 8))
                path.addQuadCurve(
                    to: CGPoint(x: spineX + 7, y: anchorY),
                    control: CGPoint(x: spineX, y: anchorY)
                )
                path.addLine(to: CGPoint(x: geo.size.width, y: anchorY))
            }
            .stroke(
                laneColor,
                style: StrokeStyle(
                    lineWidth: lane == .conflict ? 2.4 : 2,
                    lineCap: .round,
                    dash: (lane == .conflict || lane == .readyToMerge) ? [4, 3] : []
                )
            )

            if lane == .conflict {
                Circle()
                    .fill(laneColor)
                    .frame(width: 7, height: 7)
                    .position(x: spineX + 8, y: anchorY)
            }
        }
    }
}

// MARK: - 冲突退路指引卡片（详情抽屉共用）

struct LunaGitMetroConflictGuidanceCard: View {
    let task: LunaMindmapTaskNode

    var body: some View {
        let guidance = LunaGitMetroPresentation.conflictFallbackGuidance(for: task)
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(LunaColors.danger)
                Text("改重了 · 需拍板（Merge Conflict）")
                    .font(.system(size: 12.5, weight: .bold))
                    .foregroundStyle(LunaColors.danger)
            }
            Text("怎么了：\(guidance.whatHappened)")
                .font(.system(size: 12.5))
                .foregroundStyle(LunaColors.primaryText)
                .fixedSize(horizontal: false, vertical: true)
            Text("怎么解决：\(guidance.howToResolve)")
                .font(.system(size: 12))
                .foregroundStyle(LunaColors.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(LunaColors.danger.opacity(0.09), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(LunaColors.danger.opacity(0.32), lineWidth: 0.8)
        )
    }
}
