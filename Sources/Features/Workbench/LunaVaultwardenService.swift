import Foundation
import LocalAuthentication
import Observation

// MARK: - Vaultwarden / Bitwarden 通用连通检测模型

struct LunaVaultwardenProbeDetail: Identifiable, Sendable { let id, title, summary: String; let ok: Bool }

struct LunaVaultwardenProbeResult: Sendable {
    let checkedAt: Date; let isReachable: Bool; let latencyMs: Int?; let serverVersion: String?; let sendAvailable: Bool?
    let headline: String; let advice: String?; let details: [LunaVaultwardenProbeDetail]
}

private struct LunaVaultwardenStatusSnapshot: Codable {
    var lastCheckedAt: Date?; var lastReachable: Bool?; var lastLatencyMs: Int?; var lastServerVersion: String?; var lastSendAvailable: Bool?
    init(lastCheckedAt: Date? = nil, lastReachable: Bool? = nil, lastLatencyMs: Int? = nil, lastServerVersion: String? = nil, lastSendAvailable: Bool? = nil) {
        self.lastCheckedAt = lastCheckedAt; self.lastReachable = lastReachable; self.lastLatencyMs = lastLatencyMs; self.lastServerVersion = lastServerVersion; self.lastSendAvailable = lastSendAvailable
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        lastCheckedAt = try c.decodeIfPresent(Date.self, forKey: .lastCheckedAt); lastReachable = try c.decodeIfPresent(Bool.self, forKey: .lastReachable)
        lastLatencyMs = try c.decodeIfPresent(Int.self, forKey: .lastLatencyMs); lastServerVersion = try c.decodeIfPresent(String.self, forKey: .lastServerVersion)
        lastSendAvailable = try c.decodeIfPresent(Bool.self, forKey: .lastSendAvailable)
    }
}

struct LunaVaultwardenScannedPayload { var serverURL, clientID, clientSecret: String? }

private func vwString(_ raw: Any?, allowNumber: Bool = false) -> String? {
    if let s = raw as? String { let t = s.trimmingCharacters(in: .whitespacesAndNewlines); return t.isEmpty ? nil : t }
    return allowNumber ? (raw as? NSNumber)?.stringValue : nil
}

private func vwFirstString(_ dict: [String: Any]?, _ keys: [String], allowNumber: Bool = false) -> String? {
    guard let dict else { return nil }
    for k in keys { if let v = vwString(dict[k], allowNumber: allowNumber) { return v } }
    return nil
}

// MARK: - 方案 A：VW 密钥库条目 & 中转授权模型

struct LunaVWItem: Identifiable, Hashable, Sendable {
    let id: String; var name, folder, username, uri: String; var password, notes: String?
    var hasSecret: Bool; var itemType: String; var updatedAt: String?

    var primarySecretText: String? { [password, notes].compactMap { vwString($0) }.first }

    static func parse(from dict: [String: Any]) -> LunaVWItem? {
        guard let id = vwFirstString(dict, ["id", "itemId", "item_id", "key", "name"], allowNumber: true) else { return nil }
        let login = dict["login"] as? [String: Any]
        let password = vwFirstString(dict, ["password", "secret", "value"], allowNumber: true) ?? vwString(login?["password"], allowNumber: true)
        let notes = vwFirstString(dict, ["notes", "note", "content"], allowNumber: true)
        let uri = vwFirstString(dict, ["uri", "url"], allowNumber: true) ?? vwString(login?["uri"], allowNumber: true)
            ?? (login?["uris"] as? [[String: Any]])?.first.flatMap { vwString($0["uri"], allowNumber: true) } ?? ""
        return LunaVWItem(
            id: id, name: vwFirstString(dict, ["name", "title", "alias"], allowNumber: true) ?? id,
            folder: vwFirstString(dict, ["folder", "folderName", "folder_name", "category"], allowNumber: true) ?? "默认分组",
            username: vwFirstString(dict, ["username", "account"], allowNumber: true) ?? vwString(login?["username"], allowNumber: true) ?? "",
            uri: uri, password: password, notes: notes,
            hasSecret: (dict["hasSecret"] as? Bool) ?? (dict["has_secret"] as? Bool) ?? (dict["hasPassword"] as? Bool) ?? (password != nil || notes != nil),
            itemType: vwFirstString(dict, ["type", "itemType", "item_type"], allowNumber: true) ?? "secret",
            updatedAt: vwFirstString(dict, ["updatedAt", "updated_at", "revisionDate"], allowNumber: true)
        )
    }
}

