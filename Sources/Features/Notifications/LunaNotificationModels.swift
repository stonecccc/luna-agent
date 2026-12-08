import Foundation
import SwiftUI

// MARK: - 4 级行动优先级 & 顶部筛选

/// 4 级行动优先级（严格按序分组）
public enum LunaNotificationPriority: Int, CaseIterable, Codable, Identifiable, Sendable, Comparable {
    case needsDecision = 0   // 需你拍板（置顶高亮，禁左滑归档）
    case alert = 1           // 需要处理（异常/中断/红灯）
    case deliverable = 2     // 已出成果（完成/交付）
    case general = 3         // 一般动态（静默收纳）

    public var id: Int { rawValue }
    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }

    public var sectionTitle: String {
        switch self {
        case .needsDecision: return "需你拍板"
        case .alert:         return "需要处理"
        case .deliverable:   return "已出成果"
        case .general:       return "一般动态"
        }
    }

    public var tintColor: Color {
        switch self {
        case .needsDecision: return LunaColors.warning
        case .alert:         return LunaColors.danger
        case .deliverable:   return LunaColors.success
        case .general:       return LunaColors.accent
        }
    }

    public var badgeSymbol: String {
        switch self {
        case .needsDecision: return "hand.raised.fill"
        case .alert:         return "exclamationmark.triangle.fill"
        case .deliverable:   return "checkmark.circle.fill"
        case .general:       return "bell.fill"
        }
    }
}

/// 顶部 3 项筛选（全部 / 待处理 / 未读）
public enum LunaNotificationFilter: String, CaseIterable, Identifiable, Sendable {
    case all = "全部"
    case actionable = "待处理"   // 需拍板 + 需要处理未解决项
    case unread = "未读"         // updatedAt > readWatermark（一键全部已读后清零）

    public var id: String { rawValue }
}

/// 通知直达路由 & 行内一键动作
public enum LunaNotificationAction: Equatable, Sendable {
    /// widgetMessageId 为 nil 时，目标页在加载完消息后自动定位最新未作答交互卡
    case openPendingWidget(botId: String, threadId: String, widgetMessageId: String?, isPrimary: Bool)
    /// 仅在满足免输入安全闸门时生成，走公共 LunaWidgetQuickSubmitHelper
    case quickSubmitWidget(botId: String, threadId: String, messageId: String, ref: String, label: String, rev: Int?)
    case openThread(botId: String, threadId: String, isPrimary: Bool)
    case resumeInterrupted(itemIds: [String])
    /// runId 为 nil 时自动降级调用 LunaTriggerStore.shared.testRun(ruleId:)
    case retryTriggerRule(runId: String?, ruleId: String)
    case dispatchAutomationFix(taskId: String, displayName: String)
    /// 在通知中心内弹出轻量详情 Sheet 阅读全文（不依赖跨 Tab 跳转）
    case inspectGroupBoardPost(postId: Int)
    /// 仅展示汇总信息或跳通知偏好
    case openPreferences
}

/// 统一行动通知项（聚合后）
public struct LunaNotificationItem: Identifiable, Equatable, Sendable {
    public let id: String                 // 稳定聚合键（如 "task:<botId>:<threadId>"）
    public let priority: LunaNotificationPriority
    public let sourceName: String         // 来源助手或模块名
    public let sourceBotId: String?       // 有值时展示真实助手头像 LunaMausBotAvatar
    public let sourceSymbol: String       // 无助手头像时的兜底 SF Symbol
    public let summary: String            // 经 LunaNotificationCopySanitizer 清洗的 1 句人话结论
    public let primaryActionTitle: String // 动词 + 结果
    public let primaryAction: LunaNotificationAction
    public let secondaryOpenAction: LunaNotificationAction? // 左侧点击直达动作
    public let widgetSignature: String?   // 待拍板卡片标识，新卡片到达自动突破已读水位线
    public let watchRecordId: String?     // 关联的手表告警 ID（用于已读同步）
    public let updatedAt: Date
    public let mergedCount: Int           // >1 时轻显 "合并 N 条"
    public var isRead: Bool               // 实时由 readWatermarkByKey 计算
    public var isArchived: Bool           // 实时由 archivedWatermarkByKey 计算（需拍板恒 false）
    public var inlineStatusText: String?  // 行内操作完成后的即时回执（如 "已开始续跑"）

