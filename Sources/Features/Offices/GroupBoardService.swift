import Foundation
import Observation
import SwiftUI

// MARK: - 集团公告板模型 & Store（统一走 APIClient，本地缓存秒开 + 按需刷新）

public struct GroupBoardDevice: Identifiable, Codable, Hashable, Sendable {
    public let id, name, subtitle, onlineLabel, statusText, lastSeenAt: String
    public let online: Bool; public let openTasks, blockedTasks: Int
    enum CodingKeys: String, CodingKey { case id, name, subtitle, online, onlineLabel = "online_label", statusText = "status_text", lastSeenAt = "last_seen_at", openTasks = "open_tasks", blockedTasks = "blocked_tasks" }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id); name = try c.decodeIfPresent(String.self, forKey: .name) ?? id
        subtitle = try c.decodeIfPresent(String.self, forKey: .subtitle) ?? ""; online = try c.decodeIfPresent(Bool.self, forKey: .online) ?? false
        onlineLabel = try c.decodeIfPresent(String.self, forKey: .onlineLabel) ?? (online ? "在线" : "待联机")
        statusText = try c.decodeIfPresent(String.self, forKey: .statusText) ?? ""; lastSeenAt = try c.decodeIfPresent(String.self, forKey: .lastSeenAt) ?? ""
        openTasks = try c.decodeIfPresent(Int.self, forKey: .openTasks) ?? 0; blockedTasks = try c.decodeIfPresent(Int.self, forKey: .blockedTasks) ?? 0
    }
}

public struct GroupBoardSummary: Codable, Hashable, Sendable {
    public let total, pending, inProgress, done, blocked: Int
    enum CodingKeys: String, CodingKey { case total, pending, done, blocked; case inProgress = "in_progress" }
    public static let empty = GroupBoardSummary(total: 0, pending: 0, inProgress: 0, done: 0, blocked: 0)
}

public struct GroupBoardPost: Identifiable, Codable, Hashable, Sendable {
    public let id: Int
    public let kind, kindLabel, channel, senderId, senderName, targetId, targetName, title, summary, status, statusLabel, detail, createdAt, updatedAt: String
    enum CodingKeys: String, CodingKey {
        case id, kind, channel, title, summary, status, detail
        case kindLabel = "kind_label", senderId = "sender_id", senderName = "sender_name", targetId = "target_id", targetName = "target_name", statusLabel = "status_label", createdAt = "created_at", updatedAt = "updated_at"
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id); kind = try c.decodeIfPresent(String.self, forKey: .kind) ?? "announcement"
        kindLabel = try c.decodeIfPresent(String.self, forKey: .kindLabel) ?? (["task": "派单", "alert": "告警", "report": "汇报"][kind] ?? "公告")
        channel = try c.decodeIfPresent(String.self, forKey: .channel) ?? "general"; senderId = try c.decodeIfPresent(String.self, forKey: .senderId) ?? ""
        senderName = try c.decodeIfPresent(String.self, forKey: .senderName) ?? senderId; targetId = try c.decodeIfPresent(String.self, forKey: .targetId) ?? "all"
        targetName = try c.decodeIfPresent(String.self, forKey: .targetName) ?? "全体设备"; title = try c.decodeIfPresent(String.self, forKey: .title) ?? "未命名动态"
        summary = try c.decodeIfPresent(String.self, forKey: .summary) ?? ""; status = try c.decodeIfPresent(String.self, forKey: .status) ?? "pending"
        statusLabel = try c.decodeIfPresent(String.self, forKey: .statusLabel) ?? (["done": "已完成", "in_progress": "进行中", "blocked": "阻塞"][status] ?? "待处理")
        detail = try c.decodeIfPresent(String.self, forKey: .detail) ?? ""; createdAt = try c.decodeIfPresent(String.self, forKey: .createdAt) ?? ""
        updatedAt = try c.decodeIfPresent(String.self, forKey: .updatedAt) ?? createdAt
    }
    var statusTone: LunaTone { switch status { case "done": .success; case "in_progress": .accent; case "blocked": .danger; default: .warning } }
}

