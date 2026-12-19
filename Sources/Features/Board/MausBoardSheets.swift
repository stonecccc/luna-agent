import SwiftUI

// MARK: - 新建看板任务卡片弹窗（Mac & iOS 共用）

public struct LunaMausCreateBoardCardSheet: View {
    private var maus = LunaMausBotStore.shared
    @Environment(\.dismiss) private var dismiss

    @State private var title = ""
    @State private var descriptionText = ""
    @State private var column: LunaMausBoardColumn
    @State private var priority: LunaMausBoardPriority = .medium
    @State private var selectedBotId: String
    @State private var dispatchNow = true
    @State private var isSaving = false
    @State private var notice: String?

    public init(
        defaultColumn: LunaMausBoardColumn = .todo,
        defaultBotId: String = "",
        initialTitle: String = "",
        initialDescription: String = "",
        defaultDispatchNow: Bool = true
    ) {
        _title = State(initialValue: initialTitle)
        _descriptionText = State(initialValue: initialDescription)
        _column = State(initialValue: defaultColumn)
        _selectedBotId = State(initialValue: defaultBotId)
        _dispatchNow = State(initialValue: defaultDispatchNow)
    }

    public var body: some View {
        NavigationStack {
            Form {
                Section("任务内容") {
                    TextField("标题（如：核对今天早报交付）", text: $title)
                    TextField("补充说明 / 具体要求（可选）", text: $descriptionText, axis: .vertical).lineLimit(3...6)
                }
                Section("负责助手与状态") {
                    Picker("负责助手", selection: $selectedBotId) {
                        Text("暂不指定").tag("")
                        ForEach(maus.bots) { Text($0.name).tag($0.id) }
                    }
                    Picker("看板列", selection: $column) {
                        ForEach(LunaMausBoardColumn.allCases) { Text($0.label).tag($0) }
                    }
                    Picker("优先级", selection: $priority) {
                        ForEach(LunaMausBoardPriority.allCases) { Text($0.label).tag($0) }
                    }
                    if !selectedBotId.isEmpty { Toggle("立即派给助手执行", isOn: $dispatchNow) }
                }
                if let notice {
                    Section {
                        HStack(spacing: 8) {
                            Text(notice)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                            Spacer()
                            if !isSaving {
                                Button("重试") {
                                    submitCreateCard()
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                        }
                    }
                }
            }
            .navigationTitle("新建看板任务")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isSaving ? "创建中…" : "创建") {
                        submitCreateCard()
                    }
                    .disabled(isSaving || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .onAppear {
                if selectedBotId.isEmpty { selectedBotId = maus.primaryBot?.id ?? maus.bots.first?.id ?? "" }
            }
        }
        .lunaAdaptiveSheetFrame(minWidth: 440, minHeight: 400)
    }

    private func submitCreateCard() {
        Task {
            isSaving = true
            let res = await maus.createBoardCard(
                title: title, description: descriptionText, column: column, priority: priority,
                botId: selectedBotId.isEmpty ? nil : selectedBotId,
                dispatchNow: dispatchNow && !selectedBotId.isEmpty
            )
            isSaving = false
            notice = res.message
            if res.ok { dismiss() }
        }
    }
}

// MARK: - 新建助手弹窗（登录账号 / API 二分类 + 零黑话）

public struct LunaMausCreateBotSheet: View {
    private var maus = LunaMausBotStore.shared
    @Environment(\.dismiss) private var dismiss
    public var onCreated: ((String) -> Void)? = nil

    @State private var name = ""
    @State private var roleTitle = ""
    @State private var descriptionText = ""
    @State private var cwd = ""
    @State private var selectedSourceType: LunaModelSourceType = .account
    @State private var selectedInstanceId = ""
    @State private var modelText = ""
    @State private var selectedEffort = ""
    @State private var showAdvanced = false
    @State private var isSaving = false
    @State private var notice: String?
    @State private var isError = false

    public init(onCreated: ((String) -> Void)? = nil) { self.onCreated = onCreated }

    private var activeInstances: [LunaMausInstance] {
        maus.instances
            .filter { !LunaDeprecatedProviderFilter.isDeprecated(id: $0.id, label: $0.label, provider: $0.provider) }
            .sorted { $0.isAvailable != $1.isAvailable ? $0.isAvailable : $0.cleanSourceName.localizedCaseInsensitiveCompare($1.cleanSourceName) == .orderedAscending }
    }

    private var filteredInstances: [LunaMausInstance] {
        activeInstances.filter { $0.sourceType == selectedSourceType }
    }

    private var currentInstance: LunaMausInstance? {
        activeInstances.first { $0.id == selectedInstanceId }
    }

    private func applyInstanceDefaults(_ inst: LunaMausInstance) {
        let options = maus.effectiveModelOptions(for: inst.id)
        modelText = !inst.defaultModel.isEmpty ? inst.defaultModel : (options.first ?? "")
        selectedEffort = inst.defaultEffort
    }

    private func seedDefaultSource() {
        if activeInstances.isEmpty { return }
        if !activeInstances.contains(where: { $0.id == selectedInstanceId }) {
            let preferredType: LunaModelSourceType = activeInstances.contains(where: { $0.sourceType == .account }) ? .account : .api
            selectedSourceType = preferredType
            if let first = activeInstances.first(where: { $0.sourceType == preferredType }) ?? activeInstances.first {
                selectedInstanceId = first.id
                applyInstanceDefaults(first)
            }
        }
    }

    public var body: some View {
        NavigationStack {
            Form {
                Section("助手信息") {
                    TextField("助手名称（如：内容调研助手）", text: $name)
                    TextField("一句话职责（如：资料整理与文案起草）", text: $roleTitle)
                    TextField("补充说明（可选）", text: $descriptionText, axis: .vertical).lineLimit(2...4)
                }

                if !activeInstances.isEmpty {
                    Section("使用哪个模型") {
                        Picker("来源类型", selection: $selectedSourceType) {
                            Text("登录账号").tag(LunaModelSourceType.account)
                            Text("API").tag(LunaModelSourceType.api)
                        }
                        .pickerStyle(.segmented)
                        .onChange(of: selectedSourceType) { _, newType in
                            let cands = activeInstances.filter { $0.sourceType == newType }
                            if !cands.contains(where: { $0.id == selectedInstanceId }), let first = cands.first {
                                selectedInstanceId = first.id
                                applyInstanceDefaults(first)
                            }
                        }

                        if filteredInstances.isEmpty {
                            Text(selectedSourceType == .account ? "暂无可用登录账号，可切换到模型服务" : "暂无可用模型服务，可切换到登录账号")
                                .font(.caption).foregroundStyle(.secondary)
                        } else {
                            Picker(selectedSourceType == .account ? "登录账号" : "模型服务", selection: $selectedInstanceId) {
                                ForEach(filteredInstances) { inst in
                                    Text(inst.cleanSourceName).tag(inst.id)
                                }
                            }
                            .onChange(of: selectedInstanceId) { _, newVal in
                                if let inst = activeInstances.first(where: { $0.id == newVal }) { applyInstanceDefaults(inst) }
                            }

                            let models = maus.effectiveModelOptions(for: selectedInstanceId)
                            if !models.isEmpty {
                                Picker("模型", selection: $modelText) {
                                    if !models.contains(modelText) && !modelText.isEmpty {
                                        Text(modelText.components(separatedBy: "/").last ?? modelText).tag(modelText)
                                    }
                                    ForEach(models, id: \.self) { m in
                                        Text(m.components(separatedBy: "/").last ?? m).tag(m)
                                    }
                                }
                            } else {
                                TextField("模型名称", text: $modelText)
                                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                            }

                            if let inst = currentInstance, !inst.effortLevels.isEmpty {
                                Picker("思考深度", selection: $selectedEffort) {
                                    Text("默认").tag("")
                                    ForEach(inst.effortLevels, id: \.self) { level in
                                        Text(LunaThinkingLevelFormatter.displayLabel(for: level)).tag(level)
                                    }
                                }
                                .pickerStyle(.segmented)
                            }
                        }
                    }
                }

                Section {
                    DisclosureGroup("高级设定（可选）", isExpanded: $showAdvanced) {
                        #if os(macOS)
                        HStack(spacing: 8) {
                            Text(cwd.isEmpty ? "默认工作文件夹（跟随系统）" : cwd)
                                .font(.caption)
                                .foregroundStyle(cwd.isEmpty ? LunaColors.secondaryText : LunaColors.primaryText)
                                .lineLimit(1).truncationMode(.middle)
                            Spacer()
                            Button("选择文件夹") {
                                let picked = LunaMacFolderPicker.pickDirectories(title: "选择助手工作文件夹", message: "决定这位助手默认读写文件的位置", allowsMultiple: false)
                                if let first = picked.first { cwd = first }
                            }
                            .buttonStyle(.bordered).controlSize(.small)
                        }
                        #else
                        TextField("默认工作文件夹（留空自动分配）", text: $cwd)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                        #endif
                    }
                }

                if let notice, !notice.isEmpty {
                    Section {
                        Text(notice).font(.footnote).foregroundStyle(isError ? LunaColors.danger : LunaColors.success)
                    }
                }
            }
            .navigationTitle("新建助手")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isSaving ? "创建中…" : "创建") {
                        Task { await submitCreate() }
                    }
                    .disabled(isSaving || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .onAppear(perform: seedDefaultSource)
            .task {
                if maus.instances.isEmpty {
                    await maus.refreshInstances()
                    seedDefaultSource()
                }
            }
        }
        .lunaAdaptiveSheetFrame(minWidth: 440, minHeight: 440)
    }

    private func submitCreate() async {
        isSaving = true; notice = nil; isError = false
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let res = await maus.createBot(
            name: cleanName, title: roleTitle, description: descriptionText, cwd: cwd,
            instanceId: selectedInstanceId, model: modelText,
            effort: selectedEffort.isEmpty ? nil : selectedEffort
        )
        isSaving = false
        isError = !res.ok
        notice = res.ok ? "已新建助手「\(cleanName)」" : (res.message.isEmpty ? "没能创建助手，请检查网络后重试。" : res.message)
        if res.ok {
            LunaHaptics.success()
            onCreated?("已新建助手「\(cleanName)」")
            dismiss()
        }
    }
}