    public init(
        id: String,
        priority: LunaNotificationPriority,
        sourceName: String,
        sourceBotId: String?,
        sourceSymbol: String,
        summary: String,
        primaryActionTitle: String,
        primaryAction: LunaNotificationAction,
        secondaryOpenAction: LunaNotificationAction?,
        widgetSignature: String? = nil,
        watchRecordId: String? = nil,
        updatedAt: Date,
        mergedCount: Int = 1,
        isRead: Bool = false,
        isArchived: Bool = false,
        inlineStatusText: String? = nil
    ) {
        self.id = id
        self.priority = priority
        self.sourceName = sourceName
        self.sourceBotId = sourceBotId
        self.sourceSymbol = sourceSymbol
        self.summary = summary
        self.primaryActionTitle = primaryActionTitle
        self.primaryAction = primaryAction
        self.secondaryOpenAction = secondaryOpenAction
        self.widgetSignature = widgetSignature
        self.watchRecordId = watchRecordId
        self.updatedAt = updatedAt
        self.mergedCount = mergedCount
        self.isRead = isRead
        self.isArchived = isArchived
        self.inlineStatusText = inlineStatusText
    }
}

// MARK: - 持久化记录与水位线模型

public struct LunaPersistedTaskNotificationRecord: Codable, Equatable, Sendable {
    public let aggregationKey: String
    public let dedupKey: String
    public let botId: String
    public let botName: String
    public let threadId: String
    public let taskTitle: String
    public let outcomeRaw: String
    public let isPrimary: Bool
    public let summary: String
    public let updatedAt: TimeInterval
    public let mergedCount: Int

    public init(
        aggregationKey: String,
        dedupKey: String,
        botId: String,
        botName: String,
        threadId: String,
        taskTitle: String,
        outcomeRaw: String,
        isPrimary: Bool,
        summary: String,
        updatedAt: TimeInterval,
        mergedCount: Int = 1
    ) {
        self.aggregationKey = aggregationKey
        self.dedupKey = dedupKey
        self.botId = botId
        self.botName = botName
        self.threadId = threadId
        self.taskTitle = taskTitle
        self.outcomeRaw = outcomeRaw
        self.isPrimary = isPrimary
        self.summary = summary
        self.updatedAt = updatedAt
        self.mergedCount = mergedCount
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        aggregationKey = try c.decodeIfPresent(String.self, forKey: .aggregationKey) ?? UUID().uuidString
        dedupKey = try c.decodeIfPresent(String.self, forKey: .dedupKey) ?? aggregationKey
        botId = try c.decodeIfPresent(String.self, forKey: .botId) ?? ""
        botName = try c.decodeIfPresent(String.self, forKey: .botName) ?? "AI 助手"
        threadId = try c.decodeIfPresent(String.self, forKey: .threadId) ?? ""
        taskTitle = try c.decodeIfPresent(String.self, forKey: .taskTitle) ?? ""
        outcomeRaw = try c.decodeIfPresent(String.self, forKey: .outcomeRaw) ?? "completed"
        isPrimary = try c.decodeIfPresent(Bool.self, forKey: .isPrimary) ?? false
        summary = try c.decodeIfPresent(String.self, forKey: .summary) ?? ""
        updatedAt = try c.decodeIfPresent(TimeInterval.self, forKey: .updatedAt) ?? Date().timeIntervalSince1970
        mergedCount = max(1, try c.decodeIfPresent(Int.self, forKey: .mergedCount) ?? 1)
    }
}

public struct LunaObservedNotificationStamp: Codable, Equatable, Sendable {
    public let fingerprint: String
    public let firstObservedAt: TimeInterval

    public init(fingerprint: String, firstObservedAt: TimeInterval) {
        self.fingerprint = fingerprint
        self.firstObservedAt = firstObservedAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        fingerprint = try c.decodeIfPresent(String.self, forKey: .fingerprint) ?? ""
        firstObservedAt = try c.decodeIfPresent(TimeInterval.self, forKey: .firstObservedAt) ?? 0
    }
}

