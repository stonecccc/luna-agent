import SwiftUI
import LunaCore

// MARK: - 手动连接主服务弹窗 & 来源徽章

public struct LunaMausBotConfigSheet: View {
    @Environment(\.dismiss) private var dismiss
    private var maus = LunaMausBotStore.shared
    var onSaved: (() -> Void)? = nil; var onScanQR: (() -> Void)? = nil
    @State private var urlText = ""; @State private var tokenText = ""; @State private var isTesting = false
    @State private var testStatus: String? = nil; @State private var testSucceeded = false

    public init(onSaved: (() -> Void)? = nil, onScanQR: (() -> Void)? = nil) { self.onSaved = onSaved; self.onScanQR = onScanQR }
    private var hasInput: Bool {
        let cleanURL = urlText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanURL.isEmpty else { return false }
        return !tokenText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || LunaAPIConfig.isLoopbackURL(cleanURL)
    }

    public var body: some View {
        NavigationStack {
            Form {
                Section("主服务连接") {
                    TextField("服务地址（例如 https://your-agent-server.example.com）", text: $urlText).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled(true)
                    SecureField("连接口令", text: $tokenText).textInputAutocapitalization(.never).autocorrectionDisabled(true)
                }
                Section {
                    Button { Task { isTesting = true; defer { isTesting = false }; let r = await maus.testConnection(baseURL: urlText, token: tokenText); testSucceeded = r.ok; testStatus = r.message } } label: {
                        HStack { if isTesting { ProgressView().controlSize(.small) } else { Image(systemName: "network") }; Text(isTesting ? "正在检查连接…" : "测试连接") }
                    }.disabled(isTesting || !hasInput)
                    if let s = testStatus, !s.isEmpty {
                        Label(s, systemImage: testSucceeded ? "checkmark.circle.fill" : "exclamationmark.triangle.fill").font(.caption).foregroundStyle(testSucceeded ? LunaColors.success : LunaColors.danger)
                    }
                }
                if let onScanQR { Section { Button { dismiss(); Task { @MainActor in try? await Task.sleep(for: .milliseconds(250)); onScanQR() } } label: { Label("扫码连接电脑", systemImage: "qrcode.viewfinder") } } }
                if maus.isConfigured {
                    Section { Button(role: .destructive) { maus.clearConfig(); urlText = ""; tokenText = ""; testStatus = "已清除当前连接信息"; testSucceeded = false } label: { Label("清除当前连接", systemImage: "trash") } }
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
        let cleanURL = APIClient.trimBaseURL(LunaAPIConfig.migrateLegacyCloudServerURL(urlText)), cleanTok = tokenText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanURL.isEmpty, (!cleanTok.isEmpty || LunaAPIConfig.isLoopbackURL(cleanURL)) else { return }
        AppConfigStore.shared.config.api.mausBotURL = cleanURL; AppConfigStore.shared.config.api.mausBotToken = cleanTok
        _ = AppConfigStore.shared.save(message: "已保存连接信息"); maus.applyConfig(baseURL: cleanURL, token: cleanTok.isEmpty ? nil : cleanTok); onSaved?(); dismiss()
    }
}

public struct LunaModelSourceTypeBadge: View {
    public let sourceType: LunaModelSourceType; public var customLabel: String? = nil
    public init(sourceType: LunaModelSourceType, customLabel: String? = nil) { self.sourceType = sourceType; self.customLabel = customLabel }

    public var body: some View {
        let label = (customLabel ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let tint: Color = sourceType == .account ? LunaColors.accent : .orange
        HStack(spacing: 3) {
            Image(systemName: sourceType.symbolName).font(.caption2.weight(.semibold))
            Text(label.isEmpty ? sourceType.displayLabel : label).font(.caption2.weight(.semibold))
        }.padding(.horizontal, 7).padding(.vertical, 2.5).foregroundStyle(tint).background(tint.opacity(0.14), in: Capsule())
    }
}

// MARK: - 独立轻量半屏：快速切模型弹窗（点选即生效自动收起）

public struct LunaQuickModelPickerSheet: View {
    @Environment(\.dismiss) private var dismiss
    private var maus = LunaMausBotStore.shared
    public let bot: LunaMausBot; public var threadId: String? = nil
    public var onModelChanged: ((String) -> Void)? = nil; public var onOpenFullEditor: (() -> Void)? = nil

    @State private var selectedSourceType: LunaModelSourceType = .account
    @State private var selectedEffort = ""; @State private var savingKey: String? = nil
    @State private var errorMessage: String? = nil; @State private var failedSelection: (instanceId: String, model: String, effort: String)? = nil

    public init(bot: LunaMausBot, threadId: String? = nil, onModelChanged: ((String) -> Void)? = nil, onOpenFullEditor: (() -> Void)? = nil) {
        self.bot = bot; self.threadId = threadId; self.onModelChanged = onModelChanged; self.onOpenFullEditor = onOpenFullEditor
    }

    private var activeInstances: [LunaMausInstance] {
        maus.instances.filter { !LunaDeprecatedProviderFilter.isDeprecated(id: $0.id, label: $0.label, provider: $0.provider) }
            .sorted { $0.isAvailable != $1.isAvailable ? $0.isAvailable : $0.cleanSourceName.localizedCaseInsensitiveCompare($1.cleanSourceName) == .orderedAscending }
    }
    private var filteredInstances: [LunaMausInstance] { activeInstances.filter { $0.sourceType == selectedSourceType } }
    private var currentInstanceId: String { bot.modelSelection?.instanceId ?? "" }
    private var currentModelName: String { bot.modelSelection?.model ?? "" }
    private var effortOptions: [String] {
        let raw = (activeInstances.first(where: { $0.id == currentInstanceId }) ?? filteredInstances.first)?.effortLevels ?? []
        return raw.isEmpty ? ["low", "medium", "high"] : raw
    }

    public var body: some View {
        #if os(macOS)
        macCompactBody
        #else
        NavigationStack {
            List {
                Section {
                    Picker("来源类型", selection: $selectedSourceType) { Text("登录账号").tag(LunaModelSourceType.account); Text("中转密钥").tag(LunaModelSourceType.api) }
                        .pickerStyle(.segmented).listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0)).listRowBackground(Color.clear)
                }
                if let err = errorMessage, !err.isEmpty {
                    Section {
                        VStack(alignment: .leading, spacing: 8) {
                            Label(err, systemImage: "exclamationmark.triangle.fill").font(.footnote).foregroundStyle(LunaColors.danger)
                            if let r = failedSelection { Button("重试切换") { Task { await applyModel(instanceId: r.instanceId, model: r.model, effort: r.effort) } }.buttonStyle(.bordered).controlSize(.small) }
                        }.padding(.vertical, 2)
                    }
                }
                if filteredInstances.isEmpty {
                    Section {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(selectedSourceType == .account ? "还没有已登录的账号" : "还没有配置模型服务").font(.subheadline.weight(.medium)).foregroundStyle(LunaColors.primaryText)
                            Text("可切换另一分类查看，或在「设置 → AI 模型与账号」里直接登录或添加密钥。").font(.caption).foregroundStyle(LunaColors.secondaryText)
                        }.padding(.vertical, 4)
                    }
                } else {
                    ForEach(filteredInstances) { inst in
                        let models = maus.effectiveModelOptions(for: inst.id)
                        let displayModels = models.isEmpty ? (inst.defaultModel.isEmpty ? [] : [inst.defaultModel]) : models
                        if !displayModels.isEmpty {
                            Section {
                                ForEach(displayModels, id: \.self) { model in
                                    let isCurrent = (inst.id == currentInstanceId && model == currentModelName), key = "\(inst.id)|\(model)"
                                    Button { Task { await applyModel(instanceId: inst.id, model: model, effort: selectedEffort) } } label: {
                                        HStack(spacing: 10) {
                                            Text(model.components(separatedBy: "/").last ?? model).font(.subheadline.weight(isCurrent ? .semibold : .regular)).foregroundStyle(LunaColors.primaryText).lineLimit(1)
                                            Spacer()
                                            if savingKey == key { ProgressView().controlSize(.small) }
                                            else if isCurrent { Image(systemName: "checkmark.circle.fill").foregroundStyle(LunaColors.accent) }
                                        }.contentShape(Rectangle())
                                    }.buttonStyle(.plain).disabled(savingKey != nil)
                                }
                            } header: {
                                HStack(spacing: 6) {
                                    LunaModelSourceTypeBadge(sourceType: inst.sourceType)
                                    Text(inst.cleanSourceName).font(.caption.weight(.semibold)).foregroundStyle(LunaColors.primaryText).textCase(nil)
                                    if !inst.isAvailable { Text("未就绪").font(.caption2).foregroundStyle(.orange) }
                                }
                            }
                        }
                    }
                }
                Section {
                    HStack {
                        Text("思考深度").font(.subheadline).foregroundStyle(LunaColors.primaryText); Spacer(minLength: 10)
                        Picker("思考深度", selection: $selectedEffort) {
                            Text("默认").tag("")
                            ForEach(effortOptions, id: \.self) { Text(LunaThinkingLevelFormatter.displayLabel(for: $0)).tag($0) }
                        }.pickerStyle(.segmented).frame(maxWidth: 240)
                        .onChange(of: selectedEffort) { _, next in
                            guard savingKey == nil, !currentInstanceId.isEmpty, !currentModelName.isEmpty, next != (bot.modelSelection?.thinkingLevelText ?? "") else { return }
                            Task { await applyModel(instanceId: currentInstanceId, model: currentModelName, effort: next) }
                        }
                    }
                } footer: { Text("点选模型后立即生效并自动关闭。") }
                if let onOpenFullEditor {
                    Section {
                        Button { dismiss(); Task { @MainActor in try? await Task.sleep(for: .milliseconds(250)); onOpenFullEditor() } } label: {
                            HStack {
                                Label("编辑助手资料与能力", systemImage: "person.crop.circle.badge.checkmark").font(.subheadline).foregroundStyle(LunaColors.primaryText); Spacer()
                                Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(LunaColors.secondaryText)
                            }
                        }.buttonStyle(.plain)
                    }
                }
            }
            .navigationTitle("切换模型").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } } }
            .onAppear(perform: seedInitialSelection)
            .task { if maus.isConfigured && maus.instances.isEmpty { await maus.refreshInstances(); seedInitialSelection() } }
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
                                    Task { await applyModel(instanceId: r.instanceId, model: r.model, effort: r.effort) }
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(LunaColors.danger.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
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
                        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    } else {
                        ForEach(filteredInstances) { inst in
                            let models = maus.effectiveModelOptions(for: inst.id)
                            let displayModels = models.isEmpty ? (inst.defaultModel.isEmpty ? [] : [inst.defaultModel]) : models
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
                                            let isCurrent = (inst.id == currentInstanceId && model == currentModelName)
                                            let key = "\(inst.id)|\(model)"
                                            Button {
                                                Task { await applyModel(instanceId: inst.id, model: model, effort: selectedEffort) }
                                            } label: {
                                                HStack(spacing: 8) {
                                                    Text(model.components(separatedBy: "/").last ?? model)
                                                        .font(.system(size: 13, weight: isCurrent ? .semibold : .regular))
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
                                    .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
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
                                ForEach(effortOptions, id: \.self) { Text(LunaThinkingLevelFormatter.displayLabel(for: $0)).tag($0) }
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                            .frame(maxWidth: 210)
                            .onChange(of: selectedEffort) { _, next in
                                guard savingKey == nil, !currentInstanceId.isEmpty, !currentModelName.isEmpty, next != (bot.modelSelection?.thinkingLevelText ?? "") else { return }
                                Task { await applyModel(instanceId: currentInstanceId, model: currentModelName, effort: next) }
                            }
                        }
                        Text("点选模型后立即生效并自动关闭。")
                            .font(.caption2)
                            .foregroundStyle(LunaColors.secondaryText)
                    }
                    .padding(10)
                    .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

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
                            .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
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
        .task { if maus.isConfigured && maus.instances.isEmpty { await maus.refreshInstances(); seedInitialSelection() } }
    }
    #endif

    private func seedInitialSelection() {
        selectedEffort = bot.modelSelection?.thinkingLevelText ?? ""
        if let m = activeInstances.first(where: { $0.id == currentInstanceId }) { selectedSourceType = m.sourceType }
        else if !currentInstanceId.isEmpty { selectedSourceType = LunaModelSourceType.infer(provider: currentInstanceId) }
        else if activeInstances.contains(where: { $0.sourceType == .account }) { selectedSourceType = .account }
        else if activeInstances.contains(where: { $0.sourceType == .api }) { selectedSourceType = .api }
    }

    private func applyModel(instanceId: String, model: String, effort: String) async {
        savingKey = "\(instanceId)|\(model)"; errorMessage = nil; failedSelection = nil; LunaHaptics.selection()
        let res = await maus.updateBotModelSelection(botId: bot.id, instanceId: instanceId, model: model, effort: effort.isEmpty ? nil : effort, threadId: threadId)
        savingKey = nil
        if res.ok { LunaHaptics.success(); onModelChanged?(res.message); dismiss() } else { errorMessage = res.message; failedSelection = (instanceId, model, effort) }
    }
}

// MARK: - AI 模型与账号一站式管理页（登录账号 / 连接密钥 / 默认模型 / 新建助手 100% App 内闭环）

public struct LunaModelSourcesView: View {
    private var maus = LunaMausBotStore.shared
    private var tiersStore = LunaSystemModelTiersStore.shared
    @State private var showAddAPI = false
    @State private var showAddAccount = false
    @State private var showCreateBot = false
    public var onConfiguredAnyEngine: (() -> Void)? = nil

