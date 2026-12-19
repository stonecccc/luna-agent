import SwiftUI

// MARK: - 工作台 Token 摘要入口卡片 & 进度条

struct LunaTokenUsageEntryCard: View {
    private var usageStore = LunaTokenUsageStore.shared, maus = LunaMausBotStore.shared
    private var usage: LunaUsageResponse? { usageStore.displayedUsage }
    private var primary: LunaUsagePrimaryModel? { usage?.primaryModel }
    private var officialScheme: LunaUsageOfficialScheme? { primary?.isOfficial == true ? primary?.officialScheme : nil }

    private enum ResolvedQuota { case window(Double), balance(String), unsupported, empty }
    private var resolvedQuota: ResolvedQuota? {
        guard let s = officialScheme else { return nil }
        guard s.supported else { return .unsupported }
        if s.isSubscriptionWindows, let rem = s.tightestWindow?.resolvedRemainingPercent { return .window(rem) }
        if s.isBalanceKind, let bal = s.balance?.formattedDisplay { return .balance(bal) }
        if let rem = s.tightestWindow?.resolvedRemainingPercent { return .window(rem) }
        if let bal = s.balance?.formattedDisplay { return .balance(bal) }
        return .empty
    }

    private var badgeInfo: (text: String, tone: LunaTone) {
        if usageStore.isLoading && usage == nil { return ("拉取中…", .neutral) }
        if !maus.isConfigured { return ("未连接", .neutral) }
        if let q = resolvedQuota {
            switch q {
            case .window(let rem): return ("剩余 \(LunaUsageFormat.percent(rem))", LunaUsageFormat.remainingTone(for: rem))
            case .balance(let bal): return ("余额 \(bal)", .success)
            case .empty: return ("官方方案", .accent); case .unsupported: return ("官方方案", .neutral)
            }
        }
        if usageStore.lastError != nil && usage == nil { return ("待重试", .warning) }
        return primary.map { ($0.isOfficial ? "官方" : "统计中", .accent) } ?? ("查看详情", .neutral)
    }

    private var thirdMetric: (label: String, value: String, tint: Color) {
        if let q = resolvedQuota {
            switch q {
            case .window(let rem): return ("官方剩余", LunaUsageFormat.percent(rem), LunaUsageFormat.remainingColor(for: rem))
            case .balance(let bal): return ("官方余额", bal, LunaColors.success)
            case .empty: return ("官方额度", "暂未同步", LunaColors.secondaryText)
            case .unsupported: return ("官方额度", "见详情", LunaColors.secondaryText)
            }
        }
        if usage?.shouldHideEstimatedCost == true {
            return ("官方额度", "订阅制", LunaColors.secondaryText)
        }
        if let usage {
            return ("今日估算", LunaUsageFormat.usd(usage.summary.today.costUsd), LunaColors.accent)
        }
        return ("官方额度", "—", LunaColors.secondaryText)
    }

    private var cacheMetric: (label: String, value: String, tint: Color) {
        if let rate = usage?.summary.today.cacheHitRate {
            return ("缓存省流", LunaUsageFormat.percent(rate), LunaColors.success)
        }
        if let turns = usage?.summary.today.turns, turns > 0 {
            return ("今日对话", "\(turns) 轮", LunaColors.primaryText)
        }
        return ("缓存省流", "—", LunaColors.secondaryText)
    }

    /// 首页大数字版式固定为「今日净消耗」，绝不在官方剩余 % 与今日用量之间来回横跳
    private var heroMetric: (value: String, caption: String) {
        let value = usage.map { LunaUsageFormat.tokens($0.summary.today.resolvedNetTotalTokens) } ?? "—"
        if let rate = usage?.summary.today.cacheHitRate {
            return (value, "今日净消耗 · 缓存省流 \(LunaUsageFormat.percent(rate))")
        }
        return (value, "今日净消耗")
    }

    private var progressRatio: Double {
        if case .window(let rem) = resolvedQuota { return min(max(rem / 100.0, 0.02), 1.0) }
        if let t = usage?.summary.today.resolvedNetTotalTokens, t > 0 { return min(max(Double(t) / 2_000_000.0, 0.08), 1.0) }
        return 0
    }