public struct LunaNotificationWatermarkState: Codable, Equatable, Sendable {
    public var readWatermarkByKey: [String: TimeInterval]
    public var archivedWatermarkByKey: [String: TimeInterval]
    public var seenWidgetIdByKey: [String: String]
    public var deliveredDedupKeys: [String]
    public var taskRecordsByKey: [String: LunaPersistedTaskNotificationRecord]
    public var observedStampsByKey: [String: LunaObservedNotificationStamp]

    public static let empty = LunaNotificationWatermarkState(
        readWatermarkByKey: [:],
        archivedWatermarkByKey: [:],
        seenWidgetIdByKey: [:],
        deliveredDedupKeys: [],
        taskRecordsByKey: [:],
        observedStampsByKey: [:]
    )

    public init(
        readWatermarkByKey: [String: TimeInterval] = [:],
        archivedWatermarkByKey: [String: TimeInterval] = [:],
        seenWidgetIdByKey: [String: String] = [:],
        deliveredDedupKeys: [String] = [],
        taskRecordsByKey: [String: LunaPersistedTaskNotificationRecord] = [:],
        observedStampsByKey: [String: LunaObservedNotificationStamp] = [:]
    ) {
        self.readWatermarkByKey = readWatermarkByKey
        self.archivedWatermarkByKey = archivedWatermarkByKey
        self.seenWidgetIdByKey = seenWidgetIdByKey
        self.deliveredDedupKeys = deliveredDedupKeys
        self.taskRecordsByKey = taskRecordsByKey
        self.observedStampsByKey = observedStampsByKey
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        readWatermarkByKey = try c.decodeIfPresent([String: TimeInterval].self, forKey: .readWatermarkByKey) ?? [:]
        archivedWatermarkByKey = try c.decodeIfPresent([String: TimeInterval].self, forKey: .archivedWatermarkByKey) ?? [:]
        seenWidgetIdByKey = try c.decodeIfPresent([String: String].self, forKey: .seenWidgetIdByKey) ?? [:]
        deliveredDedupKeys = try c.decodeIfPresent([String].self, forKey: .deliveredDedupKeys) ?? []
        taskRecordsByKey = try c.decodeIfPresent([String: LunaPersistedTaskNotificationRecord].self, forKey: .taskRecordsByKey) ?? [:]
        observedStampsByKey = try c.decodeIfPresent([String: LunaObservedNotificationStamp].self, forKey: .observedStampsByKey) ?? [:]
    }

    /// 按内容指纹返回稳定时间戳：有明确事件时间优先用之；否则内容未变复用首次观测时间，防止刷新/轮询冲破已读或归档水位线
    public mutating func resolveStableTimestamp(
        forKey key: String,
        fingerprint: String,
        explicitTimestamp: TimeInterval? = nil,
        now: Date
    ) -> (date: Date, didMutate: Bool) {
        if let explicit = explicitTimestamp, explicit > 0 {
            return (Date(timeIntervalSince1970: explicit), false)
        }
        if let existing = observedStampsByKey[key],
           existing.fingerprint == fingerprint,
           existing.firstObservedAt > 0 {
            return (Date(timeIntervalSince1970: existing.firstObservedAt), false)
        }
        let ts = now.timeIntervalSince1970
        observedStampsByKey[key] = LunaObservedNotificationStamp(fingerprint: fingerprint, firstObservedAt: ts)
        if observedStampsByKey.count > 240 {
            let keepKeys = Set(
                observedStampsByKey
                    .sorted { $0.value.firstObservedAt > $1.value.firstObservedAt }
                    .prefix(180)
                    .map(\.key)
            )
            observedStampsByKey = observedStampsByKey.filter { keepKeys.contains($0.key) }
        }
        return (now, true)
    }

