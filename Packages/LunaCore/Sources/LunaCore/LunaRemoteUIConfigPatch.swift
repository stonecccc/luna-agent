import Foundation

// MARK: - 远程 UI 参数补丁模型（局部字段可选，100% 向后兼容）

public struct LunaVideoShotQuickPresetItem: Codable, Sendable, Equatable, Hashable, Identifiable {
    public let id: String
    public let title: String
    public let symbolName: String
    public let instruction: String

    public init(id: String? = nil, title: String, symbolName: String = "sparkles", instruction: String) {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanId = (id ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanSymbol = symbolName.trimmingCharacters(in: .whitespacesAndNewlines)
        self.id = cleanId.isEmpty ? cleanTitle : cleanId
        self.title = cleanTitle
        self.symbolName = cleanSymbol.isEmpty ? "sparkles" : cleanSymbol
        self.instruction = instruction.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private enum CodingKeys: String, CodingKey {
        case id, title, symbolName, instruction
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let title = (try? c.decodeIfPresent(String.self, forKey: .title))?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let rawId = (try? c.decodeIfPresent(String.self, forKey: .id))?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let symbol = (try? c.decodeIfPresent(String.self, forKey: .symbolName))?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let instruction = (try? c.decodeIfPresent(String.self, forKey: .instruction))?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        id = rawId.isEmpty ? title : rawId
        self.title = title
        symbolName = symbol.isEmpty ? "sparkles" : symbol
        self.instruction = instruction
    }
}

public struct LunaRemoteUIConfigPatch: Codable, Sendable, Equatable, Hashable {
    public struct BoardPatch: Codable, Sendable, Equatable, Hashable {
        public var leavesLimit: Int?
        public var mainlineLeavesLimit: Int?
        public var branchesLimit: Int?
        public var blackboardNodesLimit: Int?
        public var membersLimit: Int?
        public var cardMembersLimit: Int?
        public var artifactsLimit: Int?
        public var canvasArtifactsLimit: Int?
        public var scopedArtifactsLimit: Int?
        public var collabGroupsLimit: Int?
        public var groupThreadsLimit: Int?
        public var maxNodes: Int?
        public var maxEdges: Int?
        public var silentTimeoutMinutes: Int?
        public var defaultBucketTitle: String?
        public var issueKeywords: [String]?
        public var genericWorkspaceDirNames: [String]?

        public init(
            leavesLimit: Int? = nil,
            mainlineLeavesLimit: Int? = nil,
            branchesLimit: Int? = nil,
            blackboardNodesLimit: Int? = nil,
            membersLimit: Int? = nil,
            cardMembersLimit: Int? = nil,
            artifactsLimit: Int? = nil,
            canvasArtifactsLimit: Int? = nil,
            scopedArtifactsLimit: Int? = nil,
            collabGroupsLimit: Int? = nil,
            groupThreadsLimit: Int? = nil,
            maxNodes: Int? = nil,
            maxEdges: Int? = nil,
            silentTimeoutMinutes: Int? = nil,
            defaultBucketTitle: String? = nil,
            issueKeywords: [String]? = nil,
            genericWorkspaceDirNames: [String]? = nil
        ) {
            self.leavesLimit = leavesLimit
            self.mainlineLeavesLimit = mainlineLeavesLimit
            self.branchesLimit = branchesLimit
            self.blackboardNodesLimit = blackboardNodesLimit
            self.membersLimit = membersLimit
            self.cardMembersLimit = cardMembersLimit
            self.artifactsLimit = artifactsLimit
            self.canvasArtifactsLimit = canvasArtifactsLimit
            self.scopedArtifactsLimit = scopedArtifactsLimit
            self.collabGroupsLimit = collabGroupsLimit
            self.groupThreadsLimit = groupThreadsLimit
            self.maxNodes = maxNodes
            self.maxEdges = maxEdges
            self.silentTimeoutMinutes = silentTimeoutMinutes
            self.defaultBucketTitle = defaultBucketTitle
            self.issueKeywords = issueKeywords
            self.genericWorkspaceDirNames = genericWorkspaceDirNames
        }

        private enum CodingKeys: String, CodingKey {
            case leavesLimit, mainlineLeavesLimit, branchesLimit, blackboardNodesLimit
            case membersLimit, cardMembersLimit, artifactsLimit, canvasArtifactsLimit
            case scopedArtifactsLimit, collabGroupsLimit, groupThreadsLimit
            case maxNodes, maxEdges, silentTimeoutMinutes, timeoutMinutes
            case defaultBucketTitle, issueKeywords, genericWorkspaceDirNames
        }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            leavesLimit = try? c.decodeIfPresent(Int.self, forKey: .leavesLimit)
            mainlineLeavesLimit = try? c.decodeIfPresent(Int.self, forKey: .mainlineLeavesLimit)
            branchesLimit = try? c.decodeIfPresent(Int.self, forKey: .branchesLimit)
            blackboardNodesLimit = try? c.decodeIfPresent(Int.self, forKey: .blackboardNodesLimit)
            membersLimit = try? c.decodeIfPresent(Int.self, forKey: .membersLimit)
            cardMembersLimit = try? c.decodeIfPresent(Int.self, forKey: .cardMembersLimit)
            artifactsLimit = try? c.decodeIfPresent(Int.self, forKey: .artifactsLimit)
            canvasArtifactsLimit = try? c.decodeIfPresent(Int.self, forKey: .canvasArtifactsLimit)
            scopedArtifactsLimit = try? c.decodeIfPresent(Int.self, forKey: .scopedArtifactsLimit)
            collabGroupsLimit = try? c.decodeIfPresent(Int.self, forKey: .collabGroupsLimit)
            groupThreadsLimit = try? c.decodeIfPresent(Int.self, forKey: .groupThreadsLimit)
            maxNodes = try? c.decodeIfPresent(Int.self, forKey: .maxNodes)
            maxEdges = try? c.decodeIfPresent(Int.self, forKey: .maxEdges)
            silentTimeoutMinutes = (try? c.decodeIfPresent(Int.self, forKey: .silentTimeoutMinutes))
                ?? (try? c.decodeIfPresent(Int.self, forKey: .timeoutMinutes))
            defaultBucketTitle = try? c.decodeIfPresent(String.self, forKey: .defaultBucketTitle)
            issueKeywords = try? c.decodeIfPresent([String].self, forKey: .issueKeywords)
            genericWorkspaceDirNames = try? c.decodeIfPresent([String].self, forKey: .genericWorkspaceDirNames)
        }

        public func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encodeIfPresent(leavesLimit, forKey: .leavesLimit)
            try c.encodeIfPresent(mainlineLeavesLimit, forKey: .mainlineLeavesLimit)
            try c.encodeIfPresent(branchesLimit, forKey: .branchesLimit)
            try c.encodeIfPresent(blackboardNodesLimit, forKey: .blackboardNodesLimit)
            try c.encodeIfPresent(membersLimit, forKey: .membersLimit)
            try c.encodeIfPresent(cardMembersLimit, forKey: .cardMembersLimit)
            try c.encodeIfPresent(artifactsLimit, forKey: .artifactsLimit)
            try c.encodeIfPresent(canvasArtifactsLimit, forKey: .canvasArtifactsLimit)
            try c.encodeIfPresent(scopedArtifactsLimit, forKey: .scopedArtifactsLimit)
            try c.encodeIfPresent(collabGroupsLimit, forKey: .collabGroupsLimit)
            try c.encodeIfPresent(groupThreadsLimit, forKey: .groupThreadsLimit)
            try c.encodeIfPresent(maxNodes, forKey: .maxNodes)
            try c.encodeIfPresent(maxEdges, forKey: .maxEdges)
            try c.encodeIfPresent(silentTimeoutMinutes, forKey: .silentTimeoutMinutes)
            try c.encodeIfPresent(defaultBucketTitle, forKey: .defaultBucketTitle)
            try c.encodeIfPresent(issueKeywords, forKey: .issueKeywords)
            try c.encodeIfPresent(genericWorkspaceDirNames, forKey: .genericWorkspaceDirNames)
        }
    }

