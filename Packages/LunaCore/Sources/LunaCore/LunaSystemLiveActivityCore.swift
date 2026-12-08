import Foundation

public enum LunaLiveActivityPhase: String, Codable, Hashable, Sendable {
    case thinking
    case working
    case needsInput
    case completed
    case failed
    case cancelled

    /// 紧凑态右侧精简状态字（3 字以内，绝不截断）
    public var compactLabel: String {
        switch self {
        case .thinking: return "进行中"
        case .working: return "进行中"
        case .needsInput: return "待确认"
        case .completed: return "已完成"
        case .failed: return "出错了"
        case .cancelled: return "已停止"
        }
    }

    /// 展开态与锁屏状态徽章文案（与本地通知四态保持严格一致）
    public var badgeLabel: String {
        switch self {
        case .thinking: return "进行中"
        case .working: return "进行中"
        case .needsInput: return "等你确认"
        case .completed: return "已完成"
        case .failed: return "出错了"
        case .cancelled: return "已停止"
        }
    }

    /// 系统 SF Symbol 图标名
    public var symbolName: String {
        switch self {
        case .thinking: return "sparkles"
        case .working: return "bolt.fill"
        case .needsInput: return "hand.raised.fill"
        case .completed: return "checkmark.circle.fill"
        case .failed: return "exclamationmark.circle.fill"
        case .cancelled: return "stop.circle.fill"
        }
    }

    public var isTerminal: Bool {
        switch self {
        case .completed, .failed, .cancelled:
            return true
        case .thinking, .working, .needsInput:
            return false
        }
    }
}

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

    /// 各阶段固定安全大白话兜底文案（结合干净任务主题一句话说清干了什么，绝不含英文系统句或敏感信息）
    public static func defaultStatusText(for phase: LunaLiveActivityPhase, taskTitle: String? = nil) -> String {
        let cleanTitle = LunaNotificationTextFormatter.sanitizeTaskTitle(taskTitle, fallback: "", maxLength: 16)
        switch phase {
        case .thinking:
            return cleanTitle.isEmpty ? "正在整理思路…" : "正在梳理「\(cleanTitle)」…"
        case .working:
            return cleanTitle.isEmpty ? "正在处理中…" : "正在处理「\(cleanTitle)」…"
        case .needsInput:
            return cleanTitle.isEmpty ? "等你确认，轻点直达" : "「\(cleanTitle)」等你确认，轻点直达"
        case .completed:
            return cleanTitle.isEmpty ? "已完成，点这里查看结果" : "已完成「\(cleanTitle)」，点开查看"
        case .failed:
            return cleanTitle.isEmpty ? "出错了，点这里查看并重试" : "「\(cleanTitle)」出错了，点开查看"
        case .cancelled:
            return cleanTitle.isEmpty ? "任务已停止" : "「\(cleanTitle)」已停止"
        }
    }

    /// 清洗为 1 句纯大白话中文进度，严格拦截英文系统句、工具名、路径、IPv4、密钥与技术异常
    public static func sanitizeStatusText(_ raw: String?, phase: LunaLiveActivityPhase, taskTitle: String? = nil) -> String {
        let fallback = defaultStatusText(for: phase, taskTitle: taskTitle)
        // 终态统一输出固定安全人话，绝不把模型回复正文或原始英文系统句送上锁屏
        if phase.isTerminal { return fallback }

        let trimmed = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return fallback }
        let firstLine = trimmed
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first(where: { !$0.isEmpty }) ?? ""
        guard !firstLine.isEmpty else { return fallback }

        // 通用泛句且存在可读中文任务主题时，直接升级为带主题的一句话进度
        let genericProgressPhrases: Set<String> = [
            "正在处理中…", "正在处理中...", "正在处理…", "收到，正在处理…",
            "正在整理思路…", "正在整理思路...", "处理中…", "运行中…"
        ]
        let cleanTitle = LunaNotificationTextFormatter.sanitizeTaskTitle(taskTitle, fallback: "", maxLength: 16)
        if !cleanTitle.isEmpty && genericProgressPhrases.contains(firstLine) {
            return fallback
        }

        // 统一拦截英文系统句（如 Nothing is running in this conversation）及纯英文/高占比英文句
        if LunaNotificationTextFormatter.isBlockedEnglishOrSystemSentence(firstLine) {
            return fallback
        }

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

        let clipped = firstLine.count > 26 ? String(firstLine.prefix(25)) + "…" : firstLine
        return clipped
    }

    /// 将当前候选列表归约为单一灵动岛快照
    public static func buildActiveSnapshot(
        from candidates: [LunaLiveActivityCandidate]
    ) -> LunaLiveActivitySnapshot? {
        guard let picked = selectPrimaryCandidate(from: candidates) else { return nil }
        let botName = LunaNotificationTextFormatter.sanitizeBotName(picked.botName, fallback: "Luna 助手", maxLength: 14)
        let cleanTask = LunaNotificationTextFormatter.sanitizeTaskTitle(picked.taskTitle, fallback: "", maxLength: 20)
        let cleanStatus = sanitizeStatusText(picked.statusText, phase: picked.phase, taskTitle: cleanTask)
        let activeCount = max(1, candidates.filter { !$0.phase.isTerminal }.count)
        return LunaLiveActivitySnapshot(
            botId: picked.botId,
            botName: botName,
            threadId: picked.threadId,
            taskTitle: cleanTask,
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
        let resolvedBot = LunaNotificationTextFormatter.sanitizeBotName(botName, fallback: "Luna 助手", maxLength: 14)
        let cleanTask = LunaNotificationTextFormatter.sanitizeTaskTitle(taskTitle, fallback: "", maxLength: 20)
        let elapsed = max(1, Int(now.timeIntervalSince(startedAt).rounded()))
        let cleanSummary = sanitizeStatusText(summary, phase: phase, taskTitle: cleanTask)
        return LunaLiveActivitySnapshot(
            botId: botId,
            botName: resolvedBot,
            threadId: threadId,
            taskTitle: cleanTask,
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
