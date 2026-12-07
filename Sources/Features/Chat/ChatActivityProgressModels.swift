import SwiftUI

// MARK: - Multica 风格会话活动状态机（适配 OpenMausBot）

public enum LunaSessionActivityState: Equatable, Hashable, Sendable {
    case working, waitingDelegate, waitingReview, failed, stuck, blocked, idle, queued, paused, completed

    public var isWorking: Bool { self == .working }
    public var isInProgressLike: Bool { self == .working || self == .waitingDelegate }

    public var color: Color {
        switch self {
        case .working: return LunaColors.accent
        case .waitingDelegate: return .indigo
        case .waitingReview, .stuck: return LunaColors.warning
        case .failed, .blocked: return LunaColors.danger
        case .idle, .queued, .paused: return LunaColors.secondaryText
        case .completed: return LunaColors.success
        }
    }

    public var shortLabel: String {
        switch self {
        case .working: return "工作中"; case .waitingDelegate: return "等待协同"; case .waitingReview: return "待验收"
        case .failed: return "执行失败"; case .stuck: return "任务卡住"; case .blocked: return "等待回复"
        case .idle: return "在线待命"; case .queued: return "排队中"; case .paused: return "已暂缓"; case .completed: return "已完成"
        }
    }

    public var detailSubtitle: String {
        switch self {
        case .working: return "正在实时推进任务，界面会自动同步最新进展"
        case .waitingDelegate: return "已交给子助手处理，完成后会自动回报并继续收尾"
        case .waitingReview: return "本轮工作已停下，等待你查看结果并验收"
        case .failed: return "本次执行失败，请查看失败原因或重新发送指令"
        case .stuck: return "任务排队或运行异常卡住，可重试或打断"
        case .blocked: return "需要你补充信息或拍板后继续推进"
        case .idle: return "本轮执行已结束，发消息即可随时继续"
        case .queued: return "已进入执行队列，等待助手接单"
        case .paused: return "当前处于暂缓状态，随时可以恢复继续"
        case .completed: return "任务已顺利完成"
        }
    }

    public var stoppedIcon: String {
        switch self {
        case .working: return "bolt.fill"; case .waitingDelegate: return "person.2.wave.2"; case .waitingReview: return "checkmark.seal.fill"
        case .failed: return "xmark.octagon.fill"; case .stuck: return "exclamationmark.triangle.fill"; case .blocked: return "exclamationmark.octagon.fill"
        case .idle: return "checkmark.circle"; case .queued: return "clock.fill"; case .paused: return "pause.circle.fill"; case .completed: return "checkmark.circle.fill"
        }
    }

    static func formatElapsed(_ seconds: Int) -> String {
        seconds < 60 ? "\(seconds)秒" : String(format: "%d分%02d秒", seconds / 60, seconds % 60)
    }

    public static func resolve(
        isBusy: Bool,
        job: LunaMausJobSnapshot?,
        task: LunaMausTask? = nil,
        column: LunaMausBoardColumn? = nil,
        isAwaitingUserOverride: Bool? = nil,
        forceCompletedWhenIdle: Bool = false
    ) -> LunaSessionActivityState {
        let js = (job?.state ?? "").lowercased(), act = (job?.conversation?.activity ?? "").lowercased(), handoff = (task?.handoffState ?? "").lowercased()
        if js == "failed" || js == "error" || ((job?.counts?.failed ?? 0) > 0 && !isBusy) { return .failed }
        if js == "stuck" || job?.isInterrupted == true || task?.isTaskInterrupted == true { return .stuck }
        let awaitingUser = isAwaitingUserOverride ?? (job?.isAwaitingUserConfirmation == true || task?.isAwaitingUserConfirmation == true)
        if awaitingUser { return .blocked }
        if (job?.counts?.waiting ?? 0) > 0 || handoff.contains("wait") || handoff.contains("delegat") { return .waitingDelegate }
        if task?.isTaskQueuedOnly == true && !isBusy && job?.isActive != true { return .queued }
        if isBusy || job?.isActive == true || task?.isTaskWorking == true || (job?.counts?.running ?? 0) > 0 || ["thinking", "running", "working"].contains(act) { return .working }
        if (job?.counts?.queued ?? 0) > 0 || js == "queued" { return .queued }
        if column == .done || forceCompletedWhenIdle { return .completed }
        if column == .inReview { return .waitingReview }
        return column == .inProgress ? .waitingReview : .idle
    }
}

