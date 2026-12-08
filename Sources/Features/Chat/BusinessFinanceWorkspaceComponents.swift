import SwiftUI

// MARK: - 经营查数舱筛选模型、快捷动作、顶栏、空态与金额亮点卡

enum LunaFinanceDateRange: String, CaseIterable, Identifiable {
    case today = "今日", thisWeek = "本周", thisMonth = "本月"
    var id: String { rawValue }
}

struct LunaFinanceFilterState: Equatable {
    var dateRange: LunaFinanceDateRange? = .today
    var customer: String = ""
    var product: String = ""

    var trimmedCustomer: String { customer.trimmingCharacters(in: .whitespacesAndNewlines) }
    var trimmedProduct: String { product.trimmingCharacters(in: .whitespacesAndNewlines) }
    var hasCustomInput: Bool { !trimmedCustomer.isEmpty || !trimmedProduct.isEmpty }
    var summaryText: String {
        let parts = [dateRange?.rawValue, trimmedCustomer.isEmpty ? nil : "客户：\(trimmedCustomer)", trimmedProduct.isEmpty ? nil : "商品：\(trimmedProduct)"].compactMap { $0 }
        return parts.isEmpty ? "全部范围" : parts.joined(separator: " · ")
    }

    func buildQueryCommand() -> String {
        let period = dateRange?.rawValue ?? "近期"
        switch (!trimmedCustomer.isEmpty, !trimmedProduct.isEmpty) {
        case (true, true): return "请帮我查一下\(period)客户「\(trimmedCustomer)」关于商品「\(trimmedProduct)」的开单明细、进货价、销售价、毛利与回款情况，先给关键金额汇总再列清晰表格。"
        case (true, false): return "请帮我查一下\(period)客户「\(trimmedCustomer)」的全部开单记录、成交总额、毛利与待认款明细，先给核心数字再列清晰表格。"
        case (false, true): return "请帮我查一下\(period)商品「\(trimmedProduct)」的近期进货价、销售价、销量与毛利率对比，先给关键数字再列清晰表格。"
        case (false, false): return "请帮我查一下\(period)经营开单汇总、总销售额、毛利与待认款流水，先给关键金额数字再列清晰表格。"
        }
    }

    func buildQuickActionCommand(action: LunaFinanceQuickAction) -> String {
        let period = dateRange?.rawValue ?? "近期"
        let hasC = !trimmedCustomer.isEmpty, hasP = !trimmedProduct.isEmpty
        switch action {
        case .todayOrders: return hasC ? "请查今日客户「\(trimmedCustomer)」的开单明细、金额与回款状态，列出关键金额和表格。" : "请查今日全部开单明细、总销售额、单数与回款状态，先给关键金额汇总再列清晰表格。"
        case .pendingReceipts: return hasC ? "请查客户「\(trimmedCustomer)」当前的待认款流水与未核销应收金额，列出明细表格。" : "请查当前所有待认款流水与未核销回款明细，汇总待认款总额并列清晰表格。"
        case .customerHistory: return hasC ? "请查客户「\(trimmedCustomer)」的历史采购记录、累计成交额、常买商品与回款习惯，给关键汇总和明细表。" : "请查\(period)成交额靠前的重点客户历史开单与复购汇总，给关键金额和明细表。"
        case .buySellPrice: return hasP ? "请查商品「\(trimmedProduct)」近期进货价、销售价、价差与毛利率对比，列清晰表格。" : "请查\(period)高频交易商品的进货价、销售价与毛利率对比汇总，列清晰表格。"
        case .recentMargin:
            if hasC || hasP {
                let target = [hasC ? "客户「\(trimmedCustomer)」" : nil, hasP ? "商品「\(trimmedProduct)」" : nil].compactMap { $0 }.joined(separator: "、")
                return "请查\(period)\(target)的销售额、成本、毛利额与毛利率汇总，列清晰表格。"
            }
            return "请查\(period)整体销售额、成本、毛利额与毛利率变化趋势，先给核心金额再列清晰表格。"
        case .reconciliationSummary: return hasC ? "请为客户「\(trimmedCustomer)」生成\(period)对账汇总：开单总额、已回款、待认款与未收余额，列清晰表格。" : "请生成\(period)经营对账汇总：总开单额、已收款、待认款、应收余额与异常项，列清晰表格。"
        }
    }
}

enum LunaFinanceQuickAction: String, CaseIterable, Identifiable {
    case todayOrders = "查今日开单", pendingReceipts = "查待认款流水", customerHistory = "查客户历史"
    case buySellPrice = "查进销价", recentMargin = "查近期毛利", reconciliationSummary = "对账汇总"

