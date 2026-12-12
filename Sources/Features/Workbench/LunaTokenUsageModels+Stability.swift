import Foundation

extension LunaUsagePeriodStats {
    var resolvedNetInputTokens: Int64 {
        LunaTokenUsageStabilityGuard.resolvedNetInputTokens(
            input: inputTokens,
            cachedInput: cachedInputTokens,
            explicitNetInput: netInputTokens
        )
    }

    var resolvedNetTotalTokens: Int64 {
        LunaTokenUsageStabilityGuard.resolvedNetTotalTokens(
            input: inputTokens,
            output: outputTokens,
            cachedInput: cachedInputTokens,
            explicitNetInput: netInputTokens,
            explicitNetTotal: netTotalTokens
        )
    }

    var periodValues: LunaUsagePeriodValues {
        LunaUsagePeriodValues(
            turns: turns,
            inputTokens: inputTokens,
            outputTokens: outputTokens,
            cachedInputTokens: cachedInputTokens,
            totalTokens: totalTokens,
            netInputTokens: resolvedNetInputTokens,
            netTotalTokens: resolvedNetTotalTokens,
            costUsd: costUsd
        )
    }

    func sameDayMonotonicMerged(with previous: LunaUsagePeriodStats) -> LunaUsagePeriodStats {
        let merged = LunaTokenUsageStabilityGuard.applySameDayMonotonicPeriod(
            incoming: periodValues,
            previous: previous.periodValues
        )
        return LunaUsagePeriodStats(
            turns: merged.turns,
            inputTokens: merged.inputTokens,
            outputTokens: merged.outputTokens,
            cachedInputTokens: merged.cachedInputTokens,
            totalTokens: merged.totalTokens,
            costUsd: merged.costUsd,
            netInputTokens: merged.netInputTokens,
            netTotalTokens: merged.netTotalTokens
        )
    }
}

extension LunaUsageResponse {
    var hasValidOfficialQuota: Bool {
        guard let primary = primaryModel, primary.isOfficial, let scheme = primary.officialScheme,
              scheme.supported
        else {
            return false
        }
        return !scheme.windows.isEmpty || scheme.balance?.formattedDisplay != nil
    }

    var shouldHideEstimatedCost: Bool {
        guard let primary = primaryModel else { return false }
        let isSub = primary.officialScheme?.isSubscriptionWindows ?? false
        let isBal = primary.officialScheme?.isBalanceKind ?? false
        return LunaTokenUsageStabilityGuard.shouldHideEstimatedCost(
            isOfficial: primary.isOfficial,
            isSubscriptionWindows: isSub,
            isBalanceKind: isBal
        )
    }

    func sameDayGuarded(with previous: LunaUsageResponse) -> LunaUsageResponse {
        // 高可信伴侣网关快照绝不被低可信 UTC 原生降级数据覆盖
        if previous.isCompanionSource, !isCompanionSource {
            return previous
        }
        let mergedSummary = LunaUsageSummary(
            today: summary.today.sameDayMonotonicMerged(with: previous.summary.today),
            last7Days: summary.last7Days.sameDayMonotonicMerged(with: previous.summary.last7Days),
            month: summary.month.sameDayMonotonicMerged(with: previous.summary.month)
        )
        let keepPreviousQuota = LunaTokenUsageStabilityGuard.shouldPreservePreviousOfficialQuota(
            incomingHasValidQuota: hasValidOfficialQuota,
            previousHasValidQuota: previous.hasValidOfficialQuota
        )
        let resolvedPrimary = keepPreviousQuota ? previous.primaryModel : (primaryModel ?? previous.primaryModel)
        let resolvedBots = (byBot.isEmpty && !previous.byBot.isEmpty) ? previous.byBot : byBot
        let resolvedModels = (byModel.isEmpty && !previous.byModel.isEmpty) ? previous.byModel : byModel
        let resolvedScope = (scopeNote?.isEmpty == false) ? scopeNote : previous.scopeNote
        return LunaUsageResponse(
            ok: ok,
            nodeId: nodeId ?? previous.nodeId,
            nodeName: nodeName ?? previous.nodeName,
            generatedAt: generatedAt.isEmpty ? previous.generatedAt : generatedAt,
            scopeNote: resolvedScope,
            isCompanionSource: isCompanionSource,
            primaryModel: resolvedPrimary,
            summary: mergedSummary,
            byBot: resolvedBots,
            byModel: resolvedModels
        )
    }
}

