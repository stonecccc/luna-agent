import Foundation
import LunaCore

// MARK: - 手表日记数据模型与安全钥匙串存储

enum WatchDiaryTranscriptionMode: String, Codable, CaseIterable, Identifiable {
    case hybrid, local, api
    var id: String { rawValue }
    var title: String {
        switch self {
        case .hybrid: "智能整理（推荐）"
        case .local: "仅快速草稿"
        case .api: "全部精细整理"
        }
    }

    var shortLabel: String {
        switch self {
        case .hybrid: "智能整理"
        case .local: "快速草稿"
        case .api: "精细整理"
        }
    }

    var description: String {
        switch self {
        case .hybrid:
            "先在手机本地秒出草稿；遇到开会、长聊等重要内容，自动精细整理并分清是谁说的。"
        case .local:
            "只在手机本地快速出字，无需联网，不上传云端。"
        case .api:
            "每条录音都按最高精度整理，并自动分清不同说话人。"
        }
    }
}

enum WatchDiarySTTProvider: String, Codable, CaseIterable, Identifiable {
    case googleAIStudio
    case openAICompatible

    var id: String { rawValue }

    var title: String {
        switch self {
        case .googleAIStudio: "Google AI Studio（推荐）"
        case .openAICompatible: "OpenAI Whisper 兼容"
        }
    }

    var shortLabel: String {
        switch self {
        case .googleAIStudio: "Google AI Studio"
        case .openAICompatible: "Whisper 兼容"
        }
    }

    var defaultBaseURL: String {
        switch self {
        case .googleAIStudio: LunaWatchDiarySTTSessionPolicy.defaultGeminiBaseURL
        case .openAICompatible: ""
        }
    }

    var defaultModel: String {
        switch self {
        case .googleAIStudio: "gemini-transcribe-1"
        case .openAICompatible: "whisper-1"
        }
    }

    var presetModels: [String] {
        switch self {
        case .googleAIStudio: ["gemini-transcribe-1", "gemini-2.5-flash"]
        case .openAICompatible: ["whisper-1", "gpt-4o-mini-transcribe"]
        }
    }

    func modelDisplayLabel(_ model: String) -> String {
        switch model {
        case "gemini-transcribe-1": "gemini-transcribe-1（专用转写 · 推荐）"
        case "gemini-2.5-flash": "gemini-2.5-flash（通用多模态）"
        case "whisper-1": "whisper-1（经典标准 · 推荐）"
        case "gpt-4o-mini-transcribe": "gpt-4o-mini-transcribe（轻量高准）"
        default: model
        }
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
        case .deleteAfterTranscription: "转文字后不保留"
        case .days7: "保留 7 天"
        case .days30: "保留 30 天"
        case .days90: "保留 90 天"
        case .forever: "永久保留"
        }
    }

    var detail: String {
        switch self {
        case .deleteAfterTranscription: "转写保存成功后自动删除原音频，只保留文字"
        case .days7: "已转文字的录音原文件保留 7 天，过期自动清理"
        case .days30: "已转文字的录音原文件保留 30 天，过期自动清理"
        case .days90: "已转文字的录音原文件保留 90 天，过期自动清理"
        case .forever: "一直保留本机录音原文件，不自动清理"
        }
    }

    var retentionDays: Int? {
        switch self {
        case .deleteAfterTranscription: 0
        case .days7: 7
        case .days30: 30
        case .days90: 90
        case .forever: nil
        }
    }
}

enum WatchDiarySegmentStatus: String, Codable, Equatable {
    case pending, transcribing, completed, failed
    var label: String {
        switch self {
        case .pending: "待转写"
        case .transcribing: "转写中"
        case .completed: "已完成"
        case .failed: "失败可重试"
        }
    }
}