private struct GroupBoardDevicesEnvelope: Decodable { let devices: [GroupBoardDevice]? }
private struct GroupBoardPostsEnvelope: Decodable { let posts: [GroupBoardPost]?; let summary: GroupBoardSummary? }
private struct GroupBoardCachePayload: Codable { let devices: [GroupBoardDevice]; let posts: [GroupBoardPost]; let summary: GroupBoardSummary; let updatedAt: Date }

@MainActor
@Observable
final class LunaGroupBoardStore {
    static let shared = LunaGroupBoardStore()
    private static let cacheFile = "GroupBoardCache.json"

    private(set) var devices: [GroupBoardDevice] = []; private(set) var posts: [GroupBoardPost] = []
    private(set) var summary: GroupBoardSummary = .empty; private(set) var isLoading = false; private(set) var isPosting = false
    private(set) var lastUpdatedAt: Date? = nil; private(set) var lastError: String? = nil

    private init() { Task { [weak self] in await self?.loadCacheAsync() } }

    private var usesDedicatedBoardServer: Bool {
        let api = AppConfigStore.shared.config.api
        return !api.announcementURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !api.remoteConfigURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
    var baseURL: String {
        let resolved = APIClient.trimBaseURL(AppConfigStore.shared.config.api.resolvedAnnouncementBaseURL)
        return resolved.isEmpty ? APIClient.trimBaseURL(LunaMausBotStore.shared.baseURL) : resolved
    }
    var authToken: String {
        let mausToken = LunaMausBotStore.shared.resolvedToken
        guard usesDedicatedBoardServer else { return mausToken }
        return [LunaKeychain.loadRemoteConfigToken() ?? "", AppConfigStore.shared.config.api.remoteConfigToken, mausToken]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.first { !$0.isEmpty } ?? ""
    }
    var isConfigured: Bool { !baseURL.isEmpty }
    var onlineDeviceCount: Int { devices.filter(\.online).count }

    func refreshIfNeeded(force: Bool = false) async {
        guard isConfigured else { return }
        if !force, let last = lastUpdatedAt, Date().timeIntervalSince(last) < 20, (!posts.isEmpty || !devices.isEmpty) { return }
        await refresh()
    }

    func refresh() async {
        guard isConfigured else { lastError = "尚未连接主服务，请先在设置中扫码连接。"; return }
        guard !isLoading else { return }
        isLoading = true; lastError = nil; defer { isLoading = false }
        async let devResult = fetchResult(path: "/api/v1/devices")
        async let postResult = fetchResult(path: "/api/v1/posts?limit=60")
        let (dRes, pRes) = await (devResult, postResult)
        var anyUpdated = false; var firstError: Error?

        switch dRes {
        case .success(let c):
            if c.notModified && !devices.isEmpty { anyUpdated = true }
            else if let devs: [GroupBoardDevice] = await Task.detached(priority: .userInitiated, operation: { (try? LunaJSON.decoder.decode(GroupBoardDevicesEnvelope.self, from: c.data))?.devices }).value {
                devices = devs; anyUpdated = true
            }
        case .failure(let err): if !OfficesCacheIO.isCancellation(err) { firstError = firstError ?? err }
        }

        switch pRes {
        case .success(let c):
            if c.notModified && !posts.isEmpty { anyUpdated = true }
            else if let dec: ([GroupBoardPost], GroupBoardSummary) = await Task.detached(priority: .userInitiated, operation: {
                guard let env = try? LunaJSON.decoder.decode(GroupBoardPostsEnvelope.self, from: c.data) else { return nil }
                let list = env.posts ?? []
                return (list, env.summary ?? Self.computeSummary(from: list))
            }).value { posts = dec.0; summary = dec.1; anyUpdated = true }
        case .failure(let err): if !OfficesCacheIO.isCancellation(err) { firstError = firstError ?? err }
        }

        if anyUpdated {
            lastUpdatedAt = Date()
            OfficesCacheIO.save(GroupBoardCachePayload(devices: devices, posts: posts, summary: summary, updatedAt: lastUpdatedAt ?? Date()), filename: Self.cacheFile)
            LunaNotificationCenterStore.shared.scheduleRebuildFromLiveStores()
        }
        if let err = firstError { lastError = APIClient.friendlyErrorMessage(err) }
    }

    @discardableResult
    func publishPost(title: String, summary textSummary: String, kind: String = "announcement", targetId: String = "all") async -> Bool {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTitle.isEmpty, isConfigured else { return false }
        isPosting = true; lastError = nil; defer { isPosting = false }
        let body: [String: Any] = ["kind": kind, "target_id": targetId, "title": cleanTitle, "summary": textSummary.trimmingCharacters(in: .whitespacesAndNewlines), "sender_id": "boss-phone", "sender_name": "Luna 手机端"]
        do {
            let (data, http) = try await APIClient.shared.send(baseURL: baseURL, token: authToken, path: "/api/v1/posts", method: "POST", jsonBody: body, timeout: 20)
            guard (200..<300).contains(http.statusCode) else {
                lastError = APIClient.friendlyErrorMessage(APIClient.ClientError.httpStatus(http.statusCode, String(data: data.prefix(160), encoding: .utf8) ?? ""), fallback: "发布失败，请稍后重试")
                return false
            }
            await refresh(); return true
        } catch { lastError = APIClient.friendlyErrorMessage(error, fallback: "发布失败，请检查网络后重试"); return false }
    }

    private func fetchResult(path: String) async -> Result<APIClient.CachedResponse, Error> {
        do { return .success(try await APIClient.shared.getDataWithCache(baseURL: baseURL, token: authToken, path: path, timeout: 15, coalesce: true)) }
        catch { return .failure(error) }
    }

    private func loadCacheAsync() async {
        guard let p = await OfficesCacheIO.load(GroupBoardCachePayload.self, filename: Self.cacheFile) else { return }
        if devices.isEmpty { devices = p.devices }
        if posts.isEmpty { posts = p.posts; summary = p.summary }
        if lastUpdatedAt == nil { lastUpdatedAt = p.updatedAt }
    }

    private nonisolated static func computeSummary(from posts: [GroupBoardPost]) -> GroupBoardSummary {
        var p = 0, i = 0, d = 0, b = 0
        for item in posts { switch item.status { case "in_progress": i += 1; case "done": d += 1; case "blocked": b += 1; default: p += 1 } }
        return GroupBoardSummary(total: posts.count, pending: p, inProgress: i, done: d, blocked: b)
    }
}

// MARK: - 集团公告板摘要卡 / 详情页（合并自动规则）/ 发布弹窗

enum GroupBoardSectionTab: String, CaseIterable, Identifiable { case announcements = "集团公告", triggers = "自动规则"; var id: String { rawValue } }

struct LunaGroupBoardSummaryCard: View {
    private var board = LunaGroupBoardStore.shared, triggerStore = LunaTriggerStore.shared
    @State private var showPublishSheet = false

