import SwiftUI

// MARK: - 通用工作台复用原语

private func wbUpsert<T: Identifiable>(_ item: T, into list: inout [T], save: () -> Void) {
    if let idx = list.firstIndex(where: { $0.id == item.id }) { list[idx] = item } else { list.append(item) }
    save()
}

private func wbMatches(_ query: String, _ fields: String...) -> Bool {
    let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    return q.isEmpty || fields.contains { $0.lowercased().contains(q) }
}

private struct LunaWBLedgerRow: View {
    let title: String; var trailing = ""; var trailingColor: Color = .secondary; var subtitle = ""; var footnote = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(title).font(.subheadline.weight(.semibold))
                Spacer()
                if !trailing.isEmpty { Text(trailing).font(.caption2).foregroundStyle(trailingColor) }
            }
            if !subtitle.isEmpty { Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
            if !footnote.isEmpty { Text(footnote).font(.caption2).foregroundStyle(.secondary).lineLimit(2) }
        }
    }
}

private struct LunaWBEmptyRefreshSection: View {
    @EnvironmentObject private var store: LunaStore
    let icon, title: String; var subtitle: String? = nil; var buttonTitle: String? = nil
    @State private var isRefreshing = false
    var body: some View {
        Section {
            VStack(spacing: 10) {
                Image(systemName: icon).font(.title2).foregroundStyle(LunaColors.secondaryText)
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(LunaColors.primaryText)
                if let subtitle { Text(subtitle).font(.caption).foregroundStyle(LunaColors.secondaryText).multilineTextAlignment(.center) }
                if let buttonTitle {
                    Button {
                        Task { isRefreshing = true; _ = await store.fetchWorkbenchSnapshotFromServer(force: true); isRefreshing = false }
                    } label: { Label(isRefreshing ? "正在刷新…" : buttonTitle, systemImage: "arrow.clockwise").font(.caption.weight(.semibold)) }
                        .buttonStyle(.borderedProminent).controlSize(.small).disabled(isRefreshing)
                }
            }.frame(maxWidth: .infinity).padding(.vertical, 16)
        }
    }
}

private struct LunaWBToggleWritebackSection: View {
    let message, buttonLabel: String; let onCommit: () async -> Void
    var body: some View {
        Section {
            HStack {
                Text(message).font(.caption.weight(.medium)); Spacer()
                Button(buttonLabel) { Task { await onCommit() } }.buttonStyle(.borderedProminent).controlSize(.mini)
            }
        }
    }
}

private struct WBFieldSpec: Identifiable {
    enum Kind { case text(nocap: Bool = false), multiline, editor(height: CGFloat = 130), toggle }
    let id: String; let label: String; let kind: Kind; var textValue: String; var boolValue: Bool
    static func text(_ id: String, _ label: String, _ val: String, nocap: Bool = false) -> Self { .init(id: id, label: label, kind: .text(nocap: nocap), textValue: val, boolValue: false) }
    static func multiline(_ id: String, _ label: String, _ val: String) -> Self { .init(id: id, label: label, kind: .multiline, textValue: val, boolValue: false) }
    static func editor(_ id: String, _ label: String, _ val: String, height: CGFloat = 130) -> Self { .init(id: id, label: label, kind: .editor(height: height), textValue: val, boolValue: false) }
    static func toggle(_ id: String, _ label: String, _ val: Bool) -> Self { .init(id: id, label: label, kind: .toggle, textValue: "", boolValue: val) }
}

private struct WBFieldValues {
    let map: [String: WBFieldSpec]
    subscript(_ k: String) -> String { map[k]?.textValue ?? "" }
    func trimmed(_ k: String) -> String { self[k].trimmingCharacters(in: .whitespaces) }
    func flag(_ k: String) -> Bool { map[k]?.boolValue ?? true }
    func csv(_ k: String) -> [String] { self[k].split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } }
}

private struct LunaWBGenericEditor: View {
    let title: String; let requiredKey: String; let initialFields: [WBFieldSpec]
    let onSave: (WBFieldValues) -> Void
    var onSync: ((WBFieldValues) async -> Void)? = nil
    var onDelete: (() -> Void)? = nil
    @State private var fields: [WBFieldSpec]

    init(title: String, requiredKey: String, fields: [WBFieldSpec], onSave: @escaping (WBFieldValues) -> Void, onSync: ((WBFieldValues) async -> Void)? = nil, onDelete: (() -> Void)? = nil) {
        self.title = title; self.requiredKey = requiredKey; self.initialFields = fields
        self.onSave = onSave; self.onSync = onSync; self.onDelete = onDelete
        _fields = State(initialValue: fields)
    }

    private var values: WBFieldValues { WBFieldValues(map: Dictionary(uniqueKeysWithValues: fields.map { ($0.id, $0) })) }

    var body: some View {
        LunaWBFormScaffold(
            title: title, canSave: !values.trimmed(requiredKey).isEmpty,
            onSave: { onSave(values) },
            onSync: onSync.map { sync in { await sync(values) } },
            onDelete: onDelete
        ) {
            ForEach($fields) { $f in
                switch f.kind {
                case .text(let nocap):
                    if nocap { TextField(f.label, text: $f.textValue).textInputAutocapitalization(.never) }
                    else { TextField(f.label, text: $f.textValue) }
                case .multiline: TextField(f.label, text: $f.textValue, axis: .vertical)
                case .editor(let h): TextEditor(text: $f.textValue).frame(minHeight: h)
                case .toggle: Toggle(f.label, isOn: $f.boolValue)
                }
            }
        }
    }
}

private struct LunaWBLedgerListView<Item: Identifiable, Editor: View>: View {
    let title, searchPrompt, moduleKey, adviceTitle, sourcePath: String
    let items: [Item]
    let filter: (Item, String) -> Bool
    let adviceSummary: ([Item]) -> String
    let rowData: (Item) -> (title: String, trailing: String, subtitle: String, footnote: String)
    @ViewBuilder let editor: (Item?) -> Editor
    @State private var query = ""; @State private var editing: Item?; @State private var adding = false
    @State private var showAsk = false; @State private var showAdvices = false

    private var filtered: [Item] { items.filter { filter($0, query) } }

    var body: some View {
        List(filtered) { item in
            let r = rowData(item)
            Button { editing = item } label: { LunaWBLedgerRow(title: r.title, trailing: r.trailing, subtitle: r.subtitle, footnote: r.footnote) }.buttonStyle(.plain)
        }
        .searchable(text: $query, prompt: searchPrompt).navigationTitle(title)
        .wbToolbar(moduleKey: moduleKey, moduleTitle: title, onAdd: { adding = true }, onAskAdvice: { showAsk = true }, onOpenAdvices: { showAdvices = true })
        .sheet(isPresented: $adding) { editor(nil) }.sheet(item: $editing) { editor($0) }
        .sheet(isPresented: $showAsk) { LunaWBAskAdviceSheet(moduleKey: moduleKey, moduleTitle: title, itemKey: "module", itemTitle: adviceTitle, sourcePath: sourcePath, currentContent: adviceSummary(filtered)) }
        .sheet(isPresented: $showAdvices) { LunaWBAdviceCenterSheet(moduleKey: moduleKey, title: "\(title) AI 建议") }
    }
}

struct LunaWBAskAdviceSheet: View {
    @EnvironmentObject private var store: LunaStore; @Environment(\.dismiss) private var dismiss
    let moduleKey, moduleTitle, itemKey, itemTitle, sourcePath, currentContent: String; var generateNewVaultTemplate = false
    @State private var focusNote = ""; @State private var submitting = false
    var body: some View {
        NavigationStack {
            Form {
                Section(generateNewVaultTemplate ? "新库背景说明" : "优化范围") {
                    Text(itemTitle).font(.subheadline.weight(.semibold))
                    if !sourcePath.isEmpty { Text(sourcePath).font(.caption).foregroundStyle(.secondary) }
                    TextEditor(text: $focusNote).frame(minHeight: 110)
                }
                Section {
                    Button {
                        submitting = true
                        Task {
                            _ = await store.requestWorkbenchAIAdvice(moduleKey: moduleKey, moduleTitle: moduleTitle, itemKey: itemKey, itemTitle: itemTitle, sourcePath: sourcePath, currentContent: currentContent, focusNote: focusNote, generateNewVaultTemplate: generateNewVaultTemplate)
                            submitting = false; dismiss()
                        }
                    } label: {
                        HStack { Spacer(); if submitting { ProgressView().controlSize(.small) }; Text(generateNewVaultTemplate ? "生成新库初始化方案" : "发起只读 AI 建议（先不改文件）").bold(); Spacer() }
                    }.disabled(submitting)
                }
            }
            .navigationTitle(generateNewVaultTemplate ? "生成新库配置" : "AI 自动优化").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } } }
        }
    }
}