    public init(onConfiguredAnyEngine: (() -> Void)? = nil) {
        self.onConfiguredAnyEngine = onConfiguredAnyEngine
    }

    public var body: some View {
        Form {
            LunaModelSourcesSections(
                showAddAPI: $showAddAPI,
                showAddAccount: $showAddAccount,
                showCreateBot: $showCreateBot,
                onConfiguredAnyEngine: onConfiguredAnyEngine
            )
        }
        .lunaReadableWidth(780)
        .navigationTitle("AI 模型与账号")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button { showAddAPI = true } label: { Label("添加连接密钥", systemImage: "key.horizontal.fill") }
                    Button { showAddAccount = true } label: { Label("新增 AI 账号", systemImage: "person.badge.plus") }
                    if maus.isConfigured {
                        Button { showCreateBot = true } label: { Label("新建助手", systemImage: "sparkles") }
                    }
                } label: {
                    Label("添加", systemImage: "plus")
                }
            }
        }
        .refreshable {
            await maus.refreshInstances()
            await maus.refreshServerConfig()
            await tiersStore.refreshIfNeeded(force: true)
        }
        .task {
            if maus.isConfigured {
                async let i: Void = maus.refreshInstances()
                async let c: Void = maus.refreshServerConfig()
                async let t: Void = tiersStore.refreshIfNeeded()
                _ = await (i, c, t)
            }
        }
        .sheet(isPresented: $showAddAPI) {
            LunaAddCustomAPISheet {
                onConfiguredAnyEngine?()
            }
        }
        .sheet(isPresented: $showAddAccount) {
            LunaAddAccountSheet {
                onConfiguredAnyEngine?()
            }
        }
        .sheet(isPresented: $showCreateBot) {
            LunaMausCreateBotSheet()
        }
    }
}

public struct LunaModelSourcesSections: View {
    private var maus = LunaMausBotStore.shared
    private var tiersStore = LunaSystemModelTiersStore.shared
    @Binding var showAddAPI: Bool
    var showAddAccount: Binding<Bool>?
    var showCreateBot: Binding<Bool>?
    var showPrimaryTiersLink: Bool
    var onConfiguredAnyEngine: (() -> Void)?

    @State private var localShowAddAccount = false
    @State private var localShowCreateBot = false
    @State private var statusBanner: String? = nil
    @State private var statusIsError = false
    @State private var deletingId: String? = nil
    @State private var installingIds: Set<String> = []
    @State private var refreshingModelIds: Set<String> = []
    @State private var checkingIds: Set<String> = []
    @State private var signingOutIds: Set<String> = []
    @State private var checkResults: [String: (ok: Bool, text: String)] = [:]
    @State private var authSheetInstance: LunaMausInstance? = nil
    @State private var pendingSignOutInstance: LunaMausInstance? = nil
    @State private var pendingDeleteInstance: LunaMausInstance? = nil
    @State private var defaultSelection: LunaMausBotModelSelection? = nil
    @State private var isSavingDefaultModel = false

    public init(
        showAddAPI: Binding<Bool>,
        showAddAccount: Binding<Bool>? = nil,
        showCreateBot: Binding<Bool>? = nil,
        showPrimaryTiersLink: Bool = true,
        onConfiguredAnyEngine: (() -> Void)? = nil
    ) {
        self._showAddAPI = showAddAPI
        self.showAddAccount = showAddAccount
        self.showCreateBot = showCreateBot
        self.showPrimaryTiersLink = showPrimaryTiersLink
        self.onConfiguredAnyEngine = onConfiguredAnyEngine
    }

    private struct UnifiedSourceItem: Identifiable {
        let id, name, statusText: String
        let sourceType: LunaModelSourceType
        let isAvailable, isRemovable: Bool
        let models: [String]
        let instance: LunaMausInstance?
        var instanceId: String? { instance?.id }
    }

