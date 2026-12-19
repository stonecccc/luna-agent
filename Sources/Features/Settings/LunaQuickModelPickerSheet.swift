import LunaCore
import SwiftUI

// MARK: - 手动连接主服务弹窗 & 来源徽章

public struct LunaMausBotConfigSheet: View {
    @Environment(\.dismiss) private var dismiss
    private var maus = LunaMausBotStore.shared
    var onSaved: (() -> Void)?; var onScanQR: (() -> Void)?
    @State private var urlText = ""; @State private var tokenText = ""; @State private var isTesting = false
    @State private var testStatus: String? = nil; @State private var testSucceeded = false

    public init(onSaved: (() -> Void)? = nil, onScanQR: (() -> Void)? = nil) {
        self.onSaved = onSaved; self.onScanQR = onScanQR
    }

    private var hasInput: Bool {
        let cleanURL = urlText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanURL.isEmpty else { return false }
        return !tokenText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || LunaAPIConfig
            .isLoopbackURL(cleanURL)
    }

    public var body: some View {
        NavigationStack {
            Form {
                Section("主服务连接") {
                    TextField("服务地址（例如 https://your-agent-server.example.com）", text: $urlText).keyboardType(.URL)
                        .textInputAutocapitalization(.never).autocorrectionDisabled(true)
                    SecureField("连接口令", text: $tokenText).textInputAutocapitalization(.never)
                        .autocorrectionDisabled(true)
                }
                Section {
                    Button { Task { isTesting = true; defer { isTesting = false }; let r = await maus.testConnection(
                        baseURL: urlText,
                        token: tokenText
                    ); testSucceeded = r.ok; testStatus = r.message } } label: {
                        HStack {
                            if isTesting { ProgressView().controlSize(.small) }
                            else { Image(systemName: "network") }; Text(isTesting ? "正在检查连接…" : "测试连接")
                        }
                    }.disabled(isTesting || !hasInput)
                    if let s = testStatus, !s.isEmpty {
                        Label(s, systemImage: testSucceeded ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                            .font(.caption).foregroundStyle(testSucceeded ? LunaColors.success : LunaColors.danger)
                    }
                }
                if let onScanQR { Section { Button { dismiss(); Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(250)); onScanQR()
                } } label: { Label(
                    "扫码连接电脑",
                    systemImage: "qrcode.viewfinder"
                ) } } }
                if maus.isConfigured {
                    Section {
                        Button(role: .destructive) {
                            maus
                                .clearConfig(); urlText = ""; tokenText = ""; testStatus = "已清除当前连接信息"; testSucceeded =
                                false
                        } label: { Label(
                            "清除当前连接",
                            systemImage: "trash"
                        ) }
                    }
                }
            }
            .navigationTitle("连接我的 AI 电脑").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("保存并连接") { saveAndClose() }.disabled(!hasInput) }
            }
            .onAppear { maus.reloadConfigFromPersistence(); urlText = maus.baseURL; tokenText = maus.resolvedToken }
        }.lunaAdaptiveSheetFrame(minWidth: 460, minHeight: 360)
    }

    private func saveAndClose() {
        let cleanURL = APIClient.trimBaseURL(LunaAPIConfig.migrateLegacyCloudServerURL(urlText)),
            cleanTok = tokenText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanURL.isEmpty, !cleanTok.isEmpty || LunaAPIConfig.isLoopbackURL(cleanURL) else { return }
        AppConfigStore.shared.config.api.mausBotURL = cleanURL; AppConfigStore.shared.config.api.mausBotToken = cleanTok
        _ = AppConfigStore.shared.save(message: "已保存连接信息"); maus.applyConfig(
            baseURL: cleanURL,
            token: cleanTok.isEmpty ? nil : cleanTok
        ); onSaved?(); dismiss()
    }
}

public struct LunaModelSourceTypeBadge: View {
    public let sourceType: LunaModelSourceType; public var customLabel: String?
    public init(sourceType: LunaModelSourceType, customLabel: String? = nil) {
        self.sourceType = sourceType; self.customLabel = customLabel
    }

