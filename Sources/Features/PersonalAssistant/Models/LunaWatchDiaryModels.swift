import Foundation
import Security

// MARK: - 手表日记数据模型与安全钥匙串存储

enum WatchDiaryTranscriptionMode: String, Codable, CaseIterable, Identifiable {
    case local, api
    var id: String { rawValue }
    var title: String { self == .local ? "手机本地转文字" : "接口语音转文字" }
    var shortLabel: String { self == .local ? "手机本地" : "接口转写" }
    var description: String {
        self == .local
            ? "直接使用苹果手机自带的中文语音识别，无需额外配置，优先离线完成。"
            : "调用兼容标准的语音转文字接口（可复用中转服务或自定义地址），长音频与口音识别更稳。"
    }
}

enum WatchDiaryAudioRetentionPolicy: String, Codable, CaseIterable, Identifiable {
    case deleteAfterTranscription
    case days7
    case days30
    case days90
    case forever

    var id: String { rawValue }

    var title: String {
        switch self {
        case .deleteAfterTranscription: return "转文字后不保留"
        case .days7: return "保留 7 天"
        case .days30: return "保留 30 天"
        case .days90: return "保留 90 天"
        case .forever: return "永久保留"
        }
    }

    var detail: String {
        switch self {
        case .deleteAfterTranscription: return "转写保存成功后自动删除原音频，只保留文字"
        case .days7: return "已转文字的录音原文件保留 7 天，过期自动清理"
        case .days30: return "已转文字的录音原文件保留 30 天，过期自动清理"
        case .days90: return "已转文字的录音原文件保留 90 天，过期自动清理"
        case .forever: return "一直保留本机录音原文件，不自动清理"
        }
    }

    var retentionDays: Int? {
        switch self {
        case .deleteAfterTranscription: return 0
        case .days7: return 7
        case .days30: return 30
        case .days90: return 90
        case .forever: return nil
        }
    }
}

enum WatchDiarySegmentStatus: String, Codable, Equatable {
    case pending, transcribing, completed, failed
    var label: String {
        switch self {
        case .pending: return "待转写"
        case .transcribing: return "转写中"
        case .completed: return "已完成"
        case .failed: return "失败可重试"
        }
    }
}

enum WatchDiarySegmentSource: String, Codable, Equatable {
    case watch, phoneTest, imported
    var label: String {
        switch self {
        case .watch: return "手表回传"
        case .phoneTest: return "手机录音"
        case .imported: return "导入音频"
        }
    }
}

struct WatchDiarySegment: Identifiable, Codable, Equatable {
    var id: String
    var dayKey: String
    var fileName: String
    var startedAt: Date
    var endedAt: Date
    var duration: TimeInterval
    var source: WatchDiarySegmentSource
    var status: WatchDiarySegmentStatus
    var transcript: String
    var editedTranscript: String?
    var errorMessage: String?
    var engineUsed: String?
    var contextTag: String? = nil
    var audioCleanedAt: Date? = nil
    var createdAt: Date
    var updatedAt: Date

    init(
        id: String, dayKey: String, fileName: String, startedAt: Date, endedAt: Date, duration: TimeInterval,
        source: WatchDiarySegmentSource, status: WatchDiarySegmentStatus, transcript: String,
        editedTranscript: String? = nil, errorMessage: String? = nil, engineUsed: String? = nil,
        contextTag: String? = nil, audioCleanedAt: Date? = nil, createdAt: Date, updatedAt: Date
    ) {
        self.id = id; self.dayKey = dayKey; self.fileName = fileName; self.startedAt = startedAt
        self.endedAt = endedAt; self.duration = duration; self.source = source; self.status = status
        self.transcript = transcript; self.editedTranscript = editedTranscript; self.errorMessage = errorMessage
        self.engineUsed = engineUsed; self.contextTag = contextTag; self.audioCleanedAt = audioCleanedAt; self.createdAt = createdAt; self.updatedAt = updatedAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let now = Date()
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        dayKey = try c.decodeIfPresent(String.self, forKey: .dayKey) ?? ""
        fileName = try c.decodeIfPresent(String.self, forKey: .fileName) ?? ""
        startedAt = try c.decodeIfPresent(Date.self, forKey: .startedAt) ?? now
        endedAt = try c.decodeIfPresent(Date.self, forKey: .endedAt) ?? startedAt
        duration = try c.decodeIfPresent(TimeInterval.self, forKey: .duration) ?? 0
        source = try c.decodeIfPresent(WatchDiarySegmentSource.self, forKey: .source) ?? .watch
        status = try c.decodeIfPresent(WatchDiarySegmentStatus.self, forKey: .status) ?? .completed
        transcript = try c.decodeIfPresent(String.self, forKey: .transcript) ?? ""
        editedTranscript = try c.decodeIfPresent(String.self, forKey: .editedTranscript)
        errorMessage = try c.decodeIfPresent(String.self, forKey: .errorMessage)
        engineUsed = try c.decodeIfPresent(String.self, forKey: .engineUsed)
        contextTag = try c.decodeIfPresent(String.self, forKey: .contextTag)
        audioCleanedAt = try c.decodeIfPresent(Date.self, forKey: .audioCleanedAt)
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? startedAt
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? createdAt
    }

