import Foundation

// MARK: - 实时动态步骤与过程记录模型（纯值类型，零 Timer，单线程隔离）

public struct LunaLiveActivityStep: Identifiable, Equatable, Hashable, Sendable {
    public let id: String
    public var title: String
    public var detail: String?
    public var isDone: Bool
    public var isFailed: Bool
    public let at: Date

    public init(id: String = UUID().uuidString, title: String, detail: String? = nil, isDone: Bool = false, isFailed: Bool = false, at: Date = Date()) {
        self.id = id
        self.title = title
        self.detail = detail
        self.isDone = isDone
        self.isFailed = isFailed
        self.at = at
    }

    public var displayLine: String {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let d = detail?.trimmingCharacters(in: .whitespacesAndNewlines), !d.isEmpty else { return cleanTitle }
        if cleanTitle.contains(d) || d.contains(cleanTitle) { return d.count >= cleanTitle.count ? d : cleanTitle }
        return "\(cleanTitle) · \(d)"
    }
}

public struct LunaLiveTurnActivity: Equatable, Sendable {
    public enum Phase: Equatable, Sendable {
        case sending, processing, failed(String)
    }

    public let id: String
    public let startedAt: Date
    public var phase: Phase
    public var currentStatusText: String
    public var steps: [LunaLiveActivityStep]

    public init(id: String = UUID().uuidString, startedAt: Date = Date(), phase: Phase = .sending, currentStatusText: String = "收到，正在处理…", steps: [LunaLiveActivityStep] = []) {
        self.id = id
        self.startedAt = startedAt
        self.phase = phase
        self.currentStatusText = currentStatusText
        self.steps = steps
    }

    public var isFailed: Bool { if case .failed = phase { return true }; return false }
    public var failureMessage: String? { if case .failed(let msg) = phase { return msg }; return nil }
}

public struct LunaCompletedProcessRecord: Equatable, Sendable {
    public let steps: [LunaLiveActivityStep]
    public let durationSeconds: Int?
    public let changedFiles: [String]

    public init(steps: [LunaLiveActivityStep], durationSeconds: Int? = nil, changedFiles: [String] = []) {
        self.steps = steps
        self.durationSeconds = durationSeconds
        self.changedFiles = changedFiles
    }

    public var stepCount: Int { steps.count }

    public var summaryLabel: String {
        var parts: [String] = []
        if stepCount > 0 { parts.append("完成了 \(stepCount) 步操作") }
        else if !changedFiles.isEmpty { parts.append("改动了 \(changedFiles.count) 个文件") }
        else { parts.append("已完成处理") }
        if let secs = durationSeconds, secs > 0 {
            parts.append(secs < 60 ? "\(secs)秒" : "\(secs / 60)分\(String(format: "%02d", secs % 60))秒")
        }
        return parts.joined(separator: " · ")
    }

    public static func fromDigest(_ digest: LunaMausDigest) -> LunaCompletedProcessRecord {
        var steps: [LunaLiveActivityStep] = []
        if let tools = digest.tools, !tools.isEmpty {
            steps = tools.enumerated().map { idx, tool in
                let count = max(tool.count ?? 1, 1)
                let base = LunaFriendlyActionTranslator.translateToolName(tool.name)
                return LunaLiveActivityStep(
                    id: "digest-\(idx)-\(tool.name)",
                    title: count > 1 ? "\(base)（\(count) 次）" : base,
                    detail: LunaFriendlyActionTranslator.cleanShortTarget(tool.sample, fallbackToolName: tool.name),
                    isDone: true,
                    isFailed: (tool.failed ?? 0) > 0
                )
            }
        } else if let calls = digest.toolCalls, calls > 0 {
            steps = [LunaLiveActivityStep(id: "digest-total", title: "执行了 \(calls) 步操作", isDone: true)]
        }
        let secs = digest.durationMs.flatMap { $0 >= 500 ? max(1, Int(($0 / 1000.0).rounded())) : nil }
        return LunaCompletedProcessRecord(steps: steps, durationSeconds: secs, changedFiles: digest.files?.changed ?? [])
    }
}

