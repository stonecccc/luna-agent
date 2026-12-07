import ActivityKit
import SwiftUI
import WidgetKit

// MARK: - Widget Extension 入口（仅承载系统级灵动岛与锁屏实时活动）

@main
struct LunaLiveActivityWidgetBundle: WidgetBundle {
    var body: some Widget {
        LunaTaskLiveActivityWidget()
    }
}

struct LunaTaskLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: LunaTaskLiveActivityAttributes.self) { context in
            LunaLockScreenLiveActivityView(state: context.state)
                .widgetURL(context.state.deepLinkURL)
                .activityBackgroundTint(Color.black.opacity(0.84))
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            let state = context.state
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    HStack(spacing: 6) {
                        LunaLivePhaseGlyph(phase: state.phase, size: 15)
                        Text(state.botName)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                    }
                    .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    HStack(spacing: 6) {
                        LunaLivePhaseBadge(phase: state.phase)
                        LunaLiveElapsedLabel(
                            startedAt: state.startedAt,
                            finishedElapsedSeconds: state.finishedElapsedSeconds
                        )
                    }
                    .padding(.trailing, 4)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(state.statusText)
                                .font(.footnote.weight(state.phase == .needsInput ? .semibold : .regular))
                                .foregroundStyle(state.phase == .needsInput ? Color.orange : Color.white.opacity(0.92))
                                .lineLimit(2)
                            Spacer(minLength: 4)
                            if state.activeTaskCount > 1 && !state.phase.isTerminal {
                                Text("另有 \(state.activeTaskCount - 1) 项")
                                    .font(.caption2.weight(.medium))
                                    .foregroundStyle(.white.opacity(0.68))
                                    .lineLimit(1)
                            }
                        }

                        LunaLiveProgressBar(progress: state.progress, phase: state.phase)
                    }
                    .padding(.horizontal, 4)
                    .padding(.bottom, 2)
                }
            } compactLeading: {
                HStack(spacing: 4) {
                    LunaLivePhaseGlyph(phase: state.phase, size: 13)
                }
                .padding(.leading, 2)
            } compactTrailing: {
                Text(state.phase.compactLabel)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(LunaLivePhasePalette.tint(for: state.phase))
                    .lineLimit(1)
                    .padding(.trailing, 2)
            } minimal: {
                LunaLivePhaseGlyph(phase: state.phase, size: 13)
            }
            .widgetURL(state.deepLinkURL)
            .keylineTint(LunaLivePhasePalette.tint(for: state.phase))
        }
    }
}

// MARK: - 锁屏 / 通知横幅实时活动视图（原生克制视觉，零嵌套卡片）

private struct LunaLockScreenLiveActivityView: View {
    let state: LunaTaskLiveActivityAttributes.ContentState

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                LunaLivePhaseGlyph(phase: state.phase, size: 16)
                Text(state.botName)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                if state.activeTaskCount > 1 && !state.phase.isTerminal {
                    Text("共 \(state.activeTaskCount) 项进行中")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.white.opacity(0.72))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.white.opacity(0.12), in: Capsule())
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                LunaLivePhaseBadge(phase: state.phase)
                LunaLiveElapsedLabel(
                    startedAt: state.startedAt,
                    finishedElapsedSeconds: state.finishedElapsedSeconds
                )
            }

            Text(state.statusText)
                .font(.subheadline.weight(state.phase == .needsInput ? .semibold : .regular))
                .foregroundStyle(state.phase == .needsInput ? Color.orange : Color.white.opacity(0.92))
                .lineLimit(2)

            HStack(spacing: 8) {
                LunaLiveProgressBar(progress: state.progress, phase: state.phase)
                if state.stepCount > 0 && !state.phase.isTerminal {
                    Text("第 \(state.stepCount) 步")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.white.opacity(0.68))
                        .lineLimit(1)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
    }
}

// MARK: - 语义配色与精简子组件

private enum LunaLivePhasePalette {
    static func tint(for phase: LunaLiveActivityPhase) -> Color {
        switch phase {
        case .thinking: return Color(red: 0.48, green: 0.67, blue: 1.0)
        case .working: return Color(red: 0.28, green: 0.78, blue: 0.96)
        case .needsInput: return .orange
        case .completed: return .green
        case .failed: return Color(red: 1.0, green: 0.42, blue: 0.38)
        case .cancelled: return .gray
        }
    }
}

private struct LunaLivePhaseGlyph: View {
    let phase: LunaLiveActivityPhase
    let size: CGFloat

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Image(systemName: phase.symbolName)
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(LunaLivePhasePalette.tint(for: phase))
                .symbolRenderingMode(.hierarchical)
            if !phase.isTerminal {
                Circle()
                    .fill(LunaLivePhasePalette.tint(for: phase))
                    .frame(width: 5, height: 5)
                    .offset(x: 2, y: 1)
            }
        }
    }
}

private struct LunaLivePhaseBadge: View {
    let phase: LunaLiveActivityPhase

    var body: some View {
        let tint = LunaLivePhasePalette.tint(for: phase)
        Text(phase.badgeLabel)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(phase == .needsInput ? .black : tint)
            .padding(.horizontal, 7)
            .padding(.vertical, 2.5)
            .background(
                phase == .needsInput ? tint : tint.opacity(0.18),
                in: Capsule()
            )
            .lineLimit(1)
    }
}

private struct LunaLiveElapsedLabel: View {
    let startedAt: Date
    let finishedElapsedSeconds: Int?

    var body: some View {
        Group {
            if let finished = finishedElapsedSeconds {
                Text(LunaLiveActivityDeepLink.formatElapsed(finished))
            } else {
                Text(startedAt, style: .timer)
            }
        }
        .font(.caption2.monospacedDigit().weight(.medium))
        .foregroundStyle(.white.opacity(0.75))
        .multilineTextAlignment(.trailing)
        .frame(minWidth: 34, alignment: .trailing)
    }
}

private struct LunaLiveProgressBar: View {
    let progress: Double
    let phase: LunaLiveActivityPhase

    var body: some View {
        ProgressView(value: min(max(progress, 0.05), 1.0), total: 1.0)
            .progressViewStyle(.linear)
            .tint(LunaLivePhasePalette.tint(for: phase))
    }
}
