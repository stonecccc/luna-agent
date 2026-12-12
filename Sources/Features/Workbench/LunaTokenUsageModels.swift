import Foundation
import Observation
import SwiftUI

// MARK: - Data Models (GET /api/system/luna-usage)

struct LunaUsageResponse: Codable, Sendable, Equatable {
    let ok: Bool
    let nodeId: String?
    let nodeName: String?
    let generatedAt: String
    let scopeNote: String?
    let isCompanionSource: Bool
    let primaryModel: LunaUsagePrimaryModel?
    let summary: LunaUsageSummary
    let byBot: [LunaUsageBotItem]
    let byModel: [LunaUsageModelItem]

    enum CodingKeys: String, CodingKey { case ok, nodeId, nodeName, generatedAt, scopeNote, isCompanionSource, primaryModel, summary, byBot, byModel }

    init(
        ok: Bool = true, nodeId: String? = nil, nodeName: String? = nil, generatedAt: String = "",
        scopeNote: String? = nil, isCompanionSource: Bool = true, primaryModel: LunaUsagePrimaryModel? = nil,
        summary: LunaUsageSummary = .empty, byBot: [LunaUsageBotItem] = [], byModel: [LunaUsageModelItem] = []
    ) {
        self.ok = ok; self.nodeId = nodeId; self.nodeName = nodeName; self.generatedAt = generatedAt
        self.scopeNote = scopeNote; self.isCompanionSource = isCompanionSource; self.primaryModel = primaryModel
        self.summary = summary; self.byBot = byBot; self.byModel = byModel
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ok = (try? c.decode(Bool.self, forKey: .ok)) ?? true
        nodeId = try? c.decodeIfPresent(String.self, forKey: .nodeId)
        nodeName = try? c.decodeIfPresent(String.self, forKey: .nodeName)
        generatedAt = (try? c.decode(String.self, forKey: .generatedAt)) ?? ""
        scopeNote = try? c.decodeIfPresent(String.self, forKey: .scopeNote)
        isCompanionSource = (try? c.decodeIfPresent(Bool.self, forKey: .isCompanionSource)) ?? true
        primaryModel = try? c.decode(LunaUsagePrimaryModel.self, forKey: .primaryModel)
        summary = (try? c.decode(LunaUsageSummary.self, forKey: .summary)) ?? .empty
        byBot = (try? c.decode([LunaUsageBotItem].self, forKey: .byBot)) ?? []
        byModel = (try? c.decode([LunaUsageModelItem].self, forKey: .byModel)) ?? []
    }
}

struct LunaUsagePrimaryModel: Codable, Sendable, Equatable {
    let ref, provider, providerName, model: String
    let isOfficial: Bool
    let officialScheme: LunaUsageOfficialScheme?

    enum CodingKeys: String, CodingKey { case ref, provider, providerName, model, isOfficial, officialScheme }

    var displayModelName: String {
        let m = model.trimmingCharacters(in: .whitespacesAndNewlines)
        if !m.isEmpty { return m }
        let r = ref.trimmingCharacters(in: .whitespacesAndNewlines)
        return r.isEmpty ? "未配置主力模型" : r
    }

    var displayProviderName: String {
        let n = providerName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !n.isEmpty { return n }
        let p = provider.trimmingCharacters(in: .whitespacesAndNewlines)
        return p.isEmpty ? "未知渠道" : p
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ref = (try? c.decode(String.self, forKey: .ref)) ?? ""
        provider = (try? c.decode(String.self, forKey: .provider)) ?? ""
        providerName = (try? c.decode(String.self, forKey: .providerName)) ?? ""
        model = (try? c.decode(String.self, forKey: .model)) ?? ""
        isOfficial = (try? c.decode(Bool.self, forKey: .isOfficial)) ?? false
        officialScheme = try? c.decode(LunaUsageOfficialScheme.self, forKey: .officialScheme)
    }
}

struct LunaUsageOfficialScheme: Codable, Sendable, Equatable {
    let supported: Bool
    let kind, account, plan, status, note: String
    let windows: [LunaUsageQuotaWindow]
    let balance: LunaUsageBalance?
    let accountFingerprint: String?
    let fetchedAt: String?

    enum CodingKeys: String, CodingKey { case supported, kind, account, plan, status, windows, balance, note, accountFingerprint, fetchedAt }

    var isSubscriptionWindows: Bool { kind.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "subscription_windows" }
    var isBalanceKind: Bool { kind.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "balance" }
    var tightestWindow: LunaUsageQuotaWindow? {
        windows.min { ($0.resolvedRemainingPercent ?? 101) < ($1.resolvedRemainingPercent ?? 101) }
    }