    var body: some View {
        NavigationLink { LunaTokenUsageDetailView() } label: {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .center, spacing: 8) {
                    Text("使用量与额度").font(.headline.weight(.semibold)).foregroundStyle(LunaColors.primaryText); Spacer(minLength: 6)
                    Text(badgeInfo.text).font(.system(.caption, design: .monospaced).weight(.semibold))
                        .foregroundStyle(badgeInfo.tone == .neutral ? LunaColors.secondaryText : badgeInfo.tone.foreground)
                        .padding(.horizontal, 10).padding(.vertical, 4).background(badgeInfo.tone.background, in: Capsule())
                        .overlay(Capsule().strokeBorder(badgeInfo.tone.border, lineWidth: 0.5))
                }
                HStack(alignment: .lastTextBaseline, spacing: 10) {
                    Text(heroMetric.value).font(.system(.largeTitle, design: .rounded).weight(.semibold).monospacedDigit()).tracking(-0.8).foregroundStyle(LunaColors.primaryText).lineLimit(1).minimumScaleFactor(0.65)
                    Spacer(minLength: 4)
                    Text(heroMetric.caption).font(.footnote).foregroundStyle(LunaColors.secondaryText).lineLimit(1)
                }
                VStack(spacing: 6) {
                    ProgressView(value: min(max(progressRatio, 0), 1))
                        .progressViewStyle(.linear)
                        .tint(LunaColors.accent)
                    HStack {
                        ForEach(0..<5, id: \.self) { idx in
                            Rectangle().fill(idx == 2 ? LunaColors.accent : LunaColors.tertiaryText.opacity(0.6)).frame(width: 1, height: idx == 2 ? 7 : 5)
                            if idx < 4 { Spacer() }
                        }
                    }
                }
                Rectangle().fill(LunaColors.separator).frame(height: 0.5)
                HStack(spacing: 0) {
                    footerStat(cacheMetric.label, cacheMetric.value, cacheMetric.tint)
                    Rectangle().fill(LunaColors.separator).frame(width: 0.5, height: 32).padding(.horizontal, 12)
                    footerStat(thirdMetric.label, thirdMetric.value, thirdMetric.tint)
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(LunaColors.tertiaryText)
                }
            }.padding(20).lunaCardSurface(cornerRadius: 22)
        }.buttonStyle(LunaTactileButtonStyle(scale: 0.985)).task { await usageStore.refreshIfNeeded() }
    }

    private func footerStat(_ label: String, _ value: String, _ tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.caption).foregroundStyle(LunaColors.secondaryText)
            Text(value).font(.system(.subheadline, design: .monospaced).weight(.semibold)).foregroundStyle(tint).lineLimit(1)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct QuotaBarView: View {
    let usedPercent, remainingPercent: Double; var height: CGFloat = 8
    var body: some View {
        let clamped = max(0, min(1, usedPercent / 100.0))
        Gauge(value: clamped, in: 0...1) {
            EmptyView()
        }
        .gaugeStyle(.linearCapacity)
        .tint(LunaUsageFormat.remainingColor(for: remainingPercent))
        .labelsHidden()
        .frame(height: max(height, 8))
    }
}

// MARK: - 用量详情页

struct LunaTokenUsageDetailView: View {
    private enum PeriodTab: String, CaseIterable, Identifiable { case today = "今日", last7Days = "近 7 天", month = "本月"; var id: String { rawValue } }
    private enum RankingScope: String, CaseIterable, Identifiable { case today = "今日", week = "近 7 天"; var id: String { rawValue } }
    private struct RankRowData: Identifiable { let id, title, trailingValue, subtext: String; let ratio: Double }

    private var usageStore = LunaTokenUsageStore.shared, maus = LunaMausBotStore.shared
    @State private var selectedPeriod: PeriodTab = .today; @State private var rankingScope: RankingScope = .today

    private var usage: LunaUsageResponse? { usageStore.displayedUsage }
    private var currentPeriodStats: LunaUsagePeriodStats {
        guard let s = usage?.summary else { return .empty }
        switch selectedPeriod { case .today: return s.today; case .last7Days: return s.last7Days; case .month: return s.month }
    }

