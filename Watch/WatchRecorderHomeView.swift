import SwiftUI

/// Apple Watch 端 Apple Pro Titanium 纯黑 OLED 色板（与 iPhone 端 LunaTheme 100% 对齐）
private enum WatchLunaPalette {
    static let background = Color.black
    static let cardSurface = Color(red: 22 / 255, green: 22 / 255, blue: 23 / 255)
    static let elevatedCapsule = Color(red: 29 / 255, green: 29 / 255, blue: 31 / 255)
    static let rimStroke = Color.white.opacity(0.10)
    static let accentCyan = Color(red: 41 / 255, green: 151 / 255, blue: 255 / 255) // Apple Blue #2997FF
    static let accentIndigo = Color(red: 41 / 255, green: 151 / 255, blue: 255 / 255)
    static let recordingCoral = Color(red: 255 / 255, green: 69 / 255, blue: 58 / 255) // Apple System Red #FF453A
    static let warningAmber = Color(red: 255 / 255, green: 159 / 255, blue: 10 / 255) // #FF9F0A
    static let successEmerald = Color(red: 48 / 255, green: 209 / 255, blue: 88 / 255) // #30D158
    static let textPrimary = Color(red: 245 / 255, green: 245 / 255, blue: 247 / 255) // #F5F5F7
    static let textSecondary = Color(red: 134 / 255, green: 134 / 255, blue: 139 / 255) // #86868B

    static var accentGradient: LinearGradient {
        LinearGradient(
            colors: [accentCyan, accentCyan],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }
}

/// Apple Watch 双页主界面（1:1 对照 05-apple-watch-companion.png）：
/// 第 1 页：无界纯黑 OLED + 双层精密同心环 + 7 段声波脉冲核心 + 底部同步胶囊
/// 第 2 页：同步自手机的通知中心（报错支持「一键修复」「探明原因」快捷回复）
struct WatchRecorderHomeView: View {
    @ObservedObject var recorder: WatchDiaryRecorder
    @ObservedObject var notifications: WatchNotificationStore
    @State private var selectedPage: Int = 0
    @State private var pulseRing: Bool = false

    var body: some View {
        TabView(selection: $selectedPage) {
            recorderPage.tag(0)
            WatchNotificationsPageView(notifications: notifications).tag(1)
        }
        .tabViewStyle(.page)
        .background(WatchLunaPalette.background.ignoresSafeArea())
        .onChange(of: selectedPage) { _, newValue in
            if newValue == 1 {
                notifications.markAllRead()
            }
        }
    }

    private var recorderPage: some View {
        VStack(spacing: 6) {
            header
            Spacer(minLength: 2)
            primaryRecordButton
            Spacer(minLength: 2)
            footer
        }
        .padding(.horizontal, 6)
        .padding(.bottom, 2)
        .background(WatchLunaPalette.background.ignoresSafeArea())
        .onAppear {
            updatePulseAnimation(active: recorder.isAllDayActive)
        }
        .onChange(of: recorder.isAllDayActive) { _, active in
            updatePulseAnimation(active: active)
        }
    }

    private func updatePulseAnimation(active: Bool) {
        if active {
            pulseRing = false
            withAnimation(.easeOut(duration: 1.4).repeatForever(autoreverses: false)) {
                pulseRing = true
            }
        } else {
            withAnimation(.easeOut(duration: 0.25)) {
                pulseRing = false
            }
        }
    }

