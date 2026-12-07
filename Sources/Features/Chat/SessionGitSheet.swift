import Foundation
import Observation
import SwiftUI

// MARK: - 会话 Git 数据模型与局部 @Observable Store

public struct SessionGitChangedFile: Decodable, Equatable, Identifiable, Sendable {
    public let path, status: String; public let staged: Bool
    public var id: String { "\(status)|\(staged)|\(path)" }
    enum CodingKeys: String, CodingKey { case path, status, staged }
    public init(path: String, status: String, staged: Bool = false) { self.path = path; self.status = status; self.staged = staged }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        path = (try? c.decode(String.self, forKey: .path)) ?? ""; status = (try? c.decode(String.self, forKey: .status)) ?? "M"; staged = (try? c.decode(Bool.self, forKey: .staged)) ?? false
    }
    public var badgeText: String {
        let s = status.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if s == "??" || s == "?" || s.contains("A") { return "增" }
        if s.contains("D") { return "删" }; if s.contains("R") { return "移" }; if s.contains("U") { return "冲" }; return "改"
    }
    var badgeTone: LunaTone { switch badgeText { case "增": .success; case "删", "冲": .danger; case "移": .accent; default: .warning } }
    public var fileName: String { path.split(separator: "/").last.map(String.init) ?? path }
    public var directoryPath: String? { let p = path.split(separator: "/"); return p.count > 1 ? p.dropLast().joined(separator: "/") : nil }
}

public struct SessionGitCommit: Decodable, Equatable, Identifiable, Sendable {
    public let hash, shortHash, message, author, relativeTime: String
    public var id: String { hash.isEmpty ? "\(shortHash)-\(message)" : hash }
    enum CodingKeys: String, CodingKey { case hash, shortHash, message, author, relativeTime }
    private static let timeUnitMap = [("sec", "秒前"), ("min", "分钟前"), ("hour", "小时前"), ("day", "天前"), ("week", "周前"), ("month", "个月前"), ("year", "年前")]

    public var localizedRelativeTime: String {
        let raw = relativeTime.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty, !LunaWorkNoiseFilter.containsCJK(raw) else { return raw }
        let lower = raw.lowercased()
        if lower == "just now" || lower == "now" { return "刚刚" }
        if lower == "yesterday" { return "昨天" }
        let parts = lower.split(separator: " ")
        if parts.count >= 2, let n = Int(parts[0]), let hit = Self.timeUnitMap.first(where: { parts[1].hasPrefix($0.0) }) { return "\(n) \(hit.1)" }
        return raw
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        hash = (try? c.decode(String.self, forKey: .hash)) ?? ""; shortHash = (try? c.decode(String.self, forKey: .shortHash)) ?? String(hash.prefix(7))
        message = (try? c.decode(String.self, forKey: .message)) ?? ""; author = (try? c.decode(String.self, forKey: .author)) ?? ""; relativeTime = (try? c.decode(String.self, forKey: .relativeTime)) ?? ""
    }
}

public struct SessionGitStatusResponse: Decodable, Equatable, Sendable {
    public let ok, isGitRepo, dirty: Bool; public let repoName, branch: String; public let ahead, behind: Int
    public let changedFiles: [SessionGitChangedFile]; public let recentCommits: [SessionGitCommit]; public let branches: [String]; public let error: String?
    enum CodingKeys: String, CodingKey { case ok, isGitRepo, repoName, branch, ahead, behind, dirty, changedFiles, recentCommits, branches, error }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ok = (try? c.decode(Bool.self, forKey: .ok)) ?? false; isGitRepo = (try? c.decode(Bool.self, forKey: .isGitRepo)) ?? false
        repoName = (try? c.decode(String.self, forKey: .repoName)) ?? ""; branch = (try? c.decode(String.self, forKey: .branch)) ?? ""
        ahead = (try? c.decode(Int.self, forKey: .ahead)) ?? 0; behind = (try? c.decode(Int.self, forKey: .behind)) ?? 0; dirty = (try? c.decode(Bool.self, forKey: .dirty)) ?? false
        changedFiles = (try? c.decode([SessionGitChangedFile].self, forKey: .changedFiles)) ?? []; recentCommits = (try? c.decode([SessionGitCommit].self, forKey: .recentCommits)) ?? []
        branches = (try? c.decode([String].self, forKey: .branches)) ?? []; error = try? c.decode(String.self, forKey: .error)
    }
    public var changedCount: Int { changedFiles.count }
    public var compactBranchLabel: String { let b = branch.trimmingCharacters(in: .whitespacesAndNewlines); return b.isEmpty ? "HEAD" : (b.count <= 16 ? b : String(b.prefix(15)) + "…") }
}