    var effectiveTranscript: String {
        if let edited = editedTranscript, !edited.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return edited }
        return transcript
    }
}

struct WatchDiaryPromptTemplate: Identifiable, Codable, Equatable {
    var id: String
    var name: String
    var instruction: String
    var isDefault: Bool
    var isBuiltIn: Bool
    var updatedAt: Date

    static func builtInDefaults() -> [WatchDiaryPromptTemplate] {
        let now = Date()
        return [
            WatchDiaryPromptTemplate(
                id: "prompt-extract-todos", name: "提取今日待办",
                instruction: "请根据下面的口语录音文字，帮我提取出清晰可执行的待办事项清单。\n要求：\n1. 只保留真正需要跟进或完成的事项，去掉闲聊和重复口水话；\n2. 每条待办写清：要做什么、涉及谁（如有）、截止时间或优先级线索（如有）；\n3. 用简洁的大白话按 1、2、3 编号列出，方便我直接确认或派给助手跟进。",
                isDefault: true, isBuiltIn: true, updatedAt: now
            ),
            WatchDiaryPromptTemplate(
                id: "prompt-daily-review", name: "今日复盘总结",
                instruction: "请把下面这一天的口语录音整理成一份清晰的「今日复盘总结」。\n要求：\n1. 先用两三句话概括今天最重要的事；\n2. 按主题分点归纳今天发生的关键事情、已经定下来的结论、以及还没解决的问题；\n3. 最后提炼 1–3 条明天最值得先做的事，用大白话表达。",
                isDefault: false, isBuiltIn: true, updatedAt: now
            ),
            WatchDiaryPromptTemplate(
                id: "prompt-meeting-minutes", name: "会议与对话纪要",
                instruction: "请将下面的沟通或会议录音文字整理成「会议与对话纪要」。\n要求：\n1. 提炼核心议题与各方主要观点；\n2. 单独列出已经拍板的决定；\n3. 单独列出后续动作（写清动作内容、负责人或时间节点，如有提及）；\n4. 保持简明直接，不堆砌套话。",
                isDefault: false, isBuiltIn: true, updatedAt: now
            ),
            WatchDiaryPromptTemplate(
                id: "prompt-polish-diary", name: "口语顺滑整理",
                instruction: "请帮我把下面零碎的口语录音整理成一篇干净通顺的个人日记正文。\n要求：\n1. 去除「嗯、啊、那个、就是说」等口头禅和重复停顿；\n2. 保留我原本的意思、事实、数字和情绪，不添油加醋、不编造没说过的话；\n3. 按时间或话题自然分段，读起来像我亲笔写的日记。",
                isDefault: false, isBuiltIn: true, updatedAt: now
            )
        ]
    }
}

struct WatchDiaryGeneratedNote: Identifiable, Codable, Equatable {
    var id: String
    var dayKey: String
    var promptId: String
    var promptName: String
    var scopeLabel: String
    var sourceSegmentIds: [String]
    var content: String
    var modelUsed: String
    var createdAt: Date
}

struct WatchDiarySettings: Codable, Equatable {
    var transcriptionMode: WatchDiaryTranscriptionMode = .local
    var autoTranscribeOnReceive: Bool = true
    var preferOnDeviceSpeech: Bool = true
    var apiBaseURL: String = ""
    var apiModel: String = "whisper-1"
    var selectedSTTChannelId: String = ""
    var summaryBaseURL: String = ""
    var summaryModel: String = ""
    var selectedSummaryChannelId: String = ""
    var defaultPromptId: String = "prompt-extract-todos"
    var audioRetentionPolicy: WatchDiaryAudioRetentionPolicy = .forever

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        transcriptionMode = try c.decodeIfPresent(WatchDiaryTranscriptionMode.self, forKey: .transcriptionMode) ?? .local
        autoTranscribeOnReceive = try c.decodeIfPresent(Bool.self, forKey: .autoTranscribeOnReceive) ?? true
        preferOnDeviceSpeech = try c.decodeIfPresent(Bool.self, forKey: .preferOnDeviceSpeech) ?? true
        apiBaseURL = try c.decodeIfPresent(String.self, forKey: .apiBaseURL) ?? ""
        apiModel = try c.decodeIfPresent(String.self, forKey: .apiModel) ?? "whisper-1"
        selectedSTTChannelId = try c.decodeIfPresent(String.self, forKey: .selectedSTTChannelId) ?? ""
        summaryBaseURL = try c.decodeIfPresent(String.self, forKey: .summaryBaseURL) ?? ""
        summaryModel = try c.decodeIfPresent(String.self, forKey: .summaryModel) ?? ""
        selectedSummaryChannelId = try c.decodeIfPresent(String.self, forKey: .selectedSummaryChannelId) ?? ""
        defaultPromptId = try c.decodeIfPresent(String.self, forKey: .defaultPromptId) ?? "prompt-extract-todos"
        audioRetentionPolicy = try c.decodeIfPresent(WatchDiaryAudioRetentionPolicy.self, forKey: .audioRetentionPolicy) ?? .forever
    }
}

