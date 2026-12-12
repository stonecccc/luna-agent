import Foundation

// MARK: - 已解析生效的 UI 配置（全字段非空 + 安全钳制）

public struct LunaRemoteUIConfig: Sendable, Equatable {
    public struct BoardConfig: Sendable, Equatable {
        public let leavesLimit: Int
        public let mainlineLeavesLimit: Int
        public let branchesLimit: Int
        public let blackboardNodesLimit: Int
        public let membersLimit: Int
        public let cardMembersLimit: Int
        public let artifactsLimit: Int
        public let canvasArtifactsLimit: Int
        public let scopedArtifactsLimit: Int
        public let collabGroupsLimit: Int
        public let groupThreadsLimit: Int
        public let maxNodes: Int
        public let maxEdges: Int
        public let silentTimeoutMinutes: Int
        public let defaultBucketTitle: String
        public let issueKeywords: [String]
        public let genericWorkspaceDirNames: Set<String>

        public static let defaults = BoardConfig(
            leavesLimit: 4,
            mainlineLeavesLimit: 8,
            branchesLimit: 8,
            blackboardNodesLimit: 12,
            membersLimit: 8,
            cardMembersLimit: 4,
            artifactsLimit: 8,
            canvasArtifactsLimit: 16,
            scopedArtifactsLimit: 12,
            collabGroupsLimit: 8,
            groupThreadsLimit: 24,
            maxNodes: 150,
            maxEdges: 240,
            silentTimeoutMinutes: 30,
            defaultBucketTitle: "日常与零散",
            issueKeywords: [
                "风险", "未验证", "超时", "延期", "失败", "警告",
                "异常", "重试", "需观察", "部分完成", "待排查", "未通过",
            ],
            genericWorkspaceDirNames: [
                "", "/", "~", ".", "..",
                "tmp", "var", "etc", "usr", "opt", "home", "users", "root",
                "desktop", "documents", "downloads", "workspace", "workspaces",
                "default", "shared", "dev", "projects", "repos", "code",
            ]
        )

