import Foundation
#if canImport(UIKit)
import UIKit
typealias LunaPlatformImage = UIImage
#elseif canImport(AppKit)
import AppKit
typealias LunaPlatformImage = NSImage
#endif

private extension KeyedDecodingContainer {
    func firstNonEmptyString(_ keys: [K]) -> String? {
        for k in keys {
            if let v = try? decodeIfPresent(String.self, forKey: k),
               !v.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return v
            }
        }
        return nil
    }
}

// MARK: - Navigation Tabs (精简 3 个一级 Tab：工作台 / 智能助理 / 看板)
enum LunaTab: String, CaseIterable, Identifiable {
    case results, inbox, board
    var id: String { rawValue }
    var title: String {
        switch self { case .results: return "工作台"; case .inbox: return "智能助理"; case .board: return "看板" }
    }
    var systemImage: String {
        switch self { case .results: return "square.grid.2x2"; case .inbox: return "bubble.left.and.bubble.right"; case .board: return "rectangle.split.3x1" }
    }
    var selectedSystemImage: String {
        switch self { case .results: return "square.grid.2x2.fill"; case .inbox: return "bubble.left.and.bubble.right.fill"; case .board: return "rectangle.split.3x1.fill" }
    }
}

// MARK: - Canonical Device Appearances
enum OfficeAppearanceKind: String, CaseIterable, Codable, Identifiable {
    case macMini = "mac-mini", macbook = "macbook", server = "server", desktop = "desktop", laptop = "laptop", allInOne = "all-in-one"
    var id: String { rawValue }
    var label: String {
        switch self {
        case .macMini: return "桌面主机"; case .macbook: return "MacBook"; case .server: return "服务器"
        case .desktop: return "台式电脑"; case .laptop: return "笔记本"; case .allInOne: return "一体机"
        }
    }
}

// MARK: - Core Domain Models
struct LunaOffice: Identifiable, Codable, Hashable {
    var id: String, name: String, deviceLabel: String, appearance: OfficeAppearanceKind, isBound: Bool, lastSyncLabel: String, sourceTag: String
    var isOffline: Bool { isBound && (sourceTag == "离线" || lastSyncLabel == "离线") }

    static func canonicalDeviceKey(id: String, name: String, label: String = "") -> String {
        let combined = compactToken("\(id) \(name) \(label)")
        if combined.contains("macmini") || (combined.contains("mac") && combined.contains("mini")) { return "mac-mini" }
        let cleanedName = normalizeDisplayName(name)
        if !cleanedName.isEmpty { return "name:\(cleanedName)" }
        let cleanedId = normalizeDeviceId(id)
        if !cleanedId.isEmpty { return "id:\(cleanedId)" }
        let cleanedLabel = normalizeDisplayName(label)
        return cleanedLabel.isEmpty ? id.lowercased() : "label:\(cleanedLabel)"
    }

    var canonicalDeviceKey: String { Self.canonicalDeviceKey(id: id, name: name, label: deviceLabel) }

    func matchesDevice(id otherId: String, name otherName: String, label otherLabel: String = "") -> Bool {
        if id == otherId || id == "board-\(otherId)" || otherId == "board-\(id)" { return true }
        if canonicalDeviceKey == Self.canonicalDeviceKey(id: otherId, name: otherName, label: otherLabel) { return true }
        let myId = Self.normalizeDeviceId(id), targetId = Self.normalizeDeviceId(otherId)
        if !myId.isEmpty && !targetId.isEmpty && !Self.isGeneratedOfficeId(id) && !Self.isGeneratedOfficeId(otherId) && myId == targetId { return true }
        let myName = Self.normalizeDisplayName(name), targetName = Self.normalizeDisplayName(otherName)
        return !myName.isEmpty && !targetName.isEmpty && myName == targetName
    }

    static func deduplicated(_ list: [LunaOffice]) -> [LunaOffice] {
        var result: [LunaOffice] = []
        for office in list {
            if let idx = result.firstIndex(where: { $0.matchesDevice(id: office.id, name: office.name, label: office.deviceLabel) }) {
                result[idx] = merge(primary: result[idx], secondary: office)
            } else {
                result.append(office)
            }
        }
        return result
    }

