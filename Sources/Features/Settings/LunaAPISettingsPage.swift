import SwiftUI

/// 极简连接与中转站配置页
struct LunaAPISettingsPage: View {
    @EnvironmentObject private var store: LunaStore
    private var mausBot = LunaMausBotStore.shared

    @State private var mausBotURL = ""
    @State private var mausBotTokenInput = ""
    @State private var relayBaseURL = ""
    @State private var relayAPIKeyInput = ""
    @State private var relayAPIFormat = "openai"
    @State private var hasStoredRelayAPIKey = false
    @State private var isTesting = false
    @State private var probeResults: [LunaEndpointProbeResult] = []
    @State private var noticeMessage: String?
    @State private var showManualEdit = false
    @State private var showRelayProtocolOptions = false

    private var hasRelayConfigured: Bool { !relayBaseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        Form {
            Section("当前连接") {
                LunaSettingsStatusRow(title: "主服务连接", badgeText: mausBot.isConnected ? "已连通" : (mausBot.isConfigured ? "已配置" : "未配置"), tone: mausBot.isConnected ? .success : (mausBot.isConfigured ? .warning : .neutral))
                LunaSettingsStatusRow(title: "模型中转站", badgeText: hasRelayConfigured ? "已配置" : "未配置", tone: hasRelayConfigured ? .success : .neutral)
                Button { Task { await runConnectivityTest() } } label: {
                    HStack {
                        Label(isTesting ? "正在检查连接…" : "检查连接", systemImage: "antenna.radiowaves.left.and.right")
                        Spacer()
                        if isTesting { ProgressView() }
                    }
                }
                .disabled(isTesting)
            }

            if let notice = noticeMessage, !notice.isEmpty {
                Section { Text(notice).font(.footnote).foregroundStyle(LunaColors.accent) }
            }

            if !probeResults.isEmpty {
                Section("检查结果") {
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
                DisclosureGroup("手动修改地址与口令", isExpanded: $showManualEdit) {
                    Text("主服务连接").font(.caption.weight(.semibold)).foregroundStyle(LunaColors.secondaryText)
                    TextField("服务地址（如 https://your-agent-server.example.com）", text: $mausBotURL)
                        .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                    SecureField(mausBot.hasStoredToken ? "已保存连接口令（留空不变）" : "连接口令", text: $mausBotTokenInput)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()

                    Text("模型中转站（可选，用于个人助理快模型）").font(.caption.weight(.semibold)).foregroundStyle(LunaColors.secondaryText)
                    TextField("中转站地址", text: $relayBaseURL)
                        .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                    SecureField(hasStoredRelayAPIKey ? "已保存连接密钥（留空不变）" : "连接密钥", text: $relayAPIKeyInput)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()

                    DisclosureGroup("接口协议（默认兼容格式）", isExpanded: $showRelayProtocolOptions) {
                        Picker("接口协议", selection: $relayAPIFormat) {
                            Text("兼容格式（默认）").tag("openai")
                            Text("原生格式").tag("anthropic")
                        }
                        .pickerStyle(.segmented)
                    }
                    .font(.caption)

                    Button { saveAPIConfig() } label: { Label("保存并刷新", systemImage: "checkmark.circle.fill") }
                }
            } footer: {
                Text("通常扫码即可自动同步，无需手动填写。")
            }
        }
        .lunaReadableWidth(780)
        .navigationTitle("连接地址与中转站")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear(perform: loadFromStore)
    }

    private func loadFromStore() {
        let api = store.unifiedAPIConfig; let env = AppConfigStore.shared.config.api
        mausBotURL = mausBot.baseURL.isEmpty ? (api.mausBotURL.isEmpty ? env.mausBotURL : api.mausBotURL) : mausBot.baseURL
        relayBaseURL = api.relayBaseURL.isEmpty ? env.relayBaseURL : api.relayBaseURL
        relayAPIFormat = api.relayAPIFormat.isEmpty ? (env.relayAPIFormat.isEmpty ? "openai" : env.relayAPIFormat) : api.relayAPIFormat
        hasStoredRelayAPIKey = !(LunaKeychain.loadRelayAPIKey() ?? env.relayAPIKey).isEmpty
    }

    private func currentDraftAPI() -> LunaAPIConfig {
        let existing = AppConfigStore.shared.config.api
        var api = LunaAPIConfig(
            relayBaseURL: relayBaseURL, relayAPIKey: relayAPIKeyInput, relayAPIFormat: relayAPIFormat,
            remoteConfigURL: existing.remoteConfigURL, remoteConfigToken: existing.remoteConfigToken,
            announcementURL: existing.announcementURL, mausBotURL: mausBotURL,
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
        if !relayAPIKeyInput.isEmpty { hasStoredRelayAPIKey = true; relayAPIKeyInput = "" }
        if !mausBotTokenInput.isEmpty { mausBotTokenInput = "" }
        noticeMessage = "已保存，正在刷新连接…"
        Task {
            await mausBot.refreshBots()
            await mausBot.refreshInstances()
            noticeMessage = "配置已生效。"
        }
    }

    private func runConnectivityTest() async {
        isTesting = true; defer { isTesting = false }
        probeResults = await LunaConnectivityTester.probeAll(api: currentDraftAPI())
    }
}