    private var emptyHint: String {
        if board.isLoading { return "正在同步集团公告…" }
        return board.lastError ?? (board.isConfigured ? "暂无集团公告，点右上角可立即发布" : "连接主服务后查看集团公告与自动规则")
    }
    private var triggerAlertBadge: (text: String, color: Color)? {
        if triggerStore.attentionCount > 0 { return ("\(triggerStore.attentionCount) 条规则异常", LunaColors.danger) }
        if triggerStore.waitingCount > 0 { return ("\(triggerStore.waitingCount) 条规则等待", LunaColors.warning) }
        return nil
    }
    private var subtitleText: String {
        let rulePart = triggerStore.counts.all > 0 ? " · \(triggerStore.counts.active) 规则运行" : ""
        if board.devices.isEmpty {
            if !board.isConfigured { return "连接主服务后同步集团公告与自动规则" }
            return triggerStore.counts.all > 0 ? "共 \(board.summary.total) 条动态\(rulePart)" : "跨设备动态广播、任务派发与自动规则"
        }
        return "\(board.onlineDeviceCount)/\(board.devices.count) 设备在线 · \(board.summary.total) 动态\(rulePart)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                ZStack(alignment: .topTrailing) {
                    Image(systemName: "megaphone.fill").font(.subheadline.weight(.semibold)).foregroundStyle(.white).frame(width: 30, height: 30)
                        .background(triggerStore.attentionCount > 0 ? LunaColors.danger : LunaColors.accent, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    if triggerStore.attentionCount > 0 || triggerStore.waitingCount > 0 {
                        Circle().fill(triggerStore.attentionCount > 0 ? LunaColors.danger : LunaColors.warning).frame(width: 9, height: 9)
                            .overlay(Circle().stroke(LunaColors.elevatedCard, lineWidth: 1.5)).offset(x: 3, y: -3)
                    }
                }
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text("集团公告板").font(.subheadline.weight(.bold)).foregroundStyle(LunaColors.primaryText)
                        if let badge = triggerAlertBadge {
                            Text(badge.text).font(.system(size: 10, weight: .bold)).foregroundStyle(badge.color)
                                .padding(.horizontal, 6).padding(.vertical, 2).background(badge.color.opacity(0.14), in: Capsule()).lineLimit(1)
                        }
                    }
                    Text(subtitleText).font(.caption2).foregroundStyle(LunaColors.secondaryText).lineLimit(1)
                }
                Spacer(minLength: 4)
                Button { showPublishSheet = true } label: {
                    Label("发公告", systemImage: "square.and.pencil").font(.caption2.weight(.semibold)).foregroundStyle(LunaColors.accent)
                        .padding(.horizontal, 9).padding(.vertical, 5).background(LunaColors.accent.opacity(0.12), in: Capsule())
                }.buttonStyle(.plain)
            }

            NavigationLink { LunaGroupBoardDetailView(initialTab: .announcements) } label: {
                HStack(spacing: 8) {
                    if let latest = board.posts.first {
                        LunaStatusBadge(text: latest.statusLabel, tone: latest.statusTone)
                        Text(latest.title).font(.caption.weight(.medium)).foregroundStyle(LunaColors.primaryText).lineLimit(1)
                    } else { Text(emptyHint).font(.caption).foregroundStyle(LunaColors.secondaryText).lineLimit(1) }
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(LunaColors.secondaryText)
                }.padding(.horizontal, 10).padding(.vertical, 8).background(LunaColors.secondaryBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }.buttonStyle(.plain)

            if triggerStore.attentionCount > 0 {
                NavigationLink { LunaGroupBoardDetailView(initialTab: .triggers) } label: {
                    HStack(spacing: 7) {
                        Circle().fill(LunaColors.danger).frame(width: 7, height: 7)
                        Text("有 \(triggerStore.attentionCount) 条自动规则上次没跑通，点此一键重试").font(.caption.weight(.medium)).foregroundStyle(LunaColors.danger).lineLimit(1)
                        Spacer(minLength: 4); Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(LunaColors.danger)
                    }.padding(.horizontal, 10).padding(.vertical, 7).background(LunaColors.danger.opacity(0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }.buttonStyle(.plain)
            }
        }
        .padding(14).background(LunaColors.elevatedCard, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(triggerStore.attentionCount > 0 ? LunaColors.danger.opacity(0.35) : LunaColors.cardBorder, lineWidth: triggerStore.attentionCount > 0 ? 1.2 : 1))
        .sheet(isPresented: $showPublishSheet) { LunaGroupBoardPublishSheet() }
    }
}