    private static let placeholderLabels: Set<String> = ["", "已发现设备", "已通过配置导入", "自定义设备"]
    private static let nameSuffixes = ["主控台", "主控机", "主控", "办公室", "办公", "工作站", "主力机", "主机", "节点", "设备", "终端", "primary", "master", "main", "office", "host", "node", "device"]
    private static let trimChars = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "-_·()（）"))

    private static func merge(primary: LunaOffice, secondary: LunaOffice) -> LunaOffice {
        let swap = primary.id.hasPrefix("board-") && !secondary.id.hasPrefix("board-")
        var merged = swap ? secondary : primary
        let incoming = swap ? primary : secondary
        merged.isBound = merged.isBound || incoming.isBound
        if placeholderLabels.contains(merged.deviceLabel.trimmingCharacters(in: .whitespacesAndNewlines)),
           !placeholderLabels.contains(incoming.deviceLabel.trimmingCharacters(in: .whitespacesAndNewlines)) {
            merged.deviceLabel = incoming.deviceLabel
        }
        if merged.sourceTag != "在线" && incoming.sourceTag == "在线" {
            merged.sourceTag = "在线"; merged.lastSyncLabel = incoming.lastSyncLabel
        }
        return merged
    }

    private static func isGeneratedOfficeId(_ rawId: String) -> Bool {
        let lower = rawId.lowercased()
        guard lower.hasPrefix("office-") else { return false }
        let suffix = lower.dropFirst(7)
        return suffix.count == 8 && suffix.allSatisfy(\.isHexDigit)
    }

    private static func normalizeDeviceId(_ raw: String) -> String {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        for prefix in ["board-", "office-", "device-", "host-"] where value.hasPrefix(prefix) {
            value = String(value.dropFirst(prefix.count))
        }
        return compactToken(value)
    }

    private static func normalizeDisplayName(_ raw: String) -> String {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var changed = true
        while changed {
            changed = false
            value = value.trimmingCharacters(in: trimChars)
            for suffix in nameSuffixes where value.hasSuffix(suffix) && value.count > suffix.count {
                value = String(value.dropLast(suffix.count)); changed = true; break
            }
        }
        return compactToken(value)
    }

    private static func compactToken(_ raw: String) -> String {
        String(raw.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) })
    }
}

struct LunaMulticaPairPayload: Codable {
    let v: Int?, type: String?, server: String, ws: String, name: String?, token: String, host: String?
    let groupBoardURL: String?, groupBoardToken: String?
    let relayWebSocketURL: String?, relayBaseURL: String?, relayAPIKey: String?
    let remoteConfigURL: String?, remoteConfigToken: String?, announcementURL: String?
    let mausBotURL: String?, mausBotToken: String?, macPairInvite: String?
    let e2eeVersion: Int?, e2eeMacPubKey: String?, e2eeRoomId: String?, e2eeRelayURL: String?

    init(
        v: Int? = 1, type: String? = "luna-multica-pair", server: String, ws: String, name: String? = nil, token: String,
        host: String? = nil, groupBoardURL: String? = nil, groupBoardToken: String? = nil,
        relayWebSocketURL: String? = nil, relayBaseURL: String? = nil, relayAPIKey: String? = nil,
        remoteConfigURL: String? = nil, remoteConfigToken: String? = nil, announcementURL: String? = nil,
        mausBotURL: String? = nil, mausBotToken: String? = nil, macPairInvite: String? = nil,
        e2eeVersion: Int? = nil, e2eeMacPubKey: String? = nil, e2eeRoomId: String? = nil, e2eeRelayURL: String? = nil
    ) {
        self.v = v; self.type = type; self.server = server; self.ws = ws; self.name = name; self.token = token; self.host = host
        self.groupBoardURL = groupBoardURL; self.groupBoardToken = groupBoardToken
        self.relayWebSocketURL = relayWebSocketURL; self.relayBaseURL = relayBaseURL; self.relayAPIKey = relayAPIKey
        self.remoteConfigURL = remoteConfigURL; self.remoteConfigToken = remoteConfigToken; self.announcementURL = announcementURL
        self.mausBotURL = mausBotURL; self.mausBotToken = mausBotToken; self.macPairInvite = macPairInvite
        self.e2eeVersion = e2eeVersion; self.e2eeMacPubKey = e2eeMacPubKey; self.e2eeRoomId = e2eeRoomId; self.e2eeRelayURL = e2eeRelayURL
    }

