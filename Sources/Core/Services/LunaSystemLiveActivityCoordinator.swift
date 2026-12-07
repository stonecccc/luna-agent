import Foundation
#if os(iOS) && canImport(ActivityKit)
import ActivityKit
#endif

// MARK: - 灵动岛状态决策与节流纯函数核心（跨平台可单测，零 UI 依赖）

// BEGIN_LIVE_ACTIVITY_CORE
public struct LunaLiveActivityCandidate: Equatable, Sendable {
    public let botId: String
    public let botName: String
    public let threadId: String
    public let taskTitle: String
    public let isPrimary: Bool
    public let isCurrentFocusedThread: Bool
    public let phase: LunaLiveActivityPhase
    public let statusText: String
    public let stepCount: Int
    public let startedAt: Date

    public init(
        botId: String,
        botName: String,
        threadId: String,
        taskTitle: String,
        isPrimary: Bool,
        isCurrentFocusedThread: Bool = false,
        phase: LunaLiveActivityPhase,
        statusText: String,
        stepCount: Int = 0,
        startedAt: Date
    ) {
        self.botId = botId
        self.botName = botName
        self.threadId = threadId
        self.taskTitle = taskTitle
        self.isPrimary = isPrimary
        self.isCurrentFocusedThread = isCurrentFocusedThread
        self.phase = phase
        self.statusText = statusText
        self.stepCount = max(0, stepCount)
        self.startedAt = startedAt
    }
}

public struct LunaLiveActivitySnapshot: Equatable, Sendable {
    public let botId: String
    public let botName: String
    public let threadId: String
    public let taskTitle: String
    public let isPrimary: Bool
    public let phase: LunaLiveActivityPhase
    public let statusText: String
    public let stepCount: Int
    public let progress: Double
    public let activeTaskCount: Int
    public let startedAt: Date
    public let finishedElapsedSeconds: Int?

    public init(
        botId: String,
        botName: String,
        threadId: String,
        taskTitle: String,
        isPrimary: Bool,
        phase: LunaLiveActivityPhase,
        statusText: String,
        stepCount: Int,
        progress: Double,
        activeTaskCount: Int,
        startedAt: Date,
        finishedElapsedSeconds: Int? = nil
    ) {
        self.botId = botId
        self.botName = botName
        self.threadId = threadId
        self.taskTitle = taskTitle
        self.isPrimary = isPrimary
        self.phase = phase
        self.statusText = statusText
        self.stepCount = max(0, stepCount)
        self.progress = min(max(progress, 0.0), 1.0)
        self.activeTaskCount = max(1, activeTaskCount)
        self.startedAt = startedAt
        self.finishedElapsedSeconds = finishedElapsedSeconds
    }
}

public enum LunaLiveActivityThrottleAction: Equatable, Sendable {
    case skipDuplicate
    case emitImmediately
    case deferUntil(delaySeconds: TimeInterval)
}

public enum LunaLiveActivityDecisionEngine {
    public static let minUpdateIntervalSeconds: TimeInterval = 1.5
    public static let completedDismissDelaySeconds: TimeInterval = 6.0
    public static let failedDismissDelaySeconds: TimeInterval = 8.0
    public static let cancelledDismissDelaySeconds: TimeInterval = 2.0

    /// 按优先级挑选最值得上岛展示的任务：
    /// 1) 待拍板（.needsInput）最高优；2) 当前正在看的会话；3) 主助手会话；4) 最近开始的任务
    public static func selectPrimaryCandidate(from candidates: [LunaLiveActivityCandidate]) -> LunaLiveActivityCandidate? {
        guard !candidates.isEmpty else { return nil }
        return candidates.sorted { lhs, rhs in
            let lp = priorityRank(lhs)
            let rp = priorityRank(rhs)
            if lp != rp { return lp < rp }
            if lhs.startedAt != rhs.startedAt { return lhs.startedAt > rhs.startedAt }
            return lhs.threadId < rhs.threadId
        }.first
    }

    private static func priorityRank(_ c: LunaLiveActivityCandidate) -> Int {
        if c.phase == .needsInput { return 0 }
        if c.isCurrentFocusedThread && !c.phase.isTerminal { return 1 }
        if c.isPrimary && !c.phase.isTerminal { return 2 }
        if !c.phase.isTerminal { return 3 }
        return 4
    }

