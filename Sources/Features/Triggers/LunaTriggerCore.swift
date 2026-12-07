import Foundation
import Observation
import SwiftUI

// MARK: - 自动规则模型、大白话错误翻译与状态管理（零后台轮询：磁盘缓存秒开 + 按需/操作后单次刷新）

public enum LunaTriggerFilter: String, CaseIterable, Identifiable, Codable, Sendable {
    case all = "all", attention = "attention", active = "active", paused = "paused"
    public var id: String { rawValue }
    public var title: String {
        switch self { case .all: return "全部"; case .attention: return "需处理"; case .active: return "运行中"; case .paused: return "已暂停" }
    }
}

public enum LunaTriggerTemplateType: String, CaseIterable, Identifiable, Codable, Sendable {
    case schedule = "schedule", fileReady = "file_ready", botEvent = "bot_event", webhook = "webhook"
    public var id: String { rawValue }
    public var title: String {
        switch self { case .schedule: return "定时办件事"; case .fileReady: return "文件出片自动接力"; case .botEvent: return "同事干完自动下一步"; case .webhook: return "外部回调" }
    }
    public var subtitle: String {
        switch self {
        case .schedule: return "每天或指定时间自动执行，不用人工盯着"
        case .fileReady: return "等文件彻底写完再触发，绝不误触发半截文件"
        case .botEvent: return "某位助手干完活后，立刻提醒你或交接下一位"
        case .webhook: return "外部平台或云端任务完成后发来通知，自动衔接下一步"
        }
    }
    public var icon: String {
        switch self { case .schedule: return "alarm.fill"; case .fileReady: return "doc.badge.gearshape.fill"; case .botEvent: return "person.2.wave.2.fill"; case .webhook: return "bolt.horizontal.circle.fill" }
    }
    public var tint: Color {
        switch self { case .schedule: return LunaColors.accent; case .fileReady: return LunaColors.success; case .botEvent: return LunaColors.warning; case .webhook: return .indigo }
    }
    public static func parse(_ raw: String?) -> LunaTriggerTemplateType {
        switch (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "file_ready": return .fileReady; case "bot_event": return .botEvent; case "webhook": return .webhook; default: return .schedule
        }
    }
}

public struct LunaTriggerTemplateField: Identifiable, Codable, Hashable, Sendable {
    public let name, label: String; public let required: Bool; public let defaultValue, placeholder: String?
    public var id: String { name }
    public init(name: String, label: String, required: Bool, defaultValue: String? = nil, placeholder: String? = nil) {
        self.name = name; self.label = label; self.required = required; self.defaultValue = defaultValue; self.placeholder = placeholder
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        label = try c.decodeIfPresent(String.self, forKey: .label) ?? name
        required = try c.decodeIfPresent(Bool.self, forKey: .required) ?? false
        defaultValue = try c.decodeIfPresent(String.self, forKey: .defaultValue)
        placeholder = try c.decodeIfPresent(String.self, forKey: .placeholder)
    }
}

public struct LunaTriggerTemplate: Identifiable, Codable, Hashable, Sendable {
    public let type, title, subtitle: String; public let fields: [LunaTriggerTemplateField]
    public var id: String { type }; public var kind: LunaTriggerTemplateType { .parse(type) }
    public init(type: String, title: String, subtitle: String, fields: [LunaTriggerTemplateField]) {
        self.type = type; self.title = title; self.subtitle = subtitle; self.fields = fields
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        type = try c.decodeIfPresent(String.self, forKey: .type) ?? "schedule"
        let p = LunaTriggerTemplateType.parse(type)
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? p.title
        subtitle = try c.decodeIfPresent(String.self, forKey: .subtitle) ?? p.subtitle
        fields = try c.decodeIfPresent([LunaTriggerTemplateField].self, forKey: .fields) ?? []
    }
    public static let fallbackTemplates = LunaTriggerTemplateType.allCases.map { LunaTriggerTemplate(type: $0.rawValue, title: $0.title, subtitle: $0.subtitle, fields: []) }
}

public struct LunaTriggerCounts: Codable, Hashable, Sendable {
    public let all, attention, active, paused: Int
    public static let zero = LunaTriggerCounts(all: 0, attention: 0, active: 0, paused: 0)
    public init(all: Int, attention: Int, active: Int, paused: Int) { self.all = all; self.attention = attention; self.active = active; self.paused = paused }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        all = try c.decodeIfPresent(Int.self, forKey: .all) ?? 0; attention = try c.decodeIfPresent(Int.self, forKey: .attention) ?? 0
        active = try c.decodeIfPresent(Int.self, forKey: .active) ?? 0; paused = try c.decodeIfPresent(Int.self, forKey: .paused) ?? 0
    }
    public func count(for filter: LunaTriggerFilter) -> Int {
        switch filter { case .all: return all; case .attention: return attention; case .active: return active; case .paused: return paused }
    }
}