    func encodedJSONString() -> String? {
        (try? LunaJSON.encoder.encode(self)).flatMap { String(data: $0, encoding: .utf8) }
    }

    static func parse(raw: String) -> LunaMulticaPairPayload? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        func decodeValid(_ data: Data) -> LunaMulticaPairPayload? {
            guard let d = try? LunaJSON.decoder.decode(LunaMulticaPairPayload.self, from: data),
                  !d.server.isEmpty, !d.ws.isEmpty, !d.token.isEmpty else { return nil }
            return d
        }
        if let data = trimmed.data(using: .utf8), let d = decodeValid(data) { return d }
        guard let url = URL(string: trimmed), let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems else { return nil }
        if let b64 = items.first(where: { $0.name == "data" })?.value {
            var std = b64.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
            while std.count % 4 != 0 { std.append("=") }
            if let data = Data(base64Encoded: std), let d = decodeValid(data) { return d }
        }
        let val = { (k: String) in items.first(where: { $0.name == k })?.value }
        if let s = val("server"), let w = val("ws"), let t = val("token"), !s.isEmpty, !w.isEmpty, !t.isEmpty {
            return LunaMulticaPairPayload(server: s, ws: w, name: val("name"), token: t, host: val("host"))
        }
        return nil
    }
}

// MARK: - Workspace Workbench Configurations
struct LunaWorkbenchData: Codable, Equatable {
    var generatedAt: String, sourceVault: String, syncCommand: String
    var projects: [LunaWBProject], phrases: [LunaWBPhrase], devices: [LunaWBDevice]
    var gotchas: [LunaWBGotcha], skills: [LunaWBSkill], agentRules: [LunaWBAgentRule]
    var modelPolicy: LunaWBModelPolicy?
    var modelRoutes: [LunaWBModelRoute], providerChannels: [LunaWBProviderChannel], mcpTools: [LunaWBMCPTool], brainNotes: [LunaWBBrainNote]
    var glossary: [LunaWBGlossaryTerm], safetyRules: [LunaWBSafetyRule], bots: [LunaWBBotRecord]
    var configFiles: [LunaWBConfigFile], automations: [LunaWBAutomation], vaultAliases: [LunaWBVaultAlias], customSections: [LunaWBCustomSection]

    enum CodingKeys: String, CodingKey {
        case generatedAt, sourceVault, syncCommand, projects, phrases, devices, gotchas, skills, agentRules
        case modelPolicy, modelRoutes, providerChannels, mcpTools, brainNotes, glossary, safetyRules, bots
        case configFiles, lifeosConfigs, configManifest, automations, automationFlows, routines, vaultAliases, vwAliases, vaultRefs, customSections
    }

