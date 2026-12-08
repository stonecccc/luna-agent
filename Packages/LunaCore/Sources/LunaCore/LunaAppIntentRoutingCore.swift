import Foundation


/// 速记/待办类型（用于 App Intents、快捷指令与深度链接路由）
public enum LunaQuickCaptureKind: String, CaseIterable, Codable, Hashable, Sendable {
    case note = "note"
    case todo = "todo"

    public var displayTitle: String {
        switch self {
        case .note: return "速记"
        case .todo: return "待办"
        }
    }

    public var systemImage: String {
        switch self {
        case .note: return "note.text"
        case .todo: return "checklist"
        }
    }

    public static func fromQueryValue(_ raw: String?) -> LunaQuickCaptureKind {
        let cleaned = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch cleaned {
        case "note", "memo", "速记", "记录":
            return .note
        case "todo", "task", "待办", "任务":
            return .todo
        default:
            return .todo
        }
    }
}

/// App Intents / 侧面操作按钮 / Siri 统一应用内路由动作
public enum LunaAppIntentRoute: Equatable, Sendable {
    /// 给 Luna 发一句话（可选附带文本或直接拉起语音输入）
    case askLuna(message: String?, startVoice: Bool)
    /// 查看 Luna 当前进度（可选直接聚焦待拍板事项）
    case checkProgress(filterNeedsAttention: Bool)
    /// 新建一条速记或待办（留空时打开新建弹窗）
    case createQuickNote(content: String?, kind: LunaQuickCaptureKind)
    /// 一键语音速记（从锁屏或控制中心直达语音日记/速记页面）
    case voiceDiary
}

/// 进度摘要快照（用于 Siri 播报与快捷指令输出，零技术词、零个人数据硬编码）
public struct LunaProgressSummarySnapshot: Equatable, Sendable {
    public let isConfigured: Bool
    public let isConnected: Bool
    public let activeTaskTitles: [String]
    public let attentionTaskTitles: [String]

    public init(
        isConfigured: Bool,
        isConnected: Bool,
        activeTaskTitles: [String],
        attentionTaskTitles: [String]
    ) {
        self.isConfigured = isConfigured
        self.isConnected = isConnected
        self.activeTaskTitles = activeTaskTitles
        self.attentionTaskTitles = attentionTaskTitles
    }

    public var activeCount: Int { activeTaskTitles.count }
    public var attentionCount: Int { attentionTaskTitles.count }
}

/// 速记/待办规范化载荷
public struct LunaQuickNotePayload: Equatable, Sendable {
    public let title: String
    public let detail: String
    public let kind: LunaQuickCaptureKind

    public init(title: String, detail: String, kind: LunaQuickCaptureKind) {
        self.title = title
        self.detail = detail
        self.kind = kind
    }
}

/// App Intents 大白话文案格式化器与负载构造器
public enum LunaAppIntentFormatter {
    private static let maxTitleLength = 28

    /// 清理外部输入文本（折叠首尾空白）
    public static func cleanedText(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// 构造速记/待办标题与正文（超长内容自动截取前 28 字作标题、全文放详情）
    public static func buildQuickNotePayload(rawContent: String?, kind: LunaQuickCaptureKind) -> LunaQuickNotePayload? {
        guard let cleaned = cleanedText(rawContent) else { return nil }
        let lines = cleaned
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let firstLine = lines.first ?? cleaned
        let prefix = kind == .note ? "【速记】" : ""

        let titleBody: String
        if firstLine.count > maxTitleLength {
            titleBody = String(firstLine.prefix(maxTitleLength)) + "…"
        } else {
            titleBody = firstLine
        }

        let title = prefix + titleBody
        let detail: String
        if lines.count > 1 || firstLine.count > maxTitleLength {
            detail = cleaned
        } else {
            detail = ""
        }
        return LunaQuickNotePayload(title: title, detail: detail, kind: kind)
    }

    /// 生成大白话进度播报（适用于 Siri 朗读、灵动岛/顶部回执与快捷指令文本输出）
    public static func formatProgressSummary(_ snapshot: LunaProgressSummarySnapshot) -> String {
        guard snapshot.isConfigured else {
            return "还没连上电脑，打开 Luna 扫一下二维码就能开始用。"
        }
        let active = snapshot.activeTaskTitles.map { sanitizeTitle($0) }.filter { !$0.isEmpty }
        let attention = snapshot.attentionTaskTitles.map { sanitizeTitle($0) }.filter { !$0.isEmpty }

        if !snapshot.isConnected && active.isEmpty && attention.isEmpty {
            return "暂时没连上电脑，打开 Luna 点一下重试就能恢复。"
        }

        if active.isEmpty && attention.isEmpty {
            return "现在很清闲，没有正在进行的任务，也没有等你拍板的事。"
        }

        if !attention.isEmpty && !active.isEmpty {
            let attnPreview = previewList(attention, limit: 2)
            let activePreview = previewList(active, limit: 2)
            return "正在推进 \(active.count) 件事（\(activePreview)），另外有 \(attention.count) 件事等你拍板：\(attnPreview)。"
        }

        if !attention.isEmpty {
            let attnPreview = previewList(attention, limit: 2)
            return "有 \(attention.count) 件事等你拍板：\(attnPreview)。打开 Luna 点一下就能确认。"
        }

        let activePreview = previewList(active, limit: 2)
        return "正在帮你推进 \(active.count) 件事：\(activePreview)，目前都在正常进行。"
    }

    private static func sanitizeTitle(_ raw: String) -> String {
        let cleaned = raw
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard cleaned.count > 20 else { return cleaned }
        return String(cleaned.prefix(20)) + "…"
    }

    private static func previewList(_ items: [String], limit: Int) -> String {
        let shown = Array(items.prefix(max(1, limit)))
        let joined = shown.joined(separator: "、")
        return items.count > shown.count ? "\(joined)等" : joined
    }
}

/// 快捷动作深度链接编解码器（luna-agent://action/<name>?...），与扫码配对链接严格隔离
public enum LunaAppIntentURLCodec {
    public static let supportedSchemes: Set<String> = ["luna-agent", "openmausbot"]
    public static let actionHost = "action"