public struct LunaTriggerRunStep: Identifiable, Codable, Hashable, Sendable {
    public let id: String; public let index: Int; public let name, type, status, plainError: String; public let startedAt, finishedAt: Int64?
    public init(id: String, index: Int, name: String, type: String, status: String, plainError: String, startedAt: Int64?, finishedAt: Int64?) {
        self.id = id; self.index = index; self.name = name; self.type = type; self.status = status; self.plainError = plainError; self.startedAt = startedAt; self.finishedAt = finishedAt
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString; index = try c.decodeIfPresent(Int.self, forKey: .index) ?? 0
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? "执行步骤"; type = try c.decodeIfPresent(String.self, forKey: .type) ?? ""
        status = try c.decodeIfPresent(String.self, forKey: .status) ?? "pending"; plainError = try c.decodeIfPresent(String.self, forKey: .plainError) ?? ""
        startedAt = try c.decodeIfPresent(Int64.self, forKey: .startedAt); finishedAt = try c.decodeIfPresent(Int64.self, forKey: .finishedAt)
    }
    public var statusLabel: String {
        switch status.lowercased() {
        case "succeeded", "done", "ok": return "已完成"; case "running": return "进行中"; case "waiting_bot": return "等待助手空闲"
        case "failed", "error": return "没跑通"; case "skipped": return "已跳过"; default: return "排队中"
        }
    }
    public var statusColor: Color {
        switch status.lowercased() {
        case "succeeded", "done", "ok": return LunaColors.success; case "running": return LunaColors.accent
        case "waiting_bot": return LunaColors.warning; case "failed", "error": return LunaColors.danger; default: return LunaColors.secondaryText
        }
    }
    public var durationText: String? {
        guard let s = startedAt, let f = finishedAt, f >= s else { return nil }
        let ms = f - s
        if ms < 1000 { return "不到 1 秒" }
        let sec = Double(ms) / 1000.0
        return sec < 60 ? String(format: "%.1f 秒", sec) : "\(Int(sec / 60)) 分 \(Int(sec) % 60) 秒"
    }
}

public struct LunaTriggerRun: Identifiable, Codable, Hashable, Sendable {
    public let id, ruleId, status, statusLabel, plainSummary, plainError: String
    public let attempt, maxRetries: Int; public let canRetry: Bool; public let createdAt, startedAt, finishedAt: Int64?; public let steps: [LunaTriggerRunStep]
    private static var shortDateFormatter: DateFormatter { LunaFormatters.mmddHm }

