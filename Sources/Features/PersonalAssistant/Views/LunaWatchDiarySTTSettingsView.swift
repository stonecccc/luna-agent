import LunaCore
import SwiftUI

// MARK: - 语音整理与云端精修设置区块（遵循 apple-pm-ux v2：默认配好藏高级、去技术黑话）

struct LunaWatchDiarySTTSettingsSection: View {
    @Bindable private var manager = LunaWatchDiaryManager.shared
    @State private var apiKeyDraft = ""
    @State private var showCloudConfig = false
    @State private var showAdvanced = false
    @State private var isTesting = false
    @State private var testResult: LunaWatchDiarySTTConnectionTester.Result? = nil

    private var provider: WatchDiarySTTProvider { manager.settings.apiProvider }
    private var isCustomModel: Bool { !provider.presetModels.contains(manager.settings.apiModel) }
    private var hasSavedKey: Bool { !apiKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var usesCloudRefinement: Bool { manager.settings.transcriptionMode != .local }

    var body: some View {
        Section {
            Picker("语音整理方式", selection: $manager.settings.transcriptionMode) {
                ForEach(WatchDiaryTranscriptionMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }

            if usesCloudRefinement {
                Toggle("分清不同说话人", isOn: $manager.settings.enableSpeakerDiarization)

                if manager.settings.transcriptionMode == .hybrid {
                    Picker("重要录音自动精修灵敏度", selection: $manager.settings.hybridSensitivity) {
                        ForEach(WatchDiaryHybridSensitivity.allCases) { level in
                            Text(level.title).tag(level)
                        }
                    }
                }

                DisclosureGroup(cloudConfigSummaryLabel, isExpanded: $showCloudConfig) {
                    cloudEngineControls
                }
            }
        } header: {
            Text("语音整理策略")
        } footer: {
            Text(footerSummaryText)
        }
        .onAppear {
            apiKeyDraft = WatchDiaryKeychain.loadSTTAPIKey(for: provider)
            if usesCloudRefinement, !manager.resolvedSTTChannel().isReady {
                showCloudConfig = true
            }
        }
        .onChange(of: apiKeyDraft) { _, newValue in
            WatchDiaryKeychain.saveSTTAPIKey(newValue.trimmingCharacters(in: .whitespacesAndNewlines), for: provider)
            testResult = nil
        }
        .onChange(of: manager.settings.apiProvider) { _, newProvider in
            handleProviderChange(newProvider)
        }
        .onChange(of: manager.settings.transcriptionMode) { _, _ in
            testResult = nil
            manager.saveSettings()
            manager.syncWatchPreferencesToWatch()
        }
        .onChange(of: manager.settings.hybridSensitivity) { _, _ in
            manager.saveSettings()
        }
        .onChange(of: manager.settings.enableSpeakerDiarization) { _, _ in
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

    private var cloudConfigSummaryLabel: String {
        let ready = manager.resolvedSTTChannel().isReady
        return ready ? "云端精细整理服务（已就绪 · \(provider.shortLabel)）" : "配置云端精细整理服务"
    }

    @ViewBuilder
    private var cloudEngineControls: some View {
        Picker("整理服务商", selection: $manager.settings.apiProvider) {
            ForEach(WatchDiarySTTProvider.allCases) { item in
                Text(item.title).tag(item)
            }
        }

        Picker("整理模型", selection: modelPresetBinding) {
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
                    ? "粘贴 Google AI Studio 密钥"
                    : "粘贴密钥（留空则复用全局中转站）",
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
                .accessibilityLabel("清空密钥")
            }
        }

        DisclosureGroup("更多选项（自定义接口地址）", isExpanded: $showAdvanced) {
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

    private func handleProviderChange(_ newProvider: WatchDiarySTTProvider) {
        if !newProvider.presetModels.contains(manager.settings.apiModel) {
            manager.settings.apiModel = newProvider == .googleAIStudio ? "gemini-2.5-flash" : newProvider.defaultModel
        }
        let currentBase = manager.settings.apiBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if newProvider == .googleAIStudio, !currentBase.isEmpty, !currentBase.lowercased().contains("googleapis.com") {
            manager.settings.apiBaseURL = ""
        } else if newProvider == .openAICompatible, currentBase.lowercased().contains("googleapis.com") {
            manager.settings.apiBaseURL = ""
        }
        apiKeyDraft = WatchDiaryKeychain.loadSTTAPIKey(for: newProvider)
        testResult = nil
        manager.saveSettings()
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
            "默认直连 Google AI Studio 官方地址，支持原生音频识别多说话人；通常无需修改。"
        case .openAICompatible:
            "留空将自动复用已配对的全局中转站；也可填入任意兼容接口地址。"
        }
    }

    private var footerSummaryText: String {
        manager.settings.transcriptionMode.description
            + " 密钥仅加密保存在苹果系统钥匙串中；断网时仍会自动保住手机本地草稿。"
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
