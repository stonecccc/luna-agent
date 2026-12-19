import SwiftUI

// MARK: - 手表语音日记二级弹窗与设置页（从 LunaWatchDiaryViews 拆出瘦身）

struct LunaWatchDiaryTranscriptEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    private var manager = LunaWatchDiaryManager.shared
    let segment: WatchDiarySegment
    @State private var draftText = ""

    var body: some View {
        Form { Section("修正转写文字") { TextEditor(text: $draftText).frame(minHeight: 200) } }
            .navigationTitle("编辑文字").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        manager.updateSegmentTranscript(id: segment.id, newText: draftText)
                        dismiss()
                    }
                }
            }
            .onAppear { draftText = segment.effectiveTranscript }
    }
}

struct LunaWatchDiaryPromptManagerView: View {
    @Environment(\.dismiss) private var dismiss
    private var manager = LunaWatchDiaryManager.shared
    @State private var editingTemplate: WatchDiaryPromptTemplate?
    @State private var showNewSheet = false

    var body: some View {
        List {
            Section("点击任意模板可编辑内容，左滑可删除") {
                ForEach(manager.prompts) { tpl in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(tpl.name).font(.headline)
                            if tpl.isDefault { LunaStatusBadge(text: "默认", tone: .accent) }
                            Spacer()
                            if !tpl.isDefault {
                                Button("设为默认") { manager.setDefaultPrompt(id: tpl.id) }
                                    .font(.caption.weight(.semibold))
                            }
                        }
                        Text(tpl.instruction).font(.caption).foregroundStyle(LunaColors.secondaryText).lineLimit(3)
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { editingTemplate = tpl }
                    .swipeActions(edge: .trailing) {
                        if manager.prompts.count > 1 {
                            Button("删除", role: .destructive) { manager.deletePrompt(id: tpl.id) }
                        }
                    }
                }
            }
            Section { Button("恢复 4 套内置默认模板") { manager.resetBuiltInPrompts() } }
        }
        .navigationTitle("提示词模板").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("完成") { dismiss() } }
            ToolbarItem(placement: .topBarTrailing) {
                Button { showNewSheet = true } label: { Image(systemName: "plus") }
            }
        }
        .sheet(item: $editingTemplate) { tpl in
            NavigationStack { LunaWatchDiaryPromptEditorSheet(template: tpl, isNew: false) }
        }
        .sheet(isPresented: $showNewSheet) {
            NavigationStack {
                LunaWatchDiaryPromptEditorSheet(
                    template: WatchDiaryPromptTemplate(
                        id: "prompt-custom-\(UUID().uuidString.prefix(6).lowercased())",
                        name: "",
                        instruction: "",
                        isDefault: false,
                        isBuiltIn: false,
                        updatedAt: Date()
                    ),
                    isNew: true
                )
            }
        }
    }
}

struct LunaWatchDiaryPromptEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    private var manager = LunaWatchDiaryManager.shared
    @State var template: WatchDiaryPromptTemplate
    let isNew: Bool

    var body: some View {
        let canSave = !template.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !template.instruction.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        Form {
            Section("模板名称") { TextField("例如：提取明日重点 / 客户沟通要点", text: $template.name) }
            Section("提示词说明") { TextEditor(text: $template.instruction).frame(minHeight: 180) }
            Section { Toggle("设为默认模板", isOn: $template.isDefault) }
        }
        .navigationTitle(isNew ? "新建提示词" : "编辑提示词").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("保存") {
                    guard canSave else { return }
                    template.name = template.name.trimmingCharacters(in: .whitespacesAndNewlines)
                    template.instruction = template.instruction.trimmingCharacters(in: .whitespacesAndNewlines)
                    manager.upsertPrompt(template)
                    dismiss()
                }
                .disabled(!canSave)
            }
        }
    }
}

