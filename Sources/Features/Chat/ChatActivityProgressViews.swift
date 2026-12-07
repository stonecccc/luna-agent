import SwiftUI

// MARK: - 全场在途任务条 + 实时动态气泡 + 可折叠完成过程条

public struct LunaGlobalInFlightTask: Identifiable, Hashable {
    public let id: String, bot: LunaMausBot, threadId: String, title: String, phaseLabel: String, isPrimary: Bool
    public let startedAt: Date?, boardItem: LunaMausUnifiedBoardItem?

    public init(bot: LunaMausBot, threadId: String, title: String, phaseLabel: String, isPrimary: Bool, startedAt: Date?, boardItem: LunaMausUnifiedBoardItem?) {
        self.id = "\(bot.id):\(threadId)"; self.bot = bot; self.threadId = threadId; self.title = title
        self.phaseLabel = phaseLabel; self.isPrimary = isPrimary; self.startedAt = startedAt; self.boardItem = boardItem
    }
}

public struct LunaGlobalInFlightTaskBar: View {
    let primaryBotName: String, isPrimaryBusy: Bool, primarySnapshot: LunaChatProgressSnapshot
    let inFlightTasks: [LunaGlobalInFlightTask], hiddenProcessCount: Int
    let onSelectTask: (LunaGlobalInFlightTask) -> Void
    let onInspectHiddenProcess: (() -> Void)?
    @State private var isExpanded = false

    public init(
        primaryBotName: String, isPrimaryBusy: Bool, primarySnapshot: LunaChatProgressSnapshot,
        inFlightTasks: [LunaGlobalInFlightTask], hiddenProcessCount: Int = 0,
        onSelectTask: @escaping (LunaGlobalInFlightTask) -> Void, onInspectHiddenProcess: (() -> Void)? = nil
    ) {
        self.primaryBotName = primaryBotName; self.isPrimaryBusy = isPrimaryBusy; self.primarySnapshot = primarySnapshot
        self.inFlightTasks = inFlightTasks; self.hiddenProcessCount = hiddenProcessCount
        self.onSelectTask = onSelectTask; self.onInspectHiddenProcess = onInspectHiddenProcess
    }

    private var subBotTasks: [LunaGlobalInFlightTask] { inFlightTasks.filter { !$0.isPrimary } }
    private var totalRunningCount: Int { max(inFlightTasks.count, isPrimaryBusy ? 1 : 0) }
    private var capsuleTitle: String {
        (subBotTasks.count >= 2 || (isPrimaryBusy && !subBotTasks.isEmpty)) ? "\(totalRunningCount) 项并行中" : "\(totalRunningCount) 项运行中"
    }