    func dedupKey(provider: String) -> String {
        let p = provider.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let fp = (accountFingerprint ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !fp.isEmpty { return "\(p)::\(fp)" }
        let acc = account.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !acc.isEmpty { return "\(p)::\(acc)" }
        let pl = plan.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return "\(p)::\(pl)"
    }

    init(
        supported: Bool = false, kind: String = "", account: String = "", plan: String = "",
        status: String = "", windows: [LunaUsageQuotaWindow] = [], balance: LunaUsageBalance? = nil,
        note: String = "", accountFingerprint: String? = nil, fetchedAt: String? = nil
    ) {
        self.supported = supported; self.kind = kind; self.account = account; self.plan = plan
        self.status = status; self.windows = windows; self.balance = balance; self.note = note
        self.accountFingerprint = accountFingerprint; self.fetchedAt = fetchedAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        supported = (try? c.decode(Bool.self, forKey: .supported)) ?? false
        kind = (try? c.decode(String.self, forKey: .kind)) ?? ""
        account = (try? c.decode(String.self, forKey: .account)) ?? ""
        plan = (try? c.decode(String.self, forKey: .plan)) ?? ""
        status = (try? c.decode(String.self, forKey: .status)) ?? ""
        windows = (try? c.decode([LunaUsageQuotaWindow].self, forKey: .windows)) ?? []
        balance = try? c.decode(LunaUsageBalance.self, forKey: .balance)
        note = (try? c.decode(String.self, forKey: .note)) ?? ""
        accountFingerprint = try? c.decodeIfPresent(String.self, forKey: .accountFingerprint)
        fetchedAt = try? c.decodeIfPresent(String.self, forKey: .fetchedAt)
    }
}

struct LunaUsageQuotaWindow: Codable, Sendable, Equatable, Identifiable {
    let name, resetsAt: String
    let usedPercent, remainingPercent: Double?

    var id: String { "\(name)|\(resetsAt)" }
    enum CodingKeys: String, CodingKey { case name, usedPercent, remainingPercent, resetsAt }

    var resolvedUsedPercent: Double? {
        (usedPercent ?? remainingPercent.map { 100 - $0 }).map { max(0, min(100, $0)) }
    }

    var resolvedRemainingPercent: Double? {
        (remainingPercent ?? usedPercent.map { 100 - $0 }).map { max(0, min(100, $0)) }
    }

    var localizedName: String {
        switch name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "5-hour", "5h", "5_hour", "5hour": "5 小时窗口"
        case "24-hour", "24h", "1-day", "1d", "daily", "day": "24 小时窗口"
        case "7-day", "7d", "7_day", "weekly", "week": "7 天窗口"
        case "30-day", "30d", "30_day", "monthly", "month": "30 天窗口"
        default: name.isEmpty ? "官方配额窗口" : name
        }
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = (try? c.decode(String.self, forKey: .name)) ?? ""
        usedPercent = try? c.decode(Double.self, forKey: .usedPercent)
        remainingPercent = try? c.decode(Double.self, forKey: .remainingPercent)
        resetsAt = (try? c.decode(String.self, forKey: .resetsAt)) ?? ""
    }
}

struct LunaUsageBalance: Codable, Sendable, Equatable {
    let amount: Double?
    let currency: String
    enum CodingKeys: String, CodingKey { case amount, currency }

    var formattedDisplay: String? {
        guard let amount else { return nil }
        let n = String(format: "%.2f", amount)
        switch currency.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() {
        case "CNY", "RMB", "¥": return "¥\(n)"
        case "USD", "$": return "$\(n)"
        case "EUR", "€": return "€\(n)"
        case "": return n
        case let code: return "\(n) \(code)"
        }
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        amount = try? c.decode(Double.self, forKey: .amount)
        currency = (try? c.decode(String.self, forKey: .currency)) ?? ""
    }
}

struct LunaUsagePeriodStats: Codable, Sendable, Equatable {
    let turns: Int
    let inputTokens, outputTokens, cachedInputTokens, totalTokens: Int64
    let costUsd: Double
    let netInputTokens: Int64?
    let netTotalTokens: Int64?

    static let empty = LunaUsagePeriodStats(turns: 0, inputTokens: 0, outputTokens: 0, cachedInputTokens: 0, totalTokens: 0, costUsd: 0)
    enum CodingKeys: String, CodingKey { case turns, inputTokens, outputTokens, cachedInputTokens, totalTokens, costUsd, netInputTokens, netTotalTokens }

