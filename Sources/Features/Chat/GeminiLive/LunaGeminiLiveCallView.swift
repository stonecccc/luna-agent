import SwiftUI

// MARK: - 极简实时语音通话视图（遵循苹果 PM 8 条硬原则：零门槛、≤2 主按钮、纯人话、即时声波与后台派活胶囊）

public struct LunaGeminiLiveCallView: View {
    let botDisplayName: String
    let threadId: String
    let botId: String
    let onRefreshChatThread: @MainActor () async -> Void
    let onDismiss: () -> Void

    @State private var session: LunaGeminiLiveSession
    @State private var pulsePhase = false
    @State private var showDirectKeySheet = false
    @State private var directKeyDraft = ""

    public init(
        botDisplayName: String,
        threadId: String,
        botId: String,
        onRefreshChatThread: @escaping @MainActor () async -> Void,
        onDismiss: @escaping () -> Void
    ) {
        self.botDisplayName = botDisplayName
        self.threadId = threadId
        self.botId = botId
        self.onRefreshChatThread = onRefreshChatThread
        self.onDismiss = onDismiss
        self._session = State(initialValue: LunaGeminiLiveSession(
            botDisplayName: botDisplayName,
            threadId: threadId,
            botId: botId,
            onRefreshChatThread: onRefreshChatThread
        ))
    }

    private var activeLevel: Double {
        if session.isMuted { return 0 }
        switch session.snapshot.phase {
        case .speaking:
            return Double(max(session.outputLevel, 0.14))
        case .listening:
            return Double(max(session.inputLevel, 0.05))
        default:
            return 0
        }
    }

    private var orbTint: Color {
        if session.isMuted { return LunaColors.secondaryText }
        switch session.snapshot.phase {
        case .speaking:
            return LunaColors.accent
        case .listening:
            return LunaColors.success
        case .connecting, .reconnecting:
            return LunaColors.warning
        case .sleeping, .ended, .idle:
            return LunaColors.secondaryText
        case .failed:
            return LunaColors.danger
        }
    }

    public var body: some View {
        ZStack {
            LunaColors.background.ignoresSafeArea()

            VStack(spacing: 0) {
                headerBar
                    .padding(.horizontal, 20)
                    .padding(.top, 16)

                if let warning = session.snapshot.idleWarningMessage, !warning.isEmpty {
                    idleWarningBanner(warning)
                        .padding(.horizontal, 20)
                        .padding(.top, 12)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }

                if let notice = session.snapshot.transientNotice, !notice.isEmpty {
                    transientNoticeBanner(notice)
                        .padding(.horizontal, 20)
                        .padding(.top, 10)
                        .transition(.opacity)
                }

                Spacer(minLength: 16)

                voiceOrbSection

                if !session.snapshot.toolCapsules.isEmpty {
                    toolCapsulesStrip
                        .padding(.horizontal, 20)
                        .padding(.top, 18)
                }

                transcriptSection
                    .padding(.horizontal, 20)
                    .padding(.top, 18)

                Spacer(minLength: 16)

                bottomControlsArea
                    .padding(.horizontal, 24)
                    .padding(.bottom, 28)
            }
        }
        .animation(LunaMotion.snappy, value: session.snapshot.phase)
        .animation(LunaMotion.snappy, value: session.snapshot.idleWarningMessage)
        .animation(LunaMotion.snappy, value: session.snapshot.toolCapsules)
        .task {
            withAnimation(.easeInOut(duration: 1.6).repeatForever(autoreverses: true)) {
                pulsePhase = true
            }
            await session.startCall()
        }
        .onDisappear {
            session.cleanupOnDismiss()
        }
        .sheet(isPresented: $showDirectKeySheet) {
            directKeyConfigSheet
        }
        #if os(macOS)
        .frame(minWidth: 420, idealWidth: 460, minHeight: 560, idealHeight: 620)
        #endif
    }

