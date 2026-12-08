import Foundation
import Observation
import SwiftUI

// MARK: - Data Models (GET /api/system/luna-usage)

struct LunaUsageResponse: Codable, Sendable, Equatable {
    let ok: Bool
    let generatedAt: String
    let primaryModel: LunaUsagePrimaryModel?
    let summary: LunaUsageSummary
    let byBot: [LunaUsageBotItem]
    let byModel: [LunaUsageModelItem]

    enum CodingKeys: String, CodingKey { case ok, generatedAt, primaryModel, summary, byBot, byModel }

    init(
        ok: Bool = true, generatedAt: String = "", primaryModel: LunaUsagePrimaryModel? = nil,
        summary: LunaUsageSummary = .empty, byBot: [LunaUsageBotItem] = [], byModel: [LunaUsageModelItem] = []
    ) {
        self.ok = ok; self.generatedAt = generatedAt; self.primaryModel = primaryModel
        self.summary = summary; self.byBot = byBot; self.byModel = byModel
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ok = (try? c.decode(Bool.self, forKey: .ok)) ?? true
        generatedAt = (try? c.decode(String.self, forKey: .generatedAt)) ?? ""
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

    enum CodingKeys: String, CodingKey { case supported, kind, account, plan, status, windows, balance, note }

    var isSubscriptionWindows: Bool { kind.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "subscription_windows" }
    var isBalanceKind: Bool { kind.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "balance" }
    var tightestWindow: LunaUsageQuotaWindow? {
        windows.min { ($0.resolvedRemainingPercent ?? 101) < ($1.resolvedRemainingPercent ?? 101) }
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

    static let empty = LunaUsagePeriodStats(turns: 0, inputTokens: 0, outputTokens: 0, cachedInputTokens: 0, totalTokens: 0, costUsd: 0)
    enum CodingKeys: String, CodingKey { case turns, inputTokens, outputTokens, cachedInputTokens, totalTokens, costUsd }

    var cacheHitRate: Double? {
        guard inputTokens > 0, cachedInputTokens > 0 else { return nil }
        return min(100, (Double(cachedInputTokens) / Double(inputTokens)) * 100)
    }

    init(turns: Int, inputTokens: Int64, outputTokens: Int64, cachedInputTokens: Int64, totalTokens: Int64, costUsd: Double) {
        self.turns = turns; self.inputTokens = inputTokens; self.outputTokens = outputTokens
        self.cachedInputTokens = cachedInputTokens; self.totalTokens = totalTokens; self.costUsd = costUsd
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        turns = (try? c.decode(Int.self, forKey: .turns)) ?? 0
        inputTokens = (try? c.decode(Int64.self, forKey: .inputTokens)) ?? 0
        outputTokens = (try? c.decode(Int64.self, forKey: .outputTokens)) ?? 0
        cachedInputTokens = (try? c.decode(Int64.self, forKey: .cachedInputTokens)) ?? 0
        totalTokens = (try? c.decode(Int64.self, forKey: .totalTokens)) ?? (inputTokens + outputTokens)
        costUsd = (try? c.decode(Double.self, forKey: .costUsd)) ?? 0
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
    let todayTurns: Int
    let costUsdToday: Double

    var id: String { botId.isEmpty ? botName : botId }
    var displayName: String {
        let n = botName.trimmingCharacters(in: .whitespacesAndNewlines)
        return n.isEmpty ? (botId.isEmpty ? "未命名 Bot" : botId) : n
    }
    enum CodingKeys: String, CodingKey { case botId, botName, todayTokens, todayTurns, weekTokens, costUsdToday }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        botId = (try? c.decode(String.self, forKey: .botId)) ?? ""
        botName = (try? c.decode(String.self, forKey: .botName)) ?? ""
        todayTokens = (try? c.decode(Int64.self, forKey: .todayTokens)) ?? 0
        todayTurns = (try? c.decode(Int.self, forKey: .todayTurns)) ?? 0
        weekTokens = (try? c.decode(Int64.self, forKey: .weekTokens)) ?? 0
        costUsdToday = (try? c.decode(Double.self, forKey: .costUsdToday)) ?? 0
    }
}

struct LunaUsageModelItem: Codable, Sendable, Equatable, Identifiable {
    let model: String
    let todayTokens, weekTokens: Int64
    let todayTurns: Int

    var id: String { model.isEmpty ? "unknown-model" : model }
    enum CodingKeys: String, CodingKey { case model, todayTokens, weekTokens, todayTurns }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        model = (try? c.decode(String.self, forKey: .model)) ?? ""
        todayTokens = (try? c.decode(Int64.self, forKey: .todayTokens)) ?? 0
        weekTokens = (try? c.decode(Int64.self, forKey: .weekTokens)) ?? 0
        todayTurns = (try? c.decode(Int.self, forKey: .todayTurns)) ?? 0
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
    private(set) var isLoading = false
    private(set) var lastError: String? = nil
    private(set) var lastFetchedAt: Date? = nil

    private let minRefreshInterval: TimeInterval = 30
    private var inFlightTask: Task<Void, Never>? = nil

    private init() {}

    func refreshIfNeeded(force: Bool = false) async {
        if !force, let last = lastFetchedAt, usage != nil, Date().timeIntervalSince(last) < minRefreshInterval { return }
        await refresh(force: force)
    }

    func refresh(force: Bool) async {
        if let existing = inFlightTask {
            await existing.value
            if !force { return }
        }
        let maus = LunaMausBotStore.shared
        let baseURL = maus.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let token = maus.resolvedToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !baseURL.isEmpty, !token.isEmpty else { lastError = nil; return }

        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            self.isLoading = true
            defer { self.isLoading = false; self.inFlightTask = nil }
            do {
                self.usage = try await APIClient.shared.getDecoded(
                    LunaUsageResponse.self, baseURL: baseURL, token: token,
                    path: force ? "/api/system/luna-usage?refresh=1" : "/api/system/luna-usage",
                    timeout: 20, coalesce: !force
                )
                self.lastError = nil
                self.lastFetchedAt = Date()
            } catch {
                self.lastError = APIClient.friendlyErrorMessage(error, fallback: "使用量数据暂时加载失败，请下拉刷新重试。")
            }
        }
        inFlightTask = task
        await task.value
    }
}
