import LunaWatchCore
import SwiftUI

enum WatchRootTab: Int, Hashable {
    case record = 0
    case mood = 1
    case settings = 2
}

// MARK: - 手表端三屏竖滑主容器 + 第 1 屏「一键录音」

struct WatchRecorderHomeView: View {
    @Bindable var recorder: WatchDiaryRecorder
    @Bindable var mood: WatchMoodManager
    var notifications: WatchNotificationStore
    @Binding var selectedTab: WatchRootTab

    @Environment(\.isLuminanceReduced) private var isLuminanceReduced
    @State private var showCancelConfirm = false

    var body: some View {
        TabView(selection: $selectedTab) {
            recordPrimaryPage
                .tag(WatchRootTab.record)

            WatchMoodPageView(mood: mood)
                .tag(WatchRootTab.mood)

            WatchQuickSettingsView(
                recorder: recorder,
                mood: mood,
                notifications: notifications
            )
            .tag(WatchRootTab.settings)
        }
        .tabViewStyle(.verticalPage)
        .background(Color.black.ignoresSafeArea())
        .confirmationDialog(
            "放弃这段 \(formatClock(recorder.currentSegmentElapsed)) 录音？",
            isPresented: $showCancelConfirm,
            titleVisibility: .visible
        ) {
            Button("放弃录音", role: .destructive) {
                recorder.cancelCurrentRecording()
            }
            Button("继续录音", role: .cancel) {}
        }
    }

    // MARK: - 第 1 屏：一键录音（纯黑 OLED + 1 个主操作）

