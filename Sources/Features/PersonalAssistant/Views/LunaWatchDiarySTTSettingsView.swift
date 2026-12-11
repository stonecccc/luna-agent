import SwiftUI

// MARK: - 语音转文字 API 设置区块（遵循 apple-pm-ux v2：默认配好藏高级、去技术黑话）

struct LunaWatchDiarySTTSettingsSection: View {
    @Bindable private var manager = LunaWatchDiaryManager.shared
    @State private var apiKeyDraft = ""
    @State private var showAdvanced = false
    @State private var isTesting = false
    @State private var testResult: LunaWatchDiarySTTConnectionTester.Result? = nil

    private var provider: WatchDiarySTTProvider { manager.settings.apiProvider }
    private var isCustomModel: Bool { !provider.presetModels.contains(manager.settings.apiModel) }
    private var hasSavedKey: Bool { !apiKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        Section {
            Picker("转文字方式", selection: $manager.settings.transcriptionMode) {
                ForEach(WatchDiaryTranscriptionMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.segmented)

            if manager.settings.transcriptionMode == .api {
                Picker("转写服务商", selection: $manager.settings.apiProvider) {
                    ForEach(WatchDiarySTTProvider.allCases) { item in
                        Text(item.title).tag(item)
                    }
                }

                Picker("转写模型", selection: modelPresetBinding) {
                    ForEach(provider.presetModels, id: \.self) { model in
                        Text(provider.modelDisplayLabel(model)).tag(model)
                    }
                    Text("自定义模型…").tag("__custom__")
                }

                if isCustomModel {
                    TextField("输入模型名称（如 \(provider.defaultModel)）", text: $manager.settings.apiModel)
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        #endif
                        .autocorrectionDisabled()
                }

                HStack(spacing: 8) {
                    SecureField(
                        provider == .googleAIStudio
                            ? "粘贴 Google AI Studio API Key"
                            : "粘贴 API Key（留空则复用全局中转站）",
                        text: $apiKeyDraft
                    )
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    #endif
                    .autocorrectionDisabled()

                    if hasSavedKey {
                        Button {
                            apiKeyDraft = ""
                            WatchDiaryKeychain.saveSTTAPIKey("", for: provider)
                            testResult = nil
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(LunaColors.secondaryText)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("清空 API Key")
                    }
                }

                DisclosureGroup("高级选项（自定义 API 地址）", isExpanded: $showAdvanced) {
                    VStack(alignment: .leading, spacing: 6) {
                        TextField(
                            provider == .googleAIStudio
                                ? LunaWatchDiarySTTSessionPolicy.defaultGeminiBaseURL
                                : "留空自动复用全局中转站，或填 https://...",
                            text: $manager.settings.apiBaseURL
                        )
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        .keyboardType(.URL)
                        #endif
                        .autocorrectionDisabled()

                        Text(advancedAddressHint)
                            .font(.caption2)
                            .foregroundStyle(LunaColors.secondaryText)
                    }
                    .padding(.vertical, 2)
                }

                Button {
                    Task { await runConnectionTest() }
                } label: {
                    HStack {
                        Label(isTesting ? "正在测试连接…" : "一键测试连接", systemImage: "bolt.horizontal.circle")
                        Spacer()
                        if isTesting {
                            ProgressView().controlSize(.small)
                        } else if hasSavedKey || provider == .openAICompatible {
                            Text(provider.shortLabel)
                                .font(.caption)
                                .foregroundStyle(LunaColors.secondaryText)
                        }
                    }
                }
                .disabled(isTesting)

                if let result = testResult {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: result.isSuccess ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                            .foregroundStyle(result.isSuccess ? LunaColors.success : LunaColors.danger)
                        Text(result.message)
                            .font(.caption)
                            .foregroundStyle(result.isSuccess ? LunaColors.primaryText : LunaColors.danger)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.vertical, 2)
                }
            }
        } header: {
            Text("语音转文字设置")
        } footer: {
            Text(footerSummaryText)
        }
        .onAppear {
            apiKeyDraft = WatchDiaryKeychain.loadSTTAPIKey(for: provider)
        }
        .onChange(of: apiKeyDraft) { _, newValue in
            WatchDiaryKeychain.saveSTTAPIKey(newValue.trimmingCharacters(in: .whitespacesAndNewlines), for: provider)
            testResult = nil
        }
        .onChange(of: manager.settings.apiProvider) { _, newProvider in
            if !newProvider.presetModels.contains(manager.settings.apiModel) {
                manager.settings.apiModel = newProvider.defaultModel
            }
            let currentBase = manager.settings.apiBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
            if newProvider == .googleAIStudio && !currentBase.isEmpty && !currentBase.lowercased().contains("googleapis.com") {
                manager.settings.apiBaseURL = ""
            } else if newProvider == .openAICompatible && currentBase.lowercased().contains("googleapis.com") {
                manager.settings.apiBaseURL = ""
            }
            apiKeyDraft = WatchDiaryKeychain.loadSTTAPIKey(for: newProvider)
            testResult = nil
            manager.saveSettings()
        }
        .onChange(of: manager.settings.transcriptionMode) { _, _ in
            testResult = nil
            manager.saveSettings()
        }
        .onChange(of: manager.settings.apiModel) { _, _ in
            testResult = nil
            manager.saveSettings()
        }
        .onChange(of: manager.settings.apiBaseURL) { _, _ in
            testResult = nil
            manager.saveSettings()
        }
    }

    private var modelPresetBinding: Binding<String> {
        Binding(
            get: {
                provider.presetModels.contains(manager.settings.apiModel) ? manager.settings.apiModel : "__custom__"
            },
            set: { newValue in
                if newValue == "__custom__" {
                    if provider.presetModels.contains(manager.settings.apiModel) {
                        manager.settings.apiModel = ""
                    }
                } else {
                    manager.settings.apiModel = newValue
                }
            }
        )
    }

    private var advancedAddressHint: String {
        switch provider {
        case .googleAIStudio:
            return "默认直连 Google AI Studio 官方地址，通常无需修改；若使用自建反代可在此填写 HTTPS 地址。"
        case .openAICompatible:
            return "留空将自动复用已配对的全局中转站；也可填入任意 OpenAI Whisper 兼容服务地址。"
        }
    }

    private var footerSummaryText: String {
        if manager.settings.transcriptionMode == .local {
            return "使用苹果手机自带语音识别，无需配置且优先离线完成；若长录音或中英混说较多，可切到「API 语音转文字」。"
        }
        return "API Key 仅加密保存在苹果系统钥匙串中；如云端临时不可用，系统会自动兜底切回手机本地转文字，绝不丢录音。"
    }

    private func runConnectionTest() async {
        let trimmedKey = apiKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        WatchDiaryKeychain.saveSTTAPIKey(trimmedKey, for: provider)
        manager.saveSettings()
        isTesting = true
        defer { isTesting = false }

        let channel = manager.resolvedSTTChannel()
        let effectiveKey = trimmedKey.isEmpty ? channel.apiKey : trimmedKey
        let effectiveBase = manager.settings.apiBaseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? channel.baseURL
            : manager.settings.apiBaseURL
        testResult = await LunaWatchDiarySTTConnectionTester.testConnection(
            provider: provider,
            baseURL: effectiveBase,
            model: manager.settings.apiModel,
            apiKey: effectiveKey
        )
    }
}
