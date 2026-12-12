import LunaCore
import SwiftUI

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
        _showAddAPI = showAddAPI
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
        for inst in maus.instances where !LunaDeprecatedProviderFilter.isDeprecated(
            id: inst.id,
            label: inst.label,
            provider: inst.provider
        ) {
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
        for opt in tiersStore.availableModels where !LunaDeprecatedProviderFilter.isDeprecated(
            id: opt.provider,
            label: opt.sourceName,
            provider: opt.providerName,
            ref: opt.ref
        ) {
            let kName = "\(opt.sourceType.rawValue)|\(opt.sourceName.lowercased())"
            guard !seen.contains(kName),
                  !seen.contains("\(opt.sourceType.rawValue)|\(opt.provider.lowercased())") else { continue }
            if grouped[kName] == nil { order.append(kName); grouped[kName] = (opt.sourceType, opt.sourceName, []) }
            if !opt.compactTitle.isEmpty,
               !(grouped[kName]?.models.contains(opt.compactTitle) ?? false)
            {
                grouped[kName]?.models.append(opt.compactTitle)
            }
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
        return result
            .sorted {
                $0.isAvailable != $1.isAvailable ? $0.isAvailable : $0.name
                    .localizedCaseInsensitiveCompare($1.name) == .orderedAscending
            }
    }

    private var availableEngineInstances: [LunaMausInstance] {
        maus.instances.filter { $0.isAvailable && !LunaDeprecatedProviderFilter.isDeprecated(
            id: $0.id,
            label: $0.label,
            provider: $0.provider
        ) }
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
        return stateLow == "missing" || stateLow == "not_installed" || reasonLow.contains("not installed") || reasonLow
            .contains("未安装")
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

        if maus.isConfigured, availableEngineInstances.isEmpty, !maus.instances.isEmpty {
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
                            let candidates = opts
                                .isEmpty ? (inst.defaultModel.isEmpty ? [] : [inst.defaultModel]) :
                                Array(opts.prefix(LunaUIConfigStore.shared.current.models.menuOptionsLimit))
                            if !candidates.isEmpty {
                                Section(inst.cleanSourceName) {
                                    ForEach(candidates, id: \.self) { m in
                                        Button {
                                            Task {
                                                isSavingDefaultModel = true
                                                let r = await maus.updateDefaultModelSelection(
                                                    instanceId: inst.id,
                                                    model: m
                                                )
                                                isSavingDefaultModel = false
                                                statusIsError = !r.ok
                                                statusBanner = r.message
                                                if r.ok {
                                                    LunaHaptics.success()
                                                    defaultSelection = LunaMausBotModelSelection(
                                                        instanceId: inst.id,
                                                        model: m
                                                    )
                                                }
                                            }
                                        } label: {
                                            let isCurrent = defaultSelection?.instanceId == inst.id && defaultSelection?
                                                .model == m
                                            Label(
                                                m.components(separatedBy: "/").last ?? m,
                                                systemImage: isCurrent ? "checkmark" : "cpu"
                                            )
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
                Text(
                    !maus
                        .isConfigured ? "扫码连接电脑后，可在这里直接登录 Google Gemini、Claude、ChatGPT 等账号。" : "还没有添加 AI 账号，点下方按钮即可登录。"
                )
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
            isPresented: Binding(
                get: { pendingSignOutInstance != nil },
                set: { if !$0 { pendingSignOutInstance = nil } }
            ),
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
            isPresented: Binding(
                get: { pendingDeleteInstance != nil },
                set: { if !$0 { pendingDeleteInstance = nil } }
            ),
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

    private func sourceRowBadgeText(for item: UnifiedSourceItem) -> String {
        if let inst = item.instance, needsInstall(inst) { return "待安装" }
        if item.isAvailable {
            return item.sourceType == .account ? "已登录" : "可用"
        }
        return item.sourceType == .account ? "待登录" : "待配置"
    }

    @ViewBuilder
    private func sourceRowPrimaryAction(item: UnifiedSourceItem, inst: LunaMausInstance) -> some View {
        let instId = inst.id
        if item.sourceType == .account, needsInstall(inst) {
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
        } else if item.sourceType == .account, !item.isAvailable || inst.authenticated == false {
            Button {
                LunaHaptics.selection()
                authSheetInstance = inst
            } label: {
                Label("登录账号", systemImage: "person.badge.key.fill")
                    .font(.caption.weight(.semibold))
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.mini)
        } else if item.sourceType == .api, !item.isAvailable {
            Button {
                showAddAPI = true
            } label: {
                Label("填写密钥", systemImage: "key.horizontal.fill")
                    .font(.caption.weight(.semibold))
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.mini)
        }
    }

    @ViewBuilder
    private func sourceRowTestAndRefreshActions(item: UnifiedSourceItem, instId: String) -> some View {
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
    }

    @ViewBuilder
    private func sourceRowDestructiveActions(item: UnifiedSourceItem, inst: LunaMausInstance) -> some View {
        let instId = inst.id
        if item.sourceType == .account, inst.authenticated == true {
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

    private func sourceRow(_ item: UnifiedSourceItem) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(item.name).font(.subheadline.weight(.semibold)).foregroundStyle(LunaColors.primaryText)
                Spacer()
                LunaStatusBadge(text: sourceRowBadgeText(for: item), tone: item.isAvailable ? .success : .warning)
            }

            Text(item.statusText)
                .font(.caption)
                .foregroundStyle(item.isAvailable ? LunaColors.secondaryText : .orange)

            if !item.models.isEmpty {
                let previewLimit = LunaUIConfigStore.shared.current.models.providerPreviewLimit
                Text(
                    "可用模型（\(item.models.count)）：\(item.models.prefix(previewLimit).joined(separator: " · "))\(item.models.count > previewLimit ? " …" : "")"
                )
                .font(.caption2)
                .foregroundStyle(LunaColors.secondaryText)
                .lineLimit(2)
            }

            if let inst = item.instance {
                if let res = checkResults[inst.id] {
                    Label(res.text, systemImage: res.ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .font(.caption2)
                        .foregroundStyle(res.ok ? LunaColors.success : LunaColors.danger)
                }

                HStack(spacing: 8) {
                    sourceRowPrimaryAction(item: item, inst: inst)
                    sourceRowTestAndRefreshActions(item: item, instId: inst.id)
                    Spacer()
                    sourceRowDestructiveActions(item: item, inst: inst)
                }
                .padding(.top, 2)
            }
        }
        .padding(.vertical, 3)
    }
}