    var id: String { rawValue }
    var symbolName: String {
        switch self {
        case .todayOrders: return "doc.text.magnifyingglass"
        case .pendingReceipts: return "yensign.arrow.circlepath"
        case .customerHistory: return "person.text.rectangle"
        case .buySellPrice: return "tag"
        case .recentMargin: return "chart.line.uptrend.xyaxis"
        case .reconciliationSummary: return "list.bullet.clipboard"
        }
    }
}

struct LunaFinanceFilterHeaderBar: View {
    @Binding var filter: LunaFinanceFilterState
    @Binding var isCollapsed: Bool
    let isBusy: Bool
    let onQuery: () -> Void
    private let financeTint = LunaChatWorkspaceMode.businessFinance.accentColor

    var body: some View {
        VStack(spacing: 0) {
            if isCollapsed {
                HStack(spacing: 8) {
                    Button { LunaHaptics.selection(); withAnimation(.easeInOut(duration: 0.18)) { isCollapsed = false } } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "line.3.horizontal.decrease.circle.fill").font(.system(size: 12, weight: .semibold)).foregroundStyle(financeTint)
                            Text(filter.summaryText).font(.caption.weight(.medium)).foregroundStyle(LunaColors.primaryText).lineLimit(1)
                            Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold)).foregroundStyle(LunaColors.tertiaryText)
                        }
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(LunaColors.surfaceElevated, in: Capsule())
                        .overlay(Capsule().strokeBorder(LunaColors.separator, lineWidth: 0.5))
                    }.buttonStyle(.plain)
                    Spacer(minLength: 4)
                    queryButton(compact: true)
                }
                .padding(.horizontal, 14).padding(.vertical, 7)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 6) {
                        ForEach(LunaFinanceDateRange.allCases) { range in
                            let selected = filter.dateRange == range
                            Button { LunaHaptics.selection(); filter.dateRange = selected ? nil : range } label: {
                                Text(range.rawValue).font(.caption.weight(selected ? .semibold : .medium))
                                    .foregroundStyle(selected ? .white : LunaColors.secondaryText)
                                    .padding(.horizontal, 10).padding(.vertical, 5)
                                    .background(selected ? financeTint : LunaColors.surfaceElevated, in: Capsule())
                                    .overlay(Capsule().strokeBorder(selected ? financeTint : LunaColors.separator, lineWidth: 0.5))
                            }.buttonStyle(.plain)
                        }
                        Spacer(minLength: 4)
                        queryButton(compact: false)
                        Button { LunaHaptics.selection(); withAnimation(.easeInOut(duration: 0.18)) { isCollapsed = true } } label: {
                            Image(systemName: "chevron.up").font(.system(size: 11, weight: .semibold)).foregroundStyle(LunaColors.tertiaryText)
                                .frame(width: 26, height: 26).background(LunaColors.surfaceElevated, in: Circle())
                        }.buttonStyle(.plain).accessibilityLabel("收起快捷筛选条")
                    }
                    HStack(spacing: 8) {
                        compactField(icon: "person", placeholder: "客户名（可选）", text: $filter.customer)
                        compactField(icon: "shippingbox", placeholder: "商品名（可选）", text: $filter.product)
                    }
                }
                .padding(.horizontal, 14).padding(.vertical, 9)
            }
            Divider().overlay(LunaColors.separator.opacity(0.6))
        }
        .background(LunaColors.surfacePrimary.opacity(0.94))
    }

    private func queryButton(compact: Bool) -> some View {
        Button { LunaHaptics.light(); onQuery() } label: {
            HStack(spacing: 4) {
                Image(systemName: "magnifyingglass").font(.system(size: 11, weight: .bold))
                Text(compact ? "查询" : "一键查询").font(.caption.weight(.semibold))
            }
            .foregroundStyle(.white).padding(.horizontal, compact ? 10 : 12).padding(.vertical, 5.5)
            .background(isBusy ? financeTint.opacity(0.45) : financeTint, in: Capsule())
        }.buttonStyle(.plain).disabled(isBusy)
    }

    private func compactField(icon: String, placeholder: String, text: Binding<String>) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon).font(.system(size: 11, weight: .medium)).foregroundStyle(LunaColors.tertiaryText)
            TextField(placeholder, text: text).font(.caption).foregroundStyle(LunaColors.primaryText).textFieldStyle(.plain)
                .submitLabel(.search).onSubmit { if !isBusy { onQuery() } }
            if !text.wrappedValue.isEmpty {
                Button { text.wrappedValue = "" } label: { Image(systemName: "xmark.circle.fill").font(.system(size: 12)).foregroundStyle(LunaColors.tertiaryText) }.buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(LunaColors.surfaceElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(LunaColors.separator.opacity(0.8), lineWidth: 0.5))
    }
}