    /// 冷启动磁盘加载合并：水位线取 max，防止磁盘异步回载覆盖启动初期已产生的已读/归档/任务记录
    public func merged(with disk: LunaNotificationWatermarkState) -> LunaNotificationWatermarkState {
        var mergedRead = disk.readWatermarkByKey
        for (k, v) in readWatermarkByKey {
            mergedRead[k] = max(mergedRead[k] ?? 0, v)
        }
        var mergedArchive = disk.archivedWatermarkByKey
        for (k, v) in archivedWatermarkByKey {
            mergedArchive[k] = max(mergedArchive[k] ?? 0, v)
        }
        var mergedSeenWidgets = disk.seenWidgetIdByKey
        for (k, v) in seenWidgetIdByKey {
            mergedSeenWidgets[k] = v
        }
        var dedupSet = Set(disk.deliveredDedupKeys)
        var mergedDedup = disk.deliveredDedupKeys
        for k in deliveredDedupKeys where dedupSet.insert(k).inserted {
            mergedDedup.append(k)
        }
        if mergedDedup.count > 260 {
            mergedDedup = Array(mergedDedup.suffix(180))
        }
        var mergedRecords = disk.taskRecordsByKey
        for (k, memRec) in taskRecordsByKey {
            if let diskRec = mergedRecords[k], diskRec.updatedAt > memRec.updatedAt {
                continue
            }
            mergedRecords[k] = memRec
        }
        var mergedStamps = disk.observedStampsByKey
        for (k, memStamp) in observedStampsByKey {
            if let diskStamp = mergedStamps[k] {
                if diskStamp.fingerprint == memStamp.fingerprint {
                    let earliest = min(
                        diskStamp.firstObservedAt > 0 ? diskStamp.firstObservedAt : memStamp.firstObservedAt,
                        memStamp.firstObservedAt > 0 ? memStamp.firstObservedAt : diskStamp.firstObservedAt
                    )
                    mergedStamps[k] = LunaObservedNotificationStamp(fingerprint: memStamp.fingerprint, firstObservedAt: earliest)
                } else if memStamp.firstObservedAt >= diskStamp.firstObservedAt {
                    mergedStamps[k] = memStamp
                }
            } else {
                mergedStamps[k] = memStamp
            }
        }
        return LunaNotificationWatermarkState(
            readWatermarkByKey: mergedRead,
            archivedWatermarkByKey: mergedArchive,
            seenWidgetIdByKey: mergedSeenWidgets,
            deliveredDedupKeys: mergedDedup,
            taskRecordsByKey: mergedRecords,
            observedStampsByKey: mergedStamps
        )
    }
}

public enum LunaNotificationDateParser {
    private static let lock = NSLock()
    private static let isoFractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    private static let isoPlain: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()
    private static let fallbackFormatters: [DateFormatter] = [
        "yyyy-MM-dd HH:mm:ss",
        "yyyy-MM-dd'T'HH:mm:ss",
        "yyyy-MM-dd HH:mm",
        "yyyy/MM/dd HH:mm:ss",
        "yyyy/MM/dd HH:mm"
    ].map { fmt in
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = fmt
        return df
    }

    public static func parse(_ raw: String?) -> Date? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        lock.lock()
        defer { lock.unlock() }
        if let d = isoFractional.date(from: trimmed) { return d }
        if let d = isoPlain.date(from: trimmed) { return d }
        for df in fallbackFormatters {
            if let d = df.date(from: trimmed) { return d }
        }
        if let num = Double(trimmed), num > 1_000_000_000 {
            let seconds = num > 10_000_000_000 ? (num / 1000.0) : num
            return Date(timeIntervalSince1970: seconds)
        }
        return nil
    }
}

// MARK: - 人话摘要清洗管道（零技术黑话 + 去 Markdown + 限长）

public enum LunaNotificationCopySanitizer {
    private static let noiseExactPhrases = [
        "开始思考", "正在思考", "思考中", "正在调用工具", "排队中", "正常心跳",
        "heartbeat", "ping", "pong", "ok", "收到", "你好", "在的", "在呢"
    ]

    /// 判断是否属于过程噪音（应留在聊天顶部进行态条，不入通知中心）
    public static func isProcessNoise(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let low = trimmed.lowercased()
        if noiseExactPhrases.contains(low) { return true }
        if low.hasPrefix("正在调用") || low.hasPrefix("calling tool") || low.hasPrefix("thinking") {
            return true
        }
        return false
    }