    init(
        generatedAt: String, sourceVault: String, syncCommand: String = "",
        projects: [LunaWBProject], phrases: [LunaWBPhrase], devices: [LunaWBDevice],
        gotchas: [LunaWBGotcha], skills: [LunaWBSkill], agentRules: [LunaWBAgentRule],
        modelPolicy: LunaWBModelPolicy? = nil, modelRoutes: [LunaWBModelRoute] = [], providerChannels: [LunaWBProviderChannel] = [],
        mcpTools: [LunaWBMCPTool] = [], brainNotes: [LunaWBBrainNote] = [], glossary: [LunaWBGlossaryTerm] = [],
        safetyRules: [LunaWBSafetyRule] = [], bots: [LunaWBBotRecord] = [], configFiles: [LunaWBConfigFile] = [],
        automations: [LunaWBAutomation] = [], vaultAliases: [LunaWBVaultAlias] = [], customSections: [LunaWBCustomSection] = []
    ) {
        self.generatedAt = generatedAt; self.sourceVault = sourceVault; self.syncCommand = syncCommand
        self.projects = projects; self.phrases = phrases; self.devices = devices; self.gotchas = gotchas
        self.skills = skills; self.agentRules = agentRules; self.modelPolicy = modelPolicy; self.modelRoutes = modelRoutes
        self.providerChannels = providerChannels; self.mcpTools = mcpTools; self.brainNotes = brainNotes
        self.glossary = glossary; self.safetyRules = safetyRules; self.bots = bots; self.configFiles = configFiles
        self.automations = automations; self.vaultAliases = vaultAliases; self.customSections = customSections
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        generatedAt = try c.decodeIfPresent(String.self, forKey: .generatedAt) ?? ""
        sourceVault = try c.decodeIfPresent(String.self, forKey: .sourceVault) ?? "Workspace"
        syncCommand = try c.decodeIfPresent(String.self, forKey: .syncCommand) ?? ""
        projects = try c.decodeIfPresent([LunaWBProject].self, forKey: .projects) ?? []
        phrases = try c.decodeIfPresent([LunaWBPhrase].self, forKey: .phrases) ?? []
        devices = try c.decodeIfPresent([LunaWBDevice].self, forKey: .devices) ?? []
        gotchas = try c.decodeIfPresent([LunaWBGotcha].self, forKey: .gotchas) ?? []
        skills = try c.decodeIfPresent([LunaWBSkill].self, forKey: .skills) ?? []
        agentRules = try c.decodeIfPresent([LunaWBAgentRule].self, forKey: .agentRules) ?? []
        modelPolicy = try c.decodeIfPresent(LunaWBModelPolicy.self, forKey: .modelPolicy)
        modelRoutes = try c.decodeIfPresent([LunaWBModelRoute].self, forKey: .modelRoutes) ?? []
        providerChannels = try c.decodeIfPresent([LunaWBProviderChannel].self, forKey: .providerChannels) ?? []
        mcpTools = try c.decodeIfPresent([LunaWBMCPTool].self, forKey: .mcpTools) ?? []
        brainNotes = try c.decodeIfPresent([LunaWBBrainNote].self, forKey: .brainNotes) ?? []
        glossary = try c.decodeIfPresent([LunaWBGlossaryTerm].self, forKey: .glossary) ?? []
        safetyRules = try c.decodeIfPresent([LunaWBSafetyRule].self, forKey: .safetyRules) ?? []
        bots = try c.decodeIfPresent([LunaWBBotRecord].self, forKey: .bots) ?? []
        let cf1 = try c.decodeIfPresent([LunaWBConfigFile].self, forKey: .configFiles)
        let cf2 = try c.decodeIfPresent([LunaWBConfigFile].self, forKey: .lifeosConfigs)
        let cf3 = try c.decodeIfPresent([LunaWBConfigFile].self, forKey: .configManifest)
        configFiles = cf1 ?? cf2 ?? cf3 ?? []
        automations = (try? c.decodeIfPresent([LunaWBAutomation].self, forKey: .automations))
            ?? (try? c.decodeIfPresent([LunaWBAutomation].self, forKey: .automationFlows))
            ?? (try? c.decodeIfPresent([LunaWBAutomation].self, forKey: .routines)) ?? []
        vaultAliases = (try? c.decodeIfPresent([LunaWBVaultAlias].self, forKey: .vaultAliases))
            ?? (try? c.decodeIfPresent([LunaWBVaultAlias].self, forKey: .vwAliases))
            ?? (try? c.decodeIfPresent([LunaWBVaultAlias].self, forKey: .vaultRefs)) ?? []
        customSections = try c.decodeIfPresent([LunaWBCustomSection].self, forKey: .customSections) ?? []
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(generatedAt, forKey: .generatedAt); try c.encode(sourceVault, forKey: .sourceVault); try c.encode(syncCommand, forKey: .syncCommand)
        try c.encode(projects, forKey: .projects); try c.encode(phrases, forKey: .phrases); try c.encode(devices, forKey: .devices)
        try c.encode(gotchas, forKey: .gotchas); try c.encode(skills, forKey: .skills); try c.encode(agentRules, forKey: .agentRules)
        try c.encodeIfPresent(modelPolicy, forKey: .modelPolicy); try c.encode(modelRoutes, forKey: .modelRoutes)
        try c.encode(providerChannels, forKey: .providerChannels); try c.encode(mcpTools, forKey: .mcpTools)
        try c.encode(brainNotes, forKey: .brainNotes); try c.encode(glossary, forKey: .glossary)
        try c.encode(safetyRules, forKey: .safetyRules); try c.encode(bots, forKey: .bots)
        try c.encode(configFiles, forKey: .configFiles); try c.encode(automations, forKey: .automations)
        try c.encode(vaultAliases, forKey: .vaultAliases); try c.encode(customSections, forKey: .customSections)
    }