struct LunaVWItemDraft: Sendable { var name = "", folder = "", username = "", password = "", uri = "", notes = "" }

enum LunaRelayGrantScope: String, CaseIterable, Identifiable, Hashable, Sendable {
    case knowledgeRead = "knowledge:read", vwRead = "vw:read", vwWrite = "vw:write"
    var id: String { rawValue }
    var title: String { switch self { case .knowledgeRead: "知识库规则与配置"; case .vwRead: "VW 密钥读取"; case .vwWrite: "VW 密钥写入" } }
    var subtitle: String {
        switch self {
        case .knowledgeRead: "允许读取日常用法、项目规范与个人知识库"
        case .vwRead: "允许按需读取密码库中的密钥与凭据"
        case .vwWrite: "允许新增或更新密码库条目（高权限）"
        }
    }
    var icon: String { switch self { case .knowledgeRead: "book.closed.fill"; case .vwRead: "key.fill"; case .vwWrite: "square.and.pencil" } }
    static func displayLabel(for raw: String) -> String {
        if let known = LunaRelayGrantScope(rawValue: raw) { return known.title }
        return ["knowledge": "知识库规则与配置", "knowledge_read": "知识库规则与配置", "knowledge:read": "知识库规则与配置",
                "vw": "VW 密钥读取", "vw_read": "VW 密钥读取", "vault:read": "VW 密钥读取",
                "vw_write": "VW 密钥写入", "vault:write": "VW 密钥写入"][raw.lowercased()] ?? raw
    }
}

enum LunaRelayGrantTarget: String, CaseIterable, Identifiable, Sendable {
    case agent = "agent", device = "device"
    var id: String { rawValue }
    var title: String { self == .agent ? "外部 Agent 链接" : "常用设备接入" }
    var icon: String { self == .agent ? "sparkles" : "laptopcomputer.and.iphone" }
    var defaultLabelPlaceholder: String { self == .agent ? "例如：外部研究 Agent" : "例如：备用笔记本 / 平板" }
}

enum LunaRelayGrantTTL: Int, CaseIterable, Identifiable, Sendable {
    case oneHour = 1, oneDay = 24, sevenDays = 168, thirtyDays = 720, permanent = 0
    var id: Int { rawValue }
    var label: String { switch self { case .oneHour: "1 小时"; case .oneDay: "24 小时"; case .sevenDays: "7 天"; case .thirtyDays: "30 天"; case .permanent: "长期" } }
}

struct LunaRelayGrant: Identifiable, Hashable, Sendable {
    let id, label, targetType: String; let scopes: [String]
    let createdAt, expiresAt, lastUsedAt: String?; let revoked: Bool
    let agentUrl, deviceConfig, setupCommand, token: String?

    var isDeviceTarget: Bool { targetType.lowercased() == "device" }
    var statusText: String { revoked ? "已吊销" : "生效中" }

    func resolvedAgentLink(gatewayBaseURL: String) -> String? {
        if let direct = vwString(agentUrl) { return direct }
        let base = gatewayBaseURL.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !base.isEmpty else { return nil }
        return vwString(token).map { "\(base)/api/relay/access?token=\($0)" } ?? "\(base)/api/relay/grants/\(id)"
    }