    /// 根据阶段与已执行步数计算平滑进度值（0.0...1.0）
    public static func estimatedProgress(phase: LunaLiveActivityPhase, stepCount: Int) -> Double {
        let steps = max(0, stepCount)
        switch phase {
        case .thinking:
            return steps > 0 ? min(0.32, 0.16 + Double(steps) * 0.05) : 0.16
        case .working:
            return min(0.90, 0.28 + Double(steps) * 0.11)
        case .needsInput:
            return max(0.72, min(0.90, 0.35 + Double(steps) * 0.08))
        case .completed:
            return 1.0
        case .failed:
            return max(0.25, min(0.95, 0.35 + Double(steps) * 0.10))
        case .cancelled:
            return max(0.15, min(0.85, 0.25 + Double(steps) * 0.08))
        }
    }

    /// 终态自动退场延迟（确保绝不残留僵尸灵动岛）
    public static func dismissDelay(for phase: LunaLiveActivityPhase) -> TimeInterval {
        switch phase {
        case .completed: return completedDismissDelaySeconds
        case .failed: return failedDismissDelaySeconds
        case .cancelled: return cancelledDismissDelaySeconds
        case .thinking, .working, .needsInput: return 0
        }
    }

    /// 判定本次更新是跳过、立即刷新，还是延迟合并刷新（防频繁刷爆系统 ActivityKit 限流）
    public static func evaluateUpdateThrottle(
        previous: LunaLiveActivitySnapshot?,
        next: LunaLiveActivitySnapshot,
        lastEmittedAt: Date?,
        now: Date,
        minInterval: TimeInterval = minUpdateIntervalSeconds
    ) -> LunaLiveActivityThrottleAction {
        if let prev = previous, prev == next {
            return .skipDuplicate
        }
        guard let prev = previous, let lastAt = lastEmittedAt else {
            return .emitImmediately
        }
        // 阶段切换、主目标会话切换、或进入终态时立即刷新
        if prev.phase != next.phase || prev.threadId != next.threadId || next.phase.isTerminal {
            return .emitImmediately
        }
        let elapsed = now.timeIntervalSince(lastAt)
        if elapsed >= minInterval {
            return .emitImmediately
        }
        return .deferUntil(delaySeconds: max(0.1, minInterval - elapsed))
    }

