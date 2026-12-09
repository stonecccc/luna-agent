import Foundation
import Observation
import SwiftUI

// MARK: - 系统模型梯队模型 & Store

public struct LunaSystemModelOption: Identifiable, Codable, Hashable, Sendable {
    public var id: String { ref }
    public let ref, provider, providerName, model, sourceTypeLabel, sourceName: String
    public let providerTier: String?; public let sourceType: LunaModelSourceType

    public init(ref: String, provider: String, providerName: String, model: String, providerTier: String? = nil, sourceType: LunaModelSourceType? = nil, sourceTypeLabel: String? = nil, sourceName: String? = nil) {
        self.ref = ref; self.provider = provider; self.providerName = providerName; self.model = model; self.providerTier = providerTier
        let rt = sourceType ?? LunaModelSourceType.infer(provider: provider, providerName: providerName)
        self.sourceType = rt
        let cl = (sourceTypeLabel ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        self.sourceTypeLabel = cl.isEmpty ? rt.displayLabel : cl
        let rn = (sourceName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        self.sourceName = LunaModelSourceType.cleanSourceName(rn.isEmpty ? providerName : rn, fallbackProvider: provider)
    }

    enum CodingKeys: String, CodingKey { case ref, provider, providerName, model, providerTier, sourceType, sourceTypeLabel, sourceName }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func str(_ k: CodingKeys) -> String { (try? c.decodeIfPresent(String.self, forKey: k))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }
        let dRef = str(.ref), dProv = str(.provider), dModel = str(.model), dProvName = str(.providerName), dTier = str(.providerTier), dType = str(.sourceType), dLabel = str(.sourceTypeLabel), dSrc = str(.sourceName)
        let resolvedRef = !dRef.isEmpty ? dRef : ((!dProv.isEmpty && !dModel.isEmpty) ? "\(dProv)/\(dModel)" : dModel)
        let parts = resolvedRef.split(separator: "/", maxSplits: 1).map(String.init)
        let fp = !dProv.isEmpty ? dProv : (parts.count == 2 ? parts[0] : "")
        let fm = !dModel.isEmpty ? dModel : (parts.count == 2 ? parts[1] : resolvedRef)
        let fpn = !dProvName.isEmpty ? dProvName : (fp.isEmpty ? "默认来源" : fp)
        let inferred = LunaModelSourceType.infer(rawSourceType: dType.isEmpty ? nil : dType, provider: fp, providerName: dSrc.isEmpty ? fpn : dSrc)
        self.ref = resolvedRef; self.provider = fp; self.model = fm; self.providerName = fpn
        self.providerTier = dTier.isEmpty ? nil : dTier; self.sourceType = inferred
        self.sourceTypeLabel = dLabel.isEmpty ? inferred.displayLabel : dLabel
        self.sourceName = LunaModelSourceType.cleanSourceName(dSrc.isEmpty ? fpn : dSrc, fallbackProvider: fp)
    }

    public var compactTitle: String { model.isEmpty ? ref : model }
    public var displayLine: String { "\(sourceTypeLabel) · \(sourceName) · \(compactTitle)" }
    public var sourceSubtitle: String { "\(sourceTypeLabel) · \(sourceName)" }

    public static func fallbackOption(for ref: String) -> LunaSystemModelOption {
        let t = ref.trimmingCharacters(in: .whitespacesAndNewlines), parts = t.split(separator: "/", maxSplits: 1).map(String.init)
        let prov = parts.count == 2 ? parts[0] : "", model = parts.count == 2 ? parts[1] : t
        let inf = LunaModelSourceType.infer(provider: prov, providerName: prov)
        let name = prov.isEmpty ? "当前已配置" : LunaModelSourceType.cleanSourceName(prov, fallbackProvider: prov)
        return .init(ref: t, provider: prov, providerName: name, model: model.isEmpty ? t : model, sourceType: inf, sourceTypeLabel: inf.displayLabel, sourceName: name)
    }
}

private struct SystemModelTiersResponseDTO: Decodable, Sendable {
    let ok, automationFollowsPrimary: Bool?; let primary, tier2, fallback, updatedAt, error, message: String?; let availableModels: [LunaSystemModelOption]?
}

@MainActor
@Observable
public final class LunaSystemModelTiersStore {
    public static let shared = LunaSystemModelTiersStore()
    private static let cacheDefaultsKey = "luna.systemModelTiers.cache.v1"

