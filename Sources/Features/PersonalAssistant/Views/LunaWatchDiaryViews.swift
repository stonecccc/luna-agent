import SwiftUI
import UniformTypeIdentifiers

// MARK: - 手表语音日记视图

struct LunaWatchDiaryHomeView: View {
    var embedded: Bool = false
    private var manager = LunaWatchDiaryManager.shared
    @Bindable private var assistant = PersonalAssistantStore.shared
    @State private var selectedDayKey = ""; @State private var selectedPromptId = ""
    @State private var showSettings = false; @State private var showPromptManager =
        false; @State private var showAudioImporter = false
    @State private var editingSegment: WatchDiarySegment?; @State private var botSendingNotice: String?; @State private var copiedToast: String?

    private var activeDayKey: String { selectedDayKey.isEmpty ? manager.todayKey : selectedDayKey }
    private var daySegments: [WatchDiarySegment] { manager.segments(for: activeDayKey) }
    private var dayNotes: [WatchDiaryGeneratedNote] { manager.notes(for: activeDayKey) }
    private var activePrompt: WatchDiaryPromptTemplate {
        manager.prompts.first { $0.id == selectedPromptId } ?? manager.defaultPrompt
    }

    private var dayCompletedTranscriptsEmpty: Bool {
        !daySegments.contains { !$0.effectiveTranscript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    var body: some View {
        Group {
            if embedded { diaryMainContent } else {
                ScrollView { diaryMainContent.padding(16) }
                #if os(iOS)
                    .safeAreaPadding(.bottom, 96)
                #else
                    .safeAreaPadding(.bottom, 24)
                #endif
                    .background(LunaColors.background).navigationTitle("手表语音日记").navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItemGroup(placement: .topBarTrailing) {
                            Button { showPromptManager = true } label: { Image(systemName: "text.bubble") }
                                .accessibilityLabel("提示词模板")
                            Button { showSettings = true } label: { Image(systemName: "gearshape") }
                                .accessibilityLabel("转写与模型设置")
                        }
                    }
            }
        }
        .onAppear {
            if selectedDayKey.isEmpty { selectedDayKey = manager.todayKey }
            if selectedPromptId.isEmpty { selectedPromptId = manager.defaultPrompt.id }
            manager.clearStaleConnectionErrorIfNeeded()
            manager.activateWatchSession()
            _ = manager.cleanupExpiredAudioFilesIfNeeded()
        }
        .sheet(isPresented: $showSettings) { NavigationStack { LunaWatchDiarySettingsView() } }
        .sheet(isPresented: $showPromptManager) { NavigationStack { LunaWatchDiaryPromptManagerView() } }
        .sheet(item: $editingSegment) { seg in NavigationStack { LunaWatchDiaryTranscriptEditorSheet(segment: seg) } }
        .fileImporter(
            isPresented: $showAudioImporter,
            allowedContentTypes: [.audio, .mpeg4Audio, .wav, .mp3],
            allowsMultipleSelection: false
        ) { res in
            if case let .success(urls) = res,
               let first = urls.first { manager.importAudioFile(from: first); selectedDayKey = manager.todayKey }
        }
    }

    private var diaryMainContent: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let err = manager.lastError, !err.isEmpty {
                let needsPair = !PersonalAssistantConnectionPolicy.isServiceConnected(manager.currentServiceChannel())
                LunaStatusBanner(
                    icon: "exclamationmark.triangle.fill",
                    text: err,
                    tint: LunaColors.danger,
                    actionTitle: needsPair ? "去设置" : nil,
                    onAction: needsPair ? { AppRouter.shared.showGlobalSettingsSheet = true } : nil,
                    onDismiss: { manager.lastError = nil }
                )
            } else if let toast = copiedToast ?? botSendingNotice ?? manager.statusBanner,
                      !toast.isEmpty
            { LunaNoticeBanner(
                title: nil,
                message: toast,
                tone: .accent
            ) }
            if manager.pendingTranscribeCount > 0 {
                HStack(spacing: 10) {
                    Image(systemName: "arrow.triangle.2.circlepath.circle.fill").foregroundStyle(LunaColors.warning)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("有 \(manager.pendingTranscribeCount) 段录音待转写或离线重试").font(.caption.weight(.semibold))
                            .foregroundStyle(LunaColors.primaryText)
                        Text("点击一键全量批量转写并补齐离线队列").font(.caption2).foregroundStyle(LunaColors.secondaryText)
                    }
                    Spacer()
                    Button("全部重试") { Task { await manager.transcribeAllPendingSegments() } }
                        .font(.caption.weight(.semibold)).buttonStyle(.borderedProminent).controlSize(.small)
                }.padding(12).background(
                    LunaColors.warning.opacity(0.10),
                    in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                )
            }
            dayPickerStrip; quickActionBar; summaryActionCard
            if !dayNotes.isEmpty { generatedNotesSection }
            recordingsTimelineSection
        }
    }

    private var dayPickerStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(manager.availableDayKeys, id: \.self) { day in
                    let sel = day == activeDayKey
                    Button { selectedDayKey = day } label: {
                        Text(day == manager.todayKey ? "今天 (\(day.dropFirst(5)))" : day)
                            .font(.subheadline.weight(sel ? .semibold : .regular))
                            .foregroundStyle(sel ? .white : LunaColors.primaryText).padding(.horizontal, 12).padding(
                                .vertical,
                                7
                            )
                            .background(sel ? LunaColors.accent : LunaColors.secondaryBackground, in: Capsule())
                    }.buttonStyle(.plain)
                }
            }
        }
    }

    private var quickActionBar: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                LunaStatusBadge(
                    text: manager.watchConnectionBadgeText,
                    tone: manager.isWatchReachable ? .success : .neutral
                )
                Button { showSettings = true } label: {
                    HStack(spacing: 4) {
                        Text(manager.sttModeBadgeText)
                        Image(systemName: "gearshape.fill").font(.caption2)
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(LunaColors.accent)
                    .padding(.horizontal, 9).padding(.vertical, 4)
                    .background(LunaColors.accent.opacity(0.12), in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("语音转文字设置")
                Spacer()
                if daySegments.contains(where: { $0.status == .pending || $0.status == .failed }) {
                    Button("全部转写") { Task { await manager.transcribeAllPending(for: activeDayKey) } }
                        .font(.caption.weight(.semibold)).foregroundStyle(LunaColors.accent)
                } else {
                    Text(PersonalAssistantRefreshTimeFormatter.label(for: manager.lastUpdatedAt))
                        .font(.caption2.monospacedDigit()).foregroundStyle(LunaColors.secondaryText)
                }
            }
            HStack(spacing: 10) {
                Button {
                    manager.togglePhoneTestRecording(); if manager
                        .isPhoneRecording { selectedDayKey = manager.todayKey }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: manager.isPhoneRecording ? "stop.circle.fill" : "mic.circle.fill")
                        Text(
                            manager
                                .isPhoneRecording ? "结束录音 \(formatDuration(manager.phoneRecordingElapsed))" : "手机录一段"
                        )
                        .font(.subheadline.weight(.semibold))
                    }.frame(maxWidth: .infinity).padding(.vertical, 10).foregroundStyle(.white)
                        .background(
                            manager.isPhoneRecording ? LunaColors.danger : LunaColors.accent,
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                        )
                }.buttonStyle(.plain)
                Button { showAudioImporter = true } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "square.and.arrow.down"); Text("导入音频").font(.subheadline.weight(.semibold))
                    }
                    .frame(maxWidth: .infinity).padding(.vertical, 10).foregroundStyle(LunaColors.primaryText)
                    .background(LunaColors.background, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(
                        LunaColors.separator,
                        lineWidth: 1
                    ))
                }.buttonStyle(.plain)
            }
        }.paSectionCard(padding: 14, radius: 16)
    }

    private var summaryActionCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("文字转待办与总结").font(.headline).foregroundStyle(LunaColors.primaryText); Spacer()
                Text(PersonalAssistantRefreshTimeFormatter.label(for: manager.lastNoteGeneratedAt))
                    .font(.caption2.monospacedDigit()).foregroundStyle(LunaColors.secondaryText)
                Button("管理提示词") { showPromptManager = true }.font(.caption.weight(.semibold))
                    .foregroundStyle(LunaColors.accent)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(manager.prompts) { tpl in
                        let sel = tpl.id == activePrompt.id
                        Button { selectedPromptId = tpl.id } label: {
                            HStack(spacing: 4) {
                                if tpl.isDefault { Image(systemName: "star.fill").font(.caption2) }; Text(tpl.name)
                                    .font(.caption.weight(.semibold))
                            }
                            .foregroundStyle(sel ? .white : LunaColors.primaryText).padding(.horizontal, 11)
                            .padding(
                                .vertical,
                                7
                            )
                            .background(sel ? LunaColors.accent : LunaColors.background, in: Capsule())
                        }.buttonStyle(.plain)
                    }
                }
            }
            HStack(spacing: 10) {
                Button { Task { _ = await manager.generateNote(
                    dayKey: activeDayKey,
                    prompt: activePrompt,
                    targetSegments: daySegments,
                    scopeLabel: "当天全部录音"
                ) } } label: {
                    HStack(spacing: 6) {
                        if manager.isGeneratingNote { ProgressView().tint(.white) }
                        else { Image(systemName: "sparkles") }
                        Text(manager.isGeneratingNote ? "正在整理…" : "按「\(activePrompt.name)」生成")
                            .font(.subheadline.weight(.semibold)).lineLimit(1)
                    }.frame(maxWidth: .infinity).padding(.vertical, 11).foregroundStyle(.white)
                        .background(
                            dayCompletedTranscriptsEmpty ? Color.gray : LunaColors.accent,
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                        )
                }.buttonStyle(.plain).disabled(manager.isGeneratingNote || dayCompletedTranscriptsEmpty)
                Button { Task { await sendDayTranscriptToDiaryBot() } } label: {
                    Text("发给 \(assistant.resolvedDiaryBotName)").font(.subheadline.weight(.semibold)).lineLimit(1)
                        .padding(.horizontal, 12).padding(.vertical, 11).foregroundStyle(LunaColors.accent)
                        .background(
                            LunaColors.accent.opacity(0.12),
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                        )
                }.buttonStyle(.plain).disabled(dayCompletedTranscriptsEmpty)
            }
            if !LunaMausBotStore.shared.bots.isEmpty {
                HStack(spacing: 6) {
                    Text("录音整理助手：\(assistant.resolvedDiaryBotName)").font(.caption2)
                        .foregroundStyle(LunaColors.secondaryText).lineLimit(1); Spacer()
                    PABotSwitchMenu(autoMatchLabel: "自动匹配（优先录音/纪要类）", overrideId: $assistant.diaryBotIdOverride)
                }
            }
        }.paSectionCard(padding: 14, radius: 16)
    }

    private var generatedNotesSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("当天整理结果（\(dayNotes.count)）").font(.headline).foregroundStyle(LunaColors.primaryText); Spacer()
                Text(PersonalAssistantRefreshTimeFormatter.label(for: dayNotes.first?.createdAt))
                    .font(.caption2.monospacedDigit()).foregroundStyle(LunaColors.secondaryText)
            }
            ForEach(dayNotes) { note in
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        LunaStatusBadge(text: note.promptName, tone: .accent); Text(note.scopeLabel).font(.caption)
                            .foregroundStyle(LunaColors.secondaryText); Spacer()
                        Text(LunaFormatters.hm.string(from: note.createdAt)).font(.caption2.monospacedDigit())
                            .foregroundStyle(LunaColors.secondaryText)
                    }
                    Text(note.content).font(.subheadline).foregroundStyle(LunaColors.primaryText)
                        .textSelection(.enabled).fixedSize(
                            horizontal: false,
                            vertical: true
                        )
                    HStack(spacing: 12) {
                        Button {
                            LunaAppServices.shared
                                .copyToClipboard(note.content); copiedToast = "已复制「\(note.promptName)」内容"
                        } label: { Label(
                            "复制",
                            systemImage: "doc.on.doc"
                        ).font(.caption.weight(.semibold)) }
                        ShareLink(item: note.content) {
                            Label("分享", systemImage: "square.and.arrow.up").font(.caption.weight(.semibold))
                        }
                        Button { Task { await sendNoteToDiaryBot(note) } } label: { Label(
                            "发给 \(assistant.resolvedDiaryBotName) 跟进",
                            systemImage: "paperplane.fill"
                        ).font(.caption.weight(.semibold)) }
                        Spacer(); Button(role: .destructive) { manager.deleteNote(id: note.id) } label: {
                            Image(systemName: "trash").font(.caption)
                        }
                    }.foregroundStyle(LunaColors.accent)
                }.paSectionCard(padding: 14, radius: 16)
            }
        }
    }

    private var recordingsTimelineSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("录音时间轴（\(daySegments.count) 段）").font(.headline).foregroundStyle(LunaColors.primaryText); Spacer()
                Text(
                    PersonalAssistantRefreshTimeFormatter
                        .label(for: daySegments.map(\.updatedAt).max() ?? manager.lastUpdatedAt)
                )
                .font(.caption2.monospacedDigit()).foregroundStyle(LunaColors.secondaryText)
            }
            if daySegments.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("这一天还没有收到手表录音").font(.subheadline.weight(.semibold)).foregroundStyle(LunaColors.primaryText)
                    Text("在苹果手表上打开「Luna 个人助理」点开始录音后，每录满 5 分钟就会自动传回手机；也可以先点上方「手机录一段」或「导入音频」体验转写与总结。").font(.caption)
                        .foregroundStyle(LunaColors.secondaryText).fixedSize(
                            horizontal: false,
                            vertical: true
                        )
                }.frame(maxWidth: .infinity, alignment: .leading).paSectionCard(padding: 14)
            } else { ForEach(daySegments) { segmentCard($0) } }
        }
    }

    private func segmentCard(_ seg: WatchDiarySegment) -> some View {
        let hasAudio = manager.hasLocalAudioFile(for: seg)
        let isAudioCleaned = !hasAudio && (seg.audioCleanedAt != nil || seg.status == .completed)
        let isCurrent = hasAudio && manager.playingSegmentId == seg.id
        return VStack(alignment: .leading, spacing: 10) {
            segmentCardHeader(seg, hasAudio: hasAudio, isCurrent: isCurrent, isAudioCleaned: isAudioCleaned)
            if isCurrent {
                segmentPlaybackBar
            }
            if let tag = seg.contextTag, !tag.isEmpty {
                HStack(spacing: 4) {
                    Image(systemName: "location.fill").font(.caption2.weight(.semibold))
                    Text(tag).font(.caption2.weight(.medium)).lineLimit(1)
                }
                .foregroundStyle(LunaColors.accent)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(LunaColors.accent.opacity(0.10), in: Capsule())
            }
            segmentTranscriptBody(seg)
            segmentTierStrip(seg)
            segmentActionRow(seg, hasAudio: hasAudio)
        }
        .paSectionCard(padding: 14, radius: 16)
    }

    private func segmentCardHeader(
        _ seg: WatchDiarySegment,
        hasAudio: Bool,
        isCurrent: Bool,
        isAudioCleaned: Bool
    ) -> some View {
        let isPlaying = isCurrent && manager.isPlayingAudio
        let tone: LunaTone = seg.status == .completed ? .success
            : (seg.status == .failed ? .danger : (seg.status == .transcribing ? .accent : .neutral))
        return HStack(spacing: 8) {
            if hasAudio {
                Button { manager.togglePlayback(for: seg) } label: {
                    Image(systemName: isPlaying ? "pause.circle.fill" : "play.circle.fill")
                        .font(.title2)
                        .foregroundStyle(LunaColors.accent)
                }.buttonStyle(.plain)
            } else {
                Image(systemName: "doc.text.fill")
                    .font(.title3)
                    .foregroundStyle(LunaColors.tertiaryText)
                    .frame(width: 28, height: 28)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(
                    "\(LunaFormatters.hm.string(from: seg.startedAt)) – \(LunaFormatters.hm.string(from: seg.endedAt)) · \(formatDuration(seg.duration))"
                )
                .font(.subheadline.weight(.semibold).monospacedDigit())
                .foregroundStyle(LunaColors.primaryText)
                Text(
                    seg.source
                        .label + (seg.engineUsed.map { " · \($0)" } ?? "") + (isAudioCleaned ? " · 原录音已按设置自动清理" : "")
                )
                .font(.caption2)
                .foregroundStyle(LunaColors.secondaryText)
            }
            Spacer()
            LunaStatusBadge(text: seg.status.label, tone: tone)
        }
    }

    private var segmentPlaybackBar: some View {
        VStack(spacing: 6) {
            Slider(
                value: Binding(get: { manager.playbackCurrentTime }, set: { manager.seekPlayback(to: $0) }),
                in: 0 ... max(manager.playbackDuration, 1)
            )
            .tint(LunaColors.accent)
            HStack(spacing: 10) {
                Text("\(formatClock(manager.playbackCurrentTime)) / \(formatClock(manager.playbackDuration))")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(LunaColors.secondaryText)
                Spacer()
                Button {
                    LunaHaptics.selection()
                    manager.cyclePlaybackRate()
                } label: {
                    Text(String(format: "%.2g×", manager.playbackRate))
                        .font(.caption2.weight(.semibold).monospacedDigit())
                        .foregroundStyle(LunaColors.accent)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(LunaColors.accentSoft, in: Capsule())
                }.buttonStyle(.plain)
                Button { manager.stopPlayback() } label: {
                    Image(systemName: "stop.fill")
                        .font(.caption2)
                        .foregroundStyle(LunaColors.secondaryText)
                        .padding(5)
                        .background(LunaColors.surfaceElevated, in: Circle())
                }.buttonStyle(.plain).accessibilityLabel("停止播放")
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(LunaColors.background, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    @ViewBuilder
    private func segmentTranscriptBody(_ seg: WatchDiarySegment) -> some View {
        if seg.status == .transcribing {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("正在整理文字…").font(.caption).foregroundStyle(LunaColors.secondaryText)
            }
        } else if seg.editedTranscript?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty != false,
                  let turns = seg.speakerTurns, !turns.isEmpty, seg.distinctSpeakerCount > 1
        {
            LunaWatchDiarySpeakerTurnsView(segment: seg)
        } else if !seg.effectiveTranscript.isEmpty {
            Text(seg.effectiveTranscript)
                .font(.subheadline)
                .foregroundStyle(LunaColors.primaryText)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        } else if let err = seg.errorMessage, !err.isEmpty {
            Text(err).font(.caption).foregroundStyle(LunaColors.danger).fixedSize(horizontal: false, vertical: true)
        } else {
            Text("等待整理为文字").font(.caption).foregroundStyle(LunaColors.secondaryText)
        }
    }

    @ViewBuilder
    private func segmentTierStrip(_ seg: WatchDiarySegment) -> some View {
        if let tier = seg.transcriptTier, seg.status == .completed {
            HStack(spacing: 6) {
                let badge = seg.distinctSpeakerCount > 1 ? "\(tier.badgeLabel) · 分 \(seg.distinctSpeakerCount) 人" : tier
                    .badgeLabel
                LunaStatusBadge(text: badge, tone: tier == .apiRefined ? .success : .neutral)
                if seg.needsAPIRefinement == true, tier == .localDraft {
                    Text("已标记重要内容，可一键精细分人")
                        .font(.caption2)
                        .foregroundStyle(LunaColors.secondaryText)
                }
            }
        }
    }

    private func segmentActionRow(_ seg: WatchDiarySegment, hasAudio: Bool) -> some View {
        HStack(spacing: 14) {
            if hasAudio {
                if seg.status == .completed, seg.transcriptTier != .apiRefined {
                    Button { Task { await manager.refineSegmentWithAPI(id: seg.id, userInitiated: true) } } label: {
                        Label("精细分人", systemImage: "person.2.wave.2").font(.caption.weight(.semibold))
                    }.disabled(manager.activeTranscriptionIds.contains(seg.id))
                } else {
                    Button { Task { await manager.transcribeSegment(id: seg.id) } } label: {
                        Label(seg.status == .completed ? "重新整理" : "立即整理", systemImage: "waveform")
                            .font(.caption.weight(.semibold))
                    }.disabled(seg.status == .transcribing)
                }
            }
            Button { editingSegment = seg } label: {
                Label("编辑文字", systemImage: "pencil").font(.caption.weight(.semibold))
            }
            if !seg.effectiveTranscript.isEmpty {
                Button {
                    Task {
                        _ = await manager.generateNote(
                            dayKey: seg.dayKey,
                            prompt: activePrompt,
                            targetSegments: [seg],
                            scopeLabel: "单条片段 \(LunaFormatters.hm.string(from: seg.startedAt))"
                        )
                    }
                } label: {
                    Label("套用提示词", systemImage: "sparkles").font(.caption.weight(.semibold))
                }.disabled(manager.isGeneratingNote)
            }
            Spacer()
            Button(role: .destructive) { manager.deleteSegment(id: seg.id) } label: {
                Image(systemName: "trash").font(.caption)
            }
        }.foregroundStyle(LunaColors.accent)
    }

    private func formatDuration(_ s: TimeInterval) -> String { let t = max(0, Int(s)); return t >= 60 ?
        "\(t / 60)分\(t % 60)秒" : "\(t)秒"
    }

    private func formatClock(_ s: TimeInterval) -> String { let t = max(0, Int(s.rounded())); return String(
        format: "%02d:%02d",
        t / 60,
        t % 60
    ) }

    private func sendToDiaryBot(text: String, successText: (String) -> String) async {
        guard let bot = assistant.resolvedDiaryBot else { botSendingNotice = "尚未连接 AI 服务，请先在设置中扫码配对"; return }
        botSendingNotice = await LunaMausBotStore.shared
            .sendMessage(to: bot, threadId: nil, text: text) ? successText(bot.name) : "发送失败，请确认 AI 服务连接状态"
    }

    private func sendNoteToDiaryBot(_ note: WatchDiaryGeneratedNote) async {
        await sendToDiaryBot(
            text: "【手表语音日记 · \(note.promptName)】\(note.dayKey)\n来自手机端「手表语音日记」的整理结果，请帮我跟进落实或拆解下一步：\n日期：\(note.dayKey)\n范围：\(note.scopeLabel)\n使用模板：\(note.promptName)\n整理正文：\n\(note.content)",
            successText: { "已发给「\($0)」跟进" }
        )
    }

    private func sendDayTranscriptToDiaryBot() async {
        let text = daySegments.sorted { $0.startedAt < $1.startedAt }.filter { !$0.effectiveTranscript.isEmpty }
            .map {
                "[\(LunaFormatters.hm.string(from: $0.startedAt))-\(LunaFormatters.hm.string(from: $0.endedAt))] \($0.effectiveTranscript)"
            }.joined(separator: "\n\n")
        guard !text.isEmpty else { return }
        await sendToDiaryBot(
            text: "【手表语音日记 · \(activePrompt.name)】\(activeDayKey)\n请按以下提示词要求帮我处理今天的手表录音文字，并给出清晰结论和待办：\n提示词要求（\(activePrompt.name)）：\n\(activePrompt.instruction)\n录音文字：\n\(text)",
            successText: { "已把当天录音文字发给「\($0)」整理" }
        )
    }
}
