import Foundation
import Observation

// MARK: - 3. 视频项目真值 Store（精准对接 GET /api/video-studio/projects 与 /:id + 静默降级）

@MainActor
@Observable
public final class LunaVideoProjectStore {
    public static let shared = LunaVideoProjectStore()

    public private(set) var projects: [LunaVideoProjectSnapshot] = []
    public private(set) var detailsById: [String: LunaVideoProjectSnapshot] = [:]
    public var selectedProjectId: String? = nil
    public private(set) var isLoading = false
    public private(set) var isEndpointAvailable = true
    public private(set) var lastLoadError: String? = nil
    public private(set) var lastRefreshedAt: Date? = nil

    private var lastLoadedThreadId: String = ""

    private init() {}

    public var activeProject: LunaVideoProjectSnapshot? {
        let targetId = selectedProjectId ?? projects.first?.projectId
        guard let targetId else { return nil }
        return detailsById[targetId] ?? projects.first(where: { $0.projectId == targetId })
    }

    public var hasWaitingApprovalProject: Bool {
        projects.contains(where: \.isWaitingApproval)
    }

    public func selectProject(_ projectId: String) {
        selectedProjectId = projectId
        // 先用本地缓存秒开，同时后台静默强制校验最新快照，确保手机端/Mac端分镜与成片实时同步
        Task { await loadProjectDetail(projectId: projectId, force: true) }
    }

    public func refresh(threadId: String? = nil, force: Bool = false) async {
        let maus = LunaMausBotStore.shared
        let baseURL = APIClient.trimBaseURL(maus.baseURL)
        let token = maus.resolvedToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !baseURL.isEmpty, !token.isEmpty else { return }
        if isLoading && !force { return }

        isLoading = true
        defer { isLoading = false }

        let tid = (threadId ?? lastLoadedThreadId).trimmingCharacters(in: .whitespacesAndNewlines)
        if !tid.isEmpty { lastLoadedThreadId = tid }

        do {
            let data = try await APIClient.shared.getData(
                baseURL: baseURL,
                token: token,
                path: "/api/video-studio/projects",
                timeout: 15,
                coalesce: !force
            )
            let decoded = try LunaJSON.decoder.decode(LunaVideoActiveProjectsResponse.self, from: data)
            isEndpointAvailable = true
            lastLoadError = nil
            lastRefreshedAt = Date()
            if projects != decoded.projects {
                projects = decoded.projects
            }
            let validIds = Set(decoded.projects.map(\.projectId))
            detailsById = detailsById.filter { validIds.contains($0.key) }

            let nextSelected: String?
            if let currentId = selectedProjectId, decoded.projects.contains(where: { $0.projectId == currentId }) {
                nextSelected = currentId
            } else {
                nextSelected = decoded.activeProject?.projectId ?? decoded.projects.first?.projectId
            }
            if selectedProjectId != nextSelected {
                selectedProjectId = nextSelected
            }
            if let nextSelected {
                let summary = decoded.projects.first(where: { $0.projectId == nextSelected })
                let detailStale = Self.isDetailCacheStale(cached: detailsById[nextSelected], summary: summary)
                await loadProjectDetail(projectId: nextSelected, force: force || detailStale)
            }
        } catch let APIClient.ClientError.httpStatus(code, _) where code == 404 || code == 501 {
            // 旧版电脑端尚未升级视频工坊接口时静默降级，绝不弹报错框
            isEndpointAvailable = false
            lastLoadError = nil
            projects = []
            detailsById = [:]
            selectedProjectId = nil
        } catch {
            lastLoadError = "视频项目暂时没刷新出来，点右上角重试即可"
        }
    }

    public func loadProjectDetail(projectId: String, force: Bool = false) async {
        let maus = LunaMausBotStore.shared
        let baseURL = APIClient.trimBaseURL(maus.baseURL)
        let token = maus.resolvedToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !baseURL.isEmpty, !token.isEmpty, !projectId.isEmpty else { return }
        if !force, let cached = detailsById[projectId], !cached.segments.isEmpty || !cached.stages.isEmpty || !cached.scripts.isEmpty { return }
        let encId = projectId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? projectId
        do {
            let data = try await APIClient.shared.getData(
                baseURL: baseURL,
                token: token,
                path: "/api/video-studio/projects/\(encId)",
                timeout: 18,
                coalesce: !force
            )
            let env = try LunaJSON.decoder.decode(LunaVideoProjectDetailEnvelope.self, from: data)
            if let detail = env.project, detailsById[projectId] != detail {
                detailsById[projectId] = detail
            }
        } catch {
            LunaLog.network.debug("videoStudio detail fetch ignored error: \(error.localizedDescription, privacy: .public)")
        }
    }

