import Foundation
import Observation
import SwiftUI

// MARK: - 自动化工作流健康监控模型（缓存秒开 + 按需刷新）

public enum LunaAutomationHealthStatus: String, Codable, CaseIterable, Identifiable, Sendable {
    case red, yellow, green, gray
    public var id: String { rawValue }
    public var sortOrder: Int { [.red: 0, .yellow: 1, .green: 2, .gray: 3][self] ?? 3 }
    public var label: String { switch self { case .red: "异常"; case .yellow: "要注意"; case .green: "正常"; case .gray: "已停用" } }
    var tone: LunaTone { switch self { case .red: .danger; case .yellow: .warning; case .green: .success; case .gray: .neutral } }
    public var color: Color { switch self { case .red: LunaColors.danger; case .yellow: LunaColors.warning; case .green: LunaColors.success; case .gray: LunaColors.secondaryText } }
    public static func parse(_ raw: String?) -> LunaAutomationHealthStatus {
        switch (raw ?? "").lowercased() {
        case "red", "error", "failed", "fail": .red
        case "yellow", "warn", "warning", "degraded": .yellow
        case "green", "ok", "healthy", "completed", "success": .green
        default: .gray
        }
    }
}

public struct LunaAutomationTaskItem: Identifiable, Codable, Hashable, Sendable {
    public let id, label, displayName, summary: String
    public let status: LunaAutomationHealthStatus
    public let scheduleText, lastRunAt, hostName: String?
    public let logLines: [String]

    public init(id: String, label: String, displayName: String, status: LunaAutomationHealthStatus, summary: String, scheduleText: String?, lastRunAt: String?, hostName: String?, logLines: [String]) {
        self.id = id; self.label = label; self.displayName = displayName; self.status = status
        self.summary = summary; self.scheduleText = scheduleText; self.lastRunAt = lastRunAt; self.hostName = hostName; self.logLines = logLines
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        label = try c.decodeIfPresent(String.self, forKey: .label) ?? id
        displayName = try c.decodeIfPresent(String.self, forKey: .displayName) ?? label
        status = try c.decodeIfPresent(LunaAutomationHealthStatus.self, forKey: .status) ?? .gray
        summary = try c.decodeIfPresent(String.self, forKey: .summary) ?? ""
        scheduleText = try c.decodeIfPresent(String.self, forKey: .scheduleText)
        lastRunAt = try c.decodeIfPresent(String.self, forKey: .lastRunAt)
        hostName = try c.decodeIfPresent(String.self, forKey: .hostName)
        logLines = try c.decodeIfPresent([String].self, forKey: .logLines) ?? []
    }
}

private struct CloudHealthTaskDTO: Decodable {
    let id, label, name, title, health, status, reason, summary, schedule, lastOk, logMtime, host: String?
    let logTail: [String]?
    enum CodingKeys: String, CodingKey {
        case id, label, name, title, health, status, reason, summary, schedule, host
        case lastOk = "last_ok", logMtime = "log_mtime", logTail = "log_tail"
    }
}
private struct CloudHealthSnapshotDTO: Decodable {
    let host, generatedAt: String?; let tasks: [CloudHealthTaskDTO]?
    enum CodingKeys: String, CodingKey { case host, tasks; case generatedAt = "generated_at" }
}
private struct CloudHealthEnvelopeDTO: Decodable {
    let ok: Bool?; let snapshot: CloudHealthSnapshotDTO?; let tasks: [CloudHealthTaskDTO]?; let host: String?
}
private struct AutomationCachePayload: Codable {
    let items: [LunaAutomationTaskItem]; let hostName: String; let updatedAt: Date
    init(items: [LunaAutomationTaskItem], hostName: String, updatedAt: Date) { self.items = items; self.hostName = hostName; self.updatedAt = updatedAt }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        items = try c.decodeIfPresent([LunaAutomationTaskItem].self, forKey: .items) ?? []
        hostName = try c.decodeIfPresent(String.self, forKey: .hostName) ?? "远程主机"
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date()
    }
}

// MARK: - 共享磁盘缓存读写工具（Offices 模块复用）

