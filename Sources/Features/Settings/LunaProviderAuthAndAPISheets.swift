import LunaCore
import SwiftUI

// MARK: - 通用账号登录弹窗（设备码一键复制 / 网页授权 / 粘贴验证码三模式全支持）

public struct LunaInstanceAuthSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    private var maus = LunaMausBotStore.shared

    public let instance: LunaMausInstance
    public var onSuccess: (() -> Void)?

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
                    if let userCode = flow?.userCode?.trimmingCharacters(in: .whitespacesAndNewlines),
                       !userCode.isEmpty
                    {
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
                                    Label(
                                        didCopyCode ? "已复制" : "复制",
                                        systemImage: didCopyCode ? "checkmark" : "doc.on.doc"
                                    )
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
                            .disabled(
                                isSubmittingCode || codeInput.trimmingCharacters(in: .whitespacesAndNewlines)
                                    .isEmpty
                            )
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
            for _ in 0 ..< 120 {
                try? await Task.sleep(for: .seconds(2.5))
                guard !Task.isCancelled else { return }
                guard let latest = await maus.pollInstanceAuthStatus(instanceId: instance.id, flowId: flowId)
                else { continue }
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
    public var onAdded: (() -> Void)?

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
        let res: (ok: Bool, message: String) = switch selectedKind {
        case .claude: await maus.addClaudeAccount(displayName: name)
        case .chatgpt: await maus.addChatGPTAccount(displayName: name)
        case .antigravity: await maus.addAntigravityAccount(displayName: name)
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
    public var onSaved: (() -> Void)?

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
        guard !isSaving, !isTesting else { return false }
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
            let models = modelsText.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            res = await maus.addOpenAICompatEndpoint(
                displayName: displayName,
                url: endpointURL,
                key: apiKey,
                models: models
            )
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
