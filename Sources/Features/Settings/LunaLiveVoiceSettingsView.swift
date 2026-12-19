import SwiftUI

/// 实时语音对话统一配置页（iOS 设置子页与 macOS 设置独立分类共用，遵循苹果 PM 8 条硬原则）
struct LunaLiveVoiceSettingsView: View {
    @Bindable private var liveSettings = LunaGeminiLiveSettingsStore.shared
    private var maus = LunaMausBotStore.shared
    private var caps = ServerCapabilitiesStore.shared

    @State private var hasDirectKey = LunaKeychain.hasGoogleLiveAPIKey
    @State private var showKeyEditor = false
    @State private var keyDraft = ""
    @State private var showAdvanced = false
    @State private var feedbackText: String?

    private var resolvedRoute: LunaLiveVoiceResolvedRoute {
        LunaGeminiLivePreferences.resolveRoute(
            preference: liveSettings.preferences.routePreference,
            serverSupportsGateway: caps.supportsGeminiLive,
            gatewayBaseURL: maus.baseURL,
            hasDirectGoogleKey: hasDirectKey
        )
    }

    private var statusBadge: (text: String, tone: LunaTone) {
        switch resolvedRoute {
        case .gatewayProxy:
            ("电脑端已接通", .success)
        case .directGoogleAPI:
            ("本机直连已就绪", .success)
        case .unavailable:
            ("待配置", .warning)
        }
    }

    private var statusDescription: String {
        switch resolvedRoute {
        case .gatewayProxy:
            return "已自动通过电脑端接通实时语音，对话中支持随时打断与后台联动。"
        case .directGoogleAPI:
            return "当前使用本机钥匙串中的 Google 语音密钥直连，点击聊天页声波图标即可通话。"
        case .unavailable:
            if liveSettings.preferences.routePreference == .gatewayOnly {
                return "当前已设为仅走电脑端，但电脑端暂未开启实时语音；可改回「自动选择」并填写本机密钥。"
            }
            return "连接支持实时语音的电脑端，或在下方填写你自己的 Google 语音密钥即可一键语音对话。"
        }
    }

    var body: some View {
        Form {
            statusSection
            voiceAndSummarySection
            directKeySection
            advancedSection
        }
        #if os(macOS)
        .formStyle(.grouped)
        #endif
        .navigationTitle("实时语音对话")
        #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
        #endif
            .onAppear {
                hasDirectKey = LunaKeychain.hasGoogleLiveAPIKey
            }
            .sheet(isPresented: $showKeyEditor) {
                directKeyEditorSheet
            }
    }

    private var statusSection: some View {
        Section {
            HStack(spacing: 12) {
                Image(systemName: "waveform.circle.fill")
                    .font(.title2)
                    .foregroundStyle(resolvedRoute == .unavailable ? LunaColors.warning : LunaColors.accent)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text("实时语音状态")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(LunaColors.primaryText)
                        LunaStatusBadge(text: statusBadge.text, tone: statusBadge.tone)
                    }
                    Text(statusDescription)
                        .font(.caption)
                        .foregroundStyle(LunaColors.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.vertical, 4)
        }
    }

    private var voiceAndSummarySection: some View {
        Section("常用偏好") {
            Picker("说话音色", selection: $liveSettings.preferences.voice) {
                ForEach(LunaGeminiLiveVoiceOption.allCases) { option in
                    Text(option.displayName).tag(option)
                }
            }

            Toggle(isOn: $liveSettings.preferences.writeSummaryEnabled) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("挂断后自动记入聊天")
                    Text("结束通话时把本次语音要点整理成一条记录放回聊天里，方便回看。")
                        .font(.caption)
                        .foregroundStyle(LunaColors.secondaryText)
                }
            }
        }
    }

    private var directKeySection: some View {
        Section {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text("Google 语音密钥")
                            .font(.subheadline.weight(.medium))
                        LunaStatusBadge(
                            text: hasDirectKey ? "已保存" : "未填写",
                            tone: hasDirectKey ? .success : .neutral
                        )
                    }
                    Text("仅加密保存在本机钥匙串，不上传服务器；外出未连电脑时可直接通话。")
                        .font(.caption)
                        .foregroundStyle(LunaColors.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Button(hasDirectKey ? "更换" : "填写") {
                    keyDraft = ""
                    showKeyEditor = true
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            .padding(.vertical, 2)

            if hasDirectKey {
                Button(role: .destructive) {
                    LunaKeychain.deleteGoogleLiveAPIKey()
                    hasDirectKey = false
                    feedbackText = "已清除本机保存的语音密钥。"
                } label: {
                    Text("清除本机语音密钥")
                }
            }

            if let feedbackText, !feedbackText.isEmpty {
                Text(feedbackText)
                    .font(.caption)
                    .foregroundStyle(LunaColors.secondaryText)
            }
        } header: {
            Text("本机直连凭证")
        }
    }

    private var advancedSection: some View {
        Section {
            DisclosureGroup("更多选项", isExpanded: $showAdvanced) {
                Picker("连接方式", selection: $liveSettings.preferences.routePreference) {
                    ForEach(LunaGeminiLiveRoutePreference.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                Text(liveSettings.preferences.routePreference.shortDescription)
                    .font(.caption)
                    .foregroundStyle(LunaColors.secondaryText)

                VStack(alignment: .leading, spacing: 6) {
                    Text("指定语音模型（留空自动选最优）")
                        .font(.caption)
                        .foregroundStyle(LunaColors.secondaryText)
                    TextField("默认自动选择", text: $liveSettings.preferences.customModel)
                        .font(.system(.callout, design: .monospaced))
                    #if os(iOS)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    #endif
                }
                .padding(.vertical, 2)

                VStack(alignment: .leading, spacing: 6) {
                    Text("回复风格补充（可选）")
                        .font(.caption)
                        .foregroundStyle(LunaColors.secondaryText)
                    TextField("例如：语速轻快、直接给结论", text: $liveSettings.preferences.customInstruction, axis: .vertical)
                        .lineLimit(2 ... 4)
                }
                .padding(.vertical, 2)

                Button("恢复默认配置") {
                    liveSettings.resetToDefault()
                    feedbackText = "已恢复默认实时语音配置。"
                }
            }
        } footer: {
            Text("默认已配好最佳音色与自动连接策略，一般不用调整。")
        }
    }

    private var directKeyEditorSheet: some View {
        NavigationStack {
            Form {
                Section {
                    SecureField("粘贴你的 Google 语音密钥", text: $keyDraft)
                        .textContentType(.password)
                    #if os(iOS)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    #endif
                } header: {
                    Text("Google 语音密钥")
                } footer: {
                    Text("仅加密保存在本机钥匙串，不上传任何第三方服务器，随时可清除。")
                }
                Section {
                    Button {
                        let cleaned = keyDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !cleaned.isEmpty else { return }
                        LunaKeychain.saveGoogleLiveAPIKey(cleaned)
                        hasDirectKey = LunaKeychain.hasGoogleLiveAPIKey
                        feedbackText = "本机语音密钥已保存。"
                        showKeyEditor = false
                    } label: {
                        Text("保存密钥")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                    }
                    .disabled(keyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .navigationTitle("填写语音密钥")
            #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
            #endif
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("取消") { showKeyEditor = false }
                    }
                }
        }
        #if os(macOS)
        .frame(minWidth: 360, idealWidth: 420, minHeight: 240, idealHeight: 260)
        #endif
    }
}