struct LunaWBAdviceCenterSheet: View {
    @EnvironmentObject private var store: LunaStore; @Environment(\.dismiss) private var dismiss
    let moduleKey: String?; let title: String
    @State private var replyText: [String: String] = [:]
    private var list: [LunaWBAdviceRecord] { (moduleKey.map { store.advices(forModule: $0) } ?? store.workbenchAdvices).filter { $0.status != .dismissed } }
    var body: some View {
        NavigationStack {
            List {
                if list.isEmpty {
                    ContentUnavailableView("暂无待审建议", systemImage: "sparkles", description: Text("在任意配置页点「AI 建议」即可发起只读诊断"))
                } else {
                    ForEach(list) { rec in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text("\(rec.moduleTitle) · \(rec.itemTitle)").font(.subheadline.weight(.semibold)); Spacer()
                                Text(rec.status.rawValue).font(.caption2.bold()).padding(.horizontal, 8).padding(.vertical, 3).background(LunaColors.accent.opacity(0.14), in: Capsule())
                            }
                            if !rec.latestAdviceText.isEmpty { Text(rec.latestAdviceText).font(.caption).foregroundStyle(.secondary).lineLimit(8) }
                            HStack(spacing: 8) {
                                Button("刷新") { Task { await store.refreshWorkbenchAdvice(rec.id) } }.buttonStyle(.bordered).controlSize(.small)
                                if rec.status == .pendingConfirm || rec.status == .analyzing {
                                    Button("同意执行") { Task { _ = await store.approveWorkbenchAdvice(rec.id) } }.buttonStyle(.borderedProminent).controlSize(.small)
                                }
                                Button("进入会话") { store.openWorkbenchSession(issueId: rec.issueId); dismiss() }.buttonStyle(.bordered).controlSize(.small)
                                Button("忽略", role: .destructive) { Task { await store.dismissWorkbenchAdvice(rec.id) } }.buttonStyle(.bordered).controlSize(.small)
                            }
                            HStack(spacing: 6) {
                                TextField("补充追问或微调要求...", text: Binding(get: { replyText[rec.id] ?? "" }, set: { replyText[rec.id] = $0 })).textFieldStyle(.roundedBorder).font(.caption)
                                Button("发追问") {
                                    let msg = (replyText[rec.id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                                    guard !msg.isEmpty else { return }
                                    Task { if await store.commentWorkbenchAdvice(rec.id, instruction: msg) { replyText[rec.id] = "" } }
                                }.buttonStyle(.bordered).controlSize(.small)
                            }
                        }.padding(.vertical, 4)
                    }
                }
            }
            .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
                if let mk = moduleKey { ToolbarItem(placement: .primaryAction) { Button("刷新") { Task { await store.refreshWorkbenchAdvices(forModule: mk) } } } }
            }
        }
    }
}

struct LunaWBFormScaffold<Content: View>: View {
    @Environment(\.dismiss) private var dismiss
    let title: String; let canSave: Bool; let onSave: () -> Void; var onSync: (() async -> Void)?; var onDelete: (() -> Void)?
    @ViewBuilder let content: () -> Content
    var body: some View {
        NavigationStack {
            Form {
                content()
                if let onSync {
                    Section {
                        Button { onSave(); Task { await onSync() }; dismiss() } label: {
                            HStack { Spacer(); Label("保存并同步到电脑端", systemImage: "arrow.up.doc.fill").font(.subheadline.weight(.semibold)); Spacer() }
                        }.disabled(!canSave)
                    } footer: { Text("将生成结构化变更指令发给主助手落盘并刷新快照，严守无明文密钥边界。").font(.caption2) }
                }
                if let onDelete { Section { Button("删除此项", role: .destructive) { onDelete(); dismiss() } } }
            }
            .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("保存") { onSave(); dismiss() }.disabled(!canSave) }
            }
        }
    }
}

struct LunaWBModuleToolbar: ViewModifier {
    @EnvironmentObject private var store: LunaStore
    let moduleKey, moduleTitle: String; let onAdd, onAskAdvice, onOpenAdvices: () -> Void
    func body(content: Content) -> some View {
        content.toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button(action: onAskAdvice) { Image(systemName: "sparkles") }
                let cnt = store.activeAdviceCount(forModule: moduleKey)
                if cnt > 0 {
                    Button(action: onOpenAdvices) {
                        Text("\(cnt)").font(.caption2.bold()).padding(.horizontal, 6).padding(.vertical, 2).background(LunaColors.accent, in: Capsule()).foregroundStyle(.white)
                    }
                }
                Button(action: onAdd) { Image(systemName: "plus") }
            }
        }
    }
}

extension View {
    func wbToolbar(moduleKey: String, moduleTitle: String, onAdd: @escaping () -> Void, onAskAdvice: @escaping () -> Void, onOpenAdvices: @escaping () -> Void) -> some View {
        modifier(LunaWBModuleToolbar(moduleKey: moduleKey, moduleTitle: moduleTitle, onAdd: onAdd, onAskAdvice: onAskAdvice, onOpenAdvices: onOpenAdvices))
    }
}

// MARK: - 1. 模型与供应

struct LunaWBModelsAndProvidersView: View {
    @EnvironmentObject private var store: LunaStore
    private var tiersStore = LunaSystemModelTiersStore.shared; private var maus = LunaMausBotStore.shared
    @State private var query = ""; @State private var editingChannel: LunaWBProviderChannel?; @State private var addingChannel = false
    @State private var editingRoute: LunaWBModelRoute?; @State private var addingRoute = false; @State private var showAddAPI = false
    @State private var showAskAdvice = false; @State private var showAdvices = false; @State private var showLegacyChannels = false

    private var channels: [LunaWBProviderChannel] {
        store.workbench.providerChannels.filter { !LunaDeprecatedProviderFilter.isDeprecated(id: $0.id, label: $0.name, provider: $0.endpoint) && wbMatches(query, $0.name, $0.endpoint, $0.models.joined()) }
    }
    private var routes: [LunaWBModelRoute] {
        store.workbench.modelRoutes.filter { !LunaDeprecatedProviderFilter.isDeprecated(id: $0.channel, label: $0.target, provider: $0.channel) && wbMatches(query, $0.target, $0.channel, $0.tier) }
    }

