#if os(macOS)
import SwiftUI

// MARK: - 看板共享条目模型与相对时间格式化

enum MacBoardColumnEntry: Identifiable {
    case collabGroup(LunaBoardCollabGroup)
    case singleItem(LunaMausUnifiedBoardItem)

    var id: String {
        switch self {
        case .collabGroup(let g): return "group:\(g.id)"
        case .singleItem(let i): return "item:\(i.id)"
        }
    }

    var updatedAtMs: Double {
        switch self {
        case .collabGroup(let g): return g.updatedAtMs
        case .singleItem(let i): return i.updatedAtMs
        }
    }
}

enum MacBoardFormatters {
    static func relativeTimeString(ms: Double) -> String {
        guard ms > 0 else { return "" }
        let seconds = ms > 10_000_000_000 ? ms / 1000.0 : ms
        let diff = max(0, Int(Date().timeIntervalSince1970 - seconds))
        if diff < 60 { return "刚刚" }
        if diff < 3600 { return "\(diff / 60)分钟前" }
        if diff < 86400 { return "\(diff / 3600)小时前" }
        return "\(diff / 86400)天前"
    }

    static func priorityColor(for priority: LunaMausBoardPriority) -> Color {
        switch priority {
        case .urgent: return MacNativeColors.systemRed
        case .high: return MacNativeColors.systemOrange
        case .medium, .low: return MacNativeColors.secondaryLabel
        }
    }

    static func columnTint(for column: LunaMausBoardColumn) -> Color {
        switch column {
        case .todo: return MacNativeColors.secondaryLabel
        case .inProgress: return MacNativeColors.systemBlue
        case .inReview: return MacNativeColors.systemOrange
        case .done: return MacNativeColors.systemGreen
        }
    }

    static func stateDotColor(for state: LunaSessionActivityState) -> Color {
        switch state {
        case .working, .waitingDelegate: return MacNativeColors.systemBlue
        case .waitingReview, .blocked, .queued: return MacNativeColors.systemOrange
        case .failed, .stuck: return MacNativeColors.systemRed
        case .completed: return MacNativeColors.systemGreen
        case .idle, .paused: return MacNativeColors.tertiaryLabel
        }
    }

    static func shortStateLabel(for state: LunaSessionActivityState) -> String {
        switch state {
        case .working: return "处理中"
        case .waitingDelegate: return "协同中"
        case .waitingReview: return "待验收"
        case .blocked: return "待确认"
        case .queued: return "排队中"
        case .failed: return "执行失败"
        case .stuck: return "已停滞"
        case .completed: return "已完成"
        case .idle, .paused: return "待推进"
        }
    }
}

// MARK: - 3pt 极细原生进度条

struct MacBoardThinProgressBar: View {
    let progress: Double
    let tint: Color

    var body: some View {
        let clamped = min(max(progress, 0.04), 1.0)
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.primary.opacity(0.08))
                Capsule()
                    .fill(tint)
                    .frame(width: max(6, geo.size.width * clamped))
            }
        }
        .frame(height: 3)
    }
}

// MARK: - 单任务卡片（Mac 原生样式，完整对齐手机端信息 + 拖拽换列 + Hover 菜单）

struct MacBoardTaskCard: View {
    let item: LunaMausUnifiedBoardItem
    var isSelected: Bool = false
    var interruptionReason: String? = nil
    let onOpen: () -> Void
    let onOpenInChat: (() -> Void)?
    let onMoveToColumn: (LunaMausBoardColumn) -> Void
    let onSendToWhiteboard: () -> Void
    let onDeleteOrHide: () -> Void

    private var maus = LunaMausBotStore.shared
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    private var liveBot: LunaMausBot? {
        item.bot.map { b in maus.bots.first(where: { $0.id == b.id }) ?? b }
    }

    private var resolvedThreadId: String? {
        (item.threadId?.isEmpty == false) ? item.threadId : liveBot?.activeThreadId
    }

    private var matchedTask: LunaMausTask? {
        resolvedThreadId.flatMap { tid in liveBot?.tasks?.first(where: { $0.threadId == tid }) }
    }