    /// 根据原始状态文案推断更精准的展示阶段（思考中 / 干活中 / 待拍板）
    public static func inferActivePhase(
        isAwaitingUserConfirmation: Bool,
        rawStatusText: String?,
        stepCount: Int,
        hasVisibleStreamingText: Bool
    ) -> LunaLiveActivityPhase {
        if isAwaitingUserConfirmation { return .needsInput }
        if stepCount > 0 || hasVisibleStreamingText { return .working }
        let trimmed = (rawStatusText ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()
        if trimmed.isEmpty
            || trimmed.contains("思路")
            || trimmed.contains("思考")
            || trimmed.contains("收到，正在处理")
            || lower.contains("think")
            || lower.contains("reason")
            || lower.contains("plan") {
            return .thinking
        }
        return .working
    }

    private static let sensitiveStatusPatterns: [NSRegularExpression] = [
        // 下划线 ASCII 工具名 / 标识符（如 search_web、invoke_subagent、mcp_foo、ghp_xxx）
        #"(?<![A-Za-z0-9])[A-Za-z][A-Za-z0-9]*_[A-Za-z0-9_]+"#,
        // IPv4 地址（含内网与公网 IP）
        #"(?<![0-9])(?:(?:25[0-5]|2[0-4]\d|1?\d?\d)\.){3}(?:25[0-5]|2[0-4]\d|1?\d?\d)(?![0-9])"#,
        // 常见密钥与令牌前缀（sk-/pk-/rk-/ak-/ghp_/github_pat_/xoxb-/AIza/AKIA/ya29./JWT）
        #"(?i)(?:^|[^A-Za-z0-9])(?:sk-|pk-|rk-|ak-|ghp_|gho_|ghu_|ghs_|ghr_|github_pat_|xox[baprs]-|aiza|akia|ya29\.|eyj[a-z0-9_-]{8,})"#,
        // 常见源码、配置与文档文件后缀
        #"(?i)(?:^|[^A-Za-z0-9_])[A-Za-z0-9._\-\u{4E00}-\u{9FFF}]+\.(?:md|swift|py|js|ts|tsx|jsx|json|ya?ml|sh|zsh|env|plist|pbxproj|log|txt|db|sqlite3?|pem|key|p8|p12)\b"#
    ].compactMap { try? NSRegularExpression(pattern: $0, options: []) }

    /// 各阶段固定安全大白话兜底文案（绝不含任何用户/模型原文或敏感信息）
    public static func defaultStatusText(for phase: LunaLiveActivityPhase) -> String {
        switch phase {
        case .thinking: return "正在整理思路…"
        case .working: return "正在处理中…"
        case .needsInput: return "等你拍板确认，轻点直达"
        case .completed: return "已完成，点这里查看结果"
        case .failed: return "处理未完成，点这里查看并重试"
        case .cancelled: return "任务已停止"
        }
    }

    /// 清洗为 1 句纯大白话中文进度，严格拦截工具名、路径、IPv4、密钥与技术异常
    public static func sanitizeStatusText(_ raw: String?, phase: LunaLiveActivityPhase) -> String {
        let fallback = defaultStatusText(for: phase)
        // 终态统一输出固定安全人话，绝不把模型回复正文或原始原因直接送上锁屏
        if phase.isTerminal { return fallback }

        let trimmed = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return fallback }
        let firstLine = trimmed
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first(where: { !$0.isEmpty }) ?? ""
        guard !firstLine.isEmpty else { return fallback }

        // 路径分隔符与显式技术/协议黑名单一律拦截
        if firstLine.contains("/") || firstLine.contains("\\") || firstLine.contains("~/") {
            return fallback
        }
        let forbiddenTokens = [
            "http:", "https:", "ftp:", "ssh:", "file:",
            "Error Domain=", "NSError", "statusCode", "Exception",
            "Traceback", "StackTrace", "localhost", "Bearer ", "json", ".md"
        ]
        if forbiddenTokens.contains(where: { firstLine.localizedCaseInsensitiveContains($0) }) {
            return fallback
        }

        let nsRange = NSRange(firstLine.startIndex..<firstLine.endIndex, in: firstLine)
        if sensitiveStatusPatterns.contains(where: { $0.firstMatch(in: firstLine, options: [], range: nsRange) != nil }) {
            return fallback
        }

        let hasCJK = firstLine.unicodeScalars.contains { scalar in
            (0x4E00...0x9FFF).contains(scalar.value)
        }
        guard hasCJK else { return fallback }
        let clipped = firstLine.count > 26 ? String(firstLine.prefix(25)) + "…" : firstLine
        return clipped
    }

    /// 将当前候选列表归约为单一灵动岛快照
    public static func buildActiveSnapshot(
        from candidates: [LunaLiveActivityCandidate]
    ) -> LunaLiveActivitySnapshot? {
        guard let picked = selectPrimaryCandidate(from: candidates) else { return nil }
        let cleanBot = picked.botName.trimmingCharacters(in: .whitespacesAndNewlines)
        let botName = cleanBot.isEmpty ? "Luna 助手" : String(cleanBot.prefix(14))
        let cleanStatus = sanitizeStatusText(picked.statusText, phase: picked.phase)
        let activeCount = max(1, candidates.filter { !$0.phase.isTerminal }.count)
        return LunaLiveActivitySnapshot(
            botId: picked.botId,
            botName: botName,
            threadId: picked.threadId,
            taskTitle: picked.taskTitle,
            isPrimary: picked.isPrimary,
            phase: picked.phase,
            statusText: cleanStatus,
            stepCount: picked.stepCount,
            progress: estimatedProgress(phase: picked.phase, stepCount: picked.stepCount),
            activeTaskCount: activeCount,
            startedAt: picked.startedAt,
            finishedElapsedSeconds: nil
        )
    }

