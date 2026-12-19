import Foundation
import Observation
import SwiftUI
#if os(iOS)
import UIKit
#endif

/// 应用级协调状态（路由、办公室、统一配对与工作台台账，零后台轮询）
@MainActor
@Observable
final class LunaStore {
    struct PendingAttachment: Identifiable { let id = UUID(); let filename, mimeType: String; let data: Data; let isImage: Bool }

    /// 唯一 Tab 导航真相源归口 `AppRouter.shared.selectedTab`，消除双写同步。
    var selectedTab: LunaTab {
        get { AppRouter.shared.selectedTab }
        set { AppRouter.shared.selectedTab = newValue }
    }
    var selectedOfficeId: String? = nil
    var offices: [LunaOffice] = []
    var unifiedAPIConfig: LunaAPIConfig = LunaAPIConfig()
    var actionNotice: String? = nil

    var workbench: LunaWorkbenchData = .empty
    var workbenchTests: [String: LunaWBTestRecord] = [:]
    var workbenchTestingKeys: Set<String> = []
    var workbenchAdvices: [LunaWBAdviceRecord] = []
    var workbenchRefreshingAdviceIds: Set<String> = []

    private let defaults = UserDefaults.standard
    private let unifiedAPIConfigKey = "luna.unifiedAPIConfig.v1"
    private let officeNameOverridesKey = "luna.officeNameOverrides.v1"
    private let officeAppearanceOverridesKey = "luna.officeAppearanceOverrides.v1"
    private let customOfficesKey = "luna.customOffices.v1"
    private let workbenchKey = "luna.workbench.data.v3"
    private let workbenchTestsKey = "luna.workbench.tests.v1"
    private let workbenchAdvicesKey = "luna.workbench.advices.v1"

    private var officeNameOverrides: [String: String] = [:]
    private var officeAppearanceOverrides: [String: String] = [:]
    private var didLoadWorkbench = false
    private var lastWorkbenchFetchAt: Date? = nil
    private static let encoder = JSONEncoder()
    private static var wbNowFormatter: DateFormatter { LunaFormatters.ymdHm }
    private static let redactionRegexes: [NSRegularExpression] = [
        #"sk-[A-Za-z0-9_\-]{16,}"#, #"ghp_[A-Za-z0-9]{20,}"#, #"Bearer\s+[A-Za-z0-9\.\-_]{16,}"#,
        #"-----BEGIN [A-Z ]*PRIVATE KEY-----[\s\S]*?-----END [A-Z ]*PRIVATE KEY-----"#
    ].compactMap { try? NSRegularExpression(pattern: $0) }

