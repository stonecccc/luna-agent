import LunaWatchCore
import SwiftUI
import WidgetKit

// MARK: - 表盘小组件 1：此刻心情（角落圆环 / 圆形 / 矩形大卡片）

struct WatchMoodTimelineEntry: TimelineEntry {
    let date: Date
    let snapshot: WatchMoodSharedSnapshot
}

struct WatchMoodTimelineProvider: TimelineProvider {
    func placeholder(in context: Context) -> WatchMoodTimelineEntry {
        WatchMoodTimelineEntry(
            date: Date(),
            snapshot: WatchMoodSharedSnapshot(tier: .calm, sampleDate: Date())
        )
    }

    func getSnapshot(in context: Context, completion: @escaping (WatchMoodTimelineEntry) -> Void) {
        let snap = WatchMoodSharedStore.loadSnapshot()
        completion(WatchMoodTimelineEntry(date: Date(), snapshot: snap))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<WatchMoodTimelineEntry>) -> Void) {
        let now = Date()
        let snap = WatchMoodSharedStore.loadSnapshot()
        let entry = WatchMoodTimelineEntry(date: now, snapshot: snap)
        let minutes = snap.checkIntervalMinutes > 0 ? max(15, snap.checkIntervalMinutes) : 60
        let nextRefresh = Calendar.current.date(byAdding: .minute, value: minutes, to: now) ?? now
            .addingTimeInterval(1800)
        completion(Timeline(entries: [entry], policy: .after(nextRefresh)))
    }
}

struct LunaWatchMoodWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: WatchMoodTimelineEntry

    private var snap: WatchMoodSharedSnapshot { entry.snapshot }
    private var tier: WatchMoodTier { snap.tier }
    private var primaryColor: Color { WatchMoodPalette.primaryColor(for: tier) }

    var body: some View {
        Group {
            switch family {
            case .accessoryCorner:
                cornerView
            case .accessoryCircular:
                circularView
            case .accessoryRectangular:
                rectangularView
            default:
                circularView
            }
        }
        .widgetURL(URL(string: "lunawatch://mood"))
    }

    private var cornerView: some View {
        WatchMoodPetalBadge(tier: tier, size: 22)
            .widgetAccentable()
            .widgetLabel {
                Gauge(value: tier.fullness, in: 0 ... 1) {
                    Text(cornerShortText)
                } currentValueLabel: {
                    Text(cornerShortText)
                }
                .gaugeStyle(.accessoryLinearCapacity)
                .tint(primaryColor)
            }
            .containerBackground(.black, for: .widget)
    }

    private var circularView: some View {
        ZStack {
            Gauge(value: tier.fullness, in: 0 ... 1) {
                EmptyView()
            }
            .gaugeStyle(.accessoryCircularCapacity)
            .tint(primaryColor)
            .widgetAccentable()

            WatchMoodPetalBadge(tier: tier, size: 22)
        }
        .containerBackground(.black, for: .widget)
    }

    private var rectangularView: some View {
        HStack(spacing: 8) {
            WatchMoodPetalBadge(tier: tier, size: 26)
                .widgetAccentable()

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 4) {
                    Text(rectangularHeadline)
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Spacer(minLength: 2)
                    Text(snap.compactTimeText(now: entry.date))
                        .font(.system(size: 10, design: .rounded).monospacedDigit())
                        .foregroundStyle(.secondary)
                }

                if snap.isRecordingActive {
                    HStack(spacing: 4) {
                        Circle()
                            .fill(WatchMoodPalette.recordRed)
                            .frame(width: 6, height: 6)
                        Text("正在分段保护录音")
                            .font(.system(size: 11, weight: .medium, design: .rounded))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                } else if !snap.todaySlots.isEmpty {
                    HStack(spacing: 3) {
                        ForEach(snap.todaySlots.prefix(6)) { slot in
                            RoundedRectangle(cornerRadius: 2, style: .continuous)
                                .fill(
                                    slot.tier == .awaiting
                                        ? Color.secondary.opacity(0.28)
                                        : WatchMoodPalette.primaryColor(for: slot.tier)
                                )
                                .frame(height: 6)
                        }
                    }
                    .padding(.top, 2)
                } else {
                    Text(tier.compactAdvice)
                        .font(.system(size: 11, design: .rounded))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
        .containerBackground(.black, for: .widget)
    }

    private var cornerShortText: String {
        if snap.displayAsMood {
            return tier.shortLabel
        }
        return snap.latestHRVMs.map { "\(Int($0.rounded()))" } ?? tier.shortLabel
    }

    private var rectangularHeadline: String {
        if snap.displayAsMood {
            return tier.label
        }
        return snap.latestHRVMs.map { "\(Int($0.rounded())) 毫秒" } ?? tier.label
    }
}

struct LunaWatchMoodWidget: Widget {
    let kind: String = WatchMoodSharedStore.moodWidgetKind

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: WatchMoodTimelineProvider()) { entry in
            LunaWatchMoodWidgetView(entry: entry)
        }
        .configurationDisplayName("此刻心情")
        .description("抬腕一眼看懂当前身心放松状态，点开查看详情。")
        .supportedFamilies([.accessoryCorner, .accessoryCircular, .accessoryRectangular])
    }
}

// MARK: - 表盘小组件 2：一键速记圆形入口

struct LunaWatchQuickRecordWidget: Widget {
    let kind: String = WatchMoodSharedStore.quickRecordWidgetKind

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: WatchMoodTimelineProvider()) { entry in
            let isRecording = entry.snapshot.isRecordingActive
            ZStack {
                AccessoryWidgetBackground()
                Circle()
                    .stroke(isRecording ? WatchMoodPalette.recordRed : WatchMoodPalette.appleBlue, lineWidth: 2.5)
                    .padding(2)
                    .widgetAccentable()
                Image(systemName: isRecording ? "stop.fill" : "mic.fill")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(isRecording ? WatchMoodPalette.recordRed : WatchMoodPalette.appleBlue)
                    .widgetAccentable()
            }
            .widgetURL(URL(string: isRecording ? "lunawatch://toggle" : "lunawatch://start"))
            .containerBackground(.black, for: .widget)
        }
        .configurationDisplayName("一键速记")
        .description("抬腕一点直接开始语音日记，录音时可一键停止。")
        .supportedFamilies([.accessoryCircular])
    }
}

@main
struct LunaWatchWidgetBundle: WidgetBundle {
    var body: some Widget {
        LunaWatchMoodWidget()
        LunaWatchQuickRecordWidget()
    }
}