    private var job: LunaMausJobSnapshot? {
        resolvedThreadId.flatMap { maus.jobByThread[$0] }
    }

    private var boardSummary: LunaMausBoardSummary? {
        resolvedThreadId.flatMap { maus.boardSummaryByThread[$0] }
    }

    private var messages: [LunaMausMessage] {
        resolvedThreadId.flatMap { maus.messagesByThread[$0] } ?? []
    }

    private var isLiveWorking: Bool {
        (resolvedThreadId.map { !$0.isEmpty && maus.isTaskThreadWorking(matchedTask, threadId: $0, in: liveBot) } ?? false) || item.isWorking
    }

    private var snapshot: LunaChatProgressSnapshot {
        LunaChatProgressSnapshot.build(
            botName: liveBot?.name ?? "助手",
            isBusy: isLiveWorking,
            job: job,
            summary: boardSummary,
            task: matchedTask,
            column: item.column,
            messages: messages,
            startedAt: nil
        )
    }

    private var isAlertState: Bool {
        interruptionReason != nil || snapshot.state == .failed || snapshot.state == .stuck || snapshot.state == .blocked
    }

    private var alertTint: Color {
        if interruptionReason != nil || snapshot.state == .failed || snapshot.state == .stuck {
            return MacNativeColors.systemRed
        }
        return MacNativeColors.systemOrange
    }

    private var displayFocusText: String {
        if let interruptionReason, !interruptionReason.isEmpty {
            return interruptionReason
        }
        let d = snapshot.focusDetailText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !d.isEmpty && d != snapshot.state.detailSubtitle { return d }
        let sub = item.subtitle.trimmingCharacters(in: .whitespacesAndNewlines)
        return sub.isEmpty ? d : sub
    }