    var body: some View {
        List {
            Section("一 / 二 / 三梯队模型供应") {
                NavigationLink { LunaSystemModelTiersView() } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "square.stack.3d.up.fill").font(.subheadline.weight(.semibold)).foregroundStyle(LunaColors.accent)
                            .frame(width: 32, height: 32).background(LunaColors.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        VStack(alignment: .leading, spacing: 3) {
                            Text("系统模型梯队设置").font(.subheadline.weight(.semibold)).foregroundStyle(LunaColors.primaryText)
                            Text("主力：\(tiersStore.primaryPreviewText)").font(.caption).foregroundStyle(LunaColors.secondaryText).lineLimit(1)
                        }
                    }
                }
            }
            LunaModelSourcesSections(showAddAPI: $showAddAPI)
            if !channels.isEmpty || !routes.isEmpty {
                Section("高级记录") {
                    DisclosureGroup("历史台账明细（\(channels.count) 条来源 · \(routes.count) 条路由）", isExpanded: $showLegacyChannels) {
                        ForEach(channels) { channelRow($0) }
                        ForEach(routes) { r in
                            Button { editingRoute = r } label: { LunaWBLedgerRow(title: r.target, trailing: r.tier, trailingColor: LunaColors.accent, subtitle: "\(r.channel) · \(r.reason)") }.buttonStyle(.plain)
                        }
                    }
                }
            }
        }
        .searchable(text: $query, prompt: "搜索账号、API 或模型").navigationTitle("模型与供应")
        .refreshable { await maus.refreshInstances(); await maus.refreshBots(); await tiersStore.refreshIfNeeded(force: true) }
        .task { await tiersStore.refreshIfNeeded(); if maus.isConfigured && maus.instances.isEmpty { await maus.refreshInstances() } }
        .wbToolbar(moduleKey: "models", moduleTitle: "模型与供应", onAdd: { showAddAPI = true }, onAskAdvice: { showAskAdvice = true }, onOpenAdvices: { showAdvices = true })
        .sheet(isPresented: $showAddAPI) { LunaAddCustomAPISheet() }
        .sheet(isPresented: $addingChannel) { channelEditor(nil) }.sheet(item: $editingChannel) { channelEditor($0) }
        .sheet(isPresented: $addingRoute) { routeEditor(nil) }.sheet(item: $editingRoute) { routeEditor($0) }
        .sheet(isPresented: $showAskAdvice) { LunaWBAskAdviceSheet(moduleKey: "models", moduleTitle: "模型与供应", itemKey: "module", itemTitle: "全部模型与供应通道", sourcePath: "models-in-use.yaml", currentContent: channels.map { "\($0.name): \($0.endpoint)" }.joined(separator: "\n")) }
        .sheet(isPresented: $showAdvices) { LunaWBAdviceCenterSheet(moduleKey: "models", title: "模型与供应 AI 建议") }
    }

    private func channelRow(_ ch: LunaWBProviderChannel) -> some View {
        let testKey = "provider:\(ch.id)", rec = store.workbenchTests[testKey]
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(ch.name).font(.subheadline.weight(.semibold)); Spacer()
                Text(rec?.summary ?? ch.status).font(.caption2).foregroundStyle(rec == nil ? LunaColors.secondaryText : (rec!.outcome == .ok ? Color.green : Color.orange))
            }
            if !ch.endpoint.isEmpty { Text(ch.endpoint).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
            if !ch.models.isEmpty { Text(ch.models.joined(separator: " · ")).font(.caption2).foregroundStyle(.secondary).lineLimit(2) }
            HStack(spacing: 8) {
                Button(store.workbenchTestingKeys.contains(testKey) ? "检测中…" : "测试连通") {
                    Task { await store.runQuickEndpointTest(targetKey: testKey, targetLabel: ch.name, endpoint: ch.endpoint) }
                }.buttonStyle(.bordered).controlSize(.mini).disabled(store.workbenchTestingKeys.contains(testKey))
                Button("电脑端实测") {
                    Task { await store.requestServerRealModelTest(targetKey: testKey, targetLabel: ch.name, channelName: ch.name, endpoint: ch.endpoint, authRef: ch.authRef, modelName: ch.models.first) }
                }.buttonStyle(.bordered).controlSize(.mini)
                Spacer(); Button("编辑") { editingChannel = ch }.font(.caption)
            }
        }.padding(.vertical, 3)
    }

    private func channelEditor(_ ch: LunaWBProviderChannel?) -> some View {
        LunaWBGenericEditor(
            title: ch == nil ? "新增供应通道" : "编辑供应通道", requiredKey: "name",
            fields: [
                .text("name", "线路名称", ch?.name ?? ""), .text("category", "分类", ch?.category ?? "relay"),
                .text("endpoint", "服务地址", ch?.endpoint ?? "", nocap: true),
                .text("authRef", "密钥别名（勿填明文密钥）", ch?.authRef ?? "", nocap: true),
                .text("models", "模型列表（逗号分隔）", ch?.models.joined(separator: ", ") ?? "", nocap: true),
                .text("status", "状态", ch?.status ?? "可用"), .text("purpose", "用途说明", ch?.purpose ?? "")
            ],
            onSave: { v in
                wbUpsert(LunaWBProviderChannel(id: ch?.id ?? "ch-\(UUID().uuidString.prefix(8))", name: v.trimmed("name"), category: v["category"], tier: ch?.tier, api: ch?.api, endpoint: v.trimmed("endpoint"), authRef: v.trimmed("authRef"), models: v.csv("models"), status: v["status"], probeNote: ch?.probeNote, purpose: v["purpose"], sourcePath: ch?.sourcePath ?? "models-in-use.yaml"), into: &store.workbench.providerChannels) { store.saveWorkbench() }
            },
            onSync: { v in
                await store.syncWorkbenchChangeToWorkspace(category: "模型与供应", itemTitle: v.trimmed("name"), sourcePath: ch?.sourcePath ?? "models-in-use.yaml", updatedContent: "通道：\(v.trimmed("name"))\n地址：\(v.trimmed("endpoint"))\n凭据别名：\(v.trimmed("authRef"))\n模型：\(v.csv("models").joined(separator: ", "))\n用途：\(v["purpose"])")
            },
            onDelete: ch == nil ? nil : { store.workbench.providerChannels.removeAll { $0.id == ch?.id }; store.saveWorkbench() }
        )
    }

    private func routeEditor(_ r: LunaWBModelRoute?) -> some View {
        LunaWBGenericEditor(
            title: r == nil ? "新增模型路由" : "编辑模型路由", requiredKey: "target",
            fields: [
                .text("tier", "层级（主力/备用/轻量）", r?.tier ?? "主力"), .text("target", "目标模型", r?.target ?? "", nocap: true),
                .text("channel", "供应通道", r?.channel ?? ""), .text("reason", "选用理由", r?.reason ?? ""), .text("health", "健康状态", r?.health ?? "正常")
            ],
            onSave: { v in
                wbUpsert(LunaWBModelRoute(id: r?.id ?? "rt-\(UUID().uuidString.prefix(8))", tier: v["tier"], target: v.trimmed("target"), channel: v.trimmed("channel"), reason: v["reason"], calls7d: r?.calls7d ?? 0, health: v["health"], sourcePath: r?.sourcePath ?? "models-in-use.yaml"), into: &store.workbench.modelRoutes) { store.saveWorkbench() }
            },
            onSync: { v in
                await store.syncWorkbenchChangeToWorkspace(category: "模型路由", itemTitle: v["target"], sourcePath: r?.sourcePath ?? "08-设备与服务/data/models-in-use.yaml", updatedContent: "层级：\(v["tier"])\n目标模型：\(v["target"])\n供应通道：\(v["channel"])\n健康状态：\(v["health"])\n选用理由：\(v["reason"])")
            },
            onDelete: r == nil ? nil : { store.workbench.modelRoutes.removeAll { $0.id == r?.id }; store.saveWorkbench() }
        )
    }
}

struct LunaWBQuickGlossaryAddSheet: View {
    @EnvironmentObject private var store: LunaStore
    var body: some View { makeGlossaryEditor(store: store, item: nil) }
}

@MainActor
private func makeGlossaryEditor(store: LunaStore, item: LunaWBGlossaryTerm?) -> some View {
    LunaWBGenericEditor(
        title: item == nil ? "新增叫法词条" : "编辑叫法词条", requiredKey: "name",
        fields: [
            .text("name", "术语名", item?.name ?? ""), .text("aliases", "别名（逗号分隔）", item?.aliases.joined(separator: ", ") ?? ""),
            .multiline("means", "含义", item?.means ?? ""), .text("goto", "去处", item?.goto ?? ""), .text("note", "备注", item?.note ?? "")
        ],
        onSave: { v in wbUpsert(LunaWBGlossaryTerm(id: item?.id ?? "gl-\(UUID().uuidString.prefix(8))", name: v["name"], aliases: v.csv("aliases"), means: v["means"], goto: v["goto"], note: v["note"], sourcePath: item?.sourcePath ?? "08-设备与服务/data/glossary.yaml"), into: &store.workbench.glossary) { store.saveWorkbench() } },
        onSync: { v in await store.syncWorkbenchChangeToWorkspace(category: ServerCapabilitiesStore.shared.glossaryLabel, itemTitle: v["name"], sourcePath: item?.sourcePath ?? "glossary.yaml", updatedContent: "术语名：\(v["name"])\n别名：\(v["aliases"])\n含义：\(v["means"])\n去处：\(v["goto"])\n备注：\(v["note"])") },
        onDelete: item == nil ? nil : { store.workbench.glossary.removeAll { $0.id == item?.id }; store.saveWorkbench() }
    )
}

@MainActor
private func makeBotEditor(store: LunaStore, item: LunaWBBotRecord?) -> some View {
    LunaWBGenericEditor(
        title: item == nil ? "新增助手台账" : "编辑助手台账", requiredKey: "name",
        fields: [
            .text("name", "名称", item?.name ?? ""), .text("scope", "适用范围", item?.scope ?? ""),
            .text("status", "状态", item?.status ?? "运行中"), .text("role", "职责", item?.role ?? ""), .text("host", "运行主机", item?.host ?? "")
        ],
        onSave: { v in wbUpsert(LunaWBBotRecord(id: item?.id ?? "bot-\(UUID().uuidString.prefix(8))", name: v["name"], aka: item?.aka ?? "", scope: v["scope"], typeLabel: item?.typeLabel ?? "飞书", status: v["status"], role: v["role"], reminderRule: item?.reminderRule ?? "", host: v["host"], sourcePath: item?.sourcePath ?? "AGENTS.md"), into: &store.workbench.bots) { store.saveWorkbench() } },
        onSync: { v in await store.syncWorkbenchChangeToWorkspace(category: "助手团队台账", itemTitle: v["name"], sourcePath: item?.sourcePath ?? "AGENTS.md", updatedContent: "名称：\(v["name"])\n适用范围：\(v["scope"])\n状态：\(v["status"])\n职责：\(v["role"])\n运行主机：\(v["host"])") },
        onDelete: item == nil ? nil : { store.workbench.bots.removeAll { $0.id == item?.id }; store.saveWorkbench() }
    )
}