// MARK: - 进度信息快照

public struct LunaChatProgressSnapshot: Equatable, Hashable, Sendable {
    private static let stepPrefixRegex = try? NSRegularExpression(pattern: #"^(\[[xX ]\]|✓|○)\s*"#)

    public let state: LunaSessionActivityState, doneSteps: Int, totalSteps: Int
    public let currentPhaseLabel: String, focusDetailText: String, activeToolName: String?
    public let toolCallCount: Int, runningCount: Int, queuedCount: Int, startedAt: Date?

    public var progressRatio: Double {
        if totalSteps > 0 { return min(max(Double(doneSteps) / Double(totalSteps), 0), 1) }
        switch state { case .completed: return 1; case .working: return 0.38; case .waitingDelegate: return 0.28; case .waitingReview: return 0.85; case .queued: return 0.14; default: return 0 }
    }
    public var percentInt: Int { Int((progressRatio * 100.0).rounded()) }
    public var shouldShowProgressStrip: Bool {
        state.isInProgressLike || [.queued, .failed, .blocked].contains(state) || totalSteps > 0 || toolCallCount > 0
    }

    /// 零消息扫描的轻量占位快照，用于详情页首帧 push 转场瞬间渲染，避免主线程卡顿
    public static func lightweightPlaceholder(
        isWorking: Bool,
        column: LunaMausBoardColumn?,
        title: String = "",
        startedAt: Date? = nil
    ) -> LunaChatProgressSnapshot {
        let state: LunaSessionActivityState = {
            if isWorking { return .working }
            switch column {
            case .done: return .completed
            case .inReview, .inProgress: return .waitingReview
            default: return .idle
            }
        }()
        let phaseLabel = isWorking ? "正在处理中…" : (state == .completed ? "任务已完成" : state.shortLabel)
        let focus = title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? state.detailSubtitle : title
        return .init(
            state: state,
            doneSteps: 0,
            totalSteps: 0,
            currentPhaseLabel: phaseLabel,
            focusDetailText: focus,
            activeToolName: nil,
            toolCallCount: 0,
            runningCount: isWorking ? 1 : 0,
            queuedCount: 0,
            startedAt: startedAt
        )
    }

    @MainActor
    public static func build(
        botName: String, isBusy: Bool, job: LunaMausJobSnapshot?, summary: LunaMausBoardSummary?,
        task: LunaMausTask? = nil, column: LunaMausBoardColumn? = nil, messages: [LunaMausMessage] = [],
        startedAt: Date? = nil, hiddenProcessSummary: String? = nil
    ) -> LunaChatProgressSnapshot {
        let widgetStates = LunaLatestRoundInteractionResolver.extractWidgetLocalStates(from: messages)
        return buildDetached(
            botName: botName,
            isBusy: isBusy,
            job: job,
            summary: summary,
            task: task,
            column: column,
            messages: messages,
            startedAt: startedAt,
            hiddenProcessSummary: hiddenProcessSummary,
            widgetLocalStates: widgetStates
        )
    }

    /// 非 MainActor 纯计算入口：支持在后台线程复用已算好的 interactionEval，避免重复扫描 200 条消息
    public static func buildDetached(
        botName: String,
        isBusy: Bool,
        job: LunaMausJobSnapshot?,
        summary: LunaMausBoardSummary?,
        task: LunaMausTask? = nil,
        column: LunaMausBoardColumn? = nil,
        messages: [LunaMausMessage] = [],
        startedAt: Date? = nil,
        hiddenProcessSummary: String? = nil,
        precomputedInteractionEval: LunaLatestRoundInteractionResolver.Evaluation? = nil,
        widgetLocalStates: [String: LunaWidgetLocalStateSnapshot] = [:]
    ) -> LunaChatProgressSnapshot {
        var doneSteps = 0, totalSteps = 0, activePlanTitle: String? = nil

        let structuredPlan = summary?.plan ?? task?.plan ?? []
        if !structuredPlan.isEmpty {
            totalSteps = structuredPlan.count
            doneSteps = structuredPlan.filter(\.isDone).count
            activePlanTitle = structuredPlan.first { !$0.isDone }?.title ?? structuredPlan.last?.title
        } else {
            let rawSteps = summary?.planSteps ?? task?.planSteps ?? []
            totalSteps = rawSteps.count
            for raw in rawSteps {
                let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                if t.hasPrefix("[x]") || t.hasPrefix("[X]") || t.hasPrefix("✓") { doneSteps += 1 }
                else if activePlanTitle == nil {
                    activePlanTitle = stepPrefixRegex.map { $0.stringByReplacingMatches(in: t, range: NSRange(t.startIndex..<t.endIndex, in: t), withTemplate: "") } ?? t
                }
            }
        }

        let serverClaimsAwaiting = job?.isAwaitingUserConfirmation == true || task?.isAwaitingUserConfirmation == true
        let interactionEval = precomputedInteractionEval ?? LunaLatestRoundInteractionResolver.evaluate(
            messages: messages,
            widgetLocalStates: widgetLocalStates,
            serverClaimsAwaitingUser: serverClaimsAwaiting,
            isArchivedOrClosed: task?.isArchivedOrClosed == true,
            isBusy: isBusy,
            doneSteps: doneSteps,
            totalSteps: totalSteps,
            isDoneColumn: column == .done
        )
        let forceCompleted = interactionEval.clearedStaleServerAwaiting && (
            (totalSteps > 0 && doneSteps >= totalSteps) || column == .done
        )
        let state = LunaSessionActivityState.resolve(
            isBusy: isBusy,
            job: job,
            task: task,
            column: column,
            isAwaitingUserOverride: interactionEval.isAwaitingUserReply,
            forceCompletedWhenIdle: forceCompleted
        )

        let toolSteps = (summary?.toolSteps ?? task?.toolSteps ?? []).filter { step in
            let s = step.summary?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let n = step.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return !(!s.isEmpty && LunaWorkNoiseFilter.isInternalDispatchNoise(s)) && !(s.isEmpty && LunaWorkNoiseFilter.isInternalDispatchNoise(n))
        }
        let activeToolName = toolSteps.last?.name?.trimmingCharacters(in: .whitespacesAndNewlines)
        let latestToolSummary = LunaWorkNoiseFilter.cleanDisplayText(toolSteps.last?.summary)
        let thinkingLine = [summary?.thinkingSummary, summary?.thinking, task?.thinkingSummary, task?.thinking]
            .compactMap(LunaWorkNoiseFilter.cleanDisplayText).first?
            .components(separatedBy: .newlines).compactMap(LunaWorkNoiseFilter.cleanDisplayText).first

        let rawAct = (job?.conversation?.activity ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let phaseLabel: String = {
            if state.isWorking {
                if let tool = activeToolName, !tool.isEmpty { return LunaFriendlyActionTranslator.translateToolName(tool) }
                if !rawAct.isEmpty && rawAct.lowercased() != "idle" { return LunaFriendlyActionTranslator.translateActivity(rawAct) }
                return totalSteps > 0 ? "第 \(min(doneSteps + 1, totalSteps))/\(totalSteps) 步" : "正在处理中…"
            }
            switch state {
            case .waitingDelegate: return "等待同事回报"; case .queued: return "排队等待处理"
            case .failed: return "执行失败"; case .blocked: return "等待你的回复"; case .completed: return "任务已完成"
            default: return totalSteps > 0 ? "\(doneSteps)/\(totalSteps) 已完成" : state.shortLabel
            }
        }()

        let focusDetail: String = {
            if state.isWorking {
                if let tool = activeToolName, !tool.isEmpty {
                    let step = LunaFriendlyActionTranslator.makeFriendlyStep(toolName: tool, summary: latestToolSummary)
                    return "正在\(LunaLiveActivityStep(title: step.title, detail: step.detail).displayLine)…"
                }
                if let s = LunaFriendlyActionTranslator.cleanShortTarget(latestToolSummary), !s.isEmpty { return "正在\(s)…" }
                if let p = activePlanTitle.flatMap({ LunaFriendlyActionTranslator.sanitizeProcessText($0) }), !p.isEmpty { return "当前步骤：\(p)" }
                for cand in [thinkingLine, hiddenProcessSummary, job?.reason] {
                    if let s = cand.flatMap({ LunaFriendlyActionTranslator.sanitizeProcessText($0) }), !s.isEmpty { return s }
                }
                return job?.statusText ?? "收到，正在处理…"
            }
            if state == .failed { return LunaFriendlyActionTranslator.translateErrorMessage(job?.reason, fallback: "本轮执行遇到异常，可查看下方回复或直接重试。") }
            if state == .stuck {
                if job?.isInterrupted == true || task?.isTaskInterrupted == true {
                    return "任务因服务重启或异常暂停，可一键从断点续跑。"
                }
                return LunaFriendlyActionTranslator.translateErrorMessage(job?.reason, fallback: "任务暂时停住，可点击继续或重试。")
            }
            if let p = activePlanTitle, !p.isEmpty {
                if doneSteps == totalSteps && totalSteps > 0 { return "全部计划步骤已完成" }
                if let safe = LunaFriendlyActionTranslator.sanitizeProcessText(p), !safe.isEmpty { return "下一步：\(safe)" }
            }
            if let lastA = messages.last(where: { !$0.isUser && !$0.displayText.isEmpty }) {
                let cleaned = LunaWorkNoiseFilter.cleanAssistantDisplayText(lastA.displayText, isStreaming: lastA.id.hasPrefix("stream-"), allowPureEnglish: false)
                if let line = cleaned.components(separatedBy: .newlines).map({ $0.trimmingCharacters(in: .whitespacesAndNewlines) }).first(where: { !$0.isEmpty }),
                   let safe = LunaFriendlyActionTranslator.sanitizeProcessText(line), !safe.isEmpty {
                    return String(safe.prefix(64))
                }
            }
            return state.detailSubtitle
        }()

        let resolvedStart = startedAt ?? (state.isWorking ? messages.last(where: \.isUser)?.createdDate : nil)
        return .init(
            state: state, doneSteps: doneSteps, totalSteps: totalSteps, currentPhaseLabel: phaseLabel,
            focusDetailText: focusDetail, activeToolName: activeToolName, toolCallCount: toolSteps.count,
            runningCount: job?.counts?.running ?? 0, queuedCount: job?.counts?.queued ?? 0, startedAt: resolvedStart
        )
    }
}

// MARK: - 共享静稳状态胶囊 / 轮次徽章 / 进度条 / 顶部横条 / 监控卡片

public struct LunaSessionActivityPill: View {
    let state: LunaSessionActivityState
    public init(state: LunaSessionActivityState) { self.state = state }

    public var body: some View {
        HStack(spacing: 5) {
            if state.isWorking { ProgressView().controlSize(.mini).tint(state.color) }
            else if state == .waitingDelegate { Circle().fill(state.color).frame(width: 6, height: 6) }
            else { Image(systemName: state.stoppedIcon).font(.system(size: 11, weight: .semibold)).foregroundStyle(state.color) }
            Text(state.shortLabel).font(.caption2.weight(.semibold)).foregroundStyle(state.color)
        }
        .padding(.horizontal, 8).padding(.vertical, 4)
        .background(state.color.opacity(0.08), in: Capsule())
        .overlay(Capsule().stroke(state.color.opacity(0.22), lineWidth: 0.75))
    }
}

public struct LunaRoundWorkingBadge: View {
    let label: String
    var startedAt: Date? = nil
    public init(label: String, startedAt: Date? = nil) { self.label = label; self.startedAt = startedAt }

    public var body: some View {
        HStack(spacing: 5) {
            ProgressView().controlSize(.mini).tint(LunaColors.accent)
            Text(label).font(.caption2.weight(.medium)).foregroundStyle(LunaColors.primaryText).lineLimit(1)
            if let startedAt {
                Text("·").font(.caption2).foregroundStyle(LunaColors.secondaryText)
                TimelineView(.periodic(from: startedAt, by: 1.0)) { ctx in
                    Text(LunaSessionActivityState.formatElapsed(max(0, Int(ctx.date.timeIntervalSince(startedAt)))))
                        .font(.caption2.weight(.medium).monospacedDigit()).foregroundStyle(LunaColors.secondaryText)
                }
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 3.5)
        .background(LunaColors.background.opacity(0.8), in: Capsule())
        .overlay(Capsule().stroke(LunaColors.separator.opacity(0.55), lineWidth: 0.75))
        .accessibilityLabel(label)
    }
}

public struct LunaSessionProgressBar: View {
    let progress: Double, state: LunaSessionActivityState
    public init(progress: Double, state: LunaSessionActivityState) { self.progress = progress; self.state = state }

    public var body: some View {
        GeometryReader { geo in
            let ratio = state == .completed ? 1.0 : min(max(progress, state.isInProgressLike ? 0.16 : 0.08), 1.0)
            ZStack(alignment: .leading) {
                Capsule().fill(LunaColors.separator.opacity(0.38))
                Capsule().fill(state.color.opacity(0.85)).frame(width: geo.size.width * ratio)
                    .animation(.easeInOut(duration: 0.25), value: progress).animation(.easeInOut(duration: 0.25), value: state)
            }
        }.frame(height: 5)
    }
}

public struct LunaChatProgressBanner: View {
    let snapshot: LunaChatProgressSnapshot
    public init(snapshot: LunaChatProgressSnapshot) { self.snapshot = snapshot }

    public var body: some View {
        let badgeColor = (snapshot.totalSteps > 0 && snapshot.doneSteps == snapshot.totalSteps) ? LunaColors.success : snapshot.state.color
        let badgeTitle = snapshot.totalSteps > 0 ? "\(snapshot.doneSteps)/\(snapshot.totalSteps) 完成 · \(snapshot.percentInt)%" : snapshot.currentPhaseLabel
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(badgeTitle).font(.caption2.weight(.semibold).monospacedDigit()).foregroundStyle(badgeColor)
                    .padding(.horizontal, 7).padding(.vertical, 2).background(badgeColor.opacity(0.12), in: Capsule())
                    .lineLimit(1).fixedSize(horizontal: true, vertical: false)
                Text(snapshot.focusDetailText).font(.caption2).foregroundStyle(LunaColors.secondaryText).lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 4)
                if snapshot.toolCallCount > 0 {
                    Label("\(snapshot.toolCallCount)", systemImage: "wrench.and.screwdriver").font(.caption2.weight(.medium).monospacedDigit()).foregroundStyle(LunaColors.secondaryText)
                }
                if snapshot.state.isWorking, let startedAt = snapshot.startedAt {
                    TimelineView(.periodic(from: startedAt, by: 1.0)) { ctx in
                        Text(LunaSessionActivityState.formatElapsed(max(0, Int(ctx.date.timeIntervalSince(startedAt)))))
                            .font(.caption2.weight(.semibold).monospacedDigit()).foregroundStyle(snapshot.state.color)
                    }
                }
            }
            LunaSessionProgressBar(progress: snapshot.progressRatio, state: snapshot.state)
        }
        .padding(.horizontal, 14).padding(.vertical, 8).background(LunaColors.secondaryBackground.opacity(0.5))
    }
}