    func resolvedDeviceSetupText(gatewayBaseURL: String) -> String? {
        if let direct = vwString(setupCommand) ?? vwString(deviceConfig) { return direct }
        let base = gatewayBaseURL.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !base.isEmpty else { return nil }
        var payload: [String: Any] = ["gateway": base, "grantId": id, "label": label, "scopes": scopes]
        if let tok = token, !tok.isEmpty { payload["token"] = tok }
        if let link = resolvedAgentLink(gatewayBaseURL: base) { payload["agentUrl"] = link }
        return (try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys])).flatMap { String(data: $0, encoding: .utf8) }
    }

    static func parse(from dict: [String: Any]) -> LunaRelayGrant? {
        guard let id = vwFirstString(dict, ["id", "grantId", "grant_id"]) else { return nil }
        let scopes: [String] = (dict["scopes"] as? [String]) ?? (dict["permissions"] as? [String])
            ?? vwString(dict["scope"])?.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) } ?? []
        var deviceConfig = vwFirstString(dict, ["deviceConfig", "device_config", "oneClickConfig", "one_click_config"])
        if deviceConfig == nil, let obj = dict["deviceConfig"] ?? dict["device_config"] ?? dict["config"], JSONSerialization.isValidJSONObject(obj),
           let data = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys]) {
            deviceConfig = String(data: data, encoding: .utf8)
        }
        return LunaRelayGrant(
            id: id, label: vwFirstString(dict, ["label", "name", "deviceName"]) ?? "未命名授权",
            targetType: vwFirstString(dict, ["targetType", "target_type", "kind"]) ?? "agent", scopes: scopes,
            createdAt: vwFirstString(dict, ["createdAt", "created_at"]), expiresAt: vwFirstString(dict, ["expiresAt", "expires_at"]),
            lastUsedAt: vwFirstString(dict, ["lastUsedAt", "last_used_at"]),
            revoked: (dict["revoked"] as? Bool) ?? (vwString(dict["status"])?.lowercased() == "revoked"),
            agentUrl: vwFirstString(dict, ["agentUrl", "agent_url", "accessUrl", "access_url", "url", "link"]),
            deviceConfig: deviceConfig, setupCommand: vwFirstString(dict, ["setupCommand", "setup_command", "oneClickCommand", "one_click_command"]),
            token: vwFirstString(dict, ["token", "grantToken", "grant_token"])
        )
    }
}

// MARK: - 主 Store：密钥库控制 + 跨设备/外部 Agent 中转站

@MainActor
@Observable
final class LunaVaultwardenStore {
    static let shared = LunaVaultwardenStore()
    private static let statusDefaultsKey = "luna.vaultwarden.status.v1"
    private static let monthDayTimeFormatter: DateFormatter = {
        let f = DateFormatter(); f.locale = Locale(identifier: "zh_CN"); f.dateFormat = "MM-dd HH:mm"; return f
    }()

    private(set) var serverURL = ""; private(set) var hasStoredClientID = false; private(set) var hasStoredClientSecret = false
    private(set) var lastCheckedAt: Date?; private(set) var lastReachable: Bool?; private(set) var lastLatencyMs: Int?
    private(set) var lastServerVersion: String?; private(set) var lastSendAvailable: Bool?
    private(set) var isTesting = false; private(set) var lastProbeResult: LunaVaultwardenProbeResult?
    private(set) var isBiometricUnlocked = false; private(set) var biometricUnlockedAt: Date? = nil
    private let biometricSessionWindow: TimeInterval = 180

    private(set) var vwItems: [LunaVWItem] = []; private(set) var isLoadingVWItems = false
    private(set) var isMutatingVWItem = false; private(set) var vwErrorMessage: String? = nil
    private(set) var relayGrants: [LunaRelayGrant] = []; private(set) var isLoadingGrants = false
    private(set) var isMutatingGrant = false; private(set) var latestCreatedGrant: LunaRelayGrant? = nil
    private(set) var relayErrorMessage: String? = nil

    var isConfigured: Bool { !serverURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    var isGatewayReady: Bool { LunaMausBotStore.shared.isConfigured }
    var isReady: Bool { (isConfigured && lastReachable == true) || (isGatewayReady && LunaMausBotStore.shared.isConnected) }
    var hasAPICredentials: Bool { hasStoredClientID && hasStoredClientSecret }
    var activeGrantCount: Int { relayGrants.filter { !$0.revoked }.count }
    var webVaultURL: URL? { Self.normalizeServerURL(serverURL).flatMap(URL.init(string:)) }

    var displayHost: String {
        guard let url = URL(string: serverURL), let host = url.host, !host.isEmpty else { return serverURL }
        return url.port.map { "\(host):\($0)" } ?? host
    }
    var lastCheckedDisplay: String {
        guard let date = lastCheckedAt else { return "尚未检测" }
        return Calendar.current.isDateInToday(date) ? LunaFormatters.hm.string(from: date) : Self.monthDayTimeFormatter.string(from: date)
    }

    private init() { reloadFromKeychain(); loadStatusSnapshot() }

    // MARK: - 生物识别门禁

    private var currentBiometryType: LABiometryType {
        let ctx = LAContext(); var err: NSError?; _ = ctx.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &err); return ctx.biometryType
    }
    var biometricLabel: String { switch currentBiometryType { case .faceID: "面容 ID"; case .touchID: "触控 ID"; case .opticID: "虹膜 ID"; default: "设备锁屏密码" } }
    var biometricSystemImage: String { switch currentBiometryType { case .faceID: "faceid"; case .touchID: "touchid"; default: "lock.shield" } }
    var isSessionValid: Bool { isBiometricUnlocked && biometricUnlockedAt.map { Date().timeIntervalSince($0) < biometricSessionWindow } == true }
    func lockVault() { isBiometricUnlocked = false; biometricUnlockedAt = nil }