    static let empty = LunaWorkbenchData(generatedAt: "", sourceVault: "Workspace", syncCommand: "", projects: [], phrases: [], devices: [], gotchas: [], skills: [], agentRules: [])
}

struct LunaWBCustomSection: Identifiable, Codable, Equatable {
    var id: String, title: String, subtitle: String, icon: String, items: [LunaWBCustomEntry]
    init(id: String = "sec-\(UUID().uuidString.prefix(8))", title: String, subtitle: String = "", icon: String = "square.grid.2x2", items: [LunaWBCustomEntry] = []) {
        self.id = id; self.title = title; self.subtitle = subtitle; self.icon = icon; self.items = items
    }
}

struct LunaWBCustomEntry: Identifiable, Codable, Equatable {
    var id: String, title: String, content: String, tag: String, updatedAt: String
    init(id: String = "entry-\(UUID().uuidString.prefix(8))", title: String, content: String, tag: String = "", updatedAt: String = "") {
        self.id = id; self.title = title; self.content = content; self.tag = tag; self.updatedAt = updatedAt
    }
}

struct LunaWBModelRole: Identifiable, Codable, Equatable {
    var id: String { role }
    var role: String, label: String, ref: String, provider: String, model: String, providerTier: String
}
struct LunaWBModelProbe: Identifiable, Codable, Equatable { var id: String, name: String, baseUrl: String, reachable: Bool, note: String }
struct LunaWBModelAlert: Identifiable, Codable, Equatable { var id: String { code.isEmpty ? message : code }; var severity: String, code: String, message: String }

struct LunaWBModelPolicy: Codable, Equatable {
    var schemaVersion: Int, sourceOfTruth: String, canonicalYaml: String, updatedAt: String
    var defaultRef: String, defaultProvider: String, defaultModel: String, defaultThinking: String
    var roles: [LunaWBModelRole], localProbes: [LunaWBModelProbe], alerts: [LunaWBModelAlert]

    init(
        schemaVersion: Int = 2, sourceOfTruth: String = "piweb", canonicalYaml: String = "08-设备与服务/data/models-in-use.yaml",
        updatedAt: String = "", defaultRef: String = "", defaultProvider: String = "", defaultModel: String = "",
        defaultThinking: String = "medium", roles: [LunaWBModelRole] = [], localProbes: [LunaWBModelProbe] = [], alerts: [LunaWBModelAlert] = []
    ) {
        self.schemaVersion = schemaVersion; self.sourceOfTruth = sourceOfTruth; self.canonicalYaml = canonicalYaml; self.updatedAt = updatedAt
        self.defaultRef = defaultRef; self.defaultProvider = defaultProvider; self.defaultModel = defaultModel
        self.defaultThinking = defaultThinking; self.roles = roles; self.localProbes = localProbes; self.alerts = alerts
    }
}

struct LunaWBModelRoute: Identifiable, Codable, Equatable { var id: String, tier: String, target: String, channel: String, reason: String, calls7d: Int, health: String, sourcePath: String }