public struct SessionGitDiffResponse: Decodable, Equatable, Sendable {
    public let ok, truncated: Bool; public let path, diff: String; public let error: String?
    enum CodingKeys: String, CodingKey { case ok, path, diff, truncated, error }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ok = (try? c.decode(Bool.self, forKey: .ok)) ?? false; path = (try? c.decode(String.self, forKey: .path)) ?? ""
        diff = (try? c.decode(String.self, forKey: .diff)) ?? ""; truncated = (try? c.decode(Bool.self, forKey: .truncated)) ?? false; error = try? c.decode(String.self, forKey: .error)
    }
}

private struct SessionGitActionResponse: Decodable, Sendable { let ok: Bool?; let message, output, error: String? }

@MainActor
@Observable
public final class SessionGitStore {
    public var status: SessionGitStatusResponse? = nil; public var isLoading = false; public var isPerformingAction = false
    public var activeActionLabel: String? = nil; public var loadError: String? = nil; public var actionToast: LunaContextActionFeedback? = nil
    @ObservationIgnored private var currentBotId = ""; @ObservationIgnored private var currentThreadId: String? = nil; @ObservationIgnored private var toastDismissTask: Task<Void, Never>? = nil

    public init() {}
    public var isGitRepo: Bool { status?.ok == true && status?.isGitRepo == true }
    public var isDefinitelyNotGitRepo: Bool { status?.ok == true && status?.isGitRepo == false }
    private var connection: (baseURL: String, token: String)? {
        let m = LunaMausBotStore.shared, url = m.baseURL.trimmingCharacters(in: .whitespacesAndNewlines), tok = m.resolvedToken
        return (!url.isEmpty && !tok.isEmpty) ? (url, tok) : nil
    }

    public func load(botId: String, threadId: String?, force: Bool = false) async {
        let clean = botId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { status = nil; return }
        if clean != currentBotId || threadId != currentThreadId { status = nil; loadError = nil }
        currentBotId = clean; currentThreadId = threadId
        guard let conn = connection, (!isLoading || force) else { return }
        isLoading = true; loadError = nil; defer { isLoading = false }
        let items = threadId.flatMap { $0.isEmpty ? nil : [URLQueryItem(name: "threadId", value: $0)] } ?? []
        do {
            let decoded = try await APIClient.shared.getDecoded(SessionGitStatusResponse.self, baseURL: conn.baseURL, token: conn.token, path: Self.buildPath(botId: clean, suffix: "/git", queryItems: items), timeout: 15, coalesce: !force)
            guard currentBotId == clean, currentThreadId == threadId else { return }
            status = decoded; if !decoded.ok, let err = decoded.error, !err.isEmpty { loadError = err }
        } catch {
            guard currentBotId == clean, currentThreadId == threadId else { return }
            loadError = APIClient.friendlyErrorMessage(error)
        }
    }

    public func fetchDiff(filePath: String?) async -> Result<SessionGitDiffResponse, Error> {
        guard let conn = connection, !currentBotId.isEmpty else { return .failure(APIClient.ClientError.invalidURL("未配置服务地址或会话信息")) }
        var items: [URLQueryItem] = []
        if let tid = currentThreadId, !tid.isEmpty { items.append(.init(name: "threadId", value: tid)) }
        if let fp = filePath, !fp.isEmpty { items.append(.init(name: "path", value: fp)) }
        do { return .success(try await APIClient.shared.getDecoded(SessionGitDiffResponse.self, baseURL: conn.baseURL, token: conn.token, path: Self.buildPath(botId: currentBotId, suffix: "/git/diff", queryItems: items), timeout: 18, coalesce: false)) }
        catch { return .failure(error) }
    }

