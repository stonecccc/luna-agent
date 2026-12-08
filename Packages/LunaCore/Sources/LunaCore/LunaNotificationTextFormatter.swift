import Foundation

/// 统一极简通知阶段（本地通知、灵动岛、手表通知共用）
public enum LunaNotificationStage: String, Codable, Hashable, Sendable {
    case inProgress
    case completed
    case needsConfirmation
    case failed
    case stopped

    /// 统一极简阶段文案（用于通知标题与灵动岛展开态/锁屏徽章）
    public var label: String {
        switch self {
        case .inProgress: return "进行中"
        case .completed: return "已完成"
        case .needsConfirmation: return "等你确认"
        case .failed: return "出错了"
        case .stopped: return "已停止"
        }
    }

    /// 灵动岛紧凑态标签（严格 ≤ 3 字，绝不截断）
    public var compactLabel: String {
        switch self {
        case .inProgress: return "进行中"
        case .completed: return "已完成"
        case .needsConfirmation: return "待确认"
        case .failed: return "出错了"
        case .stopped: return "已停止"
        }
    }
}

/// 统一格式化后的通知三要素（标题 = 机器人名 · 极简阶段，副标题 = 可选短主题，正文 = 一句话说清干了什么）
public struct LunaFormattedNotification: Equatable, Sendable {
    public let title: String
    public let subtitle: String
    public let body: String

    public init(title: String, subtitle: String = "", body: String) {
        self.title = title
        self.subtitle = subtitle
        self.body = body
    }
}

/// 统一中文极简通知文案格式化器 + 英文系统句/技术黑话拦截兜底（跨平台纯函数，100% 可单测）
public enum LunaNotificationTextFormatter {
    /// 已知英文系统占位句 / 内部状态句（命中即拦截，绝不透出给用户）
    private static let blockedSystemSentences: [String] = [
        "nothing is running in this conversation",
        "nothing is running",
        "nothing running",
        "no active run",
        "no active task",
        "no running task",
        "no task running",
        "not running",
        "conversation is idle",
        "session is idle",
        "agent is idle",
        "bot is idle",
        "ready for input",
        "waiting for user",
        "waiting for input",
        "awaiting user",
        "awaiting approval",
        "awaiting confirmation",
        "needs input",
        "needs_input",
        "task completed",
        "task finished",
        "task done",
        "job completed",
        "job finished",
        "run completed",
        "run finished",
        "turn completed",
        "turn finished",
        "execution completed",
        "completed successfully",
        "finished successfully",
        "operation completed",
        "request completed",
        "new thread",
        "untitled",
        "untitled thread",
        "background task"
    ]

    private static let blockedExactNoise: Set<String> = [
        "开始思考", "正在思考", "思考中", "正在调用工具", "排队中", "正常心跳",
        "heartbeat", "ping", "pong", "ok", "okay", "done", "idle", "ready",
        "success", "succeeded", "completed", "finished", "failed", "error",
        "cancelled", "canceled", "aborted", "stopped", "running", "working",
        "pending", "queued", "none", "null", "nil", "n/a", "收到", "你好", "在的", "在呢"
    ]

    private static let blockedTechnicalTokens: [String] = [
        "http 5", "http 4", "status code", "statuscode", "bad gateway",
        "timed out", "timeout", "nsurlerrordomain", "connection refused",
        "network connection", "exit code", "traceback", "exception:",
        "fatal error", "segfault", "error domain=", "nserror",
        "stacktrace", "localhost", "bearer ", "http://", "https://",
        "ftp://", "ssh://", "file://"
    ]

    private static let verdictSignalKeywords: [String] = [
        "已办成", "核心结论", "结论", "已发布", "已推送", "已上传", "已完成", "已修复", "已通过",
        "已上线", "已更新", "已生成", "已整理", "已同步", "需拍板", "请确认", "等你确认",
        "等你拍板", "等待确认", "失败", "出错", "阻断", "打回", "风险", "未验证"
    ]

    nonisolated(unsafe) private static let regexCache: NSCache<NSString, NSRegularExpression> = {
        let c = NSCache<NSString, NSRegularExpression>()
        c.countLimit = 64
        return c
    }()