    var cacheHitRate: Double? {
        guard inputTokens > 0, cachedInputTokens > 0 else { return nil }
        return min(100, (Double(cachedInputTokens) / Double(inputTokens)) * 100)
    }

    init(
        turns: Int, inputTokens: Int64, outputTokens: Int64, cachedInputTokens: Int64, totalTokens: Int64, costUsd: Double,
        netInputTokens: Int64? = nil, netTotalTokens: Int64? = nil
    ) {
        self.turns = turns; self.inputTokens = inputTokens; self.outputTokens = outputTokens
        self.cachedInputTokens = cachedInputTokens; self.totalTokens = totalTokens; self.costUsd = costUsd
        self.netInputTokens = netInputTokens; self.netTotalTokens = netTotalTokens
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        turns = (try? c.decode(Int.self, forKey: .turns)) ?? 0
        inputTokens = (try? c.decode(Int64.self, forKey: .inputTokens)) ?? 0
        outputTokens = (try? c.decode(Int64.self, forKey: .outputTokens)) ?? 0
        cachedInputTokens = (try? c.decode(Int64.self, forKey: .cachedInputTokens)) ?? 0
        totalTokens = (try? c.decode(Int64.self, forKey: .totalTokens)) ?? (inputTokens + outputTokens)
        costUsd = (try? c.decode(Double.self, forKey: .costUsd)) ?? 0
        netInputTokens = try? c.decodeIfPresent(Int64.self, forKey: .netInputTokens)
        netTotalTokens = try? c.decodeIfPresent(Int64.self, forKey: .netTotalTokens)
    }
}

struct LunaUsageSummary: Codable, Sendable, Equatable {
    let today, last7Days, month: LunaUsagePeriodStats
    static let empty = LunaUsageSummary(today: .empty, last7Days: .empty, month: .empty)
    enum CodingKeys: String, CodingKey { case today, last7Days, month }

    init(today: LunaUsagePeriodStats, last7Days: LunaUsagePeriodStats, month: LunaUsagePeriodStats) {
        self.today = today; self.last7Days = last7Days; self.month = month
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        today = (try? c.decode(LunaUsagePeriodStats.self, forKey: .today)) ?? .empty
        last7Days = (try? c.decode(LunaUsagePeriodStats.self, forKey: .last7Days)) ?? .empty
        month = (try? c.decode(LunaUsagePeriodStats.self, forKey: .month)) ?? .empty
    }
}

struct LunaUsageBotItem: Codable, Sendable, Equatable, Identifiable {
    let botId, botName: String
    let todayTokens, weekTokens: Int64
    let todayNetTokens, weekNetTokens: Int64?
    let todayTurns: Int
    let costUsdToday: Double
    let nodeId: String?
    let nodeName: String?

    var resolvedTodayTokens: Int64 { todayNetTokens ?? todayTokens }
    var resolvedWeekTokens: Int64 { weekNetTokens ?? weekTokens }
    var id: String {
        let base = botId.isEmpty ? botName : botId
        if let nid = nodeId, !nid.isEmpty { return "\(nid)::\(base)" }
        return base
    }
    var displayName: String {
        let n = botName.trimmingCharacters(in: .whitespacesAndNewlines)
        let core = n.isEmpty ? (botId.isEmpty ? "未命名助手" : botId) : n
        if let nn = nodeName?.trimmingCharacters(in: .whitespacesAndNewlines), !nn.isEmpty {
            return "\(core) · \(nn)"
        }
        return core
    }
    enum CodingKeys: String, CodingKey { case botId, botName, todayTokens, todayNetTokens, todayTurns, weekTokens, weekNetTokens, costUsdToday, nodeId, nodeName }

