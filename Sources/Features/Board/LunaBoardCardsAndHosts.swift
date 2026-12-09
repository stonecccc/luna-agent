import SwiftUI

struct LunaBoardTaskCard: View {
    let item: LunaMausUnifiedBoardItem; var isSelectedInSplit = false; var onSendToWhiteboard: (() -> Void)? = nil; let onOpen: () -> Void
    private var maus = LunaMausBotStore.shared

    private var liveBot: LunaMausBot? { item.bot.map { b in maus.bots.first(where: { $0.id == b.id }) ?? b } }
    private var resolvedThreadId: String? { (item.threadId?.isEmpty == false) ? item.threadId : liveBot?.activeThreadId }
    private var matchedTask: LunaMausTask? { resolvedThreadId.flatMap { tid in liveBot?.tasks?.first(where: { $0.threadId == tid }) } }
    private var job: LunaMausJobSnapshot? { resolvedThreadId.flatMap { maus.jobByThread[$0] } }
    private var boardSummary: LunaMausBoardSummary? { resolvedThreadId.flatMap { maus.boardSummaryByThread[$0] } }
    private var messages: [LunaMausMessage] { resolvedThreadId.flatMap { maus.messagesByThread[$0] } ?? [] }
    private var isLiveWorking: Bool { (resolvedThreadId.map { !$0.isEmpty && maus.isTaskThreadWorking(matchedTask, threadId: $0, in: liveBot) } ?? false) || item.isWorking }
    private var snapshot: LunaChatProgressSnapshot { LunaChatProgressSnapshot.build(botName: liveBot?.name ?? "子助手", isBusy: isLiveWorking, job: job, summary: boardSummary, task: matchedTask, column: item.column, messages: messages, startedAt: nil) }
    private var isAlertState: Bool { snapshot.state == .failed || snapshot.state == .stuck || snapshot.state == .blocked }

    private var footerHintText: String {
        switch snapshot.state {
        case .working: return "正在处理中 · 点击查看进展"; case .waitingDelegate: return "等待协同反馈 · 点击查看进展"; case .waitingReview: return "待验收 · 点击查看结果"
        case .failed: return "执行失败 · 点击查看原因"; case .stuck: return "任务卡住 · 点击查看原因"; case .blocked: return "等待确认 · 点击回复继续"
        case .queued: return "排队中 · 点击查看详情"; case .completed: return "已完成 · 点击查看结果"; case .idle, .paused: return "点击查看会话与进展"
        }
    }