enum OfficesCacheIO {
    static func fileURL(_ name: String) -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("LunaAgent", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base.appendingPathComponent(name)
    }
    static func load<T: Decodable & Sendable>(_ type: T.Type, filename: String) async -> T? {
        let url = fileURL(filename)
        return await Task.detached(priority: .userInitiated) { (try? Data(contentsOf: url)).flatMap { try? LunaJSON.decoder.decode(T.self, from: $0) } }.value
    }
    static func save<T: Encodable & Sendable>(_ payload: T, filename: String) {
        let url = fileURL(filename)
        Task.detached(priority: .utility) { if let data = try? LunaJSON.encoder.encode(payload) { try? data.write(to: url, options: .atomic) } }
    }
    static func isCancellation(_ error: Error) -> Bool { error is CancellationError || (error as? URLError)?.code == .cancelled }
}

// MARK: - 自动化工作流监控 @Observable Store

@MainActor
@Observable
final class LunaAutomationMonitorStore {
    static let shared = LunaAutomationMonitorStore()
    private static let cacheFile = "AutomationHealthCache.json"

    private(set) var items: [LunaAutomationTaskItem] = []
    private(set) var hostName = "远程主机"
    private(set) var isLoading = false
    private(set) var lastUpdatedAt: Date? = nil
    private(set) var lastError: String? = nil

    private init() { Task { [weak self] in await self?.loadCacheAsync() } }

    var redCount: Int { items.filter { $0.status == .red }.count }
    var yellowCount: Int { items.filter { $0.status == .yellow }.count }
    var greenCount: Int { items.filter { $0.status == .green }.count }
    var grayCount: Int { items.filter { $0.status == .gray }.count }

    func refreshIfNeeded(force: Bool = false) async {
        guard LunaGroupBoardStore.shared.isConfigured else { return }
        if !force, let last = lastUpdatedAt, Date().timeIntervalSince(last) < 30, !items.isEmpty { return }
        await refresh()
    }

    func refresh() async {
        let board = LunaGroupBoardStore.shared
        guard board.isConfigured else { lastError = "尚未连接主服务，请先在设置中扫码连接。"; return }
        guard !isLoading else { return }
        isLoading = true; lastError = nil; defer { isLoading = false }

        do {
            let res = try await APIClient.shared.getDataWithCache(baseURL: board.baseURL, token: board.authToken, path: "/api/health", timeout: 15, coalesce: true)
            if res.notModified && !items.isEmpty { lastUpdatedAt = Date(); return }
            let parsed: ([LunaAutomationTaskItem], String) = try await Task.detached(priority: .userInitiated) {
                let env = try LunaJSON.decoder.decode(CloudHealthEnvelopeDTO.self, from: res.data)
                let resolvedHost = env.snapshot?.host ?? env.host ?? "远程主机"
                let mapped = (env.snapshot?.tasks ?? env.tasks ?? []).enumerated().map { idx, t -> LunaAutomationTaskItem in
                    let rawLabel = (t.label ?? t.name ?? t.id ?? "task-\(idx)").trimmingCharacters(in: .whitespacesAndNewlines)
                    let title = (t.title ?? t.name ?? rawLabel).trimmingCharacters(in: .whitespacesAndNewlines)
                    let st = LunaAutomationHealthStatus.parse(t.health ?? t.status)
                    let summary = [t.reason, t.summary].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.first { !$0.isEmpty } ?? (st == .green ? "运行正常" : st.label)
                    return LunaAutomationTaskItem(id: t.id ?? "\(rawLabel)-\(idx)", label: rawLabel, displayName: title.isEmpty ? rawLabel : title, status: st, summary: summary, scheduleText: t.schedule, lastRunAt: t.logMtime ?? t.lastOk, hostName: t.host ?? resolvedHost, logLines: t.logTail ?? [])
                }.sorted { $0.status.sortOrder != $1.status.sortOrder ? $0.status.sortOrder < $1.status.sortOrder : $0.displayName < $1.displayName }
                return (mapped, resolvedHost)
            }.value
            items = parsed.0; hostName = parsed.1; lastUpdatedAt = Date()
            OfficesCacheIO.save(AutomationCachePayload(items: items, hostName: hostName, updatedAt: lastUpdatedAt ?? Date()), filename: Self.cacheFile)
            LunaNotificationCenterStore.shared.scheduleRebuildFromLiveStores()
        } catch {
            if !OfficesCacheIO.isCancellation(error) {
                lastError = APIClient.friendlyErrorMessage(error, fallback: "暂时连不上后台巡检，点右上角重试")
            }
        }
    }

    private func loadCacheAsync() async {
        guard let payload = await OfficesCacheIO.load(AutomationCachePayload.self, filename: Self.cacheFile) else { return }
        if items.isEmpty { items = payload.items; hostName = payload.hostName }
        if lastUpdatedAt == nil { lastUpdatedAt = payload.updatedAt }
    }
}