public struct LunaChatWorkingMonitorCard: View {
    let botName: String, snapshot: LunaChatProgressSnapshot
    public init(botName: String, snapshot: LunaChatProgressSnapshot) { self.botName = botName; self.snapshot = snapshot }

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 7) {
                Circle().fill(snapshot.state.color).frame(width: 6, height: 6)
                Text(botName).font(.caption.weight(.semibold)).foregroundStyle(LunaColors.primaryText).lineLimit(1)
                Spacer(minLength: 4)
                LunaRoundWorkingBadge(label: snapshot.currentPhaseLabel, startedAt: snapshot.startedAt)
            }
            Text(snapshot.focusDetailText).font(.caption).foregroundStyle(LunaColors.secondaryText).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            LunaSessionProgressBar(progress: snapshot.progressRatio, state: snapshot.state)
            HStack(spacing: 8) {
                Text(snapshot.totalSteps > 0 ? "计划进度 \(snapshot.doneSteps)/\(snapshot.totalSteps) · \(snapshot.percentInt)%" : "同步中，完成后自动展示结果")
                    .font(.caption2.weight(.medium).monospacedDigit()).foregroundStyle(LunaColors.secondaryText)
                Spacer(minLength: 4)
                if snapshot.runningCount > 0 {
                    Text("\(snapshot.runningCount) 项运行").font(.caption2.weight(.medium).monospacedDigit()).foregroundStyle(LunaColors.secondaryText)
                } else if snapshot.toolCallCount > 0 {
                    Text("已调用 \(snapshot.toolCallCount) 步工具").font(.caption2.weight(.medium).monospacedDigit()).foregroundStyle(LunaColors.secondaryText)
                }
            }
        }
        .padding(.horizontal, 13).padding(.vertical, 10)
        .background(LunaColors.secondaryBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(LunaColors.separator.opacity(0.55), lineWidth: 1))
    }
}
