import LunaWatchCore
import SwiftUI

// MARK: - 第 2 屏「此刻心情」（一图流 + 点击下钻详情 Sheet）

struct WatchMoodPageView: View {
    @Bindable var mood: WatchMoodManager
    @Environment(\.isLuminanceReduced) private var isLuminanceReduced
    @State private var showDetailSheet = false

    private var snap: WatchMoodSharedSnapshot { mood.snapshot }

    var body: some View {
        Button {
            showDetailSheet = true
        } label: {
            VStack(spacing: 8) {
                Spacer(minLength: 2)

                WatchMoodPetalOrbView(
                    tier: snap.tier,
                    size: 88,
                    animated: true,
                    isLuminanceReduced: isLuminanceReduced
                )

                Text(primaryHeadline)
                    .font(.system(size: 22, weight: .semibold, design: .rounded))
                    .foregroundStyle(WatchMoodPalette.titaniumPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)

                Text(secondaryCaption)
                    .font(.system(size: 12, weight: .regular, design: .rounded))
                    .foregroundStyle(WatchMoodPalette.titaniumSecondary)
                    .lineLimit(1)

                Spacer(minLength: 2)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.horizontal, 10)
            .background(Color.black.ignoresSafeArea())
        }
        .buttonStyle(.plain)
        .onAppear {
            if snap.sampleDate == nil, !mood.isRefreshing {
                Task { await mood.refreshNow(userInitiated: false) }
            }
        }
        .sheet(isPresented: $showDetailSheet) {
            WatchMoodDetailSheet(mood: mood)
        }
        .accessibilityLabel("此刻心情：\(primaryHeadline)，点击查看详情")
    }

    private var primaryHeadline: String {
        if mood.displayAsMood {
            return snap.tier.label
        }
        if let ms = snap.latestHRVMs {
            return "\(Int(ms.rounded())) 毫秒"
        }
        return snap.tier.label
    }

    private var secondaryCaption: String {
        if snap.sampleDate != nil {
            return snap.relativeUpdateText()
        }
        return snap.tier.subtitle
    }
}

// MARK: - 心情详情 Sheet（人话解读 + 今日走势条 + 系统采样诚实引导 + 唯一刷新按钮）

private struct WatchMoodDetailSheet: View {
    @Bindable var mood: WatchMoodManager

    private var snap: WatchMoodSharedSnapshot { mood.snapshot }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    WatchMoodPetalBadge(tier: snap.tier, size: 22)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(snap.tier.label)
                            .font(.system(size: 16, weight: .semibold, design: .rounded))
                            .foregroundStyle(WatchMoodPalette.titaniumPrimary)
                        Text(snap.tier.subtitle)
                            .font(.system(size: 11, design: .rounded))
                            .foregroundStyle(WatchMoodPalette.titaniumSecondary)
                    }
                }

                Text(snap.plainDetailReading)
                    .font(.system(size: 13, weight: .medium, design: .rounded))
                    .foregroundStyle(WatchMoodPalette.titaniumPrimary)
                    .fixedSize(horizontal: false, vertical: true)

                todayTrendStrip

                if let notice = mood.refreshNotice, !notice.isEmpty {
                    Text(notice)
                        .font(.system(size: 11, design: .rounded))
                        .foregroundStyle(WatchMoodPalette.titaniumSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Text("手表会在静息时自动读取苹果健康状态。想立刻测一次，可打开手表「正念 → 呼吸」1 分钟；想约每 15 分钟自动更新，可在 iPhone「健康 → 心脏」中开启高密监测（房颤历史）。")
                    .font(.system(size: 11, design: .rounded))
                    .foregroundStyle(WatchMoodPalette.titaniumSecondary)
                    .fixedSize(horizontal: false, vertical: true)

                Button {
                    Task { await mood.refreshNow(userInitiated: true) }
                } label: {
                    HStack(spacing: 6) {
                        if mood.isRefreshing {
                            ProgressView().controlSize(.mini)
                        } else {
                            Image(systemName: "arrow.clockwise")
                        }
                        Text(mood.isRefreshing ? "正在同步…" : "现在刷新")
                            .font(.system(size: 14, weight: .semibold, design: .rounded))
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(WatchMoodPalette.appleBlue)
                .disabled(mood.isRefreshing)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
        }
        .navigationTitle("状态详情")
    }

    private var todayTrendStrip: some View {
        let slots = snap.todaySlots.isEmpty
            ? WatchMoodEvaluator.buildTodaySlots(todayReadings: [], baseline: nil)
            : snap.todaySlots

        return VStack(alignment: .leading, spacing: 6) {
            Text("今日起伏")
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .foregroundStyle(WatchMoodPalette.titaniumSecondary)
            HStack(spacing: 5) {
                ForEach(slots) { slot in
                    VStack(spacing: 4) {
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(
                                slot.tier == .awaiting
                                    ? WatchMoodPalette.titaniumSurface
                                    : WatchMoodPalette.primaryColor(for: slot.tier)
                            )
                            .frame(height: 12)
                        Text(slot.periodLabel)
                            .font(.system(size: 10, design: .rounded))
                            .foregroundStyle(WatchMoodPalette.titaniumSecondary)
                    }
                }
            }
        }
    }
}