struct LunaWBProviderChannel: Identifiable, Codable, Equatable {
    var id: String, name: String, category: String, tier: String?, api: String?, endpoint: String, authRef: String, models: [String], status: String, probeNote: String?, purpose: String, sourcePath: String
    init(id: String, name: String, category: String, tier: String? = nil, api: String? = nil, endpoint: String, authRef: String, models: [String], status: String, probeNote: String? = nil, purpose: String, sourcePath: String) {
        self.id = id; self.name = name; self.category = category; self.tier = tier; self.api = api; self.endpoint = endpoint
        self.authRef = authRef; self.models = models; self.status = status; self.probeNote = probeNote; self.purpose = purpose; self.sourcePath = sourcePath
    }
}

struct LunaWBMCPTool: Identifiable, Codable, Equatable { var id: String, name: String, displayName: String, group: String, groupCode: String, transport: String, purpose: String, sourcePath: String }
struct LunaWBBrainNote: Identifiable, Codable, Equatable { var id: String, section: String, title: String, summary: String, content: String, updatedAt: String, sourcePath: String }
struct LunaWBGlossaryTerm: Identifiable, Codable, Equatable { var id: String, name: String, aliases: [String], means: String, goto: String, note: String, sourcePath: String }
struct LunaWBSafetyRule: Identifiable, Codable, Equatable { var id: String, category: String, title: String, badge: String, level: String, summary: String, details: String, sourcePath: String }
struct LunaWBBotRecord: Identifiable, Codable, Equatable { var id: String, name: String, aka: String, scope: String, typeLabel: String, status: String, role: String, reminderRule: String, host: String, sourcePath: String }
struct LunaWBProject: Identifiable, Codable, Equatable { var id: String, name: String, goal: String, repoPath: String, defaultAgent: String, status: String, notes: String }
struct LunaWBPhrase: Identifiable, Codable, Equatable { var id: String, trigger: String, instruction: String, category: String, defaultAgent: String, sourcePath: String }
struct LunaWBDevice: Identifiable, Codable, Equatable { var id: String, name: String, type: String, role: String, location: String, os: String, status: String, notes: String, sourcePath: String }
struct LunaWBGotcha: Identifiable, Codable, Equatable { var id: String, category: String, title: String, detail: String, sourcePath: String }
struct LunaWBAgentRule: Identifiable, Codable, Equatable { var id: String, title: String, summary: String, content: String, sourcePath: String, enabled: Bool }

struct LunaWBConfigFile: Identifiable, Codable, Equatable {
    var id: String, title: String, path: String, category: String, layer: String, summary: String, exists: Bool, updatedAt: String
    enum CodingKeys: String, CodingKey { case id, title, name, path, sourcePath, filePath, category, layer, summary, description, exists, updatedAt }

    init(id: String, title: String, path: String, category: String = "", layer: String = "", summary: String = "", exists: Bool = true, updatedAt: String = "") {
        self.id = id; self.title = title; self.path = path; self.category = category; self.layer = layer; self.summary = summary; self.exists = exists; self.updatedAt = updatedAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        path = c.firstNonEmptyString([.path, .sourcePath, .filePath]) ?? ""
        title = c.firstNonEmptyString([.title, .name]) ?? (path.isEmpty ? "配置文件" : (path as NSString).lastPathComponent)
        id = c.firstNonEmptyString([.id]) ?? (path.isEmpty ? title : path)
        category = (try? c.decodeIfPresent(String.self, forKey: .category)) ?? ""
        layer = (try? c.decodeIfPresent(String.self, forKey: .layer)) ?? ""
        summary = c.firstNonEmptyString([.summary, .description]) ?? ""
        exists = (try? c.decodeIfPresent(Bool.self, forKey: .exists)) ?? true
        updatedAt = (try? c.decodeIfPresent(String.self, forKey: .updatedAt)) ?? ""
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id); try c.encode(title, forKey: .title); try c.encode(path, forKey: .path); try c.encode(category, forKey: .category)
        try c.encode(layer, forKey: .layer); try c.encode(summary, forKey: .summary); try c.encode(exists, forKey: .exists); try c.encode(updatedAt, forKey: .updatedAt)
    }
}