    public init(id: String, ruleId: String, status: String, statusLabel: String, attempt: Int, maxRetries: Int, plainSummary: String, plainError: String, canRetry: Bool, createdAt: Int64?, startedAt: Int64?, finishedAt: Int64?, steps: [LunaTriggerRunStep]) {
        self.id = id; self.ruleId = ruleId; self.status = status; self.statusLabel = statusLabel; self.attempt = attempt; self.maxRetries = maxRetries
        self.plainSummary = plainSummary; self.plainError = plainError; self.canRetry = canRetry; self.createdAt = createdAt; self.startedAt = startedAt; self.finishedAt = finishedAt; self.steps = steps
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString; ruleId = try c.decodeIfPresent(String.self, forKey: .ruleId) ?? ""
        status = try c.decodeIfPresent(String.self, forKey: .status) ?? "queued"
        statusLabel = try c.decodeIfPresent(String.self, forKey: .statusLabel) ?? Self.defaultStatusLabel(for: status)
        attempt = try c.decodeIfPresent(Int.self, forKey: .attempt) ?? 0; maxRetries = try c.decodeIfPresent(Int.self, forKey: .maxRetries) ?? 0
        plainSummary = try c.decodeIfPresent(String.self, forKey: .plainSummary) ?? ""; plainError = try c.decodeIfPresent(String.self, forKey: .plainError) ?? ""
        canRetry = try c.decodeIfPresent(Bool.self, forKey: .canRetry) ?? ["dead_letter", "needs_attention", "retrying"].contains(status)
        createdAt = try c.decodeIfPresent(Int64.self, forKey: .createdAt); startedAt = try c.decodeIfPresent(Int64.self, forKey: .startedAt); finishedAt = try c.decodeIfPresent(Int64.self, forKey: .finishedAt)
        steps = try c.decodeIfPresent([LunaTriggerRunStep].self, forKey: .steps) ?? []
    }
    private static func defaultStatusLabel(for raw: String) -> String {
        switch raw.lowercased() {
        case "queued": return "排队中"; case "running": return "正在运行"; case "retrying": return "稍后自动重试"; case "waiting_bot": return "等待助手空闲"
        case "succeeded": return "已完成"; case "dead_letter": return "没跑通"; case "needs_attention": return "需确认"; case "skipped_disabled": return "已暂停跳过"; default: return "处理中"
        }
    }
    public var isFailed: Bool { ["dead_letter", "needs_attention"].contains(status.lowercased()) || !plainError.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    public var isInProgress: Bool { ["queued", "running", "retrying", "waiting_bot"].contains(status.lowercased()) }
    public var badgeColor: Color {
        switch status.lowercased() {
        case "succeeded": return LunaColors.success; case "running", "queued": return LunaColors.accent
        case "waiting_bot", "retrying": return LunaColors.warning; case "dead_letter", "needs_attention": return LunaColors.danger; default: return LunaColors.secondaryText
        }
    }
    public var timeDisplayText: String {
        guard let ms = startedAt ?? createdAt else { return "刚刚" }
        return Self.shortDateFormatter.string(from: Date(timeIntervalSince1970: TimeInterval(ms) / 1000.0))
    }
}

public struct LunaTriggerRuleCard: Identifiable, Codable, Hashable, Sendable {
    public let id, name, summary, triggerPlain, templateType, intent, ownerPauseDate, statusDot, statusText: String
    public let active, once, needsAttention: Bool; public let nextRunAt: Int64?; public let lastRun: LunaTriggerRun?; public let stepsCount: Int