    public static func url(for route: LunaAppIntentRoute) -> URL? {
        var comps = URLComponents()
        comps.scheme = "luna-agent"
        comps.host = actionHost
        switch route {
        case .askLuna(let message, let startVoice):
            comps.path = "/ask"
            var items: [URLQueryItem] = []
            if let cleaned = LunaAppIntentFormatter.cleanedText(message) {
                items.append(URLQueryItem(name: "message", value: cleaned))
            }
            if startVoice {
                items.append(URLQueryItem(name: "voice", value: "1"))
            }
            comps.queryItems = items.isEmpty ? nil : items
        case .checkProgress(let filterNeedsAttention):
            comps.path = "/progress"
            if filterNeedsAttention {
                comps.queryItems = [URLQueryItem(name: "attention", value: "1")]
            }
        case .createQuickNote(let content, let kind):
            comps.path = "/quick-note"
            var items: [URLQueryItem] = [URLQueryItem(name: "kind", value: kind.rawValue)]
            if let cleaned = LunaAppIntentFormatter.cleanedText(content) {
                items.append(URLQueryItem(name: "content", value: cleaned))
            }
            comps.queryItems = items
        case .voiceDiary:
            comps.path = "/voice-diary"
        }
        return comps.url
    }

    public static func parse(_ url: URL) -> LunaAppIntentRoute? {
        guard let scheme = url.scheme?.lowercased(), supportedSchemes.contains(scheme) else { return nil }
        guard let comps = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        let host = (comps.host ?? "").lowercased()
        guard host == actionHost else { return nil }

        let actionName = comps.path
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            .lowercased()
        let queryMap: [String: String] = Dictionary(
            (comps.queryItems ?? []).compactMap { item in
                guard let v = item.value else { return nil }
                return (item.name.lowercased(), v)
            },
            uniquingKeysWith: { _, latest in latest }
        )

        switch actionName {
        case "ask", "chat", "voice":
            let message = LunaAppIntentFormatter.cleanedText(queryMap["message"] ?? queryMap["text"])
            // 外部深度链接（含 ?voice=1 与 /action/voice）严禁自动拉起语音通话，统一只聚焦输入框
            return .askLuna(message: message, startVoice: false)
        case "progress", "status", "board":
            return .checkProgress(filterNeedsAttention: isTruthy(queryMap["attention"]))
        case "quick-note", "note", "todo":
            let fallbackKind: LunaQuickCaptureKind = (actionName == "note") ? .note : .todo
            let kind = queryMap["kind"].map { LunaQuickCaptureKind.fromQueryValue($0) } ?? fallbackKind
            let content = LunaAppIntentFormatter.cleanedText(queryMap["content"] ?? queryMap["text"])
            return .createQuickNote(content: content, kind: kind)
        case "voice-diary", "voice_diary", "voicediary":
            return .voiceDiary
        default:
            return nil
        }
    }

    private static func isTruthy(_ raw: String?) -> Bool {
        guard let raw else { return false }
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "1", "true", "yes", "on": return true
        default: return false
        }
    }
}

/// 未连电脑或暂未发出的 Siri / 快捷指令待发草稿本地持久化存储（纯本地独立键名，不触碰已有配置键）
public enum LunaPendingIntentDraftStore {
    public static let storageKey = "luna.appIntent.pendingComposerDraft.v1"

    /// 持久化保存待发草稿（空白文本自动忽略）
    @discardableResult
    public static func save(_ rawText: String?, defaults: UserDefaults = .standard) -> String? {
        guard let cleaned = LunaAppIntentFormatter.cleanedText(rawText) else { return nil }
        defaults.set(cleaned, forKey: storageKey)
        return cleaned
    }

    /// 读取当前待发草稿（不清除）
    public static func peek(defaults: UserDefaults = .standard) -> String? {
        LunaAppIntentFormatter.cleanedText(defaults.string(forKey: storageKey))
    }

    /// 消费并清除待发草稿（回填进输入框后调用）
    public static func consume(defaults: UserDefaults = .standard) -> String? {
        let draft = peek(defaults: defaults)
        if draft != nil || defaults.object(forKey: storageKey) != nil {
            defaults.removeObject(forKey: storageKey)
        }
        return draft
    }

    /// 主动清空待发草稿
    public static func clear(defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: storageKey)
    }
}