    private var allSources: [UnifiedSourceItem] {
        var result: [UnifiedSourceItem] = [], seen = Set<String>()
        for inst in maus.instances where !LunaDeprecatedProviderFilter.isDeprecated(id: inst.id, label: inst.label, provider: inst.provider) {
            let name = inst.cleanSourceName
            seen.insert("\(inst.sourceType.rawValue)|\(name.lowercased())")
            seen.insert("\(inst.sourceType.rawValue)|\(inst.id.lowercased())")
            result.append(.init(
                id: "inst-\(inst.id)",
                name: name,
                statusText: inst.statusSummaryText,
                sourceType: inst.sourceType,
                isAvailable: inst.isAvailable,
                isRemovable: inst.isRemovable,
                models: maus.effectiveModelOptions(for: inst.id),
                instance: inst
            ))
        }
        var grouped: [String: (type: LunaModelSourceType, name: String, models: [String])] = [:], order: [String] = []
        for opt in tiersStore.availableModels where !LunaDeprecatedProviderFilter.isDeprecated(id: opt.provider, label: opt.sourceName, provider: opt.providerName, ref: opt.ref) {
            let kName = "\(opt.sourceType.rawValue)|\(opt.sourceName.lowercased())"
            guard !seen.contains(kName), !seen.contains("\(opt.sourceType.rawValue)|\(opt.provider.lowercased())") else { continue }
            if grouped[kName] == nil { order.append(kName); grouped[kName] = (opt.sourceType, opt.sourceName, []) }
            if !opt.compactTitle.isEmpty && !(grouped[kName]?.models.contains(opt.compactTitle) ?? false) { grouped[kName]?.models.append(opt.compactTitle) }
        }
        for key in order {
            guard let item = grouped[key] else { continue }
            result.append(.init(
                id: "tier-\(key)",
                name: item.name,
                statusText: item.type == .api ? "可用于主力与备选模型" : "已登录，可用于模型切换",
                sourceType: item.type,
                isAvailable: true,
                isRemovable: false,
                models: item.models,
                instance: nil
            ))
        }
        return result.sorted { $0.isAvailable != $1.isAvailable ? $0.isAvailable : $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private var availableEngineInstances: [LunaMausInstance] {
        maus.instances.filter { $0.isAvailable && !LunaDeprecatedProviderFilter.isDeprecated(id: $0.id, label: $0.label, provider: $0.provider) }
    }

    private func triggerAddAccount() {
        if let binding = showAddAccount { binding.wrappedValue = true } else { localShowAddAccount = true }
    }

    private func triggerCreateBot() {
        if let binding = showCreateBot { binding.wrappedValue = true } else { localShowCreateBot = true }
    }

    private func needsInstall(_ inst: LunaMausInstance) -> Bool {
        let stateLow = inst.state.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let reasonLow = (inst.reason ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return stateLow == "missing" || stateLow == "not_installed" || reasonLow.contains("not installed") || reasonLow.contains("未安装")
    }

    public var body: some View {
        let accounts = allSources.filter { $0.sourceType == .account }
        let apis = allSources.filter { $0.sourceType == .api }

        if let b = statusBanner, !b.isEmpty {
            Section {
                HStack(spacing: 8) {
                    Image(systemName: statusIsError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                        .foregroundStyle(statusIsError ? LunaColors.danger : LunaColors.success)
                    Text(b).font(.footnote).foregroundStyle(statusIsError ? LunaColors.danger : LunaColors.success)
                }
            }
        }

        if maus.isConfigured && availableEngineInstances.isEmpty && !maus.instances.isEmpty {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Label("还没有可用的 AI 大脑", systemImage: "sparkles")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.orange)
                    Text("在下面登录一个 AI 账号，或填写连接密钥，10 秒配好即可开聊。")
                        .font(.caption)
                        .foregroundStyle(LunaColors.secondaryText)
                    HStack(spacing: 10) {
                        Button { showAddAPI = true } label: {
                            Label("填连接密钥", systemImage: "key.horizontal.fill")
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)

                        Button { triggerAddAccount() } label: {
                            Label("新增账号", systemImage: "person.badge.plus")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
                .padding(.vertical, 4)
            }
        }

        if showPrimaryTiersLink {
            Section {
                NavigationLink {
                    LunaSystemModelTiersView()
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "square.stack.3d.up.fill")
                            .foregroundStyle(LunaColors.accent)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("主力与备选模型")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(LunaColors.primaryText)
                            Text("当前主力：\(tiersStore.primaryPreviewText)")
                                .font(.caption)
                                .foregroundStyle(LunaColors.secondaryText)
                                .lineLimit(1)
                        }
                        Spacer()
                    }
                }

                if !availableEngineInstances.isEmpty {
                    Menu {
                        ForEach(availableEngineInstances) { inst in
                            let opts = maus.effectiveModelOptions(for: inst.id)
                            let candidates = opts.isEmpty ? (inst.defaultModel.isEmpty ? [] : [inst.defaultModel]) : Array(opts.prefix(12))
                            if !candidates.isEmpty {
                                Section(inst.cleanSourceName) {
                                    ForEach(candidates, id: \.self) { m in
                                        Button {
                                            Task {
                                                isSavingDefaultModel = true
                                                let r = await maus.updateDefaultModelSelection(instanceId: inst.id, model: m)
                                                isSavingDefaultModel = false
                                                statusIsError = !r.ok
                                                statusBanner = r.message
                                                if r.ok {
                                                    LunaHaptics.success()
                                                    defaultSelection = LunaMausBotModelSelection(instanceId: inst.id, model: m)
                                                }
                                            }
                                        } label: {
                                            let isCurrent = defaultSelection?.instanceId == inst.id && defaultSelection?.model == m
                                            Label(m.components(separatedBy: "/").last ?? m, systemImage: isCurrent ? "checkmark" : "cpu")
                                        }
                                    }
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "cpu.fill")
                                .foregroundStyle(LunaColors.accent)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("新助手默认大脑")
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(LunaColors.primaryText)
                                let curName = (defaultSelection?.model?.components(separatedBy: "/").last) ?? "跟随系统自动选择"
                                Text("当前默认：\(curName)")
                                    .font(.caption)
                                    .foregroundStyle(LunaColors.secondaryText)
                                    .lineLimit(1)
                            }
                            Spacer()
                            if isSavingDefaultModel { ProgressView().controlSize(.small) }
                            else { Text("切换").font(.caption.weight(.semibold)).foregroundStyle(LunaColors.accent) }
                        }
                    }
                    .disabled(isSavingDefaultModel)
                }

                if maus.isConfigured {
                    Button { triggerCreateBot() } label: {
                        Label("新建一位 AI 助手", systemImage: "plus.bubble.fill")
                            .font(.subheadline.weight(.medium))
                    }
                }
            } header: {
                Text("默认模型与助手")
            }
        }

        Section {
            if accounts.isEmpty {
                Text(!maus.isConfigured ? "扫码连接电脑后，可在这里直接登录 Google Gemini、Claude、ChatGPT 等账号。" : "还没有添加 AI 账号，点下方按钮即可登录。")
                    .font(.caption)
                    .foregroundStyle(LunaColors.secondaryText)
            } else {
                ForEach(accounts, content: sourceRow)
            }
            if maus.isConfigured {
                Button { triggerAddAccount() } label: {
                    Label("新增 AI 账号（Claude / ChatGPT / Gemini）", systemImage: "person.badge.plus")
                        .font(.subheadline.weight(.medium))
                }
            }
        } header: {
            HStack(spacing: 6) {
                Image(systemName: LunaModelSourceType.account.symbolName).foregroundStyle(LunaColors.accent)
                Text("登录账号（\(accounts.count)）")
            }
        } footer: {
            Text("直接在 App 内完成登录、安装和退出，无需跳转网页后台。")
        }

        Section {
            if apis.isEmpty {
                Text("还没有添加模型服务与密钥，点下方按钮 10 秒接入。")
                    .font(.caption)
                    .foregroundStyle(LunaColors.secondaryText)
            } else {
                ForEach(apis, content: sourceRow)
            }
            Button { showAddAPI = true } label: {
                Label("添加模型服务与连接密钥", systemImage: "plus.circle.fill")
                    .font(.subheadline.weight(.medium))
            }
        } header: {
            HStack(spacing: 6) {
                Image(systemName: LunaModelSourceType.api.symbolName).foregroundStyle(.orange)
                Text("模型服务与密钥（\(apis.count)）")
            }
        } footer: {
            Text("支持 LLMRelay 中转站、DeepSeek、OpenAI、Anthropic、OpenRouter 与自定义服务，填完即可一键测通。")
        }
        .task {
            if maus.isConfigured {
                defaultSelection = await maus.fetchDefaultModelSelection()
            }
        }
        .sheet(item: $authSheetInstance) { inst in
            LunaInstanceAuthSheet(instance: inst) {
                statusIsError = false
                statusBanner = "「\(inst.cleanSourceName)」已登录并可使用"
                onConfiguredAnyEngine?()
            }
        }
        .sheet(isPresented: $localShowAddAccount) {
            LunaAddAccountSheet {
                onConfiguredAnyEngine?()
            }
        }
        .sheet(isPresented: $localShowCreateBot) {
            LunaMausCreateBotSheet()
        }
        .confirmationDialog(
            "退出「\(pendingSignOutInstance?.cleanSourceName ?? "")」的登录？",
            isPresented: Binding(get: { pendingSignOutInstance != nil }, set: { if !$0 { pendingSignOutInstance = nil } }),
            titleVisibility: .visible
        ) {
            Button("退出登录", role: .destructive) {
                guard let target = pendingSignOutInstance else { return }
                pendingSignOutInstance = nil
                Task {
                    signingOutIds.insert(target.id)
                    let r = await maus.signOutInstance(instanceId: target.id)
                    signingOutIds.remove(target.id)
                    statusIsError = !r.ok
                    statusBanner = r.message
                }
            }
            Button("取消", role: .cancel) { pendingSignOutInstance = nil }
        } message: {
            Text("退出后可随时再次登录，不会删除历史对话记录。")
        }
        .confirmationDialog(
            "移除「\(pendingDeleteInstance?.cleanSourceName ?? "")」？",
            isPresented: Binding(get: { pendingDeleteInstance != nil }, set: { if !$0 { pendingDeleteInstance = nil } }),
            titleVisibility: .visible
        ) {
            Button("确认移除", role: .destructive) {
                guard let target = pendingDeleteInstance else { return }
                pendingDeleteInstance = nil
                Task {
                    deletingId = target.id
                    let r = await maus.deleteInstance(instanceId: target.id)
                    deletingId = nil
                    statusIsError = !r.ok
                    statusBanner = r.message
                }
            }
            Button("取消", role: .cancel) { pendingDeleteInstance = nil }
        } message: {
            Text("移除后该来源将不再出现在模型列表里，随时可以重新添加。")
        }
    }

    @ViewBuilder private func sourceRow(_ item: UnifiedSourceItem) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(item.name).font(.subheadline.weight(.semibold)).foregroundStyle(LunaColors.primaryText)
                Spacer()
                let badgeText: String = {
                    if let inst = item.instance, needsInstall(inst) { return "待安装" }
                    return item.isAvailable ? (item.sourceType == .account ? "已登录" : "可用") : (item.sourceType == .account ? "待登录" : "待配置")
                }()
                LunaStatusBadge(text: badgeText, tone: item.isAvailable ? .success : .warning)
            }