extension LunaTokenUsageStore {
    static func sanitizeDailyCache(
        _ raw: [String: LunaNodeUsageSnapshot],
        todayKey: String
    ) -> [String: LunaNodeUsageSnapshot] {
        var clean: [String: LunaNodeUsageSnapshot] = [:]
        for (rawKey, snap) in raw where snap.dayKey == todayKey {
            let serverNodeId = snap.response.nodeId?.trimmingCharacters(in: .whitespacesAndNewlines)
            let resolvedId: String
            if let serverNodeId, !LunaTokenUsageStabilityGuard.isPlaceholderNodeId(serverNodeId) {
                resolvedId = serverNodeId
            } else if !LunaTokenUsageStabilityGuard.isPlaceholderNodeId(snap.nodeId) {
                resolvedId = snap.nodeId
            } else if !LunaTokenUsageStabilityGuard.isPlaceholderNodeId(rawKey) {
                resolvedId = rawKey
            } else {
                // 淘汰无真实 nodeId 的历史 "active-host" 脏缓存，防止同机翻倍
                continue
            }
            let resolvedName = (snap.response.nodeName?.trimmingCharacters(in: .whitespacesAndNewlines)
                .isEmpty == false)
                ? (snap.response.nodeName ?? snap.nodeName)
                : snap.nodeName
            let normalizedSnap = LunaNodeUsageSnapshot(
                nodeId: resolvedId,
                nodeName: resolvedName,
                dayKey: snap.dayKey,
                fetchedAt: snap.fetchedAt,
                isOfflineSnapshot: snap.isOfflineSnapshot,
                response: snap.response
            )
            if let existing = clean[resolvedId] {
                let newer = normalizedSnap.fetchedAt >= existing.fetchedAt ? normalizedSnap : existing
                let older = normalizedSnap.fetchedAt >= existing.fetchedAt ? existing : normalizedSnap
                clean[resolvedId] = LunaNodeUsageSnapshot(
                    nodeId: resolvedId,
                    nodeName: newer.nodeName,
                    dayKey: todayKey,
                    fetchedAt: newer.fetchedAt,
                    isOfflineSnapshot: newer.isOfflineSnapshot && older.isOfflineSnapshot,
                    response: newer.response.sameDayGuarded(with: older.response)
                )
            } else {
                clean[resolvedId] = normalizedSnap
            }
        }
        return clean
    }

    private static func nativePeriodStats(_ bucket: NativeUsageBucket?) -> LunaUsagePeriodStats {
        guard let bucket else { return .empty }
        let inp = bucket.inputTokens ?? 0
        let out = bucket.outputTokens ?? 0
        let cached = bucket.cachedInputTokens ?? 0
        let netIn = LunaTokenUsageStabilityGuard.resolvedNetInputTokens(
            input: inp,
            cachedInput: cached,
            explicitNetInput: nil
        )
        let netTotal = LunaTokenUsageStabilityGuard.resolvedNetTotalTokens(
            input: inp,
            output: out,
            cachedInput: cached,
            explicitNetInput: netIn,
            explicitNetTotal: nil
        )
        return LunaUsagePeriodStats(
            turns: bucket.turns ?? 0,
            inputTokens: inp,
            outputTokens: out,
            cachedInputTokens: cached,
            totalTokens: bucket.totalTokens ?? (inp + out),
            costUsd: bucket.costUsd ?? 0,
            netInputTokens: netIn,
            netTotalTokens: netTotal
        )
    }