struct LunaWBSkill: Identifiable, Codable, Equatable {
    var id: String, name: String, description: String, preview: String, sourcePath: String, enabled: Bool
    enum CodingKeys: String, CodingKey { case id, name, title, description, summary, preview, content, sourcePath, path, filePath, enabled }

    init(id: String, name: String, description: String, preview: String = "", sourcePath: String = "", enabled: Bool = true) {
        self.id = id; self.name = name; self.description = description; self.preview = preview; self.sourcePath = sourcePath; self.enabled = enabled
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = c.firstNonEmptyString([.name, .title]) ?? "未命名技能"
        sourcePath = c.firstNonEmptyString([.sourcePath, .path, .filePath]) ?? ""
        id = c.firstNonEmptyString([.id]) ?? (sourcePath.isEmpty ? name : sourcePath)
        description = c.firstNonEmptyString([.description, .summary]) ?? ""
        preview = c.firstNonEmptyString([.preview, .content]) ?? ""
        enabled = (try? c.decodeIfPresent(Bool.self, forKey: .enabled)) ?? true
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id); try c.encode(name, forKey: .name); try c.encode(description, forKey: .description)
        try c.encode(preview, forKey: .preview); try c.encode(sourcePath, forKey: .sourcePath); try c.encode(enabled, forKey: .enabled)
    }
}

struct LunaWBAutomation: Identifiable, Codable, Equatable {
    private static let stoppedTokens = ["停用", "停止", "暂停", "禁用", "关闭", "退休", "退役", "disabled", "stopped", "paused", "retired", "inactive", "off"]
    var id: String, name: String, schedule: String, status: String, enabled: Bool, summary: String, category: String, sourcePath: String, lastRunAt: String

    enum CodingKeys: String, CodingKey {
        case id, key, label, name, title, schedule, cron, frequency, cadence, trigger, interval
        case status, state, enabled, active, paused, summary, description, desc, purpose, note, notes, detail
        case category, kind, type, group, host, sourcePath, path, filePath, source, lastRunAt, lastRun, updatedAt
    }

    init(id: String, name: String, schedule: String = "", status: String = "运行中", enabled: Bool = true, summary: String = "", category: String = "", sourcePath: String = "", lastRunAt: String = "") {
        self.id = id; self.name = name; self.schedule = schedule; self.status = status; self.enabled = enabled
        self.summary = summary; self.category = category; self.sourcePath = sourcePath; self.lastRunAt = lastRunAt
    }

    var isRunning: Bool {
        guard enabled else { return false }
        let s = status.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return s.isEmpty || !Self.stoppedTokens.contains(where: s.contains)
    }
    var statusDisplayText: String { isRunning ? "运行中" : "已停用" }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = c.firstNonEmptyString([.name, .title, .label, .id]) ?? "未命名自动化"
        sourcePath = c.firstNonEmptyString([.sourcePath, .path, .filePath, .source]) ?? ""
        id = c.firstNonEmptyString([.id, .key, .label]) ?? (sourcePath.isEmpty ? name : "\(name)-\(sourcePath)")
        schedule = c.firstNonEmptyString([.schedule, .cron, .frequency, .cadence, .trigger, .interval]) ?? ""
        let rawStatus = c.firstNonEmptyString([.status, .state]) ?? ""
        if let e = try? c.decodeIfPresent(Bool.self, forKey: .enabled) { enabled = e }
        else if let a = try? c.decodeIfPresent(Bool.self, forKey: .active) { enabled = a }
        else if let p = try? c.decodeIfPresent(Bool.self, forKey: .paused) { enabled = !p }
        else { enabled = !Self.stoppedTokens.contains(where: rawStatus.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().contains) }
        status = rawStatus.isEmpty ? (enabled ? "运行中" : "已停用") : rawStatus
        summary = c.firstNonEmptyString([.summary, .description, .desc, .purpose, .note, .notes, .detail]) ?? ""
        category = c.firstNonEmptyString([.category, .kind, .type, .group, .host]) ?? ""
        lastRunAt = c.firstNonEmptyString([.lastRunAt, .lastRun, .updatedAt]) ?? ""
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id); try c.encode(name, forKey: .name); try c.encode(schedule, forKey: .schedule); try c.encode(status, forKey: .status)
        try c.encode(enabled, forKey: .enabled); try c.encode(summary, forKey: .summary); try c.encode(category, forKey: .category)
        try c.encode(sourcePath, forKey: .sourcePath); try c.encode(lastRunAt, forKey: .lastRunAt)
    }
}