    public init(id: String, name: String, summary: String, triggerPlain: String, templateType: String, intent: String, active: Bool, once: Bool, ownerPauseDate: String, statusDot: String, statusText: String, needsAttention: Bool, nextRunAt: Int64?, lastRun: LunaTriggerRun?, stepsCount: Int) {
        self.id = id; self.name = name; self.summary = summary; self.triggerPlain = triggerPlain; self.templateType = templateType; self.intent = intent
        self.active = active; self.once = once; self.ownerPauseDate = ownerPauseDate; self.statusDot = statusDot; self.statusText = statusText
        self.needsAttention = needsAttention; self.nextRunAt = nextRunAt; self.lastRun = lastRun; self.stepsCount = stepsCount
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? "未命名规则"
        triggerPlain = try c.decodeIfPresent(String.self, forKey: .triggerPlain) ?? "满足条件后自动执行"
        summary = try c.decodeIfPresent(String.self, forKey: .summary) ?? triggerPlain
        templateType = try c.decodeIfPresent(String.self, forKey: .templateType) ?? "schedule"
        intent = try c.decodeIfPresent(String.self, forKey: .intent) ?? "paused"
        active = try c.decodeIfPresent(Bool.self, forKey: .active) ?? (intent == "active")
        once = try c.decodeIfPresent(Bool.self, forKey: .once) ?? false
        ownerPauseDate = try c.decodeIfPresent(String.self, forKey: .ownerPauseDate) ?? ""
        statusDot = try c.decodeIfPresent(String.self, forKey: .statusDot) ?? (active ? "green" : "gray")
        statusText = try c.decodeIfPresent(String.self, forKey: .statusText) ?? (active ? "正常运行中" : "已暂停")
        needsAttention = try c.decodeIfPresent(Bool.self, forKey: .needsAttention) ?? (statusDot == "red")
        nextRunAt = try c.decodeIfPresent(Int64.self, forKey: .nextRunAt)
        lastRun = try c.decodeIfPresent(LunaTriggerRun.self, forKey: .lastRun)
        stepsCount = try c.decodeIfPresent(Int.self, forKey: .stepsCount) ?? 1
    }
    public var isRetired: Bool { intent.lowercased() == "retired" }
    public var templateKind: LunaTriggerTemplateType { .parse(templateType) }
    public var dotColor: Color {
        switch statusDot.lowercased() {
        case "red": return LunaColors.danger; case "yellow": return LunaColors.warning; case "blue": return LunaColors.accent
        case "green": return LunaColors.success; default: return LunaColors.secondaryText.opacity(0.6)
        }
    }
    public func toggledOptimistically(toActive nextActive: Bool) -> LunaTriggerRuleCard {
        LunaTriggerRuleCard(id: id, name: name, summary: summary, triggerPlain: triggerPlain, templateType: templateType, intent: nextActive ? "active" : "paused", active: nextActive, once: once, ownerPauseDate: ownerPauseDate, statusDot: nextActive ? (needsAttention ? "red" : "green") : "gray", statusText: nextActive ? "正常运行中" : "已暂停 · 不会自动运行", needsAttention: needsAttention, nextRunAt: nextActive ? nextRunAt : nil, lastRun: lastRun, stepsCount: stepsCount)
    }
}

public struct LunaTriggerUndoBanner: Equatable, Sendable {
    public let id = UUID(); public let commitHash, message: String; public let durationSeconds: Int
    public init(commitHash: String, message: String, durationSeconds: Int = 8) {
        self.commitHash = commitHash; self.message = message; self.durationSeconds = max(3, durationSeconds)
    }
}

private struct LunaTriggerListResponseDTO: Decodable, Sendable { let ok: Bool?; let etag, error: String?; let counts: LunaTriggerCounts?; let rules: [LunaTriggerRuleCard]?; let templates: [LunaTriggerTemplate]? }
private struct LunaTriggerTemplatesResponseDTO: Decodable, Sendable { let ok: Bool?; let templates: [LunaTriggerTemplate]?; let error: String? }
private struct LunaTriggerDetailResponseDTO: Decodable, Sendable { let ok: Bool?; let etag, error: String?; let rule: LunaTriggerRuleCard?; let runs: [LunaTriggerRun]? }
private struct LunaTriggerMutationResponseDTO: Decodable, Sendable { let ok: Bool?; let id, commitHash, newSha256, error, code: String?; let undoWindowSeconds: Int?; let rule: LunaTriggerRuleCard? }
private struct LunaTriggerActionResponseDTO: Decodable, Sendable { let ok: Bool?; let runId, message, error, code: String? }

private struct LunaTriggerCachePayload: Codable, Sendable {
    let rules: [LunaTriggerRuleCard]; let counts: LunaTriggerCounts; let templates: [LunaTriggerTemplate]; let etag: String; let updatedAt: Date
    init(rules: [LunaTriggerRuleCard], counts: LunaTriggerCounts, templates: [LunaTriggerTemplate], etag: String, updatedAt: Date) {
        self.rules = rules; self.counts = counts; self.templates = templates; self.etag = etag; self.updatedAt = updatedAt
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        rules = try c.decodeIfPresent([LunaTriggerRuleCard].self, forKey: .rules) ?? []
        counts = try c.decodeIfPresent(LunaTriggerCounts.self, forKey: .counts) ?? .zero
        templates = try c.decodeIfPresent([LunaTriggerTemplate].self, forKey: .templates) ?? LunaTriggerTemplate.fallbackTemplates
        etag = try c.decodeIfPresent(String.self, forKey: .etag) ?? ""
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date()
    }
}

enum LunaTriggerPlainError {
    private static let techRegex = try? NSRegularExpression(
        pattern: #"HTTP\s*\d{3}|\b(?:ETag|If-Match|SQLite|Cron|Webhook|JSON|NSError|URLError|400|401|403|404|409|412|422|500|502|503|504)\b"#,
        options: [.caseInsensitive]
    )

    static func fromServerBody(_ data: Data, statusCode: Int, fallback: String) -> String {
        if let raw = (try? LunaJSON.decoder.decode(LunaTriggerActionResponseDTO.self, from: data))?.error?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
            return sanitize(raw, fallback: fallback)
        }
        switch statusCode {
        case 401, 403: return "连接凭证已过期，请到设置里重新配对连接。"
        case 404: return "这条自动规则已经不在列表中，下拉刷新即可同步最新状态。"
        case 409, 412: return "刚才规则在别处被改过，已为你刷新，请再试一次。"
        case 502, 503, 504: return "自动规则服务正在启动或暂不可达，等几秒再试。"
        default: return fallback
        }
    }

    static func fromError(_ error: Error, fallback: String = "暂时没连上电脑端服务，请检查网络后点重试。") -> String {
        if case let APIClient.ClientError.httpStatus(code, detail) = error {
            return fromServerBody(detail.data(using: .utf8) ?? Data(), statusCode: code, fallback: fallback)
        }
        return sanitize(APIClient.friendlyErrorMessage(error, fallback: fallback), fallback: fallback)
    }