    public func performAction(action: String, label: String, message: String? = nil, branch: String? = nil) async -> Bool {
        guard !isPerformingAction else { return false }
        guard let conn = connection, !currentBotId.isEmpty else { showToast(.init(message: "未连接到服务，无法执行操作", isError: true)); return false }
        isPerformingAction = true; activeActionLabel = label; defer { isPerformingAction = false; activeActionLabel = nil }
        var body: [String: Any] = ["action": action]
        if let tid = currentThreadId, !tid.isEmpty { body["threadId"] = tid }
        if let msg = message?.trimmingCharacters(in: .whitespacesAndNewlines), !msg.isEmpty { body["message"] = msg }
        if let br = branch?.trimmingCharacters(in: .whitespacesAndNewlines), !br.isEmpty { body["branch"] = br }
        do {
            let (data, http) = try await APIClient.shared.send(baseURL: conn.baseURL, token: conn.token, path: Self.buildPath(botId: currentBotId, suffix: "/git/action", queryItems: []), method: "POST", jsonBody: body, timeout: 35)
            let decoded = try? LunaJSON.decoder.decode(SessionGitActionResponse.self, from: data)
            if (200...299).contains(http.statusCode), (decoded?.ok ?? true) {
                let defMsg = ["commit": "已提交本地改动", "pull": "已拉取远端更新", "push": "已推送到远端", "checkout": branch.map { "已切换到分支 \($0)" } ?? "已切换分支"][action] ?? "操作已完成"
                showToast(.init(message: Self.firstNonEmpty(decoded?.message, defMsg), isError: false))
                await load(botId: currentBotId, threadId: currentThreadId, force: true); return true
            }
            showToast(.init(message: Self.firstNonEmpty(decoded?.error, decoded?.message, String(data: data.prefix(180), encoding: .utf8), "操作失败"), isError: true))
            return false
        } catch { showToast(.init(message: APIClient.friendlyErrorMessage(error), isError: true)); return false }
    }

    public func showToast(_ feedback: LunaContextActionFeedback) {
        toastDismissTask?.cancel(); withAnimation(.spring(response: 0.28, dampingFraction: 0.88)) { actionToast = feedback }
        toastDismissTask = Task { try? await Task.sleep(for: .seconds(3.0)); guard !Task.isCancelled else { return }; withAnimation(.easeOut(duration: 0.2)) { actionToast = nil } }
    }
    public func dismissToast() { toastDismissTask?.cancel(); withAnimation(.easeOut(duration: 0.18)) { actionToast = nil } }

    private static func buildPath(botId: String, suffix: String, queryItems: [URLQueryItem]) -> String {
        let enc = botId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? botId
        var comps = URLComponents(); comps.path = "/api/bots/\(enc)\(suffix)"; if !queryItems.isEmpty { comps.queryItems = queryItems }
        return comps.string ?? "/api/bots/\(enc)\(suffix)"
    }
    private static func firstNonEmpty(_ candidates: String?...) -> String {
        candidates.compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.first { !$0.isEmpty } ?? ""
    }
}

// MARK: - 顶栏 Git 状态按钮 & 面板 Sheet & Diff 视图

public struct SessionGitToolbarButton: View {
    let botId: String, threadId: String?; var showLeadingSeparator = false
    private var maus = LunaMausBotStore.shared
    @State private var gitStore = SessionGitStore(); @State private var showSheet = false

    public init(botId: String, threadId: String?, showLeadingSeparator: Bool = false) {
        self.botId = botId; self.threadId = threadId; self.showLeadingSeparator = showLeadingSeparator
    }
    private var taskKey: String { "\(botId)|\(threadId ?? "")|\(maus.baseURL)|\(!maus.resolvedToken.isEmpty)" }
    private var hasDirtyChanges: Bool { gitStore.isGitRepo && ((gitStore.status?.changedCount ?? 0) > 0 || gitStore.status?.dirty == true) }