    init(
        botId: String, botName: String, todayTokens: Int64, weekTokens: Int64,
        todayTurns: Int, costUsdToday: Double, nodeId: String? = nil, nodeName: String? = nil,
        todayNetTokens: Int64? = nil, weekNetTokens: Int64? = nil
    ) {
        self.botId = botId; self.botName = botName; self.todayTokens = todayTokens
        self.weekTokens = weekTokens; self.todayTurns = todayTurns; self.costUsdToday = costUsdToday
        self.nodeId = nodeId; self.nodeName = nodeName; self.todayNetTokens = todayNetTokens; self.weekNetTokens = weekNetTokens
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        botId = (try? c.decode(String.self, forKey: .botId)) ?? ""
        botName = (try? c.decode(String.self, forKey: .botName)) ?? ""
        todayTokens = (try? c.decode(Int64.self, forKey: .todayTokens)) ?? 0
        todayNetTokens = try? c.decodeIfPresent(Int64.self, forKey: .todayNetTokens)
        todayTurns = (try? c.decode(Int.self, forKey: .todayTurns)) ?? 0
        weekTokens = (try? c.decode(Int64.self, forKey: .weekTokens)) ?? 0
        weekNetTokens = try? c.decodeIfPresent(Int64.self, forKey: .weekNetTokens)
        costUsdToday = (try? c.decode(Double.self, forKey: .costUsdToday)) ?? 0
        nodeId = try? c.decodeIfPresent(String.self, forKey: .nodeId)
        nodeName = try? c.decodeIfPresent(String.self, forKey: .nodeName)
    }
}

struct LunaUsageModelItem: Codable, Sendable, Equatable, Identifiable {
    let model: String
    let todayTokens, weekTokens: Int64
    let todayNetTokens, weekNetTokens: Int64?
    let todayTurns: Int

    var resolvedTodayTokens: Int64 { todayNetTokens ?? todayTokens }
    var resolvedWeekTokens: Int64 { weekNetTokens ?? weekTokens }
    var id: String { model.isEmpty ? "unknown-model" : model }
    enum CodingKeys: String, CodingKey { case model, todayTokens, weekTokens, todayNetTokens, weekNetTokens, todayTurns }

    init(model: String, todayTokens: Int64, weekTokens: Int64, todayTurns: Int, todayNetTokens: Int64? = nil, weekNetTokens: Int64? = nil) {
        self.model = model; self.todayTokens = todayTokens; self.weekTokens = weekTokens; self.todayTurns = todayTurns
        self.todayNetTokens = todayNetTokens; self.weekNetTokens = weekNetTokens
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        model = (try? c.decode(String.self, forKey: .model)) ?? ""
        todayTokens = (try? c.decode(Int64.self, forKey: .todayTokens)) ?? 0
        weekTokens = (try? c.decode(Int64.self, forKey: .weekTokens)) ?? 0
        todayNetTokens = try? c.decodeIfPresent(Int64.self, forKey: .todayNetTokens)
        weekNetTokens = try? c.decodeIfPresent(Int64.self, forKey: .weekNetTokens)
        todayTurns = (try? c.decode(Int.self, forKey: .todayTurns)) ?? 0
    }
}

// MARK: - 多主机分布式用量快照与端侧聚合引擎（消耗相加 · 官方配额按账号去重 · 休眠主机保底）

struct LunaNodeUsageSnapshot: Codable, Sendable, Equatable, Identifiable {
    var id: String { nodeId }
    let nodeId: String
    let nodeName: String
    let dayKey: String
    let fetchedAt: Date
    let isOfflineSnapshot: Bool
    let response: LunaUsageResponse

    var statusCaption: String {
        guard isOfflineSnapshot else { return "在线" }
        let hm = LunaFormatters.hm.string(from: fetchedAt)
        return "已休眠 · 含 \(hm) 前记录"
    }
}

enum LunaMeshUsageAggregator {
    static func addPeriods(_ lhs: LunaUsagePeriodStats, _ rhs: LunaUsagePeriodStats) -> LunaUsagePeriodStats {
        LunaUsagePeriodStats(
            turns: lhs.turns + rhs.turns,
            inputTokens: lhs.inputTokens + rhs.inputTokens,
            outputTokens: lhs.outputTokens + rhs.outputTokens,
            cachedInputTokens: lhs.cachedInputTokens + rhs.cachedInputTokens,
            totalTokens: lhs.totalTokens + rhs.totalTokens,
            costUsd: lhs.costUsd + rhs.costUsd,
            netInputTokens: lhs.resolvedNetInputTokens + rhs.resolvedNetInputTokens,
            netTotalTokens: lhs.resolvedNetTotalTokens + rhs.resolvedNetTotalTokens
        )
    }