    public var body: some View {
        let accent = isPrimaryBusy ? primarySnapshot.state.color : LunaColors.accent
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                if isPrimaryBusy {
                    HStack(spacing: 7) {
                        Circle().fill(accent).frame(width: 6, height: 6)
                        Text(primarySnapshot.focusDetailText.isEmpty ? "\(primaryBotName) 处理中" : primarySnapshot.focusDetailText)
                            .font(.system(size: 13, weight: .medium)).foregroundStyle(LunaColors.primaryText).lineLimit(1)
                        Spacer(minLength: 6)
                        if let startedAt = primarySnapshot.startedAt {
                            TimelineView(.periodic(from: startedAt, by: 1.0)) { ctx in
                                Text(LunaSessionActivityState.formatElapsed(max(0, Int(ctx.date.timeIntervalSince(startedAt)))))
                                    .font(.system(size: 11.5, weight: .medium, design: .monospaced)).foregroundStyle(LunaColors.accent)
                            }
                        }
                        inFlightCapsuleButton(accent: accent)
                    }
                    if primarySnapshot.totalSteps > 0 || !subBotTasks.isEmpty {
                        HStack(spacing: 8) {
                            if primarySnapshot.totalSteps > 0 {
                                Text("计划进度 \(primarySnapshot.doneSteps)/\(primarySnapshot.totalSteps) · \(primarySnapshot.percentInt)%")
                                    .font(.system(size: 11, weight: .medium, design: .monospaced)).foregroundStyle(LunaColors.secondaryText)
                            } else {
                                Text(primarySnapshot.currentPhaseLabel).font(.caption2).foregroundStyle(LunaColors.secondaryText).lineLimit(1)
                            }
                            Spacer(minLength: 4)
                            if !subBotTasks.isEmpty { Text("含 \(subBotTasks.count) 位同事协同").font(.caption2.weight(.medium)).foregroundStyle(LunaColors.accent) }
                        }
                    }
                } else if let lead = subBotTasks.first {
                    HStack(spacing: 8) {
                        Circle().fill(LunaColors.accent).frame(width: 6, height: 6)
                        Text("后台处理中 · \(lead.bot.name) · \(lead.title)").font(.system(size: 12.5, weight: .medium)).foregroundStyle(LunaColors.primaryText).lineLimit(1)
                        Spacer(minLength: 4)
                        inFlightCapsuleButton(accent: LunaColors.accent)
                    }
                }

                if isExpanded {
                    Rectangle().fill(LunaColors.separator).frame(height: 0.5).padding(.vertical, 2)
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(inFlightTasks) { item in
                            Button {
                                withAnimation(.easeInOut(duration: 0.18)) { isExpanded = false }
                                onSelectTask(item)
                            } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: item.bot.avatarSymbol).font(.system(size: 11, weight: .semibold)).foregroundStyle(LunaColors.accent)
                                        .frame(width: 24, height: 24).background(LunaColors.surfaceElevated, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                                    VStack(alignment: .leading, spacing: 2) {
                                        HStack(spacing: 5) {
                                            Text(item.bot.name).font(.caption.weight(.semibold)).foregroundStyle(LunaColors.primaryText).lineLimit(1)
                                            Text(item.phaseLabel).font(.system(size: 10.5, weight: .medium)).foregroundStyle(LunaColors.accent)
                                                .padding(.horizontal, 6).padding(.vertical, 1.5).background(LunaColors.accentSoft, in: Capsule()).lineLimit(1)
                                        }
                                        Text(item.title).font(.caption2).foregroundStyle(LunaColors.secondaryText).lineLimit(1)
                                    }
                                    Spacer(minLength: 4)
                                    if let startedAt = item.startedAt {
                                        TimelineView(.periodic(from: startedAt, by: 1.0)) { ctx in
                                            Text(LunaSessionActivityState.formatElapsed(max(0, Int(ctx.date.timeIntervalSince(startedAt)))))
                                                .font(.system(size: 11, weight: .medium, design: .monospaced)).foregroundStyle(LunaColors.secondaryText)
                                        }
                                    }
                                    Image(systemName: item.isPrimary ? "checkmark.circle" : "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(LunaColors.tertiaryText)
                                }
                                .padding(.horizontal, 8).padding(.vertical, 6)
                                .background(LunaColors.surfaceRecessed, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            }.buttonStyle(.plain)
                        }

                        if hiddenProcessCount > 0, let onInspectHiddenProcess {
                            Button(action: onInspectHiddenProcess) {
                                HStack(spacing: 5) {
                                    Image(systemName: "text.magnifyingglass").font(.caption2)
                                    Text("查看已收起的 \(hiddenProcessCount) 条思考与过程记录").font(.caption2.weight(.medium))
                                    Spacer()
                                    Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold))
                                }.foregroundStyle(LunaColors.secondaryText).padding(.horizontal, 8).padding(.vertical, 5)
                            }.buttonStyle(.plain)
                        }
                    }.transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 9)

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Rectangle().fill(LunaColors.separator)
                    Rectangle().fill(LunaColors.accent).frame(width: max(geo.size.width * CGFloat(max(primarySnapshot.progressRatio, 0.18)), 24))
                }
            }.frame(height: 2)
        }
        .background(LunaColors.surfacePrimary, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(LunaColors.rimTop, lineWidth: 0.5))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .animation(LunaMotion.spring, value: isExpanded)
    }

    private func inFlightCapsuleButton(accent: Color) -> some View {
        Button { withAnimation(.easeInOut(duration: 0.2)) { isExpanded.toggle() } } label: {
            HStack(spacing: 4) {
                ProgressView().controlSize(.mini).tint(accent)
                Text(capsuleTitle).font(.caption2.weight(.semibold)).foregroundStyle(LunaColors.primaryText).lineLimit(1)
                Image(systemName: isExpanded ? "chevron.up" : "chevron.down").font(.system(size: 8.5, weight: .bold)).foregroundStyle(LunaColors.secondaryText)
            }
            .padding(.horizontal, 9).padding(.vertical, 4)
            .background(LunaColors.tertiaryBackground.opacity(0.92), in: Capsule())
            .overlay(Capsule().strokeBorder(accent.opacity(0.36), lineWidth: 0.5))
        }.buttonStyle(LunaTactileButtonStyle(scale: 0.95))
    }
}