    public private(set) var primary = ""; public private(set) var tier2 = ""; public private(set) var fallback = ""
    public private(set) var automationFollowsPrimary = true; public private(set) var updatedAt: String? = nil
    public private(set) var availableModels: [LunaSystemModelOption] = []
    public private(set) var isLoading = false; public private(set) var isSaving = false
    public private(set) var lastLoadedAt: Date? = nil; public private(set) var lastError: String? = nil

    private struct CachedTiersSnapshot: Codable { let primary, tier2, fallback: String; let automationFollowsPrimary: Bool; let updatedAt: String?; let availableModels: [LunaSystemModelOption] }

    private init() {
        if let d = UserDefaults.standard.data(forKey: Self.cacheDefaultsKey), let s = try? LunaJSON.decoder.decode(CachedTiersSnapshot.self, from: d) {
            primary = s.primary; tier2 = s.tier2; fallback = s.fallback; automationFollowsPrimary = s.automationFollowsPrimary; updatedAt = s.updatedAt; availableModels = Self.filterActive(s.availableModels)
        }
    }

    private static func filterActive(_ models: [LunaSystemModelOption]) -> [LunaSystemModelOption] {
        models.filter { !$0.ref.isEmpty && !LunaDeprecatedProviderFilter.isDeprecated(id: $0.provider, label: $0.sourceName, provider: $0.providerName, ref: $0.ref) }
    }
    private func saveCache() {
        if let d = try? LunaJSON.encoder.encode(CachedTiersSnapshot(primary: primary, tier2: tier2, fallback: fallback, automationFollowsPrimary: automationFollowsPrimary, updatedAt: updatedAt, availableModels: availableModels)) {
            UserDefaults.standard.set(d, forKey: Self.cacheDefaultsKey)
        }
    }

    public var resolvedBaseURL: String { [LunaMausBotStore.shared.baseURL, AppConfigStore.shared.mausBotURL, AppConfigStore.shared.announcementURL].map(APIClient.trimBaseURL).first { !$0.isEmpty } ?? "" }
    public var resolvedToken: String { [LunaMausBotStore.shared.resolvedToken, AppConfigStore.shared.mausBotToken].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.first { !$0.isEmpty } ?? "" }
    public var isConfigured: Bool { !resolvedBaseURL.isEmpty }
    public var primaryPreviewText: String { let c = primary.trimmingCharacters(in: .whitespacesAndNewlines); return !c.isEmpty ? option(for: c).compactTitle : (isLoading ? "读取中…" : "一 / 二 / 三梯队") }
    public var resolvedAssistantModelRef: String { [primary, tier2, fallback].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.first { !$0.isEmpty } ?? "" }
    public var resolvedAssistantModelOption: LunaSystemModelOption? { let r = resolvedAssistantModelRef; return r.isEmpty ? nil : option(for: r) }
    public var resolvedAssistantModelId: String { resolvedAssistantModelOption?.compactTitle.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }

    public func saveAssistantModel(ref: String) async -> (ok: Bool, message: String) {
        let c = ref.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !c.isEmpty else { return (false, "请先选择一个助理模型。") }
        if tier2.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || fallback.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { await refreshIfNeeded(force: true) }
        let t2 = tier2.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? c : tier2
        let fb = fallback.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? t2 : fallback
        let res = await save(primary: c, tier2: t2, fallback: fb)
        return res.ok ? (true, "已更新并同步至主力模型设置。") : res
    }

    public func option(for ref: String) -> LunaSystemModelOption {
        let c = ref.trimmingCharacters(in: .whitespacesAndNewlines)
        return availableModels.first(where: { $0.ref == c }) ?? .fallbackOption(for: c)
    }

    public func refreshIfNeeded(force: Bool = false) async {
        guard isConfigured else { return }
        if !force, let last = lastLoadedAt, Date().timeIntervalSince(last) < 20, !primary.isEmpty { return }
        await refresh()
    }