    /// 跨主机聚合：消耗类指标相加；官方配额/余额按 (provider, accountFingerprint/account) 去重取最新，绝不相加！
    static func aggregate(nodeSnapshots: [LunaNodeUsageSnapshot]) -> (
        combined: LunaUsageResponse,
        deduplicatedOfficialModels: [LunaUsagePrimaryModel]
    ) {
        guard !nodeSnapshots.isEmpty else {
            return (LunaUsageResponse(), [])
        }
        let showNodeSuffix = nodeSnapshots.count > 1

        var today = LunaUsagePeriodStats.empty
        var last7 = LunaUsagePeriodStats.empty
        var month = LunaUsagePeriodStats.empty
        var mergedBots: [LunaUsageBotItem] = []
        var modelBuckets: [String: (today: Int64, week: Int64, todayNet: Int64, weekNet: Int64, turns: Int)] = [:]
        var officialByKey: [String: (fetchedAt: Date, model: LunaUsagePrimaryModel)] = [:]
        var fallbackPrimary: LunaUsagePrimaryModel? = nil
        var newestGeneratedAt = ""
        var newestScopeNote: String? = nil
        var newestFetchedAt = Date.distantPast

        for snap in nodeSnapshots {
            let r = snap.response
            today = addPeriods(today, r.summary.today)
            last7 = addPeriods(last7, r.summary.last7Days)
            month = addPeriods(month, r.summary.month)

            if snap.fetchedAt >= newestFetchedAt {
                newestFetchedAt = snap.fetchedAt
                if !r.generatedAt.isEmpty { newestGeneratedAt = r.generatedAt }
                if let note = r.scopeNote, !note.isEmpty { newestScopeNote = note }
            }

            for b in r.byBot {
                mergedBots.append(LunaUsageBotItem(
                    botId: b.botId, botName: b.botName, todayTokens: b.todayTokens, weekTokens: b.weekTokens,
                    todayTurns: b.todayTurns, costUsdToday: b.costUsdToday, nodeId: snap.nodeId,
                    nodeName: showNodeSuffix ? snap.nodeName : nil, todayNetTokens: b.todayNetTokens, weekNetTokens: b.weekNetTokens
                ))
            }

            for m in r.byModel {
                let key = m.model.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !key.isEmpty else { continue }
                let prev = modelBuckets[key] ?? (0, 0, 0, 0, 0)
                modelBuckets[key] = (
                    prev.today + m.todayTokens, prev.week + m.weekTokens,
                    prev.todayNet + m.resolvedTodayTokens, prev.weekNet + m.resolvedWeekTokens,
                    prev.turns + m.todayTurns
                )
            }

            if let primary = r.primaryModel {
                if fallbackPrimary == nil { fallbackPrimary = primary }
                if primary.isOfficial, let scheme = primary.officialScheme {
                    let dedup = scheme.dedupKey(provider: primary.provider)
                    let ts = scheme.fetchedAt.flatMap { LunaTokenFormatter.parseISO($0) } ?? snap.fetchedAt
                    if let existing = officialByKey[dedup] {
                        if ts >= existing.fetchedAt {
                            officialByKey[dedup] = (ts, primary)
                        }
                    } else {
                        officialByKey[dedup] = (ts, primary)
                    }
                }
            }
        }

        let mergedModels = modelBuckets.map { key, val in
            LunaUsageModelItem(model: key, todayTokens: val.today, weekTokens: val.week, todayTurns: val.turns, todayNetTokens: val.todayNet, weekNetTokens: val.weekNet)
        }
        let dedupOfficial = officialByKey.values
            .sorted { $0.fetchedAt > $1.fetchedAt }
            .map(\.model)
        let primarySelected = dedupOfficial.first ?? fallbackPrimary

        let combined = LunaUsageResponse(
            ok: true,
            generatedAt: newestGeneratedAt,
            scopeNote: newestScopeNote,
            primaryModel: primarySelected,
            summary: LunaUsageSummary(today: today, last7Days: last7, month: month),
            byBot: mergedBots,
            byModel: mergedModels
        )
        return (combined, dedupOfficial)
    }
}

// MARK: - Formatting Helpers

enum LunaUsageFormat {
    private static func makeCNFormatter(_ format: String) -> DateFormatter {
        let f = DateFormatter(); f.locale = Locale(identifier: "zh_CN"); f.timeZone = .current; f.dateFormat = format; return f
    }
    private static let resetSameYearFormatter = makeCNFormatter("MM月dd日 HH:mm")
    private static let resetCrossYearFormatter = makeCNFormatter("yyyy年MM月dd日 HH:mm")

    static func tokens(_ value: Int64) -> String {
        let absVal = Double(abs(value)), sign = value < 0 ? "-" : ""
        if absVal >= 1_000_000_000 { return "\(sign)\(String(format: "%.1fB", absVal / 1_000_000_000))" }
        if absVal >= 1_000_000 { return "\(sign)\(String(format: "%.1fM", absVal / 1_000_000))" }
        if absVal >= 1_000 { return "\(sign)\(String(format: "%.1fK", absVal / 1_000))" }
        return "\(value)"
    }