            Text(item.statusText)
                .font(.caption)
                .foregroundStyle(item.isAvailable ? LunaColors.secondaryText : .orange)

            if !item.models.isEmpty {
                Text("可用模型（\(item.models.count)）：\(item.models.prefix(4).joined(separator: " · "))\(item.models.count > 4 ? " …" : "")")
                    .font(.caption2)
                    .foregroundStyle(LunaColors.secondaryText)
                    .lineLimit(2)
            }

            if let inst = item.instance {
                let instId = inst.id
                if let res = checkResults[instId] {
                    Label(res.text, systemImage: res.ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .font(.caption2)
                        .foregroundStyle(res.ok ? LunaColors.success : LunaColors.danger)
                }

                HStack(spacing: 8) {
                    if item.sourceType == .account && needsInstall(inst) {
                        Button {
                            Task {
                                installingIds.insert(instId)
                                let r = await maus.installInstance(instanceId: instId)
                                installingIds.remove(instId)
                                checkResults[instId] = (r.ok, r.message)
                                if r.ok { LunaHaptics.success(); onConfiguredAnyEngine?() }
                            }
                        } label: {
                            HStack(spacing: 4) {
                                if installingIds.contains(instId) { ProgressView().controlSize(.mini) }
                                else { Image(systemName: "arrow.down.circle.fill") }
                                Text(installingIds.contains(instId) ? "安装中…" : "一键安装")
                            }
                            .font(.caption.weight(.semibold))
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.mini)
                        .disabled(installingIds.contains(instId))
                    } else if item.sourceType == .account && (!item.isAvailable || inst.authenticated == false) {
                        Button {
                            LunaHaptics.selection()
                            authSheetInstance = inst
                        } label: {
                            Label("登录账号", systemImage: "person.badge.key.fill")
                                .font(.caption.weight(.semibold))
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.mini)
                    } else if item.sourceType == .api && !item.isAvailable {
                        Button {
                            showAddAPI = true
                        } label: {
                            Label("填写密钥", systemImage: "key.horizontal.fill")
                                .font(.caption.weight(.semibold))
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.mini)
                    }

                    Button {
                        Task {
                            checkingIds.insert(instId)
                            let r = await maus.checkInstance(instanceId: instId)
                            checkingIds.remove(instId)
                            checkResults[instId] = (r.ok, r.message)
                            if r.ok { LunaHaptics.success() }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            if checkingIds.contains(instId) { ProgressView().controlSize(.mini) }
                            else { Image(systemName: "bolt.horizontal.circle") }
                            Text(checkingIds.contains(instId) ? "测试中…" : "测通")
                        }
                        .font(.caption.weight(.medium))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .disabled(checkingIds.contains(instId))

                    if item.isAvailable {
                        Button {
                            Task {
                                refreshingModelIds.insert(instId)
                                let r = await maus.refreshInstanceModels(instanceId: instId)
                                refreshingModelIds.remove(instId)
                                checkResults[instId] = (r.ok, r.message)
                                if r.ok { LunaHaptics.success() }
                            }
                        } label: {
                            HStack(spacing: 4) {
                                if refreshingModelIds.contains(instId) { ProgressView().controlSize(.mini) }
                                else { Image(systemName: "arrow.clockwise") }
                                Text(refreshingModelIds.contains(instId) ? "刷新中…" : "刷新模型")
                            }
                            .font(.caption.weight(.medium))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                        .disabled(refreshingModelIds.contains(instId))
                    }

                    Spacer()

                    if item.sourceType == .account && inst.authenticated == true {
                        Button(role: .destructive) {
                            pendingSignOutInstance = inst
                        } label: {
                            Text(signingOutIds.contains(instId) ? "退出中…" : "退出").font(.caption)
                        }
                        .disabled(signingOutIds.contains(instId))
                    }

                    if item.isRemovable {
                        Button(role: .destructive) {
                            pendingDeleteInstance = inst
                        } label: {
                            Text(deletingId == instId ? "移除中…" : "移除").font(.caption)
                        }
                        .disabled(deletingId == instId)
                    }
                }
                .padding(.top, 2)
            }
        }
        .padding(.vertical, 3)
    }
}

// MARK: - 通用账号登录弹窗（设备码一键复制 / 网页授权 / 粘贴验证码三模式全支持）

public struct LunaInstanceAuthSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    private var maus = LunaMausBotStore.shared

    public let instance: LunaMausInstance
    public var onSuccess: (() -> Void)? = nil

    @State private var flow: LunaMausAuthFlowState? = nil
    @State private var isStarting = true
    @State private var isSubmittingCode = false
    @State private var codeInput = ""
    @State private var statusText: String? = nil
    @State private var errorMessage: String? = nil
    @State private var didCopyCode = false
    @State private var pollTask: Task<Void, Never>? = nil

    public init(instance: LunaMausInstance, onSuccess: (() -> Void)? = nil) {
        self.instance = instance
        self.onSuccess = onSuccess
    }

    private var authURLString: String? {
        for cand in [flow?.verificationUrl, flow?.authorizeUrl] {
            if let t = cand?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty { return t }
        }
        return nil
    }