        func applying(_ p: LunaRemoteUIConfigPatch.BoardPatch?) -> BoardConfig {
            guard let p else { return self }
            let cleanTitle = LunaRemoteUIConfig.nonEmptyString(p.defaultBucketTitle) ?? defaultBucketTitle
            let cleanKeywords = LunaRemoteUIConfig.nonEmptyStrings(p.issueKeywords) ?? issueKeywords
            let cleanDirs: Set<String> = {
                guard let raw = p.genericWorkspaceDirNames else { return genericWorkspaceDirNames }
                let mapped = Set(raw.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() })
                return mapped.isEmpty ? genericWorkspaceDirNames : mapped.union(["", "/", "~", ".", ".."])
            }()
            return BoardConfig(
                leavesLimit: LunaRemoteUIConfig.clamp(p.leavesLimit ?? leavesLimit, 1 ... 50),
                mainlineLeavesLimit: LunaRemoteUIConfig.clamp(p.mainlineLeavesLimit ?? mainlineLeavesLimit, 1 ... 50),
                branchesLimit: LunaRemoteUIConfig.clamp(p.branchesLimit ?? branchesLimit, 1 ... 50),
                blackboardNodesLimit: LunaRemoteUIConfig.clamp(
                    p.blackboardNodesLimit ?? blackboardNodesLimit,
                    1 ... 50
                ),
                membersLimit: LunaRemoteUIConfig.clamp(p.membersLimit ?? membersLimit, 1 ... 50),
                cardMembersLimit: LunaRemoteUIConfig.clamp(p.cardMembersLimit ?? cardMembersLimit, 1 ... 20),
                artifactsLimit: LunaRemoteUIConfig.clamp(p.artifactsLimit ?? artifactsLimit, 1 ... 50),
                canvasArtifactsLimit: LunaRemoteUIConfig.clamp(
                    p.canvasArtifactsLimit ?? canvasArtifactsLimit,
                    1 ... 50
                ),
                scopedArtifactsLimit: LunaRemoteUIConfig.clamp(
                    p.scopedArtifactsLimit ?? scopedArtifactsLimit,
                    1 ... 50
                ),
                collabGroupsLimit: LunaRemoteUIConfig.clamp(p.collabGroupsLimit ?? collabGroupsLimit, 1 ... 50),
                groupThreadsLimit: LunaRemoteUIConfig.clamp(p.groupThreadsLimit ?? groupThreadsLimit, 1 ... 100),
                maxNodes: LunaRemoteUIConfig.clamp(p.maxNodes ?? maxNodes, 20 ... 500),
                maxEdges: LunaRemoteUIConfig.clamp(p.maxEdges ?? maxEdges, 20 ... 800),
                silentTimeoutMinutes: LunaRemoteUIConfig.clamp(
                    p.silentTimeoutMinutes ?? silentTimeoutMinutes,
                    5 ... 240
                ),
                defaultBucketTitle: cleanTitle,
                issueKeywords: cleanKeywords,
                genericWorkspaceDirNames: cleanDirs
            )
        }
    }

    public struct AssistantConfig: Sendable, Equatable {
        public let healthActionsLimit: Int
        public let travelLimit: Int
        public let healthSamplesLimit: Int
        public let eventsLimit: Int
        public let remindersLimit: Int
        public let medicalRecordsLimit: Int
        public let medicalUploadPreviewLimit: Int
        public let medicalRecordsMaxRetained: Int
        public let contextTodayEventsLimit: Int
        public let contextUpcomingEventsLimit: Int
        public let contextTravelLimit: Int
        public let contextRemindersLimit: Int
        public let contextNoteMaxChars: Int
        public let summaryTodayEventsLimit: Int
        public let summaryUpcomingEventsLimit: Int
        public let summaryRemindersLimit: Int
        public let summaryTravelLimit: Int
        public let summaryFootprintsLimit: Int

        public static let defaults = AssistantConfig(
            healthActionsLimit: 3,
            travelLimit: 4,
            healthSamplesLimit: 20,
            eventsLimit: 15,
            remindersLimit: 10,
            medicalRecordsLimit: 15,
            medicalUploadPreviewLimit: 8,
            medicalRecordsMaxRetained: 100,
            contextTodayEventsLimit: 25,
            contextUpcomingEventsLimit: 20,
            contextTravelLimit: 12,
            contextRemindersLimit: 25,
            contextNoteMaxChars: 160,
            summaryTodayEventsLimit: 8,
            summaryUpcomingEventsLimit: 6,
            summaryRemindersLimit: 6,
            summaryTravelLimit: 5,
            summaryFootprintsLimit: 6
        )

        func applying(_ p: LunaRemoteUIConfigPatch.AssistantPatch?) -> AssistantConfig {
            guard let p else { return self }
            let c = LunaRemoteUIConfig.clamp
            return AssistantConfig(
                healthActionsLimit: c(p.healthActionsLimit ?? healthActionsLimit, 1 ... 20),
                travelLimit: c(p.travelLimit ?? travelLimit, 1 ... 20),
                healthSamplesLimit: c(p.healthSamplesLimit ?? healthSamplesLimit, 1 ... 100),
                eventsLimit: c(p.eventsLimit ?? eventsLimit, 1 ... 50),
                remindersLimit: c(p.remindersLimit ?? remindersLimit, 1 ... 50),
                medicalRecordsLimit: c(p.medicalRecordsLimit ?? medicalRecordsLimit, 1 ... 50),
                medicalUploadPreviewLimit: c(p.medicalUploadPreviewLimit ?? medicalUploadPreviewLimit, 1 ... 50),
                medicalRecordsMaxRetained: c(p.medicalRecordsMaxRetained ?? medicalRecordsMaxRetained, 20 ... 500),
                contextTodayEventsLimit: c(p.contextTodayEventsLimit ?? contextTodayEventsLimit, 5 ... 100),
                contextUpcomingEventsLimit: c(p.contextUpcomingEventsLimit ?? contextUpcomingEventsLimit, 5 ... 100),
                contextTravelLimit: c(p.contextTravelLimit ?? contextTravelLimit, 2 ... 50),
                contextRemindersLimit: c(p.contextRemindersLimit ?? contextRemindersLimit, 5 ... 100),
                contextNoteMaxChars: c(p.contextNoteMaxChars ?? contextNoteMaxChars, 40 ... 1000),
                summaryTodayEventsLimit: c(p.summaryTodayEventsLimit ?? summaryTodayEventsLimit, 2 ... 30),
                summaryUpcomingEventsLimit: c(p.summaryUpcomingEventsLimit ?? summaryUpcomingEventsLimit, 2 ... 30),
                summaryRemindersLimit: c(p.summaryRemindersLimit ?? summaryRemindersLimit, 2 ... 30),
                summaryTravelLimit: c(p.summaryTravelLimit ?? summaryTravelLimit, 1 ... 20),
                summaryFootprintsLimit: c(p.summaryFootprintsLimit ?? summaryFootprintsLimit, 1 ... 30)
            )
        }
    }

    public struct PromptsConfig: Sendable, Equatable {
        public let healthSystemPrompt: String
        public let healthTemperature: Double
        public let healthMaxTokens: Int
        public let healthTimeoutSeconds: Int
        public let watchDiarySystemPrompt: String
        public let watchDiaryTemperature: Double
        public let watchDiaryMaxTokens: Int
        public let watchDiaryTimeoutSeconds: Int

        public static let defaultHealthSystemPrompt =
            "你是用户的私人健康与行程节奏助理（融合个人 14–30 天基线、运动负荷、地理位置/今日足迹、日程航班、早中晚时段与持久健康要点记忆）。\n严格规则：\n1. 只分析用户实际提供的数据；未出现的指标一律忽略，绝不提“缺少 XX”，不因缺失拉低分数，不做医疗诊断。\n2. 重点融合「运动负荷（步数/活动能量/锻炼时长/步行心率/VO2Max/运动状态）」与「地理位置/今日足迹（常驻 vs 出差、移动跨度、晚间是否已安定）+ 日程航班」，结合当前时段（早间/午间/晚间）给当下最实用的判断。\n3. 贯彻 Gentler Streak 反内疚原则：如果恢复偏低、双指标离群或今日运动/奔波消耗已超平时，明确鼓励“今天该歇就歇，休息也是完成任务”，绝不制造运动焦虑。\n4. 简体中文大白话，短句直接。仅返回合法 JSON，不要 markdown 代码块，不要多余解释。JSON 格式：\n{\"score\": 0到100整数, \"grade\": \"极佳|良好|一般|需休息\", \"recoveryLevel\": \"green|yellow|red\", \"periodLabel\": \"早间|午间|晚间\", \"headline\": \"1句26字以内大白话总判断\", \"actions\": [\"当下最该做的具体动作1（含运动或位置行程结合）\", \"具体动作2\", \"具体动作3\"], \"signals\": [\"关键发现1（带个人基线对比）\", \"关键发现2\"], \"advice\": \"一句温和收尾建议\", \"alerts\": [\"仅当存在明确双指标偏离或高负荷叠加出差风险时填写，正常则为空数组[]\"]}"

        public static let defaultWatchDiarySystemPrompt =
            "你是用户的贴身个人助理，负责用手机优先的简体中文大白话整理语音日记。\n严格规则：\n1. 口语去冗余：自动剔除「嗯、啊、那个、就是说、然后」等口头禅、自我改口与重复绕弯，只保留有效信息与真实数字。\n2. 中英混说标点：修正语音转写的断句与标点，专有名词、产品名与英文术语保持原样，不强行翻译。\n3. 忠实不编造：严格依据录音内容整理，绝不脑补未提及的时间、人名、金额或决定，不堆砌客套话。\n4. 行动导向：优先提炼可执行待办、关键日程/约定时间与情绪精力变化，结论前置、分点简短，方便手机一眼扫完。\n5. 如果录音里明确提到「应酬喝酒、晚吃、咖啡、出差、吃药/补剂、高强度运动」中的任何行为，请在结尾另起一行写「行为标签：标签1、标签2」（未提及则不要写这一行）。"

        public static let defaults = PromptsConfig(
            healthSystemPrompt: defaultHealthSystemPrompt,
            healthTemperature: 0.25,
            healthMaxTokens: 1200,
            healthTimeoutSeconds: 35,
            watchDiarySystemPrompt: defaultWatchDiarySystemPrompt,
            watchDiaryTemperature: 0.3,
            watchDiaryMaxTokens: 2048,
            watchDiaryTimeoutSeconds: 120
        )

        func applying(_ p: LunaRemoteUIConfigPatch.PromptsPatch?) -> PromptsConfig {
            guard let p else { return self }
            return PromptsConfig(
                healthSystemPrompt: LunaRemoteUIConfig.nonEmptyString(p.healthSystemPrompt) ?? healthSystemPrompt,
                healthTemperature: LunaRemoteUIConfig.clampDouble(
                    p.healthTemperature ?? healthTemperature,
                    0.0 ... 1.5
                ),
                healthMaxTokens: LunaRemoteUIConfig.clamp(p.healthMaxTokens ?? healthMaxTokens, 256 ... 4096),
                healthTimeoutSeconds: LunaRemoteUIConfig.clamp(
                    p.healthTimeoutSeconds ?? healthTimeoutSeconds,
                    10 ... 120
                ),
                watchDiarySystemPrompt: LunaRemoteUIConfig
                    .nonEmptyString(p.watchDiarySystemPrompt) ?? watchDiarySystemPrompt,
                watchDiaryTemperature: LunaRemoteUIConfig.clampDouble(
                    p.watchDiaryTemperature ?? watchDiaryTemperature,
                    0.0 ... 1.5
                ),
                watchDiaryMaxTokens: LunaRemoteUIConfig.clamp(
                    p.watchDiaryMaxTokens ?? watchDiaryMaxTokens,
                    256 ... 8192
                ),
                watchDiaryTimeoutSeconds: LunaRemoteUIConfig.clamp(
                    p.watchDiaryTimeoutSeconds ?? watchDiaryTimeoutSeconds,
                    15 ... 300
                )
            )
        }
    }

    public struct QuickPresetsConfig: Sendable, Equatable {
        public let videoShotEdits: [LunaVideoShotQuickPresetItem]
        public let whiteboardEdgeLabels: [String]

        public static let defaults = QuickPresetsConfig(
            videoShotEdits: [
                LunaVideoShotQuickPresetItem(
                    id: "conversational",
                    title: "更口语",
                    symbolName: "bubble.left.fill",
                    instruction: "把这一镜的台词改得更口语自然、好上口"
                ),
                LunaVideoShotQuickPresetItem(
                    id: "concise",
                    title: "更精炼",
                    symbolName: "scissors",
                    instruction: "把这一镜的台词改得更精炼有力，控制时长不拖沓"
                ),
                LunaVideoShotQuickPresetItem(
                    id: "emotional",
                    title: "加情绪",
                    symbolName: "flame.fill",
                    instruction: "给这一镜的台词增加情绪张力和记忆点"
                ),
                LunaVideoShotQuickPresetItem(
                    id: "visual",
                    title: "改镜头画面",
                    symbolName: "camera.viewfinder",
                    instruction: "优化这一镜的画面描述和镜头动作，让画面更有冲击力"
                ),
            ],
            whiteboardEdgeLabels: ["先做这个", "等它结果", "依赖关系", "一起推进"]
        )

        func applying(_ p: LunaRemoteUIConfigPatch.QuickPresetsPatch?) -> QuickPresetsConfig {
            guard let p else { return self }
            let validShots = (p.videoShotEdits ?? []).filter { !$0.title.isEmpty && !$0.instruction.isEmpty }
            let validLabels = LunaRemoteUIConfig.nonEmptyStrings(p.whiteboardEdgeLabels) ?? whiteboardEdgeLabels
            return QuickPresetsConfig(
                videoShotEdits: validShots.isEmpty ? videoShotEdits : Array(validShots.prefix(12)),
                whiteboardEdgeLabels: Array(validLabels.prefix(12))
            )
        }
    }

    public struct ModelsConfig: Sendable, Equatable {
        public let menuOptionsLimit: Int
        public let providerPreviewLimit: Int
        public let defaultSeedModels: [String]

        public static let defaults = ModelsConfig(
            menuOptionsLimit: 12,
            providerPreviewLimit: 4,
            defaultSeedModels: ["gemini-4-neon", "gemini-4-argon", "gemini-3.8-flash", "claude-sonnet-5-5"]
        )

        func applying(_ p: LunaRemoteUIConfigPatch.ModelsPatch?) -> ModelsConfig {
            guard let p else { return self }
            let cleanSeeds = LunaRemoteUIConfig.nonEmptyStrings(p.defaultSeedModels) ?? defaultSeedModels
            return ModelsConfig(
                menuOptionsLimit: LunaRemoteUIConfig.clamp(p.menuOptionsLimit ?? menuOptionsLimit, 3 ... 50),
                providerPreviewLimit: LunaRemoteUIConfig.clamp(
                    p.providerPreviewLimit ?? providerPreviewLimit,
                    1 ... 20
                ),
                defaultSeedModels: Array(cleanSeeds.prefix(20))
            )
        }
    }

    public let board: BoardConfig
    public let assistant: AssistantConfig
    public let prompts: PromptsConfig
    public let quickPresets: QuickPresetsConfig
    public let models: ModelsConfig

    public static let defaults = LunaRemoteUIConfig(
        board: .defaults,
        assistant: .defaults,
        prompts: .defaults,
        quickPresets: .defaults,
        models: .defaults
    )

    public func applying(_ patch: LunaRemoteUIConfigPatch?) -> LunaRemoteUIConfig {
        guard let patch else { return self }
        return LunaRemoteUIConfig(
            board: board.applying(patch.board),
            assistant: assistant.applying(patch.assistant),
            prompts: prompts.applying(patch.prompts),
            quickPresets: quickPresets.applying(patch.quickPresets),
            models: models.applying(patch.models)
        )
    }

    public static func resolve(
        relayPatch: LunaRemoteUIConfigPatch?,
        capabilitiesPatch: LunaRemoteUIConfigPatch?
    ) -> LunaRemoteUIConfig {
        defaults.applying(relayPatch).applying(capabilitiesPatch)
    }

    static func clamp(_ value: Int, _ range: ClosedRange<Int>) -> Int {
        min(max(value, range.lowerBound), range.upperBound)
    }

    static func clampDouble(_ value: Double, _ range: ClosedRange<Double>) -> Double {
        guard value.isFinite else { return range.lowerBound }
        return min(max(value, range.lowerBound), range.upperBound)
    }

    static func nonEmptyString(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        return trimmed
    }

    static func nonEmptyStrings(_ raw: [String]?) -> [String]? {
        guard let raw else { return nil }
        var seen: Set<String> = []
        let cleaned = raw.compactMap { item -> String? in
            let trimmed = item.trimmingCharacters(in: .whitespacesAndNewlines)
            return (!trimmed.isEmpty && seen.insert(trimmed).inserted) ? trimmed : nil
        }
        return cleaned.isEmpty ? nil : cleaned
    }
}