    private static func nativeNetTokens(_ bucket: NativeUsageBucket) -> Int64 {
        LunaTokenUsageStabilityGuard.resolvedNetTotalTokens(
            input: bucket.inputTokens ?? 0,
            output: bucket.outputTokens ?? 0,
            cachedInput: bucket.cachedInputTokens ?? 0,
            explicitNetInput: nil,
            explicitNetTotal: nil
        )
    }

    private static func nativeBotItems(
        today: NativeUsagePayload?,
        week: NativeUsagePayload?
    ) -> [LunaUsageBotItem] {
        let weekItems = week?.items ?? week?.buckets ?? []
        let weekMap = Dictionary(uniqueKeysWithValues: weekItems.compactMap { b -> (String, (Int64, Int64))? in
            let key = b.key ?? b.name ?? ""
            guard !key.isEmpty else { return nil }
            let rawTok = b.totalTokens ?? ((b.inputTokens ?? 0) + (b.outputTokens ?? 0))
            return (key, (rawTok, nativeNetTokens(b)))
        })
        let todayItems = today?.items ?? today?.buckets ?? []
        return todayItems.map { b in
            let bid = b.key ?? b.name ?? ""
            let tTok = b.totalTokens ?? ((b.inputTokens ?? 0) + (b.outputTokens ?? 0))
            let tNet = nativeNetTokens(b)
            let wPair = weekMap[bid] ?? (0, 0)
            return LunaUsageBotItem(
                botId: bid,
                botName: b.name ?? bid,
                todayTokens: tTok,
                weekTokens: max(tTok, wPair.0),
                todayTurns: b.turns ?? 0,
                costUsdToday: b.costUsd ?? 0,
                todayNetTokens: tNet,
                weekNetTokens: max(tNet, wPair.1)
            )
        }
    }

    private static func nativeModelInput(_ bucket: NativeUsageBucket) -> LunaNativeModelBucketInput {
        let inp = bucket.inputTokens ?? 0
        let out = bucket.outputTokens ?? 0
        return LunaNativeModelBucketInput(
            model: bucket.name ?? bucket.key ?? "",
            inputTokens: inp,
            outputTokens: out,
            cachedInputTokens: bucket.cachedInputTokens ?? 0,
            totalTokens: bucket.totalTokens ?? (inp + out),
            turns: bucket.turns ?? 0
        )
    }

    static func buildNativeUsageResponse(
        today t: NativeUsagePayload?,
        week w: NativeUsagePayload?,
        todayModel tm: NativeUsagePayload?,
        weekModel wm: NativeUsagePayload?,
        month m: NativeUsagePayload?,
        now: Date
    ) -> LunaUsageResponse? {
        guard t != nil || w != nil || m != nil else { return nil }
        let byBot = nativeBotItems(today: t, week: w)
        let mergedModels = LunaTokenUsageStabilityGuard.mergeNativeModelBuckets(
            todayBuckets: (tm?.items ?? tm?.buckets ?? []).map(nativeModelInput),
            weekBuckets: (wm?.items ?? wm?.buckets ?? []).map(nativeModelInput)
        )
        let byModel = mergedModels.map {
            LunaUsageModelItem(
                model: $0.model,
                todayTokens: $0.todayTokens,
                weekTokens: $0.weekTokens,
                todayTurns: $0.todayTurns,
                todayNetTokens: $0.todayNetTokens,
                weekNetTokens: $0.weekNetTokens
            )
        }
        return LunaUsageResponse(
            ok: true,
            generatedAt: ISO8601DateFormatter().string(from: now),
            isCompanionSource: false,
            primaryModel: nil,
            summary: LunaUsageSummary(
                today: nativePeriodStats(t?.totals),
                last7Days: nativePeriodStats(w?.totals),
                month: nativePeriodStats(m?.totals)
            ),
            byBot: byBot,
            byModel: byModel
        )
    }
}