// MARK: - 个人助理统一模型解析器

@MainActor
enum LunaPersonalAssistantModelResolver {
    private static let legacyDefaultModels: Set<String> = ["gemini-3.8-flash", "gpt-4o-mini"]

    static var unifiedOption: LunaSystemModelOption? {
        LunaSystemModelTiersStore.shared.resolvedAssistantModelOption
    }

    static func resolveModelId(localFallback: String) -> String {
        let unified = LunaSystemModelTiersStore.shared.resolvedAssistantModelId.trimmingCharacters(in: .whitespacesAndNewlines)
        if !unified.isEmpty { return unified }
        let local = localFallback.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !local.isEmpty else { return "" }
        let parts = local.split(separator: "/", maxSplits: 1).map(String.init)
        return parts.count == 2 ? parts[1] : local
    }

    static func displayModelName(localFallback: String) -> String {
        if let opt = unifiedOption { return opt.compactTitle }
        let local = localFallback.trimmingCharacters(in: .whitespacesAndNewlines)
        return (!local.isEmpty && !legacyDefaultModels.contains(local.lowercased())) ? local : local
    }
}

struct WatchDiaryPersistedState: Codable {
    var segments: [WatchDiarySegment]
    var prompts: [WatchDiaryPromptTemplate]
    var notes: [WatchDiaryGeneratedNote]
    var settings: WatchDiarySettings
    var lastSyncedAt: Date? = nil
    var lastNoteGeneratedAt: Date? = nil

    init(
        segments: [WatchDiarySegment], prompts: [WatchDiaryPromptTemplate], notes: [WatchDiaryGeneratedNote],
        settings: WatchDiarySettings, lastSyncedAt: Date? = nil, lastNoteGeneratedAt: Date? = nil
    ) {
        self.segments = segments; self.prompts = prompts; self.notes = notes
        self.settings = settings; self.lastSyncedAt = lastSyncedAt; self.lastNoteGeneratedAt = lastNoteGeneratedAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        segments = try c.decodeIfPresent([WatchDiarySegment].self, forKey: .segments) ?? []
        prompts = try c.decodeIfPresent([WatchDiaryPromptTemplate].self, forKey: .prompts) ?? WatchDiaryPromptTemplate.builtInDefaults()
        notes = try c.decodeIfPresent([WatchDiaryGeneratedNote].self, forKey: .notes) ?? []
        settings = try c.decodeIfPresent(WatchDiarySettings.self, forKey: .settings) ?? WatchDiarySettings()
        lastSyncedAt = try c.decodeIfPresent(Date.self, forKey: .lastSyncedAt)
        lastNoteGeneratedAt = try c.decodeIfPresent(Date.self, forKey: .lastNoteGeneratedAt)
    }
}

// MARK: - 手表日记专用钥匙串

enum WatchDiaryKeychain {
    private static let service = "ai.luna.agent.watchdiary"
    private static let sttAccount = "stt-api-key"
    private static let summaryAccount = "summary-api-key"

    static func loadSTTAPIKey() -> String { load(account: sttAccount) ?? "" }
    static func saveSTTAPIKey(_ value: String) { save(value, account: sttAccount) }
    static func loadSummaryAPIKey() -> String { load(account: summaryAccount) ?? "" }
    static func saveSummaryAPIKey(_ value: String) { save(value, account: summaryAccount) }

    private static func load(account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
            kSecAttrAccount as String: account, kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private static func save(_ rawValue: String, account: String) {
        let cleaned = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        SecItemDelete([kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account] as CFDictionary)
        guard !cleaned.isEmpty, let data = cleaned.data(using: .utf8) else { return }
        SecItemAdd([
            kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
            kSecAttrAccount as String: account, kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ] as CFDictionary, nil)
    }
}