    // MARK: - 顶部：状态点 + 阶段文案 + 等宽计时 + 未读计数小圆标
    private var header: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(statusColor)
                .frame(width: 6.5, height: 6.5)
            Text(recorder.phase.label)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(WatchLunaPalette.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            Spacer(minLength: 4)
            Text(formattedDuration(recorder.currentSegmentElapsed))
                .font(.system(size: 13, weight: .semibold, design: .monospaced))
                .foregroundStyle(WatchLunaPalette.textPrimary)
            if notifications.unreadCount > 0 {
                Button {
                    selectedPage = 1
                } label: {
                    Text("\(notifications.unreadCount)")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundStyle(WatchLunaPalette.textSecondary)
                        .frame(width: 18, height: 18)
                        .background(WatchLunaPalette.elevatedCapsule, in: Circle())
                        .overlay(Circle().strokeBorder(WatchLunaPalette.rimStroke, lineWidth: 0.5))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 4)
    }

    // MARK: - 居中双层精密同心环 + 7 段声波脉冲录音核心（88pt）
    private var primaryRecordButton: some View {
        let isRecording = recorder.isAllDayActive
        let coreFill = isRecording ? WatchLunaPalette.recordingCoral : WatchLunaPalette.elevatedCapsule
        let outerRingColor = isRecording ? WatchLunaPalette.recordingCoral : WatchLunaPalette.accentCyan

        return Button {
            recorder.toggleAllDayRecording()
        } label: {
            ZStack {
                // 最外层精密静态细环
                Circle()
                    .stroke(Color.white.opacity(0.09), lineWidth: 0.75)
                    .frame(width: 118, height: 118)

                // 中层同心细环（录音中呈红环呼吸扩展）
                Circle()
                    .stroke(outerRingColor.opacity(isRecording ? 0.42 : 0.22), lineWidth: 1.0)
                    .frame(width: 102, height: 102)

                if isRecording {
                    Circle()
                        .stroke(WatchLunaPalette.recordingCoral.opacity(pulseRing ? 0.0 : 0.45), lineWidth: 1.5)
                        .frame(width: 96, height: 96)
                        .scaleEffect(pulseRing ? 1.32 : 1.0)
                }

                // 88pt 实心圆核 + 7 段声波脉冲
                ZStack {
                    Circle()
                        .fill(coreFill)
                        .frame(width: 84, height: 84)
                        .overlay(
                            Circle().strokeBorder(
                                isRecording ? Color.white.opacity(0.14) : WatchLunaPalette.rimStroke,
                                lineWidth: 0.75
                            )
                        )

                    if isRecording {
                        WatchRecordingWaveBars(barColor: .white)
                    } else {
                        // 待机态 7 段静态对称声波图标
                        HStack(alignment: .center, spacing: 3) {
                            let heights: [CGFloat] = [8, 15, 22, 28, 22, 15, 8]
                            ForEach(0..<heights.count, id: \.self) { idx in
                                Capsule()
                                    .fill(idx == 3 ? WatchLunaPalette.accentCyan : WatchLunaPalette.textPrimary)
                                    .frame(width: 3, height: heights[idx])
                            }
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isRecording ? "停止录音" : "开始录音")
    }

    // MARK: - 底部同步状态胶囊（#1D1D1F）
    private var footer: some View {
        Button {
            if recorder.isAllDayActive {
                recorder.splitAndTransferNow()
            } else {
                recorder.retryPendingTransfers()
            }
        } label: {
            HStack(spacing: 5) {
                Circle()
                    .fill(recorder.pendingTransferCount > 0 ? WatchLunaPalette.warningAmber : WatchLunaPalette.successEmerald)
                    .frame(width: 5.5, height: 5.5)
                Text(
                    recorder.pendingTransferCount > 0
                        ? "待传 \(recorder.pendingTransferCount) · 今日 \(recorder.todaySegmentCount) 段"
                        : "已同步 · 今日 \(recorder.todaySegmentCount) 段"
                )
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .foregroundStyle(WatchLunaPalette.textSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 5)
            .background(WatchLunaPalette.elevatedCapsule, in: Capsule())
            .overlay(Capsule().strokeBorder(WatchLunaPalette.rimStroke, lineWidth: 0.5))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(recorder.isAllDayActive ? "立刻传回当前这段" : "补传待回传内容")
    }

    private var statusColor: Color {
        switch recorder.phase {
        case .recording: return WatchLunaPalette.recordingCoral
        case .waitingTransfer: return WatchLunaPalette.warningAmber
        case .permissionDenied, .error: return WatchLunaPalette.warningAmber
        case .idle: return WatchLunaPalette.successEmerald
        }
    }

    private func formattedDuration(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds))
        return String(format: "%02d:%02d", total / 60, total % 60)
    }
}

// MARK: - 手表录音中 7 段声波脉冲条（12fps 低功耗纯白声波）
private struct WatchRecordingWaveBars: View {
    let barColor: Color

    private let baseProfile: [Double] = [0.35, 0.65, 0.88, 1.0, 0.88, 0.65, 0.35]

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 12.0, paused: false)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            HStack(alignment: .center, spacing: 3) {
                ForEach(0..<7, id: \.self) { idx in
                    let phase = t * 6.0 + Double(idx) * 0.85
                    let wave = 0.45 + 0.55 * ((sin(phase) + 1.0) / 2.0)
                    let h = max(6.0, CGFloat(baseProfile[idx] * wave) * 28.0)
                    Capsule()
                        .fill(barColor)
                        .frame(width: 3, height: h)
                }
            }
            .frame(height: 30)
        }
        .drawingGroup()
        .accessibilityHidden(true)
    }
}

// MARK: - 手表端同步通知页（深空舱面时间轴 + 报错一键修复 / 探明原因）
private struct WatchNotificationsPageView: View {
    @ObservedObject var notifications: WatchNotificationStore

    var body: some View {
        NavigationStack {
            Group {
                if notifications.items.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "moon.stars.fill")
                            .font(.title3)
                            .foregroundStyle(WatchLunaPalette.accentGradient)
                        Text("暂无手机同步通知")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(WatchLunaPalette.textPrimary)
                        Text("手机端收到红灯、任务报错或离线提醒时会同步到这里")
                            .font(.caption2)
                            .foregroundStyle(WatchLunaPalette.textSecondary)
                            .multilineTextAlignment(.center)
                    }
                    .padding(.horizontal, 10)
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 8) {
                            if let banner = notifications.statusBanner, !banner.isEmpty {
                                Text(banner)
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(WatchLunaPalette.successEmerald)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 5)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(
                                        WatchLunaPalette.successEmerald.opacity(0.14),
                                        in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                                            .strokeBorder(WatchLunaPalette.successEmerald.opacity(0.35), lineWidth: 0.6)
                                    )
                            }
                            ForEach(notifications.items) { item in
                                alertCard(item)
                            }
                        }
                        .padding(.horizontal, 4)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(WatchLunaPalette.background.ignoresSafeArea())
            .navigationTitle("通知")
        }
    }