    public var body: some View {
        Group {
            if !gitStore.isDefinitelyNotGitRepo {
                HStack(spacing: 6) {
                    if showLeadingSeparator { Text("·").font(.caption2).foregroundStyle(LunaColors.secondaryText.opacity(0.6)) }
                    Button { showSheet = true } label: {
                        HStack(spacing: 5) {
                            if gitStore.isGitRepo, let s = gitStore.status {
                                Text("⎇ \(s.compactBranchLabel)").font(.caption2.weight(.semibold)).foregroundStyle(LunaColors.primaryText).lineLimit(1)
                                Text("·").font(.caption2).foregroundStyle(LunaColors.secondaryText.opacity(0.65))
                                if s.changedCount > 0 { Text("\(s.changedCount)改动").font(.caption2.weight(.semibold)).foregroundStyle(LunaColors.warning).lineLimit(1) }
                                else if s.dirty { Text("有改动").font(.caption2.weight(.semibold)).foregroundStyle(LunaColors.warning).lineLimit(1) }
                                else if s.ahead == 0 && s.behind == 0 { Text("已同步").font(.caption2.weight(.medium)).foregroundStyle(LunaColors.success).lineLimit(1) }
                                if s.ahead > 0 { Text("↑\(s.ahead)").font(.caption2.weight(.semibold)).foregroundStyle(LunaColors.accent).lineLimit(1) }
                                if s.behind > 0 { Text("↓\(s.behind)").font(.caption2.weight(.semibold)).foregroundStyle(LunaColors.warning).lineLimit(1) }
                            } else if gitStore.loadError != nil || gitStore.status?.ok == false {
                                Text("⎇ Git").font(.caption2.weight(.semibold)).foregroundStyle(LunaColors.primaryText).lineLimit(1)
                                Text("· 点此查看").font(.caption2.weight(.medium)).foregroundStyle(LunaColors.secondaryText).lineLimit(1)
                            } else { Text("⎇ Git…").font(.caption2.weight(.medium)).foregroundStyle(LunaColors.secondaryText).lineLimit(1) }
                            Image(systemName: "chevron.right").font(.system(size: 8.5, weight: .bold)).foregroundStyle(LunaColors.secondaryText.opacity(0.85))
                        }
                        .padding(.horizontal, 9).padding(.vertical, 4.5)
                        .background(Capsule(style: .continuous).fill(hasDirtyChanges ? LunaColors.warning.opacity(0.12) : LunaColors.secondaryBackground))
                        .overlay(Capsule(style: .continuous).stroke(hasDirtyChanges ? LunaColors.warning.opacity(0.35) : LunaColors.separator.opacity(0.65), lineWidth: 0.8))
                        .fixedSize(horizontal: true, vertical: false)
                    }.buttonStyle(.plain).accessibilityLabel(gitStore.isGitRepo ? "Git 分支 \(gitStore.status?.branch ?? "")，点击查看详情" : "查看 Git 仓库状态")
                }
            }
        }
        .task(id: taskKey) { await gitStore.load(botId: botId, threadId: threadId, force: false) }
        .sheet(isPresented: $showSheet) { SessionGitSheet(store: gitStore, botId: botId, threadId: threadId).presentationDetents([.medium, .large]).presentationDragIndicator(.visible) }
    }
}

struct SessionGitSheet: View {
    let store: SessionGitStore, botId: String, threadId: String?
    @Environment(\.dismiss) private var dismiss
    @State private var showCommitAlert = false; @State private var commitMessage = ""

    var body: some View {
        NavigationStack {
            ZStack(alignment: .top) {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 14) {
                        if let err = store.loadError, !err.isEmpty { LunaNoticeBanner(title: "读取 Git 状态失败", message: err, tone: .warning) }
                        if let status = store.status { repoHeaderCard(status); changedFilesSection(status); recentCommitsSection(status) }
                        else if store.isLoading { HStack(spacing: 10) { ProgressView(); Text("正在读取仓库状态…").font(.subheadline).foregroundStyle(LunaColors.secondaryText) }.frame(maxWidth: .infinity).padding(.vertical, 40) }
                        else { LunaNoticeBanner(title: "未检测到 Git 仓库", message: "当前会话工作目录不是 Git 仓库或暂不可用。", tone: .neutral) }
                    }.padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 20)
                }.background(LunaColors.background).refreshable { await store.load(botId: botId, threadId: threadId, force: true) }