    public func refresh() async {
        guard isConfigured else { lastError = "还没连上电脑端，请先在设置中扫码连接。"; return }
        guard !isLoading else { return }
        isLoading = true; lastError = nil; defer { isLoading = false }
        do {
            let data = try await APIClient.shared.getData(baseURL: resolvedBaseURL, token: resolvedToken, path: "/api/system/model-tiers", timeout: 18, coalesce: true)
            let dto = try LunaJSON.decoder.decode(SystemModelTiersResponseDTO.self, from: data)
            if dto.ok == false { lastError = Self.pickErrorMessage(dto.error, dto.message, fallback: "暂时读不到模型设置，请稍后重试。"); return }
            apply(dto); lastLoadedAt = Date()
        } catch {
            if !(error is CancellationError) && (error as? URLError)?.code != .cancelled { lastError = APIClient.friendlyErrorMessage(error, fallback: "没能读取模型设置，请检查网络后再试一次。") }
        }
    }

    public func save(primary: String, tier2: String, fallback: String) async -> (ok: Bool, message: String) {
        guard isConfigured else { let m = "还没连上电脑端，请先在设置中扫码连接。"; lastError = m; return (false, m) }
        let p = primary.trimmingCharacters(in: .whitespacesAndNewlines), t2 = tier2.trimmingCharacters(in: .whitespacesAndNewlines), fb = fallback.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !p.isEmpty, !t2.isEmpty, !fb.isEmpty else { let m = "请先为主力、第二梯队和备选模型各选一个模型。"; lastError = m; return (false, m) }
        isSaving = true; lastError = nil; defer { isSaving = false }
        do {
            let (data, http) = try await APIClient.shared.send(baseURL: resolvedBaseURL, token: resolvedToken, path: "/api/system/model-tiers", method: "PUT", jsonBody: ["primary": p, "tier2": t2, "fallback": fb], timeout: 20)
            guard (200...299).contains(http.statusCode) else {
                let serverMsg = LunaMausBotStore.extractServerError(from: data)
                let m = Self.pickErrorMessage(serverMsg, fallback: APIClient.friendlyErrorMessage(APIClient.ClientError.httpStatus(http.statusCode, ""), fallback: "没能保存设置，请检查网络后再试一次。"))
                lastError = m; return (false, m)
            }
            if let dto = try? LunaJSON.decoder.decode(SystemModelTiersResponseDTO.self, from: data) {
                if dto.ok == false { let m = Self.pickErrorMessage(dto.error, dto.message, fallback: "没能保存成功，请稍后再试。"); lastError = m; return (false, m) }
                apply(dto)
            } else { self.primary = p; self.tier2 = t2; self.fallback = fb; saveCache() }
            lastLoadedAt = Date(); return (true, "已保存并同步到电脑端。")
        } catch {
            let m = APIClient.friendlyErrorMessage(error, fallback: "没能保存设置，请检查网络后再试一次。"); lastError = m; return (false, m)
        }
    }

    private func apply(_ dto: SystemModelTiersResponseDTO) {
        if let v = dto.primary?.trimmingCharacters(in: .whitespacesAndNewlines), !v.isEmpty { primary = v }
        if let v = dto.tier2?.trimmingCharacters(in: .whitespacesAndNewlines), !v.isEmpty { tier2 = v }
        if let v = dto.fallback?.trimmingCharacters(in: .whitespacesAndNewlines), !v.isEmpty { fallback = v }
        if let f = dto.automationFollowsPrimary { automationFollowsPrimary = f }
        if let u = dto.updatedAt?.trimmingCharacters(in: .whitespacesAndNewlines), !u.isEmpty { updatedAt = u }
        if let models = dto.availableModels { availableModels = Self.filterActive(models) }
        saveCache()
    }

    private static func pickErrorMessage(_ candidates: String?..., fallback: String) -> String {
        for raw in candidates {
            if let t = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty, t.range(of: #"\p{Han}"#, options: .regularExpression) != nil, !t.contains("HTTP ") { return t }
        }
        return fallback
    }
}

// MARK: - 主力与备选模型配置页 & 分组模型选择页

struct LunaSystemModelTiersView: View {
    private var tiersStore = LunaSystemModelTiersStore.shared
    @State private var draftPrimary = ""; @State private var draftTier2 = ""; @State private var draftFallback = ""
    @State private var didSeedDraft = false; @State private var toastMessage: String? = nil; @State private var toastTone: LunaTone = .success
    @State private var failedRetryTarget: (primary: String, tier2: String, fallback: String, label: String)? = nil
    @State private var toastDismissTask: Task<Void, Never>? = nil