    private func alertCard(_ item: WatchAlertItem) -> some View {
        let dotColor = item.isError ? WatchLunaPalette.recordingCoral : WatchLunaPalette.accentCyan
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Circle()
                    .fill(dotColor)
                    .frame(width: 6, height: 6)
                    .shadow(color: dotColor.opacity(0.75), radius: 2.5)
                Text(item.title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(WatchLunaPalette.textPrimary)
                    .lineLimit(2)
            }
            if !item.body.isEmpty {
                Text(item.body)
                    .font(.caption2)
                    .foregroundStyle(WatchLunaPalette.textSecondary)
                    .lineLimit(3)
            }
            if let status = item.actionStatus, !status.isEmpty {
                Text(status)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(WatchLunaPalette.successEmerald)
            }
            if item.isError {
                HStack(spacing: 6) {
                    Button {
                        notifications.sendQuickAction(for: item, action: "fix")
                    } label: {
                        Text("一键修复")
                            .font(.caption2.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 5)
                            .background(WatchLunaPalette.recordingCoral.opacity(0.88), in: Capsule())
                            .foregroundStyle(.white)
                    }
                    .buttonStyle(.plain)
                    Button {
                        notifications.sendQuickAction(for: item, action: "investigate")
                    } label: {
                        Text("探明原因")
                            .font(.caption2.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 5)
                            .background(WatchLunaPalette.accentGradient, in: Capsule())
                            .foregroundStyle(.white)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(WatchLunaPalette.cardSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(
                    item.isError ? WatchLunaPalette.recordingCoral.opacity(0.40) : WatchLunaPalette.rimStroke,
                    lineWidth: 0.6
                )
        )
    }
}
