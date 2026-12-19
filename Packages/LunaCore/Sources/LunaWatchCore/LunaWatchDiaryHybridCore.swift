import Foundation

// MARK: - 录音「本地初筛 + 云端多说话人精修」纯逻辑核心

public enum WatchDiaryHybridSensitivity: String, Codable, Sendable, CaseIterable, Identifiable {
    case conservative
    case balanced
    case proactive

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .conservative: "省流（仅重要长聊）"
        case .balanced: "均衡（推荐）"
        case .proactive: "积极（尽量精修）"
        }
    }

    public var thresholdScore: Int {
        switch self {
        case .conservative: 68
        case .balanced: 50
        case .proactive: 32
        }
    }
}

public enum WatchDiaryTranscriptTier: String, Codable, Sendable, Equatable {
    case localDraft
    case apiRefined

    public var badgeLabel: String {
        switch self {
        case .localDraft: "快速草稿"
        case .apiRefined: "精细整理"
        }
    }
}

public struct WatchDiarySpeakerTurn: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var speaker: String
    public var text: String
    public var startSec: Double?
    public var endSec: Double?

    public init(
        id: String = UUID().uuidString,
        speaker: String,
        text: String,
        startSec: Double? = nil,
        endSec: Double? = nil
    ) {
        self.id = id
        self.speaker = speaker
        self.text = text
        self.startSec = startSec
        self.endSec = endSec
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        speaker = try c.decodeIfPresent(String.self, forKey: .speaker) ?? "说话人 1"
        text = try c.decodeIfPresent(String.self, forKey: .text) ?? ""
        startSec = try c.decodeIfPresent(Double.self, forKey: .startSec)
        endSec = try c.decodeIfPresent(Double.self, forKey: .endSec)
    }
}

public struct WatchDiaryTriageEvaluation: Sendable, Equatable {
    public let score: Int
    public let shouldRefineWithAPI: Bool
    public let reasons: [String]

    public init(score: Int, shouldRefineWithAPI: Bool, reasons: [String]) {
        self.score = score
        self.shouldRefineWithAPI = shouldRefineWithAPI
        self.reasons = reasons
    }
}

public enum WatchDiaryValueTriage {
    private static let fillerTokens = [
        "嗯", "啊", "呃", "那个", "就是说", "然后呢", "就是", "这个", "哈哈", "喂", "哦",
    ]
    private static let highValueKeywords = [
        "会议", "开会", "决定", "拍板", "方案", "待办", "安排", "计划", "合同", "报价",
        "价格", "预算", "客户", "老板", "项目", "需求", "上线", "发布", "截止", "明天",
        "下周", "周", "点半", "提醒", "重点", "风险", "总结", "确认", "分工", "负责", "跟进",
    ]
    private static let dialogueCues = [
        "吗", "呢", "对吧", "你觉得", "你说", "同意", "好的", "没问题", "明白", "各位", "请", "谢谢",
    ]

    /// 纯本地确定性价值初筛（零 API 消耗，过滤碎语杂音，识别会议/长聊/待办等高价值录音）
    public static func evaluate(
        transcript: String,
        durationSeconds: TimeInterval,
        sensitivity: WatchDiaryHybridSensitivity = .balanced
    ) -> WatchDiaryTriageEvaluation {
        let trimmed = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleaned = stripFillers(trimmed)
        let charCount = cleaned.count

        if durationSeconds < 10 || charCount < 16 {
            return WatchDiaryTriageEvaluation(score: 10, shouldRefineWithAPI: false, reasons: ["短碎语"])
        }

        var score = 0
        var reasons: [String] = []

        let volumeScore = scoreVolume(durationSeconds: durationSeconds, charCount: charCount)
        score += volumeScore
        if durationSeconds >= 45 || charCount >= 80 {
            reasons.append("信息量充足")
        }

        let keywordHits = highValueKeywords.filter { cleaned.contains($0) }.count
        let hasDigits = cleaned.range(of: #"\d+"#, options: .regularExpression) != nil
        let valueScore = min(40, keywordHits * 12 + (hasDigits ? 10 : 0))
        score += valueScore
        if keywordHits > 0 || hasDigits {
            reasons.append("含关键事项或数字")
        }

        let dialogueScore = scoreDialogueCues(text: trimmed)
        score += dialogueScore
        if dialogueScore >= 16 {
            reasons.append("疑似多人对话")
        }

        let finalScore = min(100, score)
        return WatchDiaryTriageEvaluation(
            score: finalScore,
            shouldRefineWithAPI: finalScore >= sensitivity.thresholdScore,
            reasons: reasons
        )
    }

    private static func stripFillers(_ text: String) -> String {
        var result = text
        for token in fillerTokens {
            result = result.replacingOccurrences(of: token, with: "")
        }
        return result.filter { !$0.isWhitespace && !$0.isPunctuation }
    }

    private static func scoreVolume(durationSeconds: TimeInterval, charCount: Int) -> Int {
        var score = 0
        if durationSeconds >= 90 { score += 20 }
        else if durationSeconds >= 35 { score += 14 }
        else if durationSeconds >= 18 { score += 8 }

        if charCount >= 120 { score += 15 }
        else if charCount >= 55 { score += 10 }
        else if charCount >= 28 { score += 5 }
        return min(35, score)
    }

    private static func scoreDialogueCues(text: String) -> Int {
        let questionMarks = text.filter { $0 == "？" || $0 == "?" }.count
        let sentenceSplits = text.split { "。！？!?\n".contains($0) }.count
        let cueHits = dialogueCues.filter { text.contains($0) }.count
        var score = 0
        if questionMarks >= 1 { score += 10 }
        if questionMarks >= 2 { score += 6 }
        if cueHits >= 2 { score += 10 }
        if sentenceSplits >= 5 { score += 6 }
        return min(30, score)
    }
}

// MARK: - Gemini 原生多说话人结构化解析与防误删判定

public struct WatchDiaryDiarizedResult: Sendable, Equatable {
    public let turns: [WatchDiarySpeakerTurn]
    public let formattedText: String
    public let speakerCount: Int
    public let oneLineSummary: String?