    var body: some View {
        Form {
            if let toast = toastMessage, !toast.isEmpty {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        LunaNoticeBanner(message: toast, tone: toastTone)
                        if toastTone == .danger, let r = failedRetryTarget {
                            Button { Task { await autoSync(primary: r.primary, tier2: r.tier2, fallback: r.fallback, changedLabel: r.label) } } label: { Label("点这里重试", systemImage: "arrow.clockwise").font(.footnote.weight(.semibold)) }.buttonStyle(.bordered)
                        }
                    }.listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0)).listRowBackground(Color.clear)
                }
            }
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Image(systemName: "sparkles.rectangle.stack").font(.subheadline.weight(.semibold)).foregroundStyle(LunaColors.accent)
                        Text("主力与备选模型").font(.subheadline.weight(.semibold)).foregroundStyle(LunaColors.primaryText); Spacer()
                        if tiersStore.isSaving { HStack(spacing: 5) { ProgressView().controlSize(.mini); Text("同步中…").font(.caption2).foregroundStyle(LunaColors.secondaryText) } }
                        else if tiersStore.automationFollowsPrimary { LunaStatusBadge(text: "自动化跟随主力", tone: .success) }
                    }
                    Text("日常对话和定时任务默认用第一梯队；忙不过来时自动切到第二、第三梯队。选好后会自动保存生效。").font(.footnote).foregroundStyle(LunaColors.secondaryText).fixedSize(horizontal: false, vertical: true)
                }.padding(.vertical, 4)
            }
            if !tiersStore.isConfigured {
                Section { LunaNoticeBanner(title: "还没连上电脑端", message: "请先在「设置」中扫码连接电脑，连好后就能切换主力与备选模型。", tone: .warning).listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0)).listRowBackground(Color.clear) }
            } else if let error = tiersStore.lastError, !error.isEmpty, failedRetryTarget == nil {
                Section {
                    VStack(alignment: .leading, spacing: 10) {
                        LunaNoticeBanner(title: "暂时没能同步最新设置", message: error, tone: .danger)
                        Button { Task { await reload(force: true) } } label: { Label("重新获取", systemImage: "arrow.clockwise").font(.footnote.weight(.semibold)) }.buttonStyle(.bordered)
                    }.listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0)).listRowBackground(Color.clear)
                }
            }
            Section {
                tierPickerRow("第一梯队 · 主力模型", "日常与自动化默认", .accent, "对话和自动任务默认使用", Binding(get: { draftPrimary }, set: { v in
                    guard v != draftPrimary else { return }; let t2 = draftTier2.isEmpty ? v : draftTier2, fb = draftFallback.isEmpty ? t2 : draftFallback
                    draftPrimary = v; draftTier2 = t2; draftFallback = fb; Task { await autoSync(primary: v, tier2: t2, fallback: fb, changedLabel: "主力模型") }
                }))
                tierPickerRow("第二梯队模型", "繁忙时接棒", .warning, "主力繁忙或受限时自动接棒", Binding(get: { draftTier2 }, set: { v in
                    guard v != draftTier2 else { return }; let p = draftPrimary.isEmpty ? v : draftPrimary, fb = draftFallback.isEmpty ? v : draftFallback
                    draftPrimary = p; draftTier2 = v; draftFallback = fb; Task { await autoSync(primary: p, tier2: v, fallback: fb, changedLabel: "第二梯队模型") }
                }))
                tierPickerRow("第三梯队 · 备选模型", "最终兜底", .neutral, "前两档都不可用时兜底", Binding(get: { draftFallback }, set: { v in
                    guard v != draftFallback else { return }; let p = draftPrimary.isEmpty ? v : draftPrimary, t2 = draftTier2.isEmpty ? v : draftTier2
                    draftPrimary = p; draftTier2 = t2; draftFallback = v; Task { await autoSync(primary: p, tier2: t2, fallback: v, changedLabel: "备选模型") }
                }))
            } header: { Text("一 / 二 / 三梯队模型") }
              footer: { Text(tiersStore.updatedAt.flatMap { $0.isEmpty ? nil : "最近同步：\($0) · 下拉可刷新最新模型" } ?? "选完模型后自动同步，下拉可刷新最新列表。").font(.caption) }
        }
        .lunaReadableWidth(780).navigationTitle("主力与备选模型").navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .topBarTrailing) { if tiersStore.isLoading { ProgressView() } else { Button { Task { await reload(force: true) } } label: { Image(systemName: "arrow.clockwise") }.accessibilityLabel("刷新模型列表") } } }
        .refreshable { await reload(force: true) }
        .task { syncDraftFromStore(force: !didSeedDraft); await reload(force: false) }
        .onDisappear { toastDismissTask?.cancel() }
    }

    @ViewBuilder private func tierPickerRow(_ title: String, _ badgeText: String, _ badgeTone: LunaTone, _ subtitle: String, _ selectedRef: Binding<String>) -> some View {
        let cur = selectedRef.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines), opt = cur.isEmpty ? nil : tiersStore.option(for: cur)
        NavigationLink { LunaModelTierOptionPickerView(title: title, subtitle: subtitle, availableModels: tiersStore.availableModels, selectedRef: selectedRef) } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) { Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(LunaColors.primaryText); LunaStatusBadge(text: badgeText, tone: badgeTone) }
                Text(subtitle).font(.caption).foregroundStyle(LunaColors.secondaryText)
                if let opt {
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 6) { LunaModelSourceTypeBadge(sourceType: opt.sourceType, customLabel: opt.sourceTypeLabel); Text(opt.sourceName).font(.caption.weight(.medium)).foregroundStyle(LunaColors.secondaryText).lineLimit(1) }
                        Text(opt.compactTitle).font(.callout.weight(.semibold)).foregroundStyle(LunaColors.primaryText).lineLimit(1)
                    }.padding(.top, 3)
                } else { Text(tiersStore.isLoading ? "正在读取当前模型…" : "点这里选一个模型").font(.callout).foregroundStyle(LunaColors.secondaryText).padding(.top, 2) }
            }.padding(.vertical, 4)
        }
    }

    private func reload(force: Bool) async { await tiersStore.refreshIfNeeded(force: force); syncDraftFromStore(force: true) }
    private func syncDraftFromStore(force: Bool) {
        guard force || !didSeedDraft, !tiersStore.primary.isEmpty || !tiersStore.tier2.isEmpty || !tiersStore.fallback.isEmpty else { return }
        draftPrimary = tiersStore.primary; draftTier2 = tiersStore.tier2; draftFallback = tiersStore.fallback; didSeedDraft = true
    }

    private func autoSync(primary: String, tier2: String, fallback: String, changedLabel: String) async {
        let prev = (tiersStore.primary, tiersStore.tier2, tiersStore.fallback)
        failedRetryTarget = nil; toastDismissTask?.cancel()
        let res = await tiersStore.save(primary: primary, tier2: tier2, fallback: fallback)
        if res.ok {
            LunaHaptics.success(); syncDraftFromStore(force: true); toastTone = .success; toastMessage = "\(changedLabel)已更新并自动同步"
            toastDismissTask = Task { try? await Task.sleep(for: .seconds(3.2)); guard !Task.isCancelled else { return }; withAnimation(.easeOut(duration: 0.2)) { toastMessage = nil } }
        } else {
            (draftPrimary, draftTier2, draftFallback) = prev; toastTone = .danger; toastMessage = res.message; failedRetryTarget = (primary, tier2, fallback, changedLabel)
        }
    }
}