// MARK: - 1.5 助手团队矩阵（在线助手与台账按名称/ID 去重合并为单一列表）

struct LunaWBTeamBotsMatrixView: View {
    @EnvironmentObject private var store: LunaStore; private var maus = LunaMausBotStore.shared
    @State private var query = ""
    @State private var quickModelBot: LunaMausBot?
    @State private var editingLiveBot: LunaMausBot?
    @State private var editingRecord: LunaWBBotRecord?
    @State private var showCreateBot = false
    @State private var showAsk = false; @State private var showAdvices = false
    @State private var feedbackToast: String? = nil

    private struct UnifiedAssistantRow: Identifiable {
        let id: String
        let name: String
        let roleText: String
        let liveBot: LunaMausBot?
        let ledgerRecord: LunaWBBotRecord?
    }

    private var unifiedRows: [UnifiedAssistantRow] {
        var rows: [UnifiedAssistantRow] = []
        var matchedRecordIds = Set<String>()
        func norm(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }

        for bot in maus.bots {
            let bn = norm(bot.name)
            let matched = store.workbench.bots.first { rec in
                norm(rec.id) == norm(bot.id) || norm(rec.name) == bn || (!rec.aka.isEmpty && norm(rec.aka) == bn)
            }
            if let matched { matchedRecordIds.insert(matched.id) }
            let role = bot.roleSummary.isEmpty ? (matched?.role ?? "在线助手") : bot.roleSummary
            rows.append(UnifiedAssistantRow(id: "live-\(bot.id)", name: bot.name, roleText: role, liveBot: bot, ledgerRecord: matched))
        }
        for rec in store.workbench.bots where !matchedRecordIds.contains(rec.id) {
            rows.append(UnifiedAssistantRow(id: "rec-\(rec.id)", name: rec.name, roleText: [rec.scope, rec.role].filter { !$0.isEmpty }.joined(separator: " · "), liveBot: nil, ledgerRecord: rec))
        }
        return rows.filter { row in
            wbMatches(query, row.name, row.roleText, row.liveBot?.modelDisplayText ?? "")
        }
    }

    var body: some View {
        List {
            if let toast = feedbackToast, !toast.isEmpty {
                Section {
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(LunaColors.success)
                        Text(toast).font(.caption.weight(.medium)).foregroundStyle(LunaColors.primaryText)
                        Spacer()
                        Button { feedbackToast = nil } label: { Image(systemName: "xmark").font(.caption2).foregroundStyle(LunaColors.secondaryText) }.buttonStyle(.plain)
                    }
                }
            }
            Section("全部助手（\(unifiedRows.count) 位）") {
                if unifiedRows.isEmpty {
                    Text(maus.isConfigured ? "未找到匹配的助手" : "尚未连接电脑端，连接后可实时查看并切换每位助手的模型。").font(.caption).foregroundStyle(LunaColors.secondaryText)
                } else {
                    ForEach(unifiedRows) { row in
                        if let b = row.liveBot {
                            HStack(spacing: 10) {
                                LunaMausBotAvatar(bot: b, size: 34)
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 5) {
                                        Text(row.name).font(.subheadline.weight(.semibold))
                                        if maus.isPrimaryBot(b) {
                                            Text("主控").font(.system(size: 9, weight: .bold)).foregroundStyle(LunaColors.accent)
                                                .padding(.horizontal, 5).padding(.vertical, 1.5).background(LunaColors.accent.opacity(0.12), in: Capsule())
                                        }
                                    }
                                    Text("\(b.modelDisplayText) · \(row.roleText)").font(.caption2).foregroundStyle(LunaColors.secondaryText).lineLimit(1)
                                }
                                Spacer(minLength: 4)
                                Button("切模型") { quickModelBot = b }.buttonStyle(.bordered).controlSize(.mini)
                                Button("编辑") { editingLiveBot = b }.buttonStyle(.bordered).controlSize(.mini)
                            }.padding(.vertical, 2)
                        } else if let rec = row.ledgerRecord {
                            Button { editingRecord = rec } label: {
                                LunaWBLedgerRow(title: row.name, trailing: rec.status, trailingColor: rec.status == "运行中" ? .green : .secondary, subtitle: row.roleText)
                            }.buttonStyle(.plain)
                        }
                    }
                }
            }
        }
        .searchable(text: $query, prompt: "搜索助手名称、模型或职责").navigationTitle("助手团队矩阵")
        .refreshable { await maus.refreshBots(); await maus.refreshInstances() }
        .wbToolbar(moduleKey: "bots", moduleTitle: "助手团队矩阵", onAdd: { showCreateBot = true }, onAskAdvice: { showAsk = true }, onOpenAdvices: { showAdvices = true })
        .sheet(item: $quickModelBot) { target in
            LunaQuickModelPickerSheet(bot: target, onModelChanged: { feedbackToast = $0 }, onOpenFullEditor: { editingLiveBot = target })
        }
        .sheet(item: $editingLiveBot) { LunaMausBotModelEditorSheet(bot: $0) { feedbackToast = $0 } }
        .sheet(isPresented: $showCreateBot) { LunaMausCreateBotSheet { feedbackToast = $0 } }
        .sheet(item: $editingRecord) { makeBotEditor(store: store, item: $0) }
        .sheet(isPresented: $showAsk) { LunaWBAskAdviceSheet(moduleKey: "bots", moduleTitle: "助手团队矩阵", itemKey: "module", itemTitle: "全部助手团队分工与模型配置", sourcePath: "AGENTS.md", currentContent: maus.bots.map { "\($0.name): \($0.modelDisplayText)" }.joined(separator: "\n")) }
        .sheet(isPresented: $showAdvices) { LunaWBAdviceCenterSheet(moduleKey: "bots", title: "助手团队 AI 建议") }
    }
}

// MARK: - 2~7. 通用台账列表（设备 / MCP / 项目 / 话术 / 踩坑）

struct LunaWBDevicesView: View {
    @EnvironmentObject private var store: LunaStore
    var body: some View {
        LunaWBLedgerListView(
            title: "设备清单", searchPrompt: "搜索设备名称、角色或位置", moduleKey: "devices", adviceTitle: "全部设备清单",
            sourcePath: "devices.yaml", items: store.workbench.devices,
            filter: { wbMatches($1, $0.name, $0.role, $0.location) }, adviceSummary: { $0.map { "\($0.name): \($0.role)" }.joined(separator: "\n") },
            rowData: { ($0.name, $0.status, "\($0.type) · \($0.role) · \($0.location)", $0.notes) }
        ) { item in
            LunaWBGenericEditor(
                title: item == nil ? "新增设备" : "编辑设备", requiredKey: "name",
                fields: [.text("name", "设备名称", item?.name ?? ""), .text("type", "类型", item?.type ?? ""), .text("role", "定位/角色", item?.role ?? ""), .text("location", "位置", item?.location ?? ""), .text("os", "系统", item?.os ?? ""), .text("status", "状态", item?.status ?? "在线"), .multiline("notes", "备注", item?.notes ?? "")],
                onSave: { v in wbUpsert(LunaWBDevice(id: item?.id ?? "dev-\(UUID().uuidString.prefix(8))", name: v["name"], type: v["type"], role: v["role"], location: v["location"], os: v["os"], status: v["status"], notes: v["notes"], sourcePath: item?.sourcePath ?? "08-设备与服务/data/devices.yaml"), into: &store.workbench.devices) { store.saveWorkbench() } },
                onSync: { v in await store.syncWorkbenchChangeToWorkspace(category: "设备台账", itemTitle: v["name"], sourcePath: item?.sourcePath ?? "08-设备与服务/data/devices.yaml", updatedContent: "设备：\(v["name"])\n类型：\(v["type"])\n定位：\(v["role"])\n位置：\(v["location"])\n系统：\(v["os"])\n状态：\(v["status"])\n备注：\(v["notes"])") },
                onDelete: item == nil ? nil : { store.workbench.devices.removeAll { $0.id == item?.id }; store.saveWorkbench() }
            )
        }
    }
}