    public func handleSSEProjectEvent() {
        Task { await refresh(threadId: lastLoadedThreadId, force: true) }
    }

    /// 比较列表摘要与本地详情缓存，避免后端清空 castOptions 或推进阶段后旧缓存残留
    public static func isDetailCacheStale(cached: LunaVideoProjectSnapshot?, summary: LunaVideoProjectSnapshot?) -> Bool {
        guard let cached else { return true }
        guard let summary else { return false }
        if cached.updatedAt != summary.updatedAt { return true }
        if cached.currentStageId != summary.currentStageId { return true }
        if cached.gateStatus != summary.gateStatus { return true }
        if cached.waitingApproval != summary.waitingApproval { return true }
        if cached.statusLine != summary.statusLine { return true }
        if !summary.castOptions.isEmpty && cached.castOptions != summary.castOptions { return true }
        if !summary.sceneOptions.isEmpty && cached.sceneOptions != summary.sceneOptions { return true }
        if summary.lookbook != nil && cached.lookbook != summary.lookbook { return true }
        return false
    }

    /// 乐观更新某项目的定妆照选中态（返回旧快照以便发送失败时回滚）
    @discardableResult
    public func applyOptimisticCastSelection(projectId: String, castId: String) -> LunaVideoProjectSnapshot? {
        let previous = detailsById[projectId] ?? projects.first(where: { $0.projectId == projectId })
        if let existingDetail = detailsById[projectId] {
            detailsById[projectId] = existingDetail.applyingSelectedCast(castId: castId)
        }
        if let idx = projects.firstIndex(where: { $0.projectId == projectId }) {
            projects[idx] = projects[idx].applyingSelectedCast(castId: castId)
        }
        return previous
    }

    /// 乐观更新某项目的场景动态背景参考选中态（返回旧快照以便发送失败时回滚）
    @discardableResult
    public func applyOptimisticSceneSelection(projectId: String, sceneId: String) -> LunaVideoProjectSnapshot? {
        let previous = detailsById[projectId] ?? projects.first(where: { $0.projectId == projectId })
        if let existingDetail = detailsById[projectId] {
            detailsById[projectId] = existingDetail.applyingSelectedScene(sceneId: sceneId)
        }
        if let idx = projects.firstIndex(where: { $0.projectId == projectId }) {
            projects[idx] = projects[idx].applyingSelectedScene(sceneId: sceneId)
        }
        return previous
    }

    /// 发送失败时恢复定妆照选中前的快照
    public func restoreProjectSnapshot(_ snapshot: LunaVideoProjectSnapshot) {
        if detailsById[snapshot.projectId] != nil {
            detailsById[snapshot.projectId] = snapshot
        }
        if let idx = projects.firstIndex(where: { $0.projectId == snapshot.projectId }) {
            projects[idx] = snapshot
        }
    }

    private static let pathSegmentAllowed: CharacterSet = {
        var set = CharacterSet.urlPathAllowed
        set.remove(charactersIn: "/?#")
        return set
    }()

    private static func encodePathSegment(_ raw: String) -> String {
        raw.addingPercentEncoding(withAllowedCharacters: pathSegmentAllowed) ?? raw
    }