    public init(
        turns: [WatchDiarySpeakerTurn],
        formattedText: String,
        speakerCount: Int,
        oneLineSummary: String? = nil
    ) {
        self.turns = turns
        self.formattedText = formattedText
        self.speakerCount = speakerCount
        self.oneLineSummary = oneLineSummary
    }
}

public enum WatchDiaryDiarizationParser {
    /// 解析 Gemini 返回的 JSON（含 markdown 代码块容错）；若非 JSON 则降级为干净单段正文
    public static func parse(rawResponseText: String) -> WatchDiaryDiarizedResult {
        let stripped = unwrapJSONFence(rawResponseText)
        if let data = stripped.data(using: .utf8),
           let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        {
            if let parsed = parseJSONObject(root) {
                return parsed
            }
        }
        let fallback = rawResponseText.trimmingCharacters(in: .whitespacesAndNewlines)
        return WatchDiaryDiarizedResult(turns: [], formattedText: fallback, speakerCount: fallback.isEmpty ? 0 : 1)
    }

    /// 根据用户自定义别名格式化多说话人对话正文
    public static func formatTranscript(
        turns: [WatchDiarySpeakerTurn],
        aliases: [String: String] = [:]
    ) -> String {
        let nonEmpty = turns.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        guard !nonEmpty.isEmpty else { return "" }
        let uniqueSpeakers = Set(nonEmpty.map { resolvedName($0.speaker, aliases: aliases) })
        if uniqueSpeakers.count <= 1 {
            return nonEmpty.map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) }.joined(separator: "\n")
        }
        return nonEmpty.map { turn in
            let name = resolvedName(turn.speaker, aliases: aliases)
            return "\(name)：\(turn.text.trimmingCharacters(in: .whitespacesAndNewlines))"
        }.joined(separator: "\n")
    }

    public static func resolvedName(_ rawSpeaker: String, aliases: [String: String]) -> String {
        let clean = rawSpeaker.trimmingCharacters(in: .whitespacesAndNewlines)
        let mapped = aliases[clean]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return mapped.isEmpty ? (clean.isEmpty ? "说话人 1" : clean) : mapped
    }

    /// 原音频清理安全护栏：待精修（needsAPIRefinement == true）的录音绝不能在本地初稿完成后提前删除
    public static func canSafelyCleanAudio(
        isCompleted: Bool,
        hasTranscript: Bool,
        isPlaying: Bool,
        isTranscribing: Bool,
        needsAPIRefinement: Bool
    ) -> Bool {
        isCompleted && hasTranscript && !isPlaying && !isTranscribing && !needsAPIRefinement
    }

    private static func parseJSONObject(_ root: [String: Any]) -> WatchDiaryDiarizedResult? {
        let summary = (root["summary"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let rawTurns = (root["speakers"] as? [[String: Any]]) ?? (root["segments"] as? [[String: Any]]) ?? []
        var turns: [WatchDiarySpeakerTurn] = []
        for (idx, item) in rawTurns.enumerated() {
            let text = ((item["text"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            let rawSpeaker = ((item["speaker"] as? String) ?? "说话人 1").trimmingCharacters(in: .whitespacesAndNewlines)
            let normalizedSpeaker = normalizeSpeakerLabel(rawSpeaker)
            let start = (item["startSec"] as? NSNumber)?.doubleValue
            let end = (item["endSec"] as? NSNumber)?.doubleValue
            turns.append(WatchDiarySpeakerTurn(
                id: "turn-\(idx)",
                speaker: normalizedSpeaker,
                text: text,
                startSec: start,
                endSec: end
            ))
        }
        if !turns.isEmpty {
            let distinct = Set(turns.map(\.speaker)).count
            return WatchDiaryDiarizedResult(
                turns: turns,
                formattedText: formatTranscript(turns: turns),
                speakerCount: distinct,
                oneLineSummary: summary?.isEmpty == true ? nil : summary
            )
        }
        if let plain = (root["transcript"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !plain.isEmpty
        {
            return WatchDiaryDiarizedResult(
                turns: [],
                formattedText: plain,
                speakerCount: 1,
                oneLineSummary: summary?.isEmpty == true ? nil : summary
            )
        }
        return nil
    }

    private static func normalizeSpeakerLabel(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "说话人 1" }
        let lower = trimmed.lowercased()
        if lower.hasPrefix("speaker ") {
            return "说话人 " + trimmed.dropFirst("speaker ".count)
        }
        if lower.hasPrefix("speaker_") {
            return "说话人 " + trimmed.dropFirst("speaker_".count)
        }
        return trimmed
    }

    private static func unwrapJSONFence(_ text: String) -> String {
        var s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("```") {
            if let firstNewline = s.firstIndex(of: "\n") {
                s = String(s[s.index(after: firstNewline)...])
            }
            if s.hasSuffix("```") {
                s = String(s.dropLast(3))
            }
        }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