    public var body: some View {
        NavigationStack {
            Form {
                if isStarting {
                    Section {
                        HStack(spacing: 12) {
                            ProgressView()
                            Text("正在准备「\(instance.cleanSourceName)」登录信息…")
                                .font(.subheadline)
                                .foregroundStyle(LunaColors.secondaryText)
                        }
                        .padding(.vertical, 8)
                    }
                } else if flow?.phase == "succeeded" {
                    Section {
                        VStack(alignment: .leading, spacing: 10) {
                            Label("登录成功！", systemImage: "checkmark.circle.fill")
                                .font(.headline)
                                .foregroundStyle(LunaColors.success)
                            Text("「\(instance.cleanSourceName)」已连接并可直接用于对话。")
                                .font(.subheadline)
                                .foregroundStyle(LunaColors.secondaryText)
                        }
                        .padding(.vertical, 6)
                    }
                } else {
                    if let userCode = flow?.userCode?.trimmingCharacters(in: .whitespacesAndNewlines), !userCode.isEmpty {
                        Section("第 1 步：复制登录验证码") {
                            HStack {
                                Text(userCode)
                                    .font(.title2.monospaced().bold())
                                    .foregroundStyle(LunaColors.primaryText)
                                    .textSelection(.enabled)
                                Spacer()
                                Button {
                                    LunaClipboard.copy(userCode)
                                    didCopyCode = true
                                    LunaHaptics.success()
                                } label: {
                                    Label(didCopyCode ? "已复制" : "复制", systemImage: didCopyCode ? "checkmark" : "doc.on.doc")
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                            .padding(.vertical, 4)

                            if let urlStr = authURLString, let url = URL(string: urlStr) {
                                Button {
                                    LunaClipboard.copy(userCode)
                                    didCopyCode = true
                                    openURL(url)
                                } label: {
                                    Label("复制验证码并打开登录网页", systemImage: "safari.fill")
                                        .frame(maxWidth: .infinity)
                                }
                                .buttonStyle(.borderedProminent)
                            }
                        }
                    } else if let urlStr = authURLString, let url = URL(string: urlStr) {
                        Section("第 1 步：打开登录网页") {
                            Button {
                                openURL(url)
                            } label: {
                                Label("打开「\(instance.cleanSourceName)」登录页面", systemImage: "safari.fill")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.borderedProminent)
                        }
                    }

                    if let flowId = flow?.flowId, !flowId.isEmpty {
                        Section {
                            TextField("把网页上显示的验证码或链接粘在这里", text: $codeInput)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                            Button {
                                Task { await submitManualCode(flowId: flowId) }
                            } label: {
                                HStack {
                                    if isSubmittingCode { ProgressView().controlSize(.small) }
                                    Text(isSubmittingCode ? "正在验证…" : "提交验证码完成登录")
                                }
                            }
                            .disabled(isSubmittingCode || codeInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        } header: {
                            Text("第 2 步：完成授权（若网页自动跳转则无需填写）")
                        } footer: {
                            Text("网页点同意后，本页会自动检测登录状态；若网页给了一串验证码或回调链接，粘到上面点提交即可。")
                        }
                    }

                    if let statusText, !statusText.isEmpty {
                        Section {
                            HStack(spacing: 8) {
                                ProgressView().controlSize(.small)
                                Text(statusText).font(.footnote).foregroundStyle(LunaColors.secondaryText)
                            }
                        }
                    }
                }

                if let err = errorMessage, !err.isEmpty {
                    Section {
                        VStack(alignment: .leading, spacing: 8) {
                            Label(err, systemImage: "exclamationmark.triangle.fill")
                                .font(.footnote)
                                .foregroundStyle(LunaColors.danger)
                            Button("重新发起登录") {
                                Task { await beginAuth() }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }
                }
            }
            .navigationTitle("登录 \(instance.cleanSourceName)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(flow?.phase == "succeeded" ? "完成" : "取消") {
                        cancelAndClose()
                    }
                }
            }
            .task { await beginAuth() }
            .onDisappear { pollTask?.cancel() }
        }
        .lunaAdaptiveSheetFrame(minWidth: 460, minHeight: 420)
    }

    private func beginAuth() async {
        pollTask?.cancel()
        isStarting = true
        errorMessage = nil
        statusText = nil
        let res = await maus.startInstanceAuth(instanceId: instance.id)
        isStarting = false
        guard res.ok else {
            errorMessage = res.message
            return
        }
        flow = res.flow
        if res.flow?.phase == "succeeded" {
            LunaHaptics.success()
            onSuccess?()
            return
        }
        if let fid = res.flow?.flowId, !fid.isEmpty {
            statusText = "正在等待你在网页中确认登录…"
            startPolling(flowId: fid)
        }
    }

    private func startPolling(flowId: String) {
        pollTask?.cancel()
        pollTask = Task { @MainActor in
            for _ in 0..<120 {
                try? await Task.sleep(for: .seconds(2.5))
                guard !Task.isCancelled else { return }
                guard let latest = await maus.pollInstanceAuthStatus(instanceId: instance.id, flowId: flowId) else { continue }
                flow = latest
                if latest.phase == "succeeded" {
                    statusText = nil
                    errorMessage = nil
                    LunaHaptics.success()
                    onSuccess?()
                    return
                }
                if latest.phase == "failed" || latest.phase == "cancelled" || latest.phase == "expired" {
                    statusText = nil
                    errorMessage = "登录未能完成或已超时，点下方「重新发起登录」再试一次。"
                    return
                }
            }
        }
    }

    private func submitManualCode(flowId: String) async {
        isSubmittingCode = true
        errorMessage = nil
        let res = await maus.completeInstanceAuth(instanceId: instance.id, flowId: flowId, codeOrCallback: codeInput)
        isSubmittingCode = false
        if res.ok {
            pollTask?.cancel()
            flow?.phase = "succeeded"
            statusText = nil
            LunaHaptics.success()
            onSuccess?()
            dismiss()
        } else {
            errorMessage = res.message
        }
    }

    private func cancelAndClose() {
        pollTask?.cancel()
        if let fid = flow?.flowId, !fid.isEmpty, flow?.phase != "succeeded" {
            Task { await maus.cancelInstanceAuth(instanceId: instance.id, flowId: fid) }
        }
        dismiss()
    }
}

// MARK: - 新增订阅制 AI 账号弹窗

public struct LunaAddAccountSheet: View {
    @Environment(\.dismiss) private var dismiss
    private var maus = LunaMausBotStore.shared
    public var onAdded: (() -> Void)? = nil

    private enum AccountKind: String, CaseIterable, Identifiable {
        case claude = "Claude 账号"
        case chatgpt = "ChatGPT 账号"
        case antigravity = "Google / Gemini 账号"
        var id: String { rawValue }
    }

    @State private var selectedKind: AccountKind = .claude
    @State private var displayName = ""
    @State private var isSaving = false
    @State private var errorMessage: String? = nil

    public init(onAdded: (() -> Void)? = nil) { self.onAdded = onAdded }

    public var body: some View {
        NavigationStack {
            Form {
                Section("选择账号类型") {
                    Picker("账号类型", selection: $selectedKind) {
                        ForEach(AccountKind.allCases) { kind in
                            Text(kind.rawValue).tag(kind)
                        }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                }

                Section("给这个账号起个名字") {
                    TextField("例如：我的主力账号 / 备用账号", text: $displayName)
                }

                if let err = errorMessage, !err.isEmpty {
                    Section {
                        VStack(alignment: .leading, spacing: 8) {
                            Label(err, systemImage: "exclamationmark.triangle.fill")
                                .font(.footnote)
                                .foregroundStyle(LunaColors.danger)
                            Button("重试添加") { Task { await submit() } }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                        }
                    }
                }
            }
            .navigationTitle("新增 AI 账号")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isSaving ? "添加中…" : "添加") { Task { await submit() } }
                        .disabled(isSaving || displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .lunaAdaptiveSheetFrame(minWidth: 440, minHeight: 380)
    }

    private func submit() async {
        let name = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        isSaving = true
        errorMessage = nil
        let res: (ok: Bool, message: String)
        switch selectedKind {
        case .claude: res = await maus.addClaudeAccount(displayName: name)
        case .chatgpt: res = await maus.addChatGPTAccount(displayName: name)
        case .antigravity: res = await maus.addAntigravityAccount(displayName: name)
        }
        isSaving = false
        if res.ok {
            LunaHaptics.success()
            onAdded?()
            dismiss()
        } else {
            errorMessage = res.message
        }
    }
}

// MARK: - 快速接入模型服务与密钥弹窗（含主流预设 + 一键测通 + 自动写入电脑端）

public struct LunaAddCustomAPISheet: View {
    @Environment(\.dismiss) private var dismiss
    private var maus = LunaMausBotStore.shared
    public var onSaved: (() -> Void)? = nil

    @State private var selectedPresetId = LunaModelSetupOnboardingPolicyCore.quickServicePresets.first?.id ?? "llmrelay"
    @State private var displayName = "LLMRelay 中转站"
    @State private var endpointURL = "https://llmrelay.ai/v1"
    @State private var apiKey = ""
    @State private var modelsText = ""
    @State private var isTesting = false
    @State private var testFeedback: (ok: Bool, text: String)? = nil
    @State private var isSaving = false
    @State private var errorMessage: String? = nil

    public init(onSaved: (() -> Void)? = nil) { self.onSaved = onSaved }

    private var selectedPreset: LunaModelSetupOnboardingPolicyCore.ServicePreset {
        LunaModelSetupOnboardingPolicyCore.quickServicePresets.first(where: { $0.id == selectedPresetId })
            ?? LunaModelSetupOnboardingPolicyCore.quickServicePresets[0]
    }

    private var canTestOrSave: Bool {
        guard !isSaving && !isTesting else { return false }
        let hasKey = !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if selectedPreset.usesOpenAICompatEndpoint {
            return hasKey
                && !displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && !endpointURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        return hasKey
    }

    public var body: some View {
        NavigationStack {
            Form {
                Section("选择模型服务") {
                    Picker("服务预设", selection: $selectedPresetId) {
                        ForEach(LunaModelSetupOnboardingPolicyCore.quickServicePresets) { preset in
                            Text(preset.title).tag(preset.id)
                        }
                    }
                    .onChange(of: selectedPresetId) { _, _ in
                        let p = selectedPreset
                        displayName = p.id == "custom" ? "" : p.title
                        endpointURL = p.defaultURL
                        testFeedback = nil
                        errorMessage = nil
                    }
                    Text(selectedPreset.subtitle)
                        .font(.caption)
                        .foregroundStyle(LunaColors.secondaryText)
                }

                Section("填写连接密钥") {
                    if selectedPreset.usesOpenAICompatEndpoint {
                        TextField("名称（如 LLMRelay / DeepSeek）", text: $displayName)
                        TextField("服务地址（如 https://api.example.com/v1）", text: $endpointURL)
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }
                    SecureField(selectedPreset.keyPlaceholder, text: $apiKey)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()

                    Button {
                        Task { await runKeyTest() }
                    } label: {
                        HStack {
                            if isTesting { ProgressView().controlSize(.small) }
                            else { Image(systemName: "bolt.horizontal.circle") }
                            Text(isTesting ? "正在测通…" : "先测一下能不能用")
                        }
                    }
                    .disabled(!canTestOrSave)

                    if let fb = testFeedback {
                        Label(fb.text, systemImage: fb.ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(fb.ok ? LunaColors.success : LunaColors.danger)
                    }
                }

                if selectedPreset.usesOpenAICompatEndpoint {
                    Section("可用模型（可选）") {
                        TextField("留空会自动获取模型列表", text: $modelsText)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }
                }

                if let err = errorMessage, !err.isEmpty {
                    Section {
                        VStack(alignment: .leading, spacing: 8) {
                            Label(err, systemImage: "exclamationmark.triangle.fill")
                                .font(.footnote)
                                .foregroundStyle(LunaColors.danger)
                            Button("重试保存") { Task { await submitAddAPI() } }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                        }
                    }
                }
            }
            .navigationTitle("添加模型服务")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isSaving ? "保存中…" : "保存并启用") { Task { await submitAddAPI() } }
                        .disabled(!canTestOrSave)
                }
            }
        }
        .lunaAdaptiveSheetFrame(minWidth: 460, minHeight: 440)
    }

    private func runKeyTest() async {
        isTesting = true
        testFeedback = nil
        errorMessage = nil
        let urlArg = selectedPreset.usesOpenAICompatEndpoint ? endpointURL : nil
        let res = await maus.testAPIProviderKey(provider: selectedPreset.providerKey, key: apiKey, url: urlArg)
        isTesting = false
        testFeedback = (res.ok, res.message)
        if res.ok { LunaHaptics.success() }
    }

    private func submitAddAPI() async {
        isSaving = true
        errorMessage = nil
        let res: (ok: Bool, message: String)
        if selectedPreset.usesOpenAICompatEndpoint {
            let models = modelsText.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            res = await maus.addOpenAICompatEndpoint(displayName: displayName, url: endpointURL, key: apiKey, models: models)
        } else {
            res = await maus.saveAPIProvider(provider: selectedPreset.providerKey, key: apiKey)
        }
        isSaving = false
        if res.ok {
            LunaHaptics.success()
            onSaved?()
            dismiss()
        } else {
            errorMessage = res.message.isEmpty ? "没能保存这项模型服务，请核对地址和密钥后重试。" : res.message
        }
    }
}

// MARK: - 新装零引擎 1 屏极简引导（「选一个 AI 大脑」，仅 engines == 0 时弹出，老用户零打扰）

public struct LunaZeroEngineSetupSheet: View {
    @Environment(\.dismiss) private var dismiss
    private var maus = LunaMausBotStore.shared
    public var onCompleted: () -> Void
    public var onSkip: () -> Void

    @State private var showAddKeySheet = false
    @State private var showAccountsSheet = false

    public init(onCompleted: @escaping () -> Void, onSkip: @escaping () -> Void) {
        self.onCompleted = onCompleted
        self.onSkip = onSkip
    }

    public var body: some View {
        NavigationStack {
            VStack(spacing: 22) {
                Spacer(minLength: 8)

                LunaBrandMark(size: 56, showGlow: true)

                VStack(spacing: 8) {
                    Text("选一个 AI 大脑")
                        .font(.title2.bold())
                        .foregroundStyle(LunaColors.primaryText)
                    Text("连上任意一个连接密钥或 AI 账号，就能立刻开始聊天。")
                        .font(.subheadline)
                        .foregroundStyle(LunaColors.secondaryText)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 12)
                }

                VStack(spacing: 12) {
                    Button {
                        LunaHaptics.selection()
                        showAddKeySheet = true
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "key.horizontal.fill")
                            VStack(alignment: .leading, spacing: 2) {
                                Text("填一个连接密钥（推荐）").font(.subheadline.weight(.semibold))
                                Text("支持 LLMRelay 中转、DeepSeek、OpenAI、Anthropic 等").font(.caption2).opacity(0.85)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                        }
                        .padding(.vertical, 6)
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)

                    Button {
                        LunaHaptics.selection()
                        showAccountsSheet = true
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "person.crop.circle.badge.checkmark")
                            VStack(alignment: .leading, spacing: 2) {
                                Text("登录我的 AI 账号").font(.subheadline.weight(.semibold))
                                Text("直接登录 Claude、ChatGPT 或 Google Gemini").font(.caption2).foregroundStyle(LunaColors.secondaryText)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(LunaColors.secondaryText)
                        }
                        .padding(.vertical, 6)
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                }
                .padding(.horizontal, 4)

                Button("稍后再说，先逛逛界面") {
                    onSkip()
                    dismiss()
                }
                .font(.footnote)
                .foregroundStyle(LunaColors.secondaryText)
                .padding(.top, 4)

                Spacer(minLength: 12)
            }
            .padding(24)
            .navigationTitle("开始使用")
            .navigationBarTitleDisplayMode(.inline)
            .sheet(isPresented: $showAddKeySheet) {
                LunaAddCustomAPISheet {
                    Task {
                        await maus.refreshInstances()
                        if let first = maus.instances.first(where: { $0.isAvailable }),
                           let model = maus.effectiveModelOptions(for: first.id).first ?? (first.defaultModel.isEmpty ? nil : first.defaultModel) {
                            _ = await maus.updateDefaultModelSelection(instanceId: first.id, model: model)
                        }
                        onCompleted()
                        dismiss()
                    }
                }
            }
            .sheet(isPresented: $showAccountsSheet) {
                NavigationStack {
                    LunaModelSourcesView {
                        onCompleted()
                        dismiss()
                    }
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("关闭") { showAccountsSheet = false }
                        }
                    }
                }
            }
        }
        #if os(iOS)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        #else
        .lunaAdaptiveSheetFrame(minWidth: 460, minHeight: 440)
        #endif
    }
}