    private static var workbenchSnapshotFileURL: URL {
        let fm = FileManager.default
        let dir = (fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ?? fm.temporaryDirectory).appendingPathComponent("LunaAgent", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("WorkbenchSnapshot.json")
    }

    init() {
        self.offices = []
        Task { [weak self] in await self?.hydratePersistedStateAsync() }
    }

    private func hydratePersistedStateAsync() async {
        let snapURL = Self.workbenchSnapshotFileURL
        let loaded = await Task.detached(priority: .userInitiated) { [defaults, unifiedAPIConfigKey, officeNameOverridesKey, officeAppearanceOverridesKey, customOfficesKey, workbenchKey, workbenchTestsKey, workbenchAdvicesKey, snapURL] () -> (LunaAPIConfig?, [String: String], [String: String], [LunaOffice], LunaWorkbenchData?, [String: LunaWBTestRecord], [LunaWBAdviceRecord]) in
            let dec = APIClient.decoder
            let api = defaults.data(forKey: unifiedAPIConfigKey).flatMap { try? dec.decode(LunaAPIConfig.self, from: $0) }
            let names = (defaults.dictionary(forKey: officeNameOverridesKey) as? [String: String]) ?? [:]
            let apps = (defaults.dictionary(forKey: officeAppearanceOverridesKey) as? [String: String]) ?? [:]
            let custom = defaults.data(forKey: customOfficesKey).flatMap { try? dec.decode([LunaOffice].self, from: $0) } ?? []
            let diskWB = (try? Data(contentsOf: snapURL)).flatMap { try? dec.decode(LunaWorkbenchData.self, from: $0) }
            let legacyWB = diskWB == nil ? defaults.data(forKey: workbenchKey).flatMap { try? dec.decode(LunaWorkbenchData.self, from: $0) } : nil
            if diskWB == nil, let legacyWB, let encoded = try? Self.encoder.encode(legacyWB) { try? encoded.write(to: snapURL, options: .atomic) }
            return (api, names, apps, custom, diskWB ?? legacyWB,
                    defaults.data(forKey: workbenchTestsKey).flatMap { try? dec.decode([String: LunaWBTestRecord].self, from: $0) } ?? [:],
                    defaults.data(forKey: workbenchAdvicesKey).flatMap { try? dec.decode([LunaWBAdviceRecord].self, from: $0) } ?? [])
        }.value

        if var api = loaded.0 { api.normalize(); unifiedAPIConfig = api }
        officeNameOverrides = loaded.1; officeAppearanceOverrides = loaded.2
        for o in loaded.3 where !offices.contains(where: { $0.id == o.id }) { offices.append(o) }
        for i in offices.indices {
            let id = offices[i].id
            if let n = officeNameOverrides[id], !n.isEmpty { offices[i].name = n }
            if let raw = officeAppearanceOverrides[id], let app = OfficeAppearanceKind(rawValue: raw) { offices[i].appearance = app }
        }
        let deduped = LunaOffice.deduplicated(offices)
        if deduped.count != offices.count { offices = deduped; persist(offices, forKey: customOfficesKey) }
        workbench = loaded.4 ?? .empty; workbenchTests = loaded.5; workbenchAdvices = loaded.6; didLoadWorkbench = true
    }

    var currentOffice: LunaOffice? { selectedOfficeId.flatMap { id in offices.first(where: { $0.id == id }) } }
    func office(for id: String) -> LunaOffice? { offices.first(where: { $0.id == id }) }
    var footerCaption: String { LunaMausBotStore.shared.isConnected ? "已连接 Luna Agent · 实时同步" : "Luna Agent · 原生智能助手" }

    func applyOfficeOverrides(to office: LunaOffice) -> LunaOffice {
        var copy = office
        if let n = officeNameOverrides[office.id], !n.isEmpty { copy.name = n }
        if let raw = officeAppearanceOverrides[office.id], let app = OfficeAppearanceKind(rawValue: raw) { copy.appearance = app }
        return copy
    }

    func updateOffice(id: String, name: String, deviceLabel: String? = nil, appearance: OfficeAppearanceKind, fallbackOffice: LunaOffice? = nil) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines); guard !trimmed.isEmpty else { return }
        let dev = deviceLabel?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if let idx = offices.firstIndex(where: { $0.id == id }) {
            offices[idx].name = trimmed; if !dev.isEmpty { offices[idx].deviceLabel = dev }; offices[idx].appearance = appearance
        } else {
            let label = !dev.isEmpty ? dev : ((fallbackOffice?.deviceLabel.isEmpty == false ? fallbackOffice!.deviceLabel : nil) ?? "主工作站")
            offices.append(LunaOffice(id: id, name: trimmed, deviceLabel: label, appearance: appearance, isBound: fallbackOffice?.isBound ?? true, lastSyncLabel: fallbackOffice?.lastSyncLabel ?? "已配置", sourceTag: fallbackOffice?.sourceTag ?? "在线"))
        }
        officeNameOverrides[id] = trimmed; officeAppearanceOverrides[id] = appearance.rawValue
        defaults.set(officeNameOverrides, forKey: officeNameOverridesKey); defaults.set(officeAppearanceOverrides, forKey: officeAppearanceOverridesKey)
        persist(offices, forKey: customOfficesKey); actionNotice = "已将办公室更名为「\(trimmed)」"
        LunaICloudSyncService.shared.markLocalSectionChanged("officeOverrides")
    }

    func exportOfficeOverridesForSync() -> (names: [String: String], appearances: [String: String]) {
        (officeNameOverrides, officeAppearanceOverrides)
    }

    func applySyncedOfficeOverrides(names: [String: String], appearances: [String: String]) {
        guard officeNameOverrides != names || officeAppearanceOverrides != appearances else { return }
        officeNameOverrides = names
        officeAppearanceOverrides = appearances
        defaults.set(officeNameOverrides, forKey: officeNameOverridesKey)
        defaults.set(officeAppearanceOverrides, forKey: officeAppearanceOverridesKey)
        for i in offices.indices {
            let id = offices[i].id
            if let n = officeNameOverrides[id], !n.isEmpty { offices[i].name = n }
            if let raw = officeAppearanceOverrides[id], let app = OfficeAppearanceKind(rawValue: raw) { offices[i].appearance = app }
        }
    }

    func addOffice(name: String, deviceLabel: String, appearance: OfficeAppearanceKind) -> LunaOffice {
        let dev = deviceLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        let created = LunaOffice(id: "office-\(UUID().uuidString.prefix(8).lowercased())", name: name.trimmingCharacters(in: .whitespacesAndNewlines), deviceLabel: dev.isEmpty ? "自定义设备" : dev, appearance: appearance, isBound: false, lastSyncLabel: "待绑定", sourceTag: "本机")
        offices.append(created); persist(offices, forKey: customOfficesKey); return created
    }

    func saveUnifiedAPIConfig(_ api: LunaAPIConfig, triggerInitialSync: Bool = true) {
        var norm = api; norm.normalize(); let env = AppConfigStore.shared.config.api
        let prevMode = env.deploymentMode
        let prevEffectiveRelay = env.effectiveRelayBaseURL
        if norm.relayBaseURL.isEmpty {
            let previousRelay = !unifiedAPIConfig.relayBaseURL.isEmpty ? unifiedAPIConfig.relayBaseURL : env.relayBaseURL
            switch norm.deploymentMode {
            case .officialRelay:
                if LunaDeploymentMode.isOfficialRelayURL(previousRelay) {
                    norm.relayBaseURL = previousRelay
                }
            case .privateDeployment:
                if !previousRelay.isEmpty && !LunaDeploymentMode.isOfficialRelayURL(previousRelay) {
                    norm.relayBaseURL = previousRelay
                }
            }
        }
        if norm.deploymentMode == .privateDeployment && LunaDeploymentMode.isOfficialRelayURL(norm.relayBaseURL) {
            norm.relayBaseURL = ""
        }
        if norm.mausBotURL.isEmpty { norm.mausBotURL = !LunaMausBotStore.shared.baseURL.isEmpty ? LunaMausBotStore.shared.baseURL : (!unifiedAPIConfig.mausBotURL.isEmpty ? unifiedAPIConfig.mausBotURL : env.mausBotURL) }
        if norm.remoteConfigURL.isEmpty { norm.remoteConfigURL = !unifiedAPIConfig.remoteConfigURL.isEmpty ? unifiedAPIConfig.remoteConfigURL : env.remoteConfigURL }

        let shouldClearRelayKey = LunaDeploymentMode.shouldClearRelayCredential(
            previousMode: prevMode,
            previousEffectiveRelayURL: prevEffectiveRelay,
            nextMode: norm.deploymentMode,
            nextEffectiveRelayURL: norm.effectiveRelayBaseURL
        )
        if shouldClearRelayKey {
            // 模式或中转域名变更时先清 Keychain 旧口令，禁止私有口令沿用到官方或其它域名
            LunaKeychain.deleteRelayAPIKey()
            if !env.relayAPIKey.isEmpty && norm.relayAPIKey == env.relayAPIKey {
                norm.relayAPIKey = ""
            }
        }

        unifiedAPIConfig = norm

        var sanitized = norm; sanitized.mausBotToken = ""; sanitized.relayAPIKey = ""; sanitized.remoteConfigToken = ""
        persist(sanitized, forKey: unifiedAPIConfigKey)
        if !norm.relayAPIKey.isEmpty { LunaKeychain.saveRelayAPIKey(norm.relayAPIKey) }
        if !norm.remoteConfigToken.isEmpty { LunaKeychain.saveRemoteConfigToken(norm.remoteConfigToken) }
        if !norm.mausBotURL.isEmpty || !norm.mausBotToken.isEmpty {
            LunaMausBotStore.shared.applyConfig(
                baseURL: norm.mausBotURL,
                token: norm.mausBotToken.isEmpty ? nil : norm.mausBotToken,
                triggerInitialSync: triggerInitialSync
            )
        }
        var syncedEnv = norm
        if syncedEnv.remoteConfigToken.isEmpty { syncedEnv.remoteConfigToken = env.remoteConfigToken }
        if syncedEnv.relayAPIKey.isEmpty && !shouldClearRelayKey { syncedEnv.relayAPIKey = env.relayAPIKey }
        if syncedEnv.mausBotToken.isEmpty { syncedEnv.mausBotToken = env.mausBotToken }
        if AppConfigStore.shared.config.api != syncedEnv { AppConfigStore.shared.config.api = syncedEnv; _ = AppConfigStore.shared.save(message: "已同步接口配置") }
    }

    func applyImportedConfigFile(_ file: LunaAgentConfigFile, triggerInitialSync: Bool = true) {
        var norm = file; norm.normalize(); saveUnifiedAPIConfig(norm.api, triggerInitialSync: triggerInitialSync)
        guard !norm.offices.isEmpty else { return }
        for cfg in norm.offices {
            let app = OfficeAppearanceKind(rawValue: cfg.appearanceRaw) ?? .macMini
            if let idx = offices.firstIndex(where: { $0.matchesDevice(id: cfg.id, name: cfg.name, label: cfg.deviceLabel) }) {
                offices[idx].name = cfg.name; offices[idx].deviceLabel = cfg.deviceLabel; offices[idx].appearance = app
            } else {
                offices.append(LunaOffice(id: cfg.id, name: cfg.name, deviceLabel: cfg.deviceLabel.isEmpty ? "已通过配置导入" : cfg.deviceLabel, appearance: app, isBound: false, lastSyncLabel: "配置导入", sourceTag: cfg.note.isEmpty ? "配置导入" : cfg.note))
            }
        }
        offices = LunaOffice.deduplicated(offices); persist(offices, forKey: customOfficesKey)
    }

    private static func firstString(in obj: [String: Any], keys: [String]) -> String {
        keys.compactMap { (obj[$0] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) }.first { !$0.isEmpty } ?? ""
    }

    struct PairApplyOutcome {
        let ok: Bool
        let message: String
        let userError: LunaUserFacingError?
        let hostName: String?
        let fingerprint: String?
    }

    enum PairStage {
        case recognized(hostName: String?)
        case handshaking
        case succeeded(fingerprint: String?)
    }

    func applyUnifiedPairQRCode(_ raw: String) async -> (ok: Bool, message: String) {
        let outcome = await applyUnifiedPairQRCodeDetailed(raw)
        return (outcome.ok, outcome.message)
    }

    func applyUnifiedPairQRCodeDetailed(
        _ raw: String,
        onStage: ((PairStage) -> Void)? = nil
    ) async -> PairApplyOutcome {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            let err = LunaErrorCatalog.error(for: .unrecognizedQR)
            return PairApplyOutcome(ok: false, message: "\(err.title)，\(err.detail)", userError: err, hostName: nil, fingerprint: nil)
        }

        // 优先使用统一的四格式解析器（v3 > openmausbot://pair > v2 > v1）
        guard let parsed = LunaPairPayloadParser.parse(raw: trimmed) else {
            let err = LunaErrorCatalog.error(for: .unrecognizedQR)
            return PairApplyOutcome(ok: false, message: "\(err.title)，\(err.detail)", userError: err, hostName: nil, fingerprint: nil)
        }

        if parsed.isExpired() {
            let err = LunaErrorCatalog.error(for: .expiredQR)
            return PairApplyOutcome(ok: false, message: "\(err.title)，\(err.detail)", userError: err, hostName: parsed.hostName, fingerprint: nil)
        }
        if parsed.filteredLoopbackOnly || parsed.endpoints.isEmpty {
            let err = LunaErrorCatalog.error(for: .differentNetwork)
            return PairApplyOutcome(ok: false, message: "\(err.title)，\(err.detail)", userError: err, hostName: parsed.hostName, fingerprint: nil)
        }

        onStage?(.recognized(hostName: parsed.hostName))

        var nextAPI = AppConfigStore.shared.config.api
        var resolvedHostName = parsed.hostName

        if parsed.requiresOneTimeRedemption {
            onStage?(.handshaking)
            #if os(iOS)
            let deviceLabel = UIDevice.current.userInterfaceIdiom == .pad ? "iPad · Luna Agent" : "iPhone · Luna Agent"
            #else
            let deviceLabel = "Mac · Luna Agent"
            #endif
            let redeemed = await LunaEndpointRouter.shared.raceAndRedeem(payload: parsed, deviceLabel: deviceLabel)
            switch redeemed {
            case .success(let result):
                nextAPI.mausBotURL = result.endpointURL
                nextAPI.mausBotToken = result.token
                let fallbackFP = LunaSPKIFingerprintVerifier.normalizedValidFingerprint(parsed.directConnectCertFingerprint)
                nextAPI.mausBotEndpoints = parsed.endpoints.compactMap { ep in
                    guard let k = LunaEndpointKind(rawValue: ep.kind.rawValue) else { return nil }
                    let fp = LunaPairPayloadParser.requiresDirectTLSPinning(urlString: ep.url, kind: ep.kind)
                        ? (ep.certFingerprint ?? fallbackFP)
                        : nil
                    return LunaEndpointCandidate(kind: k, url: ep.url, priority: ep.priority, certFingerprint: fp)
                }
                if let envId = result.envId, !envId.isEmpty { nextAPI.serverEnvironmentId = envId }
                if let srvId = result.serverId ?? parsed.serverId, !srvId.isEmpty { nextAPI.directConnectServerId = srvId }
                if let fp = fallbackFP ?? nextAPI.mausBotEndpoints.first(where: { $0.kind.isDirectChannel && $0.certFingerprint != nil })?.certFingerprint {
                    nextAPI.directConnectCertFingerprint = fp
                }
                if let h = result.hostName, !h.isEmpty { resolvedHostName = h }
            case .failure(let userErr):
                return PairApplyOutcome(ok: false, message: "\(userErr.title)，\(userErr.detail)", userError: userErr, hostName: parsed.hostName, fingerprint: nil)
            }
        } else {
            // 100% 向下兼容 v2 / v1 既有配对码（含直连自签证书指纹注册与多通道竞速回退）
            onStage?(.handshaking)
            let fallbackFP = LunaSPKIFingerprintVerifier.normalizedValidFingerprint(parsed.directConnectCertFingerprint)
            let specsWithFP: [LunaPairEndpointSpec] = parsed.endpoints.map { ep in
                if LunaPairPayloadParser.requiresDirectTLSPinning(urlString: ep.url, kind: ep.kind),
                   ep.certFingerprint == nil,
                   let fallbackFP {
                    return LunaPairEndpointSpec(kind: ep.kind, url: ep.url, priority: ep.priority, certFingerprint: fallbackFP)
                }
                return ep
            }
            LunaDirectTLSPinningStore.shared.replacePins(from: specsWithFP)
            if specsWithFP.count > 1,
               let winner = await LunaEndpointRouter.shared.raceEndpoints(
                   specsWithFP,
                   expectedEnvId: parsed.envId,
                   expectedServerId: parsed.serverId,
                   timeoutSeconds: nil,
                   bypassIPv6CircuitBreaker: true
               ) {
                nextAPI.mausBotURL = APIClient.trimBaseURL(winner.endpoint.url)
            } else if let first = specsWithFP.first {
                nextAPI.mausBotURL = first.url
            }
            if let tok = parsed.legacyToken, !tok.isEmpty {
                nextAPI.mausBotToken = tok
            }
            if let envId = parsed.envId, !envId.isEmpty { nextAPI.serverEnvironmentId = envId }
            if let srvId = parsed.serverId, !srvId.isEmpty { nextAPI.directConnectServerId = srvId }
            let validCandidates = specsWithFP.compactMap { ep -> LunaEndpointCandidate? in
                guard let k = LunaEndpointKind(rawValue: ep.kind.rawValue),
                      LunaAPIConfig.isAllowedEndpointURL(ep.url, kind: k) else { return nil }
                return LunaEndpointCandidate(kind: k, url: ep.url, priority: ep.priority, certFingerprint: ep.certFingerprint)
            }
            if !validCandidates.isEmpty {
                nextAPI.mausBotEndpoints = validCandidates
            }
            if let fp = fallbackFP ?? validCandidates.first(where: { $0.kind.isDirectChannel && $0.certFingerprint != nil })?.certFingerprint {
                nextAPI.directConnectCertFingerprint = fp
            }
        }

        if let v = parsed.relayBaseURL, !v.isEmpty {
            let prevMode = nextAPI.deploymentMode
            let prevEffective = nextAPI.effectiveRelayBaseURL
            nextAPI.relayBaseURL = v
            nextAPI.deploymentMode = LunaDeploymentMode.inferred(fromRelayBaseURL: v)
            if LunaDeploymentMode.shouldClearRelayCredential(
                previousMode: prevMode,
                previousEffectiveRelayURL: prevEffective,
                nextMode: nextAPI.deploymentMode,
                nextEffectiveRelayURL: nextAPI.effectiveRelayBaseURL
            ) {
                nextAPI.relayAPIKey = ""
            }
        }
        if let v = parsed.relayAPIKey, !v.isEmpty { nextAPI.relayAPIKey = v }
        if let v = parsed.relayAPIFormat, !v.isEmpty { nextAPI.relayAPIFormat = v }
        if let v = parsed.remoteConfigURL, !v.isEmpty { nextAPI.remoteConfigURL = v }
        if let v = parsed.remoteConfigToken, !v.isEmpty { nextAPI.remoteConfigToken = v }
        if let v = parsed.announcementURL, !v.isEmpty { nextAPI.announcementURL = v }
        if let v = parsed.e2eeRelayURL, !v.isEmpty { nextAPI.e2eeRelayURL = v }

        nextAPI.normalize()
        saveUnifiedAPIConfig(nextAPI)
        LunaEndpointRouter.shared.syncTLSPinsFromConfig()

        var e2eePinnedFingerprint: String? = nil
        if let pub = parsed.e2eePubKey, !pub.isEmpty {
            e2eePinnedFingerprint = try? LunaE2EEIdentityStore.shared.pinPeer(
                publicKeyBase64: pub,
                roomID: parsed.e2eeRoomId,
                relayWSURL: parsed.e2eeRelayURL
            )
        }
        if !parsed.knowledgeDirs.isEmpty || !parsed.projectDirs.isEmpty {
            AppConfigStore.shared.updateWorkspacePaths(
                knowledgeDirs: parsed.knowledgeDirs.isEmpty ? nil : parsed.knowledgeDirs,
                projectDirs: parsed.projectDirs.isEmpty ? nil : parsed.projectDirs,
                message: "已同步电脑端知识库与项目目录"
            )
        }

        if parsed.requiresOneTimeRedemption {
            // v3 / openmausbot 已经由 /api/auth/pair 实时验证并换得单设备长期 Token，直接加入当前 Apple ID 的 iCloud 多节点体系并秒进主界面
            let syncedRecord = LunaICloudMeshCoordinator.shared.registerPairedNode(
                displayName: resolvedHostName,
                serverEnvironmentId: nextAPI.serverEnvironmentId,
                directConnectServerId: nextAPI.directConnectServerId,
                certFingerprint: nextAPI.directConnectCertFingerprint,
                endpoints: nextAPI.mausBotEndpoints,
                primaryURL: nextAPI.mausBotURL,
                token: nextAPI.mausBotToken,
                e2eePublicKey: parsed.e2eePubKey
            )
            onStage?(.succeeded(fingerprint: e2eePinnedFingerprint))
            LunaEndpointRouter.shared.startMonitoringIfNeeded()
            Task { await AppSyncCoordinator.shared.syncAll(trigger: .manualReconnect, store: self) }
            LunaOnboardingState.shared.markCompleted()
            selectedTab = .inbox
            let cloudSuffix = (syncedRecord != nil && LunaICloudMeshCoordinator.shared.isICloudReady)
                ? "已自动加入你的 Apple 账号，其他设备无需重复扫码。"
                : ""
            let baseMsg = e2eePinnedFingerprint.map { "直连成功！已启用端到端加密（安全码 \($0)）。" } ?? "直连成功！现在可以直接和助手聊天了。"
            return PairApplyOutcome(ok: true, message: baseMsg + cloudSuffix, userError: nil, hostName: resolvedHostName, fingerprint: e2eePinnedFingerprint)
        }

        let tok = nextAPI.mausBotToken.isEmpty ? LunaMausBotStore.shared.resolvedToken : nextAPI.mausBotToken
        let testRes = await LunaMausBotStore.shared.testConnection(baseURL: nextAPI.mausBotURL, token: tok)
        if testRes.ok {
            let syncedRecord = LunaICloudMeshCoordinator.shared.registerPairedNode(
                displayName: resolvedHostName,
                serverEnvironmentId: nextAPI.serverEnvironmentId,
                directConnectServerId: nextAPI.directConnectServerId,
                certFingerprint: nextAPI.directConnectCertFingerprint,
                endpoints: nextAPI.mausBotEndpoints,
                primaryURL: nextAPI.mausBotURL,
                token: tok,
                e2eePublicKey: parsed.e2eePubKey
            )
            onStage?(.succeeded(fingerprint: e2eePinnedFingerprint))
            LunaEndpointRouter.shared.startMonitoringIfNeeded()
            Task { await AppSyncCoordinator.shared.syncAll(trigger: .manualReconnect, store: self) }
            LunaOnboardingState.shared.markCompleted()
            selectedTab = .inbox
            let cloudSuffix = (syncedRecord != nil && LunaICloudMeshCoordinator.shared.isICloudReady)
                ? "已自动加入你的 Apple 账号，其他设备无需重复扫码。"
                : ""
            let baseMsg = e2eePinnedFingerprint.map { "直连成功！已启用端到端加密（安全码 \($0)）。" } ?? "直连成功！现在可以直接和助手聊天了。"
            return PairApplyOutcome(ok: true, message: baseMsg + cloudSuffix, userError: nil, hostName: resolvedHostName, fingerprint: e2eePinnedFingerprint)
        }
        let fallbackErr = LunaErrorCatalog.map(
            hasOnlyLocalEndpoints: parsed.endpoints.allSatisfy { $0.kind.isLocalNetwork },
            isOnCellularOnly: LunaEndpointRouter.shared.isOnCellularOnly
        )
        return PairApplyOutcome(ok: false, message: "\(fallbackErr.title)，\(fallbackErr.detail)", userError: fallbackErr, hostName: resolvedHostName, fingerprint: nil)
    }

    var workbenchLastSyncedDisplay: String {
        let raw = workbench.generatedAt.trimmingCharacters(in: .whitespacesAndNewlines)
        return raw.isEmpty ? "尚未同步" : LunaTokenFormatter.localDateTimeDisplay(from: raw)
    }

    func saveWorkbench() {
        persist(workbench, forKey: workbenchKey)
        let snap = workbench, url = Self.workbenchSnapshotFileURL
        Task.detached(priority: .utility) { if let d = try? Self.encoder.encode(snap) { try? d.write(to: url, options: .atomic) } }
    }
    func saveWorkbenchTests() { persist(workbenchTests, forKey: workbenchTestsKey) }
    func saveWorkbenchAdvices() { persist(workbenchAdvices, forKey: workbenchAdvicesKey) }

    @discardableResult
    func fetchWorkbenchSnapshotFromServer(force: Bool = false) async -> Bool {
        if !force, let last = lastWorkbenchFetchAt, Date().timeIntervalSince(last) < 30 { return false }
        let maus = LunaMausBotStore.shared, base = APIClient.trimBaseURL(maus.baseURL), token = maus.resolvedToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !base.isEmpty, (!token.isEmpty || LunaAPIConfig.isLoopbackURL(base)) else { return false }
        if force { await APIClient.shared.invalidateCache(matchingPathSubstring: "/api/workbench/snapshot") }
        do {
            let res = try await APIClient.shared.getDataWithCache(baseURL: base, token: token, path: "/api/workbench/snapshot", timeout: 15, coalesce: !force)
            if !force && res.notModified && !workbench.generatedAt.isEmpty { lastWorkbenchFetchAt = Date(); return true }
            let decoded: LunaWorkbenchData? = await Task.detached(priority: .userInitiated) {
                if let direct = try? APIClient.decoder.decode(LunaWorkbenchData.self, from: res.data),
                   (!direct.generatedAt.isEmpty || !direct.providerChannels.isEmpty || !direct.skills.isEmpty || !direct.brainNotes.isEmpty || !direct.devices.isEmpty) { return direct }
                if let w = try? JSONSerialization.jsonObject(with: res.data) as? [String: Any], let inner = (w["snapshot"] ?? w["data"] ?? w["workbench"]),
                   JSONSerialization.isValidJSONObject(inner), let d = try? JSONSerialization.data(withJSONObject: inner) {
                    return try? APIClient.decoder.decode(LunaWorkbenchData.self, from: d)
                }
                return nil
            }.value
            guard let snap = decoded else { return false }
            workbench = snap; lastWorkbenchFetchAt = Date(); saveWorkbench(); return true
        } catch { return false }
    }

    private func wbNowString() -> String { Self.wbNowFormatter.string(from: Date()) }

    func requestWorkbenchSnapshotSync() async {
        if await fetchWorkbenchSnapshotFromServer(force: true) { actionNotice = "已从电脑端同步最新工作台快照"; return }
        await sendWorkbenchPromptToPrimaryBot(title: "【工作台配置同步】刷新工作台配置快照", body: "请从最新真值刷新工作台配置快照，检查无明文密钥后供客户端拉取。\n当前快照时间：\(workbench.generatedAt.isEmpty ? "尚未同步" : workbench.generatedAt)")
    }

    private static func sanitizeNoPlaintextSecrets(_ raw: String) -> String {
        redactionRegexes.reduce(raw) { $1.stringByReplacingMatches(in: $0, range: NSRange($0.startIndex..<$0.endIndex, in: $0), withTemplate: "[REDACTED_SECRET_REF_ONLY]") }
    }

    func syncWorkbenchChangeToLifeOS(category: String, itemTitle: String, sourcePath: String, updatedContent: String) async {
        let safe = Self.sanitizeNoPlaintextSecrets(updatedContent)
        let goal = (sourcePath.contains("models-in-use.yaml") || sourcePath.contains("models-config.json"))
            ? "用户已在 Luna Agent 工作台「模型与供应」中修改并确认了这项配置，请按下方内容更新模型配置并刷新工作台快照，随后校验提交（严守无明文密钥边界）。"
            : "用户已在 Luna Agent 工作台中修改并确认了这项配置，请按下方结构化变更内容更新对应配置文件，随后刷新工作台快照并校验提交（严守无明文密钥边界）。"
        let ok = await sendWorkbenchPromptToPrimaryBot(title: "【工作台配置调节】\(category) · \(itemTitle)", body: "目标：\(goal)\n文件路径：\(sourcePath)\n变更内容（已脱敏）：\n\(String(safe.prefix(6000)))", switchToInbox: false)
        actionNotice = ok ? "已将「\(category) · \(itemTitle)」变更指令提交主助手落盘" : "提交失败，请确认 AI 服务已连接"
    }

    private func recordEndpointTest(key: String, label: String, endpoint: String, outcome: LunaWBTestOutcome, latencyMs: Int? = nil, statusCode: Int? = nil, summary: String) {
        workbenchTests[key] = LunaWBTestRecord(id: key, targetKey: key, targetLabel: label, endpoint: endpoint, outcome: outcome, latencyMs: latencyMs, statusCode: statusCode, summary: summary, testedAt: wbNowString(), issueId: nil, issueIdentifier: nil)
        saveWorkbenchTests()
    }

    func runQuickEndpointTest(targetKey: String, targetLabel: String, endpoint: String) async {
        let trimmed = endpoint.trimmingCharacters(in: .whitespacesAndNewlines)
        workbenchTestingKeys.insert(targetKey); defer { workbenchTestingKeys.remove(targetKey) }
        let low = trimmed.lowercased()
        if low.isEmpty || low.contains("127.0.0.1") || low.contains("localhost") || low.contains("::1") {
            recordEndpointTest(key: targetKey, label: targetLabel, endpoint: trimmed, outcome: .localOnly, summary: trimmed.isEmpty ? "未填入口地址，需由服务端主机实测。" : "该地址为本机内网，手机无法直连；请点「实测出字」由服务端主机验证。"); return
        }
        guard let url = URL(string: trimmed.hasPrefix("http") ? trimmed : "https://\(trimmed)") else {
            recordEndpointTest(key: targetKey, label: targetLabel, endpoint: trimmed, outcome: .failed, summary: "入口地址格式无效。"); return
        }
        var req = URLRequest(url: url, timeoutInterval: 6); req.httpMethod = "HEAD"
        let start = Date()
        do {
            let (_, resp) = try await LunaNetworkTransport.shared.data(for: req, pool: .ephemeral, resourceTimeout: 6)
            let ms = max(1, Int(Date().timeIntervalSince(start) * 1000)), code = (resp as? HTTPURLResponse)?.statusCode ?? 0, ok = (200..<500).contains(code)
            recordEndpointTest(key: targetKey, label: targetLabel, endpoint: trimmed, outcome: ok ? .ok : .failed, latencyMs: ms, statusCode: code, summary: ok ? "通道可达（响应约 \(ms)ms）。" : "电脑端暂时繁忙，请稍后再试。")
        } catch { recordEndpointTest(key: targetKey, label: targetLabel, endpoint: trimmed, outcome: .failed, summary: APIClient.friendlyErrorMessage(error, fallback: "暂时连不上这条线路，请稍后再试。")) }
    }

    func requestServerRealModelTest(targetKey: String, targetLabel: String, channelName: String, endpoint: String, authRef: String = "", modelName: String? = nil) async {
        workbenchTestingKeys.insert(targetKey); defer { workbenchTestingKeys.remove(targetKey) }
        let ok = await sendWorkbenchPromptToPrimaryBot(title: "【模型通道实测】\(targetLabel)", body: "请在服务端主机上对以下模型通道做一次只读最小出字测试，汇报连通性、首字耗时与报错（不修改配置）：\n- 通道：\(channelName)\n- 入口：\(endpoint)\n- 凭据引用：\(authRef.isEmpty ? "无" : authRef)\n- 模型：\(modelName ?? "默认")", switchToInbox: false)
        recordEndpointTest(key: targetKey, label: targetLabel, endpoint: endpoint, outcome: ok ? .remoteDispatched : .failed, summary: ok ? "已派发给主助手在服务端实测，请到「Luna 助理」页查看结果。" : "派发失败，请先连接 AI 服务。")
    }

    func advices(forModule moduleKey: String, itemKey: String? = nil) -> [LunaWBAdviceRecord] { workbenchAdvices.filter { $0.moduleKey == moduleKey && (itemKey?.isEmpty != false || $0.itemKey == itemKey) } }
    func activeAdviceCount(forModule moduleKey: String) -> Int { workbenchAdvices.filter { $0.moduleKey == moduleKey && ($0.status == .analyzing || $0.status == .pendingConfirm) }.count }
    var totalPendingWorkbenchAdvices: Int { workbenchAdvices.filter { $0.status == .analyzing || $0.status == .pendingConfirm }.count }

    @discardableResult
    func requestWorkbenchAIAdvice(moduleKey: String, moduleTitle: String, itemKey: String = "module", itemTitle: String, sourcePath: String, currentContent: String, focusNote: String = "", generateNewVaultTemplate: Bool = false) async -> LunaWBAdviceRecord? {
        let focus = focusNote.trimmingCharacters(in: .whitespacesAndNewlines)
        let ok = await sendWorkbenchPromptToPrimaryBot(title: generateNewVaultTemplate ? "【新库配置生成】\(itemTitle)" : "【AI 只读优化建议】\(moduleTitle) · \(itemTitle)", body: "重要红线：本次仅做只读分析并给出具体方案，在用户明确回复确认前严禁修改任何文件！\n所属模块：\(moduleTitle)\n检查对象：\(itemTitle)\n路径：\(sourcePath)\n补充关注点：\(focus.isEmpty ? "全面检查并给出可落地建议" : focus)\n当前内容：\n\(String(currentContent.prefix(2000)))", switchToInbox: false)
        let now = wbNowString()
        let record = LunaWBAdviceRecord(id: "adv-\(UUID().uuidString.prefix(8))", moduleKey: moduleKey, moduleTitle: moduleTitle, itemKey: itemKey, itemTitle: itemTitle, sourcePath: sourcePath, focusNote: focus, issueId: LunaMausBotStore.shared.primaryBot?.activeThreadId ?? "", issueIdentifier: LunaMausBotStore.shared.primaryBot?.name, status: ok ? .pendingConfirm : .dismissed, latestAdviceText: ok ? "已发给主助手进行只读分析，可前往「Luna 助理」页查看完整回复并确认执行。" : "发送失败，请先连接 Luna Agent 电脑端。", createdAt: now, updatedAt: now, userDecisionNote: nil)
        if ok { workbenchAdvices.insert(record, at: 0); saveWorkbenchAdvices() }
        return ok ? record : nil
    }

    func refreshWorkbenchAdvice(_ adviceId: String) async {
        guard let idx = workbenchAdvices.firstIndex(where: { $0.id == adviceId }) else { return }
        workbenchRefreshingAdviceIds.insert(adviceId); defer { workbenchRefreshingAdviceIds.remove(adviceId) }
        guard let primary = LunaMausBotStore.shared.primaryBot else { return }
        await LunaMausBotStore.shared.loadMessages(threadId: primary.activeThreadId)
        if let last = (LunaMausBotStore.shared.messagesByThread[primary.activeThreadId] ?? []).last(where: { $0.role == "assistant" && !($0.text ?? "").isEmpty }) {
            workbenchAdvices[idx].latestAdviceText = String((last.text ?? "").prefix(800)); workbenchAdvices[idx].status = .pendingConfirm; workbenchAdvices[idx].updatedAt = wbNowString(); saveWorkbenchAdvices()
        }
    }

    func refreshWorkbenchAdvices(forModule moduleKey: String) async {
        for rec in workbenchAdvices where rec.moduleKey == moduleKey && (rec.status == .analyzing || rec.status == .pendingConfirm) { await refreshWorkbenchAdvice(rec.id) }
    }

    func approveWorkbenchAdvice(_ adviceId: String) async -> Bool {
        guard let idx = workbenchAdvices.firstIndex(where: { $0.id == adviceId }) else { return false }
        let rec = workbenchAdvices[idx]
        let ok = await sendWorkbenchPromptToPrimaryBot(title: "【确认执行优化】\(rec.moduleTitle) · \(rec.itemTitle)", body: "用户已确认采纳上述建议，请按建议执行修改、跑完校验并回报结果。", switchToInbox: false)
        if ok { workbenchAdvices[idx].status = .approved; workbenchAdvices[idx].userDecisionNote = "已确认，按建议执行"; workbenchAdvices[idx].updatedAt = wbNowString(); saveWorkbenchAdvices() }
        return ok
    }

    func commentWorkbenchAdvice(_ adviceId: String, instruction: String) async -> Bool {
        let t = instruction.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, let idx = workbenchAdvices.firstIndex(where: { $0.id == adviceId }) else { return false }
        let rec = workbenchAdvices[idx]
        let ok = await sendWorkbenchPromptToPrimaryBot(title: "【优化批注】\(rec.moduleTitle) · \(rec.itemTitle)", body: "用户批注指示（请严格按以下要求执行）：\n\n\(t)", switchToInbox: false)
        if ok { workbenchAdvices[idx].status = .approved; workbenchAdvices[idx].userDecisionNote = t; workbenchAdvices[idx].updatedAt = wbNowString(); saveWorkbenchAdvices() }
        return ok
    }

    func dismissWorkbenchAdvice(_ adviceId: String, notifySession: Bool = false) async {
        guard let idx = workbenchAdvices.firstIndex(where: { $0.id == adviceId }) else { return }
        workbenchAdvices[idx].status = .dismissed; workbenchAdvices[idx].userDecisionNote = "已忽略"; workbenchAdvices[idx].updatedAt = wbNowString(); saveWorkbenchAdvices()
    }

    func openWorkbenchSession(issueId: String) { selectedTab = .inbox }

    @discardableResult
    private func sendWorkbenchPromptToPrimaryBot(title: String, body: String, switchToInbox: Bool = true) async -> Bool {
        guard let primary = LunaMausBotStore.shared.primaryBot else { actionNotice = "尚未连接 Luna Agent 电脑端，请先扫码直连"; return false }
        let ok = await LunaMausBotStore.shared.sendMessage(to: primary, threadId: nil, text: "\(title)\n\n\(body)")
        if ok && switchToInbox { selectedTab = .inbox }
        return ok
    }

    private func persist<T: Encodable>(_ value: T, forKey key: String) { if let d = try? Self.encoder.encode(value) { defaults.set(d, forKey: key) } }
}