    public struct AssistantPatch: Codable, Sendable, Equatable, Hashable {
        public var healthActionsLimit: Int?
        public var travelLimit: Int?
        public var healthSamplesLimit: Int?
        public var eventsLimit: Int?
        public var remindersLimit: Int?
        public var medicalRecordsLimit: Int?
        public var medicalUploadPreviewLimit: Int?
        public var medicalRecordsMaxRetained: Int?
        public var contextTodayEventsLimit: Int?
        public var contextUpcomingEventsLimit: Int?
        public var contextTravelLimit: Int?
        public var contextRemindersLimit: Int?
        public var contextNoteMaxChars: Int?
        public var summaryTodayEventsLimit: Int?
        public var summaryUpcomingEventsLimit: Int?
        public var summaryRemindersLimit: Int?
        public var summaryTravelLimit: Int?
        public var summaryFootprintsLimit: Int?

        public init(
            healthActionsLimit: Int? = nil,
            travelLimit: Int? = nil,
            healthSamplesLimit: Int? = nil,
            eventsLimit: Int? = nil,
            remindersLimit: Int? = nil,
            medicalRecordsLimit: Int? = nil,
            medicalUploadPreviewLimit: Int? = nil,
            medicalRecordsMaxRetained: Int? = nil,
            contextTodayEventsLimit: Int? = nil,
            contextUpcomingEventsLimit: Int? = nil,
            contextTravelLimit: Int? = nil,
            contextRemindersLimit: Int? = nil,
            contextNoteMaxChars: Int? = nil,
            summaryTodayEventsLimit: Int? = nil,
            summaryUpcomingEventsLimit: Int? = nil,
            summaryRemindersLimit: Int? = nil,
            summaryTravelLimit: Int? = nil,
            summaryFootprintsLimit: Int? = nil
        ) {
            self.healthActionsLimit = healthActionsLimit
            self.travelLimit = travelLimit
            self.healthSamplesLimit = healthSamplesLimit
            self.eventsLimit = eventsLimit
            self.remindersLimit = remindersLimit
            self.medicalRecordsLimit = medicalRecordsLimit
            self.medicalUploadPreviewLimit = medicalUploadPreviewLimit
            self.medicalRecordsMaxRetained = medicalRecordsMaxRetained
            self.contextTodayEventsLimit = contextTodayEventsLimit
            self.contextUpcomingEventsLimit = contextUpcomingEventsLimit
            self.contextTravelLimit = contextTravelLimit
            self.contextRemindersLimit = contextRemindersLimit
            self.contextNoteMaxChars = contextNoteMaxChars
            self.summaryTodayEventsLimit = summaryTodayEventsLimit
            self.summaryUpcomingEventsLimit = summaryUpcomingEventsLimit
            self.summaryRemindersLimit = summaryRemindersLimit
            self.summaryTravelLimit = summaryTravelLimit
            self.summaryFootprintsLimit = summaryFootprintsLimit
        }
    }