public struct LunaLiveActivityBubble: View {
    let botName: String, activity: LunaLiveTurnActivity
    let primaryAvatarState: BotAvatarState?
    let onRetry: (() -> Void)?, onDismissError: (() -> Void)?
    @State private var pulseOpaque = true

    public init(botName: String, activity: LunaLiveTurnActivity, primaryAvatarState: BotAvatarState? = nil, onRetry: (() -> Void)? = nil, onDismissError: (() -> Void)? = nil) {
        self.botName = botName; self.activity = activity; self.primaryAvatarState = primaryAvatarState; self.onRetry = onRetry; self.onDismissError = onDismissError
    }

    public var body: some View {
        HStack(alignment: .top, spacing: 8) {
            if let avatarState = primaryAvatarState, !activity.isFailed {
                LunaLivePrimaryBotAvatar(overrideState: avatarState, size: 32)
                    .padding(.top, 2)
            }
            VStack(alignment: .leading, spacing: 8) {
                if case .failed(let reason) = activity.phase {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.circle.fill").font(.subheadline).foregroundStyle(LunaColors.danger)
                        Text("\(botName) · 发送未成功").font(.subheadline.weight(.semibold)).foregroundStyle(LunaColors.primaryText)
                    }
                    Text(reason).font(.caption).foregroundStyle(LunaColors.secondaryText).fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 10) {
                        if let onRetry {
                            Button(action: onRetry) {
                                Label("重新发送", systemImage: "arrow.clockwise").font(.caption.weight(.semibold)).foregroundStyle(.white)
                                    .padding(.horizontal, 12).padding(.vertical, 6).background(LunaColors.accent, in: Capsule())
                            }.buttonStyle(.plain)
                        }
                        if let onDismissError {
                            Button("收起", action: onDismissError).font(.caption.weight(.medium)).foregroundStyle(LunaColors.secondaryText).buttonStyle(.plain)
                        }
                    }
                } else {
                    HStack(spacing: 7) {
                        Circle().fill(LunaColors.accent).frame(width: 7, height: 7).opacity(pulseOpaque ? 1 : 0.3)
                            .animation(.easeInOut(duration: 0.95).repeatForever(autoreverses: true), value: pulseOpaque)
                        Text("\(botName) · \(activity.currentStatusText)").font(.subheadline.weight(.medium)).foregroundStyle(LunaColors.primaryText).lineLimit(2)
                        Spacer(minLength: 6)
                        TimelineView(.periodic(from: activity.startedAt, by: 1.0)) { ctx in
                            Text(LunaSessionActivityState.formatElapsed(max(0, Int(ctx.date.timeIntervalSince(activity.startedAt)))))
                                .font(.caption2.weight(.medium).monospacedDigit()).foregroundStyle(LunaColors.secondaryText)
                        }
                    }
                    let recent = Array(activity.steps.suffix(4))
                    if !recent.isEmpty {
                        VStack(alignment: .leading, spacing: 5) {
                            ForEach(recent) { step in
                                HStack(alignment: .center, spacing: 6) {
                                    if step.isFailed {
                                        Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 10, weight: .semibold)).foregroundStyle(LunaColors.danger).frame(width: 13)
                                    } else if step.isDone {
                                        Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(LunaColors.success).frame(width: 13)
                                    } else {
                                        ProgressView().controlSize(.mini).tint(LunaColors.accent).scaleEffect(0.75).frame(width: 13, height: 13)
                                    }
                                    Text(step.displayLine).font(.caption).fontWeight(step.isDone ? .regular : .medium)
                                        .foregroundStyle(step.isFailed ? LunaColors.danger : (step.isDone ? LunaColors.secondaryText : LunaColors.primaryText))
                                        .lineLimit(1).truncationMode(.tail)
                                }
                            }
                        }.padding(.top, 2)
                    }
                }
            }
            .padding(.horizontal, 13).padding(.vertical, 10)
            .background(activity.isFailed ? LunaColors.danger.opacity(0.08) : LunaColors.secondaryBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(activity.isFailed ? LunaColors.danger.opacity(0.3) : LunaColors.separator.opacity(0.45), lineWidth: 0.75))
            .onAppear { pulseOpaque = false }
            Spacer(minLength: 40)
        }
    }
}