struct LunaModelTierOptionPickerView: View {
    @Environment(\.dismiss) private var dismiss
    let title, subtitle: String; let availableModels: [LunaSystemModelOption]; @Binding var selectedRef: String
    private enum SourceFilter: String, CaseIterable, Identifiable { case all, account, api; var id: String { rawValue } }
    @State private var searchText = ""; @State private var sourceFilter: SourceFilter = .all
    private struct SourceGroup: Identifiable { let id, sourceTypeLabel, sourceName: String; let sourceType: LunaModelSourceType; let options: [LunaSystemModelOption] }

    private var filteredGroups: [SourceGroup] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let filtered = availableModels.filter { opt in
            if (sourceFilter == .account && opt.sourceType != .account) || (sourceFilter == .api && opt.sourceType != .api) { return false }
            return q.isEmpty || [opt.model, opt.sourceName, opt.sourceTypeLabel, opt.providerName, opt.provider].contains { $0.lowercased().contains(q) }
        }
        return [LunaModelSourceType.account, .api].flatMap { tt -> [SourceGroup] in
            var order: [String] = [], grouped: [String: (label: String, options: [LunaSystemModelOption])] = [:]
            for opt in filtered where opt.sourceType == tt {
                let k = opt.sourceName.isEmpty ? "默认来源" : opt.sourceName
                if grouped[k] == nil { order.append(k); grouped[k] = (opt.sourceTypeLabel, []) }
                grouped[k]?.options.append(opt)
            }
            return order.compactMap { k in grouped[k].map { SourceGroup(id: "\(tt.rawValue)|\(k)", sourceTypeLabel: $0.label, sourceName: k, sourceType: tt, options: $0.options) } }
        }
    }

    private var orphanCurrentOption: LunaSystemModelOption? {
        let cur = selectedRef.trimmingCharacters(in: .whitespacesAndNewlines)
        return (!cur.isEmpty && !availableModels.contains(where: { $0.ref == cur })) ? .fallbackOption(for: cur) : nil
    }

    var body: some View {
        List {
            Section {
                Picker("来源类型", selection: $sourceFilter) {
                    Text("全部（\(availableModels.count)）").tag(SourceFilter.all)
                    Text("登录账号（\(availableModels.filter { $0.sourceType == .account }.count)）").tag(SourceFilter.account)
                    Text("中转密钥（\(availableModels.filter { $0.sourceType == .api }.count)）").tag(SourceFilter.api)
                }.pickerStyle(.segmented).listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0)).listRowBackground(Color.clear)
            }
            if let orphan = orphanCurrentOption { Section("当前已选") { optionRow(orphan, showSourceBadge: true) } }
            if filteredGroups.isEmpty {
                Section { Text(availableModels.isEmpty ? "电脑端暂未返回可选模型，请返回后下拉刷新。" : "没有找到匹配的模型。").font(.footnote).foregroundStyle(LunaColors.secondaryText) }
            } else {
                ForEach(filteredGroups) { group in
                    Section { ForEach(group.options) { optionRow($0, showSourceBadge: false) } } header: {
                        HStack(spacing: 6) { LunaModelSourceTypeBadge(sourceType: group.sourceType, customLabel: group.sourceTypeLabel); Text(group.sourceName).font(.caption.weight(.semibold)).foregroundStyle(LunaColors.primaryText).textCase(nil) }
                    }
                }
            }
        }.lunaReadableWidth(780).navigationTitle(title).navigationBarTitleDisplayMode(.inline).searchable(text: $searchText, prompt: "搜索模型、登录账号或密钥服务名称")
    }

    @ViewBuilder private func optionRow(_ opt: LunaSystemModelOption, showSourceBadge: Bool) -> some View {
        let sel = selectedRef.trimmingCharacters(in: .whitespacesAndNewlines) == opt.ref
        Button { LunaHaptics.selection(); selectedRef = opt.ref; dismiss() } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(opt.compactTitle).font(.subheadline.weight(sel ? .semibold : .regular)).foregroundStyle(LunaColors.primaryText)
                    if showSourceBadge {
                        HStack(spacing: 6) { LunaModelSourceTypeBadge(sourceType: opt.sourceType, customLabel: opt.sourceTypeLabel); Text(opt.sourceName).font(.caption2).foregroundStyle(LunaColors.secondaryText).lineLimit(1) }
                    } else { Text(opt.sourceName).font(.caption2).foregroundStyle(LunaColors.secondaryText).lineLimit(1) }
                }
                Spacer()
                if sel { Image(systemName: "checkmark.circle.fill").font(.subheadline).foregroundStyle(LunaColors.accent) }
            }.contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}