struct LunaFinanceComposerAccessoryBar: View {
    let filter: LunaFinanceFilterState
    let isBusy: Bool
    let onSendCommand: (String) -> Void
    private let financeTint = LunaChatWorkspaceMode.businessFinance.accentColor

    var body: some View {
        LunaWorkspaceAccessoryScroll {
            ForEach(LunaFinanceQuickAction.allCases) { action in
                LunaWorkspaceChipButton(title: action.rawValue, symbol: action.symbolName, iconTint: financeTint, isDisabled: isBusy) {
                    onSendCommand(filter.buildQuickActionCommand(action: action))
                }
            }
        }
    }
}

struct LunaFinanceEmptyCard: View {
    let botName: String
    let onQuickPrompt: (String) -> Void
    private let financeTint = LunaChatWorkspaceMode.businessFinance.accentColor
    private let starters: [(title: String, subtitle: String, icon: String, prompt: String)] = [
        ("查今日开单与回款", "汇总今天开单笔数、成交额与已收款", "doc.text.magnifyingglass", "请查今日全部开单明细、总销售额、单数与回款状态，先给关键金额汇总再列清晰表格。"),
        ("查待认款流水", "一眼看清还没核销的收款流水", "yensign.arrow.circlepath", "请查当前所有待认款流水与未核销回款明细，汇总待认款总额并列清晰表格。"),
        ("查本周毛利与对账", "看销售额、成本、毛利率与应收余额", "chart.line.uptrend.xyaxis", "请生成本周经营毛利与对账汇总：总销售额、成本、毛利额、毛利率与待认款总额，列清晰表格。")
    ]

    var body: some View {
        LunaWorkspaceEmptyShell(mode: .businessFinance, title: "\(botName) · 经营查数舱", subtitle: "选好顶部客户/商品/日期直接查，或点下方常用查询") {
            VStack(spacing: 8) {
                ForEach(starters, id: \.title) { item in
                    Button { LunaHaptics.light(); onQuickPrompt(item.prompt) } label: {
                        HStack(spacing: 10) {
                            Image(systemName: item.icon).font(.system(size: 13, weight: .semibold)).foregroundStyle(financeTint)
                                .frame(width: 28, height: 28).background(financeTint.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.title).font(.subheadline.weight(.medium)).foregroundStyle(LunaColors.primaryText)
                                Text(item.subtitle).font(.caption2).foregroundStyle(LunaColors.secondaryText)
                            }
                            Spacer()
                            Image(systemName: "arrow.up.right").font(.caption.weight(.semibold)).foregroundStyle(LunaColors.tertiaryText)
                        }
                        .padding(.horizontal, 12).padding(.vertical, 10)
                        .background(LunaColors.surfacePrimary, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(LunaColors.separator.opacity(0.7), lineWidth: 0.5))
                    }.buttonStyle(.plain)
                }
            }
        }
    }
}

struct LunaFinanceMetricItem: Identifiable, Equatable {
    enum Tone: Equatable { case positive, warning, neutral }
    let id: String, label: String, value: String, tone: Tone
}

struct LunaFinanceReplySummary: Equatable {
    let metrics: [LunaFinanceMetricItem]
    let hasTable: Bool
    var shouldDisplay: Bool { !metrics.isEmpty }
}