    static func usd(_ value: Double) -> String {
        value <= 0 ? "$0.00" : (value < 0.01 ? "<$0.01" : String(format: "$%.2f", value))
    }

    static func percent(_ value: Double) -> String {
        let c = max(0, min(100, value))
        return abs(c.rounded() - c) < 0.05 ? "\(Int(c.rounded()))%" : String(format: "%.1f%%", c)
    }

    static func resetDateDisplay(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "未知" }
        guard let date = LunaTokenFormatter.parseISO(trimmed) else { return trimmed }
        let sameYear = Calendar.current.component(.year, from: Date()) == Calendar.current.component(.year, from: date)
        return (sameYear ? resetSameYearFormatter : resetCrossYearFormatter).string(from: date)
    }

    static func remainingColor(for p: Double) -> Color { p <= 15 ? LunaColors.danger : (p <= 35 ? LunaColors.warning : LunaColors.success) }
    static func remainingTone(for p: Double) -> LunaTone { p <= 15 ? .danger : (p <= 35 ? .warning : .success) }
}

// MARK: - Store (Strict On-Demand)

@MainActor
@Observable
final class LunaTokenUsageStore {
    static let shared = LunaTokenUsageStore()

    private(set) var usage: LunaUsageResponse? = nil
    private(set) var nodeSnapshots: [LunaNodeUsageSnapshot] = []
    private(set) var deduplicatedOfficialModels: [LunaUsagePrimaryModel] = []
    var selectedNodeFilterId: String? = nil // nil 表示「全部设备」
    private(set) var isLoading = false
    private(set) var lastError: String? = nil
    private(set) var lastFetchedAt: Date? = nil

    var displayedUsage: LunaUsageResponse? {
        guard let filterId = selectedNodeFilterId else { return usage }
        return nodeSnapshots.first(where: { $0.nodeId == filterId })?.response ?? usage
    }

    private let minRefreshInterval: TimeInterval = 30
    private var inFlightTask: Task<Void, Never>? = nil
    private var dailyCacheByNodeId: [String: LunaNodeUsageSnapshot] = [:]