// MARK: - 唯一统一的「我的助手团队」管理页与工作台入口卡片

public struct LunaTeamAssistantsEntryCard: View {
    private var maus = LunaMausBotStore.shared
    public init() {}
    public var body: some View {
        NavigationLink { LunaTeamAssistantsView() } label: {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    Image(systemName: "person.3.fill").font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                        .frame(width: 34, height: 34).background(LinearGradient(colors: [LunaColors.accent, .blue], startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    Text("我的助手团队").font(.body.weight(.semibold)).foregroundStyle(LunaColors.primaryText); Spacer()
                    Text(maus.bots.isEmpty ? "管理助手" : "共 \(maus.bots.count) 位助手").font(.system(.caption, design: .monospaced).weight(.medium)).foregroundStyle(LunaColors.secondaryText)
                }
                if maus.bots.isEmpty {
                    Text(maus.isConfigured ? "点这里查看、新建或调整你的 AI 助手" : "连上电脑后，你的助手团队会显示在这里").font(.caption).foregroundStyle(LunaColors.secondaryText).padding(.vertical, 4)
                } else {
                    VStack(spacing: 0) {
                        let preview = Array(maus.bots.prefix(3))
                        ForEach(Array(preview.enumerated()), id: \.element.id) { idx, bot in
                            HStack(spacing: 10) {
                                LunaMausBotAvatar(bot: bot, size: 28)
                                VStack(alignment: .leading, spacing: 1) {
                                    HStack(spacing: 4) {
                                        Text(bot.name).font(.subheadline.weight(.medium)).foregroundStyle(LunaColors.primaryText).lineLimit(1)
                                        if bot.chiefOfStaff == true {
                                            Text("主控").font(.caption2.weight(.bold)).foregroundStyle(LunaColors.accent).padding(.horizontal, 5).padding(.vertical, 1).background(LunaColors.accentSoft, in: Capsule())
                                        }
                                    }
                                    Text(bot.roleSummary).font(.caption2).foregroundStyle(LunaColors.secondaryText).lineLimit(1)
                                }
                                Spacer(minLength: 6)
                                Text(bot.modelDisplayText).font(.system(.caption, design: .monospaced).weight(.medium)).foregroundStyle(LunaColors.accent)
                                    .padding(.horizontal, 8).padding(.vertical, 3.5).background(LunaColors.surfaceElevated, in: Capsule())
                                    .overlay(Capsule().strokeBorder(LunaColors.separator, lineWidth: 0.5)).lineLimit(1)
                            }.padding(.vertical, 8)
                            if idx < preview.count - 1 { Rectangle().fill(LunaColors.separator).frame(height: 0.5) }
                        }
                    }
                }
            }.padding(18).lunaCardSurface(cornerRadius: 22)
        }.buttonStyle(LunaTactileButtonStyle(scale: 0.985)).accessibilityIdentifier("workbench.teamAssistants.entry")
    }
}

public struct LunaTeamAssistantsView: View {
    private var maus = LunaMausBotStore.shared
    @State private var query = ""; @State private var quickModelBot: LunaMausBot?; @State private var editingBot: LunaMausBot?
    @State private var showCreateBot = false; @State private var activeChatTarget: LunaMausBoardSessionItem?
    @State private var feedbackToast: String? = nil; @State private var toastDismissTask: Task<Void, Never>? = nil
    public init() {}

    private var filteredBots: [LunaMausBot] {
        let visible = maus.visibleBots
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return q.isEmpty ? visible : visible.filter { $0.name.lowercased().contains(q) || $0.roleSummary.lowercased().contains(q) || $0.modelDisplayText.lowercased().contains(q) }
    }

    public var body: some View {
        List {
            if let toast = feedbackToast, !toast.isEmpty {
                Section { LunaStatusBanner(icon: "checkmark.circle.fill", text: toast, tint: LunaColors.success) { feedbackToast = nil }.listRowInsets(EdgeInsets()).listRowBackground(Color.clear) }
            }
            if !maus.isConfigured {
                Section {
                    LunaNoticeBanner(title: "还没连上电脑端", message: "请先在「设置」里扫码连接电脑，连接后即可查看和管理所有助手。", tone: .warning)
                        .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0)).listRowBackground(Color.clear)
                }
            } else if maus.visibleBots.isEmpty {
                Section {
                    if maus.isLoadingBots { HStack(spacing: 8) { ProgressView().controlSize(.small); Text("正在加载助手团队…").font(.caption).foregroundStyle(.secondary) } }
                    else {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("还没有创建助手").font(.subheadline.weight(.semibold))
                            Button { showCreateBot = true } label: { Label("新建第一位助手", systemImage: "plus.circle.fill") }.buttonStyle(.borderedProminent)
                        }.padding(.vertical, 6)
                    }
                }
            } else if filteredBots.isEmpty {
                Section { Text("没有找到包含「\(query)」的助手").font(.footnote).foregroundStyle(.secondary) }
            } else {
                Section { ForEach(filteredBots, content: assistantRow) } header: { Text("全部助手（\(filteredBots.count)）") }
                    footer: { Text("点模型标签可秒切模型；点「编辑」可修改助手名称、职责与能力。") }
            }
        }
        .lunaReadableWidth(820).navigationTitle("我的助手团队").navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, prompt: "搜索助手名称、职责或模型")
        .toolbar { if maus.isConfigured { ToolbarItem(placement: .topBarTrailing) { Button { showCreateBot = true } label: { Label("新建助手", systemImage: "plus") } } } }
        .refreshable { await maus.refreshBots(); await maus.refreshInstances() }
        .task { if maus.isConfigured { if maus.bots.isEmpty { await maus.refreshBots() }; if maus.instances.isEmpty { await maus.refreshInstances() } } }
        .navigationDestination(item: $activeChatTarget) { LunaMausBotChatView(bot: $0.bot, threadId: $0.threadId) }
        .sheet(item: $quickModelBot) { target in LunaQuickModelPickerSheet(bot: target, onModelChanged: showToast, onOpenFullEditor: { editingBot = target }) }
        .sheet(item: $editingBot) { LunaMausBotModelEditorSheet(bot: $0, onSaved: showToast) }
        .sheet(isPresented: $showCreateBot) { LunaMausCreateBotSheet(onCreated: showToast) }
        .onDisappear { toastDismissTask?.cancel() }
    }

    private func assistantRow(_ bot: LunaMausBot) -> some View {
        let instId = bot.modelSelection?.instanceId ?? "", matched = maus.instances.first(where: { $0.id == instId })
        let effortRaw = bot.modelSelection?.thinkingLevelText ?? ""
        let effortLabel = effortRaw.isEmpty ? "" : " · \(LunaThinkingLevelFormatter.displayLabel(for: effortRaw))"
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 12) {
                LunaMausBotAvatar(bot: bot, size: 42)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(bot.name).font(.subheadline.weight(.semibold)).foregroundStyle(LunaColors.primaryText).lineLimit(1)
                        if bot.chiefOfStaff == true {
                            Text("主控").font(.caption2.weight(.semibold)).padding(.horizontal, 6).padding(.vertical, 1).background(LunaColors.accent.opacity(0.14), in: Capsule()).foregroundStyle(LunaColors.accent)
                        }
                        if bot.isWorking { LunaStatusBadge(text: "工作中", tone: .accent) }
                    }
                    Text(bot.roleSummary).font(.caption).foregroundStyle(LunaColors.secondaryText).lineLimit(2)
                }
                Spacer(minLength: 4)
            }
            HStack(spacing: 8) {
                Button { LunaHaptics.selection(); quickModelBot = bot } label: {
                    HStack(spacing: 5) {
                        LunaModelSourceTypeBadge(sourceType: matched?.sourceType ?? LunaModelSourceType.infer(provider: instId))
                        Text("\(bot.modelDisplayText)\(effortLabel)").font(.caption.weight(.medium)).foregroundStyle(LunaColors.primaryText).lineLimit(1)
                        Image(systemName: "chevron.up.chevron.down").font(.caption2.weight(.semibold)).foregroundStyle(LunaColors.secondaryText)
                    }.padding(.horizontal, 8).padding(.vertical, 5).background(LunaColors.secondaryBackground, in: Capsule())
                }.buttonStyle(.plain)
                Spacer()
                Button("编辑") { editingBot = bot }.buttonStyle(.bordered).controlSize(.small)
                Button("对话") {
                    activeChatTarget = .init(id: "\(bot.id):\(bot.activeThreadId)", bot: bot, threadId: bot.activeThreadId, title: "\(bot.name) · 主对话", isSubThread: false, isBusy: bot.isWorking, updatedDate: Date(), contextSummary: nil)
                }.buttonStyle(.borderedProminent).controlSize(.small)
            }
        }.padding(.vertical, 4)
    }

    private func showToast(_ message: String) {
        toastDismissTask?.cancel(); withAnimation(.easeInOut(duration: 0.2)) { feedbackToast = message }
        toastDismissTask = Task { try? await Task.sleep(for: .seconds(3.2)); guard !Task.isCancelled else { return }; withAnimation(.easeOut(duration: 0.2)) { feedbackToast = nil } }
    }
}