    public var body: some View {
        let label = (customLabel ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let tint: Color = sourceType == .account ? LunaColors.accent : .orange
        HStack(spacing: 3) {
            Image(systemName: sourceType.symbolName).font(.caption2.weight(.semibold))
            Text(label.isEmpty ? sourceType.displayLabel : label).font(.caption2.weight(.semibold))
        }.padding(.horizontal, 7).padding(.vertical, 2.5).foregroundStyle(tint).background(
            tint.opacity(0.14),
            in: Capsule()
        )
    }
}

// MARK: - 独立轻量半屏：快速切模型弹窗（点选即生效自动收起）

public struct LunaQuickModelPickerSheet: View {
    @Environment(\.dismiss) private var dismiss
    private var maus = LunaMausBotStore.shared
    public let bot: LunaMausBot; public var threadId: String?
    public var onModelChanged: ((String) -> Void)?; public var onOpenFullEditor: (() -> Void)?

    @State private var selectedSourceType: LunaModelSourceType = .account
    @State private var selectedEffort = ""; @State private var savingKey: String? = nil
    @State private var errorMessage: String? = nil; @State private var failedSelection: (
        instanceId: String,
        model: String,
        effort: String
    )? = nil

    public init(
        bot: LunaMausBot,
        threadId: String? = nil,
        onModelChanged: ((String) -> Void)? = nil,
        onOpenFullEditor: (() -> Void)? = nil
    ) {
        self.bot = bot; self.threadId = threadId; self.onModelChanged = onModelChanged; self
            .onOpenFullEditor = onOpenFullEditor
    }

    private var activeInstances: [LunaMausInstance] {
        maus.instances.filter { !LunaDeprecatedProviderFilter.isDeprecated(
            id: $0.id,
            label: $0.label,
            provider: $0.provider
        ) }
        .sorted {
            $0.isAvailable != $1.isAvailable ? $0.isAvailable : $0.cleanSourceName
                .localizedCaseInsensitiveCompare($1.cleanSourceName) == .orderedAscending
        }
    }

    private var filteredInstances: [LunaMausInstance] { activeInstances.filter { $0.sourceType == selectedSourceType } }
    private var currentInstanceId: String { bot.modelSelection?.instanceId ?? "" }
    private var currentModelName: String { bot.modelSelection?.model ?? "" }
    private var effortOptions: [String] {
        let raw = (activeInstances.first(where: { $0.id == currentInstanceId }) ?? filteredInstances.first)?
            .effortLevels ?? []
        return raw.isEmpty ? ["low", "medium", "high"] : raw
    }