    @discardableResult
    func ensureBiometricUnlocked(reason: String) async -> (ok: Bool, error: String?) {
        if isSessionValid { biometricUnlockedAt = Date(); return (true, nil) }
        let ctx = LAContext(); ctx.localizedCancelTitle = "取消"; var authError: NSError?
        guard ctx.canEvaluatePolicy(.deviceOwnerAuthentication, error: &authError) else {
            #if targetEnvironment(simulator)
            isBiometricUnlocked = true; biometricUnlockedAt = Date(); return (true, nil)
            #else
            return (false, authError?.localizedDescription ?? "当前设备未开启面容 ID 或锁屏密码")
            #endif
        }
        do {
            if try await ctx.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) {
                isBiometricUnlocked = true; biometricUnlockedAt = Date(); return (true, nil)
            }
            return (false, "身份验证未通过")
        } catch let laError as LAError {
            return (false, [.userCancel, .appCancel, .systemCancel].contains(laError.code) ? "已取消验证" : laError.localizedDescription)
        } catch { return (false, error.localizedDescription) }
    }

    // MARK: - 统一网关请求原语 & VW / Relay API

    private func gatewayRequest(
        path: String, method: String = "GET", jsonBody: [String: Any]? = nil, timeout: TimeInterval = 18, feature: String,
        fallback: (codes: Set<Int>, path: String, method: String, body: [String: Any]?)? = nil
    ) async -> Result<Data, Error> {
        let maus = LunaMausBotStore.shared
        guard maus.isConfigured else { return .failure(Self.makeError("请先连接主控网关")) }
        do {
            var req = try await APIClient.shared.makeRequest(baseURL: maus.baseURL, token: maus.resolvedToken, path: path, method: method, jsonBody: jsonBody, timeout: timeout)
            var (data, resp) = try await URLSession.shared.data(for: req)
            if let fb = fallback, let http = resp as? HTTPURLResponse, fb.codes.contains(http.statusCode) {
                req = try await APIClient.shared.makeRequest(baseURL: maus.baseURL, token: maus.resolvedToken, path: fb.path, method: fb.method, jsonBody: fb.body, timeout: timeout)
                (data, resp) = try await URLSession.shared.data(for: req)
            }
            guard let http = resp as? HTTPURLResponse else { return .failure(Self.makeError("网关返回了无效响应")) }
            guard (200...299).contains(http.statusCode) else { return .failure(Self.makeError(Self.friendlyGatewayError(statusCode: http.statusCode, data: data, feature: feature))) }
            return .success(data)
        } catch { return .failure(Self.makeError(Self.friendlyNetworkError(error))) }
    }

    func fetchVWItems(query: String = "") async {
        guard isGatewayReady else { vwErrorMessage = "请先在设置中连接主控网关，即可读写 VW 密钥库。"; return }
        isLoadingVWItems = true; vwErrorMessage = nil; defer { isLoadingVWItems = false }
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let path = (!q.isEmpty ? q.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed).map { "/api/vw/items?q=\($0)" } : nil) ?? "/api/vw/items"
        switch await gatewayRequest(path: path, feature: "VW 密钥库") {
        case .success(let data): vwItems = Self.parseList(from: data, keys: ["items", "data", "records"], transform: LunaVWItem.parse)
        case .failure(let err): vwErrorMessage = err.localizedDescription
        }
    }

    func revealVWItem(id: String) async -> Result<LunaVWItem, Error> {
        guard let enc = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else { return .failure(Self.makeError("无效条目标识")) }
        return await gatewayRequest(path: "/api/vw/items/\(enc)", feature: "查看密钥", fallback: ([404, 405], "/api/vw/items/\(enc)/reveal", "POST", [:])).flatMap { data in
            guard let parsed = Self.parseSingle(from: data, keys: ["item", "data"], transform: LunaVWItem.parse) else { return .failure(Self.makeError("未能解析密钥详情")) }
            replaceLocalVWItem(parsed); return .success(parsed)
        }
    }

    func createVWItem(_ draft: LunaVWItemDraft) async -> Result<LunaVWItem, Error> {
        let cleanName = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanName.isEmpty else { return .failure(Self.makeError("请填写密钥名称")) }
        isMutatingVWItem = true; defer { isMutatingVWItem = false }
        let cleanFolder = draft.folder.trimmingCharacters(in: .whitespacesAndNewlines)
        var body: [String: Any] = ["name": cleanName, "username": draft.username.trimmingCharacters(in: .whitespacesAndNewlines), "password": draft.password, "uri": draft.uri.trimmingCharacters(in: .whitespacesAndNewlines), "notes": draft.notes]
        if !cleanFolder.isEmpty { body["folder"] = cleanFolder }
        switch await gatewayRequest(path: "/api/vw/items", method: "POST", jsonBody: body, timeout: 20, feature: "新增密钥") {
        case .failure(let err): return .failure(err)
        case .success(let data):
            if let created = Self.parseSingle(from: data, keys: ["item", "data"], transform: LunaVWItem.parse) { vwItems.insert(created, at: 0); return .success(created) }
            await fetchVWItems()
            return .success(LunaVWItem(id: UUID().uuidString, name: cleanName, folder: cleanFolder.isEmpty ? "默认分组" : cleanFolder, username: draft.username, uri: draft.uri, password: draft.password, notes: draft.notes, hasSecret: true, itemType: "secret", updatedAt: nil))
        }
    }

    func updateVWItem(id: String, draft: LunaVWItemDraft) async -> Result<LunaVWItem, Error> {
        guard let enc = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else { return .failure(Self.makeError("无效条目标识")) }
        let cleanName = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanName.isEmpty else { return .failure(Self.makeError("请填写密钥名称")) }
        isMutatingVWItem = true; defer { isMutatingVWItem = false }
        let cleanFolder = draft.folder.trimmingCharacters(in: .whitespacesAndNewlines)
        var body: [String: Any] = ["name": cleanName, "username": draft.username.trimmingCharacters(in: .whitespacesAndNewlines), "uri": draft.uri.trimmingCharacters(in: .whitespacesAndNewlines), "notes": draft.notes]
        if !draft.password.isEmpty { body["password"] = draft.password }
        if !cleanFolder.isEmpty { body["folder"] = cleanFolder }
        switch await gatewayRequest(path: "/api/vw/items/\(enc)", method: "PUT", jsonBody: body, timeout: 20, feature: "更新密钥", fallback: ([405], "/api/vw/items/\(enc)", "PATCH", body)) {
        case .failure(let err): return .failure(err)
        case .success(let data):
            if let updated = Self.parseSingle(from: data, keys: ["item", "data"], transform: LunaVWItem.parse) { replaceLocalVWItem(updated); return .success(updated) }
            await fetchVWItems()
            let updated = LunaVWItem(id: id, name: cleanName, folder: cleanFolder.isEmpty ? "默认分组" : cleanFolder, username: draft.username, uri: draft.uri, password: draft.password.isEmpty ? nil : draft.password, notes: draft.notes, hasSecret: true, itemType: "secret", updatedAt: nil)
            replaceLocalVWItem(updated); return .success(updated)
        }
    }

    private func replaceLocalVWItem(_ item: LunaVWItem) { if let idx = vwItems.firstIndex(where: { $0.id == item.id }) { vwItems[idx] = item } }

    func fetchRelayGrants() async {
        guard isGatewayReady else { relayErrorMessage = "请先在设置中连接主控网关，即可管理跨设备与外部 Agent 授权。"; return }
        isLoadingGrants = true; relayErrorMessage = nil; defer { isLoadingGrants = false }
        switch await gatewayRequest(path: "/api/relay/grants", feature: "中转授权列表") {
        case .success(let data): relayGrants = Self.parseList(from: data, keys: ["grants", "items", "data"], transform: LunaRelayGrant.parse)
        case .failure(let err): relayErrorMessage = err.localizedDescription
        }
    }

    func createRelayGrant(label: String, target: LunaRelayGrantTarget, scopes: Set<LunaRelayGrantScope>, ttl: LunaRelayGrantTTL) async -> Result<LunaRelayGrant, Error> {
        guard !scopes.isEmpty else { return .failure(Self.makeError("请至少勾选一项授权范围")) }
        isMutatingGrant = true; defer { isMutatingGrant = false }
        let clean = label.trimmingCharacters(in: .whitespacesAndNewlines)
        let body: [String: Any] = ["label": clean.isEmpty ? (target == .agent ? "外部 Agent 授权" : "常用设备接入") : clean, "targetType": target.rawValue, "target_type": target.rawValue, "scopes": LunaRelayGrantScope.allCases.filter { scopes.contains($0) }.map(\.rawValue), "ttlHours": ttl.rawValue, "ttl_hours": ttl.rawValue]
        switch await gatewayRequest(path: "/api/relay/grants", method: "POST", jsonBody: body, timeout: 20, feature: "生成授权链接") {
        case .failure(let err): return .failure(err)
        case .success(let data):
            if let grant = Self.parseSingle(from: data, keys: ["grant", "data"], transform: LunaRelayGrant.parse) {
                latestCreatedGrant = grant; relayGrants.removeAll { $0.id == grant.id }; relayGrants.insert(grant, at: 0); return .success(grant)
            }
            await fetchRelayGrants(); return .failure(Self.makeError("授权已提交，但未能解析返回链接，请下拉刷新查看列表"))
        }
    }

    func revokeRelayGrant(id: String) async -> Result<Void, Error> {
        guard let enc = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else { return .failure(Self.makeError("无效授权标识")) }
        isMutatingGrant = true; defer { isMutatingGrant = false }
        switch await gatewayRequest(path: "/api/relay/grants/\(enc)", method: "DELETE", feature: "吊销授权", fallback: ([405], "/api/relay/grants/\(enc)/revoke", "POST", [:])) {
        case .failure(let err): return .failure(err)
        case .success: if latestCreatedGrant?.id == id { latestCreatedGrant = nil }; await fetchRelayGrants(); return .success(())
        }
    }

    private static func parseList<T>(from data: Data, keys: [String], transform: ([String: Any]) -> T?) -> [T] {
        guard let raw = try? JSONSerialization.jsonObject(with: data) else { return [] }
        let dicts = (raw as? [[String: Any]]) ?? (raw as? [String: Any]).flatMap { obj in keys.lazy.compactMap { obj[$0] as? [[String: Any]] }.first } ?? []
        return dicts.compactMap(transform)
    }

    private static func parseSingle<T>(from data: Data, keys: [String], transform: ([String: Any]) -> T?) -> T? {
        guard let raw = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        for k in keys { if let nested = raw[k] as? [String: Any] { return transform(nested) } }
        return transform(raw)
    }

    private static func friendlyGatewayError(statusCode: Int, data: Data, feature: String) -> String {
        if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let msg = vwFirstString(obj, ["error", "message"]) { return msg }
        switch statusCode {
        case 401, 403: return "\(feature)鉴权失败（HTTP \(statusCode)），请检查网关访问密钥"
        case 404: return "当前网关尚未启用\(feature)接口（HTTP 404），请确认服务端已升级到方案 A 中转版本"
        default: return "\(feature)请求失败（HTTP \(statusCode)）"
        }
    }

    private static func makeError(_ message: String, code: Int = 1002) -> NSError {
        NSError(domain: "LunaVaultwarden", code: code, userInfo: [NSLocalizedDescriptionKey: message])
    }

    // MARK: - 自建 VW 服务器配置（Keychain 兼容保留）

    func reloadFromKeychain() {
        serverURL = LunaKeychain.loadVaultwardenServerURL()?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        hasStoredClientID = !(LunaKeychain.loadVaultwardenClientID()?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        hasStoredClientSecret = !(LunaKeychain.loadVaultwardenClientSecret()?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
    }

    func saveConfiguration(rawServerURL: String, clientID: String?, clientSecret: String?) -> Result<String, Error> {
        guard let normalized = Self.normalizeServerURL(rawServerURL) else {
            return .failure(Self.makeError("请输入有效的 HTTPS 或 HTTP 密码库地址，例如 https://vault.example.com", code: 1001))
        }
        let changed = normalized != serverURL
        LunaKeychain.saveVaultwardenServerURL(normalized)
        if let cid = vwString(clientID) { LunaKeychain.saveVaultwardenClientID(cid) }
        if let sec = vwString(clientSecret) { LunaKeychain.saveVaultwardenClientSecret(sec) }
        reloadFromKeychain()
        if changed { lastReachable = nil; lastLatencyMs = nil; lastServerVersion = nil; lastSendAvailable = nil; lastProbeResult = nil; saveStatusSnapshot() }
        return .success(normalized)
    }

    func clearAPICredentialsOnly() { LunaKeychain.deleteVaultwardenClientID(); LunaKeychain.deleteVaultwardenClientSecret(); reloadFromKeychain() }

    func clearAllConfiguration() {
        LunaKeychain.clearVaultwardenCredentials(); reloadFromKeychain()
        lastCheckedAt = nil; lastReachable = nil; lastLatencyMs = nil; lastServerVersion = nil; lastSendAvailable = nil; lastProbeResult = nil
        UserDefaults.standard.removeObject(forKey: Self.statusDefaultsKey)
    }

    @discardableResult
    func testConnection(overrideRawURL: String? = nil) async -> LunaVaultwardenProbeResult {
        guard let base = Self.normalizeServerURL(overrideRawURL ?? serverURL), let aliveURL = URL(string: base + "/alive"), let configURL = URL(string: base + "/api/config") else {
            let res = LunaVaultwardenProbeResult(checkedAt: Date(), isReachable: false, latencyMs: nil, serverVersion: nil, sendAvailable: nil, headline: "密码库地址格式不正确", advice: "请输入完整的服务器地址（如 https://vault.example.com），不要遗漏域名。", details: [.init(id: "url", title: "地址校验", summary: "无法解析为有效网址", ok: false)])
            lastProbeResult = res; return res
        }

        isTesting = true; defer { isTesting = false }
        let cfg = URLSessionConfiguration.ephemeral; cfg.timeoutIntervalForRequest = 10; cfg.timeoutIntervalForResource = 15; cfg.waitsForConnectivity = false
        let session = URLSession(configuration: cfg); defer { session.invalidateAndCancel() }

        var details: [LunaVaultwardenProbeDetail] = []; var aliveOK = false; var configOK = false
        var latencyMs: Int? = nil; var aliveFailReason: String? = nil; var serverVersion: String? = nil; var sendAvailable: Bool? = nil

        let start = Date()
        do {
            var req = URLRequest(url: aliveURL, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData); req.httpMethod = "GET"
            let (_, resp) = try await session.data(for: req)
            let elapsed = max(1, Int(Date().timeIntervalSince(start) * 1000))
            if let http = resp as? HTTPURLResponse {
                if (200...299).contains(http.statusCode) {
                    aliveOK = true; latencyMs = elapsed
                    details.append(.init(id: "alive", title: "服务在线检测（/alive）", summary: "响应正常 · 延迟 \(elapsed) ms", ok: true))
                } else {
                    aliveFailReason = "服务返回状态码 \(http.statusCode)"
                    details.append(.init(id: "alive", title: "服务在线检测（/alive）", summary: "返回 HTTP \(http.statusCode)，请确认地址是否为 Vaultwarden / Bitwarden 根路径", ok: false))
                }
            }
        } catch {
            aliveFailReason = Self.friendlyNetworkError(error)
            details.append(.init(id: "alive", title: "服务在线检测（/alive）", summary: aliveFailReason ?? "无法连接服务器", ok: false))
        }

        do {
            var req = URLRequest(url: configURL, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData); req.httpMethod = "GET"; req.setValue("application/json", forHTTPHeaderField: "Accept")
            let (data, resp) = try await session.data(for: req)
            if let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) {
                if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                    configOK = true; serverVersion = vwString(json["version"])
                    var sendEnabled = !((json["settings"] as? [String: Any])?["disableSend"] as? Bool ?? false)
                    if (json["featureStates"] as? [String: Any])?["disable-send"] as? Bool == true { sendEnabled = false }
                    sendAvailable = sendEnabled
                    details.append(.init(id: "config", title: "服务端配置（/api/config）", summary: serverVersion.map { "版本 \($0)" } ?? "配置读取成功", ok: true))
                } else {
                    details.append(.init(id: "config", title: "服务端配置（/api/config）", summary: "返回内容不是标准的 Vaultwarden JSON 配置", ok: false))
                }
            } else if let http = resp as? HTTPURLResponse {
                details.append(.init(id: "config", title: "服务端配置（/api/config）", summary: "返回 HTTP \(http.statusCode)", ok: false))
            }
        } catch { details.append(.init(id: "config", title: "服务端配置（/api/config）", summary: Self.friendlyNetworkError(error), ok: false)) }

        let reachable = aliveOK && configOK, checkedAt = Date()
        let result = LunaVaultwardenProbeResult(
            checkedAt: checkedAt, isReachable: reachable, latencyMs: latencyMs, serverVersion: serverVersion, sendAvailable: sendAvailable,
            headline: reachable ? "自建密码库已连通\(latencyMs.map { "，延迟 \($0) ms" } ?? "")" : (aliveOK ? "服务器可访问，但未识别到标准密码库接口" : "暂时无法连接到自建密码库"),
            advice: reachable ? nil : (aliveOK ? "请确认填写的是 Vaultwarden / Bitwarden 根地址（不要带子路径）。" : (aliveFailReason ?? "请检查地址拼写、HTTPS 证书或当前手机网络。")),
            details: details
        )
        lastCheckedAt = checkedAt; lastReachable = reachable; lastLatencyMs = latencyMs; lastServerVersion = serverVersion; lastSendAvailable = sendAvailable; lastProbeResult = result
        saveStatusSnapshot(); return result
    }

    // MARK: - URL 规范化与扫码解析

    static func normalizeServerURL(_ raw: String) -> String? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines); guard !s.isEmpty else { return nil }
        if !s.contains("://") { s = "https://" + s }
        guard var comps = URLComponents(string: s), let scheme = comps.scheme?.lowercased(), (scheme == "https" || scheme == "http"), let host = comps.host, !host.isEmpty else { return nil }
        comps.fragment = nil; comps.query = nil
        var path = comps.path; while path.hasSuffix("/") { path.removeLast() }
        for suffix in ["/alive", "/api/config", "/api", "/identity"] where path.lowercased().hasSuffix(suffix) { path = String(path.dropLast(suffix.count)); break }
        comps.path = path
        guard let clean = comps.string else { return nil }
        return clean.hasSuffix("/") ? String(clean.dropLast()) : clean
    }

    static func parseScannedQR(_ raw: String) -> LunaVaultwardenScannedPayload? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines); guard !trimmed.isEmpty else { return nil }
        if trimmed.hasPrefix("{"), let data = trimmed.data(using: .utf8), let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let rawURL = vwFirstString(obj, ["serverUrl", "server_url", "vaultUrl", "vault_url", "url"]), let clean = normalizeServerURL(rawURL) {
            return .init(serverURL: clean, clientID: vwFirstString(obj, ["clientId", "client_id"]), clientSecret: vwFirstString(obj, ["clientSecret", "client_secret"]))
        }
        if let items = URLComponents(string: trimmed)?.queryItems, let rawURL = items.first(where: { ["url", "server", "serverUrl", "vault"].contains($0.name) })?.value, let clean = normalizeServerURL(rawURL) {
            return .init(serverURL: clean, clientID: items.first(where: { ["clientId", "client_id"].contains($0.name) })?.value, clientSecret: items.first(where: { ["clientSecret", "client_secret"].contains($0.name) })?.value)
        }
        return normalizeServerURL(trimmed).map { .init(serverURL: $0, clientID: nil, clientSecret: nil) }
    }

    private static func friendlyNetworkError(_ error: Error) -> String {
        let ns = error as NSError
        switch ns.code {
        case NSURLErrorTimedOut: return "连接超时，请检查服务器是否在线或当前网络是否可达"
        case NSURLErrorCannotFindHost, NSURLErrorDNSLookupFailed: return "找不到该域名，请检查地址是否拼写正确"
        case NSURLErrorCannotConnectToHost: return "无法连接到目标主机端口，请确认服务已启动"
        case NSURLErrorServerCertificateUntrusted, NSURLErrorSecureConnectionFailed, NSURLErrorServerCertificateHasBadDate: return "HTTPS 证书校验未通过，请确认服务端证书有效"
        case NSURLErrorNotConnectedToInternet: return "当前设备似乎未联网，请检查 Wi‑Fi 或蜂窝网络"
        default: return "连接失败（\(ns.localizedDescription)）"
        }
    }

    private func loadStatusSnapshot() {
        guard let data = UserDefaults.standard.data(forKey: Self.statusDefaultsKey), let snap = try? LunaJSON.decoder.decode(LunaVaultwardenStatusSnapshot.self, from: data) else { return }
        lastCheckedAt = snap.lastCheckedAt; lastReachable = snap.lastReachable; lastLatencyMs = snap.lastLatencyMs; lastServerVersion = snap.lastServerVersion; lastSendAvailable = snap.lastSendAvailable
    }

    private func saveStatusSnapshot() {
        let snap = LunaVaultwardenStatusSnapshot(lastCheckedAt: lastCheckedAt, lastReachable: lastReachable, lastLatencyMs: lastLatencyMs, lastServerVersion: lastServerVersion, lastSendAvailable: lastSendAvailable)
        if let data = try? LunaJSON.encoder.encode(snap) { UserDefaults.standard.set(data, forKey: Self.statusDefaultsKey) }
    }
}
