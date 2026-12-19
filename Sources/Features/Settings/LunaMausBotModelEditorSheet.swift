import LunaCore
import SwiftUI

// MARK: - 助手极简编辑弹窗（首屏 4 项 + 高级设定折叠）

public struct LunaMausBotModelEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    private var maus = LunaMausBotStore.shared; private var avatarStore = LunaBotAvatarStore
        .shared; private var configStore = AppConfigStore.shared
    public let bot: LunaMausBot; public var onSaved: ((String) -> Void)?; public var onDeleted: ((String) -> Void)?

    private enum AvatarTab: String, CaseIterable,
        Identifiable { case appleStyle = "苹果风", symbol = "图标", emoji = "表情"; var id: String { rawValue } }
    @State private var nameText = ""; @State private var titleText = ""; @State private var descriptionText = ""
    @State private var cwdText = ""; @State private var soulText = ""; @State private var isLoadingSoul =
        false; @State private var soulLoadedFromServer = false
    @State private var avatarTab: AvatarTab = .appleStyle; @State private var selectedAvatarValue =
        ""; @State private var showAvatarPicker = false
    @State private var showQuickModelSheet = false; @State private var showAdvancedSettings = false
    @State private var selectedInstanceId = ""; @State private var modelText = ""; @State private var selectedEffort = ""
    @State private var isSaving = false; @State private var statusMessage: String?; @State private var statusIsError =
        false
    @State private var showDeleteConfirm = false; @State private var isRemoving =
        false; @State private var removeErrorMessage: String? = nil
    @State private var botSkills: [LunaMausBotSkill] = []; @State private var isLoadingSkills =
        false; @State private var skillsErrorMessage: String?
    @State private var togglingSkillNames: Set<String> = []; @State private var showProjectSkills = false
    @State private var skillFeedbackMessage: String?; @State private var skillFeedbackIsError =
        false; @State private var lastFailedSkillToggle: (
            name: String,
            targetEnabled: Bool
        )?

    private var liveBot: LunaMausBot { maus.bots.first(where: { $0.id == bot.id }) ?? bot }
    private var removalAction: LunaBotRemovalAction {
        LunaBotRemovalPolicy.action(for: liveBot, isPrimaryBot: maus.isPrimaryBot(liveBot))
    }

    private var configuredSkills: [LunaMausBotSkill] { botSkills.filter { !$0.isProjectSkill } }
    private var projectSkills: [LunaMausBotSkill] { botSkills.filter(\.isProjectSkill) }
    private var availableInstances: [LunaMausInstance] {
        maus.instances.filter { !LunaDeprecatedProviderFilter.isDeprecated(
            id: $0.id,
            label: $0.label,
            provider: $0.provider
        ) }
    }

    private var currentInstance: LunaMausInstance? { availableInstances.first { $0.id == selectedInstanceId } }
    private var syncedFolderOptions: [String] {
        Array(Set(configStore.knowledgeDirs + configStore.projectDirs)).sorted()
    }

    private let avatarGridColumns = Array(repeating: GridItem(.flexible(), spacing: 10), count: 4)

    public init(bot: LunaMausBot, onSaved: ((String) -> Void)? = nil, onDeleted: ((String) -> Void)? = nil) {
        self.bot = bot; self.onSaved = onSaved; self.onDeleted = onDeleted
    }

    public var body: some View {
        NavigationStack {
            Form {
                Section("助手信息") {
                    HStack(spacing: 14) {
                        Button { withAnimation(.easeInOut(duration: 0.2)) { showAvatarPicker.toggle() } } label: {
                            ZStack(alignment: .bottomTrailing) {
                                LunaMausBotAvatar(
                                    bot: bot,
                                    size: 54,
                                    previewOverride: selectedAvatarValue.isEmpty ? nil : selectedAvatarValue
                                )
                                Image(systemName: "pencil.circle.fill").font(.body).foregroundStyle(LunaColors.accent)
                                    .background(
                                        Color.white,
                                        in: Circle()
                                    )
                            }
                        }.buttonStyle(.plain).accessibilityLabel("更换助手头像")
                        VStack(alignment: .leading, spacing: 6) {
                            TextField("助手名称（必填）", text: $nameText).font(.headline)
                            TextField("一句话职责（如：产品设计与体验优化）", text: $titleText).font(.subheadline)
                                .foregroundStyle(LunaColors.secondaryText)
                        }
                    }.padding(.vertical, 4)
                    if showAvatarPicker { avatarPickerGrid }
                }

                Section("当前模型") {
                    Button { showQuickModelSheet = true } label: {
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 6) {
                                    LunaModelSourceTypeBadge(
                                        sourceType: currentInstance?
                                            .sourceType ?? LunaModelSourceType.infer(provider: selectedInstanceId)
                                    )
                                    Text(
                                        currentInstance?
                                            .cleanSourceName ??
                                            (selectedInstanceId.isEmpty ? "默认来源" : selectedInstanceId)
                                    )
                                    .font(.caption.weight(.medium)).foregroundStyle(LunaColors.secondaryText)
                                    .lineLimit(1)
                                }
                                let modelLabel = modelText.isEmpty ? liveBot
                                    .modelDisplayText : (modelText.components(separatedBy: "/").last ?? modelText)
                                let effLabel = selectedEffort.isEmpty ? "" : " · \(LunaThinkingLevelFormatter.displayLabel(for: selectedEffort))"
                                Text("\(modelLabel)\(effLabel)").font(.subheadline.weight(.semibold))
                                    .foregroundStyle(LunaColors.primaryText).lineLimit(1)
                            }
                            Spacer()
                            Text("切换").font(.caption.weight(.semibold)).foregroundStyle(LunaColors.accent)
                            Image(systemName: "chevron.right").font(.caption2.weight(.semibold))
                                .foregroundStyle(LunaColors.secondaryText)
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }

                skillsSection

                Section {
                    DisclosureGroup("高级设定（一般不用改）", isExpanded: $showAdvancedSettings) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("详细职责说明").font(.caption.weight(.medium)).foregroundStyle(LunaColors.secondaryText)
                            TextField("补充说明这位助手负责什么（可选）", text: $descriptionText, axis: .vertical).lineLimit(2 ... 4)
                        }.padding(.vertical, 4)
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text("长期工作规则").font(.caption.weight(.medium))
                                    .foregroundStyle(LunaColors.secondaryText); Spacer(); Text("\(soulText.count) 字")
                                    .font(.caption2.monospacedDigit()).foregroundStyle(LunaColors.secondaryText)
                            }
                            if isLoadingSoul {
                                HStack(spacing: 8) {
                                    ProgressView().controlSize(.small); Text("正在读取长期规则…").font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            TextEditor(text: $soulText).font(.footnote).frame(minHeight: 110).padding(6).background(
                                LunaColors.secondaryBackground,
                                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                            )
                        }.padding(.vertical, 4)
                        VStack(alignment: .leading, spacing: 6) {
                            Text("默认工作文件夹").font(.caption.weight(.medium)).foregroundStyle(LunaColors.secondaryText)
                            #if os(macOS)
                                HStack(spacing: 8) {
                                    Text(cwdText.isEmpty ? "跟随系统默认" : cwdText).font(.caption)
                                        .foregroundStyle(
                                            cwdText.isEmpty ? LunaColors.secondaryText : LunaColors
                                                .primaryText
                                        ).lineLimit(1).truncationMode(.middle)
                                    Spacer()
                                    Button("选择文件夹") { if let first = LunaMacFolderPicker.pickDirectories(
                                        title: "选择助手工作文件夹",
                                        message: "决定这位助手默认读写文件的位置",
                                        allowsMultiple: false
                                    ).first { cwdText = first } }.buttonStyle(.bordered).controlSize(.small)
                                }
                            #else
                                if !syncedFolderOptions.isEmpty {
                                    Picker("已同步文件夹", selection: $cwdText) {
                                        Text("保持当前设置").tag(cwdText)
                                        ForEach(syncedFolderOptions, id: \.self) {
                                            Text(URL(fileURLWithPath: $0).lastPathComponent).tag($0)
                                        }
                                    }
                                } else {
                                    Text(cwdText.isEmpty ? "跟随电脑端默认目录" : cwdText).font(.caption)
                                        .foregroundStyle(LunaColors.secondaryText).lineLimit(2)
                                }
                            #endif
                        }.padding(.vertical, 4)
                    }
                }

                if let msg = statusMessage, !msg.isEmpty {
                    Section {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(msg).font(.footnote)
                                .foregroundStyle(statusIsError ? LunaColors.danger : LunaColors.success)
                            if statusIsError {
                                Button("重试保存") { Task { await saveAllChanges() } }.buttonStyle(.bordered)
                                    .controlSize(.small)
                            }
                        }
                    }
                }

                dangerZoneSection
            }
            .navigationTitle("编辑助手").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() }.disabled(isRemoving) }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isSaving ? "保存中…" : "保存") { Task { await saveAllChanges() } }
                        .disabled(
                            isSaving || isRemoving || nameText.trimmingCharacters(in: .whitespacesAndNewlines)
                                .isEmpty
                        )
                }
            }
            .onAppear(perform: hydrateInitialFields)
            .task {
                async let d: Void = loadFullDetailsIfNeeded(); async let s: Void = loadBotSkills(); _ = await (d, s)
            }
            .alert(deleteConfirmTitle, isPresented: $showDeleteConfirm) {
                Button("取消", role: .cancel) {}
                Button("确认删除", role: .destructive) { Task { await performDeleteBot() } }
            } message: {
                Text(deleteConfirmMessage)
            }
            .sheet(isPresented: $showQuickModelSheet) {
                LunaQuickModelPickerSheet(bot: liveBot) { msg in
                    if let u = maus.bots.first(where: { $0.id == bot.id }) {
                        selectedInstanceId = u.modelSelection?.instanceId ?? selectedInstanceId
                        modelText = u.modelSelection?.model ?? modelText; selectedEffort = u.modelSelection?
                            .thinkingLevelText ?? selectedEffort
                    }
                    statusIsError = false; statusMessage = msg; onSaved?(msg)
                }
            }
        }.lunaAdaptiveSheetFrame(minWidth: 480, minHeight: 540)
    }

    private var avatarPickerGrid: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("头像风格", selection: $avatarTab) { ForEach(AvatarTab.allCases) { Text($0.rawValue).tag($0) } }
                .pickerStyle(.segmented)
            LazyVGrid(columns: avatarGridColumns, spacing: 10) {
                switch avatarTab {
                case .appleStyle:
                    ForEach(LunaBotAvatarStore.assetPresets) { p in
                        let tag = "asset:\(p.id)", sel = selectedAvatarValue == tag
                        avatarOptionCell(tag: tag, label: p.label, selected: sel) {
                            Image(p.assetName).resizable().scaledToFill().frame(width: 50, height: 50)
                                .clipShape(RoundedRectangle(
                                    cornerRadius: 13,
                                    style: .continuous
                                ))
                                .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).stroke(
                                    sel ? LunaColors.accent : LunaColors.separator.opacity(0.6),
                                    lineWidth: sel ? 2.5 : 0.75
                                ))
                        }
                    }
                case .symbol:
                    ForEach(LunaBotAvatarStore.symbolPresets, id: \.symbol) { item in
                        let tag = "sf:\(item.symbol)", sel = selectedAvatarValue == tag
                        avatarOptionCell(tag: tag, label: item.label, selected: sel) {
                            Image(systemName: item.symbol).font(.title3.weight(.semibold))
                                .foregroundStyle(sel ? .white : bot.badgeColor)
                                .frame(width: 46, height: 46).background(
                                    sel ? LunaColors.accent : bot.badgeColor.opacity(0.14),
                                    in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                                )
                        }
                    }
                case .emoji:
                    ForEach(LunaBotAvatarStore.emojiPresets, id: \.self) { em in
                        let tag = "emoji:\(em)", sel = selectedAvatarValue == tag
                        Button { LunaHaptics.selection(); selectedAvatarValue = tag } label: {
                            Text(em).font(.title2).frame(width: 46, height: 46)
                                .background(
                                    sel ? LunaColors.accent.opacity(0.18) : LunaColors.secondaryBackground,
                                    in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                                )
                                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(
                                    sel ? LunaColors.accent : .clear,
                                    lineWidth: 2
                                ))
                        }.buttonStyle(.plain)
                    }
                }
            }
        }.padding(.vertical, 4)
    }

    private func avatarOptionCell(
        tag: String,
        label: String,
        selected: Bool,
        @ViewBuilder icon: () -> some View
    ) -> some View {
        Button { LunaHaptics.selection(); selectedAvatarValue = tag } label: {
            VStack(spacing: 4) {
                icon(); Text(label).font(.caption2.weight(selected ? .semibold : .regular))
                    .foregroundStyle(selected ? LunaColors.accent : LunaColors.secondaryText).lineLimit(1)
            }
            .frame(maxWidth: .infinity)
        }.buttonStyle(.plain)
    }

    private var skillsSection: some View {
        Section {
            if isLoadingSkills && botSkills.isEmpty {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small); Text("正在读取已开启的能力…").font(.caption).foregroundStyle(.secondary)
                }
                .padding(
                    .vertical,
                    4
                )
            } else if let err = skillsErrorMessage, botSkills.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text(err).font(.footnote)
                        .foregroundStyle(.secondary); Button("重新加载") { Task { await loadBotSkills() } }
                        .buttonStyle(.bordered).controlSize(.small)
                }.padding(
                    .vertical,
                    4
                )
            } else if configuredSkills.isEmpty, projectSkills.isEmpty {
                Text("这位助手暂未配置专属能力").font(.footnote).foregroundStyle(.secondary).padding(.vertical, 4)
            } else {
                if configuredSkills
                    .isEmpty
                { Text("暂未单独安装专属能力，可展开下方查看目录自带能力").font(.footnote).foregroundStyle(.secondary).padding(
                    .vertical,
                    2
                ) } else { ForEach(configuredSkills, content: botSkillToggleRow) }
                if let fb = skillFeedbackMessage, !fb.isEmpty {
                    HStack(spacing: 8) {
                        Text(fb).font(.caption)
                            .foregroundStyle(
                                skillFeedbackIsError ? LunaColors.danger : LunaColors
                                    .success
                            ); Spacer(minLength: 4)
                        if skillFeedbackIsError,
                           let r = lastFailedSkillToggle
                        { Button("重试") { Task { await toggleSkill(
                            name: r.name,
                            to: r.targetEnabled
                        ) } }.font(.caption.weight(.medium)) }
                    }
                }
                if !projectSkills.isEmpty {
                    DisclosureGroup("目录自带能力（\(projectSkills.count)）", isExpanded: $showProjectSkills) {
                        ForEach(projectSkills) { skill in
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 6) {
                                    Text(skill.name).font(.subheadline.weight(.medium))
                                        .foregroundStyle(LunaColors.primaryText).lineLimit(1); Spacer(minLength: 6)
                                    Text("目录自带").font(.caption2).foregroundStyle(.secondary).padding(.horizontal, 6)
                                        .padding(
                                            .vertical,
                                            2
                                        ).background(LunaColors.secondaryBackground, in: Capsule())
                                }
                                Text(skill.shortDescription).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                            }.padding(.vertical, 2)
                        }
                    }.font(.footnote)
                }
            }
        } header: {
            HStack {
                Text("专属能力开关"); Spacer(); if !configuredSkills
                    .isEmpty
                {
                    Text("\(configuredSkills.filter(\.enabled).count)/\(configuredSkills.count) 开启")
                        .font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
        } footer: { if !configuredSkills.isEmpty { Text("开关拨动后立即生效，无需再点保存。") } }
    }

    private func hydrateInitialFields() {
        nameText = bot.name; titleText = bot.title ?? ""; descriptionText = bot.description ?? ""; cwdText = bot
            .cwd ?? ""; soulText = bot.soul ?? ""
        if let saved = avatarStore
            .overrideValue(for: bot.id)
        {
            selectedAvatarValue = saved; avatarTab = saved
                .hasPrefix("sf:") ? .symbol : (saved.hasPrefix("emoji:") ? .emoji : .appleStyle)
        } else if let auto = avatarStore.resolvedAssetName(for: bot),
                  auto
                      .hasPrefix("BotAvatar_")
        {
            selectedAvatarValue = "asset:\(auto.dropFirst("BotAvatar_".count))"; avatarTab = .appleStyle
        } else { selectedAvatarValue = ""; avatarTab = .appleStyle }
        let curInst = bot.modelSelection?.instanceId ?? ""
        selectedInstanceId = (!curInst.isEmpty && !LunaDeprecatedProviderFilter.isDeprecated(curInst)) ? curInst :
            (availableInstances.first?.id ?? "")
        modelText = bot.modelSelection?.model ?? currentInstance?.defaultModel ?? ""
        let existingThinking = bot.modelSelection?.thinkingLevelText ?? ""
        selectedEffort = existingThinking.isEmpty ? (currentInstance?.defaultEffort ?? "") : existingThinking
    }

    private func loadFullDetailsIfNeeded() async {
        if maus.instances.isEmpty {
            await maus.refreshInstances()
            if selectedInstanceId
                .isEmpty
            {
                selectedInstanceId = availableInstances.first?.id ?? ""; if modelText
                    .isEmpty { modelText = currentInstance?.defaultModel ?? "" }
            }
        }
        guard !soulLoadedFromServer else { return }
        isLoadingSoul = true; defer { isLoadingSoul = false }
        if let full = await maus.fetchFullBotDetail(botId: bot.id) {
            soulLoadedFromServer = true
            if let s = full.soul, !s.isEmpty, soulText.isEmpty { soulText = s }
            if let c = full.cwd, !c.isEmpty, cwdText.isEmpty { cwdText = c }
            if let t = full.title, !t.isEmpty, titleText.isEmpty { titleText = t }
            if let d = full.description, !d.isEmpty, descriptionText.isEmpty { descriptionText = d }
        }
    }

    @ViewBuilder private func botSkillToggleRow(_ skill: LunaMausBotSkill) -> some View {
        let isSyncing = togglingSkillNames.contains(skill.name)
        let binding = Binding<Bool>(
            get: { skill.enabled },
            set: { next in guard next != skill.enabled, !isSyncing else { return }; Task { await toggleSkill(
                name: skill.name,
                to: next
            ) } }
        )
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(skill.name).font(.subheadline.weight(.medium)).foregroundStyle(LunaColors.primaryText)
                        .lineLimit(1)
                    if skill
                        .isSharedAcrossBots
                    { Text("全员通用").font(.caption2).foregroundStyle(LunaColors.accent).padding(
                        .horizontal,
                        6
                    ).padding(.vertical, 1.5).background(LunaColors.accent.opacity(0.12), in: Capsule()) }
                }
                Text(skill.shortDescription).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer(minLength: 6)
            if isSyncing { ProgressView().controlSize(.small) }
            Toggle("", isOn: binding).labelsHidden().disabled(isSyncing).accessibilityLabel("启用或关闭 \(skill.name)")
        }.padding(.vertical, 2)
    }

    private func loadBotSkills() async {
        isLoadingSkills = true; skillsErrorMessage = nil
        let res = await maus.fetchBotSkills(botId: bot.id); isLoadingSkills = false
        if res.ok { botSkills = res.skills } else { skillsErrorMessage = res.message ?? "暂时读不到能力列表，请稍后重试" }
    }

    private func toggleSkill(name: String, to nextEnabled: Bool) async {
        guard let idx = botSkills.firstIndex(where: { $0.name == name }) else { return }
        let prev = botSkills[idx].enabled
        LunaHaptics.selection(); botSkills[idx].enabled = nextEnabled; togglingSkillNames.insert(name)
        skillFeedbackMessage = nil; skillFeedbackIsError = false; lastFailedSkillToggle = nil
        let res = await maus
            .setBotSkillEnabled(botId: bot.id, skillName: name, enabled: nextEnabled); togglingSkillNames.remove(name)
        if res.ok {
            if let s = res.skill, let i = botSkills.firstIndex(where: { $0.name == name }) {
                botSkills[i].enabled = s.enabled; if let desc = s.description,
                                                     !desc.isEmpty { botSkills[i].description = desc }
            }
            LunaHaptics.success(); skillFeedbackIsError = false; skillFeedbackMessage = res.message
        } else {
            if let i = botSkills.firstIndex(where: { $0.name == name }) { botSkills[i].enabled = prev }
            skillFeedbackIsError = true; skillFeedbackMessage = res.message; lastFailedSkillToggle = (name, nextEnabled)
        }
    }

    private func saveAllChanges() async {
        isSaving = true; statusMessage = nil; statusIsError = false
        avatarStore.setOverride(selectedAvatarValue.isEmpty ? nil : selectedAvatarValue, for: bot.id)
        let res = await maus.updateBotProfile(
            botId: bot.id, name: nameText, title: titleText, description: descriptionText,
            soul: (soulLoadedFromServer || !soulText.isEmpty) ? soulText : nil,
            cwd: cwdText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : cwdText,
            instanceId: selectedInstanceId.isEmpty ? nil : selectedInstanceId,
            model: modelText.isEmpty ? nil : modelText, effort: selectedEffort.isEmpty ? nil : selectedEffort
        )
        isSaving = false; statusIsError = !res.ok; statusMessage = res.message
        if res.ok { LunaHaptics.success(); onSaved?(res.message); dismiss() }
    }

    private var deleteConfirmTitle: String {
        if case let .deleteCustomBot(title, _) = removalAction { return title }
        return "确认删除机器人吗？"
    }

    private var deleteConfirmMessage: String {
        if case let .deleteCustomBot(_, message) = removalAction { return message }
        return "删除后将无法恢复。"
    }

    @ViewBuilder private var dangerZoneSection: some View {
        switch removalAction {
        case let .protectedPrimary(reason):
            Section {
                HStack(spacing: 8) {
                    Image(systemName: "shield.lefthalf.filled")
                        .foregroundStyle(LunaColors.secondaryText)
                    Text("删除机器人")
                        .foregroundStyle(LunaColors.secondaryText)
                    Spacer()
                    Text("主助手受保护")
                        .font(.caption)
                        .foregroundStyle(LunaColors.secondaryText)
                }
                .accessibilityIdentifier("botEditor.deleteProtected")
            } footer: {
                Text(reason)
            }

        case let .hideBuiltInHelper(reason, isAlreadyHidden):
            Section {
                Button {
                    Task { await performHideBuiltInBot() }
                } label: {
                    HStack(spacing: 8) {
                        if isRemoving {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "eye.slash")
                        }
                        Text(isAlreadyHidden ? "已从列表隐藏" : (isRemoving ? "正在隐藏…" : "从列表隐藏"))
                    }
                    .frame(maxWidth: .infinity, alignment: .center)
                }
                .disabled(isSaving || isRemoving || isAlreadyHidden)
                .accessibilityIdentifier("botEditor.hideBuiltInButton")

                if let err = removeErrorMessage, !err.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(err).font(.footnote).foregroundStyle(LunaColors.danger)
                        Button("重试隐藏") { Task { await performHideBuiltInBot() } }
                            .buttonStyle(.bordered).controlSize(.small)
                    }
                }
            } footer: {
                Text(reason)
            }

        case .deleteCustomBot:
            Section {
                Button(role: .destructive) {
                    removeErrorMessage = nil
                    showDeleteConfirm = true
                } label: {
                    HStack(spacing: 8) {
                        if isRemoving {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "trash")
                        }
                        Text(isRemoving ? "正在删除…" : "删除机器人")
                    }
                    .frame(maxWidth: .infinity, alignment: .center)
                }
                .disabled(isSaving || isRemoving)
                .accessibilityIdentifier("botEditor.deleteButton")

                if let err = removeErrorMessage, !err.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(err).font(.footnote).foregroundStyle(LunaColors.danger)
                        Button("重试删除") { Task { await performDeleteBot() } }
                            .buttonStyle(.bordered).controlSize(.small)
                    }
                }
            } footer: {
                Text("删除后会移除该机器人的配置与对话入口，操作无法撤销。")
            }
        }
    }

    private func performDeleteBot() async {
        guard !isRemoving else { return }
        isRemoving = true; removeErrorMessage = nil
        let res = await maus.deleteBot(botId: bot.id)
        isRemoving = false
        if res.ok {
            LunaHaptics.success()
            (onDeleted ?? onSaved)?(res.message)
            dismiss()
        } else {
            removeErrorMessage = res.message
        }
    }

    private func performHideBuiltInBot() async {
        guard !isRemoving else { return }
        isRemoving = true; removeErrorMessage = nil
        let res = await maus.hideBuiltInBotFromSidebar(botId: bot.id)
        isRemoving = false
        if res.ok {
            LunaHaptics.success()
            (onDeleted ?? onSaved)?(res.message)
            dismiss()
        } else {
            removeErrorMessage = res.message
        }
    }
}