// MARK: - 办公室顶部自动化监控摘要卡 & 详情页

struct LunaAutomationSummaryCard: View {
    private var monitor = LunaAutomationMonitorStore.shared
    private var headlineBadge: (text: String, tone: LunaTone) {
        if monitor.redCount > 0 { return ("\(monitor.redCount) 项异常", .danger) }
        if monitor.yellowCount > 0 { return ("\(monitor.yellowCount) 项注意", .warning) }
        return monitor.items.isEmpty ? ("按需巡检", .neutral) : ("全部正常", .success)
    }
    private var subtitleText: String {
        if !monitor.items.isEmpty { return "共 \(monitor.items.count) 项 · 绿 \(monitor.greenCount) · 黄 \(monitor.yellowCount) · 红 \(monitor.redCount)" }
        if monitor.isLoading { return "正在同步自动化工作流状态…" }
        return monitor.lastError ?? (LunaGroupBoardStore.shared.isConfigured ? "暂无自动化巡检项，下拉可重新拉取" : "连接主服务后自动同步定时任务巡检")
    }
    var body: some View {
        NavigationLink { LunaAutomationMonitorView() } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "waveform.path.ecg").font(.subheadline.weight(.semibold)).foregroundStyle(.white).frame(width: 30, height: 30)
                        .background(monitor.redCount > 0 ? LunaColors.danger : (monitor.yellowCount > 0 ? LunaColors.warning : LunaColors.success), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    VStack(alignment: .leading, spacing: 1) {
                        Text("自动化工作流监控").font(.subheadline.weight(.bold)).foregroundStyle(LunaColors.primaryText)
                        Text(subtitleText).font(.caption2).foregroundStyle(LunaColors.secondaryText).lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    LunaStatusBadge(text: headlineBadge.text, tone: headlineBadge.tone)
                }
                HStack(spacing: 8) {
                    miniLamp(LunaColors.danger, "异常", monitor.redCount); miniLamp(LunaColors.warning, "注意", monitor.yellowCount)
                    miniLamp(LunaColors.success, "正常", monitor.greenCount); miniLamp(LunaColors.secondaryText, "停用", monitor.grayCount)
                }
            }
            .padding(14)
            .background(LunaColors.elevatedCard, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(LunaColors.cardBorder, lineWidth: 1))
        }.buttonStyle(LunaTactileButtonStyle(scale: 0.985))
    }
    private func miniLamp(_ color: Color, _ label: String, _ count: Int) -> some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(label).font(.caption2).foregroundStyle(LunaColors.secondaryText)
            Text("\(count)").font(.caption2.weight(.bold).monospacedDigit()).foregroundStyle(LunaColors.primaryText)
        }.frame(maxWidth: .infinity).padding(.vertical, 6).background(LunaColors.secondaryBackground, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }
}

