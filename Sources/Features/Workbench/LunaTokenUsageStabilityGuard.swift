import Foundation

/// 单周期数值容器，用于同日单调不减护栏计算（零外部依赖，支持独立单测）
struct LunaUsagePeriodValues: Equatable, Sendable {
    let turns: Int
    let inputTokens: Int64
    let outputTokens: Int64
    let cachedInputTokens: Int64
    let totalTokens: Int64
    let netInputTokens: Int64
    let netTotalTokens: Int64
    let costUsd: Double
}

/// 原生 /api/usage 模型桶输入
struct LunaNativeModelBucketInput: Equatable, Sendable {
    let model: String
    let inputTokens: Int64
    let outputTokens: Int64
    let cachedInputTokens: Int64
    let totalTokens: Int64
    let turns: Int
}

/// 合并后的原生模型排行输出
struct LunaNativeMergedModelBucket: Equatable, Sendable {
    let model: String
    let todayTokens: Int64
    let weekTokens: Int64
    let todayNetTokens: Int64
    let weekNetTokens: Int64
    let todayTurns: Int
}

/// Token 用量统计准确化与防跳数护栏引擎
enum LunaTokenUsageStabilityGuard {
    /// 统一节点拉取超时（放宽非当前主机超时从 4s -> 8s，减少偶发超时掉线）
    static let nodeFetchTimeout: TimeInterval = 8.0

    private static let placeholderIds: Set<String> = ["", "active-host", "unknown", "default"]

    private static let beijingTimeZone = TimeZone(identifier: "Asia/Shanghai") ?? TimeZone(secondsFromGMT: 8 * 3600) ??
        .current