struct LunaWBVaultAlias: Identifiable, Codable, Equatable {
    var id: String, alias: String, category: String, summary: String, scope: String, sourcePath: String
    enum CodingKeys: String, CodingKey { case id, alias, name, title, key, vaultRef, vault_ref, category, group, kind, type, summary, description, purpose, note, scope, env, sourcePath, path }

    init(id: String, alias: String, category: String = "", summary: String = "", scope: String = "", sourcePath: String = "") {
        self.id = id; self.alias = alias; self.category = category; self.summary = summary; self.scope = scope; self.sourcePath = sourcePath
    }

    init(from decoder: Decoder) throws {
        if let single = try? decoder.singleValueContainer(), let raw = try? single.decode(String.self) {
            let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            id = t; alias = t; category = ""; summary = ""; scope = ""; sourcePath = ""
            return
        }
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let resolvedAlias = c.firstNonEmptyString([.alias, .vaultRef, .vault_ref, .name, .title, .key]) ?? ""
        id = c.firstNonEmptyString([.id]) ?? (resolvedAlias.isEmpty ? UUID().uuidString : resolvedAlias)
        alias = resolvedAlias.isEmpty ? id : resolvedAlias
        category = c.firstNonEmptyString([.category, .group, .kind, .type]) ?? ""
        summary = c.firstNonEmptyString([.summary, .description, .purpose, .note]) ?? ""
        scope = c.firstNonEmptyString([.scope, .env]) ?? ""
        sourcePath = c.firstNonEmptyString([.sourcePath, .path]) ?? ""
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id); try c.encode(alias, forKey: .alias); try c.encode(category, forKey: .category)
        try c.encode(summary, forKey: .summary); try c.encode(scope, forKey: .scope); try c.encode(sourcePath, forKey: .sourcePath)
    }
}

// MARK: - 工作台测试记录 & AI 建议人工确认模型
enum LunaWBTestOutcome: String, Codable, Equatable { case idle, testing, ok, localOnly, failed, remoteDispatched }
struct LunaWBTestRecord: Identifiable, Codable, Equatable {
    var id: String, targetKey: String, targetLabel: String, endpoint: String, outcome: LunaWBTestOutcome
    var latencyMs: Int?, statusCode: Int?, summary: String, testedAt: String, issueId: String?, issueIdentifier: String?
}
enum LunaWBAdviceStatus: String, Codable, Equatable { case analyzing = "分析中", pendingConfirm = "待你确认", approved = "已确认执行", dismissed = "已暂不采纳" }
struct LunaWBAdviceRecord: Identifiable, Codable, Equatable {
    var id: String, moduleKey: String, moduleTitle: String, itemKey: String, itemTitle: String, sourcePath: String, focusNote: String, issueId: String
    var issueIdentifier: String?, status: LunaWBAdviceStatus, latestAdviceText: String, createdAt: String, updatedAt: String, userDecisionNote: String?
}

// MARK: - 日期格式化辅助（复用 LunaFormatters）
enum LunaTokenFormatter {
    private static let fullLocalFormatter: DateFormatter = {
        let f = DateFormatter(); f.locale = Locale(identifier: "zh_CN"); f.timeZone = .current; f.dateFormat = "MM月dd日 HH:mm"; return f
    }()
    static func parseISO(_ raw: String) -> Date? { LunaFormatters.parseISO(raw) }
    static func localDateTimeDisplay(from raw: String) -> String {
        guard let d = parseISO(raw) else { return raw.trimmingCharacters(in: .whitespacesAndNewlines) }
        return fullLocalFormatter.string(from: d)
    }
}