struct LunaWBMCPToolsView: View {
    @EnvironmentObject private var store: LunaStore
    var body: some View {
        LunaWBLedgerListView(
            title: "外部工具插件", searchPrompt: "搜索插件名称或用途", moduleKey: "mcp", adviceTitle: "全部外部工具插件",
            sourcePath: "mcphub.yaml", items: store.workbench.mcpTools,
            filter: { wbMatches($1, $0.displayName, $0.name, $0.purpose) }, adviceSummary: { $0.map { "\($0.name): \($0.purpose)" }.joined(separator: "\n") },
            rowData: { ($0.displayName.isEmpty ? $0.name : $0.displayName, $0.group, $0.purpose, "") }
        ) { item in
            LunaWBGenericEditor(
                title: item == nil ? "新增插件" : "编辑插件", requiredKey: "name",
                fields: [.text("name", "标识名", item?.name ?? "", nocap: true), .text("displayName", "显示名", item?.displayName ?? ""), .text("group", "分组", item?.group ?? ""), .text("transport", "传输方式", item?.transport ?? "http"), .multiline("purpose", "用途", item?.purpose ?? "")],
                onSave: { v in wbUpsert(LunaWBMCPTool(id: item?.id ?? "mcp-\(UUID().uuidString.prefix(8))", name: v["name"], displayName: v["displayName"], group: v["group"], groupCode: item?.groupCode ?? v["group"], transport: v["transport"], purpose: v["purpose"], sourcePath: item?.sourcePath ?? "mcphub.yaml"), into: &store.workbench.mcpTools) { store.saveWorkbench() } },
                onSync: { v in await store.syncWorkbenchChangeToWorkspace(category: "MCP 工具", itemTitle: v["displayName"].isEmpty ? v["name"] : v["displayName"], sourcePath: item?.sourcePath ?? "mcphub.yaml", updatedContent: "标识名：\(v["name"])\n显示名：\(v["displayName"])\n分组：\(v["group"])\n传输方式：\(v["transport"])\n用途：\(v["purpose"])") },
                onDelete: item == nil ? nil : { store.workbench.mcpTools.removeAll { $0.id == item?.id }; store.saveWorkbench() }
            )
        }
    }
}

struct LunaWBProjectsView: View {
    @EnvironmentObject private var store: LunaStore
    var body: some View {
        LunaWBLedgerListView(
            title: "项目配置", searchPrompt: "搜索项目", moduleKey: "projects", adviceTitle: "全部项目配置",
            sourcePath: "projects.yaml", items: store.workbench.projects,
            filter: { wbMatches($1, $0.name, $0.goal) }, adviceSummary: { $0.map(\.name).joined(separator: ", ") },
            rowData: { ($0.name, $0.status, $0.goal, "") }
        ) { item in
            LunaWBGenericEditor(
                title: item == nil ? "新增项目" : "编辑项目", requiredKey: "name",
                fields: [.text("name", "项目名", item?.name ?? ""), .multiline("goal", "目标", item?.goal ?? ""), .text("repoPath", "代码路径", item?.repoPath ?? "", nocap: true), .text("defaultAgent", "默认负责人", item?.defaultAgent ?? ""), .text("status", "状态", item?.status ?? "进行中"), .multiline("notes", "备注", item?.notes ?? "")],
                onSave: { v in wbUpsert(LunaWBProject(id: item?.id ?? "prj-\(UUID().uuidString.prefix(8))", name: v["name"], goal: v["goal"], repoPath: v["repoPath"], defaultAgent: v["defaultAgent"], status: v["status"], notes: v["notes"]), into: &store.workbench.projects) { store.saveWorkbench() } },
                onSync: { v in await store.syncWorkbenchChangeToWorkspace(category: "项目配置", itemTitle: v["name"], sourcePath: "06-项目/", updatedContent: "项目名：\(v["name"])\n目标：\(v["goal"])\n代码路径：\(v["repoPath"])\n默认负责人：\(v["defaultAgent"])\n状态：\(v["status"])\n备注：\(v["notes"])") },
                onDelete: item == nil ? nil : { store.workbench.projects.removeAll { $0.id == item?.id }; store.saveWorkbench() }
            )
        }
    }
}

struct LunaWBPhrasesView: View {
    @EnvironmentObject private var store: LunaStore
    var body: some View {
        LunaWBLedgerListView(
            title: "常用话术", searchPrompt: "搜索话术", moduleKey: "phrases", adviceTitle: "全部常用话术",
            sourcePath: "phrases.yaml", items: store.workbench.phrases,
            filter: { wbMatches($1, $0.trigger, $0.instruction) }, adviceSummary: { $0.map(\.trigger).joined(separator: ", ") },
            rowData: { ($0.trigger, $0.category, $0.instruction, "") }
        ) { item in
            LunaWBGenericEditor(
                title: item == nil ? "新增话术" : "编辑话术", requiredKey: "trigger",
                fields: [.text("trigger", "触发口令", item?.trigger ?? ""), .text("category", "分类", item?.category ?? "日常"), .text("defaultAgent", "默认助手", item?.defaultAgent ?? ""), .editor("instruction", "执行指令", item?.instruction ?? "", height: 120)],
                onSave: { v in wbUpsert(LunaWBPhrase(id: item?.id ?? "ph-\(UUID().uuidString.prefix(8))", trigger: v["trigger"], instruction: v["instruction"], category: v["category"], defaultAgent: v["defaultAgent"], sourcePath: item?.sourcePath ?? "AGENTS.md"), into: &store.workbench.phrases) { store.saveWorkbench() } },
                onSync: { v in await store.syncWorkbenchChangeToWorkspace(category: "常用话术", itemTitle: v["trigger"], sourcePath: item?.sourcePath ?? "AGENTS.md", updatedContent: "触发口令：\(v["trigger"])\n分类：\(v["category"])\n默认助手：\(v["defaultAgent"])\n执行指令：\n\(v["instruction"])") },
                onDelete: item == nil ? nil : { store.workbench.phrases.removeAll { $0.id == item?.id }; store.saveWorkbench() }
            )
        }
    }
}

struct LunaWBGotchasView: View {
    @EnvironmentObject private var store: LunaStore
    var body: some View {
        LunaWBLedgerListView(
            title: "踩坑经验", searchPrompt: "搜索踩坑经验", moduleKey: "gotchas", adviceTitle: "全部踩坑经验",
            sourcePath: "gotchas.md", items: store.workbench.gotchas,
            filter: { wbMatches($1, $0.title, $0.detail) }, adviceSummary: { $0.map(\.title).joined(separator: ", ") },
            rowData: { ($0.title, $0.category, $0.detail, "") }
        ) { item in
            LunaWBGenericEditor(
                title: item == nil ? "新增踩坑经验" : "编辑踩坑经验", requiredKey: "title",
                fields: [.text("category", "分类", item?.category ?? "通用"), .text("title", "标题", item?.title ?? ""), .editor("detail", "详情", item?.detail ?? "", height: 140)],
                onSave: { v in wbUpsert(LunaWBGotcha(id: item?.id ?? "gt-\(UUID().uuidString.prefix(8))", category: v["category"], title: v["title"], detail: v["detail"], sourcePath: item?.sourcePath ?? "00-index/brain/gotchas.md"), into: &store.workbench.gotchas) { store.saveWorkbench() } },
                onSync: { v in await store.syncWorkbenchChangeToWorkspace(category: "踩坑经验", itemTitle: v["title"], sourcePath: item?.sourcePath ?? "00-index/brain/gotchas.md", updatedContent: "分类：\(v["category"])\n标题：\(v["title"])\n详情：\n\(v["detail"])") },
                onDelete: item == nil ? nil : { store.workbench.gotchas.removeAll { $0.id == item?.id }; store.saveWorkbench() }
            )
        }
    }
}

// MARK: - 8. 脑笔记与词典 / 安全红线与机器人

