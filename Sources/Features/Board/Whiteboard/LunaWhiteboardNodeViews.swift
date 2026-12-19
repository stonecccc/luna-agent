import SwiftUI

// MARK: - 白板画布上的活态卡片视图（任务卡 / 协同总卡 / 三色便签 / AI 进度卡）

struct LunaWhiteboardNodeCardView: View {
    let node: JSONCanvasNode
    let boardItem: LunaMausUnifiedBoardItem?
    let collabGroup: LunaBoardCollabGroup?
    let isCompactSemanticZoom: Bool
    let isSelected: Bool
    let isConnectSource: Bool
    let isDragging: Bool
    let onTap: () -> Void
    let onRemoveFromBoard: () -> Void
    let onStartConnect: () -> Void
    let onResumeGroup: ((LunaBoardCollabGroup) -> Void)?

    private var maus = LunaMausBotStore.shared

    var body: some View {
        Group {
            switch node.resolvedKind {
            case .taskCard:
                taskCardBody
            case .collabGroup:
                collabGroupBody
            case .aiProgress:
                aiProgressBody
            case .sticky:
                stickyBody
            }
        }
        .frame(width: max(140, node.width), height: max(84, node.height))
        .overlay(selectionOverlay)
        .scaleEffect(isDragging ? 1.03 : (isSelected ? 1.015 : 1.0))
        .shadow(
            color: isDragging ? LunaColors.accent.opacity(0.22) : (isSelected ? LunaColors.accent.opacity(0.18) : Color.clear),
            radius: isDragging ? 16 : 10,
            y: isDragging ? 8 : 3
        )
        .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .onTapGesture(perform: onTap)
        .contextMenu {
            Button {
                onStartConnect()
            } label: {
                Label("从这里连线", systemImage: "arrow.triangle.branch")
            }
            Divider()
            Button(role: .destructive) {
                onRemoveFromBoard()
            } label: {
                Label(node.resolvedKind == .sticky ? "移除便签" : "移出白板", systemImage: "xmark.circle")
            }
        }
    }