struct LunaWatchDiarySettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable private var manager = LunaWatchDiaryManager.shared
    @Bindable private var assistant = PersonalAssistantStore.shared
    private var archiveSync = LunaAssistantArchiveSyncService.shared
    private var mausStore = LunaMausBotStore.shared
    @State private var retentionCleanupNotice: String?

    var body: some View {
        Form {
            LunaWatchDiarySTTSettingsSection()
            LunaWatchMoodSettingsSection()

            Section {
                Toggle("收到录音后自动转文字", isOn: $manager.settings.autoTranscribeOnReceive)
                Picker("录音原文件保留时长", selection: $manager.settings.audioRetentionPolicy) {
                    ForEach(WatchDiaryAudioRetentionPolicy.allCases) { policy in
                        Text(policy.title).tag(policy)
                    }
                }
                HStack {
                    Text("本机原录音占用")
                    Spacer()
                    Text(manager.localAudioStorageSummary)
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(LunaColors.secondaryText)
                }
                if let notice = retentionCleanupNotice, !notice.isEmpty {
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(LunaColors.success)
                        Text(notice).font(.caption).foregroundStyle(LunaColors.secondaryText)
                    }
                }
            } header: { Text("录音与本地清理") } footer: {
                Text("\(manager.settings.audioRetentionPolicy.detail)，未转写、待精细分人或失败的录音绝不会删除。")
            }

            Section {
                HStack(alignment: .top, spacing: 12) {
                    Image(
                        systemName: archiveSync
                            .isArchiveHealthyBadge ? "checkmark.icloud.fill" : "externaldrive.badge.timemachine"
                    )
                    .font(.title3)
                    .foregroundStyle(archiveSync.isArchiveHealthyBadge ? .green : LunaColors.accent)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(archiveSync.settingsStatusHeadline).font(.subheadline.weight(.semibold))
                        Text(archiveSync.settingsStatusDetail).font(.caption).foregroundStyle(LunaColors.secondaryText)
                    }
                }
                .padding(.vertical, 2)
                Button { Task { await archiveSync.syncAndPruneIfNeeded(force: true) } } label: {
                    HStack {
                        Label(archiveSync.isSyncing ? "正在备份…" : "立即备份到电脑端", systemImage: "arrow.clockwise.icloud")
                        Spacer()
                        if archiveSync.isSyncing { ProgressView().controlSize(.small) }
                    }
                }
                .disabled(archiveSync.isSyncing)
            } header: { Text("个人助理数据保存") } footer: {
                Text("轨迹、健康与语音日记会先同步到已连接的电脑端并收到保存确认，超过 60 天后才会清理本机缓存。")
            }

            Section {
                Picker("健康评估与重评", selection: $assistant.healthBotIdOverride) {
                    Text("自动匹配（优先健康类）").tag("")
                    ForEach(mausStore.bots) { Text($0.name).tag($0.id) }
                }
                Text(assistant.healthBotRouteHint).font(.caption2).foregroundStyle(LunaColors.secondaryText)
                Picker("录音整理与纪要", selection: $assistant.diaryBotIdOverride) {
                    Text("自动匹配（优先录音/纪要类）").tag("")
                    ForEach(mausStore.bots) { Text($0.name).tag($0.id) }
                }
                Text(assistant.diaryBotRouteHint).font(.caption2).foregroundStyle(LunaColors.secondaryText)
            } header: { Text("专属助手分配") } footer: {
                Text("未手动指定时会自动匹配对应专职助手；健康打分与语音总结统一复用全局主力模型。")
            }
        }
        .navigationTitle("个人助理与录音").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("完成") {
                    manager.saveSettings()
                    dismiss()
                }
            }
        }
        .onAppear { manager.refreshLocalAudioStorageStats() }
        .onChange(of: manager.settings.audioRetentionPolicy) { _, _ in
            manager.saveSettings()
            let result = manager.cleanupExpiredAudioFilesIfNeeded()
            if result.cleanedCount > 0 {
                let freed = ByteCountFormatter.string(fromByteCount: result.freedBytes, countStyle: .file)
                retentionCleanupNotice = "已按新设置清理 \(result.cleanedCount) 段旧录音原文件（释放 \(freed)），文字均完整保留。"
            } else {
                retentionCleanupNotice = nil
            }
        }
        .onDisappear { manager.saveSettings() }
    }
}