struct LunaWBBrainAndGlossaryView: View {
    @EnvironmentObject private var store: LunaStore
    @State private var query = ""; @State private var addingNote = false; @State private var editingNote: LunaWBBrainNote?
    @State private var addingTerm = false; @State private var editingTerm: LunaWBGlossaryTerm?; @State private var showAsk = false; @State private var showAdvices = false
    var body: some View {
        let notes = store.workbench.brainNotes.filter { wbMatches(query, $0.title, $0.summary) }
        let terms = store.workbench.glossary.filter { wbMatches(query, $0.name, $0.means) }
        List {
            Section("脑笔记（\(notes.count)）") {
                ForEach(notes) { n in Button { editingNote = n } label: { LunaWBLedgerRow(title: n.title, trailing: n.section, subtitle: n.summary) }.buttonStyle(.plain) }
            }
            Section("常用词典（\(terms.count)）") {
                Button { addingTerm = true } label: { Label("新增词典条目", systemImage: "plus") }.font(.caption)
                ForEach(terms) { t in Button { editingTerm = t } label: { LunaWBLedgerRow(title: t.name, subtitle: t.means) }.buttonStyle(.plain) }
            }
        }
        .searchable(text: $query, prompt: "搜索脑笔记或词典").navigationTitle("脑笔记与词典")
        .wbToolbar(moduleKey: "brain", moduleTitle: "脑笔记与词典", onAdd: { addingNote = true }, onAskAdvice: { showAsk = true }, onOpenAdvices: { showAdvices = true })
        .sheet(isPresented: $addingNote) { brainEditor(nil) }.sheet(item: $editingNote) { brainEditor($0) }
        .sheet(isPresented: $addingTerm) { makeGlossaryEditor(store: store, item: nil) }.sheet(item: $editingTerm) { makeGlossaryEditor(store: store, item: $0) }
        .sheet(isPresented: $showAsk) { LunaWBAskAdviceSheet(moduleKey: "brain", moduleTitle: "脑笔记与词典", itemKey: "module", itemTitle: "脑笔记与词典", sourcePath: "brain/", currentContent: notes.map(\.title).joined(separator: ", ")) }
        .sheet(isPresented: $showAdvices) { LunaWBAdviceCenterSheet(moduleKey: "brain", title: "脑笔记 AI 建议") }
    }
    private func brainEditor(_ item: LunaWBBrainNote?) -> some View {
        LunaWBGenericEditor(
            title: item == nil ? "新增脑笔记" : "编辑脑笔记", requiredKey: "title",
            fields: [.text("section", "分区", item?.section ?? "决策"), .text("title", "标题", item?.title ?? ""), .text("summary", "摘要", item?.summary ?? ""), .editor("content", "正文", item?.content ?? "", height: 140)],
            onSave: { v in wbUpsert(LunaWBBrainNote(id: item?.id ?? "bn-\(UUID().uuidString.prefix(8))", section: v["section"], title: v["title"], summary: v["summary"], content: v["content"], updatedAt: "", sourcePath: item?.sourcePath ?? "00-index/brain/"), into: &store.workbench.brainNotes) { store.saveWorkbench() } },
            onSync: { v in await store.syncWorkbenchChangeToWorkspace(category: "脑笔记", itemTitle: v["title"], sourcePath: item?.sourcePath ?? "00-index/brain/", updatedContent: "分区：\(v["section"])\n标题：\(v["title"])\n摘要：\(v["summary"])\n正文：\n\(v["content"])") },
            onDelete: item == nil ? nil : { store.workbench.brainNotes.removeAll { $0.id == item?.id }; store.saveWorkbench() }
        )
    }
}

struct LunaWBSafetyAndBotsView: View {
    @EnvironmentObject private var store: LunaStore
    @State private var query = ""; @State private var addingRule = false; @State private var editingRule: LunaWBSafetyRule?
    @State private var addingBot = false; @State private var editingBot: LunaWBBotRecord?; @State private var showAsk = false; @State private var showAdvices = false
    var body: some View {
        let rules = store.workbench.safetyRules.filter { wbMatches(query, $0.title, $0.summary) }
        let bots = store.workbench.bots.filter { wbMatches(query, $0.name, $0.role) }
        List {
            Section("安全与审批红线（\(rules.count)）") {
                ForEach(rules) { r in Button { editingRule = r } label: { LunaWBLedgerRow(title: r.title, trailing: r.badge, trailingColor: .orange, subtitle: r.summary) }.buttonStyle(.plain) }
            }
            Section("机器人清单（\(bots.count)）") {
                Button { addingBot = true } label: { Label("新增机器人记录", systemImage: "plus") }.font(.caption)
                ForEach(bots) { b in Button { editingBot = b } label: { LunaWBLedgerRow(title: b.name, trailing: b.status, subtitle: "\(b.scope) · \(b.role)") }.buttonStyle(.plain) }
            }
        }
        .searchable(text: $query, prompt: "搜索红线或机器人").navigationTitle("安全与机器人")
        .wbToolbar(moduleKey: "safety", moduleTitle: "安全与机器人", onAdd: { addingRule = true }, onAskAdvice: { showAsk = true }, onOpenAdvices: { showAdvices = true })
        .sheet(isPresented: $addingRule) { safetyEditor(nil) }.sheet(item: $editingRule) { safetyEditor($0) }
        .sheet(isPresented: $addingBot) { makeBotEditor(store: store, item: nil) }.sheet(item: $editingBot) { makeBotEditor(store: store, item: $0) }
        .sheet(isPresented: $showAsk) { LunaWBAskAdviceSheet(moduleKey: "safety", moduleTitle: "安全与机器人", itemKey: "module", itemTitle: "安全红线与机器人", sourcePath: "AGENTS.md", currentContent: rules.map(\.title).joined(separator: ", ")) }
        .sheet(isPresented: $showAdvices) { LunaWBAdviceCenterSheet(moduleKey: "safety", title: "安全与机器人 AI 建议") }
    }
    private func safetyEditor(_ item: LunaWBSafetyRule?) -> some View {
        LunaWBGenericEditor(
            title: item == nil ? "新增安全红线" : "编辑安全红线", requiredKey: "title",
            fields: [.text("category", "分类", item?.category ?? "红线"), .text("title", "标题", item?.title ?? ""), .text("badge", "标签", item?.badge ?? "必守"), .text("summary", "摘要", item?.summary ?? ""), .editor("details", "细则", item?.details ?? "", height: 120)],
            onSave: { v in wbUpsert(LunaWBSafetyRule(id: item?.id ?? "sr-\(UUID().uuidString.prefix(8))", category: v["category"], title: v["title"], badge: v["badge"], level: item?.level ?? "high", summary: v["summary"], details: v["details"], sourcePath: item?.sourcePath ?? "AGENTS.md"), into: &store.workbench.safetyRules) { store.saveWorkbench() } },
            onSync: { v in await store.syncWorkbenchChangeToWorkspace(category: "安全红线", itemTitle: v["title"], sourcePath: item?.sourcePath ?? "AGENTS.md", updatedContent: "分类：\(v["category"])\n标题：\(v["title"])\n标签：\(v["badge"])\n摘要：\(v["summary"])\n细则：\n\(v["details"])") },
            onDelete: item == nil ? nil : { store.workbench.safetyRules.removeAll { $0.id == item?.id }; store.saveWorkbench() }
        )
    }
}

// MARK: - 9. AI 技能库 & Bot 规范