                if let toast = store.actionToast {
                    LunaContextToastPill(feedback: toast) { store.dismissToast() }.padding(.top, 10).padding(.horizontal, 16).transition(.move(edge: .top).combined(with: .opacity)).zIndex(10)
                }
            }
            .navigationTitle("Git 面板").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Button { Task { await store.load(botId: botId, threadId: threadId, force: true) } } label: { if store.isLoading { ProgressView().controlSize(.small) } else { Image(systemName: "arrow.clockwise") } }
                        .disabled(store.isLoading || store.isPerformingAction).accessibilityLabel("刷新 Git 状态")
                }
            }
            .safeAreaInset(edge: .bottom) { if let s = store.status, s.isGitRepo { bottomActionBar(s) } }
            .alert("提交本地改动", isPresented: $showCommitAlert) {
                TextField("输入提交说明（例如：修复顶栏布局）", text: $commitMessage)
                Button("提交") {
                    let msg = commitMessage.trimmingCharacters(in: .whitespacesAndNewlines); guard !msg.isEmpty else { return }; commitMessage = ""
                    Task { _ = await store.performAction(action: "commit", label: "提交中…", message: msg) }
                }
                Button("取消", role: .cancel) {}
            } message: { Text("将当前工作区的未提交改动一次性提交到本地分支。") }
            .task { await store.load(botId: botId, threadId: threadId, force: true) }
        }
    }

    private func repoHeaderCard(_ status: SessionGitStatusResponse) -> some View {
        let branches = status.branches.isEmpty ? [status.branch].filter { !$0.isEmpty } : status.branches
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "folder.fill").font(.subheadline).foregroundStyle(LunaColors.accent)
                Text(status.repoName.isEmpty ? "当前仓库" : status.repoName).font(.headline.weight(.semibold)).foregroundStyle(LunaColors.primaryText).lineLimit(1); Spacer(minLength: 6)
                if status.ahead > 0 { LunaStatusBadge(text: "↑\(status.ahead)", tone: .accent) }
                if status.behind > 0 { LunaStatusBadge(text: "↓\(status.behind)", tone: .warning) }
                if status.ahead == 0 && status.behind == 0 { LunaStatusBadge(text: "已同步", tone: .success) }
            }
            HStack(spacing: 8) {
                Menu {
                    Section("切换本地分支") {
                        ForEach(branches, id: \.self) { br in
                            Button { guard br != status.branch else { return }; Task { _ = await store.performAction(action: "checkout", label: "切换分支…", branch: br) } } label: {
                                Label(br, systemImage: br == status.branch ? "checkmark" : "arrow.triangle.branch")
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 5) {
                        Text("⎇ \(status.branch.isEmpty ? "HEAD" : status.branch)").font(.subheadline.weight(.medium)).foregroundStyle(LunaColors.accent).lineLimit(1)
                        Image(systemName: "chevron.down").font(.system(size: 10, weight: .bold)).foregroundStyle(LunaColors.accent)
                    }.padding(.horizontal, 10).padding(.vertical, 5).background(LunaColors.accent.opacity(0.12), in: Capsule())
                }.disabled(store.isPerformingAction || branches.count <= 1)
                Spacer(minLength: 4)
                Text(status.changedCount > 0 ? "\(status.changedCount) 个未提交改动" : "工作区干净").font(.caption).foregroundStyle(status.changedCount > 0 ? LunaColors.warning : LunaColors.secondaryText)
            }
        }.padding(14).background(LunaColors.secondaryBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(LunaColors.separator.opacity(0.6), lineWidth: 1))
    }

    private func changedFilesSection(_ status: SessionGitStatusResponse) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("未提交改动").font(.subheadline.weight(.semibold)).foregroundStyle(LunaColors.primaryText)
                if status.changedCount > 0 { Text("\(status.changedCount)").font(.caption2.weight(.bold)).foregroundStyle(LunaColors.warning).padding(.horizontal, 6).padding(.vertical, 2).background(LunaColors.warning.opacity(0.14), in: Capsule()) }
                Spacer()
                if status.changedCount > 1 { NavigationLink("查看全部改动") { SessionGitDiffView(store: store, filePath: nil, title: "全部改动对比") }.font(.caption.weight(.medium)).foregroundStyle(LunaColors.accent) }
            }
            if status.changedFiles.isEmpty {
                Label("暂无未提交改动", systemImage: "checkmark.circle.fill").font(.subheadline).foregroundStyle(LunaColors.secondaryText).frame(maxWidth: .infinity, alignment: .leading).padding(14).background(LunaColors.secondaryBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(status.changedFiles.enumerated()), id: \.element.id) { idx, file in
                        NavigationLink { SessionGitDiffView(store: store, filePath: file.path, title: file.fileName) } label: {
                            HStack(spacing: 10) {
                                Text(file.badgeText).font(.caption2.weight(.bold).monospaced()).foregroundStyle(file.badgeTone.foreground).frame(width: 22, height: 22).background(file.badgeTone.background, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 6) {
                                        Text(file.fileName).font(.subheadline.weight(.medium)).foregroundStyle(LunaColors.primaryText).lineLimit(1)
                                        if file.staged { Text("已暂存").font(.system(size: 10, weight: .semibold)).foregroundStyle(LunaColors.success).padding(.horizontal, 5).padding(.vertical, 1).background(LunaColors.success.opacity(0.14), in: Capsule()) }
                                    }
                                    if let dir = file.directoryPath { Text(dir).font(.caption2).foregroundStyle(LunaColors.secondaryText).lineLimit(1).truncationMode(.middle) }
                                }
                                Spacer(minLength: 4); Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(LunaColors.secondaryText.opacity(0.7))
                            }.padding(.horizontal, 12).padding(.vertical, 10).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                        if idx < status.changedFiles.count - 1 { Divider().padding(.leading, 44) }
                    }
                }.background(LunaColors.secondaryBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous)).overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(LunaColors.separator.opacity(0.55), lineWidth: 1))
            }
        }
    }

    private func recentCommitsSection(_ status: SessionGitStatusResponse) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("最近提交").font(.subheadline.weight(.semibold)).foregroundStyle(LunaColors.primaryText)
            if status.recentCommits.isEmpty {
                Text("暂无提交记录").font(.subheadline).foregroundStyle(LunaColors.secondaryText).frame(maxWidth: .infinity, alignment: .leading).padding(14).background(LunaColors.secondaryBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(status.recentCommits.enumerated()), id: \.element.id) { idx, commit in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(commit.message.isEmpty ? "(无提交说明)" : commit.message).font(.subheadline.weight(.medium)).foregroundStyle(LunaColors.primaryText).lineLimit(2)
                            HStack(spacing: 8) {
                                Text(commit.shortHash).font(.caption2.weight(.semibold).monospaced()).foregroundStyle(LunaColors.accent).padding(.horizontal, 6).padding(.vertical, 2).background(LunaColors.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                                if !commit.author.isEmpty { Text(commit.author).font(.caption2).foregroundStyle(LunaColors.secondaryText).lineLimit(1) }
                                Spacer(minLength: 4)
                                if !commit.relativeTime.isEmpty { Text(commit.localizedRelativeTime).font(.caption2).foregroundStyle(LunaColors.secondaryText) }
                            }
                        }.padding(.horizontal, 12).padding(.vertical, 10)
                        if idx < status.recentCommits.count - 1 { Divider().padding(.leading, 12) }
                    }
                }.background(LunaColors.secondaryBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous)).overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(LunaColors.separator.opacity(0.55), lineWidth: 1))
            }
        }
    }

    private func bottomActionBar(_ status: SessionGitStatusResponse) -> some View {
        let canCommit = (status.dirty || status.changedCount > 0) && !store.isPerformingAction
        return VStack(spacing: 0) {
            Divider()
            HStack(spacing: 10) {
                Button { showCommitAlert = true } label: {
                    HStack(spacing: 5) {
                        if store.isPerformingAction && store.activeActionLabel == "提交中…" { ProgressView().controlSize(.mini) } else { Image(systemName: "checkmark.circle") }
                        Text("提交改动").font(.subheadline.weight(.semibold))
                    }.frame(maxWidth: .infinity).padding(.vertical, 10).foregroundStyle(.white).background(canCommit ? LunaColors.accent : LunaColors.secondaryText.opacity(0.35), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }.buttonStyle(.plain).disabled(!canCommit)
                gitSecondaryActionButton(icon: "arrow.down", title: status.behind > 0 ? "拉取 ↓\(status.behind)" : "拉取", busyLabel: "拉取中…", highlight: false) { Task { _ = await store.performAction(action: "pull", label: "拉取中…") } }
                gitSecondaryActionButton(icon: "arrow.up", title: status.ahead > 0 ? "推送 ↑\(status.ahead)" : "推送", busyLabel: "推送中…", highlight: status.ahead > 0) { Task { _ = await store.performAction(action: "push", label: "推送中…") } }
            }.padding(.horizontal, 16).padding(.vertical, 10).background(LunaColors.background)
        }
    }

    private func gitSecondaryActionButton(icon: String, title: String, busyLabel: String, highlight: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if store.isPerformingAction && store.activeActionLabel == busyLabel { ProgressView().controlSize(.mini) } else { Image(systemName: icon) }
                Text(title).font(.subheadline.weight(.medium))
            }.padding(.horizontal, 14).padding(.vertical, 10).foregroundStyle(highlight ? LunaColors.accent : LunaColors.primaryText)
                .background(LunaColors.secondaryBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(highlight ? LunaColors.accent.opacity(0.5) : LunaColors.separator, lineWidth: 1))
        }.buttonStyle(.plain).disabled(store.isPerformingAction)
    }
}

