#if os(macOS)
import SwiftUI

// MARK: - macOS 原生「新建一位助手」大窗体（580×600 · 5 枚预设角色 · 零技术黑话 · 一键容错退路）

struct MacCreateBotSheet: View {
    private var maus = LunaMausBotStore.shared
    private var router = AppRouter.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openSettings) private var openSettings
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var onCreated: ((String) -> Void)? = nil

    // 预设角色模板
    enum RoleTemplate: String, CaseIterable, Identifiable {
        case general
        case coding
        case writing
        case research
        case custom

        var id: String { rawValue }

        var title: String {
            switch self {
            case .general: return "全能助理"
            case .coding: return "编程开发"
            case .writing: return "内容写作"
            case .research: return "调研分析"
            case .custom: return "空白自定义"
            }
        }

        var emoji: String {
            switch self {
            case .general: return "✨"
            case .coding: return "🛠️"
            case .writing: return "✍️"
            case .research: return "🔎"
            case .custom: return "🤖"
            }
        }

        var defaultName: String {
            switch self {
            case .general: return "日常小助理"
            case .coding: return "代码开发助手"
            case .writing: return "文案写作助手"
            case .research: return "行业调研助手"
            case .custom: return ""
            }
        }

        var defaultRole: String {
            switch self {
            case .general: return "整理待办、查资料、起草回复与跟进琐事"
            case .coding: return "写代码、查问题、代码审查与脚本自动化"
            case .writing: return "润色文章、起草长文与标题打磨"
            case .research: return "搜集多方资料、对比方案并输出清晰结论"
            case .custom: return ""
            }
        }

        var prefersDeepThinking: Bool {
            self == .coding || self == .research
        }
    }

    enum WorkPermissionMode: String, CaseIterable, Identifiable {
        case direct = "auto"
        case askBeforeEdit = "ask"
        case readOnly = "readonly"

        var id: String { rawValue }

        var title: String {
            switch self {
            case .direct: return "自动直接干（推荐）"
            case .askBeforeEdit: return "改文件前问我"
            case .readOnly: return "只看不动手"
            }
        }

        var explanation: String {
            switch self {
            case .direct: return "助手可以直接读写工作文件夹并运行工具，省心高效。"
            case .askBeforeEdit: return "查看资料直接进行，改动文件或执行关键操作前先请你确认。"
            case .readOnly: return "仅负责阅读、分析与给建议，绝不直接修改任何文件。"
            }
        }
    }

    private static let emojiChoices = ["✨", "🛠️", "✍️", "🔎", "🤖", "🎯", "📊", "🎬", "🎨", "📚", "🧠", "⚡️", "🌱", "💡", "🛡️", "🗂️"]

    @State private var selectedTemplate: RoleTemplate = .general
    @State private var selectedEmoji: String = RoleTemplate.general.emoji
    @State private var showAvatarPopover = false

    @State private var name: String = RoleTemplate.general.defaultName
    @State private var roleTitle: String = RoleTemplate.general.defaultRole
    @State private var descriptionText: String = ""
    @State private var userEditedName = false
    @State private var userEditedRole = false

    @State private var selectedSourceType: LunaModelSourceType = .account
    @State private var selectedInstanceId: String = ""
    @State private var modelText: String = ""
    @State private var selectedEffort: String = ""
    @State private var showModelPicker = false

    @State private var permissionMode: WorkPermissionMode = .direct
    @State private var cwd: String = ""
    @State private var showAdvanced = false

    @State private var isSaving = false
    @State private var errorMessage: String? = nil

    private var activeInstances: [LunaMausInstance] {
        maus.instances
            .filter { !LunaDeprecatedProviderFilter.isDeprecated(id: $0.id, label: $0.label, provider: $0.provider) }
            .sorted { $0.isAvailable != $1.isAvailable ? $0.isAvailable : $0.cleanSourceName.localizedCaseInsensitiveCompare($1.cleanSourceName) == .orderedAscending }
    }

    private var filteredInstances: [LunaMausInstance] {
        activeInstances.filter { $0.sourceType == selectedSourceType }
    }

    private var currentInstance: LunaMausInstance? {
        activeInstances.first { $0.id == selectedInstanceId }
    }

    private var friendlyModelDisplay: String {
        let raw = modelText.trimmingCharacters(in: .whitespacesAndNewlines)
        if raw.isEmpty { return "系统默认模型" }
        return raw.components(separatedBy: "/").last ?? raw
    }

    private var canSubmit: Bool {
        !isSaving && !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(spacing: 0) {
            headerSection
            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: MacSpacing.sectionGap) {
                    templatePickerCard
                    identityCard
                    brainAndPermissionCard
                    advancedDisclosureCard
                }
                .padding(.horizontal, MacSpacing.windowPadding)
                .padding(.vertical, 20)
            }

            if let errorMessage, !errorMessage.isEmpty {
                errorRecoveryBanner(errorMessage)
            }

            Divider()
            footerActionBar
        }
        .background(MacNativeColors.windowBackground)
        .frame(width: 580)
        .frame(minHeight: 540, idealHeight: 610, maxHeight: 700)
        .onAppear(perform: seedDefaultSource)
        .task {
            if maus.instances.isEmpty {
                await maus.refreshInstances()
                seedDefaultSource()
            }
        }
    }

    // MARK: - 顶部标题区

    private var headerSection: some View {
        HStack(spacing: 14) {
            ZStack {
                Circle()
                    .fill(Color.accentColor.opacity(scheme == .dark ? 0.20 : 0.12))
                Text(selectedEmoji)
                    .font(.system(size: 18))
            }
            .frame(width: 40, height: 40)

            VStack(alignment: .leading, spacing: 3) {
                Text("新建一位助手")
                    .font(MacTypography.pageTitle)
                    .foregroundStyle(MacNativeColors.label)
                Text("选个角色模板或直接起名，10 秒就能开始干活")
                    .font(MacTypography.cardSubtitle)
                    .foregroundStyle(MacNativeColors.secondaryLabel)
            }
            Spacer()
        }
        .padding(.horizontal, MacSpacing.windowPadding)
        .padding(.top, 22)
        .padding(.bottom, 16)
    }

    // MARK: - 区块 1：5 枚预设角色卡片

    private var templatePickerCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("选个起步角色")
                .font(MacTypography.sectionTitle)
                .foregroundStyle(MacNativeColors.label)

            HStack(spacing: 10) {
                ForEach(RoleTemplate.allCases) { tpl in
                    let isSelected = selectedTemplate == tpl
                    Button {
                        applyTemplate(tpl)
                    } label: {
                        VStack(spacing: 6) {
                            Text(tpl.emoji)
                                .font(.system(size: 20))
                            Text(tpl.title)
                                .font(MacTypography.metadataMedium)
                                .foregroundStyle(isSelected ? Color.accentColor : MacNativeColors.label)
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: 68)
                        .background(
                            RoundedRectangle(cornerRadius: MacSpacing.cardCornerRadius, style: .continuous)
                                .fill(isSelected ? Color.accentColor.opacity(scheme == .dark ? 0.16 : 0.08) : MacNativeColors.controlSurface)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: MacSpacing.cardCornerRadius, style: .continuous)
                                .strokeBorder(
                                    isSelected ? Color.accentColor : MacNativeColors.separator.opacity(0.55),
                                    lineWidth: isSelected ? 1.5 : 0.5
                                )
                        )
                        .contentShape(RoundedRectangle(cornerRadius: MacSpacing.cardCornerRadius, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: - 区块 2：给助手起名与定职责

    private var identityCard: some View {
        HStack(alignment: .top, spacing: 16) {
            Button {
                showAvatarPopover.toggle()
            } label: {
                ZStack(alignment: .bottomTrailing) {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Color.primary.opacity(scheme == .dark ? 0.10 : 0.05))
                        .frame(width: 56, height: 56)
                        .overlay(
                            Text(selectedEmoji)
                                .font(.system(size: 26))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(MacNativeColors.separator.opacity(0.6), lineWidth: 0.5)
                        )

                    Image(systemName: "pencil.circle.fill")
                        .font(.system(size: 15))
                        .foregroundStyle(Color.accentColor)
                        .background(Circle().fill(MacNativeColors.controlSurface).frame(width: 14, height: 14))
                        .offset(x: 3, y: 3)
                }
            }
            .buttonStyle(.plain)
            .help("更换助手图标")
            .popover(isPresented: $showAvatarPopover, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("选一个图标")
                        .font(MacTypography.controlLabel)
                        .foregroundStyle(MacNativeColors.label)
                    LazyVGrid(columns: Array(repeating: GridItem(.fixed(36), spacing: 8), count: 4), spacing: 8) {
                        ForEach(Self.emojiChoices, id: \.self) { emoji in
                            Button {
                                selectedEmoji = emoji
                                showAvatarPopover = false
                            } label: {
                                Text(emoji)
                                    .font(.system(size: 20))
                                    .frame(width: 36, height: 36)
                                    .background(
                                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                                            .fill(selectedEmoji == emoji ? Color.accentColor.opacity(0.16) : Color.clear)
                                    )
                            }
                            .buttonStyle(.plain)
                            .macNativeHover(cornerRadius: 8)
                        }
                    }
                }
                .padding(14)
            }

            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("助手名字")
                        .font(MacTypography.controlLabel)
                        .foregroundStyle(MacNativeColors.label)
                    TextField("例如：文案写作助手", text: Binding(
                        get: { name },
                        set: { newVal in
                            name = newVal
                            userEditedName = !newVal.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        }
                    ))
                    .textFieldStyle(.roundedBorder)
                    .font(MacTypography.body)
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("平时帮我做什么")
                        .font(MacTypography.controlLabel)
                        .foregroundStyle(MacNativeColors.label)
                    TextField("用大白话写清它负责的事，比如：帮我整理会议纪要和起草回复", text: Binding(
                        get: { roleTitle },
                        set: { newVal in
                            roleTitle = newVal
                            userEditedRole = !newVal.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        }
                    ), axis: .vertical)
                    .lineLimit(2...3)
                    .textFieldStyle(.roundedBorder)
                    .font(MacTypography.cardTitle.weight(.regular))
                }
            }
        }
        .padding(MacSpacing.cardPadding)
        .background(MacNativeColors.controlSurface, in: RoundedRectangle(cornerRadius: MacSpacing.cardCornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: MacSpacing.cardCornerRadius, style: .continuous)
                .strokeBorder(MacNativeColors.separator.opacity(0.55), lineWidth: 0.5)
        )
    }

    // MARK: - 区块 3：聪明大脑与干活权限（零黑话）

    private var brainAndPermissionCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            if activeInstances.isEmpty {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(MacNativeColors.systemOrange)
                        .padding(.top, 2)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("还没有可用的 AI 大脑")
                            .font(MacTypography.cardTitle)
                            .foregroundStyle(MacNativeColors.label)
                        Text("先连上你的订阅账号或填写一个连接密钥，助手就能马上开工。")
                            .font(MacTypography.cardSubtitle)
                            .foregroundStyle(MacNativeColors.secondaryLabel)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    Button("去添加账号或密钥") {
                        router.pendingMacSettingsSection = "models"
                        dismiss()
                        openSettings()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.regular)
                }
                .padding(12)
                .background(MacNativeColors.systemOrange.opacity(scheme == .dark ? 0.14 : 0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            } else {
                HStack(spacing: 10) {
                    Image(systemName: "cpu")
                        .font(.system(size: MacIconSize.control, weight: .medium))
                        .foregroundStyle(Color.accentColor)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("大脑：已自动配好「\(friendlyModelDisplay)」")
                            .font(MacTypography.controlLabel)
                            .foregroundStyle(MacNativeColors.label)
                        if let inst = currentInstance {
                            Text("来源：\(inst.cleanSourceName)")
                                .font(MacTypography.metadata)
                                .foregroundStyle(MacNativeColors.secondaryLabel)
                        }
                    }
                    Spacer()
                    Button {
                        withAnimation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.88)) {
                            showModelPicker.toggle()
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(showModelPicker ? "收起" : "更换模型")
                            Image(systemName: showModelPicker ? "chevron.up" : "chevron.down")
                                .font(.system(size: 12, weight: .semibold))
                        }
                        .font(MacTypography.metadataMedium)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.regular)
                }

                if showModelPicker {
                    VStack(alignment: .leading, spacing: 12) {
                        Divider()
                        Picker("来源类型", selection: $selectedSourceType) {
                            Text("我的订阅账号").tag(LunaModelSourceType.account)
                            Text("专用连接密钥").tag(LunaModelSourceType.api)
                        }
                        .pickerStyle(.segmented)
                        .onChange(of: selectedSourceType) { _, newType in
                            let cands = activeInstances.filter { $0.sourceType == newType }
                            if !cands.contains(where: { $0.id == selectedInstanceId }), let first = cands.first {
                                selectedInstanceId = first.id
                                applyInstanceDefaults(first)
                            }
                        }

                        if filteredInstances.isEmpty {
                            Text(selectedSourceType == .account ? "还没有绑定订阅账号，可切换到专用连接密钥。" : "还没有添加专用连接密钥，可切换到我的订阅账号。")
                                .font(MacTypography.metadata)
                                .foregroundStyle(MacNativeColors.secondaryLabel)
                        } else {
                            HStack(spacing: 12) {
                                Picker(selectedSourceType == .account ? "账号" : "服务", selection: $selectedInstanceId) {
                                    ForEach(filteredInstances) { inst in
                                        Text(inst.cleanSourceName).tag(inst.id)
                                    }
                                }
                                .onChange(of: selectedInstanceId) { _, newVal in
                                    if let inst = activeInstances.first(where: { $0.id == newVal }) {
                                        applyInstanceDefaults(inst)
                                    }
                                }

                                let models = maus.effectiveModelOptions(for: selectedInstanceId)
                                if !models.isEmpty {
                                    Picker("模型", selection: $modelText) {
                                        if !models.contains(modelText) && !modelText.isEmpty {
                                            Text(modelText.components(separatedBy: "/").last ?? modelText).tag(modelText)
                                        }
                                        ForEach(models, id: \.self) { m in
                                            Text(m.components(separatedBy: "/").last ?? m).tag(m)
                                        }
                                    }
                                }
                            }

                            if let inst = currentInstance, !inst.effortLevels.isEmpty {
                                HStack(spacing: 10) {
                                    Text("思考深度")
                                        .font(MacTypography.metadataMedium)
                                        .foregroundStyle(MacNativeColors.secondaryLabel)
                                    Picker("思考深度", selection: $selectedEffort) {
                                        Text("默认").tag("")
                                        ForEach(inst.effortLevels, id: \.self) { level in
                                            Text(LunaThinkingLevelFormatter.displayLabel(for: level)).tag(level)
                                        }
                                    }
                                    .pickerStyle(.segmented)
                                    .labelsHidden()
                                }
                            }
                        }
                    }
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                Text("干活权限")
                    .font(MacTypography.controlLabel)
                    .foregroundStyle(MacNativeColors.label)
                Picker("干活权限", selection: $permissionMode) {
                    ForEach(WorkPermissionMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()

                Text(permissionMode.explanation)
                    .font(MacTypography.metadata)
                    .foregroundStyle(MacNativeColors.secondaryLabel)
            }
        }
        .padding(MacSpacing.cardPadding)
        .background(MacNativeColors.controlSurface, in: RoundedRectangle(cornerRadius: MacSpacing.cardCornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: MacSpacing.cardCornerRadius, style: .continuous)
                .strokeBorder(MacNativeColors.separator.opacity(0.55), lineWidth: 0.5)
        )
    }

    // MARK: - 区块 4：更多设定（默认折叠）

    private var advancedDisclosureCard: some View {
        DisclosureGroup(isExpanded: $showAdvanced) {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("工作文件夹")
                        .font(MacTypography.controlLabel)
                        .foregroundStyle(MacNativeColors.label)
                    HStack(spacing: 8) {
                        Text(cwd.isEmpty ? "跟随系统自动分配" : cwd)
                            .font(MacTypography.cardSubtitle)
                            .foregroundStyle(cwd.isEmpty ? MacNativeColors.secondaryLabel : MacNativeColors.label)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer()
                        Button("选择文件夹…") {
                            let picked = LunaMacFolderPicker.pickDirectories(
                                title: "选择助手工作文件夹",
                                message: "决定这位助手默认读写文件的位置",
                                allowsMultiple: false
                            )
                            if let first = picked.first { cwd = first }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.regular)

                        if !cwd.isEmpty {
                            Button("恢复默认") { cwd = "" }
                                .buttonStyle(.bordered)
                                .controlSize(.regular)
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("性格与补充要求（可选）")
                        .font(MacTypography.controlLabel)
                        .foregroundStyle(MacNativeColors.label)
                    TextField("留空将使用系统最佳默认，例如：回复保持精炼，直接先说结论", text: $descriptionText, axis: .vertical)
                        .lineLimit(2...4)
                        .textFieldStyle(.roundedBorder)
                        .font(MacTypography.cardSubtitle)
                }
            }
            .padding(.top, 10)
        } label: {
            Text("更多设定（工作文件夹与补充要求）")
                .font(MacTypography.controlLabel)
                .foregroundStyle(MacNativeColors.label)
        }
        .padding(MacSpacing.cardPadding)
        .background(MacNativeColors.controlSurface, in: RoundedRectangle(cornerRadius: MacSpacing.cardCornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: MacSpacing.cardCornerRadius, style: .continuous)
                .strokeBorder(MacNativeColors.separator.opacity(0.55), lineWidth: 0.5)
        )
    }

    // MARK: - 报错人话与一键退路条

    private func errorRecoveryBanner(_ message: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 16))
                .foregroundStyle(MacNativeColors.systemRed)
            VStack(alignment: .leading, spacing: 2) {
                Text("没能建好这位助手")
                    .font(MacTypography.controlLabel)
                    .foregroundStyle(MacNativeColors.label)
                Text(message)
                    .font(MacTypography.metadata)
                    .foregroundStyle(MacNativeColors.secondaryLabel)
                    .lineLimit(2)
            }
            Spacer(minLength: 8)
            Button("重新尝试") {
                Task { await submitCreate() }
            }
            .buttonStyle(.bordered)
            .controlSize(.regular)
            .disabled(isSaving)

            Button("检查连接") {
                router.pendingMacSettingsSection = "general"
                dismiss()
                openSettings()
            }
            .buttonStyle(.bordered)
            .controlSize(.regular)
        }
        .padding(.horizontal, MacSpacing.windowPadding)
        .padding(.vertical, 12)
        .background(MacNativeColors.systemRed.opacity(scheme == .dark ? 0.16 : 0.08))
    }

    // MARK: - 底部操作栏

    private var footerActionBar: some View {
        HStack(spacing: 10) {
            Text("按 ⌘↩ 即可快速创建")
                .font(MacTypography.metadata)
                .foregroundStyle(MacNativeColors.tertiaryLabel)
            Spacer()
            Button("取消") {
                dismiss()
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
            .keyboardShortcut(.cancelAction)

            Button {
                Task { await submitCreate() }
            } label: {
                HStack(spacing: 6) {
                    if isSaving {
                        ProgressView().controlSize(.small)
                    }
                    Text(isSaving ? "正在创建…" : "创建助手")
                }
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(!canSubmit)
            .keyboardShortcut(.return, modifiers: [.command])
        }
        .padding(.horizontal, MacSpacing.windowPadding)
        .frame(height: 60)
    }

    // MARK: - 逻辑方法

    private func applyTemplate(_ tpl: RoleTemplate) {
        let action = {
            selectedTemplate = tpl
            selectedEmoji = tpl.emoji
            if tpl == .custom {
                name = ""
                roleTitle = ""
                userEditedName = false
                userEditedRole = false
            } else {
                if !userEditedName || RoleTemplate.allCases.map(\.defaultName).contains(name) {
                    name = tpl.defaultName
                    userEditedName = false
                }
                if !userEditedRole || RoleTemplate.allCases.map(\.defaultRole).contains(roleTitle) {
                    roleTitle = tpl.defaultRole
                    userEditedRole = false
                }
            }
            if let inst = currentInstance {
                if tpl.prefersDeepThinking, let high = inst.effortLevels.first(where: { $0.lowercased().contains("high") }) {
                    selectedEffort = high
                } else {
                    selectedEffort = inst.defaultEffort
                }
            }
        }
        if reduceMotion {
            action()
        } else {
            withAnimation(.spring(response: 0.22, dampingFraction: 0.86), action)
        }
    }

    private func applyInstanceDefaults(_ inst: LunaMausInstance) {
        let options = maus.effectiveModelOptions(for: inst.id)
        modelText = !inst.defaultModel.isEmpty ? inst.defaultModel : (options.first ?? "")
        selectedEffort = inst.defaultEffort
    }

    private func seedDefaultSource() {
        guard !activeInstances.isEmpty else { return }
        if !activeInstances.contains(where: { $0.id == selectedInstanceId }) {
            let preferredType: LunaModelSourceType = activeInstances.contains(where: { $0.sourceType == .account }) ? .account : .api
            selectedSourceType = preferredType
            if let first = activeInstances.first(where: { $0.sourceType == preferredType }) ?? activeInstances.first {
                selectedInstanceId = first.id
                applyInstanceDefaults(first)
            }
        }
    }

    private func submitCreate() async {
        isSaving = true
        errorMessage = nil
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let permissionNote: String = {
            switch permissionMode {
            case .direct: return ""
            case .askBeforeEdit: return "【干活权限：改动文件或执行关键操作前先向我确认】"
            case .readOnly: return "【干活权限：仅查看分析与给建议，不直接修改文件】"
            }
        }()
        let finalDesc = [descriptionText.trimmingCharacters(in: .whitespacesAndNewlines), permissionNote]
            .filter { !$0.isEmpty }
            .joined(separator: "\n")

        let existingIds = Set(maus.bots.map(\.id))
        let res = await maus.createBot(
            name: cleanName,
            title: roleTitle.trimmingCharacters(in: .whitespacesAndNewlines),
            description: finalDesc,
            cwd: cwd.trimmingCharacters(in: .whitespacesAndNewlines),
            instanceId: selectedInstanceId.isEmpty ? nil : selectedInstanceId,
            model: modelText.isEmpty ? nil : modelText,
            effort: selectedEffort.isEmpty ? nil : selectedEffort
        )
        isSaving = false

        if res.ok {
            LunaHaptics.success()
            if let created = maus.bots.first(where: { !existingIds.contains($0.id) }) ?? maus.bots.first(where: { $0.name == cleanName }) {
                if !selectedEmoji.isEmpty {
                    LunaBotAvatarStore.shared.setOverride("emoji:\(selectedEmoji)", for: created.id)
                }
                router.selectMacBot(created.id)
            }
            onCreated?("已新建助手「\(cleanName)」，现在就能直接聊天")
            dismiss()
        } else {
            let fallback = "当前可能没连上主控电脑，请检查网络后再试。"
            errorMessage = res.message.isEmpty ? fallback : res.message
        }
    }
}
#endif