    @ViewBuilder
    private var selectionOverlay: some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        if isConnectSource {
            shape.strokeBorder(LunaColors.warning, style: StrokeStyle(lineWidth: 2.2, dash: [6, 4]))
        } else if isSelected {
            shape.strokeBorder(LunaColors.accent, lineWidth: 2.2)
                .overlay(alignment: .topTrailing) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(.white, LunaColors.accent)
                        .offset(x: 6, y: -6)
                }
        }
    }

    // MARK: - 1. 活态任务卡

    @ViewBuilder
    private var taskCardBody: some View {
        if let item = boardItem {
            let liveBot = item.bot.map { b in maus.bots.first(where: { $0.id == b.id }) ?? b }
            let resolvedThreadId = (item.threadId?.isEmpty == false) ? item.threadId : liveBot?.activeThreadId
            let matchedTask = resolvedThreadId.flatMap { tid in liveBot?.tasks?.first(where: { $0.threadId == tid }) }
            let job = resolvedThreadId.flatMap { maus.jobByThread[$0] }
            let summary = resolvedThreadId.flatMap { maus.boardSummaryByThread[$0] }
            let messages = resolvedThreadId.flatMap { maus.messagesByThread[$0] } ?? []
            let isLiveWorking = (resolvedThreadId.map { !$0.isEmpty && maus.isTaskThreadWorking(matchedTask, threadId: $0, in: liveBot) } ?? false) || item.isWorking
            let snapshot = LunaChatProgressSnapshot.build(
                botName: liveBot?.name ?? "子助手",
                isBusy: isLiveWorking,
                job: job,
                summary: summary,
                task: matchedTask,
                column: item.column,
                messages: messages,
                startedAt: nil
            )
            let isAlert = snapshot.state == .failed || snapshot.state == .stuck || snapshot.state == .blocked
            let isDone = item.column == .done && !isLiveWorking
            let accentTint: Color? = isAlert ? snapshot.state.color : (snapshot.state.isWorking ? LunaColors.accent : nil)

            VStack(alignment: .leading, spacing: isCompactSemanticZoom ? 8 : 7) {
                if isCompactSemanticZoom {
                    // 语义缩放（< 60%）：状态色条 + 一行大标题 + 专员头像
                    HStack(spacing: 8) {
                        Capsule()
                            .fill(isAlert ? snapshot.state.color : (isDone ? LunaColors.success : item.column.tint))
                            .frame(width: 5, height: 34)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(item.title)
                                .font(.body.weight(.bold))
                                .foregroundStyle(LunaColors.primaryText)
                                .lineLimit(2)
                            Text(liveBot?.name ?? item.column.label)
                                .font(.caption)
                                .foregroundStyle(LunaColors.secondaryText)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 4)
                        if let bot = liveBot {
                            LunaMausBotAvatar(bot: bot, size: 28)
                        }
                    }
                    Spacer(minLength: 0)
                } else {
                    HStack(spacing: 6) {
                        if let bot = liveBot {
                            LunaMausBotAvatar(bot: bot, size: 22)
                            Text(bot.name)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(LunaColors.primaryText)
                                .lineLimit(1)
                        } else {
                            Image(systemName: "checklist")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(LunaColors.accent)
                                .frame(width: 22, height: 22)
                                .background(LunaColors.accent.opacity(0.12), in: Circle())
                            Text("未指派")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(LunaColors.secondaryText)
                        }
                        Spacer(minLength: 4)
                        LunaSessionActivityPill(state: snapshot.state)
                    }

                    Text(item.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(LunaColors.primaryText)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)

                    let detailLine = snapshot.focusDetailText.trimmingCharacters(in: .whitespacesAndNewlines)
                    let subLine = detailLine.isEmpty ? item.subtitle : detailLine
                    if !subLine.isEmpty {
                        Text(subLine)
                            .font(.caption)
                            .foregroundStyle(isAlert ? snapshot.state.color : LunaColors.secondaryText)
                            .lineLimit(2)
                    }

                    Spacer(minLength: 0)

                    LunaSessionProgressBar(progress: snapshot.progressRatio, state: snapshot.state)
                }
            }
            .padding(13)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .opacity(isDone ? 0.78 : 1.0)
            .lunaCardSurface(cornerRadius: 18, accentTint: accentTint)
            .overlay {
                if snapshot.state.isWorking {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(LunaColors.accent.opacity(0.45), lineWidth: 1.2)
                }
            }
        } else {
            // 离线或已归档任务兜底卡片
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: "checklist")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(LunaColors.secondaryText)
                    Text("看板任务")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(LunaColors.secondaryText)
                    Spacer()
                }
                Text(cleanFallbackMarkdown(node.text ?? "任务卡片"))
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(LunaColors.primaryText)
                    .lineLimit(4)
                Spacer(minLength: 0)
            }
            .padding(13)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .lunaCardSurface(cornerRadius: 18)
        }
    }

    // MARK: - 2. 活态协同总卡

    @ViewBuilder
    private var collabGroupBody: some View {
        if let group = collabGroup {
            let tone = group.overallTone
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 7) {
                    Image(systemName: tone.icon)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(tone.color)
                        .frame(width: 24, height: 24)
                        .background(tone.color.opacity(0.14), in: Circle())
                    Text(group.title)
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(LunaColors.primaryText)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text("\(group.completedCount)/\(group.totalCount)")
                        .font(.caption.weight(.bold).monospacedDigit())
                        .foregroundStyle(tone.color)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(tone.color.opacity(0.12), in: Capsule())
                }

                if !isCompactSemanticZoom {
                    Text(group.summaryLine)
                        .font(.caption)
                        .foregroundStyle(tone == .interrupted ? tone.color : LunaColors.secondaryText)
                        .lineLimit(2)
                }

                LunaSessionProgressBar(progress: group.progressRatio, state: group.progressState)

                HStack(spacing: 6) {
                    ForEach(group.members.prefix(LunaUIConfigStore.shared.current.board.cardMembersLimit)) { m in
                        HStack(spacing: 3) {
                            Circle()
                                .fill(m.isInterrupted ? LunaColors.danger : m.state.color)
                                .frame(width: 6, height: 6)
                            Text(m.botName)
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(LunaColors.primaryText)
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(LunaColors.tertiaryBackground.opacity(0.75), in: Capsule())
                    }
                    Spacer(minLength: 0)
                    if !group.interruptedItems.isEmpty, let onResumeGroup {
                        Button {
                            onResumeGroup(group)
                        } label: {
                            Label("续跑", systemImage: "play.fill")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(LunaColors.warning, in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(13)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .lunaCardSurface(cornerRadius: 18, accentTint: tone.color)
        } else {
            VStack(alignment: .leading, spacing: 6) {
                Label("多人协作", systemImage: "person.3.sequence.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(LunaColors.accent)
                Text(cleanFallbackMarkdown(node.text ?? "进行中的任务"))
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(LunaColors.primaryText)
                    .lineLimit(4)
                Spacer(minLength: 0)
            }
            .padding(13)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .lunaCardSurface(cornerRadius: 18, accentTint: LunaColors.accent)
        }
    }

    // MARK: - 3. 三色便签卡

    private var stickyBody: some View {
        let tone = node.resolvedStickyTone
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Circle()
                    .fill(tone.dotColor)
                    .frame(width: 8, height: 8)
                Text(tone.label)
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(tone.dotColor)
                Spacer()
                Image(systemName: "note.text")
                    .font(.caption2)
                    .foregroundStyle(LunaColors.tertiaryText)
            }
            Text(node.text?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false ? (node.text ?? "") : "点一下输入想法…")
                .font(isCompactSemanticZoom ? .subheadline.weight(.semibold) : .subheadline)
                .foregroundStyle(LunaColors.primaryText)
                .multilineTextAlignment(.leading)
                .lineLimit(isCompactSemanticZoom ? 3 : 6)
            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(tone.background, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(tone.border.opacity(0.65), lineWidth: 0.9))
        .shadow(color: Color.black.opacity(0.06), radius: 8, y: 3)
    }

    // MARK: - 4. AI 原位活态进度卡

    private var aiProgressBody: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 7) {
                ProgressView()
                    .controlSize(.small)
                    .tint(LunaColors.accent)
                Text("正在执行")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(LunaColors.accent)
                Spacer()
            }
            Text(node.text ?? "正在整理并派单…")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(LunaColors.primaryText)
                .lineLimit(3)
            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(LunaColors.accentSoft, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(LunaColors.accent.opacity(0.55), lineWidth: 1.2))
    }

    private func cleanFallbackMarkdown(_ raw: String) -> String {
        raw.replacingOccurrences(of: "### ", with: "")
            .replacingOccurrences(of: "## ", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