    private var recordPrimaryPage: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if isLuminanceReduced, recorder.isAllDayActive {
                aodRecordingView
            } else {
                switch recorder.phase {
                case .savedOffline:
                    offlineSavedCard
                case let .interrupted(saved):
                    interruptedRecoveryCard(savedDuration: saved)
                case .storageNearLimit:
                    storageLimitCard
                case .permissionDenied:
                    permissionDeniedCard
                case .idle, .recording, .savedOnline:
                    mainRecordCanvas
                }
            }
        }
    }

    private var mainRecordCanvas: some View {
        VStack(spacing: 0) {
            topStatusBar
                .padding(.top, 2)

            Spacer(minLength: 4)

            centerRecordButton

            Spacer(minLength: 6)

            bottomSafetyStrip
                .padding(.bottom, 2)
        }
        .padding(.horizontal, 10)
    }

    private var topStatusBar: some View {
        HStack(spacing: 6) {
            if recorder.isAllDayActive {
                HStack(spacing: 5) {
                    Circle()
                        .fill(WatchMoodPalette.recordRed)
                        .frame(width: 7, height: 7)
                    Text("录音中")
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .foregroundStyle(WatchMoodPalette.titaniumPrimary)
                }
                Spacer(minLength: 4)
                Text(formatClock(recorder.currentSegmentElapsed))
                    .font(.system(size: 15, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(WatchMoodPalette.titaniumPrimary)
            } else {
                Text(idleStatusLabel)
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .foregroundStyle(WatchMoodPalette.titaniumSecondary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                moodJumpCapsule
            }
        }
        .frame(height: 24)
    }

    private var idleStatusLabel: String {
        if case .savedOnline = recorder.phase {
            return "已发手机整理"
        }
        if !recorder.pendingQueue.isEmpty {
            return "\(recorder.pendingQueue.count) 条待传手机"
        }
        return "准备就绪"
    }

    private var moodJumpCapsule: some View {
        let tier = mood.snapshot.tier
        let label = mood.displayAsMood ? tier
            .shortLabel : (mood.snapshot.latestHRVMs.map { "\(Int($0.rounded()))" } ?? tier.shortLabel)
        return Button {
            withAnimation(.easeInOut(duration: 0.2)) {
                selectedTab = .mood
            }
        } label: {
            HStack(spacing: 4) {
                Circle()
                    .fill(WatchMoodPalette.primaryColor(for: tier))
                    .frame(width: 6, height: 6)
                Text(label)
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(WatchMoodPalette.titaniumPrimary)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(WatchMoodPalette.titaniumSurface, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("查看此刻心情")
    }

    private var centerRecordButton: some View {
        let isRecording = recorder.isAllDayActive
        let outerRingScale = isRecording ? CGFloat(1.06 + recorder.meterLevel * 0.20) : 1.0

        return Button {
            recorder.toggleAllDayRecording()
        } label: {
            ZStack {
                if isRecording {
                    Circle()
                        .stroke(WatchMoodPalette.recordRed.opacity(0.28), lineWidth: 2)
                        .frame(width: 96, height: 96)
                        .scaleEffect(outerRingScale)
                        .animation(.easeOut(duration: 0.16), value: recorder.meterLevel)

                    Circle()
                        .fill(WatchMoodPalette.recordRed.opacity(0.16))
                        .frame(width: 88, height: 88)

                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(WatchMoodPalette.recordRed)
                        .frame(width: 34, height: 34)
                } else {
                    Circle()
                        .fill(WatchMoodPalette.appleBlue)
                        .frame(width: 88, height: 88)

                    Image(systemName: "mic.fill")
                        .font(.system(size: 32, weight: .semibold))
                        .foregroundStyle(.white)
                }
            }
            .frame(width: 106, height: 106)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isRecording ? "停止录音并保存" : "开始录音")
    }

    private var bottomSafetyStrip: some View {
        HStack(spacing: 8) {
            if recorder.isAllDayActive {
                Button {
                    if recorder.currentSegmentElapsed > 10 {
                        showCancelConfirm = true
                    } else {
                        recorder.cancelCurrentRecording()
                    }
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(WatchMoodPalette.titaniumSecondary)
                        .frame(width: 26, height: 26)
                        .background(WatchMoodPalette.titaniumSurface, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("取消录音")

                Spacer(minLength: 2)

                HStack(spacing: 5) {
                    Circle()
                        .fill(
                            recorder.isSegmentProtected ? WatchMoodPalette.safeGreen : WatchMoodPalette
                                .titaniumSecondary
                        )
                        .frame(width: 6, height: 6)
                    Text(recorder.isSegmentProtected ? "已分段自动保护" : (recorder.isSilenceSkipping ? "静默省电中" : "正在录音"))
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .foregroundStyle(
                            recorder.isSegmentProtected ? WatchMoodPalette.safeGreen : WatchMoodPalette
                                .titaniumSecondary
                        )
                        .lineLimit(1)
                }
            } else if case .savedOnline = recorder.phase {
                Label("已保存 · 正在发给手机整理", systemImage: "checkmark.circle.fill")
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(WatchMoodPalette.safeGreen)
                    .lineLimit(1)
            } else if !recorder.pendingQueue.isEmpty {
                Text("已存在手表里 · 连上手机自动传")
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(WatchMoodPalette.titaniumSecondary)
                    .lineLimit(1)
            } else {
                Text("点击开始 · 抬腕即录")
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(WatchMoodPalette.titaniumSecondary)
            }
        }
        .frame(height: 26)
    }

    // MARK: - 息屏常亮低功耗录音态

    private var aodRecordingView: some View {
        VStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(WatchMoodPalette.recordRed.opacity(0.65), lineWidth: 1.2)
                .frame(width: 112, height: 52)
                .overlay {
                    Text(formatClock(recorder.currentSegmentElapsed))
                        .font(.system(size: 24, weight: .semibold, design: .rounded).monospacedDigit())
                        .foregroundStyle(WatchMoodPalette.titaniumPrimary.opacity(0.85))
                }
            Text("持续录音中")
                .font(.system(size: 12, weight: .medium, design: .rounded))
                .foregroundStyle(WatchMoodPalette.titaniumSecondary)
        }
    }

    // MARK: - 断连安全保存与异常大白话退路卡片（零红框报错）

    private var offlineSavedCard: some View {
        VStack(spacing: 10) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 32))
                .foregroundStyle(WatchMoodPalette.safeGreen)
            Text("已安全存在手表里")
                .font(.system(size: 15, weight: .semibold, design: .rounded))
                .foregroundStyle(WatchMoodPalette.titaniumPrimary)
            Text("靠近手机后会自动传过去整理")
                .font(.system(size: 12, design: .rounded))
                .foregroundStyle(WatchMoodPalette.titaniumSecondary)
                .multilineTextAlignment(.center)
            Button("好的") {
                recorder.dismissTransientBanner()
            }
            .buttonStyle(.borderedProminent)
            .tint(WatchMoodPalette.appleBlue)
            .controlSize(.small)
        }
        .padding(.horizontal, 12)
    }

    private func interruptedRecoveryCard(savedDuration: TimeInterval) -> some View {
        VStack(spacing: 8) {
            Image(systemName: "waveform.badge.exclamationmark")
                .font(.system(size: 26))
                .foregroundStyle(WatchMoodPalette.primaryColor(for: .tired))
            Text("录音刚刚被打断")
                .font(.system(size: 14, weight: .semibold, design: .rounded))
                .foregroundStyle(WatchMoodPalette.titaniumPrimary)
            Text(savedDuration >= 1 ? "前面 \(formatClock(savedDuration)) 已自动保住。" : "前面内容已自动保住。")
                .font(.system(size: 12, design: .rounded))
                .foregroundStyle(WatchMoodPalette.titaniumSecondary)
                .multilineTextAlignment(.center)
            Button("继续接着录") {
                recorder.resumeAfterInterruption()
            }
            .buttonStyle(.borderedProminent)
            .tint(WatchMoodPalette.appleBlue)
            .controlSize(.small)
            Button("保存已有内容") {
                recorder.keepInterruptedRecordingAndReturnIdle()
            }
            .buttonStyle(.plain)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(WatchMoodPalette.titaniumSecondary)
        }
        .padding(.horizontal, 10)
    }

    private var storageLimitCard: some View {
        VStack(spacing: 8) {
            Image(systemName: "externaldrive.badge.exclamationmark")
                .font(.system(size: 26))
                .foregroundStyle(WatchMoodPalette.primaryColor(for: .tired))
            Text("手表空间快满了")
                .font(.system(size: 14, weight: .semibold, design: .rounded))
                .foregroundStyle(WatchMoodPalette.titaniumPrimary)
            Text("已把旧录音传给手机，清理后可继续录。")
                .font(.system(size: 12, design: .rounded))
                .foregroundStyle(WatchMoodPalette.titaniumSecondary)
                .multilineTextAlignment(.center)
            Button("一键清理已传录音") {
                recorder.cleanDeliveredAudioFiles()
            }
            .buttonStyle(.borderedProminent)
            .tint(WatchMoodPalette.appleBlue)
            .controlSize(.small)
        }
        .padding(.horizontal, 10)
    }

    private var permissionDeniedCard: some View {
        VStack(spacing: 8) {
            Image(systemName: "mic.slash.fill")
                .font(.system(size: 26))
                .foregroundStyle(WatchMoodPalette.primaryColor(for: .tired))
            Text("需要打开麦克风")
                .font(.system(size: 14, weight: .semibold, design: .rounded))
                .foregroundStyle(WatchMoodPalette.titaniumPrimary)
            Text("请在手表「设置 → 隐私 → 麦克风」允许后继续。")
                .font(.system(size: 12, design: .rounded))
                .foregroundStyle(WatchMoodPalette.titaniumSecondary)
                .multilineTextAlignment(.center)
            Button("重新检查权限") {
                Task { await recorder.startAllDayRecording() }
            }
            .buttonStyle(.borderedProminent)
            .tint(WatchMoodPalette.appleBlue)
            .controlSize(.small)
        }
        .padding(.horizontal, 10)
    }

    private func formatClock(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds))
        return String(format: "%02d:%02d", total / 60, total % 60)
    }
}