    private var displayFocusText: String {
        let d = snapshot.focusDetailText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !d.isEmpty && d != snapshot.state.detailSubtitle { return d }
        let sub = item.subtitle.trimmingCharacters(in: .whitespacesAndNewlines)
        return sub.isEmpty ? d : sub
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 7) {
                Button(action: onOpen) {
                    HStack(spacing: 7) {
                        if let bot = liveBot { LunaMausBotAvatar(bot: bot, size: 24); Text(bot.name).font(LunaTypography.metaSemibold).foregroundStyle(LunaColors.primaryText).lineLimit(1) }
                        else { Image(systemName: "checklist").font(LunaTypography.microSemibold).foregroundStyle(LunaColors.accent).frame(width: 24, height: 24).background(LunaColors.accent.opacity(0.12), in: Circle()); Text("未指派").font(LunaTypography.metaSemibold).foregroundStyle(LunaColors.secondaryText).lineLimit(1) }
                        Spacer(minLength: 4); LunaSessionActivityPill(state: snapshot.state)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain)
                Menu {
                    if let onSendToWhiteboard {
                        Button { onSendToWhiteboard() } label: { Label("放到白板", systemImage: "rectangle.on.rectangle.angled") }
                        Divider()
                    }
                    Section("移动到列") {
                        ForEach(LunaMausBoardColumn.allCases) { targetCol in
                            if targetCol != item.column { Button { Task { await maus.moveBoardItem(item, to: targetCol) } } label: { Label("移到「\(targetCol.label)」", systemImage: targetCol.systemImage) } }
                        }
                    }
                    if let cardId = item.customCardId { Divider(); Button(role: .destructive) { Task { await maus.deleteBoardCard(id: cardId) } } label: { Label("删除卡片", systemImage: "trash") } }
                    else if let tid = item.threadId, !tid.isEmpty { Divider(); Button(role: .destructive) { maus.hideBoardThread(tid) } label: { Label("从看板移除", systemImage: "eye.slash") } }
                } label: { Image(systemName: "ellipsis.circle").font(.body).foregroundStyle(LunaColors.secondaryText).padding(2) }
            }

            Button(action: onOpen) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(item.title).font(LunaTypography.sectionTitle).foregroundStyle(LunaColors.primaryText).lineLimit(2).multilineTextAlignment(.leading)
                    if isAlertState {
                        let tint = snapshot.state.color
                        HStack(alignment: .top, spacing: 6) {
                            Image(systemName: snapshot.state.stoppedIcon).font(LunaTypography.metaSemibold).foregroundStyle(tint)
                            Text(displayFocusText).font(LunaTypography.cardBody).foregroundStyle(tint).lineLimit(2).multilineTextAlignment(.leading)
                        }.padding(.horizontal, 9).padding(.vertical, 6).frame(maxWidth: .infinity, alignment: .leading).background(tint.opacity(0.10), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    } else if snapshot.totalSteps > 0 {
                        let tint = (snapshot.doneSteps == snapshot.totalSteps) ? LunaColors.success : snapshot.state.color
                        HStack(spacing: 6) {
                            Text("\(snapshot.doneSteps)/\(snapshot.totalSteps) 完成 · \(snapshot.percentInt)%").font(LunaTypography.microSemibold.monospacedDigit()).foregroundStyle(tint)
                                .padding(.horizontal, 6).padding(.vertical, 2).background(tint.opacity(0.11), in: Capsule()).fixedSize(horizontal: true, vertical: false)
                            Text(displayFocusText).font(LunaTypography.cardBody).foregroundStyle(LunaColors.secondaryText).lineLimit(1); Spacer(minLength: 0)
                        }
                    } else {
                        HStack(spacing: 6) {
                            Text(snapshot.currentPhaseLabel).font(LunaTypography.microSemibold).foregroundStyle(snapshot.state.color)
                                .padding(.horizontal, 6).padding(.vertical, 2).background(snapshot.state.color.opacity(0.11), in: Capsule()).fixedSize(horizontal: true, vertical: false)
                            Text(displayFocusText).font(LunaTypography.cardBody).foregroundStyle(LunaColors.secondaryText).lineLimit(1); Spacer(minLength: 0)
                            if snapshot.state.isWorking, let startedAt = snapshot.startedAt {
                                TimelineView(.periodic(from: startedAt, by: 1.0)) { ctx in
                                    let e = max(0, Int(ctx.date.timeIntervalSince(startedAt)))
                                    Text(e < 60 ? "\(e)秒" : "\(e / 60)分\(String(format: "%02d", e % 60))秒").font(LunaTypography.microSemibold.monospacedDigit()).foregroundStyle(snapshot.state.color)
                                }
                            }
                        }
                    }
                    LunaSessionProgressBar(progress: snapshot.progressRatio, state: snapshot.state)
                    HStack(spacing: 6) {
                        Text(item.priority.label).font(LunaTypography.microSemibold).foregroundStyle(item.priority.tint).padding(.horizontal, 6).padding(.vertical, 2).background(item.priority.tint.opacity(0.12), in: Capsule())
                        if snapshot.toolCallCount > 0 {
                            HStack(spacing: 2) { Image(systemName: "wrench.and.screwdriver").font(LunaTypography.microSemibold); Text("\(snapshot.toolCallCount)").font(LunaTypography.microMedium.monospacedDigit()) }.foregroundStyle(LunaColors.secondaryText)
                        }
                        Text(footerHintText).font(LunaTypography.meta).foregroundStyle(isAlertState ? snapshot.state.color : LunaColors.secondaryText).lineLimit(1); Spacer(minLength: 4)
                        Text("进入 ›").font(LunaTypography.metaSemibold).foregroundStyle(LunaColors.accent)
                    }
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
        }
        .padding(13).lunaCardSurface(cornerRadius: 15, accentTint: isSelectedInSplit ? LunaColors.accent : (isAlertState || snapshot.state.isWorking ? snapshot.state.color : nil))
        .lunaMacHover(cornerRadius: 12)
        .contextMenu {
            if let onSendToWhiteboard {
                Button { onSendToWhiteboard() } label: { Label("放到白板", systemImage: "rectangle.on.rectangle.angled") }
            }
        }
    }
}