    /// 构造终态退场快照（冻结耗时，显示简短大白话结果）
    public static func buildTerminalSnapshot(
        botId: String,
        botName: String,
        threadId: String,
        taskTitle: String,
        isPrimary: Bool,
        phase: LunaLiveActivityPhase,
        summary: String?,
        stepCount: Int,
        startedAt: Date,
        now: Date = Date()
    ) -> LunaLiveActivitySnapshot {
        let cleanBot = botName.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedBot = cleanBot.isEmpty ? "Luna 助手" : String(cleanBot.prefix(14))
        let elapsed = max(1, Int(now.timeIntervalSince(startedAt).rounded()))
        let cleanSummary = sanitizeStatusText(summary, phase: phase)
        return LunaLiveActivitySnapshot(
            botId: botId,
            botName: resolvedBot,
            threadId: threadId,
            taskTitle: taskTitle,
            isPrimary: isPrimary,
            phase: phase,
            statusText: cleanSummary,
            stepCount: stepCount,
            progress: estimatedProgress(phase: phase, stepCount: stepCount),
            activeTaskCount: 1,
            startedAt: startedAt,
            finishedElapsedSeconds: elapsed
        )
    }
}
// END_LIVE_ACTIVITY_CORE

// MARK: - 系统级 iOS 灵动岛与锁屏实时活动协调器（单通道、节流、零僵尸、静默降级）

@MainActor
public final class LunaSystemLiveActivityCoordinator {
    public static let shared = LunaSystemLiveActivityCoordinator()

    private var lastEmittedSnapshot: LunaLiveActivitySnapshot?
    private var lastEmittedAt: Date?
    private var pendingSnapshot: LunaLiveActivitySnapshot?
    private var throttleTask: Task<Void, Never>?

    #if os(iOS) && canImport(ActivityKit)
    private var currentActivity: Activity<LunaTaskLiveActivityAttributes>?
    #endif

    private init() {}

    /// 启动时清理上次进程遗留的僵尸灵动岛
    public func reconcileOnLaunch(hasActiveTasks: Bool) {
        #if os(iOS) && canImport(ActivityKit)
        let existing = Activity<LunaTaskLiveActivityAttributes>.activities
        guard !existing.isEmpty else { return }
        if !hasActiveTasks {
            for activity in existing {
                Task { await activity.end(nil, dismissalPolicy: .immediate) }
            }
            currentActivity = nil
            lastEmittedSnapshot = nil
            lastEmittedAt = nil
        } else {
            currentActivity = existing.first
            for extra in existing.dropFirst() {
                Task { await extra.end(nil, dismissalPolicy: .immediate) }
            }
        }
        #endif
    }

    /// 同步进行中的任务快照（自动节流、去重、按需上岛）
    public func syncActive(candidates: [LunaLiveActivityCandidate]) {
        guard let snapshot = LunaLiveActivityDecisionEngine.buildActiveSnapshot(from: candidates) else {
            return
        }
        scheduleOrEmit(snapshot: snapshot)
    }

    /// 终态退场：展示简短结果后由系统定时温和收起，绝不残留僵尸灵动岛
    public func finish(with terminalSnapshot: LunaLiveActivitySnapshot) {
        throttleTask?.cancel()
        throttleTask = nil
        pendingSnapshot = nil
        emitTerminal(terminalSnapshot)
    }

    /// 立即清空全部灵动岛（清空配置 / 切换账号 / 重置状态时调用）
    public func endAllImmediately() {
        throttleTask?.cancel()
        throttleTask = nil
        pendingSnapshot = nil
        lastEmittedSnapshot = nil
        lastEmittedAt = nil
        #if os(iOS) && canImport(ActivityKit)
        let all = Activity<LunaTaskLiveActivityAttributes>.activities
        currentActivity = nil
        for activity in all {
            Task { await activity.end(nil, dismissalPolicy: .immediate) }
        }
        #endif
    }