public struct LunaCompletedProcessStrip: View {
    let record: LunaCompletedProcessRecord, isExpanded: Bool, onToggle: () -> Void
    public init(record: LunaCompletedProcessRecord, isExpanded: Bool, onToggle: @escaping () -> Void) {
        self.record = record; self.isExpanded = isExpanded; self.onToggle = onToggle
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button(action: onToggle) {
                HStack(spacing: 5) {
                    Image(systemName: "checkmark.circle.fill").font(.system(size: 11, weight: .semibold)).foregroundStyle(LunaColors.success)
                    Text(record.summaryLabel).font(.caption2.weight(.medium)).foregroundStyle(LunaColors.secondaryText).lineLimit(1)
                    Image(systemName: isExpanded ? "chevron.up" : "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(LunaColors.secondaryText.opacity(0.8))
                }
                .padding(.horizontal, 9).padding(.vertical, 4).background(LunaColors.secondaryBackground.opacity(0.85), in: Capsule())
            }.buttonStyle(.plain)

            if isExpanded {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(record.steps) { step in
                        HStack(alignment: .center, spacing: 6) {
                            Image(systemName: step.isFailed ? "exclamationmark.triangle.fill" : "checkmark").font(.system(size: 10, weight: .bold))
                                .foregroundStyle(step.isFailed ? LunaColors.danger : LunaColors.success).frame(width: 12)
                            Text(step.displayLine).font(.caption2).foregroundStyle(step.isFailed ? LunaColors.danger : LunaColors.primaryText).lineLimit(2)
                        }
                    }
                    if !record.changedFiles.isEmpty {
                        HStack(alignment: .top, spacing: 6) {
                            Image(systemName: "doc.text").font(.system(size: 10, weight: .semibold)).foregroundStyle(LunaColors.secondaryText).frame(width: 12)
                            Text("改动文件：\(record.changedFiles.map { ($0 as NSString).lastPathComponent }.joined(separator: "、"))")
                                .font(.caption2).foregroundStyle(LunaColors.secondaryText).lineLimit(2)
                        }
                    }
                }
                .padding(.horizontal, 10).padding(.vertical, 8)
                .background(LunaColors.secondaryBackground.opacity(0.65), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }
}
