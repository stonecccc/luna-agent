import SwiftUI

// MARK: - 「左右分治、空间时间解耦」原生白板分区视图（左：main 大衣柜三层抽屉 + 右：Tag 折叠胶囊与支线即擦提示）

/// 左半边：空间收纳 · main 大衣柜（业务模块抽屉 + 界面层/逻辑层/数据层三层隔板）
struct LunaGitMainCabinetSectionView: View {
    let snapshot: LunaGitWorkspaceSplitSnapshot
    let onSelectTask: (LunaMindmapTaskNode) -> Void

    @State private var expandedDrawerIds: Set<String> = []
    @State private var expandedLayerKeys: Set<String> = []

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            cabinetHeader

            if snapshot.drawerModules.isEmpty {
                emptyCabinetHint
            } else {
                VStack(alignment: .leading, spacing: 7) {
                    ForEach(snapshot.drawerModules) { module in
                        drawerCard(module)
                    }
                }
            }
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(LunaColors.cardBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(LunaColors.separator.opacity(0.65), lineWidth: 0.6)
        )
    }

    private var cabinetHeader: some View {
        HStack(spacing: 6) {
            Image(systemName: "cabinet.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(LunaColors.accent)
            Text("主线大衣柜（main · 空间收纳）")
                .font(.system(size: 12.5, weight: .bold))
                .foregroundStyle(LunaColors.primaryText)
                .lineLimit(1)

            Spacer(minLength: 4)

            HStack(spacing: 4) {
                Text("共 \(snapshot.drawerTotalCount) 项")
                    .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                    .foregroundStyle(LunaColors.secondaryText)
                if snapshot.newlyMergedCount > 0 {
                    Text("+\(snapshot.newlyMergedCount) 刚入柜")
                        .font(.system(size: 10, weight: .bold).monospacedDigit())
                        .foregroundStyle(LunaColors.success)
                        .padding(.horizontal, 5.5)
                        .padding(.vertical, 1.5)
                        .background(LunaColors.success.opacity(0.14), in: Capsule())
                }
            }
        }
    }

    private var emptyCabinetHint: some View {
        Text("暂无已并入主线（main）的功能模块，右侧支线合入后会自动归柜。")
            .font(.system(size: 12))
            .foregroundStyle(LunaColors.secondaryText)
            .padding(.vertical, 4)
    }

    private func drawerCard(_ module: LunaMainDrawerModule) -> some View {
        let isOpen = expandedDrawerIds.contains(module.id)
        let accent = drawerHexColor(module.toneHex) ?? LunaColors.accent

        return VStack(alignment: .leading, spacing: 7) {
            Button {
                LunaHaptics.selection()
                withAnimation(LunaMotion.snappy) {
                    if isOpen {
                        expandedDrawerIds.remove(module.id)
                    } else {
                        expandedDrawerIds.insert(module.id)
                    }
                }
            } label: {
                drawerHeaderRow(module: module, accent: accent, isOpen: isOpen)
            }
            .buttonStyle(.plain)

            if isOpen {
                drawerThreeLayerShelves(module: module)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            LunaColors.secondaryBackground.opacity(0.72),
            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
        )
        .overlay(alignment: .leading) {
            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                .fill(accent)
                .frame(width: 2.5)
                .padding(.vertical, 6)
        }
    }

    private func drawerHeaderRow(module: LunaMainDrawerModule, accent: Color, isOpen: Bool) -> some View {
        HStack(spacing: 7) {
            Image(systemName: module.symbolName)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(accent)
                .frame(width: 18)

            Text(module.bilingualTitle)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(LunaColors.primaryText)
                .lineLimit(1)

            Spacer(minLength: 4)

            HStack(spacing: 4) {
                Text("\(module.totalCount)")
                    .font(.system(size: 11, weight: .bold).monospacedDigit())
                    .foregroundStyle(accent)
                    .padding(.horizontal, 6.5)
                    .padding(.vertical, 2)
                    .background(accent.opacity(0.13), in: Capsule())

                if module.newlyMergedCount > 0 {
                    Text("+\(module.newlyMergedCount)")
                        .font(.system(size: 10.5, weight: .bold).monospacedDigit())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 5.5)
                        .padding(.vertical, 2)
                        .background(LunaColors.success, in: Capsule())
                }
            }

            Image(systemName: isOpen ? "chevron.down" : "chevron.right")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(LunaColors.tertiaryText)
        }
        .contentShape(Rectangle())
    }

    /// 抽屉拉开后的三层隔板：界面层（UI）/ 逻辑层（Logic）/ 数据层（Data）
    private func drawerThreeLayerShelves(module: LunaMainDrawerModule) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(LunaMainDrawerLayer.allCases) { layer in
                let layerItems = module.items(in: layer)
                if !layerItems.isEmpty {
                    layerShelfRow(moduleId: module.id, layer: layer, items: layerItems)
                }
            }
        }
        .padding(.top, 2)
    }

    private func layerShelfRow(moduleId: String, layer: LunaMainDrawerLayer, items: [LunaMainDrawerItem]) -> some View {
        let layerColor = drawerHexColor(layer.toneHex) ?? LunaColors.secondaryText
        let layerKey = "\(moduleId)::\(layer.rawValue)"
        let isExpanded = expandedLayerKeys.contains(layerKey)
        let visibleItems = isExpanded ? items : Array(items.prefix(6))
        let hiddenCount = max(0, items.count - visibleItems.count)

        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                Image(systemName: layer.symbolName)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(layerColor)
                Text("\(layer.bilingualTitle) · \(items.count)")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(layerColor)
            }

            ForEach(visibleItems) { item in
                drawerItemRow(item: item, layerColor: layerColor)
            }

            if hiddenCount > 0 || (isExpanded && items.count > 6) {
                layerExpandButton(
                    layerKey: layerKey,
                    isExpanded: isExpanded,
                    totalCount: items.count,
                    hiddenCount: hiddenCount,
                    tint: layerColor
                )
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(LunaColors.cardBackground, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func layerExpandButton(
        layerKey: String,
        isExpanded: Bool,
        totalCount: Int,
        hiddenCount: Int,
        tint: Color
    ) -> some View {
        Button {
            LunaHaptics.selection()
            withAnimation(LunaMotion.snappy) {
                if isExpanded {
                    expandedLayerKeys.remove(layerKey)
                } else {
                    expandedLayerKeys.insert(layerKey)
                }
            }
        } label: {
            HStack(spacing: 4) {
                Text(isExpanded ? "收起部分条目" : "展开全部 \(totalCount) 项（还有 \(hiddenCount) 项）")
                    .font(.system(size: 11, weight: .semibold))
                Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                    .font(.system(size: 9, weight: .bold))
            }
            .foregroundStyle(tint)
            .padding(.top, 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func drawerItemRow(item: LunaMainDrawerItem, layerColor: Color) -> some View {
        let rowContent = HStack(spacing: 6) {
            Circle()
                .fill(item.isNewlyMerged ? LunaColors.success : layerColor.opacity(0.65))
                .frame(width: 5, height: 5)
            Text(item.title)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(LunaColors.primaryText)
                .lineLimit(1)
            Spacer(minLength: 4)
            if item.isNewlyMerged {
                Text("+1 刚并入")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(LunaColors.success)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(LunaColors.success.opacity(0.13), in: Capsule())
            } else if let tag = item.releaseTag {
                Text(tag)
                    .font(.system(size: 9.5, weight: .medium).monospacedDigit())
                    .foregroundStyle(LunaColors.tertiaryText)
            }
        }

        if let sourceTask = item.sourceTask {
            Button {
                LunaHaptics.selection()
                onSelectTask(sourceTask)
            } label: {
                rowContent.contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        } else {
            rowContent
        }
    }
}

/// 右半边：时间演进 · 里程碑 Tag 小旗子 + 折叠胶囊 + 支线合入即擦提示
struct LunaGitTimelineMilestonesSectionView: View {
    let snapshot: LunaGitWorkspaceSplitSnapshot
    let onSelectTask: (LunaMindmapTaskNode) -> Void

    @State private var expandedMilestoneIds: Set<String> = []
    @State private var showAllMilestones = false

    private let defaultVisibleMilestoneLimit = 6

    var body: some View {
        let visibleMilestones = showAllMilestones
            ? snapshot.tagMilestones
            : Array(snapshot.tagMilestones.prefix(defaultVisibleMilestoneLimit))
        let hiddenMilestoneCount = max(0, snapshot.tagMilestones.count - visibleMilestones.count)

        VStack(alignment: .leading, spacing: 8) {
            timelineHeader

            if snapshot.cleanedMergedBranchCount > 0 {
                cleanedBranchNotice
            }

            if !visibleMilestones.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(visibleMilestones) { milestone in
                        milestoneRow(milestone)
                    }
                    if hiddenMilestoneCount > 0 ||
                        (showAllMilestones && snapshot.tagMilestones.count > defaultVisibleMilestoneLimit)
                    {
                        milestoneToggleAllButton(
                            totalCount: snapshot.tagMilestones.count,
                            hiddenCount: hiddenMilestoneCount
                        )
                    }
                }
            }
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(LunaColors.cardBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(LunaColors.separator.opacity(0.65), lineWidth: 0.6)
        )
    }

    private func milestoneToggleAllButton(totalCount: Int, hiddenCount: Int) -> some View {
        Button {
            LunaHaptics.selection()
            withAnimation(LunaMotion.snappy) {
                showAllMilestones.toggle()
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: showAllMilestones ? "chevron.up" : "clock.arrow.circlepath")
                    .font(.system(size: 10.5, weight: .semibold))
                Text(
                    showAllMilestones
                        ? "收起更早里程碑"
                        : "展开全部 \(totalCount) 个里程碑（还有 \(hiddenCount) 个更早版本）"
                )
                .font(.system(size: 11.5, weight: .semibold))
                Spacer(minLength: 4)
            }
            .foregroundStyle(LunaColors.accent)
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(LunaColors.accent.opacity(0.09), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var timelineHeader: some View {
        HStack(spacing: 6) {
            Image(systemName: "flag.fill")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(LunaColors.success)
            Text("时间演进（Timeline · Tag 折叠与支线）")
                .font(.system(size: 12.5, weight: .bold))
                .foregroundStyle(LunaColors.primaryText)
                .lineLimit(1)
            Spacer(minLength: 4)
            Text(snapshot.activeBranches.isEmpty ? "无在研支线" : "\(snapshot.activeBranches.count) 条施工中")
                .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                .foregroundStyle(snapshot.activeBranches.isEmpty ? LunaColors.success : LunaColors.accent)
        }
    }

    private var cleanedBranchNotice: some View {
        HStack(spacing: 6) {
            Image(systemName: "sparkles")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(LunaColors.success)
            Text("已并入主线（main）的 \(snapshot.cleanedMergedBranchCount) 条支线已自动擦除，计数已同步入左柜。")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(LunaColors.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(LunaColors.success.opacity(0.09), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func milestoneRow(_ milestone: LunaTimelineTagMilestone) -> some View {
        let isOpen = expandedMilestoneIds.contains(milestone.id)
        let color = drawerHexColor(milestone.toneHex) ?? LunaColors.success

        return VStack(alignment: .leading, spacing: 5) {
            milestoneTitleRow(milestone: milestone, color: color)
            milestoneCapsuleButton(milestone: milestone, color: color, isOpen: isOpen)

            if isOpen {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(milestone.commits) { entry in
                        commitEntryRow(entry, color: color)
                    }
                }
                .padding(.leading, 8)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }

    private func milestoneTitleRow(milestone: LunaTimelineTagMilestone, color: Color) -> some View {
        HStack(spacing: 6) {
            Image(systemName: milestone.isPendingRelease ? "shippingbox.fill" : "flag.circle.fill")
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(color)
            Text(milestone.bilingualTagTitle)
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(LunaColors.primaryText)
                .lineLimit(1)
        }
    }

    private func milestoneCapsuleButton(
        milestone: LunaTimelineTagMilestone,
        color: Color,
        isOpen: Bool
    ) -> some View {
        Button {
            LunaHaptics.selection()
            withAnimation(LunaMotion.snappy) {
                if isOpen {
                    expandedMilestoneIds.remove(milestone.id)
                } else {
                    expandedMilestoneIds.insert(milestone.id)
                }
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "capsule.portrait.fill")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(color)
                Text(milestone.capsuleTitle)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(LunaColors.secondaryText)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text(isOpen ? "收起" : "点开查看")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(LunaColors.tertiaryText)
                Image(systemName: isOpen ? "chevron.down" : "chevron.right")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(LunaColors.tertiaryText)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(LunaColors.secondaryBackground, in: Capsule())
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func commitEntryRow(_ entry: LunaTimelineCommitEntry, color: Color) -> some View {
        let row = HStack(spacing: 6) {
            Circle().fill(color.opacity(0.75)).frame(width: 5, height: 5)
            Text(entry.summary)
                .font(.system(size: 11.5))
                .foregroundStyle(LunaColors.primaryText)
                .lineLimit(1)
            Spacer(minLength: 4)
            if let sha = entry.shortSha {
                Text(sha)
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundStyle(LunaColors.tertiaryText)
            }
        }
        .padding(.vertical, 2)

        if let task = entry.sourceTask {
            Button {
                LunaHaptics.selection()
                onSelectTask(task)
            } label: {
                row.contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        } else {
            row
        }
    }
}

private func drawerHexColor(_ hex: String?) -> Color? {
    guard let hex else { return nil }
    let cleaned = hex.trimmingCharacters(in: CharacterSet(charactersIn: "# "))
    guard cleaned.count == 6, let val = UInt32(cleaned, radix: 16) else { return nil }
    return Color(
        red: Double((val >> 16) & 0xFF) / 255.0,
        green: Double((val >> 8) & 0xFF) / 255.0,
        blue: Double(val & 0xFF) / 255.0
    )
}