    /// 单镜文案/台词手改秒存（PATCH /api/video-studio/projects/:id/shots/:shotId/script）
    public func patchShotScript(
        projectId: String,
        shotId: String,
        payload: LunaVideoShotScriptPatchRequest
    ) async throws -> LunaVideoShotScriptPatchResponse {
        let maus = LunaMausBotStore.shared
        let baseURL = APIClient.trimBaseURL(maus.baseURL)
        let token = maus.resolvedToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !baseURL.isEmpty, !token.isEmpty else {
            throw LunaVideoScriptEditError.notConfigured
        }
        let body = payload.toDictionary()
        guard !body.isEmpty else {
            throw LunaVideoScriptEditError.emptyPatch
        }
        let encId = Self.encodePathSegment(projectId)
        let encShot = Self.encodePathSegment(shotId)
        let path = "/api/video-studio/projects/\(encId)/shots/\(encShot)/script"

        do {
            let (data, http) = try await APIClient.shared.send(
                baseURL: baseURL,
                token: token,
                path: path,
                method: "PATCH",
                jsonBody: body,
                timeout: 18
            )
            guard (200...299).contains(http.statusCode) else {
                if let errEnv = try? LunaJSON.decoder.decode(LunaVideoScriptAPIErrorEnvelope.self, from: data),
                   let msg = errEnv.error?.trimmingCharacters(in: .whitespacesAndNewlines), !msg.isEmpty {
                    throw LunaVideoScriptEditError.serverMessage(msg)
                }
                if http.statusCode == 404 || http.statusCode == 405 || http.statusCode == 501 {
                    throw LunaVideoScriptEditError.serverMessage("电脑端还没升级到支持手改秒存的版本，可以直接点下方让助手帮你改这一镜。")
                }
                throw LunaVideoScriptEditError.serverMessage("保存文案暂时没成功，请稍后点重试。")
            }
            let decoded = try LunaJSON.decoder.decode(LunaVideoShotScriptPatchResponse.self, from: data)
            applyInPlaceShotUpdate(
                projectId: projectId,
                shot: decoded.shot,
                staleSummary: decoded.staleSummary,
                updatedAt: decoded.updatedAt
            )
            return decoded
        } catch let err as LunaVideoScriptEditError {
            throw err
        } catch {
            throw LunaVideoScriptEditError.serverMessage(
                APIClient.friendlyErrorMessage(error, fallback: "保存文案暂时没成功，请检查网络后点重试。")
            )
        }
    }

    /// 单镜文案一键退回上一版（POST /api/video-studio/projects/:id/shots/:shotId/script/revert）
    public func revertShotScript(
        projectId: String,
        shotId: String
    ) async throws -> LunaVideoShotScriptRevertResponse {
        let maus = LunaMausBotStore.shared
        let baseURL = APIClient.trimBaseURL(maus.baseURL)
        let token = maus.resolvedToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !baseURL.isEmpty, !token.isEmpty else {
            throw LunaVideoScriptEditError.notConfigured
        }
        let encId = Self.encodePathSegment(projectId)
        let encShot = Self.encodePathSegment(shotId)
        let path = "/api/video-studio/projects/\(encId)/shots/\(encShot)/script/revert"

        do {
            let (data, http) = try await APIClient.shared.send(
                baseURL: baseURL,
                token: token,
                path: path,
                method: "POST",
                jsonBody: [String: String](),
                timeout: 18
            )
            guard (200...299).contains(http.statusCode) else {
                if let errEnv = try? LunaJSON.decoder.decode(LunaVideoScriptAPIErrorEnvelope.self, from: data),
                   let msg = errEnv.error?.trimmingCharacters(in: .whitespacesAndNewlines), !msg.isEmpty {
                    throw LunaVideoScriptEditError.serverMessage(msg)
                }
                if http.statusCode == 404 {
                    throw LunaVideoScriptEditError.serverMessage("这个镜头目前没有可退回的上一版文案。")
                }
                throw LunaVideoScriptEditError.serverMessage("退回上一版暂时没成功，请稍后重试。")
            }
            let decoded = try LunaJSON.decoder.decode(LunaVideoShotScriptRevertResponse.self, from: data)
            applyInPlaceShotUpdate(
                projectId: projectId,
                shot: decoded.shot,
                staleSummary: decoded.staleSummary,
                updatedAt: decoded.updatedAt
            )
            return decoded
        } catch let err as LunaVideoScriptEditError {
            throw err
        } catch {
            throw LunaVideoScriptEditError.serverMessage(
                APIClient.friendlyErrorMessage(error, fallback: "退回上一版暂时没成功，请检查网络后重试。")
            )
        }
    }

    private func applyInPlaceShotUpdate(
        projectId: String,
        shot: LunaVideoShotItem?,
        staleSummary: LunaVideoStaleSummary?,
        updatedAt: String?
    ) {
        if let existingDetail = detailsById[projectId] {
            detailsById[projectId] = existingDetail.applyingUpdatedShot(shot, staleSummary: staleSummary, updatedAt: updatedAt)
        }
        if let idx = projects.firstIndex(where: { $0.projectId == projectId }) {
            projects[idx] = projects[idx].applyingUpdatedShot(shot, staleSummary: staleSummary, updatedAt: updatedAt)
        }
    }