// MARK: - 协同任务组聚合总卡（P0-1 + P0-2）

struct LunaBoardCollabGroupCard: View {
    let group: LunaBoardCollabGroup
    let isExpanded: Bool
    var isSelectedInSplit: Bool = false
    let isResuming: Bool
    let selectedItemId: String?
    let onOpenGroupChat: () -> Void
    let onToggleExpand: () -> Void
    let onSelectItem: (LunaMausUnifiedBoardItem) -> Void
    let onResumeGroup: () -> Void
    var onSendToWhiteboard: (() -> Void)? = nil

    private var maus = LunaMausBotStore.shared

    var body: some View {
        let tone = group.overallTone
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 8) {
                Button(action: onOpenGroupChat) {
                    VStack(alignment: .leading, spacing: 9) {
                        HStack(spacing: 8) {
                            Image(systemName: tone.icon)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(tone.color)
                                .frame(width: 26, height: 26)
                                .background(tone.color.opacity(0.12), in: Circle())

                            VStack(alignment: .leading, spacing: 2) {
                                Text(group.title)
                                    .font(LunaTypography.sectionTitle)
                                    .foregroundStyle(LunaColors.primaryText)
                                    .lineLimit(2)
                                    .multilineTextAlignment(.leading)
                                HStack(spacing: 5) {
                                    Text("\(group.distinctSpecialistCount) 人协作")
                                        .font(LunaTypography.microSemibold)
                                        .foregroundStyle(LunaColors.accent)
                                        .padding(.horizontal, 5.5)
                                        .padding(.vertical, 1)
                                        .background(LunaColors.accent.opacity(0.10), in: Capsule())
                                    Text(group.summaryLine)
                                        .font(LunaTypography.meta)
                                        .foregroundStyle(tone == .interrupted ? tone.color : LunaColors.secondaryText)
                                        .lineLimit(1)
                                        .truncationMode(.tail)
                                }
                            }

                            Spacer(minLength: 4)

                            Text("\(group.completedCount)/\(group.totalCount)")
                                .font(.caption.weight(.bold).monospacedDigit())
                                .foregroundStyle(tone.color)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(tone.color.opacity(0.11), in: Capsule())
                        }

                        LunaSessionProgressBar(progress: group.progressRatio, state: group.progressState)

                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(group.members) { member in
                                    memberStatusChip(member)
                                }
                            }
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Button(action: onToggleExpand) {
                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(LunaColors.secondaryText)
                        .frame(width: 26, height: 26)
                        .background(LunaColors.tertiaryBackground.opacity(0.75), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isExpanded ? "收起专员子任务" : "展开查看专员子任务")
            }

            HStack(spacing: 8) {
                if !group.interruptedItems.isEmpty {
                    Button(action: onResumeGroup) {
                        HStack(spacing: 5) {
                            if isResuming {
                                ProgressView().controlSize(.mini).tint(.white)
                            } else {
                                Image(systemName: "play.fill").font(.caption2.weight(.bold))
                            }
                            Text(isResuming ? "续跑中…" : "一键续跑（\(group.interruptedItems.count)）")
                                .font(.caption.weight(.semibold))
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .background(LunaColors.warning, in: Capsule())
                    }
                    .buttonStyle(LunaTactileButtonStyle(scale: 0.96))
                    .disabled(isResuming)
                }

                Spacer(minLength: 4)

                if let onSendToWhiteboard {
                    Button(action: onSendToWhiteboard) {
                        Label("放到白板", systemImage: "rectangle.on.rectangle.angled")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(LunaColors.secondaryText)
                    }
                    .buttonStyle(.plain)
                }

                Button(action: onOpenGroupChat) {
                    Text("查看进展 ›")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(LunaColors.accent)
                }
                .buttonStyle(.plain)
            }

            if isExpanded {
                Divider().opacity(0.55)
                VStack(spacing: 7) {
                    ForEach(group.members) { member in
                        memberDetailRow(member)
                    }
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(13)
        .lunaCardSurface(
            cornerRadius: 16,
            accentTint: isSelectedInSplit ? LunaColors.accent : ((tone == .interrupted || tone == .working || tone == .attention) ? tone.color : nil)
        )
    }

    private func memberStatusChip(_ member: LunaBoardCollabMemberStatus) -> some View {
        let dotColor: Color = member.isInterrupted ? LunaColors.danger : member.state.color
        let shortStatus: String = {
            if member.isInterrupted { return "已中断" }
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
        return HStack(spacing: 4) {
            Circle().fill(dotColor).frame(width: 6, height: 6)
            Text(member.botName)
                .font(.caption2.weight(.medium))
                .foregroundStyle(LunaColors.primaryText)
                .lineLimit(1)
            Text(shortStatus)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(dotColor)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(dotColor.opacity(0.08), in: Capsule())
        .overlay(Capsule().strokeBorder(dotColor.opacity(0.22), lineWidth: 0.6))
    }

    private func memberDetailRow(_ member: LunaBoardCollabMemberStatus) -> some View {
        let isSelected = selectedItemId == member.item.id
        let liveBot = member.item.bot.map { b in maus.bots.first(where: { $0.id == b.id }) ?? b }
        return Button { onSelectItem(member.item) } label: {
            HStack(spacing: 9) {
                if let bot = liveBot {
                    LunaMausBotAvatar(bot: bot, size: 26)
                } else {
                    Image(systemName: "person.fill")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(LunaColors.accent)
                        .frame(width: 26, height: 26)
                        .background(LunaColors.accent.opacity(0.12), in: Circle())
                }

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text(member.botName)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(LunaColors.primaryText)
                            .lineLimit(1)
                        if member.isInterrupted {
                            Text("中断")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(LunaColors.danger)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(LunaColors.danger.opacity(0.12), in: Capsule())
                        } else if member.isStalled {
                            Text("\(member.silentMinutes)分钟无更新")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(LunaColors.warning)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(LunaColors.warning.opacity(0.12), in: Capsule())
                        }
                    }
                    Text(member.cleanTaskTitle)
                        .font(.caption2)
                        .foregroundStyle(LunaColors.secondaryText)
                        .lineLimit(1)
                    if let reason = member.interruptionReason {
                        Text(reason)
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(LunaColors.danger)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 4)

                LunaSessionActivityPill(state: member.state)
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(LunaColors.tertiaryText)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(isSelected ? LunaColors.accent.opacity(0.10) : LunaColors.tertiaryBackground.opacity(0.55))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(member.isInterrupted ? LunaColors.danger.opacity(0.32) : (isSelected ? LunaColors.accent.opacity(0.45) : LunaColors.separator.opacity(0.35)), lineWidth: 0.7)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - 排队中任务卡片与左滑取消容器

struct LunaQueueSwipeToCancelCard<Content: View>: View {
    private enum SwipeAxis {
        case undecided
        case horizontal
        case vertical
    }

    @Binding var isRevealed: Bool
    let isDisabled: Bool
    let onRequestCancel: () -> Void
    @ViewBuilder let content: () -> Content

    @State private var dragOffsetX: CGFloat = 0
    @State private var swipeAxis: SwipeAxis = .undecided
    private let actionWidth: CGFloat = 88

    private var effectiveOffsetX: CGFloat {
        let base: CGFloat = isRevealed ? -actionWidth : 0
        let raw = base + dragOffsetX
        return min(0, max(-actionWidth - 18, raw))
    }

    var body: some View {
        ZStack(alignment: .trailing) {
            if effectiveOffsetX < -4 {
                Button(role: .destructive) {
                    withAnimation(LunaMotion.snappy) { isRevealed = false }
                    onRequestCancel()
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: "xmark.circle.fill")
                            .font(.subheadline.weight(.semibold))
                        Text("取消排队")
                            .font(.caption2.weight(.semibold))
                    }
                    .foregroundStyle(.white)
                    .frame(width: actionWidth - 6)
                    .frame(maxHeight: .infinity)
                    .background(LunaColors.danger, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(isDisabled)
                .padding(.vertical, 2)
                .accessibilityLabel("取消这项排队任务")
            }

            content()
                .offset(x: effectiveOffsetX)
                .simultaneousGesture(
                    DragGesture(minimumDistance: 16)
                        .onChanged { value in
                            guard !isDisabled else { return }
                            let tx = value.translation.width
                            let ty = value.translation.height
                            if swipeAxis == .undecided {
                                if abs(tx) > abs(ty) * 1.15 && abs(tx) >= 8 {
                                    swipeAxis = .horizontal
                                } else if abs(ty) >= 8 {
                                    swipeAxis = .vertical
                                } else {
                                    return
                                }
                            }
                            guard swipeAxis == .horizontal else { return }
                            dragOffsetX = tx
                        }
                        .onEnded { value in
                            let wasHorizontal = (swipeAxis == .horizontal)
                            swipeAxis = .undecided
                            guard !isDisabled, wasHorizontal else {
                                dragOffsetX = 0
                                return
                            }
                            let tx = value.translation.width
                            let ty = value.translation.height
                            withAnimation(LunaMotion.snappy) {
                                if abs(tx) > abs(ty) * 1.15 {
                                    if tx < -36 {
                                        isRevealed = true
                                    } else if tx > 24 {
                                        isRevealed = false
                                    }
                                }
                                dragOffsetX = 0
                            }
                        }
                )
        }
        .clipped()
    }
}

struct LunaBoardQueuedTaskCard: View {
    let task: LunaTaskQueueItem
    let bot: LunaMausBot?
    let waitingReason: String
    let isMutating: Bool
    let onPinToTop: () -> Void
    let onChangePriority: (LunaMausBoardPriority) -> Void
    let onRequestCancel: () -> Void

    var body: some View {
        let priority = task.resolvedPriority
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 7) {
                if let bot {
                    LunaMausBotAvatar(bot: bot, size: 22)
                    Text(bot.name)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(LunaColors.primaryText)
                        .lineLimit(1)
                } else {
                    Image(systemName: "person.crop.circle.badge.clock")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(LunaColors.warning)
                        .frame(width: 22, height: 22)
                        .background(LunaColors.warning.opacity(0.12), in: Circle())
                    Text("待分配助手")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(LunaColors.secondaryText)
                        .lineLimit(1)
                }

                Text(priority.label)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(priority.tint)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(priority.tint.opacity(0.12), in: Capsule())

                Spacer(minLength: 4)

                TimelineView(.periodic(from: .now, by: 30)) { ctx in
                    HStack(spacing: 3) {
                        Image(systemName: "clock")
                            .font(.caption2.weight(.semibold))
                        Text(task.waitingDurationText(now: ctx.date))
                            .font(.caption2.weight(.medium).monospacedDigit())
                    }
                    .foregroundStyle(LunaColors.secondaryText)
                }
            }

            Text(task.title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(LunaColors.primaryText)
                .lineLimit(2)
                .multilineTextAlignment(.leading)

            HStack(spacing: 6) {
                Image(systemName: "hourglass")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(LunaColors.warning)
                Text(waitingReason)
                    .font(.caption)
                    .foregroundStyle(LunaColors.secondaryText)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 0)
            }

            HStack(spacing: 8) {
                if priority != .urgent {
                    Button(action: onPinToTop) {
                        HStack(spacing: 4) {
                            if isMutating {
                                ProgressView().controlSize(.mini)
                            } else {
                                Image(systemName: "arrow.up.to.line")
                                    .font(.caption2.weight(.bold))
                            }
                            Text("置顶")
                                .font(.caption.weight(.semibold))
                        }
                        .foregroundStyle(LunaColors.accent)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(LunaColors.accent.opacity(0.12), in: Capsule())
                    }
                    .buttonStyle(LunaTactileButtonStyle(scale: 0.96))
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
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.up.arrow.down")
                            .font(.caption2.weight(.semibold))
                        Text("调优先级")
                            .font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(LunaColors.primaryText)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(LunaColors.tertiaryBackground.opacity(0.92), in: Capsule())
                    .overlay(Capsule().strokeBorder(LunaColors.separator.opacity(0.45), lineWidth: 0.5))
                }
                .disabled(isMutating)

                Spacer(minLength: 4)

                Button(role: .destructive, action: onRequestCancel) {
                    HStack(spacing: 3) {
                        Image(systemName: "xmark")
                            .font(.caption2.weight(.semibold))
                        Text("取消排队")
                            .font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(LunaColors.danger)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(LunaColors.danger.opacity(0.10), in: Capsule())
                }
                .buttonStyle(LunaTactileButtonStyle(scale: 0.96))
                .disabled(isMutating)
            }
        }
        .padding(13)
        .lunaCardSurface(cornerRadius: 15, accentTint: priority == .urgent ? LunaColors.danger : LunaColors.warning)
        .contextMenu {
            if priority != .urgent {
                Button { onPinToTop() } label: { Label("置顶为紧急", systemImage: "arrow.up.to.line") }
            }
            Menu("调整优先级") {
                ForEach(LunaMausBoardPriority.allCases) { option in
                    Button { onChangePriority(option) } label: { Text(option.label) }
                }
            }
            Divider()
            Button(role: .destructive) { onRequestCancel() } label: { Label("取消排队", systemImage: "trash") }
        }
    }
}

// MARK: - 看板内嵌视频工坊宿主（与列表 | 白板三项并列切换）

struct LunaBoardVideoStudioHostView: View {
    @Binding var displayMode: LunaBoardDisplayMode
    var hideTopModeSwitch: Bool = false

    private var maus = LunaMausBotStore.shared
    private var videoProjectStore = LunaVideoProjectStore.shared
    private var modeStore = LunaVideoStudioModeStore.shared
    @State private var creativeParams = LunaVideoCreativeParams()

    private var resolvedTarget: (bot: LunaMausBot?, threadId: String) {
        let projectThreadId = videoProjectStore.activeProject?.threadId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !projectThreadId.isEmpty {
            for bot in maus.bots {
                if bot.activeThreadId == projectThreadId {
                    return (bot, projectThreadId)
                }
                if (bot.tasks ?? []).contains(where: { $0.threadId == projectThreadId }) {
                    return (bot, projectThreadId)
                }
            }
        }
        for bot in maus.bots {
            let meta = "\(bot.name) \(bot.title ?? "") \(bot.description ?? "")".lowercased()
            if meta.contains("视频") || meta.contains("video") {
                let tid = !projectThreadId.isEmpty ? projectThreadId : bot.activeThreadId
                return (bot, tid)
            }
        }
        let fallbackBot = maus.primaryBot ?? maus.bots.first
        let fallbackThreadId = !projectThreadId.isEmpty ? projectThreadId : (fallbackBot?.activeThreadId ?? "")
        return (fallbackBot, fallbackThreadId)
    }

    private var executionModeBinding: Binding<LunaVideoExecutionMode> {
        let botId = resolvedTarget.bot?.id ?? "video-studio-default"
        return Binding(
            get: { modeStore.executionMode(for: botId) },
            set: { modeStore.setExecutionMode($0, for: botId) }
        )
    }

    var body: some View {
        let target = resolvedTarget
        let displayName = target.bot?.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
            ? target.bot!.name
            : "视频助手"
        let isBusy = target.bot?.isBusy == true

        LunaVideoStudioCanvasView(
            bot: target.bot,
            threadId: target.threadId,
            botDisplayName: displayName,
            isBusy: isBusy,
            executionMode: executionModeBinding,
            creativeParams: $creativeParams,
            boardDisplayMode: $displayMode,
            hideTopModeSwitch: hideTopModeSwitch,
            onBackToChat: {
                withAnimation(LunaMotion.snappy) {
                    displayMode = .list
                }
            },
            onSendCommand: { text, images, ctx in
                guard let targetBot = target.bot else { return false }
                let tid = target.threadId.isEmpty ? targetBot.activeThreadId : target.threadId
                return await maus.sendMessage(
                    to: targetBot,
                    threadId: tid,
                    text: text,
                    images: images,
                    clientContext: ctx
                )
            }
        )
    }
}