enum WatchDiarySegmentSource: String, Codable, Equatable {
    case watch, phoneTest, imported
    var label: String {
        switch self {
        case .watch: "手表回传"
        case .phoneTest: "手机录音"
        case .imported: "导入音频"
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
    var transcriptTier: WatchDiaryTranscriptTier? = nil
    var speakerTurns: [WatchDiarySpeakerTurn]? = nil
    var speakerAliases: [String: String]? = nil
    var triageScore: Int? = nil
    var triageReasons: [String]? = nil
    var needsAPIRefinement: Bool? = nil
    var createdAt: Date
    var updatedAt: Date

    init(
        id: String, dayKey: String, fileName: String, startedAt: Date, endedAt: Date, duration: TimeInterval,
        source: WatchDiarySegmentSource, status: WatchDiarySegmentStatus, transcript: String,
        editedTranscript: String? = nil, errorMessage: String? = nil, engineUsed: String? = nil,
        contextTag: String? = nil, audioCleanedAt: Date? = nil,
        transcriptTier: WatchDiaryTranscriptTier? = nil,
        speakerTurns: [WatchDiarySpeakerTurn]? = nil,
        speakerAliases: [String: String]? = nil,
        triageScore: Int? = nil,
        triageReasons: [String]? = nil,
        needsAPIRefinement: Bool? = nil,
        createdAt: Date, updatedAt: Date
    ) {
        self.id = id; self.dayKey = dayKey; self.fileName = fileName; self.startedAt = startedAt
        self.endedAt = endedAt; self.duration = duration; self.source = source; self.status = status
        self.transcript = transcript; self.editedTranscript = editedTranscript; self.errorMessage = errorMessage
        self.engineUsed = engineUsed; self.contextTag = contextTag; self.audioCleanedAt = audioCleanedAt
        self.transcriptTier = transcriptTier; self.speakerTurns = speakerTurns; self.speakerAliases = speakerAliases
        self.triageScore = triageScore; self.triageReasons = triageReasons; self.needsAPIRefinement = needsAPIRefinement
        self.createdAt = createdAt; self.updatedAt = updatedAt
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
        transcriptTier = try c.decodeIfPresent(WatchDiaryTranscriptTier.self, forKey: .transcriptTier)
        speakerTurns = try c.decodeIfPresent([WatchDiarySpeakerTurn].self, forKey: .speakerTurns)
        speakerAliases = try c.decodeIfPresent([String: String].self, forKey: .speakerAliases)
        triageScore = try c.decodeIfPresent(Int.self, forKey: .triageScore)
        triageReasons = try c.decodeIfPresent([String].self, forKey: .triageReasons)
        needsAPIRefinement = try c.decodeIfPresent(Bool.self, forKey: .needsAPIRefinement)
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? startedAt
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? createdAt
    }

    var distinctSpeakerCount: Int {
        guard let turns = speakerTurns, !turns.isEmpty else { return 0 }
        let aliases = speakerAliases ?? [:]
        return Set(turns.map { WatchDiaryDiarizationParser.resolvedName($0.speaker, aliases: aliases) }).count
    }

    var effectiveTranscript: String {
        if let edited = editedTranscript,
           !edited.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return edited }
        if let turns = speakerTurns, !turns.isEmpty {
            let formatted = WatchDiaryDiarizationParser.formatTranscript(turns: turns, aliases: speakerAliases ?? [:])
            if !formatted.isEmpty { return formatted }
        }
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
                instruction: "请根据下面的口语录音文字，帮我提炼一份可以直接照着做的「今日待办与日程要点」。\n要求：\n1. 自动去掉「嗯、啊、那个、就是说」等口水话与重复绕弯，修正中英混说标点；\n2. 只保留真正需要跟进或完成的动作，按「今日必做」「近期跟进」分组编号列出；\n3. 每条写清：做什么 + 涉及谁（如有）+ 截止时间或紧迫度（如有）；\n4. 如果提到明确会议、约定或出行时间，单独用「日程要点」列在下方；若录音里没有明确待办，直接说明「今日录音暂无明确待办」。",
                isDefault: true, isBuiltIn: true, updatedAt: now
            ),
            WatchDiaryPromptTemplate(
                id: "prompt-daily-review", name: "今日复盘总结",
                instruction: "请把下面这一天的口语录音整理成一份手机一眼能扫完的「今日复盘总结」。\n要求：\n1. 先用 1–2 句大白话定调今天最核心的事与整体状态；\n2. 分块列出：「关键进展与决定」「卡点或待解决」「情绪与精力线索（仅录音中有体现时写）」；\n3. 去掉重复口水话并修正中英混说标点，保留真实数字和专有名词；\n4. 结尾提炼 1–3 条「明天最值得先做的事」，直接可落地。",
                isDefault: false, isBuiltIn: true, updatedAt: now
            ),
            WatchDiaryPromptTemplate(
                id: "prompt-meeting-minutes", name: "会议与对话纪要",
                instruction: "请将下面的沟通或会议录音文字整理成干净利落的「会议与对话纪要」。\n要求：\n1. 先用 2–3 句话给出核心结论，自动清理口语卡顿并修正中英混说术语与标点；\n2. 单独列出「已拍板决定」（没有则写暂无）；\n3. 单独列出「后续待办与分工」，写清动作、负责人与时间节点（仅限录音提及）；\n4. 若有未决分歧或风险点，单列一行提醒，不堆砌套话。",
                isDefault: false, isBuiltIn: true, updatedAt: now
            ),
            WatchDiaryPromptTemplate(
                id: "prompt-polish-diary", name: "口语顺滑整理",
                instruction: "请帮我把下面零碎的口语录音整理成一篇干净通顺的个人日记正文。\n要求：\n1. 彻底去除「嗯、啊、那个、就是说、然后」等口头禅、自我改口和重复停顿；\n2. 补全自然标点与中英混说间距，按时间或话题清晰分段；\n3. 严格保留我原本的意思、事实、数字、专有名词和情绪温度，不添油加醋、不编造没说过的话，读起来像我亲笔写的日记。",
                isDefault: false, isBuiltIn: true, updatedAt: now
            ),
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
    var transcriptionMode: WatchDiaryTranscriptionMode = .hybrid
    var apiProvider: WatchDiarySTTProvider = .googleAIStudio
    var autoTranscribeOnReceive: Bool = true
    var preferOnDeviceSpeech: Bool = true
    var hybridSensitivity: WatchDiaryHybridSensitivity = .balanced
    var enableSpeakerDiarization: Bool = true
    var watchMoodDisplayEnabled: Bool = true
    var watchMoodCheckIntervalMinutes: Int = WatchMoodCheckInterval.minutes30.rawValue
    var apiBaseURL: String = ""
    var apiModel: String = "gemini-2.5-flash"
    var selectedSTTChannelId: String = ""
    var summaryBaseURL: String = ""
    var summaryModel: String = ""
    var selectedSummaryChannelId: String = ""
    var defaultPromptId: String = "prompt-extract-todos"
    var audioRetentionPolicy: WatchDiaryAudioRetentionPolicy = .forever

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        transcriptionMode = try c
            .decodeIfPresent(WatchDiaryTranscriptionMode.self, forKey: .transcriptionMode) ?? .hybrid
        autoTranscribeOnReceive = try c.decodeIfPresent(Bool.self, forKey: .autoTranscribeOnReceive) ?? true
        preferOnDeviceSpeech = try c.decodeIfPresent(Bool.self, forKey: .preferOnDeviceSpeech) ?? true
        hybridSensitivity = try c
            .decodeIfPresent(WatchDiaryHybridSensitivity.self, forKey: .hybridSensitivity) ?? .balanced
        enableSpeakerDiarization = try c.decodeIfPresent(Bool.self, forKey: .enableSpeakerDiarization) ?? true
        watchMoodDisplayEnabled = try c.decodeIfPresent(Bool.self, forKey: .watchMoodDisplayEnabled) ?? true
        watchMoodCheckIntervalMinutes = try c
            .decodeIfPresent(Int.self, forKey: .watchMoodCheckIntervalMinutes) ?? WatchMoodCheckInterval.minutes30
            .rawValue
        let decodedBase = try c.decodeIfPresent(String.self, forKey: .apiBaseURL) ?? ""
        let decodedModel = try c.decodeIfPresent(String.self, forKey: .apiModel) ?? ""
        if let decodedProvider = try c.decodeIfPresent(WatchDiarySTTProvider.self, forKey: .apiProvider) {
            apiProvider = decodedProvider
        } else {
            let lowModel = decodedModel.lowercased()
            let lowBase = decodedBase.lowercased()
            if lowModel.contains("whisper") || (!lowBase.isEmpty && !lowBase.contains("googleapis.com")) {
                apiProvider = .openAICompatible
            } else {
                apiProvider = .googleAIStudio
            }
        }
        apiBaseURL = decodedBase
        apiModel = decodedModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? apiProvider.defaultModel
            : decodedModel
        selectedSTTChannelId = try c.decodeIfPresent(String.self, forKey: .selectedSTTChannelId) ?? ""
        summaryBaseURL = try c.decodeIfPresent(String.self, forKey: .summaryBaseURL) ?? ""
        summaryModel = try c.decodeIfPresent(String.self, forKey: .summaryModel) ?? ""
        selectedSummaryChannelId = try c.decodeIfPresent(String.self, forKey: .selectedSummaryChannelId) ?? ""
        defaultPromptId = try c.decodeIfPresent(String.self, forKey: .defaultPromptId) ?? "prompt-extract-todos"
        audioRetentionPolicy = try c.decodeIfPresent(
            WatchDiaryAudioRetentionPolicy.self,
            forKey: .audioRetentionPolicy
        ) ?? .forever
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
        let unified = LunaSystemModelTiersStore.shared.resolvedAssistantModelId
            .trimmingCharacters(in: .whitespacesAndNewlines)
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
        prompts = try c.decodeIfPresent([WatchDiaryPromptTemplate].self, forKey: .prompts) ?? WatchDiaryPromptTemplate
            .builtInDefaults()
        notes = try c.decodeIfPresent([WatchDiaryGeneratedNote].self, forKey: .notes) ?? []
        settings = try c.decodeIfPresent(WatchDiarySettings.self, forKey: .settings) ?? WatchDiarySettings()
        lastSyncedAt = try c.decodeIfPresent(Date.self, forKey: .lastSyncedAt)
        lastNoteGeneratedAt = try c.decodeIfPresent(Date.self, forKey: .lastNoteGeneratedAt)
    }
}