    static func sanitize(_ raw: String, fallback: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return fallback }
        if let rx = techRegex {
            text = rx.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "")
        }
        text = text.replacingOccurrences(of: "  ", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? fallback : text
    }
}

// MARK: - 自动规则 Store

@MainActor
@Observable
final class LunaTriggerStore {
    static let shared = LunaTriggerStore()
    private static let cacheFile = "LunaTriggersCache.json"

    private(set) var rules: [LunaTriggerRuleCard] = []
    private(set) var counts: LunaTriggerCounts = .zero
    private(set) var templates: [LunaTriggerTemplate] = LunaTriggerTemplate.fallbackTemplates
    private(set) var currentEtag = ""
    private(set) var isLoading = false
    private(set) var isSaving = false
    private(set) var lastUpdatedAt: Date? = nil
    private(set) var lastError: String? = nil
    private(set) var undoBanner: LunaTriggerUndoBanner? = nil
    private(set) var isUndoing = false
    private(set) var runsByRuleId: [String: [LunaTriggerRun]] = [:]
    private(set) var detailLoadingRuleId: String? = nil
    private(set) var detailErrorByRuleId: [String: String] = [:]
    private(set) var actionNotice: String? = nil

    @ObservationIgnored private var undoDismissTask: Task<Void, Never>? = nil
    private var busyRuleIds: Set<String> = []
    private var busyRunIds: Set<String> = []

    private init() { Task { [weak self] in await self?.loadCacheAsync() } }

    var resolvedBaseURL: String {
        [LunaMausBotStore.shared.baseURL, AppConfigStore.shared.mausBotURL, AppConfigStore.shared.announcementURL].map(APIClient.trimBaseURL).first { !$0.isEmpty } ?? ""
    }
    var resolvedToken: String {
        [LunaMausBotStore.shared.resolvedToken, LunaKeychain.loadRemoteConfigToken() ?? "", AppConfigStore.shared.config.api.remoteConfigToken]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.first { !$0.isEmpty } ?? ""
    }
    var isConfigured: Bool { !resolvedBaseURL.isEmpty }
    var attentionCount: Int { max(counts.attention, rules.filter(\.needsAttention).count) }
    var waitingCount: Int { rules.filter { $0.statusDot.lowercased() == "yellow" }.count }
    func isRuleBusy(_ ruleId: String) -> Bool { busyRuleIds.contains(ruleId) }
    func isRunBusy(_ runId: String) -> Bool { busyRunIds.contains(runId) }

    func filteredRules(for filter: LunaTriggerFilter) -> [LunaTriggerRuleCard] {
        let sorted = rules.sorted {
            if $0.needsAttention != $1.needsAttention { return $0.needsAttention }
            if $0.active != $1.active { return $0.active }
            return $0.name.localizedCompare($1.name) == .orderedAscending
        }
        switch filter {
        case .all: return sorted; case .attention: return sorted.filter(\.needsAttention)
        case .active: return sorted.filter(\.active); case .paused: return sorted.filter { !$0.active }
        }
    }

    func refreshIfNeeded(force: Bool = false) async {
        guard isConfigured else { return }
        if !force, let last = lastUpdatedAt, Date().timeIntervalSince(last) < 25, !rules.isEmpty { return }
        await refresh(filter: .all, silent: !rules.isEmpty)
    }

