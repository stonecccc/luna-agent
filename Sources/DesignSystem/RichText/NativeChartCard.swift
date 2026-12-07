import SwiftUI
import Charts

// MARK: - 苹果原生 Swift Charts 图表卡片

struct LunaNativeChartCard: View {
    let spec: LunaChartSpec
    var isFullScreen: Bool = false
    @State private var selectedLabel: String? = nil

    private let palette: [Color] = [LunaColors.accent, .blue, .teal, .orange, .purple, .pink, .green, .indigo]
    private var dataItems: [LunaChartDatum] { spec.data ?? [] }
    private var selectedDatum: LunaChartDatum? { selectedLabel.flatMap { lbl in dataItems.first { $0.label == lbl } } }
    private var isKPIType: Bool { ["kpi", "metric", "metrics", "card", "cards"].contains(spec.normalizedType) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    if let title = spec.title, !title.isEmpty {
                        Text(title).font(isFullScreen ? .headline.weight(.bold) : .subheadline.weight(.bold)).foregroundStyle(LunaColors.primaryText).lineLimit(2)
                    } else if !isFullScreen {
                        Label("数据图表", systemImage: "chart.bar.xaxis").font(.caption.weight(.semibold)).foregroundStyle(LunaColors.primaryText)
                    }
                    if let subtitle = spec.subtitle, !subtitle.isEmpty {
                        Text(subtitle).font(.caption2).foregroundStyle(LunaColors.secondaryText)
                    }
                }
                Spacer(minLength: 6)
                if let sel = selectedDatum {
                    Text("\(sel.label): \(formatNumber(sel.value))\(sel.unit ?? spec.unit ?? "")")
                        .font(.caption2.weight(.semibold).monospacedDigit()).foregroundStyle(LunaColors.accent)
                        .padding(.horizontal, 8).padding(.vertical, 4).background(LunaColors.accent.opacity(0.12), in: Capsule()).lineLimit(1)
                }
                if !isFullScreen {
                    LunaFullScreenPillButton(accessibilityLabel: "全屏查看图表") {
                        LunaVisualFullScreenPresenter.shared.present(.chart(id: "chart-\(spec.title ?? "")-\(dataItems.count)-\(spec.normalizedType)", spec: spec))
                    }
                }
            }

            switch spec.normalizedType {
            case "kpi", "metric", "metrics", "card", "cards": kpiGridView
            case "pie", "donut": pieChartView(isDonut: spec.normalizedType == "donut")
            case "line": lineChartView(withArea: false)
            case "area": lineChartView(withArea: true)
            case "horizontal_bar", "hbar": horizontalBarChartView
            default: verticalBarChartView
            }

            if !dataItems.isEmpty && !isKPIType {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(Array(dataItems.prefix(12).enumerated()), id: \.element.id) { idx, item in
                            let selected = selectedLabel == item.label
                            Button {
                                withAnimation(.easeInOut(duration: 0.15)) { selectedLabel = selected ? nil : item.label }
                            } label: {
                                HStack(spacing: 4) {
                                    Circle().fill(palette[idx % palette.count]).frame(width: 6, height: 6)
                                    Text("\(item.label) \(formatNumber(item.value))\(item.unit ?? spec.unit ?? "")").font(.caption2.monospacedDigit())
                                }
                                .foregroundStyle(selected ? .white : LunaColors.secondaryText)
                                .padding(.horizontal, 8).padding(.vertical, 4)
                                .background(selected ? LunaColors.accent : LunaColors.secondaryBackground, in: Capsule())
                            }.buttonStyle(.plain)
                        }
                    }
                }
            }
        }
        .padding(isFullScreen ? 14 : 12)
        .background(isFullScreen ? LunaColors.surfacePrimary.opacity(0.55) : LunaColors.surfacePrimary, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(LunaColors.separator.opacity(0.75), lineWidth: 0.75))
    }

    private var kpiGridView: some View {
        let cards = (spec.metrics?.isEmpty == false)
            ? spec.metrics!
            : dataItems.map { LunaChartMetric(label: $0.label, value: "\(formatNumber($0.value))\($0.unit ?? spec.unit ?? "")", note: $0.note) }
        return LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
            ForEach(cards) { m in
                VStack(alignment: .leading, spacing: 4) {
                    Text(m.label).font(.caption2).foregroundStyle(LunaColors.secondaryText).lineLimit(1)
                    Text(m.value).font(.title3.weight(.bold).monospacedDigit()).foregroundStyle(LunaColors.primaryText).lineLimit(1).minimumScaleFactor(0.75)
                    if let delta = m.delta, !delta.isEmpty {
                        let color: Color = ["up", "positive"].contains((m.trend ?? "").lowercased()) ? LunaColors.success
                            : (["down", "negative"].contains((m.trend ?? "").lowercased()) ? LunaColors.danger : LunaColors.accent)
                        Text(delta).font(.caption2.weight(.semibold)).foregroundStyle(color)
                    }
                    if let note = m.note, !note.isEmpty { Text(note).font(.caption2).foregroundStyle(LunaColors.secondaryText).lineLimit(2) }
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding(10)
                .background(LunaColors.secondaryBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
        }
    }

    private var verticalBarChartView: some View {
        let multi = Set(dataItems.compactMap(\.series)).count > 1
        return Chart(dataItems) { item in
            let bar = BarMark(x: .value(spec.xLabel ?? "类别", item.label), y: .value(spec.yLabel ?? "数值", item.value)).cornerRadius(5)
            if multi {
                bar.foregroundStyle(by: .value("系列", item.series ?? "默认")).position(by: .value("系列", item.series ?? "默认"))
            } else {
                bar.foregroundStyle(selectedLabel == nil || selectedLabel == item.label ? LunaColors.accent.gradient : LunaColors.accent.opacity(0.3).gradient)
                    .annotation(position: .top, spacing: 3) {
                        if dataItems.count <= 6 || selectedLabel == item.label {
                            Text(formatNumber(item.value)).font(.system(size: 9, weight: .semibold).monospacedDigit()).foregroundStyle(LunaColors.secondaryText)
                        }
                    }
            }
        }
        .chartXSelection(value: $selectedLabel).chartYAxis { AxisMarks(position: .leading) }
        .frame(minHeight: isFullScreen ? 280 : 210, maxHeight: isFullScreen ? .infinity : 230)
    }

    private var horizontalBarChartView: some View {
        Chart(dataItems) { item in
            BarMark(x: .value(spec.yLabel ?? "数值", item.value), y: .value(spec.xLabel ?? "类别", item.label))
                .foregroundStyle(selectedLabel == nil || selectedLabel == item.label ? LunaColors.accent.gradient : LunaColors.accent.opacity(0.3).gradient)
                .cornerRadius(5)
                .annotation(position: .trailing, spacing: 4) {
                    Text("\(formatNumber(item.value))\(item.unit ?? spec.unit ?? "")").font(.caption2.monospacedDigit()).foregroundStyle(LunaColors.secondaryText)
                }
        }
        .frame(height: max(isFullScreen ? 260 : 150, CGFloat(dataItems.count) * (isFullScreen ? 42 : 34)))
    }

    private func lineChartView(withArea: Bool) -> some View {
        let multi = Set(dataItems.compactMap(\.series)).count > 1
        return Chart(dataItems) { item in
            let xVal = PlottableValue.value(spec.xLabel ?? "时间", item.label)
            let yVal = PlottableValue.value(spec.yLabel ?? "数值", item.value)
            if withArea {
                AreaMark(x: xVal, y: yVal).interpolationMethod(.catmullRom).foregroundStyle(LunaColors.accent.opacity(0.18).gradient)
            }
            if multi {
                LineMark(x: xVal, y: yVal).interpolationMethod(.catmullRom)
                    .foregroundStyle(by: .value("系列", item.series ?? "默认")).symbol(by: .value("系列", item.series ?? "默认"))
            } else {
                LineMark(x: xVal, y: yVal).interpolationMethod(.catmullRom).foregroundStyle(LunaColors.accent).lineStyle(StrokeStyle(lineWidth: 2.2))
                PointMark(x: xVal, y: yVal).foregroundStyle(selectedLabel == item.label ? LunaColors.warning : LunaColors.accent).symbolSize(selectedLabel == item.label ? 64 : 32)
            }
        }
        .chartXSelection(value: $selectedLabel).chartYAxis { AxisMarks(position: .leading) }
        .frame(minHeight: isFullScreen ? 280 : 210, maxHeight: isFullScreen ? .infinity : 230)
    }

    private func pieChartView(isDonut: Bool) -> some View {
        let total = max(dataItems.reduce(0) { $0 + max(0, $1.value) }, 0.0001)
        return HStack(spacing: 12) {
            Chart(Array(dataItems.enumerated()), id: \.element.id) { idx, item in
                SectorMark(angle: .value("数值", max(0, item.value)), innerRadius: .ratio(isDonut ? 0.56 : 0.0), angularInset: 1.5)
                    .cornerRadius(4).foregroundStyle(palette[idx % palette.count])
                    .opacity(selectedLabel == nil || selectedLabel == item.label ? 1.0 : 0.38)
            }.frame(width: 150, height: 150)

            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(dataItems.prefix(6).enumerated()), id: \.element.id) { idx, item in
                    let pct = Int(((max(0, item.value) / total) * 100.0).rounded())
                    Button { selectedLabel = selectedLabel == item.label ? nil : item.label } label: {
                        HStack(spacing: 6) {
                            Circle().fill(palette[idx % palette.count]).frame(width: 8, height: 8)
                            Text(item.label).font(.caption2).foregroundStyle(LunaColors.primaryText).lineLimit(1)
                            Spacer(minLength: 4)
                            Text("\(pct)%").font(.caption2.weight(.semibold).monospacedDigit()).foregroundStyle(LunaColors.secondaryText)
                        }
                    }.buttonStyle(.plain)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func formatNumber(_ value: Double) -> String {
        if abs(value) >= 10000 { return String(format: "%.1fw", value / 10000.0) }
        return value.truncatingRemainder(dividingBy: 1) == 0 ? String(Int(value)) : String(format: "%.2f", value)
    }
}