enum LunaFinanceReplyParser {
    private static let metricRules: [([String], String, LunaFinanceMetricItem.Tone)] = [
        (["总销售额", "销售总额", "销售额", "开单总额", "成交总额", "成交额", "总营收", "营收", "总金额", "合计金额", "合计"], "销售/开单额", .positive),
        (["毛利额", "总毛利", "净利润", "毛利"], "毛利额", .positive),
        (["毛利率", "利润率"], "毛利率", .positive),
        (["待认款", "未认款", "应收余额", "待收款", "未收金额", "欠款"], "待认款/应收", .warning),
        (["已回款", "已收款", "实收金额", "回款金额", "回款"], "已回款", .positive),
        (["进货价", "采购价", "成本价", "进价"], "进货价", .neutral),
        (["销售价", "售价", "成交单价", "单价"], "销售价", .neutral),
        (["开单数", "订单数", "总单数", "成交笔数"], "订单笔数", .neutral)
    ]
    private final class CacheEntry: NSObject { let summary: LunaFinanceReplySummary?; init(_ s: LunaFinanceReplySummary?) { summary = s } }
    private static let cache: NSCache<NSString, CacheEntry> = { let c = NSCache<NSString, CacheEntry>(); c.countLimit = 200; LunaCacheRegistry.shared.register(id: "chat.businessFinance", cache: c); return c }()
    private static let valueRegex = try? NSRegularExpression(pattern: #"(?:[¥￥]\s*[+-]?\d[\d,]*(?:\.\d{1,2})?\s*(?:万|亿)?(?:元)?|[+-]?\d[\d,]*(?:\.\d{1,2})?\s*(?:万元|亿元|元|%|单|笔))"#)
    private static let currencyRegex = try? NSRegularExpression(pattern: #"[¥￥]\s*[+-]?\d[\d,]*(?:\.\d{1,2})?\s*(?:万|亿)?(?:元)?"#)

    static func parse(text: String) -> LunaFinanceReplySummary? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 8, let valueRegex else { return nil }
        let cacheKey = "\(trimmed.count)|\(trimmed.hashValue)" as NSString
        if let hit = cache.object(forKey: cacheKey) { return hit.summary }
        let hasTable = trimmed.contains("\n|") && trimmed.contains("|---")
        var found: [LunaFinanceMetricItem] = [], usedLabels = Set<String>()

        for rawLine in trimmed.components(separatedBy: .newlines) {
            let line = rawLine.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "`", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty || line.hasPrefix("|---") || line.hasPrefix("| ---") { continue }
            let nsLine = line as NSString
            let matches = valueRegex.matches(in: line, range: NSRange(location: 0, length: nsLine.length))
            guard !matches.isEmpty else { continue }
            for (patterns, defLabel, tone) in metricRules where !usedLabels.contains(defLabel) {
                guard let kw = patterns.first(where: { line.contains($0) }), let kwRange = line.range(of: kw) else { continue }
                let offset = line.distance(from: line.startIndex, to: kwRange.upperBound)
                if let chosen = matches.first(where: { $0.range.location >= max(0, offset - 2) }) ?? matches.first {
                    let val = nsLine.substring(with: chosen.range).trimmingCharacters(in: .whitespaces)
                    if !val.isEmpty {
                        usedLabels.insert(defLabel)
                        found.append(LunaFinanceMetricItem(id: "\(defLabel)-\(val)", label: kw, value: val, tone: tone))
                        break
                    }
                }
            }
            if found.count >= 4 { break }
        }

        if found.isEmpty, let currencyRegex {
            let nsText = trimmed as NSString
            var seen = Set<String>()
            for (idx, m) in currencyRegex.matches(in: trimmed, range: NSRange(location: 0, length: nsText.length)).enumerated() {
                let val = nsText.substring(with: m.range).trimmingCharacters(in: .whitespaces)
                if seen.insert(val).inserted {
                    found.append(LunaFinanceMetricItem(id: "amt-\(idx)-\(val)", label: "关键金额 \(seen.count)", value: val, tone: .positive))
                }
                if found.count >= 3 { break }
            }
        }
        let result = found.isEmpty ? nil : LunaFinanceReplySummary(metrics: found, hasTable: hasTable)
        cache.setObject(CacheEntry(result), forKey: cacheKey)
        return result
    }
}

struct LunaFinanceHighlightCard: View {
    let summary: LunaFinanceReplySummary
    private let financeTint = LunaChatWorkspaceMode.businessFinance.accentColor

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "chart.bar.fill").font(.system(size: 11, weight: .semibold)).foregroundStyle(financeTint)
                Text("财务关键数字").font(.caption.weight(.semibold)).foregroundStyle(LunaColors.secondaryText)
                Spacer()
                if summary.hasTable { Text("下方表格支持左右滑动或全屏查看").font(.caption2).foregroundStyle(LunaColors.tertiaryText) }
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(summary.metrics) { item in
                        let c = color(for: item.tone)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.label).font(.caption2.weight(.medium)).foregroundStyle(LunaColors.secondaryText).lineLimit(1)
                            Text(item.value).font(.system(size: 16, weight: .bold, design: .rounded)).monospacedDigit().foregroundStyle(c).lineLimit(1)
                        }
                        .padding(.horizontal, 12).padding(.vertical, 9).frame(minWidth: 104, alignment: .leading)
                        .background(LunaColors.surfacePrimary, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(c.opacity(0.28), lineWidth: 0.7))
                    }
                }
            }
        }
        .padding(11)
        .background(LunaColors.surfaceElevated.opacity(0.72), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(financeTint.opacity(0.24), lineWidth: 0.6))
    }

    private func color(for tone: LunaFinanceMetricItem.Tone) -> Color {
        switch tone { case .positive: financeTint; case .warning: .orange; case .neutral: LunaColors.primaryText }
    }
}