    private var cacheFileURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("LunaAgent", isDirectory: true)
        if !FileManager.default.fileExists(atPath: dir.path) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir.appendingPathComponent("NodeDailyUsageCache.json")
    }

    private init() {
        loadDailyCache()
    }

    func refreshIfNeeded(force: Bool = false) async {
        if !force, let last = lastFetchedAt, usage != nil, Date().timeIntervalSince(last) < minRefreshInterval { return }
        await refresh(force: force)
    }

    func refresh(force: Bool) async {
        if let existing = inFlightTask {
            await existing.value
            if !force { return }
        }
        let targets = buildFetchTargets()
        guard !targets.isEmpty else { lastError = nil; return }

        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            self.isLoading = true
            defer { self.isLoading = false; self.inFlightTask = nil }

            let todayKey = LunaTokenUsageStabilityGuard.beijingDayKey()
            self.dailyCacheByNodeId = Self.sanitizeDailyCache(self.dailyCacheByNodeId, todayKey: todayKey)
            var snapshotsByNodeId: [String: LunaNodeUsageSnapshot] = [:]
            var canonicalOrder: [String] = []
            var anySuccess = false
            let cacheSnapshot = self.dailyCacheByNodeId

            await withTaskGroup(of: (NodeFetchTarget, LunaUsageResponse?).self) { group in
                for target in targets {
                    let hasCompanion = cacheSnapshot[target.nodeId].map { $0.dayKey == todayKey && $0.response.isCompanionSource } ?? false
                    group.addTask {
                        let res = await Self.fetchSingleNodeUsage(target: target, force: force, hasTodayCompanionSnapshot: hasCompanion)
                        return (target, res)
                    }
                }
                for await (target, resp) in group {
                    if let resp {
                        anySuccess = true
                        let canonicalId = LunaTokenUsageStabilityGuard.resolveCanonicalNodeId(responseNodeId: resp.nodeId, targetNodeId: target.nodeId, baseURL: target.baseURL)
                        let resolvedName = (resp.nodeName?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false) ? (resp.nodeName ?? target.nodeName) : target.nodeName
                        let prev = snapshotsByNodeId[canonicalId] ?? self.dailyCacheByNodeId[canonicalId] ?? (target.nodeId != canonicalId ? self.dailyCacheByNodeId[target.nodeId] : nil)
                        let guardedResp: LunaUsageResponse
                        if let prev, prev.dayKey == todayKey {
                            guardedResp = resp.sameDayGuarded(with: prev.response)
                        } else {
                            guardedResp = resp
                        }
                        let snap = LunaNodeUsageSnapshot(nodeId: canonicalId, nodeName: resolvedName, dayKey: todayKey, fetchedAt: Date(), isOfflineSnapshot: false, response: guardedResp)
                        snapshotsByNodeId[canonicalId] = snap
                        if !canonicalOrder.contains(canonicalId) { canonicalOrder.append(canonicalId) }
                        if target.nodeId != canonicalId { self.dailyCacheByNodeId.removeValue(forKey: target.nodeId) }
                        self.dailyCacheByNodeId[canonicalId] = snap
                    } else if let cached = self.dailyCacheByNodeId[target.nodeId], cached.dayKey == todayKey, snapshotsByNodeId[cached.nodeId] == nil {
                        snapshotsByNodeId[cached.nodeId] = LunaNodeUsageSnapshot(nodeId: cached.nodeId, nodeName: cached.nodeName.isEmpty ? target.nodeName : cached.nodeName, dayKey: cached.dayKey, fetchedAt: cached.fetchedAt, isOfflineSnapshot: true, response: cached.response)
                        if !canonicalOrder.contains(cached.nodeId) { canonicalOrder.append(cached.nodeId) }
                    }
                }
            }
            for (cid, cached) in self.dailyCacheByNodeId where cached.dayKey == todayKey && snapshotsByNodeId[cid] == nil {
                snapshotsByNodeId[cid] = LunaNodeUsageSnapshot(nodeId: cid, nodeName: cached.nodeName, dayKey: cached.dayKey, fetchedAt: cached.fetchedAt, isOfflineSnapshot: true, response: cached.response)
                canonicalOrder.append(cid)
            }

            if !snapshotsByNodeId.isEmpty {
                let orderIndex = Dictionary(uniqueKeysWithValues: canonicalOrder.enumerated().map { ($0.element, $0.offset) })
                let sorted = snapshotsByNodeId.values.sorted { (orderIndex[$0.nodeId] ?? 999) < (orderIndex[$1.nodeId] ?? 999) }
                let agg = LunaMeshUsageAggregator.aggregate(nodeSnapshots: sorted)
                self.nodeSnapshots = sorted
                self.usage = agg.combined
                self.deduplicatedOfficialModels = agg.deduplicatedOfficialModels
                self.lastError = anySuccess ? nil : "当前主机均处于休眠或离线，正在展示今日早间快照。"
                if anySuccess { self.lastFetchedAt = Date() }
                self.saveDailyCache()
            } else {
                self.lastError = "使用量数据暂时加载失败，请下拉刷新重试。"
            }
        }
        inFlightTask = task
        await task.value
    }

    private struct NodeFetchTarget: Sendable {
        let nodeId: String
        let nodeName: String
        let baseURL: String
        let token: String
        let isActiveNode: Bool
    }

    private func buildFetchTargets() -> [NodeFetchTarget] {
        let maus = LunaMausBotStore.shared
        let mesh = LunaICloudMeshCoordinator.shared
        let activeURL = maus.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let activeToken = maus.resolvedToken.trimmingCharacters(in: .whitespacesAndNewlines)
        let activeId = LunaTokenUsageStabilityGuard.resolveCanonicalNodeId(
            responseNodeId: nil,
            targetNodeId: mesh.activeNodeId ?? "",
            baseURL: activeURL
        )

        var targets: [NodeFetchTarget] = []
        var seenIds: Set<String> = []

        if !activeURL.isEmpty, !activeToken.isEmpty {
            let activeName = mesh.syncedNodes.first(where: { $0.nodeId == activeId })?.displayName ?? "当前主机"
            targets.append(NodeFetchTarget(
                nodeId: activeId,
                nodeName: activeName,
                baseURL: activeURL,
                token: activeToken,
                isActiveNode: true
            ))
            seenIds.insert(activeId)
        }

        for node in mesh.syncedNodes where !seenIds.contains(node.nodeId) {
            let token = (LunaKeychain.loadNodeToken(nodeId: node.nodeId, fallbackToLegacy: false) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let url = node.endpoints.sorted { $0.priority < $1.priority }.first?.url
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !token.isEmpty, !url.isEmpty else { continue }
            targets.append(NodeFetchTarget(
                nodeId: node.nodeId,
                nodeName: node.displayName,
                baseURL: url,
                token: token,
                isActiveNode: false
            ))
            seenIds.insert(node.nodeId)
        }
        return targets
    }

    private static func fetchSingleNodeUsage(target: NodeFetchTarget, force: Bool, hasTodayCompanionSnapshot: Bool) async -> LunaUsageResponse? {
        let timeout = LunaTokenUsageStabilityGuard.nodeFetchTimeout
        if let companion: LunaUsageResponse = try? await APIClient.shared.getDecoded(
            LunaUsageResponse.self, baseURL: target.baseURL, token: target.token,
            path: force ? "/api/system/luna-usage?refresh=1" : "/api/system/luna-usage",
            timeout: timeout, coalesce: !force
        ) {
            return companion
        }
        guard LunaTokenUsageStabilityGuard.shouldFallbackToNativeUsage(hasTodayCompanionSnapshot: hasTodayCompanionSnapshot) else { return nil }
        return await fetchNativeOpenMausBotUsage(baseURL: target.baseURL, token: target.token, timeout: timeout)
    }

    struct NativeUsageBucket: Decodable {
        let key, name: String?
        let turns: Int?
        let inputTokens, outputTokens, cachedInputTokens, totalTokens: Int64?
        let costUsd: Double?
    }

    struct NativeUsagePayload: Decodable {
        let totals: NativeUsageBucket?
        let items, buckets: [NativeUsageBucket]?
    }

    private static func fetchNativeOpenMausBotUsage(baseURL: String, token: String, timeout: TimeInterval) async -> LunaUsageResponse? {
        let cal = Calendar.current, now = Date()
        let todayKey = LunaTokenUsageStabilityGuard.beijingDayKey(for: now)
        let last7Key = LunaTokenUsageStabilityGuard.beijingDayKey(for: cal.date(byAdding: .day, value: -6, to: now) ?? now)
        let monthKey = LunaTokenUsageStabilityGuard.beijingDayKey(for: cal.date(from: cal.dateComponents([.year, .month], from: now)) ?? now)
        async let t: NativeUsagePayload? = try? APIClient.shared.getDecoded(NativeUsagePayload.self, baseURL: baseURL, token: token, path: "/api/usage?from=\(todayKey)&to=\(todayKey)&groupBy=bot", timeout: timeout, coalesce: true)
        async let w: NativeUsagePayload? = try? APIClient.shared.getDecoded(NativeUsagePayload.self, baseURL: baseURL, token: token, path: "/api/usage?from=\(last7Key)&to=\(todayKey)&groupBy=bot", timeout: timeout, coalesce: true)
        async let tm: NativeUsagePayload? = try? APIClient.shared.getDecoded(NativeUsagePayload.self, baseURL: baseURL, token: token, path: "/api/usage?from=\(todayKey)&to=\(todayKey)&groupBy=model", timeout: timeout, coalesce: true)
        async let wm: NativeUsagePayload? = try? APIClient.shared.getDecoded(NativeUsagePayload.self, baseURL: baseURL, token: token, path: "/api/usage?from=\(last7Key)&to=\(todayKey)&groupBy=model", timeout: timeout, coalesce: true)
        async let m: NativeUsagePayload? = try? APIClient.shared.getDecoded(NativeUsagePayload.self, baseURL: baseURL, token: token, path: "/api/usage?from=\(monthKey)&to=\(todayKey)&groupBy=model", timeout: timeout, coalesce: true)
        return await buildNativeUsageResponse(today: t, week: w, todayModel: tm, weekModel: wm, month: m, now: now)
    }

    private func loadDailyCache() {
        guard let data = try? Data(contentsOf: cacheFileURL),
              let saved = try? LunaJSON.decoder.decode([String: LunaNodeUsageSnapshot].self, from: data) else {
            return
        }
        dailyCacheByNodeId = Self.sanitizeDailyCache(saved, todayKey: LunaTokenUsageStabilityGuard.beijingDayKey())
    }

    private func saveDailyCache() {
        let todayKey = LunaTokenUsageStabilityGuard.beijingDayKey()
        let filtered = Self.sanitizeDailyCache(dailyCacheByNodeId, todayKey: todayKey)
        dailyCacheByNodeId = filtered
        if let data = try? LunaJSON.encoder.encode(filtered) {
            try? data.write(to: cacheFileURL, options: .atomic)
        }
    }
}