private struct SessionGitDiffView: View {
    let store: SessionGitStore, filePath: String?, title: String
    @State private var isLoading = true; @State private var diffText = ""; @State private var diffLines: [String] = []
    @State private var isTruncated = false; @State private var errorMessage: String? = nil; @State private var copied = false

    var body: some View {
        Group {
            if isLoading { VStack(spacing: 10) { ProgressView(); Text("正在加载改动详情…").font(.subheadline).foregroundStyle(LunaColors.secondaryText) }.frame(maxWidth: .infinity, maxHeight: .infinity) }
            else if let err = errorMessage, !err.isEmpty { VStack { LunaNoticeBanner(title: "无法加载改动详情", message: err, tone: .warning).padding(16); Spacer() } }
            else if diffText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                VStack(spacing: 8) { Image(systemName: "doc.text").font(.title2).foregroundStyle(LunaColors.secondaryText); Text("该文件暂无文本差异（可能是新增空文件或二进制文件）").font(.subheadline).foregroundStyle(LunaColors.secondaryText).multilineTextAlignment(.center) }.padding(24).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView([.vertical, .horizontal]) {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        if let fp = filePath, !fp.isEmpty { Text(fp).font(.caption2.monospaced()).foregroundStyle(LunaColors.secondaryText).padding(.horizontal, 12).padding(.vertical, 8) }
                        if isTruncated { Text("内容较长，仅展示前段差异").font(.caption2.weight(.medium)).foregroundStyle(LunaColors.warning).padding(.horizontal, 12).padding(.bottom, 6) }
                        ForEach(Array(diffLines.enumerated()), id: \.offset) { _, line in
                            let st = lineStyle(for: line)
                            Text(line.isEmpty ? " " : line).font(.system(size: 12, weight: st.isBold ? .semibold : .regular, design: .monospaced))
                                .foregroundStyle(st.foreground).padding(.horizontal, 12).padding(.vertical, 2).frame(maxWidth: .infinity, alignment: .leading).background(st.background)
                        }
                    }.frame(minWidth: 360, alignment: .leading).padding(.bottom, 20)
                }
            }
        }
        .background(LunaColors.background).navigationTitle(title).navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { LunaClipboard.copy(diffText); copied = true; Task { try? await Task.sleep(for: .seconds(1.8)); copied = false } } label: { Image(systemName: copied ? "checkmark" : "doc.on.doc") }
                    .disabled(diffText.isEmpty).accessibilityLabel("复制改动详情")
            }
        }
        .task { await loadDiff() }
    }

    private func loadDiff() async {
        isLoading = true; errorMessage = nil
        let res = await store.fetchDiff(filePath: filePath); isLoading = false
        switch res {
        case .success(let resp):
            if resp.ok {
                diffText = resp.diff; isTruncated = resp.truncated
                diffLines = await Task.detached(priority: .userInitiated) { resp.diff.components(separatedBy: .newlines) }.value
            } else { errorMessage = resp.error ?? "服务端未能读取差异" }
        case .failure(let err): errorMessage = APIClient.friendlyErrorMessage(err)
        }
    }

    private func lineStyle(for line: String) -> (foreground: Color, background: Color, isBold: Bool) {
        if line.hasPrefix("@@") { return (LunaColors.accent, LunaColors.accent.opacity(0.10), true) }
        if line.hasPrefix("+++") || line.hasPrefix("---") || line.hasPrefix("diff --git") || line.hasPrefix("index ") { return (LunaColors.secondaryText, LunaColors.secondaryBackground, true) }
        if line.hasPrefix("+") { return (LunaColors.success, LunaColors.success.opacity(0.14), false) }
        if line.hasPrefix("-") { return (LunaColors.danger, LunaColors.danger.opacity(0.14), false) }
        return (LunaColors.primaryText, .clear, false)
    }
}