struct LunaAutomationMonitorView: View {
    private var monitor = LunaAutomationMonitorStore.shared
    @State private var filterStatus: LunaAutomationHealthStatus? = nil
    @State private var expandedIds: Set<String> = []
    @State private var dispatchNotice: String? = nil
    private var filteredItems: [LunaAutomationTaskItem] { filterStatus.map { st in monitor.items.filter { $0.status == st } } ?? monitor.items }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                NavigationLink { LunaSystemModelTiersView() } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "sparkles.rectangle.stack").font(.subheadline.weight(.semibold)).foregroundStyle(LunaColors.accent)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("AI 调用自动跟随系统 AI 梯队").font(.caption.weight(.semibold)).foregroundStyle(LunaColors.primaryText)
                            Text("主力：\(LunaSystemModelTiersStore.shared.primaryPreviewText) · 无需为单个工作流单独选模型")
                                .font(.caption2).foregroundStyle(LunaColors.secondaryText).lineLimit(1)
                        }
                        Spacer(minLength: 4)
                        Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(LunaColors.tertiaryText)
                    }
                    .padding(.horizontal, 12).padding(.vertical, 9)
                    .background(LunaColors.secondaryBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }.buttonStyle(.plain)
                if let err = monitor.lastError, !err.isEmpty { LunaNoticeBanner(title: "巡检提示", message: err, tone: .warning) }
                if let notice = dispatchNotice, !notice.isEmpty { LunaNoticeBanner(title: "已派发主助手", message: notice, tone: .accent) }
                HStack(spacing: 6) {
                    filterChip("全部 \(monitor.items.count)", nil); filterChip("红灯 \(monitor.redCount)", .red)
                    filterChip("黄灯 \(monitor.yellowCount)", .yellow); filterChip("正常 \(monitor.greenCount)", .green)
                }
                if filteredItems.isEmpty {
                    Text(monitor.isLoading ? "正在按需拉取最新巡检状态…" : "当前筛选下暂无自动化任务")
                        .font(.caption).foregroundStyle(LunaColors.secondaryText).frame(maxWidth: .infinity).padding(.vertical, 28)
                } else { ForEach(filteredItems) { automationItemCard($0) } }
            }.padding(16).lunaReadableWidth(960)
        }
        .background(LunaColors.background).navigationTitle("自动化工作流监控").navigationBarTitleDisplayMode(.inline)
        .refreshable { await monitor.refresh() }.task { await monitor.refreshIfNeeded() }
        .toolbar { ToolbarItem(placement: .topBarTrailing) { Button { Task { await monitor.refresh() } } label: { Image(systemName: "arrow.clockwise") }.accessibilityLabel("手动刷新巡检状态") } }
    }

    private func filterChip(_ title: String, _ status: LunaAutomationHealthStatus?) -> some View {
        let selected = filterStatus == status
        return Button { filterStatus = status } label: {
            Text(title).font(.caption2.weight(.semibold)).foregroundStyle(selected ? .white : LunaColors.primaryText)
                .padding(.horizontal, 10).padding(.vertical, 6).background(selected ? LunaColors.accent : LunaColors.secondaryBackground, in: Capsule())
        }.buttonStyle(.plain)
    }

    private func automationItemCard(_ item: LunaAutomationTaskItem) -> some View {
        let isExpanded = expandedIds.contains(item.id)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Circle().fill(item.status.color).frame(width: 8, height: 8)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.displayName).font(.subheadline.weight(.semibold)).foregroundStyle(LunaColors.primaryText)
                    Text([item.hostName, item.scheduleText].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")).font(.caption2).foregroundStyle(LunaColors.secondaryText).lineLimit(1)
                }; Spacer()
                LunaStatusBadge(text: item.status.label, tone: item.status.tone)
            }
            Text(item.summary).font(.caption).foregroundStyle(LunaColors.secondaryText).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                if let last = item.lastRunAt, !last.isEmpty { Text("最近：\(last.prefix(16))").font(.caption2.monospacedDigit()).foregroundStyle(LunaColors.secondaryText) }
                Spacer()
                if !item.logLines.isEmpty {
                    Button(isExpanded ? "收起日志" : "查看日志") {
                        withAnimation(.easeInOut(duration: 0.18)) { if isExpanded { expandedIds.remove(item.id) } else { expandedIds.insert(item.id) } }
                    }.font(.caption2.weight(.semibold)).foregroundStyle(LunaColors.accent).buttonStyle(.plain)
                }
                if item.status == .red || item.status == .yellow {
                    Button("交主助手排查") { Task { await dispatchFixToPrimaryBot(item) } }
                        .font(.caption2.weight(.semibold)).foregroundStyle(.white).padding(.horizontal, 9).padding(.vertical, 4).background(LunaColors.danger, in: Capsule()).buttonStyle(.plain)
                }
            }
            if isExpanded && !item.logLines.isEmpty {
                Text(item.logLines.suffix(12).joined(separator: "\n")).font(.caption2.monospaced()).foregroundStyle(LunaColors.secondaryText)
                    .padding(8).frame(maxWidth: .infinity, alignment: .leading).background(LunaColors.background, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
        }.padding(12).background(LunaColors.secondaryBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func dispatchFixToPrimaryBot(_ item: LunaAutomationTaskItem) async {
        let maus = LunaMausBotStore.shared
        guard let primary = maus.primaryBot else { dispatchNotice = "尚未连接主助手，请先在设置中扫码配对。"; return }
        let logSnippet = item.logLines.suffix(10).joined(separator: "\n")
        let prompt = "自动化工作流监控发现异常，请帮忙排查原因并给出处理结果：\n- 任务：\(item.displayName)（\(item.label)）\n- 主机：\(item.hostName ?? monitor.hostName)\n- 状态：\(item.status.label)\n- 摘要：\(item.summary)\n\(logSnippet.isEmpty ? "" : "- 最近日志：\n```\n\(logSnippet)\n```")"
        let ok = await maus.sendMessage(to: primary, threadId: nil, text: prompt)
        dispatchNotice = ok ? "已把「\(item.displayName)」交给 \(primary.name) 排查。" : (maus.lastError ?? "发送失败")
    }
}