    public struct PromptsPatch: Codable, Sendable, Equatable, Hashable {
        public var healthSystemPrompt: String?
        public var healthTemperature: Double?
        public var healthMaxTokens: Int?
        public var healthTimeoutSeconds: Int?
        public var watchDiarySystemPrompt: String?
        public var watchDiaryTemperature: Double?
        public var watchDiaryMaxTokens: Int?
        public var watchDiaryTimeoutSeconds: Int?

        public init(
            healthSystemPrompt: String? = nil,
            healthTemperature: Double? = nil,
            healthMaxTokens: Int? = nil,
            healthTimeoutSeconds: Int? = nil,
            watchDiarySystemPrompt: String? = nil,
            watchDiaryTemperature: Double? = nil,
            watchDiaryMaxTokens: Int? = nil,
            watchDiaryTimeoutSeconds: Int? = nil
        ) {
            self.healthSystemPrompt = healthSystemPrompt
            self.healthTemperature = healthTemperature
            self.healthMaxTokens = healthMaxTokens
            self.healthTimeoutSeconds = healthTimeoutSeconds
            self.watchDiarySystemPrompt = watchDiarySystemPrompt
            self.watchDiaryTemperature = watchDiaryTemperature
            self.watchDiaryMaxTokens = watchDiaryMaxTokens
            self.watchDiaryTimeoutSeconds = watchDiaryTimeoutSeconds
        }
    }

    public struct QuickPresetsPatch: Codable, Sendable, Equatable, Hashable {
        public var videoShotEdits: [LunaVideoShotQuickPresetItem]?
        public var whiteboardEdgeLabels: [String]?

        public init(videoShotEdits: [LunaVideoShotQuickPresetItem]? = nil, whiteboardEdgeLabels: [String]? = nil) {
            self.videoShotEdits = videoShotEdits
            self.whiteboardEdgeLabels = whiteboardEdgeLabels
        }
    }

    public struct ModelsPatch: Codable, Sendable, Equatable, Hashable {
        public var menuOptionsLimit: Int?
        public var providerPreviewLimit: Int?
        public var defaultSeedModels: [String]?

        public init(
            menuOptionsLimit: Int? = nil,
            providerPreviewLimit: Int? = nil,
            defaultSeedModels: [String]? = nil
        ) {
            self.menuOptionsLimit = menuOptionsLimit
            self.providerPreviewLimit = providerPreviewLimit
            self.defaultSeedModels = defaultSeedModels
        }
    }

    public var board: BoardPatch?
    public var assistant: AssistantPatch?
    public var prompts: PromptsPatch?
    public var quickPresets: QuickPresetsPatch?
    public var models: ModelsPatch?

    public init(
        board: BoardPatch? = nil,
        assistant: AssistantPatch? = nil,
        prompts: PromptsPatch? = nil,
        quickPresets: QuickPresetsPatch? = nil,
        models: ModelsPatch? = nil
    ) {
        self.board = board
        self.assistant = assistant
        self.prompts = prompts
        self.quickPresets = quickPresets
        self.models = models
    }
}