struct LunaGroupBoardDetailView: View {
    private var board = LunaGroupBoardStore.shared, triggerStore = LunaTriggerStore.shared
    @State private var activeTab: GroupBoardSectionTab; @State private var selectedFilter = "all"
    @State private var showPublishSheet = false; @State private var showCreateTriggerSheet = false

    init(initialTab: GroupBoardSectionTab = .announcements) { _activeTab = State(initialValue: initialTab) }
    private var filteredPosts: [GroupBoardPost] {
        switch selectedFilter { case "active": board.posts.filter { $0.status != "done" }; case "done": board.posts.filter { $0.status == "done" }; default: board.posts }
    }

    var body: some View {
        VStack(spacing: 0) {
            topSegmentBar.padding(.horizontal, 16).padding(.top, 10).padding(.bottom, 8).lunaReadableWidth(960).background(LunaColors.groupedBackground)
            switch activeTab {
            case .announcements: announcementsBody
            case .triggers: LunaTriggersContentView(showCreateSheet: $showCreateTriggerSheet)
            }
        }
        .background(LunaColors.groupedBackground.ignoresSafeArea()).navigationTitle("集团公告板").navigationBarTitleDisplayMode(.inline)
        .task { async let b: Void = board.refreshIfNeeded(); async let t: Void = triggerStore.refreshIfNeeded(force: false); _ = await (b, t) }
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if activeTab == .announcements {
                    Button { LunaHaptics.selection(); showPublishSheet = true } label: { Image(systemName: "square.and.pencil") }.accessibilityLabel("发布公告")
                    Button { Task { await board.refresh() } } label: { Image(systemName: "arrow.clockwise") }.accessibilityLabel("刷新公告板")
                } else {
                    Button { LunaHaptics.selection(); showCreateTriggerSheet = true } label: { Image(systemName: "plus") }.disabled(!triggerStore.isConfigured).accessibilityLabel("新建自动规则")
                    Button { Task { await triggerStore.refresh(filter: .all, silent: false) } } label: { Image(systemName: "arrow.clockwise") }.accessibilityLabel("刷新自动规则")
                }
            }
        }
        .sheet(isPresented: $showPublishSheet) { LunaGroupBoardPublishSheet() }
    }

    private var topSegmentBar: some View {
        HStack(spacing: 4) {
            ForEach(GroupBoardSectionTab.allCases) { tab in
                let sel = activeTab == tab
                Button { LunaHaptics.selection(); withAnimation(.easeInOut(duration: 0.18)) { activeTab = tab } } label: {
                    HStack(spacing: 6) {
                        Text(tab.rawValue).font(.subheadline.weight(sel ? .bold : .medium)).foregroundStyle(sel ? LunaColors.primaryText : LunaColors.secondaryText)
                        if tab == .triggers {
                            let badge: (Int, Color)? = triggerStore.attentionCount > 0 ? (triggerStore.attentionCount, LunaColors.danger) : (triggerStore.waitingCount > 0 ? (triggerStore.waitingCount, LunaColors.warning) : nil)
                            if let (cnt, col) = badge {
                                Text("\(cnt)").font(.caption2.weight(.bold).monospacedDigit()).foregroundStyle(.white).padding(.horizontal, 6).padding(.vertical, 1.5).background(col, in: Capsule())
                            }
                        }
                    }
                    .frame(maxWidth: .infinity).padding(.vertical, 8)
                    .background(sel ? LunaColors.elevatedCard : .clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .shadow(color: sel ? .black.opacity(0.06) : .clear, radius: 3, y: 1)
                }.buttonStyle(.plain)
            }
        }
        .padding(4).background(LunaColors.secondaryBackground, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).stroke(LunaColors.cardBorder, lineWidth: 0.8))
    }

    private var announcementsBody: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                if let err = board.lastError, !err.isEmpty { LunaNoticeBanner(title: "同步提示", message: err, tone: .warning) }
                if !board.devices.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(board.devices) { dev in
                                HStack(spacing: 6) {
                                    Circle().fill(dev.online ? LunaColors.success : LunaColors.secondaryText.opacity(0.5)).frame(width: 7, height: 7)
                                    Text(dev.name).font(.caption.weight(.semibold)).foregroundStyle(LunaColors.primaryText)
                                    Text(dev.onlineLabel).font(.caption2).foregroundStyle(dev.online ? LunaColors.success : LunaColors.secondaryText)
                                }.padding(.horizontal, 10).padding(.vertical, 6).background(LunaColors.elevatedCard, in: Capsule()).overlay(Capsule().stroke(LunaColors.cardBorder, lineWidth: 0.8))
                            }
                        }
                    }
                }
                Picker("筛选", selection: $selectedFilter) {
                    Text("全部（\(board.summary.total)）").tag("all")
                    Text("待跟进（\(board.summary.pending + board.summary.inProgress + board.summary.blocked)）").tag("active")
                    Text("已完成（\(board.summary.done)）").tag("done")
                }.pickerStyle(.segmented)
                if filteredPosts.isEmpty {
                    Text(board.isLoading ? "正在同步公告板数据…" : "当前筛选下暂无公告动态").font(.caption).foregroundStyle(LunaColors.secondaryText).frame(maxWidth: .infinity).padding(.vertical, 28)
                } else {
                    ForEach(filteredPosts) { post in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 6) { LunaStatusBadge(text: post.kindLabel, tone: .neutral); LunaStatusBadge(text: post.statusLabel, tone: post.statusTone); Spacer(); Text(post.targetName).font(.caption2).foregroundStyle(LunaColors.secondaryText) }
                            Text(post.title).font(.subheadline.weight(.semibold)).foregroundStyle(LunaColors.primaryText)
                            if !post.summary.isEmpty { Text(post.summary).font(.caption).foregroundStyle(LunaColors.secondaryText).fixedSize(horizontal: false, vertical: true) }
                            HStack { Text("发布：\(post.senderName)").font(.caption2).foregroundStyle(LunaColors.secondaryText); Spacer(); Text(post.updatedAt.prefix(16)).font(.caption2.monospacedDigit()).foregroundStyle(LunaColors.secondaryText) }
                        }.padding(12).background(LunaColors.elevatedCard, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(LunaColors.cardBorder, lineWidth: 0.8))
                    }
                }
            }.padding(.horizontal, 16).padding(.top, 6).padding(.bottom, 16).lunaReadableWidth(960)
        }.background(LunaColors.groupedBackground.ignoresSafeArea()).refreshable { await board.refresh() }
    }
}

private struct LunaGroupBoardPublishSheet: View {
    @Environment(\.dismiss) private var dismiss; private var board = LunaGroupBoardStore.shared
    @State private var title = ""; @State private var summary = ""; @State private var kind = "announcement"; @State private var targetId = "all"
    var body: some View {
        NavigationStack {
            Form {
                Section("类型与目标设备") {
                    Picker("类型", selection: $kind) { Text("集团公告").tag("announcement"); Text("设备派单").tag("task"); Text("重要告警").tag("alert") }
                    Picker("目标设备", selection: $targetId) { Text("全体设备").tag("all"); ForEach(board.devices) { Text($0.name).tag($0.id) } }
                }
                Section("内容") { TextField("标题（一句话说清事项）", text: $title); TextField("补充说明（可选）", text: $summary, axis: .vertical).lineLimit(3...6) }
                if let err = board.lastError, !err.isEmpty { Section { Text(err).font(.caption).foregroundStyle(LunaColors.danger) } }
            }
            .navigationTitle("发布集团动态").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(board.isPosting ? "发布中…" : "发布") { Task { if await board.publishPost(title: title, summary: summary, kind: kind, targetId: targetId) { dismiss() } } }
                        .disabled(board.isPosting || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}