// MARK: - 统一大白话中文动作翻译器（数据表驱动，彻底屏蔽英文工具名与过程摘要）

public enum LunaFriendlyActionTranslator {
    private static let leadingActionPrefixRegex = try? NSRegularExpression(pattern: #"^(正在|已执行|执行|调用)[:：\s]*"#)
    private static let allowedCodeExts: Set<String> = ["swift", "md", "json", "yaml", "yml", "plist", "ts", "tsx", "js", "mjs", "py", "sh", "html", "css"]

    private static let toolNameRules: [([String], String)] = [
        (["run_command", "shell", "bash", "zsh", "sh", "exec", "terminal", "vm_exec", "command", "run_script", "script", "manage_task"], "检查系统与代码"),
        (["read_file", "view_file", "open_file", "cat", "grep", "ripgrep", "find_by_name", "list_dir", "glob", "ls", "search_files", "codebase", "inspect", "read_resource", "list_resources", "tool_result_read", "what_changed", "extract", "decide"], "查看资料与代码"),
        (["edit_file", "write_file", "replace_file", "multi_replace", "apply_patch", "patch", "save_file", "create_file", "delete_file"], "修改文件"),
        (["coordinate_bots", "invoke_subagent", "define_subagent", "manage_subagents", "send_message", "delegate", "assign", "swarm", "burst", "start_thread"], "安排同事处理"),
        (["search_web", "web_search", "fetch_url", "read_url", "tavily", "agent_browser", "browser_", "http_get", "curl"], "联网查资料"),
        (["memory_update", "session_search", "memory_log", "team_memory", "recall", "memory"], "查阅或更新记忆"),
        (["data_load", "data_sql", "data_describe", "data_show", "data_export", "sql"], "分析数据与图表"),
        (["list_bots", "list_threads", "assignment_status", "list_rooms", "list_room_targets", "list_models", "trigger_info", "list_waits", "update_steps", "check_back", "wait_until", "schedule"], "更新任务进度"),
        (["post_to_room", "post_to_thread", "message_person", "feishu", "lark", "notify", "ask_question"], "同步消息"),
        (["show_html", "publish_page", "attach_file", "show_widget", "show_draft", "image", "run_workflow", "skill_manage", "skills_list", "app_settings", "mcp_server"], "整理交付结果"),
        (["thinking", "reasoning", "thought", "analysis", "plan", "planning"], "整理思路")
    ]

    private static let exactStatusMap: [String: String] = [
        "running": "运行中", "in_progress": "运行中", "active": "运行中",
        "working": "处理中", "busy": "处理中", "processing": "处理中",
        "queued": "排队中", "pending": "排队中", "scheduled": "排队中",
        "done": "已完成", "completed": "已完成", "finished": "已完成", "succeeded": "已完成", "success": "已完成",
        "failed": "失败", "error": "失败", "errored": "失败",
        "thinking": "整理思路中", "reasoning": "整理思路中", "planning": "整理思路中", "analyzing": "整理思路中",
        "waiting": "等待协同", "waiting_delegate": "等待协同", "delegating": "等待协同", "delegated": "等待协同",
        "needs_input": "等待确认", "blocked": "等待确认", "waiting_user": "等待确认",
        "paused": "已暂缓", "suspended": "已暂缓",
        "stuck": "已卡住", "stalled": "已卡住",
        "cancelled": "已停止", "canceled": "已停止", "aborted": "已停止", "stopped": "已停止",
        "idle": "待命", "ready": "待命"
    ]

    private static let fuzzyStatusRules: [([String], String)] = [
        (["run", "work"], "运行中"), (["queue", "pend"], "排队中"),
        (["done", "complet", "finish"], "已完成"), (["fail", "err"], "失败"),
        (["think", "reason"], "整理思路中"), (["wait", "delegat"], "等待协同")
    ]

    private static let processKindMap: [String: String] = [
        "thinking": "思考过程", "reasoning": "思考过程", "thought": "思考过程", "analysis": "思考过程",
        "tool": "工具操作", "tool_call": "工具操作", "tool_use": "工具操作", "tool_result": "工具操作", "tool_output": "工具操作",
        "progress": "执行进度", "status": "执行进度", "step": "执行进度",
        "system": "过程记录", "log": "过程记录", "trace": "过程记录", "debug": "过程记录",
        "digest": "操作摘要"
    ]

    private static let activityRules: [([String], String)] = [
        (["think", "reason", "plan", "analy"], "正在整理思路…"),
        (["tool", "exec", "shell", "command"], "正在检查系统与代码…"),
        (["delegat", "wait", "coord"], "正在安排同事处理…"),
        (["search", "web", "browse"], "正在联网查资料…"),
        (["writ", "stream", "reply", "generat", "respond"], "正在组织回复…"),
        (["queue", "pending"], "排队中…"),
        (["fail", "error"], "执行遇到异常"),
        (["done", "complet", "finish"], "已完成"),
        (["work", "run", "busy", "process"], "运行中…")
    ]

    private static let englishSummaryRules: [([String], String)] = [
        (["testflight", "altool"], "上传 TestFlight"),
        (["archive", "xcodebuild", "export ipa", "release build"], "编译打包应用"),
        (["healthkit", "privacy", "entitlement"], "核验权限与隐私配置"),
        (["git status", "git diff", "git log", "commit", "push"], "核对代码仓库状态"),
        (["coordinate", "subagent", "delegate", "teammate"], "安排同事处理"),
        (["test", "verify", "validate", "audit"], "检查并核验结果"),
        (["measure", "baseline", "profile", "benchmark", "analyz"], "分析当前状态"),
        (["search", "grep", "find", "scan", "list"], "检索相关内容"),
        (["read", "inspect", "view", "check", "review"], "查看资料与代码"),
        (["edit", "write", "patch", "update", "fix", "refactor", "implement", "clean"], "修改并优化代码"),
        (["build", "compil"], "编译检查代码"),
        (["deploy", "restart", "launch"], "部署与重启服务"),
        (["fetch", "download", "sync", "refresh"], "同步最新数据"),
        (["think", "reason", "plan"], "整理思路")
    ]

    private static let errorMessageRules: [([String], String)] = [
        (["timed out", "timeout"], "请求超时，可能网络较慢，请稍后重试。"),
        (["offline", "not connected to the internet", "network connection was lost"], "网络连接中断，请检查网络后重试。"),
        (["could not connect", "cannot connect", "connection refused"], "暂时连不上服务，请稍后重试。"),
        (["unauthorized", "401", "403", "forbidden"], "访问密钥未生效，请在设置中重新配置或扫码同步。"),
        (["rate limit", "429", "too many requests"], "当前请求较频繁，请稍等片刻再试。"),
        (["cancel"], "操作已取消。")
    ]

    private static func isCleanChinese(_ text: String) -> Bool {
        LunaWorkNoiseFilter.containsCJK(text) && !LunaWorkNoiseFilter.isPredominantlyEnglish(text)
    }

    private static func matchRules(_ lower: String, _ rules: [([String], String)], suffixMatch: Bool = false) -> String? {
        for (keys, label) in rules {
            if keys.contains(where: { suffixMatch ? (lower == $0 || lower.hasSuffix("_\($0)") || lower.contains($0)) : lower.contains($0) }) {
                return label
            }
        }
        return nil
    }

    public static func translateToolName(_ rawName: String?) -> String {
        let trimmed = (rawName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "处理相关操作" }
        if isCleanChinese(trimmed) { return String(trimmed.prefix(24)) }
        let lower = trimmed.lowercased().replacingOccurrences(of: "-", with: "_").replacingOccurrences(of: ".", with: "_")
        return matchRules(lower, toolNameRules, suffixMatch: true) ?? "处理相关操作"
    }

    public static func translateStatusWord(_ raw: String?) -> String {
        let trimmed = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        if isCleanChinese(trimmed) { return trimmed }
        let lower = trimmed.lowercased().replacingOccurrences(of: "-", with: "_").replacingOccurrences(of: " ", with: "_")
        return exactStatusMap[lower] ?? matchRules(lower, fuzzyStatusRules) ?? "处理中"
    }

    public static func translateProcessKind(_ kind: String?) -> String {
        let lower = (kind ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return processKindMap[lower] ?? "中间过程"
    }

    public static func translateActivity(_ rawActivity: String?) -> String {
        let trimmed = (rawActivity ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "收到，正在处理…" }
        let lower = trimmed.lowercased()
        if lower == "idle" || lower == "ready" { return "在线待命" }
        if let mapped = matchRules(lower, activityRules) { return mapped }
        if isCleanChinese(trimmed) && !LunaWorkNoiseFilter.isInternalDispatchNoise(trimmed) {
            return String(trimmed.prefix(28))
        }
        return "正在处理中…"
    }

    public static func translateEnglishSummaryToChinese(_ raw: String) -> String? {
        let lower = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !lower.isEmpty else { return nil }
        if lower.contains("upload") && lower.contains("ipa") { return "上传 TestFlight" }
        return matchRules(lower, englishSummaryRules)
    }

    public static func sanitizeProcessText(_ raw: String?, fallback: String? = nil) -> String? {
        guard let cleaned = LunaWorkNoiseFilter.cleanDisplayText(raw),
              let firstLine = cleaned.components(separatedBy: .newlines).map({ $0.trimmingCharacters(in: .whitespacesAndNewlines) }).first(where: { !$0.isEmpty }) else {
            return fallback
        }
        if isCleanChinese(firstLine) { return String(firstLine.prefix(64)) }
        return translateEnglishSummaryToChinese(firstLine) ?? fallback
    }

    public static func translateErrorMessage(_ raw: String?, fallback: String = "执行遇到异常，请稍后重试。") -> String {
        let trimmed = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return fallback }
        if isCleanChinese(trimmed) { return trimmed }
        return matchRules(trimmed.lowercased(), errorMessageRules) ?? fallback
    }

    public static func cleanShortTarget(_ rawSummary: String?, fallbackToolName: String? = nil) -> String? {
        guard let cleaned = LunaWorkNoiseFilter.cleanDisplayText(rawSummary),
              let firstLine = cleaned.components(separatedBy: .newlines).map({ $0.trimmingCharacters(in: .whitespacesAndNewlines) }).first(where: { !$0.isEmpty }) else {
            return nil
        }
        if ["{", "[", "$ ", "cd ", "git ", "xcodebuild"].contains(where: firstLine.hasPrefix)
            || firstLine.contains(" && ") || firstLine.contains(" | ") || firstLine.contains("--") {
            return nil
        }

        let base = fallbackToolName.map(translateToolName)
        if isCleanChinese(firstLine) {
            let label: String
            if let regex = leadingActionPrefixRegex {
                label = regex.stringByReplacingMatches(in: firstLine, range: NSRange(firstLine.startIndex..<firstLine.endIndex, in: firstLine), withTemplate: "").trimmingCharacters(in: .whitespacesAndNewlines)
            } else {
                label = firstLine
            }
            guard !label.isEmpty, label != base else { return nil }
            return String(label.prefix(22))
        }

        if firstLine.contains("/") && !firstLine.contains(" ") {
            let lastComp = (firstLine as NSString).lastPathComponent
            let ext = (lastComp as NSString).pathExtension.lowercased()
            if !lastComp.isEmpty && lastComp.count <= 28 && allowedCodeExts.contains(ext) { return lastComp }
        }

        if let mapped = translateEnglishSummaryToChinese(firstLine), mapped != base { return mapped }
        return nil
    }

    public static func makeFriendlyStep(toolName: String?, summary: String? = nil, target: String? = nil) -> (title: String, detail: String?) {
        let baseTitle = translateToolName(toolName)
        let candidate = cleanShortTarget(target, fallbackToolName: toolName) ?? cleanShortTarget(summary, fallbackToolName: toolName)
        if let candidate, LunaWorkNoiseFilter.containsCJK(candidate), candidate.count >= 4,
           ["处理相关操作", "检查系统与代码", "查看资料与代码"].contains(baseTitle) {
            return (candidate, nil)
        }
        return (baseTitle, candidate)
    }
}