// MARK: - 助手极简编辑弹窗（首屏 4 项 + 高级设定折叠）

public struct LunaMausBotModelEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    private var maus = LunaMausBotStore.shared; private var avatarStore = LunaBotAvatarStore.shared; private var configStore = AppConfigStore.shared
    public let bot: LunaMausBot; public var onSaved: ((String) -> Void)? = nil; public var onDeleted: ((String) -> Void)? = nil

    private enum AvatarTab: String, CaseIterable, Identifiable { case appleStyle = "苹果风", symbol = "图标", emoji = "表情"; var id: String { rawValue } }
    @State private var nameText = ""; @State private var titleText = ""; @State private var descriptionText = ""
    @State private var cwdText = ""; @State private var soulText = ""; @State private var isLoadingSoul = false; @State private var soulLoadedFromServer = false
    @State private var avatarTab: AvatarTab = .appleStyle; @State private var selectedAvatarValue = ""; @State private var showAvatarPicker = false
    @State private var showQuickModelSheet = false; @State private var showAdvancedSettings = false
    @State private var selectedInstanceId = ""; @State private var modelText = ""; @State private var selectedEffort = ""
    @State private var isSaving = false; @State private var statusMessage: String?; @State private var statusIsError = false
    @State private var showDeleteConfirm = false; @State private var isRemoving = false; @State private var removeErrorMessage: String? = nil
    @State private var botSkills: [LunaMausBotSkill] = []; @State private var isLoadingSkills = false; @State private var skillsErrorMessage: String?
    @State private var togglingSkillNames: Set<String> = []; @State private var showProjectSkills = false
    @State private var skillFeedbackMessage: String?; @State private var skillFeedbackIsError = false; @State private var lastFailedSkillToggle: (name: String, targetEnabled: Bool)?

    private var liveBot: LunaMausBot { maus.bots.first(where: { $0.id == bot.id }) ?? bot }
    private var removalAction: LunaBotRemovalAction {
        LunaBotRemovalPolicy.action(for: liveBot, isPrimaryBot: maus.isPrimaryBot(liveBot))
    }
    private var configuredSkills: [LunaMausBotSkill] { botSkills.filter { !$0.isProjectSkill } }
    private var projectSkills: [LunaMausBotSkill] { botSkills.filter(\.isProjectSkill) }
    private var availableInstances: [LunaMausInstance] { maus.instances.filter { !LunaDeprecatedProviderFilter.isDeprecated(id: $0.id, label: $0.label, provider: $0.provider) } }
    private var currentInstance: LunaMausInstance? { availableInstances.first { $0.id == selectedInstanceId } }
    private var syncedFolderOptions: [String] { Array(Set(configStore.knowledgeDirs + configStore.projectDirs)).sorted() }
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
                                LunaMausBotAvatar(bot: bot, size: 54, previewOverride: selectedAvatarValue.isEmpty ? nil : selectedAvatarValue)
                                Image(systemName: "pencil.circle.fill").font(.body).foregroundStyle(LunaColors.accent).background(Color.white, in: Circle())
                            }
                        }.buttonStyle(.plain).accessibilityLabel("更换助手头像")
                        VStack(alignment: .leading, spacing: 6) {
                            TextField("助手名称（必填）", text: $nameText).font(.headline)
                            TextField("一句话职责（如：产品设计与体验优化）", text: $titleText).font(.subheadline).foregroundStyle(LunaColors.secondaryText)
                        }
                    }.padding(.vertical, 4)
                    if showAvatarPicker { avatarPickerGrid }
                }

                Section("当前模型") {
                    Button { showQuickModelSheet = true } label: {
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 6) {
                                    LunaModelSourceTypeBadge(sourceType: currentInstance?.sourceType ?? LunaModelSourceType.infer(provider: selectedInstanceId))
                                    Text(currentInstance?.cleanSourceName ?? (selectedInstanceId.isEmpty ? "默认来源" : selectedInstanceId)).font(.caption.weight(.medium)).foregroundStyle(LunaColors.secondaryText).lineLimit(1)
                                }
                                let modelLabel = modelText.isEmpty ? liveBot.modelDisplayText : (modelText.components(separatedBy: "/").last ?? modelText)
                                let effLabel = selectedEffort.isEmpty ? "" : " · \(LunaThinkingLevelFormatter.displayLabel(for: selectedEffort))"
                                Text("\(modelLabel)\(effLabel)").font(.subheadline.weight(.semibold)).foregroundStyle(LunaColors.primaryText).lineLimit(1)
                            }
                            Spacer()
                            Text("切换").font(.caption.weight(.semibold)).foregroundStyle(LunaColors.accent)
                            Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(LunaColors.secondaryText)
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }

                skillsSection

                Section {
                    DisclosureGroup("高级设定（一般不用改）", isExpanded: $showAdvancedSettings) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("详细职责说明").font(.caption.weight(.medium)).foregroundStyle(LunaColors.secondaryText)
                            TextField("补充说明这位助手负责什么（可选）", text: $descriptionText, axis: .vertical).lineLimit(2...4)
                        }.padding(.vertical, 4)
                        VStack(alignment: .leading, spacing: 6) {
                            HStack { Text("长期工作规则").font(.caption.weight(.medium)).foregroundStyle(LunaColors.secondaryText); Spacer(); Text("\(soulText.count) 字").font(.caption2.monospacedDigit()).foregroundStyle(LunaColors.secondaryText) }
                            if isLoadingSoul { HStack(spacing: 8) { ProgressView().controlSize(.small); Text("正在读取长期规则…").font(.caption).foregroundStyle(.secondary) } }
                            TextEditor(text: $soulText).font(.footnote).frame(minHeight: 110).padding(6).background(LunaColors.secondaryBackground, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }.padding(.vertical, 4)
                        VStack(alignment: .leading, spacing: 6) {
                            Text("默认工作文件夹").font(.caption.weight(.medium)).foregroundStyle(LunaColors.secondaryText)
                            #if os(macOS)
                            HStack(spacing: 8) {
                                Text(cwdText.isEmpty ? "跟随系统默认" : cwdText).font(.caption).foregroundStyle(cwdText.isEmpty ? LunaColors.secondaryText : LunaColors.primaryText).lineLimit(1).truncationMode(.middle)
                                Spacer()
                                Button("选择文件夹") { if let first = LunaMacFolderPicker.pickDirectories(title: "选择助手工作文件夹", message: "决定这位助手默认读写文件的位置", allowsMultiple: false).first { cwdText = first } }.buttonStyle(.bordered).controlSize(.small)
                            }
                            #else
                            if !syncedFolderOptions.isEmpty {
                                Picker("已同步文件夹", selection: $cwdText) {
                                    Text("保持当前设置").tag(cwdText)
                                    ForEach(syncedFolderOptions, id: \.self) { Text(URL(fileURLWithPath: $0).lastPathComponent).tag($0) }
                                }
                            } else { Text(cwdText.isEmpty ? "跟随电脑端默认目录" : cwdText).font(.caption).foregroundStyle(LunaColors.secondaryText).lineLimit(2) }
                            #endif
                        }.padding(.vertical, 4)
                    }
                }

                if let msg = statusMessage, !msg.isEmpty {
                    Section {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(msg).font(.footnote).foregroundStyle(statusIsError ? LunaColors.danger : LunaColors.success)
                            if statusIsError { Button("重试保存") { Task { await saveAllChanges() } }.buttonStyle(.bordered).controlSize(.small) }
                        }
                    }
                }

                dangerZoneSection
            }
            .navigationTitle("编辑助手").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() }.disabled(isRemoving) }
                ToolbarItem(placement: .confirmationAction) { Button(isSaving ? "保存中…" : "保存") { Task { await saveAllChanges() } }.disabled(isSaving || isRemoving || nameText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) }
            }
            .onAppear(perform: hydrateInitialFields)
            .task { async let d: Void = loadFullDetailsIfNeeded(); async let s: Void = loadBotSkills(); _ = await (d, s) }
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
                        modelText = u.modelSelection?.model ?? modelText; selectedEffort = u.modelSelection?.thinkingLevelText ?? selectedEffort
                    }
                    statusIsError = false; statusMessage = msg; onSaved?(msg)
                }
            }
        }.lunaAdaptiveSheetFrame(minWidth: 480, minHeight: 540)
    }

    @ViewBuilder private var avatarPickerGrid: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("头像风格", selection: $avatarTab) { ForEach(AvatarTab.allCases) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented)
            LazyVGrid(columns: avatarGridColumns, spacing: 10) {
                switch avatarTab {
                case .appleStyle:
                    ForEach(LunaBotAvatarStore.assetPresets) { p in
                        let tag = "asset:\(p.id)", sel = selectedAvatarValue == tag
                        avatarOptionCell(tag: tag, label: p.label, selected: sel) {
                            Image(p.assetName).resizable().scaledToFill().frame(width: 50, height: 50).clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).stroke(sel ? LunaColors.accent : LunaColors.separator.opacity(0.6), lineWidth: sel ? 2.5 : 0.75))
                        }
                    }
                case .symbol:
                    ForEach(LunaBotAvatarStore.symbolPresets, id: \.symbol) { item in
                        let tag = "sf:\(item.symbol)", sel = selectedAvatarValue == tag
                        avatarOptionCell(tag: tag, label: item.label, selected: sel) {
                            Image(systemName: item.symbol).font(.title3.weight(.semibold)).foregroundStyle(sel ? .white : bot.badgeColor)
                                .frame(width: 46, height: 46).background(sel ? LunaColors.accent : bot.badgeColor.opacity(0.14), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                    }
                case .emoji:
                    ForEach(LunaBotAvatarStore.emojiPresets, id: \.self) { em in
                        let tag = "emoji:\(em)", sel = selectedAvatarValue == tag
                        Button { LunaHaptics.selection(); selectedAvatarValue = tag } label: {
                            Text(em).font(.title2).frame(width: 46, height: 46)
                                .background(sel ? LunaColors.accent.opacity(0.18) : LunaColors.secondaryBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(sel ? LunaColors.accent : .clear, lineWidth: 2))
                        }.buttonStyle(.plain)
                    }
                }
            }
        }.padding(.vertical, 4)
    }

    @ViewBuilder private func avatarOptionCell<Icon: View>(tag: String, label: String, selected: Bool, @ViewBuilder icon: () -> Icon) -> some View {
        Button { LunaHaptics.selection(); selectedAvatarValue = tag } label: {
            VStack(spacing: 4) { icon(); Text(label).font(.caption2.weight(selected ? .semibold : .regular)).foregroundStyle(selected ? LunaColors.accent : LunaColors.secondaryText).lineLimit(1) }.frame(maxWidth: .infinity)
        }.buttonStyle(.plain)
    }

    @ViewBuilder private var skillsSection: some View {
        Section {
            if isLoadingSkills && botSkills.isEmpty {
                HStack(spacing: 8) { ProgressView().controlSize(.small); Text("正在读取已开启的能力…").font(.caption).foregroundStyle(.secondary) }.padding(.vertical, 4)
            } else if let err = skillsErrorMessage, botSkills.isEmpty {
                VStack(alignment: .leading, spacing: 8) { Text(err).font(.footnote).foregroundStyle(.secondary); Button("重新加载") { Task { await loadBotSkills() } }.buttonStyle(.bordered).controlSize(.small) }.padding(.vertical, 4)
            } else if configuredSkills.isEmpty && projectSkills.isEmpty {
                Text("这位助手暂未配置专属能力").font(.footnote).foregroundStyle(.secondary).padding(.vertical, 4)
            } else {
                if configuredSkills.isEmpty { Text("暂未单独安装专属能力，可展开下方查看目录自带能力").font(.footnote).foregroundStyle(.secondary).padding(.vertical, 2) }
                else { ForEach(configuredSkills, content: botSkillToggleRow) }
                if let fb = skillFeedbackMessage, !fb.isEmpty {
                    HStack(spacing: 8) {
                        Text(fb).font(.caption).foregroundStyle(skillFeedbackIsError ? LunaColors.danger : LunaColors.success); Spacer(minLength: 4)
                        if skillFeedbackIsError, let r = lastFailedSkillToggle { Button("重试") { Task { await toggleSkill(name: r.name, to: r.targetEnabled) } }.font(.caption.weight(.medium)) }
                    }
                }
                if !projectSkills.isEmpty {
                    DisclosureGroup("目录自带能力（\(projectSkills.count)）", isExpanded: $showProjectSkills) {
                        ForEach(projectSkills) { skill in
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 6) {
                                    Text(skill.name).font(.subheadline.weight(.medium)).foregroundStyle(LunaColors.primaryText).lineLimit(1); Spacer(minLength: 6)
                                    Text("目录自带").font(.caption2).foregroundStyle(.secondary).padding(.horizontal, 6).padding(.vertical, 2).background(LunaColors.secondaryBackground, in: Capsule())
                                }
                                Text(skill.shortDescription).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                            }.padding(.vertical, 2)
                        }
                    }.font(.footnote)
                }
            }
        } header: {
            HStack { Text("专属能力开关"); Spacer(); if !configuredSkills.isEmpty { Text("\(configuredSkills.filter(\.enabled).count)/\(configuredSkills.count) 开启").font(.caption2.monospacedDigit()).foregroundStyle(.secondary) } }
        } footer: { if !configuredSkills.isEmpty { Text("开关拨动后立即生效，无需再点保存。") } }
    }

    private func hydrateInitialFields() {
        nameText = bot.name; titleText = bot.title ?? ""; descriptionText = bot.description ?? ""; cwdText = bot.cwd ?? ""; soulText = bot.soul ?? ""
        if let saved = avatarStore.overrideValue(for: bot.id) { selectedAvatarValue = saved; avatarTab = saved.hasPrefix("sf:") ? .symbol : (saved.hasPrefix("emoji:") ? .emoji : .appleStyle) }
        else if let auto = avatarStore.resolvedAssetName(for: bot), auto.hasPrefix("BotAvatar_") { selectedAvatarValue = "asset:\(auto.dropFirst("BotAvatar_".count))"; avatarTab = .appleStyle }
        else { selectedAvatarValue = ""; avatarTab = .appleStyle }
        let curInst = bot.modelSelection?.instanceId ?? ""
        selectedInstanceId = (!curInst.isEmpty && !LunaDeprecatedProviderFilter.isDeprecated(curInst)) ? curInst : (availableInstances.first?.id ?? "")
        modelText = bot.modelSelection?.model ?? currentInstance?.defaultModel ?? ""
        let existingThinking = bot.modelSelection?.thinkingLevelText ?? ""
        selectedEffort = existingThinking.isEmpty ? (currentInstance?.defaultEffort ?? "") : existingThinking
    }

    private func loadFullDetailsIfNeeded() async {
        if maus.instances.isEmpty {
            await maus.refreshInstances()
            if selectedInstanceId.isEmpty { selectedInstanceId = availableInstances.first?.id ?? ""; if modelText.isEmpty { modelText = currentInstance?.defaultModel ?? "" } }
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
        let binding = Binding<Bool>(get: { skill.enabled }, set: { next in guard next != skill.enabled, !isSyncing else { return }; Task { await toggleSkill(name: skill.name, to: next) } })
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(skill.name).font(.subheadline.weight(.medium)).foregroundStyle(LunaColors.primaryText).lineLimit(1)
                    if skill.isSharedAcrossBots { Text("全员通用").font(.caption2).foregroundStyle(LunaColors.accent).padding(.horizontal, 6).padding(.vertical, 1.5).background(LunaColors.accent.opacity(0.12), in: Capsule()) }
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
        let res = await maus.setBotSkillEnabled(botId: bot.id, skillName: name, enabled: nextEnabled); togglingSkillNames.remove(name)
        if res.ok {
            if let s = res.skill, let i = botSkills.firstIndex(where: { $0.name == name }) {
                botSkills[i].enabled = s.enabled; if let desc = s.description, !desc.isEmpty { botSkills[i].description = desc }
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
        if case .deleteCustomBot(let title, _) = removalAction { return title }
        return "确认删除机器人吗？"
    }

    private var deleteConfirmMessage: String {
        if case .deleteCustomBot(_, let message) = removalAction { return message }
        return "删除后将无法恢复。"
    }

    @ViewBuilder private var dangerZoneSection: some View {
        switch removalAction {
        case .protectedPrimary(let reason):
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

        case .hideBuiltInHelper(let reason, let isAlreadyHidden):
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