    public var body: some View {
        #if os(macOS)
            macCompactBody
        #else
            NavigationStack {
                List {
                    Section {
                        Picker("来源类型", selection: $selectedSourceType) {
                            Text("登录账号").tag(LunaModelSourceType.account); Text("中转密钥").tag(LunaModelSourceType.api)
                        }
                        .pickerStyle(.segmented).listRowInsets(EdgeInsets(
                            top: 6,
                            leading: 0,
                            bottom: 6,
                            trailing: 0
                        )).listRowBackground(Color.clear)
                    }
                    if let err = errorMessage, !err.isEmpty {
                        Section {
                            VStack(alignment: .leading, spacing: 8) {
                                Label(err, systemImage: "exclamationmark.triangle.fill").font(.footnote)
                                    .foregroundStyle(LunaColors.danger)
                                if let r = failedSelection { Button("重试切换") { Task { await applyModel(
                                    instanceId: r.instanceId,
                                    model: r.model,
                                    effort: r.effort
                                ) } }.buttonStyle(.bordered).controlSize(.small) }
                            }.padding(.vertical, 2)
                        }
                    }
                    if filteredInstances.isEmpty {
                        Section {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(selectedSourceType == .account ? "还没有已登录的账号" : "还没有配置模型服务")
                                    .font(.subheadline.weight(.medium)).foregroundStyle(LunaColors.primaryText)
                                Text("可切换另一分类查看，或在「设置 → AI 模型与账号」里直接登录或添加密钥。").font(.caption)
                                    .foregroundStyle(LunaColors.secondaryText)
                            }.padding(.vertical, 4)
                        }
                    } else {
                        ForEach(filteredInstances) { inst in
                            let models = maus.effectiveModelOptions(for: inst.id)
                            let displayModels = models
                                .isEmpty ? (inst.defaultModel.isEmpty ? [] : [inst.defaultModel]) : models
                            if !displayModels.isEmpty {
                                Section {
                                    ForEach(displayModels, id: \.self) { model in
                                        let isCurrent = (inst.id == currentInstanceId && model == currentModelName),
                                            key = "\(inst.id)|\(model)"
                                        Button { Task { await applyModel(
                                            instanceId: inst.id,
                                            model: model,
                                            effort: selectedEffort
                                        ) } } label: {
                                            HStack(spacing: 10) {
                                                Text(model.components(separatedBy: "/").last ?? model)
                                                    .font(.subheadline.weight(isCurrent ? .semibold : .regular))
                                                    .foregroundStyle(LunaColors.primaryText).lineLimit(1)
                                                Spacer()
                                                if savingKey == key { ProgressView().controlSize(.small) }
                                                else if isCurrent {
                                                    Image(systemName: "checkmark.circle.fill")
                                                        .foregroundStyle(LunaColors.accent)
                                                }
                                            }.contentShape(Rectangle())
                                        }.buttonStyle(.plain).disabled(savingKey != nil)
                                    }
                                } header: {
                                    HStack(spacing: 6) {
                                        LunaModelSourceTypeBadge(sourceType: inst.sourceType)
                                        Text(inst.cleanSourceName).font(.caption.weight(.semibold))
                                            .foregroundStyle(LunaColors.primaryText).textCase(nil)
                                        if !inst.isAvailable { Text("未就绪").font(.caption2).foregroundStyle(.orange) }
                                    }
                                }
                            }
                        }
                    }
                    Section {
                        HStack {
                            Text("思考深度").font(.subheadline)
                                .foregroundStyle(LunaColors.primaryText); Spacer(minLength: 10)
                            Picker("思考深度", selection: $selectedEffort) {
                                Text("默认").tag("")
                                ForEach(effortOptions, id: \.self) {
                                    Text(LunaThinkingLevelFormatter.displayLabel(for: $0)).tag($0)
                                }
                            }.pickerStyle(.segmented).frame(maxWidth: 240)
                                .onChange(of: selectedEffort) { _, next in
                                    guard savingKey == nil, !currentInstanceId.isEmpty, !currentModelName.isEmpty,
                                          next != (bot.modelSelection?.thinkingLevelText ?? "") else { return }
                                    Task { await applyModel(
                                        instanceId: currentInstanceId,
                                        model: currentModelName,
                                        effort: next
                                    ) }
                                }
                        }
                    } footer: { Text("点选模型后立即生效并自动关闭。") }
                    if let onOpenFullEditor {
                        Section {
                            Button { dismiss(); Task { @MainActor in
                                try? await Task.sleep(for: .milliseconds(250)); onOpenFullEditor()
                            } } label: {
                                HStack {
                                    Label("编辑助手资料与能力", systemImage: "person.crop.circle.badge.checkmark")
                                        .font(.subheadline).foregroundStyle(LunaColors.primaryText); Spacer()
                                    Image(systemName: "chevron.right").font(.caption2.weight(.semibold))
                                        .foregroundStyle(LunaColors.secondaryText)
                                }
                            }.buttonStyle(.plain)
                        }
                    }
                }
                .navigationTitle("切换模型").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } } }
                .onAppear(perform: seedInitialSelection)
                .task { if maus.isConfigured,
                           maus.instances.isEmpty { await maus.refreshInstances(); seedInitialSelection() }
                }
            }
            .presentationDetents([.medium, .large]).presentationDragIndicator(.visible)
        #endif
    }

    #if os(macOS)
        /// Mac Popover / Sheet 专用自适应布局：严禁硬编码超宽 minWidth 导致 Popover 左右裁切
        private var macCompactBody: some View {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Text("切换模型")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(LunaColors.primaryText)
                    Spacer(minLength: 8)
                    Button("关闭") { dismiss() }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)

                Divider()

                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 14) {
                        Picker("来源类型", selection: $selectedSourceType) {
                            Text("登录账号").tag(LunaModelSourceType.account)
                            Text("中转密钥").tag(LunaModelSourceType.api)
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(maxWidth: .infinity)

                        if let err = errorMessage, !err.isEmpty {
                            VStack(alignment: .leading, spacing: 8) {
                                Label(err, systemImage: "exclamationmark.triangle.fill")
                                    .font(.footnote)
                                    .foregroundStyle(LunaColors.danger)
                                    .fixedSize(horizontal: false, vertical: true)
                                if let r = failedSelection {
                                    Button("重试切换") {
                                        Task { await applyModel(
                                            instanceId: r.instanceId,
                                            model: r.model,
                                            effort: r.effort
                                        ) }
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                }
                            }
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                LunaColors.danger.opacity(0.08),
                                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                            )
                        }

                        if filteredInstances.isEmpty {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(selectedSourceType == .account ? "还没有已登录的账号" : "还没有配置模型服务")
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(LunaColors.primaryText)
                                Text("可切换另一分类查看，或在「设置 → AI 模型与账号」里直接登录或添加密钥。")
                                    .font(.caption)
                                    .foregroundStyle(LunaColors.secondaryText)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                Color.primary.opacity(0.04),
                                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                            )
                        } else {
                            ForEach(filteredInstances) { inst in
                                let models = maus.effectiveModelOptions(for: inst.id)
                                let displayModels = models
                                    .isEmpty ? (inst.defaultModel.isEmpty ? [] : [inst.defaultModel]) : models
                                if !displayModels.isEmpty {
                                    VStack(alignment: .leading, spacing: 6) {
                                        HStack(spacing: 6) {
                                            LunaModelSourceTypeBadge(sourceType: inst.sourceType)
                                            Text(inst.cleanSourceName)
                                                .font(.caption.weight(.semibold))
                                                .foregroundStyle(LunaColors.secondaryText)
                                                .lineLimit(1)
                                                .truncationMode(.tail)
                                            if !inst.isAvailable {
                                                Text("未就绪")
                                                    .font(.caption2)
                                                    .foregroundStyle(.orange)
                                            }
                                            Spacer(minLength: 4)
                                        }

                                        VStack(spacing: 2) {
                                            ForEach(displayModels, id: \.self) { model in
                                                let isCurrent = (inst
                                                    .id == currentInstanceId && model == currentModelName)
                                                let key = "\(inst.id)|\(model)"
                                                Button {
                                                    Task { await applyModel(
                                                        instanceId: inst.id,
                                                        model: model,
                                                        effort: selectedEffort
                                                    ) }
                                                } label: {
                                                    HStack(spacing: 8) {
                                                        Text(model.components(separatedBy: "/").last ?? model)
                                                            .font(.system(
                                                                size: 13,
                                                                weight: isCurrent ? .semibold : .regular
                                                            ))
                                                            .foregroundStyle(LunaColors.primaryText)
                                                            .lineLimit(1)
                                                            .truncationMode(.middle)
                                                        Spacer(minLength: 6)
                                                        if savingKey == key {
                                                            ProgressView().controlSize(.small)
                                                        } else if isCurrent {
                                                            Image(systemName: "checkmark.circle.fill")
                                                                .foregroundStyle(LunaColors.accent)
                                                        }
                                                    }
                                                    .padding(.horizontal, 10)
                                                    .padding(.vertical, 7)
                                                    .frame(maxWidth: .infinity, alignment: .leading)
                                                    .background(
                                                        isCurrent ? LunaColors.accent.opacity(0.10) : Color.clear,
                                                        in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                                                    )
                                                    .contentShape(Rectangle())
                                                }
                                                .buttonStyle(.plain)
                                                .disabled(savingKey != nil)
                                            }
                                        }
                                        .padding(4)
                                        .background(
                                            Color.primary.opacity(0.035),
                                            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        )
                                    }
                                }
                            }
                        }

                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 8) {
                                Text("思考深度")
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(LunaColors.primaryText)
                                Spacer(minLength: 8)
                                Picker("思考深度", selection: $selectedEffort) {
                                    Text("默认").tag("")
                                    ForEach(effortOptions, id: \.self) {
                                        Text(LunaThinkingLevelFormatter.displayLabel(for: $0)).tag($0)
                                    }
                                }
                                .pickerStyle(.segmented)
                                .labelsHidden()
                                .frame(maxWidth: 210)
                                .onChange(of: selectedEffort) { _, next in
                                    guard savingKey == nil, !currentInstanceId.isEmpty, !currentModelName.isEmpty,
                                          next != (bot.modelSelection?.thinkingLevelText ?? "") else { return }
                                    Task { await applyModel(
                                        instanceId: currentInstanceId,
                                        model: currentModelName,
                                        effort: next
                                    ) }
                                }
                            }
                            Text("点选模型后立即生效并自动关闭。")
                                .font(.caption2)
                                .foregroundStyle(LunaColors.secondaryText)
                        }
                        .padding(10)
                        .background(
                            Color.primary.opacity(0.035),
                            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                        )

                        if let onOpenFullEditor {
                            Button {
                                dismiss()
                                Task { @MainActor in
                                    try? await Task.sleep(for: .milliseconds(250))
                                    onOpenFullEditor()
                                }
                            } label: {
                                HStack(spacing: 8) {
                                    Label("编辑助手资料与能力", systemImage: "person.crop.circle.badge.checkmark")
                                        .font(.system(size: 13))
                                        .foregroundStyle(LunaColors.primaryText)
                                    Spacer()
                                    Image(systemName: "chevron.right")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(LunaColors.secondaryText)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 8)
                                .background(
                                    Color.primary.opacity(0.035),
                                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                                )
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(16)
                }
            }
            .frame(minWidth: 340, maxWidth: .infinity, minHeight: 380, maxHeight: .infinity)
            .onAppear(perform: seedInitialSelection)
            .task { if maus.isConfigured,
                       maus.instances.isEmpty { await maus.refreshInstances(); seedInitialSelection() }
            }
        }
    #endif

    private func seedInitialSelection() {
        selectedEffort = bot.modelSelection?.thinkingLevelText ?? ""
        if let m = activeInstances.first(where: { $0.id == currentInstanceId }) { selectedSourceType = m.sourceType }
        else if !currentInstanceId
            .isEmpty { selectedSourceType = LunaModelSourceType.infer(provider: currentInstanceId) }
        else if activeInstances.contains(where: { $0.sourceType == .account }) { selectedSourceType = .account }
        else if activeInstances.contains(where: { $0.sourceType == .api }) { selectedSourceType = .api }
    }

    private func applyModel(instanceId: String, model: String, effort: String) async {
        savingKey = "\(instanceId)|\(model)"; errorMessage = nil; failedSelection = nil; LunaHaptics.selection()
        let res = await maus.updateBotModelSelection(
            botId: bot.id,
            instanceId: instanceId,
            model: model,
            effort: effort.isEmpty ? nil : effort,
            threadId: threadId
        )
        savingKey = nil
        if res.ok { LunaHaptics.success(); onModelChanged?(res.message); dismiss() }
        else { errorMessage = res.message; failedSelection = (
            instanceId,
            model,
            effort
        ) }
    }
}