    /// 北京时间日历日（YYYY-MM-DD），与伴侣网关按北京时间切日保持严格一致
    static func beijingDayKey(for date: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = beijingTimeZone
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    /// 判断节点 ID 是否为应淘汰的占位符（如历史遗留的 "active-host"）
    static func isPlaceholderNodeId(_ raw: String?) -> Bool {
        let trimmed = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return placeholderIds.contains(trimmed)
    }

    /// 解析规范节点缓存键：优先服务端真实 nodeId -> 其次真实 targetNodeId -> 归一化 URL 稳定哈希
    static func resolveCanonicalNodeId(
        responseNodeId: String?,
        targetNodeId: String,
        baseURL: String
    ) -> String {
        if let serverId = responseNodeId?.trimmingCharacters(in: .whitespacesAndNewlines),
           !isPlaceholderNodeId(serverId)
        {
            return serverId
        }
        let targetTrimmed = targetNodeId.trimmingCharacters(in: .whitespacesAndNewlines)
        if !isPlaceholderNodeId(targetTrimmed) {
            return targetTrimmed
        }
        return stableHostId(from: baseURL)
    }

    /// 基于归一化 host+port 生成稳定非占位 ID，彻底消灭 "active-host"
    static func stableHostId(from baseURL: String) -> String {
        let normalized = normalizeOrigin(baseURL)
        var hash: UInt64 = 14_695_981_039_346_656_037
        for byte in normalized.utf8 {
            hash ^= UInt64(byte)
            hash &*= 1_099_511_628_211
        }
        return String(format: "host-%012llx", hash & 0xFFFF_FFFF_FFFF)
    }

    private static func normalizeOrigin(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let comps = URLComponents(string: trimmed), let host = comps.host?.lowercased(), !host.isEmpty else {
            return trimmed.lowercased()
        }
        let scheme = (comps.scheme ?? "https").lowercased()
        if let port = comps.port {
            return "\(scheme)://\(host):\(port)"
        }
        return "\(scheme)://\(host)"
    }

    /// 已有当日伴侣网关有效快照时，本次拉取超时绝不降级去查 UTC 口径的原生 /api/usage
    static func shouldFallbackToNativeUsage(hasTodayCompanionSnapshot: Bool) -> Bool {
        !hasTodayCompanionSnapshot
    }

    /// 兼容新旧服务端：计算有效净输入（剔除重复计算的 Prompt Cache 命中部分）
    static func resolvedNetInputTokens(
        input: Int64,
        cachedInput: Int64,
        explicitNetInput: Int64?
    ) -> Int64 {
        if let explicitNetInput, explicitNetInput >= 0 {
            return explicitNetInput
        }
        return max(0, input - max(0, cachedInput))
    }

    /// 兼容新旧服务端：计算有效净消耗 = (input - cachedInput) + output
    static func resolvedNetTotalTokens(
        input: Int64,
        output: Int64,
        cachedInput: Int64,
        explicitNetInput: Int64?,
        explicitNetTotal: Int64?
    ) -> Int64 {
        if let explicitNetTotal, explicitNetTotal >= 0 {
            return explicitNetTotal
        }
        let netIn = resolvedNetInputTokens(input: input, cachedInput: cachedInput, explicitNetInput: explicitNetInput)
        return netIn + max(0, output)
    }

    /// 同日（北京时间）单调不减护栏：防止节点短时抖动、部分日志截断或切换瞬间导致当日消耗倒退
    static func applySameDayMonotonicPeriod(
        incoming: LunaUsagePeriodValues,
        previous: LunaUsagePeriodValues
    ) -> LunaUsagePeriodValues {
        let turns = max(incoming.turns, previous.turns)
        let inputTokens = max(incoming.inputTokens, previous.inputTokens)
        let outputTokens = max(incoming.outputTokens, previous.outputTokens)
        let cachedInputTokens = max(incoming.cachedInputTokens, previous.cachedInputTokens)
        let totalTokens = max(incoming.totalTokens, previous.totalTokens)
        let netInputTokens = max(incoming.netInputTokens, previous.netInputTokens)
        let netTotalTokens = max(incoming.netTotalTokens, previous.netTotalTokens)
        let costUsd = max(incoming.costUsd, previous.costUsd)
        return LunaUsagePeriodValues(
            turns: turns,
            inputTokens: inputTokens,
            outputTokens: outputTokens,
            cachedInputTokens: cachedInputTokens,
            totalTokens: totalTokens,
            netInputTokens: netInputTokens,
            netTotalTokens: netTotalTokens,
            costUsd: costUsd
        )
    }

    /// 严格分离原生 /api/usage 的今日与近 7 天模型桶，杜绝整月模型用量误填进今日
    static func mergeNativeModelBuckets(
        todayBuckets: [LunaNativeModelBucketInput],
        weekBuckets: [LunaNativeModelBucketInput]
    ) -> [LunaNativeMergedModelBucket] {
        var todayMap: [String: (total: Int64, net: Int64, turns: Int)] = [:]
        var weekMap: [String: (total: Int64, net: Int64)] = [:]

        for b in todayBuckets {
            let key = b.model.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !key.isEmpty else { continue }
            let net = resolvedNetTotalTokens(
                input: b.inputTokens,
                output: b.outputTokens,
                cachedInput: b.cachedInputTokens,
                explicitNetInput: nil,
                explicitNetTotal: nil
            )
            let prev = todayMap[key] ?? (0, 0, 0)
            todayMap[key] = (prev.total + max(0, b.totalTokens), prev.net + net, prev.turns + max(0, b.turns))
        }

        for b in weekBuckets {
            let key = b.model.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !key.isEmpty else { continue }
            let net = resolvedNetTotalTokens(
                input: b.inputTokens,
                output: b.outputTokens,
                cachedInput: b.cachedInputTokens,
                explicitNetInput: nil,
                explicitNetTotal: nil
            )
            let prev = weekMap[key] ?? (0, 0)
            weekMap[key] = (prev.total + max(0, b.totalTokens), prev.net + net)
        }

        let allModels = Set(todayMap.keys).union(weekMap.keys)
        return allModels.map { name in
            let td = todayMap[name] ?? (0, 0, 0)
            let wk = weekMap[name] ?? (0, 0)
            return LunaNativeMergedModelBucket(
                model: name,
                todayTokens: td.total,
                weekTokens: max(td.total, wk.total),
                todayNetTokens: td.net,
                weekNetTokens: max(td.net, wk.net),
                todayTurns: td.turns
            )
        }.sorted {
            if $0.todayNetTokens != $1.todayNetTokens { return $0.todayNetTokens > $1.todayNetTokens }
            return $0.weekNetTokens > $1.weekNetTokens
        }
    }

    /// 订阅制官方账号（5 小时/7 天窗口）隐藏按量估算美元，避免无意义估值误导
    static func shouldHideEstimatedCost(
        isOfficial: Bool,
        isSubscriptionWindows: Bool,
        isBalanceKind: Bool
    ) -> Bool {
        guard isOfficial else { return false }
        if isBalanceKind { return false }
        return isSubscriptionWindows
    }

    /// 新快照缺失官方配额时保留同日上次有效官方配额，避免界面突然丢失配额
    static func shouldPreservePreviousOfficialQuota(
        incomingHasValidQuota: Bool,
        previousHasValidQuota: Bool
    ) -> Bool {
        !incomingHasValidQuota && previousHasValidQuota
    }
}