// MARK: - 手表日记专用钥匙串

enum WatchDiaryKeychain {
    static func loadSTTAPIKey() -> String { LunaKeychain.loadWatchDiarySTTAPIKey() }
    static func saveSTTAPIKey(_ value: String) { LunaKeychain.saveWatchDiarySTTAPIKey(value) }
    static func loadGeminiSTTAPIKey() -> String { LunaKeychain.loadWatchDiaryGeminiSTTAPIKey() }
    static func saveGeminiSTTAPIKey(_ value: String) { LunaKeychain.saveWatchDiaryGeminiSTTAPIKey(value) }
    static func loadSTTAPIKey(for provider: WatchDiarySTTProvider) -> String {
        switch provider {
        case .googleAIStudio: loadGeminiSTTAPIKey()
        case .openAICompatible: loadSTTAPIKey()
        }
    }

    static func saveSTTAPIKey(_ value: String, for provider: WatchDiarySTTProvider) {
        switch provider {
        case .googleAIStudio: saveGeminiSTTAPIKey(value)
        case .openAICompatible: saveSTTAPIKey(value)
        }
    }

    static func loadSummaryAPIKey() -> String { LunaKeychain.loadWatchDiarySummaryAPIKey() }
    static func saveSummaryAPIKey(_ value: String) { LunaKeychain.saveWatchDiarySummaryAPIKey(value) }
}
