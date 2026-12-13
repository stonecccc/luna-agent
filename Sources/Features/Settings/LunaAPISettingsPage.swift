import SwiftUI

/// 连接与中转服务页（支持官方中转 llmrelay.ai 与私有化部署双模式切换，底层 100% 透传兼容老用户配置与 Keychain）
struct LunaAPISettingsPage: View {
    @Environment(LunaStore.self) private var store
    private var mausBot = LunaMausBotStore.shared

    @State private var deploymentMode: LunaDeploymentMode = .officialRelay
    @State private var privateRelayURL = ""
    @State private var relayKeyInput = ""
    @State private var mausBotURL = ""
    @State private var mausBotTokenInput = ""
    @State private var isTesting = false
    @State private var probeResults: [LunaEndpointProbeResult] = []
    @State private var noticeMessage: String?
    @State private var showManualEdit = false
    @State private var showDisconnectConfirm = false
    @State private var showQRScanner = false

    private var connectionSnapshot: LunaAppServices.UnifiedConnectionSnapshot {
        LunaAppServices.shared.unifiedConnectionSnapshot()
    }

    private var hasStoredRelayKey: Bool {
        !AppConfigStore.shared.relayAPIKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        Form {
            Section {
                Picker("服务方式", selection: $deploymentMode) {
                    ForEach(LunaDeploymentMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .onChange(of: deploymentMode) { _, nextMode in
                    LunaHaptics.selection()
                    handleModeSwitch(nextMode)
                }

                if deploymentMode == .officialRelay {
                    HStack(spacing: 10) {
                        Image(systemName: "sparkles")
                            .foregroundStyle(LunaColors.accent)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("官方中转服务（LLMRelay）")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(LunaColors.primaryText)
                            Text("开箱即用、免自建，默认自动接入")
                                .font(.caption)
                                .foregroundStyle(LunaColors.secondaryText)
                        }
                        Spacer()
                        LunaStatusBadge(text: "默认推荐", tone: .success)
                    }
                    .padding(.vertical, 2)

                    HStack {
                        Text("中转地址").foregroundStyle(LunaColors.secondaryText)
                        Spacer()
                        Text(LunaDeploymentMode.officialRelayURL)
                            .font(.caption.monospaced())
                            .foregroundStyle(LunaColors.secondaryText)
                    }
                } else {
                    HStack(spacing: 10) {
                        Image(systemName: "server.rack")
                            .foregroundStyle(LunaColors.accent)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("私有化部署（自建服务器）")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(LunaColors.primaryText)
                            Text("连接企业或个人自建网关与中转地址")
                                .font(.caption)
                                .foregroundStyle(LunaColors.secondaryText)
                        }
                        Spacer()
                        LunaStatusBadge(text: "自建", tone: .neutral)
                    }
                    .padding(.vertical, 2)

                    TextField("私有中转地址（如 https://你的中转地址）", text: $privateRelayURL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)

                    SecureField(hasStoredRelayKey ? "已保存中转口令（留空不变）" : "私有中转口令（选填）", text: $relayKeyInput)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()

                    Button { saveAPIConfig() } label: {
                        Label("保存私有服务设置", systemImage: "checkmark.circle.fill")
                    }

                    #if !os(macOS)
                    Button { showQRScanner = true } label: {
                        Label("扫码导入私有服务器", systemImage: "qrcode.viewfinder")
                    }
                    #endif
                }
            } header: {
                Text("服务方式")
            } footer: {
                Text(deploymentMode == .officialRelay
                     ? "默认通过官方中转（llmrelay.ai）提供服务，切换方式不影响已保存的电脑直连；为保护安全，切换中转服务时会自动清空原中转口令。"
                     : "适合企业或个人私有化部署，可扫码自动导入或手动填写私有网关与中转地址。")
            }

            Section {
                LunaSettingsStatusRow(
                    title: "我的电脑连接",
                    badgeText: connectionSnapshot.statusLabel,
                    tone: connectionSnapshot.isConnected ? .success : (connectionSnapshot.isConfigured ? .warning : .neutral)
                )
                if !connectionSnapshot.primaryURL.isEmpty {
                    HStack {
                        Text("当前地址").foregroundStyle(LunaColors.secondaryText)
                        Spacer()
                        Text(connectionSnapshot.primaryURL)
                            .font(.caption.monospaced())
                            .foregroundStyle(LunaColors.secondaryText)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
                Button { Task { await runConnectivityTest() } } label: {
                    HStack {
                        Label(isTesting ? "正在体检连接…" : "一键连接体检", systemImage: "antenna.radiowaves.left.and.right")
                        Spacer()
                        if isTesting { ProgressView() }
                    }
                }
                .disabled(isTesting)
            } header: {
                Text("连接状态")
            } footer: {
                Text("扫码连好电脑后，对话、助手与文件传输共用同一条加密连接。")
            }

            if let notice = noticeMessage, !notice.isEmpty {
                Section { Text(notice).font(.footnote).foregroundStyle(LunaColors.accent) }
            }

            if !probeResults.isEmpty {
                Section("体检结果") {
                    ForEach(probeResults) { item in
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: item.reachable ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                                .foregroundStyle(item.reachable ? LunaColors.success : LunaColors.danger)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.title).font(.subheadline.weight(.medium))
                                Text(item.statusSummary).font(.caption).foregroundStyle(item.reachable ? LunaColors.success : LunaColors.danger)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }
            }

            Section {
                DisclosureGroup(deploymentMode == .privateDeployment ? "手动填写私有网关地址与口令" : "手动修改电脑连接地址与口令", isExpanded: $showManualEdit) {
                    TextField(deploymentMode == .privateDeployment ? "私有网关地址（如 https://你的服务器地址）" : "电脑连接地址（如 https://你的地址）", text: $mausBotURL)
                        .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                    SecureField(mausBot.hasStoredToken ? "已保存连接口令（留空不变）" : "连接口令（本机直连可留空）", text: $mausBotTokenInput)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    Button { saveAPIConfig() } label: { Label("保存并刷新连接", systemImage: "checkmark.circle.fill") }
                }
            } footer: {
                Text("通常扫码即可自动直连，无需手动填写。")
            }

            if connectionSnapshot.isConfigured {
                Section {
                    Button(role: .destructive) {
                        showDisconnectConfirm = true
                    } label: {
                        Label("断开当前连接", systemImage: "link.badge.minus")
                    }
                }
            }
        }
        .lunaReadableWidth(780)
        .navigationTitle("连接与中转服务")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear(perform: loadFromStore)
        #if !os(macOS)
        .sheet(isPresented: $showQRScanner) {
            NavigationStack {
                QRScanView(
                    found: { raw in
                        showQRScanner = false
                        Task {
                            let res = await store.applyUnifiedPairQRCode(raw)
                            loadFromStore()
                            noticeMessage = res.ok ? "已导入服务器配置并刷新连接。" : res.message
                        }
                    },
                    manual: {
                        showQRScanner = false
                        withAnimation { showManualEdit = true }
                    }
                )
                .navigationTitle("扫码导入服务器").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { showQRScanner = false } } }
            }
        }
        #endif
        .confirmationDialog("断开当前电脑连接？", isPresented: $showDisconnectConfirm, titleVisibility: .visible) {
            Button("断开连接", role: .destructive) { disconnectCurrentConnection() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("断开后随时可以重新扫码连回，电脑上的助手和聊天记录不会丢失。")
        }
    }

    private func loadFromStore() {
        let api = store.unifiedAPIConfig
        let env = AppConfigStore.shared.config.api
        deploymentMode = env.deploymentMode
        mausBotURL = mausBot.baseURL.isEmpty ? (api.mausBotURL.isEmpty ? env.mausBotURL : api.mausBotURL) : mausBot.baseURL
        let rawRelay = env.relayBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        privateRelayURL = LunaDeploymentMode.isOfficialRelayURL(rawRelay) ? "" : rawRelay
        if deploymentMode == .privateDeployment && mausBotURL.isEmpty {
            showManualEdit = true
        }
    }

    private func handleModeSwitch(_ nextMode: LunaDeploymentMode) {
        let existing = AppConfigStore.shared.config.api
        guard existing.deploymentMode != nextMode else { return }
        AppConfigStore.shared.updateAPI({ api in
            _ = api.applyDeploymentModeSwitch(to: nextMode)
        }, message: nextMode == .officialRelay ? "已切换为官方中转服务" : "已切换为私有化部署")
        LunaEndpointRouter.shared.reconcileMacRelayTunnelForConfigChange()
        relayKeyInput = ""
        if nextMode == .officialRelay {
            noticeMessage = "已切换为官方中转服务（llmrelay.ai），原有电脑连接保持不变，原中转口令已清空隔离。"
        } else {
            if LunaDeploymentMode.isOfficialRelayURL(privateRelayURL) {
                privateRelayURL = ""
            }
            showManualEdit = true
            noticeMessage = "已切换为私有化部署，已清空官方地址与原中转口令，请扫码或手动填写自建地址。"
        }
    }

    private func currentDraftAPI() -> LunaAPIConfig {
        // 100% 透传保留老用户原有的电脑连接与扩展字段；中转模式/域名变更时不沿用旧中转口令
        let existing = AppConfigStore.shared.config.api
        let resolvedRelayURL: String
        if deploymentMode == .officialRelay {
            resolvedRelayURL = LunaDeploymentMode.officialRelayURL
        } else {
            let trimmedPrivate = privateRelayURL.trimmingCharacters(in: .whitespacesAndNewlines)
            resolvedRelayURL = LunaDeploymentMode.isOfficialRelayURL(trimmedPrivate) ? "" : trimmedPrivate
        }
        let nextEffectiveRelay = LunaDeploymentMode.resolveEffectiveRelayBaseURL(
            mode: deploymentMode,
            relayBaseURL: resolvedRelayURL
        )
        let shouldClearRelayKey = LunaDeploymentMode.shouldClearRelayCredential(
            previousMode: existing.deploymentMode,
            previousEffectiveRelayURL: existing.effectiveRelayBaseURL,
            nextMode: deploymentMode,
            nextEffectiveRelayURL: nextEffectiveRelay
        )
        let typedRelayKey = relayKeyInput.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedRelayKey = typedRelayKey.isEmpty ? (shouldClearRelayKey ? "" : existing.relayAPIKey) : typedRelayKey
        var api = LunaAPIConfig(
            deploymentMode: deploymentMode,
            relayBaseURL: resolvedRelayURL,
            relayAPIKey: resolvedRelayKey,
            relayAPIFormat: existing.relayAPIFormat,
            remoteConfigURL: existing.remoteConfigURL,
            remoteConfigToken: existing.remoteConfigToken,
            announcementURL: existing.announcementURL,
            mausBotURL: mausBotURL,
            mausBotToken: mausBotTokenInput.isEmpty ? mausBot.resolvedToken : mausBotTokenInput,
            mausBotEndpoints: existing.mausBotEndpoints,
            serverEnvironmentId: existing.serverEnvironmentId,
            e2eeRelayURL: existing.e2eeRelayURL,
            directConnectServerId: existing.directConnectServerId,
            directConnectCertFingerprint: existing.directConnectCertFingerprint
        )
        api.normalize()
        return api
    }

    private func saveAPIConfig() {
        let draft = currentDraftAPI()
        AppConfigStore.shared.updateAPI({ api in
            api = draft
        }, message: "已保存连接配置")
        store.saveUnifiedAPIConfig(draft)
        if !mausBotTokenInput.isEmpty { mausBotTokenInput = "" }
        if !relayKeyInput.isEmpty { relayKeyInput = "" }
        noticeMessage = "已保存，正在刷新连接…"
        Task {
            if !draft.relayAPIKey.isEmpty && mausBot.isConfigured {
                let syncRes = await mausBot.saveAPIProvider(
                    provider: "openaiCompat",
                    key: draft.relayAPIKey,
                    url: draft.effectiveRelayBaseURL
                )
                if !syncRes.ok {
                    noticeMessage = "本地已保存，但同步到电脑端未完成：\(syncRes.message)"
                }
            }
            await mausBot.refreshBots()
            await mausBot.refreshInstances()
            if noticeMessage == "已保存，正在刷新连接…" {
                noticeMessage = "连接与服务设置已更新，并已同步到电脑端。"
            }
        }
    }

    private func disconnectCurrentConnection() {
        mausBot.clearConfig()
        mausBotURL = ""
        mausBotTokenInput = ""
        probeResults = []
        noticeMessage = "已断开当前连接。"
        LunaHaptics.success()
    }

    private func runConnectivityTest() async {
        isTesting = true; defer { isTesting = false }
        probeResults = await LunaConnectivityTester.probeAll(api: currentDraftAPI())
    }
}