    // MARK: - 顶部状态栏

    private var headerBar: some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text(botDisplayName.isEmpty ? "实时语音" : "\(botDisplayName) · 实时语音")
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(LunaColors.primaryText)
                HStack(spacing: 6) {
                    Circle()
                        .fill(orbTint)
                        .frame(width: 7, height: 7)
                    Text(statusSubtitle)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(LunaColors.secondaryText)
                }
            }

            Spacer()

            if session.callDurationSeconds > 0 {
                Text(session.formattedDuration)
                    .font(.caption.monospacedDigit().weight(.medium))
                    .foregroundStyle(LunaColors.secondaryText)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(LunaColors.surfacePrimary, in: Capsule())
            }
        }
    }

    private var statusSubtitle: String {
        if session.isMuted && session.snapshot.phase.isActive {
            return "已静音，点下方麦克风可恢复说话"
        }
        return session.snapshot.phase.userFacingStatusText
    }

    // MARK: - 90 秒静音休眠温和提示条

    private func idleWarningBanner(_ message: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "moon.zzz.fill")
                .font(.subheadline)
                .foregroundStyle(LunaColors.warning)
            Text(message)
                .font(.footnote)
                .foregroundStyle(LunaColors.primaryText)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(LunaColors.warning.opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(LunaColors.warning.opacity(0.28), lineWidth: 0.75)
        )
    }

    private func transientNoticeBanner(_ message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "info.circle.fill")
                .font(.footnote)
                .foregroundStyle(LunaColors.accent)
            Text(message)
                .font(.footnote)
                .foregroundStyle(LunaColors.secondaryText)
            Spacer(minLength: 4)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(LunaColors.surfacePrimary, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    // MARK: - 动态声波主视觉

    private var voiceOrbSection: some View {
        VStack(spacing: 18) {
            ZStack {
                // 外层呼吸光环
                Circle()
                    .fill(orbTint.opacity(session.snapshot.phase.isActive ? 0.14 : 0.06))
                    .frame(
                        width: 156 + CGFloat(activeLevel * 38) + (pulsePhase && session.snapshot.phase.isActive ? 10 : 0),
                        height: 156 + CGFloat(activeLevel * 38) + (pulsePhase && session.snapshot.phase.isActive ? 10 : 0)
                    )
                    .animation(.easeOut(duration: 0.14), value: activeLevel)

                // 中层声波环
                Circle()
                    .strokeBorder(orbTint.opacity(session.snapshot.phase.isActive ? 0.35 : 0.14), lineWidth: 1.5)
                    .frame(
                        width: 126 + CGFloat(activeLevel * 20),
                        height: 126 + CGFloat(activeLevel * 20)
                    )
                    .animation(.easeOut(duration: 0.12), value: activeLevel)

                // 核心球体 + 动态竖条声波
                Circle()
                    .fill(orbTint.opacity(0.18))
                    .frame(width: 108, height: 108)
                    .overlay {
                        if session.snapshot.phase == .connecting || session.snapshot.phase == .reconnecting {
                            ProgressView()
                                .controlSize(.regular)
                                .tint(orbTint)
                        } else if session.snapshot.phase == .sleeping {
                            Image(systemName: "moon.zzz.fill")
                                .font(.largeTitle.weight(.medium))
                                .foregroundStyle(LunaColors.secondaryText)
                        } else if case .failed = session.snapshot.phase {
                            Image(systemName: "wifi.exclamationmark")
                                .font(.largeTitle.weight(.medium))
                                .foregroundStyle(LunaColors.danger)
                        } else {
                            LunaLiveWaveformBars(
                                level: activeLevel,
                                isMuted: session.isMuted,
                                tint: orbTint
                            )
                        }
                    }
            }
            .frame(height: 196)

            if case .failed(let reason) = session.snapshot.phase {
                Text(reason)
                    .font(.subheadline)
                    .foregroundStyle(LunaColors.primaryText)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
            } else if session.snapshot.phase == .sleeping, let sleepMsg = session.snapshot.sleepNoticeMessage {
                Text(sleepMsg)
                    .font(.subheadline)
                    .foregroundStyle(LunaColors.secondaryText)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
            }
        }
    }

    // MARK: - 异步工具后台派活状态胶囊（Phase 2，不阻塞继续说话）

    private var toolCapsulesStrip: some View {
        VStack(spacing: 8) {
            ForEach(session.snapshot.toolCapsules.suffix(3)) { capsule in
                HStack(spacing: 10) {
                    Group {
                        switch capsule.status {
                        case .running, .dispatched:
                            ProgressView()
                                .controlSize(.mini)
                                .tint(LunaColors.accent)
                        case .completed:
                            Image(systemName: "checkmark.circle.fill")
                                .font(.footnote)
                                .foregroundStyle(LunaColors.success)
                        case .failed:
                            Image(systemName: "exclamationmark.circle.fill")
                                .font(.footnote)
                                .foregroundStyle(LunaColors.warning)
                        }
                    }
                    .frame(width: 16)

                    Text(capsule.displayText)
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(LunaColors.primaryText)
                        .lineLimit(2)

                    Spacer(minLength: 4)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background(LunaColors.surfacePrimary, in: Capsule())
                .overlay(
                    Capsule()
                        .strokeBorder(
                            capsule.status.isInFlight ? LunaColors.accent.opacity(0.32) : LunaColors.border,
                            lineWidth: 0.75
                        )
                )
            }
        }
    }

    // MARK: - 实时双端语音转写字幕

    private var transcriptSection: some View {
        Group {
            if !session.snapshot.transcripts.isEmpty {
                ScrollViewReader { proxy in
                    ScrollView(.vertical, showsIndicators: false) {
                        LazyVStack(alignment: .leading, spacing: 10) {
                            ForEach(session.snapshot.transcripts) { line in
                                HStack(alignment: .top, spacing: 8) {
                                    Text(line.role == .user ? "你" : (botDisplayName.isEmpty ? "助手" : botDisplayName))
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(line.role == .user ? LunaColors.secondaryText : LunaColors.accent)
                                        .frame(width: 44, alignment: .trailing)
                                        .padding(.top, 2)

                                    Text(line.text)
                                        .font(.subheadline)
                                        .foregroundStyle(line.isFinal ? LunaColors.primaryText : LunaColors.secondaryText)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                                .id(line.id)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                    .frame(maxHeight: 190)
                    .onChange(of: session.snapshot.transcripts.last?.text) { _, _ in
                        if let lastId = session.snapshot.transcripts.last?.id {
                            withAnimation(.easeOut(duration: 0.18)) {
                                proxy.scrollTo(lastId, anchor: .bottom)
                            }
                        }
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .background(LunaColors.surfacePrimary.opacity(0.75), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
        }
    }

    // MARK: - 底部极简控制区（最多 2 个主操作按钮）

    private var bottomControlsArea: some View {
        Group {
            switch session.snapshot.phase {
            case .failed, .sleeping, .ended:
                HStack(spacing: 14) {
                    if case .failed = session.snapshot.phase, session.needsDirectKeyConfiguration {
                        Button {
                            LunaHaptics.light()
                            directKeyDraft = ""
                            showDirectKeySheet = true
                        } label: {
                            Label("填写语音密钥", systemImage: "key.fill")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 14)
                                .background(LunaColors.accent, in: Capsule())
                        }
                        .buttonStyle(LunaTactileButtonStyle(scale: 0.96))
                    } else {
                        Button {
                            LunaHaptics.light()
                            Task { await session.reconnect() }
                        } label: {
                            Label(session.snapshot.phase == .sleeping ? "继续通话" : "重新连接", systemImage: "arrow.clockwise")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 14)
                                .background(LunaColors.accent, in: Capsule())
                        }
                        .buttonStyle(LunaTactileButtonStyle(scale: 0.96))
                    }

                    Button {
                        LunaHaptics.light()
                        Task {
                            await onRefreshChatThread()
                            onDismiss()
                        }
                    } label: {
                        Text("返回对话")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(LunaColors.primaryText)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .background(LunaColors.surfaceElevated, in: Capsule())
                    }
                    .buttonStyle(LunaTactileButtonStyle(scale: 0.96))
                }

            default:
                HStack(spacing: 36) {
                    // 静音 / 取消静音
                    VStack(spacing: 8) {
                        Button {
                            LunaHaptics.selection()
                            session.toggleMute()
                        } label: {
                            Image(systemName: session.isMuted ? "mic.slash.fill" : "mic.fill")
                                .font(.title2.weight(.semibold))
                                .foregroundStyle(session.isMuted ? .white : LunaColors.primaryText)
                                .frame(width: 64, height: 64)
                                .background(
                                    session.isMuted ? LunaColors.warning : LunaColors.surfaceElevated,
                                    in: Circle()
                                )
                        }
                        .buttonStyle(LunaTactileButtonStyle(scale: 0.92))
                        .disabled(session.isEnding)

                        Text(session.isMuted ? "取消静音" : "静音")
                            .font(.caption)
                            .foregroundStyle(LunaColors.secondaryText)
                    }

                    // 挂断并保存摘要
                    VStack(spacing: 8) {
                        Button {
                            LunaHaptics.light()
                            Task {
                                await session.endCall()
                                onDismiss()
                            }
                        } label: {
                            Group {
                                if session.isEnding {
                                    ProgressView()
                                        .tint(.white)
                                } else {
                                    Image(systemName: "phone.down.fill")
                                        .font(.title2.weight(.semibold))
                                        .foregroundStyle(.white)
                                }
                            }
                            .frame(width: 64, height: 64)
                            .background(LunaColors.danger, in: Circle())
                        }
                        .buttonStyle(LunaTactileButtonStyle(scale: 0.92))
                        .disabled(session.isEnding)

                        Text(session.isEnding ? "正在保存…" : "挂断")
                            .font(.caption)
                            .foregroundStyle(LunaColors.secondaryText)
                    }
                }
            }
        }
    }
    private var directKeyConfigSheet: some View {
        NavigationStack {
            Form {
                Section {
                    SecureField("粘贴你的 Google 语音密钥", text: $directKeyDraft)
                        .textContentType(.password)
                        #if os(iOS)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        #endif
                } header: {
                    Text("实时语音密钥")
                } footer: {
                    Text("仅保存在本机钥匙串中，用于直接接通实时语音通话，不会上传或分享给第三方。")
                }

                Section {
                    Button {
                        let key = directKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !key.isEmpty else { return }
                        showDirectKeySheet = false
                        Task {
                            await session.saveDirectGoogleKeyAndReconnect(key)
                        }
                    } label: {
                        Text("保存并开始通话")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                    }
                    .disabled(directKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .navigationTitle("配置实时语音")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { showDirectKeySheet = false }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 360, idealWidth: 400, minHeight: 240, idealHeight: 260)
        #endif
    }
}

// MARK: - 轻量动态声波条

private struct LunaLiveWaveformBars: View {
    let level: Double
    let isMuted: Bool
    let tint: Color

    private let weights: [Double] = [0.45, 0.78, 1.0, 0.82, 0.5]

    var body: some View {
        HStack(spacing: 5) {
            ForEach(Array(weights.enumerated()), id: \.offset) { _, weight in
                let barHeight = isMuted ? 8.0 : max(10.0, min(46.0, 10.0 + level * 38.0 * weight))
                Capsule()
                    .fill(tint)
                    .frame(width: 5, height: barHeight)
                    .animation(.easeOut(duration: 0.1), value: barHeight)
            }
        }
    }
}