    private func scheduleOrEmit(snapshot: LunaLiveActivitySnapshot) {
        let now = Date()
        let action = LunaLiveActivityDecisionEngine.evaluateUpdateThrottle(
            previous: lastEmittedSnapshot,
            next: snapshot,
            lastEmittedAt: lastEmittedAt,
            now: now
        )
        switch action {
        case .skipDuplicate:
            return
        case .emitImmediately:
            throttleTask?.cancel()
            throttleTask = nil
            pendingSnapshot = nil
            emitActive(snapshot, now: now)
        case .deferUntil(let delaySeconds):
            pendingSnapshot = snapshot
            guard throttleTask == nil else { return }
            throttleTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(Int(delaySeconds * 1000.0)))
                guard let self, !Task.isCancelled else { return }
                self.throttleTask = nil
                if let queued = self.pendingSnapshot {
                    self.pendingSnapshot = nil
                    self.emitActive(queued, now: Date())
                }
            }
        }
    }

    private func emitActive(_ snapshot: LunaLiveActivitySnapshot, now: Date) {
        #if os(iOS) && canImport(ActivityKit)
        let authInfo = ActivityAuthorizationInfo()
        guard authInfo.areActivitiesEnabled else {
            return
        }
        let state = makeContentState(from: snapshot, now: now)
        let staleDate = now.addingTimeInterval(30 * 60)
        let content = ActivityContent(state: state, staleDate: staleDate)

        if let active = resolvedActiveActivity() {
            lastEmittedSnapshot = snapshot
            lastEmittedAt = now
            Task { await active.update(content) }
            return
        }

        do {
            let created = try Activity<LunaTaskLiveActivityAttributes>.request(
                attributes: LunaTaskLiveActivityAttributes(sessionKey: "luna-active-task"),
                content: content,
                pushType: nil
            )
            currentActivity = created
            lastEmittedSnapshot = snapshot
            lastEmittedAt = now
        } catch {
            // 后台受限或系统拒绝上岛时静默降级，绝不崩溃、绝不弹打扰窗
            LunaLog.ui.debug("live activity request skipped: \(error.localizedDescription, privacy: .public)")
        }
        #else
        lastEmittedSnapshot = snapshot
        lastEmittedAt = now
        #endif
    }

    private func emitTerminal(_ snapshot: LunaLiveActivitySnapshot) {
        #if os(iOS) && canImport(ActivityKit)
        guard let active = resolvedActiveActivity() else {
            lastEmittedSnapshot = nil
            lastEmittedAt = nil
            return
        }
        let now = Date()
        let state = makeContentState(from: snapshot, now: now)
        let delay = LunaLiveActivityDecisionEngine.dismissDelay(for: snapshot.phase)
        let content = ActivityContent(state: state, staleDate: nil)
        let policy: ActivityUIDismissalPolicy = delay > 0
            ? .after(now.addingTimeInterval(delay))
            : .immediate
        currentActivity = nil
        lastEmittedSnapshot = nil
        lastEmittedAt = nil
        Task { await active.end(content, dismissalPolicy: policy) }
        #else
        lastEmittedSnapshot = nil
        lastEmittedAt = nil
        #endif
    }

    #if os(iOS) && canImport(ActivityKit)
    private func resolvedActiveActivity() -> Activity<LunaTaskLiveActivityAttributes>? {
        if let cur = currentActivity, cur.activityState == .active {
            return cur
        }
        let existing = Activity<LunaTaskLiveActivityAttributes>.activities.filter { $0.activityState == .active }
        if let first = existing.first {
            currentActivity = first
            for extra in existing.dropFirst() {
                Task { await extra.end(nil, dismissalPolicy: .immediate) }
            }
            return first
        }
        currentActivity = nil
        return nil
    }

    private func makeContentState(from s: LunaLiveActivitySnapshot, now: Date) -> LunaTaskLiveActivityAttributes.ContentState {
        LunaTaskLiveActivityAttributes.ContentState(
            botId: s.botId,
            botName: s.botName,
            threadId: s.threadId,
            taskTitle: s.taskTitle,
            isPrimary: s.isPrimary,
            phase: s.phase,
            statusText: s.statusText,
            stepCount: s.stepCount,
            progress: s.progress,
            activeTaskCount: s.activeTaskCount,
            startedAt: s.startedAt,
            finishedElapsedSeconds: s.finishedElapsedSeconds,
            updatedAt: now
        )
    }
    #endif
}