struct LunaWBSkillsView: View {
    @EnvironmentObject private var store: LunaStore
    @State private var query = ""; @State private var editing: LunaWBSkill?; @State private var adding = false
    @State private var showAsk = false; @State private var showAdvices = false
    @State private var pendingToggle: (name: String, enabled: Bool, sourcePath: String)? = nil
    var body: some View {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let list = store.workbench.skills.filter { wbMatches(q, $0.name, $0.description, $0.sourcePath) }
        List {
            if let p = pendingToggle {
                LunaWBToggleWritebackSection(message: "已将「\(p.name)」设为\(p.enabled ? "启用" : "停用")", buttonLabel: "写回真值") {
                    await store.syncWorkbenchChangeToWorkspace(category: "AI 技能开关", itemTitle: p.name, sourcePath: p.sourcePath.isEmpty ? ".agents/skills/\(p.name)/SKILL.md" : p.sourcePath, updatedContent: "技能：\(p.name)\n目标状态：\(p.enabled ? "启用" : "停用")")
                    pendingToggle = nil
                }
            }
            if list.isEmpty { LunaWBEmptyRefreshSection(icon: "wand.and.stars", title: q.isEmpty ? "暂未同步到 AI 技能列表" : "未找到匹配的技能", buttonTitle: q.isEmpty ? "立即刷新技能库" : nil) }
            ForEach(list) { sk in
                HStack(spacing: 10) {
                    Button { editing = sk } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(sk.name).font(.subheadline.weight(.semibold)).foregroundStyle(LunaColors.primaryText)
                            if !sk.description.isEmpty { Text(sk.description).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
                            if !sk.sourcePath.isEmpty { Text(sk.sourcePath).font(.system(size: 10.5, design: .monospaced)).foregroundStyle(LunaColors.secondaryText.opacity(0.85)).lineLimit(1).truncationMode(.middle) }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }.buttonStyle(.plain)
                    Toggle("", isOn: Binding(get: { sk.enabled }, set: { nextVal in
                        if let idx = store.workbench.skills.firstIndex(where: { $0.id == sk.id }) { store.workbench.skills[idx].enabled = nextVal; store.saveWorkbench(); pendingToggle = (sk.name, nextVal, sk.sourcePath) }
                    })).labelsHidden()
                }
            }
        }
        .refreshable { _ = await store.fetchWorkbenchSnapshotFromServer(force: true) }
        .searchable(text: $query, prompt: "搜索 AI 技能").navigationTitle("AI 技能库（\(store.workbench.skills.count)）")
        .wbToolbar(moduleKey: "skills", moduleTitle: "AI 技能", onAdd: { adding = true }, onAskAdvice: { showAsk = true }, onOpenAdvices: { showAdvices = true })
        .sheet(isPresented: $adding) { skillEditor(nil) }.sheet(item: $editing) { skillEditor($0) }
        .sheet(isPresented: $showAsk) { LunaWBAskAdviceSheet(moduleKey: "skills", moduleTitle: "AI 技能", itemKey: "module", itemTitle: "全部 AI 技能", sourcePath: "skills/", currentContent: list.map(\.name).joined(separator: ", ")) }
        .sheet(isPresented: $showAdvices) { LunaWBAdviceCenterSheet(moduleKey: "skills", title: "AI 技能建议") }
    }
    private func skillEditor(_ item: LunaWBSkill?) -> some View {
        LunaWBGenericEditor(
            title: item == nil ? "新增技能" : "编辑技能", requiredKey: "name",
            fields: [.text("name", "技能名", item?.name ?? ""), .toggle("enabled", "启用", item?.enabled ?? true), .multiline("desc", "说明", item?.description ?? ""), .editor("preview", "内容", item?.preview ?? "", height: 120)],
            onSave: { v in wbUpsert(LunaWBSkill(id: item?.id ?? "sk-\(UUID().uuidString.prefix(8))", name: v["name"], description: v["desc"], preview: v["preview"], sourcePath: item?.sourcePath ?? ".agents/skills/\(v["name"])/SKILL.md", enabled: v.flag("enabled")), into: &store.workbench.skills) { store.saveWorkbench() } },
            onSync: { v in await store.syncWorkbenchChangeToWorkspace(category: "AI 技能", itemTitle: v["name"], sourcePath: item?.sourcePath ?? ".agents/skills/\(v["name"])/SKILL.md", updatedContent: "技能名：\(v["name"])\n状态：\(v.flag("enabled") ? "启用" : "停用")\n说明：\(v["desc"])\n内容：\n\(v["preview"])") },
            onDelete: item == nil ? nil : { store.workbench.skills.removeAll { $0.id == item?.id }; store.saveWorkbench() }
        )
    }
}

struct LunaWBAgentRulesView: View {
    @EnvironmentObject private var store: LunaStore
    @State private var query = ""; @State private var editing: LunaWBAgentRule?; @State private var adding = false
    @State private var showAsk = false; @State private var showAdvices = false
    @State private var pendingToggle: (title: String, enabled: Bool, sourcePath: String)? = nil
    var body: some View {
        let list = store.workbench.agentRules.filter { wbMatches(query, $0.title, $0.summary) }
        List {
            if let p = pendingToggle {
                LunaWBToggleWritebackSection(message: "已将「\(p.title)」设为\(p.enabled ? "生效" : "停用")", buttonLabel: "同步到电脑端") {
                    await store.syncWorkbenchChangeToWorkspace(category: "Bot 规范开关", itemTitle: p.title, sourcePath: p.sourcePath.isEmpty ? "AGENTS.md" : p.sourcePath, updatedContent: "规范：\(p.title)\n目标状态：\(p.enabled ? "生效" : "停用")")
                    pendingToggle = nil
                }
            }
            ForEach(list) { r in
                HStack(spacing: 10) {
                    Button { editing = r } label: { LunaWBLedgerRow(title: r.title, subtitle: r.summary).frame(maxWidth: .infinity, alignment: .leading) }.buttonStyle(.plain)
                    Toggle("", isOn: Binding(get: { r.enabled }, set: { nextVal in
                        if let idx = store.workbench.agentRules.firstIndex(where: { $0.id == r.id }) { store.workbench.agentRules[idx].enabled = nextVal; store.saveWorkbench(); pendingToggle = (r.title, nextVal, r.sourcePath) }
                    })).labelsHidden()
                }
            }
        }
        .searchable(text: $query, prompt: "搜索 Bot 规范").navigationTitle("Bot 规范")
        .wbToolbar(moduleKey: "rules", moduleTitle: "Bot 规范", onAdd: { adding = true }, onAskAdvice: { showAsk = true }, onOpenAdvices: { showAdvices = true })
        .sheet(isPresented: $adding) { ruleEditor(nil) }.sheet(item: $editing) { ruleEditor($0) }
        .sheet(isPresented: $showAsk) { LunaWBAskAdviceSheet(moduleKey: "rules", moduleTitle: "Bot 规范", itemKey: "module", itemTitle: "全部 Bot 规范", sourcePath: "AGENTS.md", currentContent: list.map(\.title).joined(separator: ", ")) }
        .sheet(isPresented: $showAdvices) { LunaWBAdviceCenterSheet(moduleKey: "rules", title: "Bot 规范 AI 建议") }
    }
    private func ruleEditor(_ item: LunaWBAgentRule?) -> some View {
        LunaWBGenericEditor(
            title: item == nil ? "新增规范" : "编辑规范", requiredKey: "title",
            fields: [.text("title", "标题", item?.title ?? ""), .toggle("enabled", "生效", item?.enabled ?? true), .text("summary", "摘要", item?.summary ?? ""), .editor("content", "正文", item?.content ?? "", height: 140)],
            onSave: { v in wbUpsert(LunaWBAgentRule(id: item?.id ?? "rl-\(UUID().uuidString.prefix(8))", title: v["title"], summary: v["summary"], content: v["content"], sourcePath: item?.sourcePath ?? "AGENTS.md", enabled: v.flag("enabled")), into: &store.workbench.agentRules) { store.saveWorkbench() } },
            onSync: { v in await store.syncWorkbenchChangeToWorkspace(category: "Bot 规范", itemTitle: v["title"], sourcePath: item?.sourcePath ?? "AGENTS.md", updatedContent: "标题：\(v["title"])\n状态：\(v.flag("enabled") ? "生效" : "停用")\n摘要：\(v["summary"])\n正文：\n\(v["content"])") },
            onDelete: item == nil ? nil : { store.workbench.agentRules.removeAll { $0.id == item?.id }; store.saveWorkbench() }
        )
    }
}

// MARK: - 10. 自定义板块 / 核心配置文件 / 自动化流程

struct LunaWBCustomSectionView: View {
    @EnvironmentObject private var store: LunaStore; @Environment(\.dismiss) private var dismiss
    let sectionId: String
    @State private var adding = false; @State private var editing: LunaWBCustomEntry?
    private var sectionIndex: Int? { store.workbench.customSections.firstIndex { $0.id == sectionId } }
    private var section: LunaWBCustomSection? { sectionIndex.map { store.workbench.customSections[$0] } }
    var body: some View {
        List {
            if let sec = section {
                ForEach(sec.items) { e in Button { editing = e } label: { LunaWBLedgerRow(title: e.title, trailing: e.tag, subtitle: e.content) }.buttonStyle(.plain) }
                Section { Button("删除整个板块", role: .destructive) { store.workbench.customSections.removeAll { $0.id == sectionId }; store.saveWorkbench(); dismiss() } }
            }
        }
        .navigationTitle(section?.title ?? "自定义板块")
        .toolbar { ToolbarItem(placement: .topBarTrailing) { Button { adding = true } label: { Image(systemName: "plus") } } }
        .sheet(isPresented: $adding) { entrySheet(nil) }.sheet(item: $editing) { entrySheet($0) }
    }
    private func entrySheet(_ existing: LunaWBCustomEntry?) -> some View {
        LunaWBGenericEditor(
            title: existing == nil ? "新增条目" : "编辑条目", requiredKey: "title",
            fields: [.text("title", "标题", existing?.title ?? ""), .text("tag", "标签", existing?.tag ?? ""), .editor("content", "内容", existing?.content ?? "")],
            onSave: { v in
                guard let idx = sectionIndex else { return }
                wbUpsert(LunaWBCustomEntry(id: existing?.id ?? "ce-\(UUID().uuidString.prefix(8))", title: v["title"], content: v["content"], tag: v["tag"], updatedAt: ""), into: &store.workbench.customSections[idx].items) { store.saveWorkbench() }
            },
            onDelete: existing == nil ? nil : {
                guard let idx = sectionIndex else { return }
                store.workbench.customSections[idx].items.removeAll { $0.id == existing?.id }; store.saveWorkbench()
            }
        )
    }
}