    func refresh(filter: LunaTriggerFilter = .all, silent: Bool = false) async {
        guard isConfigured else { lastError = "还没连上电脑端服务，请先到设置里扫码连接。"; return }
        if isLoading && silent { return }
        isLoading = true; if !silent { lastError = nil }; defer { isLoading = false }
        do {
            let res = try await APIClient.shared.getDataWithCache(baseURL: resolvedBaseURL, token: resolvedToken, path: "/api/triggers?filter=\(filter.rawValue)", timeout: 15, coalesce: true, useETagCache: false)
            let dto = try LunaJSON.decoder.decode(LunaTriggerListResponseDTO.self, from: res.data)
            if dto.ok == false { lastError = LunaTriggerPlainError.sanitize(dto.error ?? "", fallback: "暂时没能拿到自动规则列表，点重试再试一次。"); return }
            if let list = dto.rules {
                if filter == .all { rules = list } else {
                    var map = Dictionary(rules.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
                    for item in list { map[item.id] = item }
                    rules = Array(map.values)
                }
            }
            if let c = dto.counts { counts = c }
            if let t = dto.templates, !t.isEmpty { templates = t }
            if let e = dto.etag, !e.isEmpty { currentEtag = e }
            lastUpdatedAt = Date(); lastError = nil; persistCache()
            LunaNotificationCenterStore.shared.scheduleRebuildFromLiveStores()
        } catch {
            if !OfficesCacheIO.isCancellation(error) { lastError = LunaTriggerPlainError.fromError(error) }
        }
    }

    func fetchTemplatesIfNeeded() async {
        guard isConfigured else { return }
        if let data = try? await APIClient.shared.getData(baseURL: resolvedBaseURL, token: resolvedToken, path: "/api/triggers/templates", timeout: 12, coalesce: true),
           let list = (try? LunaJSON.decoder.decode(LunaTriggerTemplatesResponseDTO.self, from: data))?.templates, !list.isEmpty {
            templates = list; persistCache()
        }
    }

    func toggleRule(_ rule: LunaTriggerRuleCard, toActive nextActive: Bool) async {
        guard isConfigured else { lastError = "还没连上电脑端服务，请先到设置里连接。"; return }
        guard !rule.isRetired else { lastError = "这条规则已永久停用，不能再次开启。"; return }
        guard !busyRuleIds.contains(rule.id) else { return }
        busyRuleIds.insert(rule.id); defer { busyRuleIds.remove(rule.id) }
        let prevRules = rules, prevCounts = counts
        applyRuleLocally(rule.toggledOptimistically(toActive: nextActive)); lastError = nil
        do {
            let (data, http) = try await sendWithEtagRetry(path: "/api/triggers/\(encodeID(rule.id))", method: "PATCH", body: ["intent": nextActive ? "active" : "paused"])
            guard (200...299).contains(http.statusCode) else {
                rules = prevRules; counts = prevCounts
                lastError = LunaTriggerPlainError.fromServerBody(data, statusCode: http.statusCode, fallback: "开关切换没成功，已恢复原状态，请稍后再试。")
                return
            }
            let dto = try? LunaJSON.decoder.decode(LunaTriggerMutationResponseDTO.self, from: data)
            if let nextSha = dto?.newSha256, !nextSha.isEmpty { currentEtag = nextSha }
            if let updated = dto?.rule { applyRuleLocally(updated) }
            recomputeCountsAndPersist()
            LunaNotificationCenterStore.shared.scheduleRebuildFromLiveStores()
            if let hash = dto?.commitHash, !hash.isEmpty { showUndoBanner(commitHash: hash, message: "\(nextActive ? "已开启" : "已暂停")「\(rule.name)」", seconds: dto?.undoWindowSeconds ?? 8) }
        } catch {
            rules = prevRules; counts = prevCounts; lastError = LunaTriggerPlainError.fromError(error, fallback: "没连上电脑端，开关已恢复原状态。")
        }
    }

    func createRule(payload: [String: Any]) async -> (ok: Bool, errorMessage: String?) {
        guard isConfigured else { return (false, "还没连上电脑端服务，请先到设置里扫码连接。") }
        isSaving = true; defer { isSaving = false }
        do {
            let (data, http) = try await sendWithEtagRetry(path: "/api/triggers", method: "POST", body: payload)
            guard (200...299).contains(http.statusCode) else {
                return (false, LunaTriggerPlainError.fromServerBody(data, statusCode: http.statusCode, fallback: "创建规则没成功，请检查填写内容后再试。"))
            }
            let dto = try? LunaJSON.decoder.decode(LunaTriggerMutationResponseDTO.self, from: data)
            if let nextSha = dto?.newSha256, !nextSha.isEmpty { currentEtag = nextSha }
            if let created = dto?.rule { applyRuleLocally(created); recomputeCountsAndPersist() } else { await refresh(filter: .all, silent: true) }
            if let hash = dto?.commitHash, !hash.isEmpty {
                showUndoBanner(commitHash: hash, message: "已创建「\(dto?.rule?.name ?? (payload["name"] as? String) ?? "新规则")」", seconds: dto?.undoWindowSeconds ?? 8)
            }
            return (true, nil)
        } catch { return (false, LunaTriggerPlainError.fromError(error, fallback: "创建规则时没连上电脑端，请点重试。")) }
    }

    func deleteRule(_ rule: LunaTriggerRuleCard, hardDelete: Bool = true) async -> Bool {
        guard isConfigured else { lastError = "还没连上电脑端服务，暂时无法删除。"; return false }
        guard !busyRuleIds.contains(rule.id) else { return false }
        busyRuleIds.insert(rule.id); defer { busyRuleIds.remove(rule.id) }
        let path = "/api/triggers/\(encodeID(rule.id))" + (hardDelete ? "?hard=1" : "")
        do {
            let (data, http) = try await sendWithEtagRetry(path: path, method: "DELETE", body: ["hardDelete": hardDelete])
            guard (200...299).contains(http.statusCode) else {
                lastError = LunaTriggerPlainError.fromServerBody(data, statusCode: http.statusCode, fallback: "删除规则没成功，请稍后再试。"); return false
            }
            let dto = try? LunaJSON.decoder.decode(LunaTriggerMutationResponseDTO.self, from: data)
            if let nextSha = dto?.newSha256, !nextSha.isEmpty { currentEtag = nextSha }
            rules.removeAll { $0.id == rule.id }; runsByRuleId.removeValue(forKey: rule.id); recomputeCountsAndPersist()
            if let hash = dto?.commitHash, !hash.isEmpty { showUndoBanner(commitHash: hash, message: "已删除「\(rule.name)」", seconds: dto?.undoWindowSeconds ?? 8) }
            return true
        } catch { lastError = LunaTriggerPlainError.fromError(error, fallback: "删除规则时没连上电脑端，请重试。"); return false }
    }

    func undoLastChange() async {
        guard let banner = undoBanner, !isUndoing, isConfigured else { return }
        isUndoing = true; undoDismissTask?.cancel(); defer { isUndoing = false }
        do {
            let (data, http) = try await APIClient.shared.send(baseURL: resolvedBaseURL, token: resolvedToken, path: "/api/triggers/undo", method: "POST", jsonBody: ["commitHash": banner.commitHash], timeout: 18)
            guard (200...299).contains(http.statusCode) else {
                lastError = LunaTriggerPlainError.fromServerBody(data, statusCode: http.statusCode, fallback: "撤销没成功，请刷新查看当前状态。"); return
            }
            undoBanner = nil; await refresh(filter: .all, silent: true); showBriefActionNotice("已撤销刚才的改动")
        } catch { lastError = LunaTriggerPlainError.fromError(error, fallback: "撤销时没连上电脑端，请稍后刷新确认。") }
    }

    func dismissUndoBanner() { undoDismissTask?.cancel(); undoBanner = nil }

    func fetchDetail(ruleId: String, limit: Int = 10) async {
        guard isConfigured else { detailErrorByRuleId[ruleId] = "还没连上电脑端服务，请先到设置里连接。"; return }
        detailLoadingRuleId = ruleId; detailErrorByRuleId.removeValue(forKey: ruleId)
        defer { if detailLoadingRuleId == ruleId { detailLoadingRuleId = nil } }
        do {
            let res = try await APIClient.shared.getDataWithCache(baseURL: resolvedBaseURL, token: resolvedToken, path: "/api/triggers/\(encodeID(ruleId))?limit=\(max(1, min(30, limit)))", timeout: 15, coalesce: false, useETagCache: false)
            let dto = try LunaJSON.decoder.decode(LunaTriggerDetailResponseDTO.self, from: res.data)
            if dto.ok == false { detailErrorByRuleId[ruleId] = LunaTriggerPlainError.sanitize(dto.error ?? "", fallback: "没能拿到这条规则的执行记录，点重试再拉一次。"); return }
            if let etag = dto.etag, !etag.isEmpty { currentEtag = etag }
            if let updated = dto.rule { applyRuleLocally(updated); recomputeCountsAndPersist() }
            runsByRuleId[ruleId] = dto.runs ?? []
        } catch { if !OfficesCacheIO.isCancellation(error) { detailErrorByRuleId[ruleId] = LunaTriggerPlainError.fromError(error) } }
    }

    func testRun(ruleId: String) async -> (ok: Bool, message: String) {
        guard isConfigured else { return (false, "还没连上电脑端服务，无法发起试跑。") }
        guard !busyRuleIds.contains(ruleId) else { return (false, "正在处理中，请稍候。") }
        busyRuleIds.insert(ruleId); defer { busyRuleIds.remove(ruleId) }
        return await postTriggerAction(path: "/api/triggers/\(encodeID(ruleId))/test", ruleId: ruleId, defaultSuccess: "已开始试跑，正在更新步骤进度。", failFallback: "试跑没有发出去，请稍后再试。")
    }

    func retryRun(runId: String, ruleId: String) async -> (ok: Bool, message: String) {
        guard isConfigured else { return (false, "还没连上电脑端服务，暂时无法重试。") }
        guard !busyRunIds.contains(runId) else { return (false, "已经在重试中了，请稍候。") }
        busyRunIds.insert(runId); defer { busyRunIds.remove(runId) }
        return await postTriggerAction(path: "/api/triggers/runs/\(encodeID(runId))/retry", ruleId: ruleId, defaultSuccess: "已重新开始，将从刚才失败的步骤继续。", failFallback: "重试没有发出去，请稍后再试。")
    }

    private func postTriggerAction(path: String, ruleId: String, defaultSuccess: String, failFallback: String) async -> (ok: Bool, message: String) {
        do {
            let (data, http) = try await APIClient.shared.send(baseURL: resolvedBaseURL, token: resolvedToken, path: path, method: "POST", jsonBody: [:], timeout: 18)
            guard (200...299).contains(http.statusCode) else {
                return (false, LunaTriggerPlainError.fromServerBody(data, statusCode: http.statusCode, fallback: failFallback))
            }
            let rawMsg = (try? LunaJSON.decoder.decode(LunaTriggerActionResponseDTO.self, from: data))?.message?.trimmingCharacters(in: .whitespacesAndNewlines)
            let msg = (rawMsg?.isEmpty == false) ? rawMsg! : defaultSuccess
            showBriefActionNotice(msg)
            LunaNotificationCenterStore.shared.scheduleRebuildFromLiveStores()
            Task { @MainActor [weak self] in try? await Task.sleep(for: .milliseconds(1200)); await self?.fetchDetail(ruleId: ruleId, limit: 10); LunaNotificationCenterStore.shared.scheduleRebuildFromLiveStores() }
            return (true, msg)
        } catch { return (false, LunaTriggerPlainError.fromError(error, fallback: failFallback)) }
    }

    private func encodeID(_ id: String) -> String { id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? id }

    private func sendWithEtagRetry(path: String, method: String, body: [String: Any]) async throws -> (Data, HTTPURLResponse) {
        if currentEtag.isEmpty { await refresh(filter: .all, silent: true) }
        let hdrs = currentEtag.isEmpty ? [:] : ["If-Match": currentEtag]
        let first = try await APIClient.shared.send(baseURL: resolvedBaseURL, token: resolvedToken, path: path, method: method, jsonBody: body, extraHeaders: hdrs, timeout: 20)
        if first.1.statusCode == 409 || first.1.statusCode == 412 {
            let code = (try? LunaJSON.decoder.decode(LunaTriggerMutationResponseDTO.self, from: first.0))?.code ?? ""
            if code == "conflict" || first.1.statusCode == 412 {
                await refresh(filter: .all, silent: true)
                return try await APIClient.shared.send(baseURL: resolvedBaseURL, token: resolvedToken, path: path, method: method, jsonBody: body, extraHeaders: currentEtag.isEmpty ? [:] : ["If-Match": currentEtag], timeout: 20)
            }
        }
        return first
    }

    private func showUndoBanner(commitHash: String, message: String, seconds: Int) {
        undoDismissTask?.cancel()
        let banner = LunaTriggerUndoBanner(commitHash: commitHash, message: message, durationSeconds: seconds)
        undoBanner = banner
        let id = banner.id
        undoDismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(banner.durationSeconds))
            guard !Task.isCancelled, let self, self.undoBanner?.id == id else { return }
            self.undoBanner = nil
        }
    }

    private func showBriefActionNotice(_ text: String) {
        actionNotice = text
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(4))
            if self?.actionNotice == text { self?.actionNotice = nil }
        }
    }

    private func applyRuleLocally(_ updated: LunaTriggerRuleCard) {
        if let idx = rules.firstIndex(where: { $0.id == updated.id }) { rules[idx] = updated } else { rules.insert(updated, at: 0) }
    }

    private func recomputeCountsAndPersist() {
        counts = LunaTriggerCounts(all: rules.count, attention: rules.filter(\.needsAttention).count, active: rules.filter(\.active).count, paused: rules.filter { !$0.active }.count)
        persistCache()
    }

    private func loadCacheAsync() async {
        guard let p = await OfficesCacheIO.load(LunaTriggerCachePayload.self, filename: Self.cacheFile) else { return }
        if rules.isEmpty {
            rules = p.rules; counts = p.counts
            if !p.templates.isEmpty { templates = p.templates }
            if currentEtag.isEmpty { currentEtag = p.etag }
        }
        if lastUpdatedAt == nil { lastUpdatedAt = p.updatedAt }
    }

    private func persistCache() {
        OfficesCacheIO.save(LunaTriggerCachePayload(rules: rules, counts: counts, templates: templates, etag: currentEtag, updatedAt: lastUpdatedAt ?? Date()), filename: Self.cacheFile)
    }
}