    private var cardShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: 10, style: .continuous)
    }

    var body: some View {
        let stateColor = interruptionReason != nil
            ? MacNativeColors.systemRed
            : MacBoardFormatters.stateDotColor(for: snapshot.state)
        let stateLabel = interruptionReason != nil
            ? "已中断"
            : MacBoardFormatters.shortStateLabel(for: snapshot.state)

        HStack(spacing: 0) {
            if isAlertState {
                Rectangle()
                    .fill(alertTint)
                    .frame(width: 3)
            }

            VStack(alignment: .leading, spacing: 7) {
                // 行 1：头像 + 助手名 + 实时状态点文案 + Hover 菜单
                HStack(spacing: 6) {
                    MacCleanBotAvatar(bot: liveBot, fallbackName: liveBot?.name ?? "未指派", size: 18)

                    Text(liveBot?.name ?? "未指派")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(MacNativeColors.secondaryLabel)
                        .lineLimit(1)

                    Spacer(minLength: 4)

                    HStack(spacing: 4) {
                        if isLiveWorking {
                            ProgressView()
                                .controlSize(.small)
                                .scaleEffect(0.62)
                                .frame(width: 10, height: 10)
                        } else {
                            Circle()
                                .fill(stateColor)
                                .frame(width: 6, height: 6)
                        }
                        Text(stateLabel)
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(isAlertState || isLiveWorking ? stateColor : MacNativeColors.secondaryLabel)
                            .lineLimit(1)
                    }

                    Menu {
                        taskContextMenuItems
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(MacNativeColors.secondaryLabel)
                            .frame(width: 22, height: 22)
                            .contentShape(Rectangle())
                            .macNativeHover(cornerRadius: 5)
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .opacity(isHovered || isSelected ? 1 : 0.001)
                    .help("更多任务操作")
                    .accessibilityLabel("更多任务操作")
                }

                // 行 2：大白话主标题
                Text(item.title)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(MacNativeColors.label)
                    .lineSpacing(2)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)

                // 行 3：进展焦点 / 步骤进度 / 异常告警条
                if isAlertState {
                    HStack(alignment: .top, spacing: 5) {
                        Image(systemName: interruptionReason != nil ? "exclamationmark.triangle.fill" : snapshot.state.stoppedIcon)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(alertTint)
                            .padding(.top, 1)
                        Text(displayFocusText.isEmpty ? "需要查看原因并继续推进" : displayFocusText)
                            .font(.system(size: 12))
                            .foregroundStyle(alertTint)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(alertTint.opacity(0.09), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                } else if snapshot.totalSteps > 0 {
                    let stepTint = (snapshot.doneSteps == snapshot.totalSteps)
                        ? MacNativeColors.systemGreen
                        : stateColor
                    HStack(spacing: 6) {
                        Text("\(snapshot.doneSteps)/\(snapshot.totalSteps) 完成 · \(snapshot.percentInt)%")
                            .font(.system(size: 12.5, weight: .medium).monospacedDigit())
                            .foregroundStyle(stepTint)
                            .fixedSize(horizontal: true, vertical: false)
                        if !displayFocusText.isEmpty {
                            Text(displayFocusText)
                                .font(.system(size: 12))
                                .foregroundStyle(MacNativeColors.secondaryLabel)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                } else if !displayFocusText.isEmpty || (snapshot.state.isWorking && snapshot.startedAt != nil) {
                    HStack(spacing: 6) {
                        Text(displayFocusText.isEmpty ? snapshot.currentPhaseLabel : displayFocusText)
                            .font(.system(size: 12))
                            .foregroundStyle(MacNativeColors.secondaryLabel)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                        if snapshot.state.isWorking, let startedAt = snapshot.startedAt {
                            TimelineView(.periodic(from: startedAt, by: 1.0)) { ctx in
                                let e = max(0, Int(ctx.date.timeIntervalSince(startedAt)))
                                Text(e < 60 ? "\(e)秒" : String(format: "%02d:%02d", e / 60, e % 60))
                                    .font(.system(size: 12.5, weight: .medium).monospacedDigit())
                                    .foregroundStyle(MacNativeColors.systemBlue)
                            }
                        }
                    }
                }

                // 行 4：3pt 极细进度条（已完成弱化隐藏，保持干净）
                if item.column != .done && (isLiveWorking || snapshot.totalSteps > 0 || snapshot.progressRatio > 0.05) {
                    MacBoardThinProgressBar(
                        progress: snapshot.progressRatio,
                        tint: isAlertState ? alertTint : stateColor
                    )
                }

                // 行 5：优先级 + 工具步数 + 相对时间
                HStack(spacing: 8) {
                    Text(item.priority.label)
                        .font(.system(size: 12.5, weight: item.priority == .urgent || item.priority == .high ? .semibold : .medium))
                        .foregroundStyle(MacBoardFormatters.priorityColor(for: item.priority))

                    if snapshot.toolCallCount > 0 {
                        HStack(spacing: 2) {
                            Image(systemName: "wrench.and.screwdriver")
                                .font(.system(size: 12))
                            Text("\(snapshot.toolCallCount)")
                                .font(.system(size: 12.5, weight: .medium).monospacedDigit())
                        }
                        .foregroundStyle(MacNativeColors.tertiaryLabel)
                    }

                    Spacer(minLength: 4)

                    let rel = MacBoardFormatters.relativeTimeString(ms: item.updatedAtMs)
                    if !rel.isEmpty {
                        Text(rel)
                            .font(.system(size: 12.5, weight: .medium).monospacedDigit())
                            .foregroundStyle(MacNativeColors.tertiaryLabel)
                    }
                }
            }
            .padding(12)
        }
        .background(
            cardShape.fill(MacNativeColors.controlSurface)
                .overlay(
                    cardShape.fill(
                        isSelected
                            ? Color.accentColor.opacity(scheme == .dark ? 0.10 : 0.05)
                            : (isHovered ? MacNativeColors.hoverFill(scheme) : Color.clear)
                    )
                )
        )
        .clipShape(cardShape)
        .overlay(
            cardShape.strokeBorder(
                isSelected
                    ? Color.accentColor
                    : MacNativeColors.separator.opacity(scheme == .dark ? 0.65 : 0.45),
                lineWidth: isSelected ? 1.5 : 0.5
            )
        )
        .shadow(
            color: scheme == .dark ? .clear : Color.black.opacity(0.04),
            radius: 3,
            x: 0,
            y: 1
        )
        .contentShape(cardShape)
        .onTapGesture(perform: onOpen)
        .onHover { hovering in
            if reduceMotion {
                isHovered = hovering
            } else {
                withAnimation(.easeOut(duration: 0.08)) { isHovered = hovering }
            }
        }
        .draggable(item.id)
        .contextMenu { taskContextMenuItems }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(item.title)，\(liveBot?.name ?? "未指派")，\(stateLabel)")
    }

    @ViewBuilder
    private var taskContextMenuItems: some View {
        Button(action: onOpen) {
            Label("查看任务详情", systemImage: "sidebar.right")
        }
        if let onOpenInChat, liveBot != nil {
            Button(action: onOpenInChat) {
                Label("在标准会话中打开", systemImage: "bubble.left.and.bubble.right")
            }
        }
        Button(action: onSendToWhiteboard) {
            Label("放到白板", systemImage: "rectangle.on.rectangle.angled")
        }
        Divider()
        Menu("移动到列") {
            ForEach(LunaMausBoardColumn.allCases) { targetCol in
                if targetCol != item.column {
                    Button {
                        onMoveToColumn(targetCol)
                    } label: {
                        Label("移到「\(targetCol.label)」", systemImage: targetCol.systemImage)
                    }
                }
            }
        }
        Divider()
        if item.customCardId != nil {
            Button(role: .destructive, action: onDeleteOrHide) {
                Label("删除卡片", systemImage: "trash")
            }
        } else if let tid = item.threadId, !tid.isEmpty {
            Button(role: .destructive, action: onDeleteOrHide) {
                Label("从看板移除", systemImage: "eye.slash")
            }
        }
    }
}

// MARK: - 协同任务组总卡（顶部 2.5pt 语义色条 + 成员状态条 + 原地展开子任务 + 一键续跑）

struct MacBoardCollabGroupCard: View {
    let group: LunaBoardCollabGroup
    let isExpanded: Bool
    var isSelected: Bool = false
    let isResuming: Bool
    let selectedItemId: String?
    let onOpenGroup: () -> Void
    let onToggleExpand: () -> Void
    let onSelectMemberItem: (LunaMausUnifiedBoardItem) -> Void
    let onResumeGroup: () -> Void
    let onSendToWhiteboard: () -> Void

    private var maus = LunaMausBotStore.shared
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    private var toneColor: Color {
        switch group.overallTone {
        case .interrupted: return MacNativeColors.systemRed
        case .attention: return MacNativeColors.systemOrange
        case .working: return MacNativeColors.systemBlue
        case .completed: return MacNativeColors.systemGreen
        case .idle: return MacNativeColors.secondaryLabel
        }
    }

    private var cardShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: 10, style: .continuous)
    }

    var body: some View {
        let visibleMembers = Array(group.members.prefix(4))
        let overflowCount = max(0, group.members.count - visibleMembers.count)

        VStack(alignment: .leading, spacing: 0) {
            // 顶部 2.5pt 语义色条，一眼区分协同组
            Rectangle()
                .fill(toneColor)
                .frame(height: 2.5)

            VStack(alignment: .leading, spacing: 8) {
                // 标题行 + 完成比 + 展开/收起
                HStack(alignment: .top, spacing: 6) {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 5) {
                            Image(systemName: "person.2.fill")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(toneColor)
                            Text("\(group.distinctSpecialistCount)人协作")
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(toneColor)
                            Spacer(minLength: 4)
                            Text("\(group.completedCount)/\(group.totalCount)")
                                .font(.system(size: 12.5, weight: .semibold).monospacedDigit())
                                .foregroundStyle(toneColor)
                        }

                        Text(group.title)
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(MacNativeColors.label)
                            .lineSpacing(2)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                    }

                    Button(action: onToggleExpand) {
                        Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(MacNativeColors.secondaryLabel)
                            .frame(width: 24, height: 24)
                            .contentShape(Rectangle())
                            .macNativeHover(cornerRadius: 6)
                    }
                    .buttonStyle(.plain)
                    .help(isExpanded ? "收起成员子任务" : "展开查看成员子任务")
                    .accessibilityLabel(isExpanded ? "收起成员子任务" : "展开查看成员子任务")
                }

                // 摘要行
                Text(group.summaryLine)
                    .font(.system(size: 12))
                    .foregroundStyle(group.overallTone == .interrupted ? MacNativeColors.systemRed : MacNativeColors.secondaryLabel)
                    .lineLimit(1)

                // 整体进度条
                MacBoardThinProgressBar(progress: group.progressRatio, tint: toneColor)

                // 成员精简状态条（最多展示 4 个，超出显 +N）
                HStack(spacing: 5) {
                    ForEach(visibleMembers) { member in
                        memberMiniChip(member)
                    }
                    if overflowCount > 0 {
                        Text("+\(overflowCount)")
                            .font(.system(size: 12, weight: .medium).monospacedDigit())
                            .foregroundStyle(MacNativeColors.tertiaryLabel)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(Color.primary.opacity(0.05), in: Capsule())
                    }
                    Spacer(minLength: 0)
                }

                // 底行：中断时显一键续跑 + 右侧查看态势
                HStack(spacing: 8) {
                    if !group.interruptedItems.isEmpty {
                        Button(action: onResumeGroup) {
                            HStack(spacing: 4) {
                                if isResuming {
                                    ProgressView()
                                        .controlSize(.small)
                                        .scaleEffect(0.7)
                                } else {
                                    Image(systemName: "play.fill")
                                        .font(.system(size: 12, weight: .bold))
                                }
                                Text(isResuming ? "续跑中…" : "一键续跑 (\(group.interruptedItems.count))")
                                    .font(.system(size: 12.5, weight: .semibold))
                            }
                            .foregroundStyle(.white)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(MacNativeColors.systemOrange, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .disabled(isResuming)
                        .help("一键从断点续跑中断的成员任务")
                    }

                    Spacer(minLength: 4)

                    Button(action: onOpenGroup) {
                        HStack(spacing: 2) {
                            Text("查看态势")
                                .font(.system(size: 12.5, weight: .medium))
                            Image(systemName: "chevron.right")
                                .font(.system(size: 12, weight: .semibold))
                        }
                        .foregroundStyle(Color.accentColor)
                    }
                    .buttonStyle(.plain)
                }

                // 展开态：原地列出每位成员子任务行
                if isExpanded {
                    Rectangle()
                        .fill(MacNativeColors.separator.opacity(0.45))
                        .frame(height: 0.5)
                        .padding(.top, 2)

                    VStack(spacing: 5) {
                        ForEach(group.members) { member in
                            memberExpandedRow(member)
                        }
                    }
                    .transition(.opacity)
                }
            }
            .padding(12)
        }
        .background(
            cardShape.fill(MacNativeColors.controlSurface)
                .overlay(
                    cardShape.fill(
                        isSelected
                            ? Color.accentColor.opacity(scheme == .dark ? 0.10 : 0.05)
                            : (isHovered ? MacNativeColors.hoverFill(scheme) : Color.clear)
                    )
                )
        )
        .clipShape(cardShape)
        .overlay(
            cardShape.strokeBorder(
                isSelected
                    ? Color.accentColor
                    : MacNativeColors.separator.opacity(scheme == .dark ? 0.65 : 0.45),
                lineWidth: isSelected ? 1.5 : 0.5
            )
        )
        .shadow(
            color: scheme == .dark ? .clear : Color.black.opacity(0.04),
            radius: 3,
            x: 0,
            y: 1
        )
        .contentShape(cardShape)
        .onTapGesture(perform: onOpenGroup)
        .onHover { hovering in
            if reduceMotion {
                isHovered = hovering
            } else {
                withAnimation(.easeOut(duration: 0.08)) { isHovered = hovering }
            }
        }
        .contextMenu {
            Button(action: onOpenGroup) {
                Label("查看协作态势", systemImage: "person.2.wave.2")
            }
            Button(action: onToggleExpand) {
                Label(isExpanded ? "收起成员子任务" : "展开成员子任务", systemImage: isExpanded ? "chevron.up" : "chevron.down")
            }
            if !group.interruptedItems.isEmpty {
                Button(action: onResumeGroup) {
                    Label("一键续跑中断任务 (\(group.interruptedItems.count))", systemImage: "play.fill")
                }
            }
            Divider()
            Button(action: onSendToWhiteboard) {
                Label("放到白板", systemImage: "rectangle.on.rectangle.angled")
            }
        }
    }

    private func memberMiniChip(_ member: LunaBoardCollabMemberStatus) -> some View {
        let dotColor: Color = member.isInterrupted
            ? MacNativeColors.systemRed
            : (member.isStalled ? MacNativeColors.systemOrange : MacBoardFormatters.stateDotColor(for: member.state))
        let shortStatus: String = {
            if member.isInterrupted { return "中断" }
            if member.isStalled { return "较慢" }
            switch member.state {
            case .completed: return "完成"
            case .working, .waitingDelegate: return "推进中"
            case .blocked, .waitingReview: return "待确认"
            case .queued: return "排队"
            case .failed, .stuck: return "异常"
            case .idle, .paused: return "待命"
            }
        }()

        return HStack(spacing: 3) {
            Circle()
                .fill(dotColor)
                .frame(width: 5, height: 5)
            Text(member.botName)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(MacNativeColors.label)
                .lineLimit(1)
            Text(shortStatus)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(dotColor)
                .lineLimit(1)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 2.5)
        .background(Color.primary.opacity(scheme == .dark ? 0.06 : 0.04), in: Capsule())
    }

    private func memberExpandedRow(_ member: LunaBoardCollabMemberStatus) -> some View {
        let isMemberSelected = selectedItemId == member.item.id
        let liveBot = member.item.bot.map { b in maus.bots.first(where: { $0.id == b.id }) ?? b }
        let dotColor = member.isInterrupted
            ? MacNativeColors.systemRed
            : MacBoardFormatters.stateDotColor(for: member.state)

        return Button {
            onSelectMemberItem(member.item)
        } label: {
            HStack(spacing: 7) {
                MacCleanBotAvatar(bot: liveBot, fallbackName: member.botName, size: 18)

                VStack(alignment: .leading, spacing: 1.5) {
                    HStack(spacing: 5) {
                        Text(member.botName)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(MacNativeColors.label)
                            .lineLimit(1)

                        if member.isInterrupted {
                            Text("已中断")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(MacNativeColors.systemRed)
                        } else if member.isStalled {
                            Text("\(member.silentMinutes)分钟无更新")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(MacNativeColors.systemOrange)
                        }
                    }

                    Text(member.cleanTaskTitle)
                        .font(.system(size: 12.5))
                        .foregroundStyle(MacNativeColors.secondaryLabel)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                Circle()
                    .fill(dotColor)
                    .frame(width: 6, height: 6)

                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(MacNativeColors.tertiaryLabel)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(isMemberSelected ? Color.accentColor.opacity(0.10) : Color.primary.opacity(scheme == .dark ? 0.045 : 0.03))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - 排队中水平任务卡（288pt 宽，无左滑手势，支持置顶 / 调 4 档优先级 / 二次确认取消）

struct MacBoardQueuedTaskCard: View {
    let task: LunaTaskQueueItem
    let bot: LunaMausBot?
    let waitingReason: String
    let isMutating: Bool
    let onPinToTop: () -> Void
    let onChangePriority: (LunaMausBoardPriority) -> Void
    let onRequestCancel: () -> Void

    @Environment(\.colorScheme) private var scheme
    @State private var isHovered = false

    private var cardShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: 10, style: .continuous)
    }

    var body: some View {
        let priority = task.resolvedPriority

        VStack(alignment: .leading, spacing: 6) {
            // 顶行：头像 + 助手名 + 优先级 + 实时等待时长
            HStack(spacing: 6) {
                MacCleanBotAvatar(bot: bot, fallbackName: bot?.name ?? "待分配", size: 17)
                Text(bot?.name ?? "待分配助手")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(MacNativeColors.secondaryLabel)
                    .lineLimit(1)

                Text("·")
                    .font(.system(size: 12.5))
                    .foregroundStyle(MacNativeColors.tertiaryLabel)

                Text(priority.label)
                    .font(.system(size: 12.5, weight: priority == .urgent || priority == .high ? .semibold : .medium))
                    .foregroundStyle(MacBoardFormatters.priorityColor(for: priority))

                Spacer(minLength: 4)

                TimelineView(.periodic(from: .now, by: 30)) { ctx in
                    Text(task.waitingDurationText(now: ctx.date))
                        .font(.system(size: 12.5, weight: .medium).monospacedDigit())
                        .foregroundStyle(MacNativeColors.tertiaryLabel)
                }
            }

            // 中行：任务标题（1 行）+ 等待原因
            Text(task.title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(MacNativeColors.label)
                .lineLimit(1)

            HStack(spacing: 5) {
                Image(systemName: "hourglass")
                    .font(.system(size: 12))
                    .foregroundStyle(MacNativeColors.systemOrange)
                Text(waitingReason)
                    .font(.system(size: 12.5))
                    .foregroundStyle(MacNativeColors.secondaryLabel)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 0)
            }

            // 底行：极简操作区（置顶 · 优先级 ▾ · 取消排队）
            HStack(spacing: 10) {
                if priority != .urgent {
                    Button(action: onPinToTop) {
                        HStack(spacing: 3) {
                            if isMutating {
                                ProgressView()
                                    .controlSize(.small)
                                    .scaleEffect(0.65)
                            } else {
                                Image(systemName: "arrow.up.to.line")
                                    .font(.system(size: 12, weight: .semibold))
                            }
                            Text("置顶")
                                .font(.system(size: 12.5, weight: .medium))
                        }
                        .foregroundStyle(Color.accentColor)
                    }
                    .buttonStyle(.plain)
                    .disabled(isMutating)
                }

                Menu {
                    ForEach(LunaMausBoardPriority.allCases) { option in
                        Button {
                            onChangePriority(option)
                        } label: {
                            if option == priority {
                                Label("\(option.label)（当前）", systemImage: "checkmark")
                            } else {
                                Text("设为「\(option.label)」")
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 2) {
                        Text("优先级")
                            .font(.system(size: 12.5, weight: .medium))
                        Image(systemName: "chevron.down")
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .foregroundStyle(MacNativeColors.secondaryLabel)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .disabled(isMutating)

                Spacer(minLength: 4)

                Button(role: .destructive, action: onRequestCancel) {
                    Text("取消排队")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(MacNativeColors.systemRed)
                }
                .buttonStyle(.plain)
                .disabled(isMutating)
            }
            .padding(.top, 1)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .frame(width: 288, alignment: .leading)
        .background(
            cardShape.fill(MacNativeColors.controlSurface)
                .overlay(cardShape.fill(isHovered ? MacNativeColors.hoverFill(scheme) : Color.clear))
        )
        .clipShape(cardShape)
        .overlay(
            cardShape.strokeBorder(
                priority == .urgent
                    ? MacNativeColors.systemRed.opacity(0.45)
                    : MacNativeColors.separator.opacity(scheme == .dark ? 0.65 : 0.45),
                lineWidth: priority == .urgent ? 0.9 : 0.5
            )
        )
        .onHover { isHovered = $0 }
        .contextMenu {
            if priority != .urgent {
                Button(action: onPinToTop) {
                    Label("置顶为紧急", systemImage: "arrow.up.to.line")
                }
            }
            Menu("调整优先级") {
                ForEach(LunaMausBoardPriority.allCases) { option in
                    Button {
                        onChangePriority(option)
                    } label: {
                        Text(option.label)
                    }
                }
            }
            Divider()
            Button(role: .destructive, action: onRequestCancel) {
                Label("取消排队", systemImage: "trash")
            }
        }
    }
}
#endif
