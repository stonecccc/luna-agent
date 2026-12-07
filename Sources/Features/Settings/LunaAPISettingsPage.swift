import SwiftUI

/// 连接详情与体检页（唯一「我的电脑连接」：只保留一键连接体检、折叠手动地址/口令与断开连接，底层 100% 透传兼容老用户配置）
struct LunaAPISettingsPage: View {
    @Environment(LunaStore.self) private var store
    private var mausBot = LunaMausBotStore.shared

    @State private var mausBotURL = ""
    @State private var mausBotTokenInput = ""
    @State private var isTesting = false
    @State private var probeResults: [LunaEndpointProbeResult] = []
    @State private var noticeMessage: String?
    @State private var showManualEdit = false
    @State private var showDisconnectConfirm = false

    private var connectionSnapshot: LunaAppServices.UnifiedConnectionSnapshot {
        LunaAppServices.shared.unifiedConnectionSnapshot()
    }

    var body: some View {
        Form {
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
                DisclosureGroup("手动修改电脑连接地址与口令", isExpanded: $showManualEdit) {
                    TextField("电脑连接地址（如 https://你的地址）", text: $mausBotURL)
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
        .navigationTitle("连接详情与体检")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear(perform: loadFromStore)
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
        mausBotURL = mausBot.baseURL.isEmpty ? (api.mausBotURL.isEmpty ? env.mausBotURL : api.mausBotURL) : mausBot.baseURL
    }

    private func currentDraftAPI() -> LunaAPIConfig {
        // 100% 透传保留老用户原有的 relayBaseURL / relayAPIKey / relayAPIFormat 等隐藏兼容字段，绝不破坏既有配置
        let existing = AppConfigStore.shared.config.api
        var api = LunaAPIConfig(
            relayBaseURL: existing.relayBaseURL,
            relayAPIKey: existing.relayAPIKey,
            relayAPIFormat: existing.relayAPIFormat,
            remoteConfigURL: existing.remoteConfigURL,
            remoteConfigToken: existing.remoteConfigToken,
            announcementURL: existing.announcementURL,
            mausBotURL: mausBotURL,
            mausBotToken: mausBotTokenInput.isEmpty ? mausBot.resolvedToken : mausBotTokenInput
        )
        api.normalize()
        return api
    }

    private func saveAPIConfig() {
        let draft = currentDraftAPI()
        AppConfigStore.shared.config.api = draft
        _ = AppConfigStore.shared.save(message: "已保存连接配置")
        store.saveUnifiedAPIConfig(draft)
        if !mausBotTokenInput.isEmpty { mausBotTokenInput = "" }
        noticeMessage = "已保存，正在刷新连接…"
        Task {
            await mausBot.refreshBots()
            await mausBot.refreshInstances()
            noticeMessage = "连接已更新。"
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