    /// 剥离主 Bot 派单/返工/追加模板前缀，避免锁屏通知被「老板原指令：」等模板壳子占满
    public static func stripDispatchTemplateNoise(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return "" }
        // 剥离 [From @xxx ...] / Done when: / Brief from @xxx: 等系统派单元信息行
        let templateLinePatterns = [
            #"(?m)^\s*\[From\s+@[^\]]+\][^\n]*$"#,
            #"(?m)^\s*Done\s+when\s*:\s*[^\n]*$"#,
            #"(?m)^\s*Brief\s+from\s+@[^\n]*$"#,
            #"(?m)^\s*(?:老板原指令|老板追加指令|主\s*Bot\s*派发指令|主\s*Bot\s*定向返工指令|主\s*Bot\s*追加指令)(?:[（(][^）)\n]{0,30}[）)])?\s*[：:]\s*$"#
        ]
        for p in templateLinePatterns {
            text = replaceRegex(text, pattern: p, with: "")
        }
        // 剥离行首内联模板前缀
        let inlinePrefixPatterns = [
            #"(?m)^\s*(?:老板原指令|老板追加指令|主\s*Bot\s*派发指令|主\s*Bot\s*定向返工指令|主\s*Bot\s*追加指令)(?:[（(][^）)\n]{0,30}[）)])?\s*[：:]\s*"#,
            #"(?m)^\s*【(?:派单|返工|追加|自动接力)】\s*"#
        ]
        for p in inlinePrefixPatterns {
            text = replaceRegex(text, pattern: p, with: "")
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 清洗任务标题，剥离「老板原指令：全做，开干」等派单壳子，提炼简短可读主题
    public static func sanitizeTaskTitle(_ raw: String?, fallback: String, maxLength: Int = 24) -> String {
        guard let raw else { return truncate(fallback, maxLength: maxLength) }
        let stripped = stripDispatchTemplateNoise(raw)
        guard !stripped.isEmpty else { return truncate(fallback, maxLength: maxLength) }

        // 若包含类似「全做，开干。保持原有的功能不变。（Luna Agent 全局重构 Batch 1 返工复审）」的括号主题，优先提炼括号内核心主题
        let firstLine = stripped
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first(where: { !$0.isEmpty }) ?? stripped
        let genericDirectives = ["全做，开干", "全做,开干", "按你推荐的来", "去干", "保持原有的功能不变"]
        if genericDirectives.contains(where: { firstLine.contains($0) }) {
            if let regex = try? NSRegularExpression(pattern: #"[（(]([^）)]{4,48})[）)]"#),
               let match = regex.firstMatch(in: firstLine, range: NSRange(firstLine.startIndex..<firstLine.endIndex, in: firstLine)),
               let range = Range(match.range(at: 1), in: firstLine) {
                let extracted = String(firstLine[range]).trimmingCharacters(in: .whitespacesAndNewlines)
                if !extracted.isEmpty {
                    return truncate(extracted, maxLength: maxLength)
                }
            }
        }
        // 剥离前导 [标签] 外壳保留可读短名
        let cleaned = firstLine
            .replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "`", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty, !isProcessNoise(cleaned) else {
            return truncate(fallback, maxLength: maxLength)
        }
        return truncate(cleaned, maxLength: maxLength)
    }

    private static let verdictSignalKeywords = [
        "已办成", "核心结论", "结论", "已发布", "已推送", "已上传", "已完成", "已修复", "已通过",
        "PASS", "TestFlight", "Build", "需拍板", "请确认", "等你拍板", "等待确认", "失败", "阻断", "打回", "风险", "未验证"
    ]

    /// 清洗任意助手回复、错误消息或公告摘要，输出 1–2 行人话结论（<= maxLength 字）
    public static func sanitizeSummary(_ raw: String?, fallback: String, maxLength: Int = 80) -> String {
        guard let raw else { return truncate(fallback, maxLength: maxLength) }
        var text = LunaWorkNoiseFilter.stripEmbeddedThinkingBlocks(raw)
        text = stripDispatchTemplateNoise(text)
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return truncate(fallback, maxLength: maxLength) }

        // 先替换常见技术报错与工程黑话
        let low = text.lowercased()
        if low.contains("http 5") || low.contains("http 4") || low.contains("status code") || low.contains("bad gateway") || low.contains("timed out") || low.contains("timeout") || low.contains("nsurlerrordomain") || low.contains("connection refused") || low.contains("network connection") {
            return truncate(fallback, maxLength: maxLength)
        }
        if low.contains("exit code") || low.contains("traceback") || low.contains("exception:") || low.contains("fatal error") || low.contains("segfault") {
            return truncate(fallback, maxLength: maxLength)
        }

        // 剥离 JSON 代码块与行内代码
        text = replaceRegex(text, pattern: #"```[\s\S]*?```"#, with: " ")
        text = replaceRegex(text, pattern: #"`([^`]+)`"#, with: "$1")
        // 剥离 Markdown 链接 [文本](url) -> 文本
        text = replaceRegex(text, pattern: #"\[([^\]]+)\]\([^\)]+\)"#, with: "$1")
        // 剥离 URL 与本地绝对路径
        text = replaceRegex(text, pattern: #"https?://\S+"#, with: "")
        text = replaceRegex(text, pattern: #"(?:/[A-Za-z0-9._\-\u4e00-\u9fa5]+){2,}"#, with: "")
        // 剥离 JSON 对象片段
        text = replaceRegex(text, pattern: #"\{[^{}]{8,}\}"#, with: "")
        // 剥离 Markdown 标题/引用/加粗/列表前缀
        text = replaceRegex(text, pattern: #"(?m)^\s{0,3}(?:#{1,6}|>|-|\*|\d+\.)\s+"#, with: "")
        text = text
            .replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "__", with: "")
            .replacingOccurrences(of: "~~", with: "")
            .replacingOccurrences(of: "HTTP ", with: "")
            .replacingOccurrences(of: "统一通知接口", with: "同步提醒服务")
            .replacingOccurrences(of: "巡检接口", with: "后台巡检")
            .replacingOccurrences(of: "接口", with: "服务")

        // 过滤空行、过程噪音与纯派单空话，优先选取含结论/拍板信号词的关键行
        let lines = text
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && !isProcessNoise($0) }
        let selectedLines: [String]
        if let verdictLine = lines.first(where: { line in
            verdictSignalKeywords.contains(where: { line.localizedCaseInsensitiveContains($0) })
        }) {
            if let idx = lines.firstIndex(of: verdictLine), idx + 1 < lines.count, verdictLine.count < 26 {
                selectedLines = [verdictLine, lines[idx + 1]]
            } else {
                selectedLines = [verdictLine]
            }
        } else {
            selectedLines = Array(lines.prefix(2))
        }
        let joined = selectedLines.joined(separator: " ")
        let collapsed = replaceRegex(joined, pattern: #"\s+"#, with: " ").trimmingCharacters(in: .whitespacesAndNewlines)

        guard !collapsed.isEmpty, !isProcessNoise(collapsed) else {
            return truncate(fallback, maxLength: maxLength)
        }
        return truncate(collapsed, maxLength: maxLength)
    }

    public static func truncate(_ text: String, maxLength: Int) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > maxLength, maxLength > 2 else { return trimmed }
        let idx = trimmed.index(trimmed.startIndex, offsetBy: maxLength - 1)
        let prefix = String(trimmed[..<idx]).trimmingCharacters(in: CharacterSet(charactersIn: "，,、；;：: "))
        return prefix + "…"
    }

    private static let regexCache: NSCache<NSString, NSRegularExpression> = {
        let c = NSCache<NSString, NSRegularExpression>()
        c.countLimit = 64
        #if canImport(LunaCore)
        LunaCacheRegistry.shared.register(id: "notifications.copySanitizerRegex", cache: c)
        #endif
        return c
    }()

    private static func replaceRegex(_ input: String, pattern: String, with template: String) -> String {
        let regex: NSRegularExpression
        if let cached = regexCache.object(forKey: pattern as NSString) {
            regex = cached
        } else {
            guard let compiled = try? NSRegularExpression(pattern: pattern, options: []) else { return input }
            regexCache.setObject(compiled, forKey: pattern as NSString)
            regex = compiled
        }
        let range = NSRange(input.startIndex..<input.endIndex, in: input)
        return regex.stringByReplacingMatches(in: input, options: [], range: range, withTemplate: template)
    }
}

// MARK: - 确定性纯函数聚合引擎（可 100% 单元测试）

public enum LunaNotificationAggregator {
    /// 聚合键构造器
    public static func taskKey(botId: String, threadId: String) -> String {
        "task:\(botId):\(threadId)"
    }

    public static func triggerKey(ruleId: String) -> String {
        "trigger:\(ruleId)"
    }

    public static func automationKey(taskId: String) -> String {
        "automation:\(taskId)"
    }

    public static func groupBoardKey(postId: Int) -> String {
        "board:\(postId)"
    }

    public static func watchAlertKey(recordId: String) -> String {
        "watch:\(recordId)"
    }

    public static let interruptedBatchKey = "interrupted:batch"
    public static let quietQueueSummaryKey = "quiet:summary"

    /// 合并原始候选条目：按 id 去重（同任务以优先级更高或时间更新者为准，累计 mergedCount），应用水位线并按紧迫度+时间排序
    public static func aggregate(
        candidates: [LunaNotificationItem],
        watermarks: LunaNotificationWatermarkState
    ) -> [LunaNotificationItem] {
        var byKey: [String: LunaNotificationItem] = [:]

        for candidate in candidates {
            if let existing = byKey[candidate.id] {
                let mergedTotal = max(existing.mergedCount, candidate.mergedCount) + (existing.updatedAt != candidate.updatedAt || existing.summary != candidate.summary ? 1 : 0)
                // 同聚合键：若新旧时间接近（10 秒内），优先保留更紧急者（例如 P0 待拍板覆盖旧 P2）；否则保留最新状态（例如任务从 P0 完成转为 P2）
                let chooseCandidate: Bool
                if candidate.updatedAt > existing.updatedAt.addingTimeInterval(2) {
                    chooseCandidate = true
                } else if existing.updatedAt > candidate.updatedAt.addingTimeInterval(2) {
                    chooseCandidate = false
                } else {
                    chooseCandidate = candidate.priority <= existing.priority
                }
                let winner = chooseCandidate ? candidate : existing
                byKey[candidate.id] = LunaNotificationItem(
                    id: winner.id,
                    priority: winner.priority,
                    sourceName: winner.sourceName,
                    sourceBotId: winner.sourceBotId,
                    sourceSymbol: winner.sourceSymbol,
                    summary: winner.summary,
                    primaryActionTitle: winner.primaryActionTitle,
                    primaryAction: winner.primaryAction,
                    secondaryOpenAction: winner.secondaryOpenAction,
                    widgetSignature: winner.widgetSignature,
                    watchRecordId: winner.watchRecordId ?? existing.watchRecordId,
                    updatedAt: max(existing.updatedAt, candidate.updatedAt),
                    mergedCount: max(1, mergedTotal),
                    isRead: winner.isRead,
                    isArchived: winner.isArchived,
                    inlineStatusText: winner.inlineStatusText ?? existing.inlineStatusText
                )
            } else {
                byKey[candidate.id] = candidate
            }
        }

        var result: [LunaNotificationItem] = []
        result.reserveCapacity(byKey.count)

        for var item in byKey.values {
            let itemTs = item.updatedAt.timeIntervalSince1970

            // P0 需你拍板：永不因归档隐藏；若出现新的 widgetSignature 则自动突破已读水位线
            if item.priority == .needsDecision {
                item.isArchived = false
                let readWm = watermarks.readWatermarkByKey[item.id] ?? 0
                if let sig = item.widgetSignature, !sig.isEmpty {
                    let seenSig = watermarks.seenWidgetIdByKey[item.id]
                    item.isRead = (seenSig == sig) && (itemTs <= readWm)
                } else {
                    item.isRead = itemTs <= readWm
                }
            } else {
                let archiveWm = watermarks.archivedWatermarkByKey[item.id] ?? 0
                if archiveWm > 0 && itemTs <= archiveWm {
                    continue // 被水位线归档隐藏；一旦有更晚时间戳的新事件则自动突破浮出
                }
                item.isArchived = false
                let readWm = watermarks.readWatermarkByKey[item.id] ?? 0
                item.isRead = itemTs <= readWm
            }
            result.append(item)
        }

        result.sort { lhs, rhs in
            if lhs.priority != rhs.priority { return lhs.priority < rhs.priority }
            if lhs.isRead != rhs.isRead { return !lhs.isRead && rhs.isRead }
            return lhs.updatedAt > rhs.updatedAt
        }
        return result
    }

    /// 从持久化任务记录构造候选通知：P0 需你拍板仅由实时待确认态驱动，绝不将离线/历史 needsInput 升格为幽灵 P0
    public static func buildPersistedTaskCandidates(
        from records: [String: LunaPersistedTaskNotificationRecord],
        cutoffTimestamp: TimeInterval
    ) -> [LunaNotificationItem] {
        var result: [LunaNotificationItem] = []
        for rec in records.values where rec.updatedAt >= cutoffTimestamp {
            let outcomeRaw = rec.outcomeRaw.trimmingCharacters(in: .whitespacesAndNewlines)
            if outcomeRaw == "needsInput" {
                continue
            }
            let isFailed = (outcomeRaw == "failed")
            let priority: LunaNotificationPriority = isFailed ? .alert : .deliverable
            let actionTitle = isFailed ? "去重试" : "看成果"
            let openAction = LunaNotificationAction.openThread(botId: rec.botId, threadId: rec.threadId, isPrimary: rec.isPrimary)
            result.append(LunaNotificationItem(
                id: rec.aggregationKey,
                priority: priority,
                sourceName: rec.botName,
                sourceBotId: rec.botId.isEmpty ? nil : rec.botId,
                sourceSymbol: priority.badgeSymbol,
                summary: rec.summary,
                primaryActionTitle: actionTitle,
                primaryAction: openAction,
                secondaryOpenAction: openAction,
                updatedAt: Date(timeIntervalSince1970: rec.updatedAt),
                mergedCount: rec.mergedCount
            ))
        }
        return result
    }

    /// 找出已离开实时待确认集合的过期 needsInput 记录键，供 Store 持久化清理
    public static func staleNeedsInputRecordKeys(
        in records: [String: LunaPersistedTaskNotificationRecord],
        activeDecisionThreadIds: Set<String>
    ) -> [String] {
        records.compactMap { key, rec in
            guard rec.outcomeRaw == "needsInput" else { return nil }
            return activeDecisionThreadIds.contains(rec.threadId) ? nil : key
        }
    }

    /// 计算铃铛三态角标
    public static func badgeSummary(from items: [LunaNotificationItem]) -> (actionableCount: Int, hasAlert: Bool, hasUnreadDeliverable: Bool) {
        var actionable = 0
        var hasAlert = false
        var hasUnreadDeliverable = false
        for item in items {
            switch item.priority {
            case .needsDecision:
                actionable += 1
            case .alert:
                actionable += 1
                hasAlert = true
            case .deliverable:
                if !item.isRead { hasUnreadDeliverable = true }
            case .general:
                break
            }
        }
        return (actionable, hasAlert, hasUnreadDeliverable)
    }
}

// MARK: - 公共交互卡免输入直确助手（聊天顶条 & 通知中心 100% 复用）

public enum LunaWidgetQuickSubmitHelper {
    /// 安全硬闸门：必须有 recommendedQuickAction、无需先输入、且作用域内无未填必填 Input/Textarea
    public static func eligibleQuickAction(for root: LunaWidgetNode?) -> LunaWidgetNode.RecommendedQuickAction? {
        guard let root, let quick = root.recommendedQuickAction, !quick.requiresUserInputFirst else {
            return nil
        }
        let allowedFields = root.fieldNamesInScope(for: quick.ref)
        let initialValues = root.collectInitialFieldValues()
        var hasUnfilledInput = false
        root.walk { node in
            guard !hasUnfilledInput else { return }
            let isTextField = (node.type == "Input" || node.type == "Textarea")
            guard isTextField, let name = node.name, !name.isEmpty, allowedFields.contains(name) else { return }
            // 仅在必填且无初始值时拦截；备注框不拦截
            if node.required == true && !node.isNoteTextInputNode {
                let val = initialValues[name]?.textValue.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                if val.isEmpty { hasUnfilledInput = true }
            }
        }
        return hasUnfilledInput ? nil : quick
    }

    @MainActor
    public static func submit(
        bot: LunaMausBot,
        threadId: String,
        message: LunaMausMessage,
        quick: LunaWidgetNode.RecommendedQuickAction
    ) async -> (ok: Bool, errorMessage: String?) {
        let root = message.widget?.root
        let allowed = root?.fieldNamesInScope(for: quick.ref) ?? []
        let initial = root?.collectInitialFieldValues() ?? [:]
        var scopedValues: [String: LunaWidgetFieldValue] = [:]
        for name in allowed {
            if let val = initial[name] { scopedValues[name] = val }
        }
        return await LunaMausBotStore.shared.submitWidgetAction(
            to: bot,
            threadId: threadId,
            messageId: message.id,
            ref: quick.ref,
            label: quick.label,
            rev: message.widget?.rev,
            values: scopedValues,
            other: [:],
            extraNote: nil,
            recordedNote: nil
        )
    }
}
