import Charts
import SwiftUI

// MARK: - 苹果健康全指标历史波动详情页（Swift Charts 交互选点 + 60 天云端归档回查）

struct LunaHealthMetricDetailView: View {
    let kind: LunaHealthMetricKind

    @ObservedObject private var health = LunaHealthManager.shared
    @State private var selectedRange: LunaHealthTimeRange = .week
    @State private var referenceDate: Date = Calendar.current.startOfDay(for: Date())
    @State private var showDatePickerSheet = false
    @State private var series: LunaHealthMetricDetailSeries? = nil
    @State private var isLoading = true
    @State private var selectedChartDate: Date? = nil

    private var isViewingToday: Bool { Calendar.current.isDateInToday(referenceDate) }
    private var queryTaskKey: String { "\(selectedRange.rawValue)-\(LunaFormatters.ymd.string(from: referenceDate))" }
    private var selectedBucket: LunaHealthChartBucket? {
        guard let dt = selectedChartDate, let buckets = series?.buckets, !buckets.isEmpty else { return nil }
        return buckets.min { abs($0.date.timeIntervalSince(dt)) < abs($1.date.timeIntervalSince(dt)) }
    }

    private static let ymdZh = fmt("yyyy年M月d日"), ymdSlash = fmt("yyyy/M/d"), mdZh = fmt("M月d日")
    private static let mdHmZh = fmt("M月d日 HH:00"), ymdWeekday = fmt("yyyy年M月d日 EEEE"), mdWeekday = fmt("M月d日 EEEE"), hourSpan = fmt("HH:00 – HH:59")
    private static func fmt(_ f: String) -> DateFormatter { let df = DateFormatter(); df.locale = Locale(identifier: "zh_CN"); df.dateFormat = f; return df }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Picker("时间维度", selection: $selectedRange) {
                    ForEach(LunaHealthTimeRange.allCases) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented)
                periodSwitcherBar
                chartHeroCard
                if let s = series, s.hasData {
                    if kind == .sleep && selectedRange == .day && !s.sleepSegments.isEmpty { sleepStagesBreakdownCard(s) }
                    else { summaryStatsCard(s) }
                    historyListCard(s)
                }
                VStack(alignment: .leading, spacing: 6) {
                    Label("关于\(kind.shortTitle)", systemImage: kind.icon).font(.caption.weight(.semibold)).foregroundStyle(kind.tint)
                    Text(kind.friendlyExplanation).font(.caption).foregroundStyle(LunaColors.secondaryText).fixedSize(horizontal: false, vertical: true)
                }.frame(maxWidth: .infinity, alignment: .leading).paSectionCard()
            }
            .lunaReadableWidth(980).padding(16)
        }
        .background(LunaColors.background).navigationTitle(kind.title).navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { LunaHaptics.selection(); Task { await reloadData(refreshHealthFirst: true) } } label: { Image(systemName: "arrow.clockwise") }.accessibilityLabel("刷新数据")
            }
        }
        .task(id: queryTaskKey) { selectedChartDate = nil; await reloadData(refreshHealthFirst: false) }
        .sheet(isPresented: $showDatePickerSheet) {
            PADatePickerSheet(title: "查看历史日期", pickerLabel: "选择截止日期", hintText: "查看 60 天前的历史日期时，会自动从已连接的服务端拉取归档数据。", selection: $referenceDate, isPresented: $showDatePickerSheet)
        }
    }

    private var periodSwitcherBar: some View {
        HStack(spacing: 10) {
            Button { LunaHaptics.selection(); shiftPeriod(by: -1) } label: {
                Image(systemName: "chevron.left").font(.caption.weight(.semibold)).frame(width: 30, height: 30).background(LunaColors.secondaryBackground, in: Circle())
            }.buttonStyle(.plain).accessibilityLabel("上一周期")
            Spacer()
            Button { LunaHaptics.selection(); showDatePickerSheet = true } label: {
                HStack(spacing: 5) {
                    Text(periodHeaderText).font(.caption.weight(.semibold).monospacedDigit()).foregroundStyle(LunaColors.primaryText)
                    Image(systemName: "calendar").font(.caption2).foregroundStyle(kind.tint)
                }
            }.buttonStyle(.plain)
            Spacer()
            if !isViewingToday {
                Button("今天") { LunaHaptics.selection(); referenceDate = Calendar.current.startOfDay(for: Date()) }
                    .font(.caption2.weight(.semibold)).padding(.horizontal, 9).padding(.vertical, 5)
                    .background(kind.tint.opacity(0.14), in: Capsule()).foregroundStyle(kind.tint).buttonStyle(.plain)
            }
            Button { LunaHaptics.selection(); shiftPeriod(by: 1) } label: {
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).frame(width: 30, height: 30).background(LunaColors.secondaryBackground, in: Circle())
            }.buttonStyle(.plain).disabled(isViewingToday).opacity(isViewingToday ? 0.35 : 1.0).accessibilityLabel("下一周期")
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(LunaColors.secondaryBackground.opacity(0.7), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var periodHeaderText: String {
        let cal = Calendar.current, refDay = cal.startOfDay(for: referenceDate)
        if selectedRange == .day { let s = Self.ymdZh.string(from: refDay); return isViewingToday ? "今天 · \(s)" : s }
        let start = cal.date(byAdding: .day, value: selectedRange == .week ? -6 : -29, to: refDay) ?? refDay
        return "\(Self.ymdSlash.string(from: start)) – \(Self.ymdSlash.string(from: refDay))"
    }

    private func shiftPeriod(by step: Int) {
        let cal = Calendar.current
        if let next = cal.date(byAdding: .day, value: step * selectedRange.daysCount, to: referenceDate) {
            referenceDate = min(cal.startOfDay(for: next), cal.startOfDay(for: Date()))
        }
    }

    private var chartHeroCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            headerHeadlineView
            if isLoading && series == nil {
                HStack(spacing: 8) { ProgressView().controlSize(.small); Text("正在读取历史波动数据…").font(.caption).foregroundStyle(LunaColors.secondaryText) }
                    .frame(maxWidth: .infinity, minHeight: 220)
            } else if let s = series, s.hasData {
                chartContentView(for: s).frame(height: 230)
                HStack(spacing: 6) {
                    if let base = s.baselineValue, !(kind == .sleep && selectedRange == .day) {
                        HStack(spacing: 4) {
                            Rectangle().fill(kind.tint.opacity(0.65)).frame(width: 12, height: 1.5)
                            Text("个人基线 \(kind.formatCompactValue(base))\(kind == .sleep ? "" : " \(kind.unitText)")").font(.caption2.monospacedDigit()).foregroundStyle(LunaColors.secondaryText)
                        }
                    }
                    Spacer()
                    if s.isFromServerArchive { Text("已从服务端历史归档拉取").font(.caption2).foregroundStyle(LunaColors.accent) }
                    else if s.isFromLocalFallback { Text("展示本机缓存历史").font(.caption2).foregroundStyle(LunaColors.secondaryText) }
                    else if !(kind == .sleep && selectedRange == .day) { Text("左右滑动图表查看单点数值").font(.caption2).foregroundStyle(LunaColors.secondaryText) }
                }
            } else {
                VStack(spacing: 10) {
                    Image(systemName: kind.icon).font(.title2).foregroundStyle(kind.tint.opacity(0.75))
                    Text("这一时段还没有\(kind.shortTitle)记录").font(.subheadline.weight(.semibold)).foregroundStyle(LunaColors.primaryText)
                    Text("佩戴 Apple Watch 或携带手机日常活动后，苹果健康会自动同步到这里。").font(.caption).foregroundStyle(LunaColors.secondaryText).multilineTextAlignment(.center)
                    Button("重新读取数据") { Task { await reloadData(refreshHealthFirst: true) } }.font(.caption.weight(.semibold)).buttonStyle(.bordered).controlSize(.small)
                }.frame(maxWidth: .infinity, minHeight: 200).padding(.vertical, 10)
            }
        }.paSectionCard(padding: 16, radius: 18)
    }

    private var headerHeadlineView: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let b = selectedBucket {
                Text(kind == .heartRate ? "选中时段心率范围" : (selectedRange == .day ? "选中时段" : "选中日期")).font(.caption.weight(.semibold)).foregroundStyle(kind.tint)
                HStack(alignment: .lastTextBaseline, spacing: 5) {
                    Text(selectedBucketValueText(b)).font(.system(size: 32, weight: .bold, design: .rounded).monospacedDigit()).foregroundStyle(LunaColors.primaryText)
                    if kind != .sleep { Text(kind.unitText).font(.subheadline.weight(.medium)).foregroundStyle(LunaColors.secondaryText) }
                }
                Text((selectedRange == .day ? Self.mdHmZh : Self.ymdWeekday).string(from: b.date)).font(.caption2.monospacedDigit()).foregroundStyle(LunaColors.secondaryText)
            } else if let s = series, s.hasData {
                Text(kind == .sleep ? (selectedRange == .day ? "最近睡眠时长" : "日均睡眠时长") : (kind == .heartRate ? "范围" : (kind.isCumulative ? (selectedRange == .day ? "今日总计" : "日均") : "平均")))
                    .font(.caption.weight(.semibold)).foregroundStyle(LunaColors.secondaryText)
                HStack(alignment: .lastTextBaseline, spacing: 5) {
                    Text(overviewMainValueText(for: s)).font(.system(size: 34, weight: .bold, design: .rounded).monospacedDigit()).foregroundStyle(LunaColors.primaryText).lineLimit(1).minimumScaleFactor(0.75)
                    if kind != .sleep { Text(kind.unitText).font(.subheadline.weight(.medium)).foregroundStyle(LunaColors.secondaryText) }
                }
                Text(rangeDateSpanText(for: s)).font(.caption2.monospacedDigit()).foregroundStyle(LunaColors.secondaryText)
            } else {
                Text(kind.title).font(.caption.weight(.semibold)).foregroundStyle(LunaColors.secondaryText)
                Text("--").font(.system(size: 34, weight: .bold, design: .rounded).monospacedDigit()).foregroundStyle(LunaColors.secondaryText)
                Text(selectedRange.subtitle).font(.caption2).foregroundStyle(LunaColors.secondaryText)
            }
        }
    }

    @ViewBuilder
    private func chartContentView(for s: LunaHealthMetricDetailSeries) -> some View {
        if kind.chartStyle == .sleepStages && selectedRange == .day && !s.sleepSegments.isEmpty {
            Chart(s.sleepSegments) { seg in
                BarMark(xStart: .value("开始", seg.startDate), xEnd: .value("结束", seg.endDate), y: .value("阶段", seg.stage.title))
                    .foregroundStyle(seg.stage.color).cornerRadius(4)
            }
            .chartYScale(domain: LunaSleepStageKind.allCases.map(\.title))
            .chartXAxis { AxisMarks(values: .automatic(desiredCount: 5)) { _ in AxisGridLine(); AxisValueLabel(format: .dateTime.hour().minute()) } }
            .chartYAxis { AxisMarks(position: .leading) { _ in AxisValueLabel() } }
        } else {
            interactiveChart(for: s)
        }
    }

    private func interactiveChart(for s: LunaHealthMetricDetailSeries) -> some View {
        let unit: Calendar.Component = selectedRange == .day ? .hour : .day
        let domain = yDomain(for: s)
        return Chart {
            switch kind.chartStyle {
            case .rangeBar:
                ForEach(s.buckets) { b in
                    let lo = b.minValue ?? b.value, hi = b.maxValue ?? b.value, sel = selectedBucket?.id == b.id
                    let color = (selectedBucket == nil || sel) ? kind.tint : kind.tint.opacity(0.32)
                    if hi - lo >= 1.5 {
                        BarMark(x: .value("时间", b.date, unit: unit), yStart: .value("最低", lo), yEnd: .value("最高", hi), width: selectedRange == .month ? .fixed(6) : .fixed(11))
                            .foregroundStyle(color).clipShape(Capsule())
                    } else {
                        PointMark(x: .value("时间", b.date, unit: unit), y: .value("心率", b.value)).foregroundStyle(color).symbolSize(sel ? 70 : 42)
                    }
                }
            case .sleepStages:
                ForEach(s.buckets) { b in
                    let a: Double = (selectedBucket == nil || selectedBucket?.id == b.id) ? 1.0 : 0.35
                    if let d = b.sleepDeepHours, d > 0 { BarMark(x: .value("日期", b.date, unit: .day), y: .value("小时", d)).foregroundStyle(LunaSleepStageKind.deep.color.opacity(a)).cornerRadius(3) }
                    if let c = b.sleepCoreHours, c > 0 { BarMark(x: .value("日期", b.date, unit: .day), y: .value("小时", c)).foregroundStyle(LunaSleepStageKind.core.color.opacity(a)).cornerRadius(3) }
                    if let r = b.sleepRemHours, r > 0 { BarMark(x: .value("日期", b.date, unit: .day), y: .value("小时", r)).foregroundStyle(LunaSleepStageKind.rem.color.opacity(a)).cornerRadius(3) }
                    if (b.sleepDeepHours ?? 0) + (b.sleepCoreHours ?? 0) + (b.sleepRemHours ?? 0) <= 0 {
                        BarMark(x: .value("日期", b.date, unit: .day), y: .value("小时", b.value)).foregroundStyle(kind.tint.opacity(a)).cornerRadius(4)
                    }
                }
            case .bar:
                ForEach(s.buckets) { b in
                    BarMark(x: .value("时间", b.date, unit: unit), y: .value(kind.title, b.value))
                        .foregroundStyle((selectedBucket == nil || selectedBucket?.id == b.id) ? kind.tint.gradient : kind.tint.opacity(0.28).gradient)
                        .cornerRadius(selectedRange == .month ? 3 : 5)
                }
            case .lineArea:
                ForEach(s.buckets) { b in
                    AreaMark(x: .value("时间", b.date), yStart: .value("下限", domain.lowerBound), yEnd: .value(kind.title, b.value))
                        .interpolationMethod(.catmullRom)
                        .foregroundStyle(LinearGradient(colors: [kind.tint.opacity(0.22), kind.tint.opacity(0.01)], startPoint: .top, endPoint: .bottom))
                    LineMark(x: .value("时间", b.date), y: .value(kind.title, b.value))
                        .interpolationMethod(.catmullRom).foregroundStyle(kind.tint).lineStyle(StrokeStyle(lineWidth: 2.2, lineCap: .round))
                    let sel = selectedBucket?.id == b.id
                    PointMark(x: .value("时间", b.date), y: .value(kind.title, b.value))
                        .foregroundStyle(sel ? LunaColors.primaryText : kind.tint).symbolSize(sel ? 72 : (s.buckets.count <= 14 ? 36 : 20))
                }
            }
            if let base = s.baselineValue, !(kind.chartStyle == .rangeBar || (kind.chartStyle == .bar && selectedRange == .day)) {
                RuleMark(y: .value("基线", base)).foregroundStyle(kind.tint.opacity(0.65)).lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
            }
            if let sel = selectedBucket {
                RuleMark(x: .value("选中", sel.date, unit: kind.chartStyle == .lineArea ? .second : unit))
                    .foregroundStyle(kind.tint.opacity(0.45)).lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
            }
        }
        .chartXSelection(value: $selectedChartDate)
        .chartYScale(domain: (kind.chartStyle == .rangeBar || kind.chartStyle == .lineArea) ? domain : 0...(max(s.maxValue ?? 1, 1) * 1.15))
        .chartYAxis { AxisMarks(position: .trailing) }
        .chartXAxis {
            if selectedRange == .day { AxisMarks(values: .stride(by: .hour, count: 6)) { _ in AxisGridLine(); AxisValueLabel(format: .dateTime.hour()) } }
            else { AxisMarks(values: .stride(by: .day, count: selectedRange == .week ? 1 : 6)) { _ in AxisGridLine(); AxisValueLabel(format: .dateTime.month(.defaultDigits).day()) } }
        }
    }

    private func yDomain(for s: LunaHealthMetricDetailSeries) -> ClosedRange<Double> {
        let low = s.minValue ?? 0, high = s.maxValue ?? 100
        let span = max(high - low, max(abs(high) * 0.12, 4))
        let lower = max(0, low - span * 0.18), upper = high + span * 0.18
        return upper <= lower ? 0...100 : lower...upper
    }

    private func sleepStagesBreakdownCard(_ s: LunaHealthMetricDetailSeries) -> some View {
        let total = max(s.sleepSegments.reduce(0.0) { $0 + $1.minutes }, 1)
        return VStack(alignment: .leading, spacing: 10) {
            Text("睡眠阶段分布").font(.subheadline.weight(.semibold)).foregroundStyle(LunaColors.primaryText)
            ForEach(LunaSleepStageKind.allCases) { stage in
                let mins = s.sleepStageMinutes(stage)
                HStack(spacing: 10) {
                    Circle().fill(stage.color).frame(width: 9, height: 9)
                    Text(stage.title).font(.caption.weight(.medium)).foregroundStyle(LunaColors.primaryText)
                    Spacer()
                    Text(formatMinutes(mins)).font(.caption.weight(.semibold).monospacedDigit()).foregroundStyle(LunaColors.primaryText)
                    Text("\(Int((mins / total * 100.0).rounded()))%").font(.caption2.monospacedDigit()).foregroundStyle(LunaColors.secondaryText).frame(width: 34, alignment: .trailing)
                }
            }
        }.paSectionCard(padding: 14)
    }

    private func summaryStatsCard(_ s: LunaHealthMetricDetailSeries) -> some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
            if kind.isCumulative, let total = s.totalValue { PAStatTile(title: selectedRange == .day ? "今日累计" : "区间累计", value: formattedWithUnit(total)) }
            if let avg = s.averageValue { PAStatTile(title: selectedRange == .day ? "时段平均" : "日均值", value: formattedWithUnit(avg)) }
            if let maxV = s.maxValue { PAStatTile(title: "最高", value: formattedWithUnit(maxV)) }
            if let minV = s.minValue { PAStatTile(title: "最低", value: formattedWithUnit(minV)) }
        }
    }

    private func historyListCard(_ s: LunaHealthMetricDetailSeries) -> some View {
        let isDaySleep = kind == .sleep && selectedRange == .day && !s.sleepSegments.isEmpty
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("历史明细", systemImage: "list.bullet.rectangle").font(.subheadline.weight(.semibold)).foregroundStyle(LunaColors.primaryText)
                Spacer()
                Text("共 \(isDaySleep ? s.sleepSegments.count : s.buckets.count) 条").font(.caption2.monospacedDigit()).foregroundStyle(LunaColors.secondaryText)
            }
            if isDaySleep {
                ForEach(s.sleepSegments.reversed().prefix(30)) { seg in
                    HStack(spacing: 10) {
                        Circle().fill(seg.stage.color).frame(width: 8, height: 8)
                        Text(seg.stage.title).font(.caption.weight(.medium)).foregroundStyle(LunaColors.primaryText)
                        Text("\(LunaContextManager.timeOnly(seg.startDate)) – \(LunaContextManager.timeOnly(seg.endDate))").font(.caption2.monospacedDigit()).foregroundStyle(LunaColors.secondaryText)
                        Spacer()
                        Text(formatMinutes(seg.minutes)).font(.caption.weight(.semibold).monospacedDigit()).foregroundStyle(LunaColors.primaryText)
                    }.padding(.vertical, 3)
                }
            } else {
                ForEach(s.buckets.reversed().prefix(31)) { b in
                    HStack {
                        Text((selectedRange == .day ? Self.hourSpan : Self.mdWeekday).string(from: b.date)).font(.caption.monospacedDigit()).foregroundStyle(LunaColors.secondaryText)
                        Spacer()
                        Text((kind == .heartRate && (b.maxValue ?? 0) - (b.minValue ?? 0) >= 1.5)
                            ? "\(Int((b.minValue ?? b.value).rounded())) – \(Int((b.maxValue ?? b.value).rounded())) \(kind.unitText)"
                            : formattedWithUnit(b.value)).font(.caption.weight(.semibold).monospacedDigit()).foregroundStyle(LunaColors.primaryText)
                    }.padding(.vertical, 4)
                    if b.id != s.buckets.first?.id { Divider().opacity(0.4) }
                }
            }
        }.paSectionCard(padding: 14)
    }

    private func reloadData(refreshHealthFirst: Bool) async {
        isLoading = true; defer { isLoading = false }
        if refreshHealthFirst && isViewingToday { await health.refreshWithAuthorizationEnsure() }
        series = await health.fetchMetricHistory(kind: kind, range: selectedRange, referenceDate: referenceDate)
    }

    private func overviewMainValueText(for s: LunaHealthMetricDetailSeries) -> String {
        if kind == .sleep && selectedRange == .day && !s.sleepSegments.isEmpty { return kind.formatValue(s.sleepTotalMinutesFromSegments / 60.0) }
        if kind == .heartRate, let lo = s.minValue, let hi = s.maxValue { return hi - lo >= 1.5 ? "\(Int(lo.rounded()))–\(Int(hi.rounded()))" : "\(Int(hi.rounded()))" }
        if kind.isCumulative && selectedRange == .day, let total = s.totalValue { return kind.formatValue(total) }
        return s.averageValue.map(kind.formatValue) ?? "--"
    }

    private func selectedBucketValueText(_ b: LunaHealthChartBucket) -> String {
        (kind == .heartRate && (b.maxValue ?? 0) - (b.minValue ?? 0) >= 1.5) ? "\(Int((b.minValue ?? b.value).rounded()))–\(Int((b.maxValue ?? b.value).rounded()))" : kind.formatValue(b.value)
    }

    private func rangeDateSpanText(for s: LunaHealthMetricDetailSeries) -> String {
        if selectedRange == .day {
            if kind == .sleep, let f = s.sleepSegments.first?.startDate, let l = s.sleepSegments.last?.endDate { return "\(LunaContextManager.shortDateTime(f)) – \(LunaContextManager.timeOnly(l))" }
            return Self.ymdZh.string(from: s.startDate)
        }
        return "\(Self.mdZh.string(from: s.startDate)) – \(Self.mdZh.string(from: s.endDate))"
    }

    private func formattedWithUnit(_ value: Double) -> String { kind == .sleep ? kind.formatValue(value) : "\(kind.formatValue(value)) \(kind.unitText)" }
    private func formatMinutes(_ mins: Double) -> String { let t = Int(mins.rounded()); return t >= 60 ? (t % 60 > 0 ? "\(t/60)小时\(t%60)分" : "\(t/60)小时") : "\(t)分钟" }
}