    /// 判断文本是否包含中文汉字
    public static func containsCJK(_ text: String) -> Bool {
        text.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) }
    }

    /// 拦截英文系统句、纯英文句、英文占比过高句与技术报错原文
    public static func isBlockedEnglishOrSystemSentence(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return true }

        let normalized = trimmed
            .lowercased()
            .trimmingCharacters(in: CharacterSet.punctuationCharacters.union(.whitespacesAndNewlines))
        if normalized.isEmpty { return true }

        if blockedExactNoise.contains(normalized) { return true }
        if blockedSystemSentences.contains(where: { normalized == $0 || normalized.contains($0) }) {
            return true
        }
        if blockedTechnicalTokens.contains(where: { normalized.contains($0) }) {
            return true
        }
        if normalized.hasPrefix("正在调用") || normalized.hasPrefix("calling tool") || normalized.hasPrefix("thinking") {
            return true
        }

        // 统计中文汉字与拉丁字母数量：纯英文（无中文）直接拦截；英文占绝对主导的长句也拦截
        var cjkCount = 0
        var latinCount = 0
        for scalar in trimmed.unicodeScalars {
            if (0x4E00...0x9FFF).contains(scalar.value) {
                cjkCount += 1
            } else if (0x41...0x5A).contains(scalar.value) || (0x61...0x7A).contains(scalar.value) {
                latinCount += 1
            }
        }
        if cjkCount == 0 { return true }
        if latinCount >= 24 && latinCount > cjkCount * 3 { return true }
        return false
    }

    /// 清洗机器人名称
    public static func sanitizeBotName(_ raw: String?, fallback: String = "Luna 助手", maxLength: Int = 14) -> String {
        let trimmed = (raw ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "`", with: "")
        guard !trimmed.isEmpty else { return fallback }
        return truncate(trimmed, maxLength: maxLength)
    }

    /// 剥离主 Bot 派单/返工/追加模板壳子
    public static func stripDispatchTemplateNoise(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return "" }

        let templateLinePatterns = [
            #"(?m)^\s*\[From\s+@[^\]]+\][^\n]*$"#,
            #"(?m)^\s*Done\s+when\s*:\s*[^\n]*$"#,
            #"(?m)^\s*Brief\s+from\s+@[^\n]*$"#,
            #"(?m)^\s*(?:老板原指令|老板追加指令|主\s*Bot\s*派发指令|主\s*Bot\s*定向返工指令|主\s*Bot\s*追加指令)(?:[（(][^）)\n]{0,30}[）)])?\s*[：:]\s*$"#
        ]
        for p in templateLinePatterns {
            text = replaceRegex(text, pattern: p, with: "")
        }

        let inlinePrefixPatterns = [
            #"(?m)^\s*(?:老板原指令|老板追加指令|主\s*Bot\s*派发指令|主\s*Bot\s*定向返工指令|主\s*Bot\s*追加指令)(?:[（(][^）)\n]{0,30}[）)])?\s*[：:]\s*"#,
            #"(?m)^\s*【(?:派单|返工|追加|自动接力)】\s*"#
        ]
        for p in inlinePrefixPatterns {
            text = replaceRegex(text, pattern: p, with: "")
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 清洗任务主题：剥离派单壳子、去掉生硬方括号标签，拦截英文占位名
    public static func sanitizeTaskTitle(_ raw: String?, fallback: String = "", maxLength: Int = 22) -> String {
        guard let raw else { return truncate(fallback, maxLength: maxLength) }
        let stripped = stripDispatchTemplateNoise(raw)
        guard !stripped.isEmpty else { return truncate(fallback, maxLength: maxLength) }

        let firstLine = stripped
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first(where: { !$0.isEmpty }) ?? stripped

        let genericDirectives = ["全做，开干", "全做,开干", "按你推荐的来", "去干", "保持原有的功能不变"]
        if genericDirectives.contains(where: { firstLine.contains($0) }) {
            if let extracted = firstCaptureGroup(in: firstLine, pattern: #"[（(]([^）)]{4,48})[）)]"#),
               !extracted.isEmpty,
               !isBlockedEnglishOrSystemSentence(extracted) {
                return truncate(extracted, maxLength: maxLength)
            }
        }

        // 将前导 [标签] / 【标签】 转为简洁可读形式（如 "[项目] 接入优化" -> "项目：接入优化"）
        var cleaned = replaceRegex(firstLine, pattern: #"^\s*[\[【]([^\]】]{1,12})[\]】]\s*"#, with: "$1：")
        cleaned = cleaned
            .replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "`", with: "")
            .trimmingCharacters(in: CharacterSet(charactersIn: "：: ").union(.whitespacesAndNewlines))

        guard !cleaned.isEmpty, !isBlockedEnglishOrSystemSentence(cleaned) else {
            return truncate(fallback, maxLength: maxLength)
        }
        return truncate(cleaned, maxLength: maxLength)
    }

    /// 清洗一段候选正文摘要：去 Markdown/路径/URL/英文系统句，输出 1 句干净中文（无有效中文时返回 nil）
    public static func cleanSummaryText(_ raw: String?, maxLength: Int = 64) -> String? {
        guard let raw else { return nil }
        var text = stripDispatchTemplateNoise(raw).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }

        // 剥离代码块、行内代码、Markdown 链接、URL、绝对路径、JSON 片段、Markdown 符号
        text = replaceRegex(text, pattern: #"```[\s\S]*?```"#, with: " ")
        text = replaceRegex(text, pattern: #"`([^`]+)`"#, with: "$1")
        text = replaceRegex(text, pattern: #"\[([^\]]+)\]\([^\)]+\)"#, with: "$1")
        text = replaceRegex(text, pattern: #"https?://\S+"#, with: "")
        text = replaceRegex(text, pattern: #"(?:/[A-Za-z0-9._\-\u4e00-\u9fa5]+){2,}"#, with: "")
        text = replaceRegex(text, pattern: #"\{[^{}]{8,}\}"#, with: "")
        text = replaceRegex(text, pattern: #"(?m)^\s{0,3}(?:#{1,6}|>|-|\*|\d+\.)\s+"#, with: "")
        text = text
            .replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "__", with: "")
            .replacingOccurrences(of: "~~", with: "")
            .replacingOccurrences(of: "HTTP ", with: "")
            .replacingOccurrences(of: "统一通知接口", with: "同步提醒服务")
            .replacingOccurrences(of: "巡检接口", with: "后台巡检")
            .replacingOccurrences(of: "接口", with: "服务")

        // 逐行过滤掉英文系统句、技术报错行和过程噪音行
        let lines = text
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && !isBlockedEnglishOrSystemSentence($0) }

        guard !lines.isEmpty else { return nil }

        let selectedLines: [String]
        if let verdictLine = lines.first(where: { line in
            verdictSignalKeywords.contains(where: { line.localizedCaseInsensitiveContains($0) })
        }) {
            if let idx = lines.firstIndex(of: verdictLine), idx + 1 < lines.count, verdictLine.count < 22 {
                selectedLines = [verdictLine, lines[idx + 1]]
            } else {
                selectedLines = [verdictLine]
            }
        } else {
            selectedLines = [lines[0]]
        }

        let joined = selectedLines.joined(separator: " ")
        let collapsed = replaceRegex(joined, pattern: #"\s+"#, with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard !collapsed.isEmpty, !isBlockedEnglishOrSystemSentence(collapsed) else {
            return nil
        }
        return truncate(collapsed, maxLength: maxLength)
    }

    /// 按阶段与任务主题生成干净的中文兜底正文（绝不出现英文）
    public static func defaultBody(for stage: LunaNotificationStage, taskTitle: String? = nil) -> String {
        let cleanTitle = sanitizeTaskTitle(taskTitle, fallback: "", maxLength: 18)
        switch stage {
        case .inProgress:
            return cleanTitle.isEmpty ? "正在处理当前任务…" : "正在处理「\(cleanTitle)」…"
        case .completed:
            return cleanTitle.isEmpty ? "已处理完成，点开查看结果" : "已完成「\(cleanTitle)」，点开查看结果"
        case .needsConfirmation:
            return cleanTitle.isEmpty ? "有事项等你确认，点开处理" : "「\(cleanTitle)」等你确认，点开处理"
        case .failed:
            return cleanTitle.isEmpty ? "处理出错了，点开查看原因并重试" : "「\(cleanTitle)」出错了，点开查看原因"
        case .stopped:
            return cleanTitle.isEmpty ? "任务已停止" : "「\(cleanTitle)」已停止"
        }
    }

    /// 统一构造极简通知三要素：
    /// - title: `{机器人名} · {极简阶段}`
    /// - subtitle: 仅当有独立短主题且与正文互补时填充，避免重复
    /// - body: 一句话说清干了什么（绝不出现英文系统句）
    public static func formatNotification(
        botName: String?,
        stage: LunaNotificationStage,
        taskTitle: String?,
        summary: String?,
        maxBodyLength: Int = 60
    ) -> LunaFormattedNotification {
        let cleanBot = sanitizeBotName(botName)
        let title = "\(cleanBot) · \(stage.label)"
        let cleanTask = sanitizeTaskTitle(taskTitle, fallback: "", maxLength: 22)
        let cleanedSummary = cleanSummaryText(summary, maxLength: maxBodyLength)

        if let body = cleanedSummary, !body.isEmpty {
            let shouldShowSubtitle = !cleanTask.isEmpty
                && cleanTask != body
                && !body.hasPrefix(cleanTask)
                && !body.contains("「\(cleanTask)」")
            return LunaFormattedNotification(
                title: title,
                subtitle: shouldShowSubtitle ? cleanTask : "",
                body: body
            )
        }

        // 无有效摘要时，直接把任务主题融进正文一句话说清，不额外堆叠重复副标题
        let fallbackBody = defaultBody(for: stage, taskTitle: cleanTask)
        return LunaFormattedNotification(
            title: title,
            subtitle: "",
            body: truncate(fallbackBody, maxLength: maxBodyLength)
        )
    }

    /// 清洗手表/通用外部通知的标题与正文，确保绝不透出英文系统句
    public static func sanitizeExternalNotification(
        title: String?,
        body: String?,
        isError: Bool
    ) -> (title: String, body: String) {
        let fallbackTitle = isError ? "后台提醒 · 出错了" : "Luna 助手 · 已完成"
        let cleanTitle = sanitizeTaskTitle(title, fallback: fallbackTitle, maxLength: 24)
        let stage: LunaNotificationStage = isError ? .failed : .completed
        let cleanBody = cleanSummaryText(body, maxLength: 60) ?? defaultBody(for: stage)
        return (cleanTitle, cleanBody)
    }

    public static func truncate(_ text: String, maxLength: Int) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > maxLength, maxLength > 2 else { return trimmed }
        let idx = trimmed.index(trimmed.startIndex, offsetBy: maxLength - 1)
        let prefix = String(trimmed[..<idx]).trimmingCharacters(in: CharacterSet(charactersIn: "，,、；;：: "))
        return prefix + "…"
    }

    private static func firstCaptureGroup(in input: String, pattern: String) -> String? {
        guard let regex = compiledRegex(pattern) else { return nil }
        let range = NSRange(input.startIndex..<input.endIndex, in: input)
        guard let match = regex.firstMatch(in: input, options: [], range: range),
              match.numberOfRanges > 1,
              let groupRange = Range(match.range(at: 1), in: input) else {
            return nil
        }
        return String(input[groupRange]).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func replaceRegex(_ input: String, pattern: String, with template: String) -> String {
        guard let regex = compiledRegex(pattern) else { return input }
        let range = NSRange(input.startIndex..<input.endIndex, in: input)
        return regex.stringByReplacingMatches(in: input, options: [], range: range, withTemplate: template)
    }

    private static func compiledRegex(_ pattern: String) -> NSRegularExpression? {
        if let cached = regexCache.object(forKey: pattern as NSString) {
            return cached
        }
        guard let compiled = try? NSRegularExpression(pattern: pattern, options: []) else {
            return nil
        }
        regexCache.setObject(compiled, forKey: pattern as NSString)
        return compiled
    }
}