struct LunaWBConfigFilesView: View {
    @EnvironmentObject private var store: LunaStore; @State private var query = ""
    private var resolvedFiles: [LunaWBConfigFile] {
        if !store.workbench.configFiles.isEmpty { return store.workbench.configFiles }
        var seen = Set<String>(); var derived: [LunaWBConfigFile] = []
        func add(_ path: String, _ title: String, _ layer: String, _ summary: String) {
            let p = path.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !p.isEmpty, seen.insert(p).inserted else { return }
            derived.append(.init(id: p, title: title.isEmpty ? (p as NSString).lastPathComponent : title, path: p, category: layer, layer: layer, summary: summary, exists: true))
        }
        let w = store.workbench
        if let pol = w.modelPolicy, !pol.canonicalYaml.isEmpty { add(pol.canonicalYaml, "模型主配置", "运行层", "统一模型路由与供应真值") }
        w.agentRules.forEach { add($0.sourcePath, $0.title, "边界层", $0.summary) }
        w.safetyRules.forEach { add($0.sourcePath, $0.title, "边界层", $0.summary) }
        w.devices.forEach { add($0.sourcePath, "设备台账", "边界层", $0.role) }
        w.providerChannels.forEach { add($0.sourcePath, $0.name, "运行层", $0.purpose) }
        w.skills.forEach { add($0.sourcePath, $0.name, "能力层", $0.description) }
        return derived
    }
    var body: some View {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let list = resolvedFiles.filter { wbMatches(q, $0.title, $0.path, $0.category, $0.layer, $0.summary) }
        List {
            if list.isEmpty { LunaWBEmptyRefreshSection(icon: "doc.badge.gearshape", title: q.isEmpty ? "暂未同步到核心配置文件清单" : "未找到匹配的配置文件", buttonTitle: q.isEmpty ? "立即刷新配置清单" : nil) }
            ForEach(list) { cf in
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Image(systemName: cf.exists ? "doc.text.fill" : "exclamationmark.triangle.fill").font(.caption).foregroundStyle(cf.exists ? LunaColors.accent : LunaColors.warning)
                        Text(cf.title).font(.subheadline.weight(.semibold)).foregroundStyle(LunaColors.primaryText).lineLimit(1); Spacer()
                        let tag = !cf.layer.isEmpty ? cf.layer : cf.category
                        if !tag.isEmpty { Text(tag).font(.caption2.weight(.semibold)).foregroundStyle(LunaColors.accent).padding(.horizontal, 7).padding(.vertical, 2).background(LunaColors.accent.opacity(0.12), in: Capsule()) }
                    }
                    if !cf.path.isEmpty { Text(cf.path).font(.system(size: 11, design: .monospaced)).foregroundStyle(LunaColors.secondaryText).lineLimit(2).truncationMode(.middle) }
                    if !cf.summary.isEmpty { Text(cf.summary).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
                }.padding(.vertical, 2)
            }
        }
        .refreshable { _ = await store.fetchWorkbenchSnapshotFromServer(force: true) }
        .searchable(text: $query, prompt: "搜索配置文件名称或路径").navigationTitle("核心配置文件（\(resolvedFiles.count)）")
    }
}

struct LunaWBAutomationsView: View {
    private enum StatusFilter: String, CaseIterable, Identifiable { case all = "全部", running = "运行中", stopped = "已停用"; var id: String { rawValue } }
    @EnvironmentObject private var store: LunaStore; @State private var query = ""; @State private var statusFilter: StatusFilter = .all
    private var allItems: [LunaWBAutomation] { store.workbench.automations }
    private var runningCount: Int { allItems.filter(\.isRunning).count }
    private var filteredItems: [LunaWBAutomation] {
        allItems.filter {
            (statusFilter == .all || (statusFilter == .running ? $0.isRunning : !$0.isRunning))
                && wbMatches(query, $0.name, $0.schedule, $0.statusDisplayText, $0.status, $0.summary, $0.category, $0.sourcePath)
        }
    }
    var body: some View {
        List {
            Section {
                NavigationLink { LunaSystemModelTiersView() } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "sparkles.rectangle.stack").foregroundStyle(LunaColors.accent)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("自动跟随系统 AI 梯队").font(.subheadline.weight(.semibold)).foregroundStyle(LunaColors.primaryText)
                            Text("当前主力：\(LunaSystemModelTiersStore.shared.primaryPreviewText) · 繁忙自动顺延二/三梯队，无需单独配置")
                                .font(.caption2).foregroundStyle(LunaColors.secondaryText).lineLimit(1)
                        }
                    }
                }
            }
            if !allItems.isEmpty {
                Section {
                    HStack(spacing: 10) {
                        statChip("总计", "\(allItems.count)", LunaColors.accent)
                        statChip("运行中", "\(runningCount)", LunaColors.success)
                        statChip("已停用", "\(allItems.count - runningCount)", LunaColors.secondaryText)
                    }.listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
                    Picker("状态筛选", selection: $statusFilter) { ForEach(StatusFilter.allCases) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented)
                }
            }
            if filteredItems.isEmpty {
                LunaWBEmptyRefreshSection(icon: "clock.arrow.2.circlepath", title: allItems.isEmpty ? "暂未同步到自动化流程清单" : "当前筛选下暂无匹配的自动化任务",
                                          subtitle: allItems.isEmpty ? "连接主控端并刷新工作台快照后，将自动展示各定时任务的名称、周期、状态与简介。" : "可尝试切换状态筛选或清除搜索关键词。",
                                          buttonTitle: allItems.isEmpty ? "立即刷新自动化清单" : nil)
            } else {
                Section("任务清单（\(filteredItems.count)）") {
                    ForEach(filteredItems) { item in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Image(systemName: item.isRunning ? "checkmark.circle.fill" : "pause.circle.fill").font(.caption).foregroundStyle(item.isRunning ? LunaColors.success : LunaColors.secondaryText)
                                Text(item.name).font(.subheadline.weight(.semibold)).foregroundStyle(LunaColors.primaryText).lineLimit(2); Spacer(minLength: 4)
                                Text(item.statusDisplayText).font(.caption2.weight(.semibold)).foregroundStyle(item.isRunning ? LunaColors.success : LunaColors.secondaryText)
                                    .padding(.horizontal, 8).padding(.vertical, 3).background((item.isRunning ? LunaColors.success : LunaColors.secondaryText).opacity(0.12), in: Capsule())
                            }
                            HStack(spacing: 8) {
                                if !item.schedule.isEmpty {
                                    Label(item.schedule, systemImage: "clock").font(.caption.monospaced()).foregroundStyle(LunaColors.accent)
                                        .padding(.horizontal, 7).padding(.vertical, 3).background(LunaColors.accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                                }
                                if !item.category.isEmpty {
                                    Text(item.category).font(.caption2.weight(.medium)).foregroundStyle(LunaColors.secondaryText)
                                        .padding(.horizontal, 7).padding(.vertical, 3).background(LunaColors.secondaryBackground, in: Capsule())
                                }
                            }
                            if !item.summary.isEmpty { Text(item.summary).font(.caption).foregroundStyle(LunaColors.secondaryText).fixedSize(horizontal: false, vertical: true) }
                            if !item.sourcePath.isEmpty || !item.lastRunAt.isEmpty {
                                HStack(spacing: 8) {
                                    if !item.sourcePath.isEmpty { Text(item.sourcePath).font(.system(size: 10, design: .monospaced)).foregroundStyle(LunaColors.tertiaryText).lineLimit(1).truncationMode(.middle) }
                                    Spacer(minLength: 4)
                                    if !item.lastRunAt.isEmpty { Text("最近：\(LunaTokenFormatter.localDateTimeDisplay(from: item.lastRunAt))").font(.system(size: 10)).foregroundStyle(LunaColors.tertiaryText).lineLimit(1) }
                                }
                            }
                        }.padding(.vertical, 3)
                    }
                }
            }
        }
        .refreshable { _ = await store.fetchWorkbenchSnapshotFromServer(force: true) }
        .searchable(text: $query, prompt: "搜索自动化名称、周期或简介").navigationTitle("自动化流程（\(allItems.count)）")
    }
    private func statChip(_ title: String, _ value: String, _ tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption2).foregroundStyle(LunaColors.secondaryText)
            Text(value).font(.subheadline.weight(.bold).monospacedDigit()).foregroundStyle(tint)
        }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 10).padding(.vertical, 7)
        .background(LunaColors.secondaryBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}