    /// 统一解析项目媒体资源地址（精准对齐 /api/video-studio/projects/:id/media?path=...）
    public func resolvedAssetURL(projectId: String, rawRef: String) -> URL? {
        let trimmed = rawRef.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.hasPrefix("http://") || trimmed.hasPrefix("https://") {
            return URL(string: trimmed)
        }
        let base = APIClient.trimBaseURL(LunaMausBotStore.shared.baseURL)
        guard !base.isEmpty else { return nil }
        if trimmed.hasPrefix("/") {
            return URL(string: base + trimmed)
        }
        let encProject = projectId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? projectId
        let encPath = trimmed.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? trimmed
        return URL(string: "\(base)/api/video-studio/projects/\(encProject)/media?path=\(encPath)")
    }
}

// MARK: - 3.5 纵向红绿 Inline Diff 引擎（移动端竖屏优先，支持中文逐字高亮）

public enum LunaScriptDiffKind: Equatable, Sendable {
    case unchanged
    case removed
    case added
}

public struct LunaScriptDiffSpan: Equatable, Sendable {
    public let text: String
    public let kind: LunaScriptDiffKind

    public init(text: String, kind: LunaScriptDiffKind) {
        self.text = text
        self.kind = kind
    }
}

public enum LunaScriptInlineDiffEngine {
    /// 计算旧文本与新文本的逐字差异片段；超长文本自动降级为整段对比以防卡顿
    public static func diffSpans(before: String, after: String) -> (beforeSpans: [LunaScriptDiffSpan], afterSpans: [LunaScriptDiffSpan]) {
        if before == after {
            let span = before.isEmpty ? [] : [LunaScriptDiffSpan(text: before, kind: .unchanged)]
            return (span, span)
        }
        let a = Array(before)
        let b = Array(after)
        guard a.count <= 260, b.count <= 260 else {
            let bSpans = before.isEmpty ? [] : [LunaScriptDiffSpan(text: before, kind: .removed)]
            let aSpans = after.isEmpty ? [] : [LunaScriptDiffSpan(text: after, kind: .added)]
            return (bSpans, aSpans)
        }

        let m = a.count
        let n = b.count
        var dp = Array(repeating: Array(repeating: 0, count: n + 1), count: m + 1)
        if m > 0 && n > 0 {
            for i in stride(from: m - 1, through: 0, by: -1) {
                for j in stride(from: n - 1, through: 0, by: -1) {
                    if a[i] == b[j] {
                        dp[i][j] = dp[i + 1][j + 1] + 1
                    } else {
                        dp[i][j] = max(dp[i + 1][j], dp[i][j + 1])
                    }
                }
            }
        }

        var beforeSpans: [LunaScriptDiffSpan] = []
        var afterSpans: [LunaScriptDiffSpan] = []

        func appendSpan(_ target: inout [LunaScriptDiffSpan], char: Character, kind: LunaScriptDiffKind) {
            if let last = target.last, last.kind == kind {
                target[target.count - 1] = LunaScriptDiffSpan(text: last.text + String(char), kind: kind)
            } else {
                target.append(LunaScriptDiffSpan(text: String(char), kind: kind))
            }
        }

        var i = 0
        var j = 0
        while i < m && j < n {
            if a[i] == b[j] {
                appendSpan(&beforeSpans, char: a[i], kind: .unchanged)
                appendSpan(&afterSpans, char: b[j], kind: .unchanged)
                i += 1
                j += 1
            } else if dp[i + 1][j] >= dp[i][j + 1] {
                appendSpan(&beforeSpans, char: a[i], kind: .removed)
                i += 1
            } else {
                appendSpan(&afterSpans, char: b[j], kind: .added)
                j += 1
            }
        }
        while i < m {
            appendSpan(&beforeSpans, char: a[i], kind: .removed)
            i += 1
        }
        while j < n {
            appendSpan(&afterSpans, char: b[j], kind: .added)
            j += 1
        }
        return (beforeSpans, afterSpans)
    }
}