    private func buildRankRows<T>(_ items: [T], id: (T) -> String, title: (T) -> String, today: (T) -> Int64, week: (T) -> Int64, turns: (T) -> Int, todaySub: (T) -> String) -> [RankRowData] {
        let sorted = items.sorted {
            let l = rankingScope == .today ? today($0) : week($0), r = rankingScope == .today ? today($1) : week($1)
            return l != r ? l > r : turns($0) > turns($1)
        }
        let maxT = max(Int64(1), sorted.map { rankingScope == .today ? today($0) : week($0) }.max() ?? 1)
        return sorted.map { item in
            let t = rankingScope == .today ? today(item) : week(item)
            let sub = rankingScope == .today ? todaySub(item) : "今日 \(LunaUsageFormat.tokens(today(item)))（\(turns(item)) 轮）"
            return RankRowData(id: id(item), title: title(item), trailingValue: LunaUsageFormat.tokens(t), subtext: sub, ratio: Double(t) / Double(maxT))
        }
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                if !maus.isConfigured {
                    LunaNoticeBanner(title: "尚未连接主服务", message: "请先完成电脑端配对或配置主服务地址与密钥，再查看 Luna Agent Token 用量与官方额度。", tone: .warning)
                } else if let err = usageStore.lastError, usage == nil {
                    VStack(alignment: .leading, spacing: 12) {
                        LunaNoticeBanner(title: "暂未获取到 Token 用量", message: err, tone: .warning)
                        Button { Task { await usageStore.refresh(force: true) } } label: { Label("重新拉取", systemImage: "arrow.clockwise").font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity).padding(.vertical, 8) }
                            .buttonStyle(.borderedProminent).tint(LunaColors.accent)
                    }.padding(14).background(LunaColors.secondaryBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                } else if usageStore.isLoading && usage == nil {
                    VStack(spacing: 10) { ProgressView(); Text("正在加载 Luna Agent Token 用量…").font(.footnote).foregroundStyle(LunaColors.secondaryText) }
                        .frame(maxWidth: .infinity).padding(.vertical, 48).background(LunaColors.secondaryBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                } else if let usage {
                    if usageStore.nodeSnapshots.count > 1 {
                        nodeFilterCapsules
                    }
                    if let err = usageStore.lastError, !err.isEmpty { LunaNoticeBanner(title: "最新刷新未成功（当前展示上次数据）", message: err, tone: .warning) }
                    if let primary = usage.primaryModel { primaryModelSection(primary) }
                    summarySection
                    if usageStore.nodeSnapshots.count > 1 && usageStore.selectedNodeFilterId == nil {
                        perNodeBreakdownSection
                    }
                    rankingSection
                    VStack(alignment: .center, spacing: 3) {
                        if !usage.generatedAt.isEmpty { Text("统计时间：\(LunaTokenFormatter.localDateTimeDisplay(from: usage.generatedAt))").font(.caption2).foregroundStyle(LunaColors.secondaryText) }
                        if let scope = usage.scopeNote?.trimmingCharacters(in: .whitespacesAndNewlines), !scope.isEmpty {
                            Text(scope).font(.caption2).foregroundStyle(LunaColors.secondaryText.opacity(0.85))
                        }
                        Text("下拉页面可向服务端强制刷新最新官方额度").font(.caption2).foregroundStyle(LunaColors.secondaryText.opacity(0.8))
                    }.frame(maxWidth: .infinity).padding(.vertical, 6)
                } else {
                    LunaEmptyStateCard(icon: "chart.bar.xaxis", title: "暂无用量数据", tint: LunaColors.secondaryText, actionTitle: "立即拉取") { Task { await usageStore.refresh(force: true) } }
                }
            }.padding(16).lunaReadableWidth(960)
        }
        .background(LunaColors.groupedBackground.ignoresSafeArea()).navigationTitle("Token 用量").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { Task { await usageStore.refresh(force: true) } } label: { if usageStore.isLoading { ProgressView().controlSize(.small) } else { Image(systemName: "arrow.clockwise") } }
                    .disabled(usageStore.isLoading).accessibilityLabel("强制刷新 Token 用量")
            }
        }
        .refreshable { await usageStore.refresh(force: true) }.task { await usageStore.refreshIfNeeded() }
    }

    private func infoBox(_ text: String, cornerRadius: CGFloat = 11) -> some View {
        Text(text).font(.footnote).foregroundStyle(LunaColors.secondaryText).padding(11).frame(maxWidth: .infinity, alignment: .leading)
            .background(LunaColors.background, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }

    private var nodeFilterCapsules: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                nodeFilterPill(title: "全部设备（\(usageStore.nodeSnapshots.count)）", isSelected: usageStore.selectedNodeFilterId == nil, isOffline: false) {
                    usageStore.selectedNodeFilterId = nil
                }
                ForEach(usageStore.nodeSnapshots) { snap in
                    nodeFilterPill(
                        title: snap.nodeName,
                        isSelected: usageStore.selectedNodeFilterId == snap.nodeId,
                        isOffline: snap.isOfflineSnapshot
                    ) {
                        usageStore.selectedNodeFilterId = snap.nodeId
                    }
                }
            }
        }
    }

    private func nodeFilterPill(title: String, isSelected: Bool, isOffline: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if isOffline {
                    Circle().fill(LunaColors.secondaryText.opacity(0.45)).frame(width: 6, height: 6)
                }
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(isSelected ? .white : LunaColors.primaryText)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(isSelected ? LunaColors.accent : LunaColors.secondaryBackground, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private var perNodeBreakdownSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("按主机分布").font(.headline).foregroundStyle(LunaColors.primaryText)
            ForEach(usageStore.nodeSnapshots) { snap in
                HStack(spacing: 10) {
                    Circle()
                        .fill(snap.isOfflineSnapshot ? LunaColors.secondaryText.opacity(0.45) : LunaColors.success)
                        .frame(width: 7, height: 7)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(snap.nodeName).font(.subheadline.weight(.medium)).foregroundStyle(LunaColors.primaryText).lineLimit(1)
                        Text(snap.statusCaption).font(.caption2).foregroundStyle(LunaColors.secondaryText)
                    }
                    Spacer(minLength: 6)
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(LunaUsageFormat.tokens(snap.response.summary.today.resolvedNetTotalTokens))
                            .font(.system(.subheadline, design: .monospaced).weight(.semibold))
                            .foregroundStyle(LunaColors.primaryText)
                        let cacheText = snap.response.summary.today.cacheHitRate.map { " · 缓存 \(LunaUsageFormat.percent($0))" } ?? ""
                        Text("今日 \(snap.response.summary.today.turns) 轮\(cacheText)")
                            .font(.caption2).foregroundStyle(LunaColors.secondaryText)
                    }
                }
                .padding(.vertical, 4)
            }
        }
        .padding(14)
        .background(LunaColors.secondaryBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func primaryModelSection(_ primary: LunaUsagePrimaryModel) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: primary.isOfficial ? "checkmark.seal.fill" : "cpu.fill").font(.title3.weight(.semibold)).foregroundStyle(.white).frame(width: 38, height: 38)
                    .background(LinearGradient(colors: primary.isOfficial ? [.teal, .indigo] : [.gray, .secondary], startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(primary.displayModelName).font(.headline).foregroundStyle(LunaColors.primaryText).lineLimit(1)
                        LunaStatusBadge(text: primary.isOfficial ? "官方方案" : "非官方通道", tone: primary.isOfficial ? .accent : .neutral)
                    }
                    Text(primary.displayProviderName).font(.caption).foregroundStyle(LunaColors.secondaryText).lineLimit(1)
                }
                Spacer(minLength: 4)
            }
            if primary.isOfficial {
                if let scheme = primary.officialScheme { officialSchemeContent(scheme) } else { infoBox("服务端暂未返回该官方渠道的额度方案详情。", cornerRadius: 10) }
            } else {
                infoBox("当前主力模型走非官方通道（\(primary.displayProviderName)），下方按 Luna Agent 实际调用统计展示 Token 与估算费用。", cornerRadius: 10)
            }
        }
        .padding(14).background(LunaColors.secondaryBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(primary.isOfficial ? LunaColors.accent.opacity(0.28) : LunaColors.separator.opacity(0.45), lineWidth: primary.isOfficial ? 1.2 : 0.75))
    }

    @ViewBuilder private func officialSchemeContent(_ scheme: LunaUsageOfficialScheme) -> some View {
        if !scheme.account.isEmpty || !scheme.plan.isEmpty || !scheme.status.isEmpty {
            HStack(spacing: 8) {
                if !scheme.account.isEmpty { metaPill("person.crop.circle", scheme.account) }
                if !scheme.plan.isEmpty { metaPill("crown", "方案：\(scheme.plan)") }
                if !scheme.status.isEmpty && scheme.status.lowercased() != "ok" { metaPill("exclamationmark.triangle", scheme.status) }
                Spacer(minLength: 0)
            }
        }
        if !scheme.supported {
            let note = scheme.note.trimmingCharacters(in: .whitespacesAndNewlines)
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "info.circle.fill").font(.subheadline).foregroundStyle(LunaColors.secondaryText)
                Text(note.isEmpty ? "当前官方渠道暂不支持直接查询剩余额度。" : note).font(.footnote).foregroundStyle(LunaColors.secondaryText).fixedSize(horizontal: false, vertical: true)
            }.padding(11).frame(maxWidth: .infinity, alignment: .leading).background(LunaColors.background, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        } else {
            let hasWindows = !scheme.windows.isEmpty, hasBalance = scheme.balance?.formattedDisplay != nil
            if scheme.isSubscriptionWindows || hasWindows {
                if hasWindows { VStack(spacing: 10) { ForEach(scheme.windows, content: officialWindowRow) } }
                else { infoBox(scheme.note.isEmpty ? "暂无官方订阅周期窗口数据。" : scheme.note) }
            }
            if (scheme.isBalanceKind || (!scheme.isSubscriptionWindows && !hasWindows)) || hasBalance {
                if let bal = scheme.balance?.formattedDisplay {
                    HStack(alignment: .center, spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("官方账户剩余余额").font(.caption).foregroundStyle(LunaColors.secondaryText)
                            Text(bal).font(.title2.weight(.bold).monospacedDigit()).foregroundStyle(LunaColors.success)
                        }
                        Spacer(minLength: 8)
                        if let cur = scheme.balance?.currency, !cur.isEmpty { LunaStatusBadge(text: cur.uppercased(), tone: .success) }
                    }.padding(12).background(LunaColors.background, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                } else if scheme.isBalanceKind { infoBox(scheme.note.isEmpty ? "暂未获取到官方余额数据。" : scheme.note) }
            }
            if !hasWindows && !hasBalance && !scheme.isSubscriptionWindows && !scheme.isBalanceKind { infoBox(scheme.note.isEmpty ? "暂无可展示的官方额度明细。" : scheme.note) }
            let trimmedNote = scheme.note.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedNote.isEmpty && (hasWindows || hasBalance) { Label(trimmedNote, systemImage: "info.circle").font(.caption).foregroundStyle(LunaColors.secondaryText).fixedSize(horizontal: false, vertical: true) }
        }
    }

    private func officialWindowRow(_ w: LunaUsageQuotaWindow) -> some View {
        let used = w.resolvedUsedPercent, rem = w.resolvedRemainingPercent
        return VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(w.localizedName).font(.subheadline.weight(.semibold)).foregroundStyle(LunaColors.primaryText); Spacer(minLength: 4)
                if let used, let rem {
                    Text("已用 \(LunaUsageFormat.percent(used))").font(.caption.monospacedDigit()).foregroundStyle(LunaColors.secondaryText)
                    Text("·").font(.caption).foregroundStyle(LunaColors.secondaryText)
                    Text("剩余 \(LunaUsageFormat.percent(rem))").font(.subheadline.weight(.bold).monospacedDigit()).foregroundStyle(LunaUsageFormat.remainingColor(for: rem))
                } else { Text("无百分比数据").font(.caption).foregroundStyle(LunaColors.secondaryText) }
            }
            if let used, let rem { QuotaBarView(usedPercent: used, remainingPercent: rem, height: 8) }
            if !w.resetsAt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                HStack(spacing: 4) { Image(systemName: "arrow.counterclockwise.clock").font(.caption2); Text("重置时间：\(LunaUsageFormat.resetDateDisplay(w.resetsAt))").font(.caption2.monospacedDigit()) }.foregroundStyle(LunaColors.secondaryText)
            }
        }.padding(12).background(LunaColors.background, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func metaPill(_ icon: String, _ text: String) -> some View {
        HStack(spacing: 4) { Image(systemName: icon).font(.caption2); Text(text).font(.caption2.weight(.medium)).lineLimit(1) }
            .foregroundStyle(LunaColors.secondaryText).padding(.horizontal, 8).padding(.vertical, 4).background(LunaColors.background, in: Capsule())
    }

    private var summarySection: some View {
        let stats = currentPeriodStats
        let hideCost = usage?.shouldHideEstimatedCost ?? false
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("用量总览").font(.headline).foregroundStyle(LunaColors.primaryText)
                Spacer()
                if hideCost {
                    if let rate = stats.cacheHitRate {
                        Text("缓存省流 \(LunaUsageFormat.percent(rate))").font(.caption.weight(.semibold).monospacedDigit()).foregroundStyle(LunaColors.success)
                    }
                } else {
                    Text(LunaUsageFormat.usd(stats.costUsd)).font(.subheadline.weight(.bold).monospacedDigit()).foregroundStyle(LunaColors.accent)
                }
            }
            Picker("统计周期", selection: $selectedPeriod) { ForEach(PeriodTab.allCases) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented)
            HStack(alignment: .lastTextBaseline, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("有效净消耗").font(.caption).foregroundStyle(LunaColors.secondaryText)
                    Text(LunaUsageFormat.tokens(stats.resolvedNetTotalTokens)).font(.system(.title, design: .rounded).weight(.bold).monospacedDigit()).foregroundStyle(LunaColors.primaryText)
                    if stats.cachedInputTokens > 0 {
                        Text("含缓存总计 \(LunaUsageFormat.tokens(stats.totalTokens))").font(.caption2.monospacedDigit()).foregroundStyle(LunaColors.secondaryText)
                    }
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 2) { Text("对话轮次").font(.caption).foregroundStyle(LunaColors.secondaryText); Text("\(stats.turns) 轮").font(.title3.weight(.bold).monospacedDigit()).foregroundStyle(LunaColors.accent) }
            }.padding(12).background(LunaColors.background, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            HStack(spacing: 8) {
                detailMetricTile("净输入", LunaUsageFormat.tokens(stats.resolvedNetInputTokens), sub: nil)
                detailMetricTile("输出", LunaUsageFormat.tokens(stats.outputTokens), sub: nil)
                detailMetricTile("缓存省流", LunaUsageFormat.tokens(stats.cachedInputTokens), sub: stats.cacheHitRate.map { "命中 \(LunaUsageFormat.percent($0))" })
            }
        }.padding(14).background(LunaColors.secondaryBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func detailMetricTile(_ label: String, _ value: String, sub: String?) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.caption2).foregroundStyle(LunaColors.secondaryText)
            Text(value).font(.subheadline.weight(.bold).monospacedDigit()).foregroundStyle(LunaColors.primaryText).lineLimit(1).minimumScaleFactor(0.8)
            if let sub { Text(sub).font(.caption2.weight(.medium).monospacedDigit()).foregroundStyle(LunaColors.success).lineLimit(1) }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 10).padding(.vertical, 9).background(LunaColors.background, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private var rankingSection: some View {
        let hideCost = usage?.shouldHideEstimatedCost ?? false
        let botRows = buildRankRows(usage?.byBot ?? [], id: \.id, title: \.displayName, today: \.resolvedTodayTokens, week: \.resolvedWeekTokens, turns: \.todayTurns) {
            hideCost
                ? "今日 \($0.todayTurns) 轮 · 近 7 天 \(LunaUsageFormat.tokens($0.resolvedWeekTokens))"
                : "今日 \($0.todayTurns) 轮 · \(LunaUsageFormat.usd($0.costUsdToday))"
        }
        let modelRows = buildRankRows(usage?.byModel ?? [], id: \.id, title: { $0.model.isEmpty ? "未知模型" : $0.model }, today: \.resolvedTodayTokens, week: \.resolvedWeekTokens, turns: \.todayTurns) { "今日 \($0.todayTurns) 轮 · 近 7 天 \(LunaUsageFormat.tokens($0.resolvedWeekTokens))" }
        return VStack(alignment: .leading, spacing: 14) {
            HStack { Text("消耗排行").font(.headline).foregroundStyle(LunaColors.primaryText); Spacer(); Picker("排行周期", selection: $rankingScope) { ForEach(RankingScope.allCases) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented).frame(width: 148) }
            rankingGroupCard("按助手", "person.2.fill", "暂无各助手消耗记录", LunaColors.accent, botRows)
            rankingGroupCard("按模型", "cpu", "暂无各模型消耗记录", .teal, modelRows)
        }.padding(14).background(LunaColors.secondaryBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func rankingGroupCard(_ title: String, _ icon: String, _ emptyText: String, _ barColor: Color, _ rows: [RankRowData]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack { Label(title, systemImage: icon).font(.subheadline.weight(.semibold)).foregroundStyle(LunaColors.primaryText); Spacer(); Text("\(rows.count) 个").font(.caption).foregroundStyle(LunaColors.secondaryText) }
            if rows.isEmpty { Text(emptyText).font(.caption).foregroundStyle(LunaColors.secondaryText).padding(.vertical, 6) }
            else {
                ForEach(rows) { row in
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(row.title).font(.subheadline.weight(.medium)).foregroundStyle(LunaColors.primaryText).lineLimit(1); Spacer(minLength: 6)
                            Text(row.trailingValue).font(.subheadline.weight(.bold).monospacedDigit()).foregroundStyle(LunaColors.primaryText)
                        }
                        ProgressView(value: min(1, max(0, row.ratio)))
                            .progressViewStyle(.linear)
                            .tint(barColor.opacity(0.88))
                        Text(row.subtext).font(.caption2.monospacedDigit()).foregroundStyle(LunaColors.secondaryText)
                    }
                }
            }
        }.padding(12).background(LunaColors.background, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}
