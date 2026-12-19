import Foundation
import LunaCore

// MARK: - 引擎实例、认证流程、CLI 检测、API Provider 与模型目录管理

extension LunaMausBotStore {

    nonisolated static func parseInstances(from data: Data) -> [LunaMausInstance] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let arr = root["instances"] as? [[String: Any]] else { return [] }
        return arr.compactMap { d in
            let rawId = (d["instanceId"] as? String) ?? (d["id"] as? String) ?? ""
            guard !rawId.isEmpty else { return nil }
            let rawLabel = (d["displayName"] as? String) ?? (d["label"] as? String) ?? ""
            let label = rawLabel.isEmpty ? rawId : rawLabel
            let provider = (d["driverKind"] as? String) ?? (d["provider"] as? String) ?? rawId
            guard !LunaDeprecatedProviderFilter.isDeprecated(id: rawId, label: label, provider: provider) else { return nil }

            let snap = d["snapshot"] as? [String: Any]; let acc = snap?["account"] as? [String: Any]
            let modelsObj = d["models"] as? [String: Any]
            let options = ((modelsObj?["options"] as? [[String: Any]]) ?? []).compactMap { ($0["id"] as? String) ?? ($0["value"] as? String) }.filter { !$0.isEmpty }
            let caps = d["capabilities"] as? [String: Any]; let usesVariants = (caps?["modelVariants"] as? Bool) ?? false
            var efforts = (caps?["effortLevels"] as? [String]) ?? []; if efforts.isEmpty && usesVariants { efforts = ["low", "medium", "high"] }
            return LunaMausInstance(
                id: rawId, label: label, provider: provider, access: (d["access"] as? String) ?? "subscription",
                state: (snap?["state"] as? String) ?? "unknown", authenticated: snap?["authenticated"] as? Bool,
                version: snap?["version"] as? String, accountEmail: acc?["email"] as? String, accountOrg: acc?["organization"] as? String,
                reason: snap?["reason"] as? String, billing: snap?["billing"] as? String, authMethod: (d["authentication"] as? [String: Any])?["method"] as? String,
                endpointUrl: (d["url"] as? String) ?? (d["endpointUrl"] as? String), defaultModel: (modelsObj?["default"] as? String) ?? "",
                modelOptions: options, effortLevels: efforts, defaultEffort: (caps?["defaultEffort"] as? String) ?? (usesVariants ? "medium" : ""), usesModelVariants: usesVariants
            )
        }
    }

    nonisolated private static func parseServerAPIConfig(from data: Data) -> LunaMausServerAPIConfig? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        func st(_ k: String) -> LunaMausAPIProviderStatus {
            let d = root[k] as? [String: Any]
            return LunaMausAPIProviderStatus(configured: (d?["configured"] as? Bool) ?? false, url: (d?["url"] as? String) ?? "", everyClaudeBot: (d?["everyClaudeBot"] as? Bool) ?? true)
        }
        return LunaMausServerAPIConfig(anthropic: st("anthropic"), openai: st("openai"), openaiCompat: st("openaiCompat"), openrouter: st("openrouter"), xai: st("xai"), mistral: st("mistral"), cerebras: st("cerebras"), groq: st("groq"), greenference: st("greenference"), meta: st("meta"))
    }

    nonisolated private static func parseAuthFlow(_ obj: [String: Any]) -> LunaMausAuthFlowState {
        LunaMausAuthFlowState(
            phase: (obj["phase"] as? String) ?? "waiting", flowId: (obj["flowId"] as? String) ?? "", userCode: obj["userCode"] as? String,
            verificationUrl: (obj["verificationUrl"] as? String) ?? (obj["verificationUri"] as? String),
            authorizeUrl: (obj["authorizeUrl"] as? String) ?? (obj["url"] as? String), instructions: obj["instructions"] as? String, error: obj["error"] as? String
        )
    }

    nonisolated private static func parseContextMode(from data: Data) -> LunaContextAutoCompactMode? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        for obj in [root, root["config"] as? [String: Any], root["data"] as? [String: Any], root["context"] as? [String: Any]].compactMap({ $0 }) {
            if let raw = (obj["contextMode"] as? String ?? obj["mode"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), let m = LunaContextAutoCompactMode(rawValue: raw) { return m }
            if let ctx = obj["context"] as? [String: Any] {
                if let raw = (ctx["contextMode"] as? String ?? ctx["mode"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), let m = LunaContextAutoCompactMode(rawValue: raw) { return m }
                if let at = ctx["compactAt"] as? Double, at > 0 && at <= 1.0 { return at <= 0.60 ? .eco : .deep }
            }
        }
        return nil
    }

    public func refreshInstances() async {
        reloadConfigFromPersistence(); guard isConfigured else { return }
        do {
            let res = try await APIClient.shared.getDataWithCache(baseURL: baseURL, token: resolvedToken, path: "/api/instances", timeout: 18, coalesce: true, freshTTL: 30)
            if res.notModified && !instances.isEmpty { return }
            let parsed = await Task.detached(priority: .userInitiated) { Self.parseInstances(from: res.data) }.value
            if !parsed.isEmpty && parsed != instances { instances = parsed }
        } catch { LunaLog.network.debug("refreshInstances ignored error: \(error.localizedDescription, privacy: .public)") }
    }

    public func refreshServerConfig() async {
        reloadConfigFromPersistence(); guard isConfigured else { return }
        do {
            let res = try await APIClient.shared.getDataWithCache(baseURL: baseURL, token: resolvedToken, path: "/api/config", timeout: 18, coalesce: true, freshTTL: 30)
            if res.notModified && serverAPIConfig != .empty { return }
            let (cfg, mode) = await Task.detached(priority: .userInitiated) { (Self.parseServerAPIConfig(from: res.data), Self.parseContextMode(from: res.data)) }.value
            if let cfg, cfg != serverAPIConfig { serverAPIConfig = cfg }
            if let mode {
                contextModeSyncedToGateway = true
                if contextAutoCompactMode != mode { contextAutoCompactMode = mode; defaults.set(mode.rawValue, forKey: contextAutoCompactModeKey) }
            }
        } catch { LunaLog.network.debug("refreshServerConfig ignored error: \(error.localizedDescription, privacy: .public)") }
    }

    private static func friendlyProviderError(statusCode: Int?, data: Data? = nil, error: Error? = nil, action: String) -> String {
        if let data, let serverMsg = Self.extractServerError(from: data)?.trimmingCharacters(in: .whitespacesAndNewlines), !serverMsg.isEmpty {
            if serverMsg.range(of: #"\p{Han}"#, options: .regularExpression) != nil && !serverMsg.contains("HTTP ") {
                return "\(action)失败：\(String(serverMsg.prefix(100)))"
            }
        }
        if let code = statusCode {
            switch code {
            case 401, 403: return "\(action)失败：连接口令已失效，请在设置里重新扫码连接。"
            case 404: return "\(action)失败：电脑端暂不支持这项操作，请更新电脑端后再试。"
            case 429: return "\(action)失败：请求太频繁了，请稍等几秒再试。"
            case 500...599: return "\(action)失败：电脑端服务正忙，请稍后重试。"
            default: return "\(action)失败：服务暂时没有响应，请稍后重试。"
            }
        }
        if let urlErr = error as? URLError {
            if urlErr.code == .timedOut { return "\(action)超时，请检查网络后再试一次。" }
            if [.notConnectedToInternet, .networkConnectionLost, .cannotFindHost, .cannotConnectToHost].contains(urlErr.code) {
                return "\(action)失败：连不上你的电脑端，请检查网络后重试。"
            }
        }
        return "\(action)失败，请检查网络后再试一次。"
    }

    private func performJSONAction(path: String, method: String = "POST", body: [String: Any]? = nil, timeout: TimeInterval = 25, errorPrefix: String, successMessage: String, parseInstancesFromResponse: Bool = false, refreshInstancesAfter: Bool = false, refreshServerConfigAfter: Bool = false) async -> (ok: Bool, message: String) {
        guard isConfigured else { return (false, "还没连上电脑端，请先在设置中扫码连接。") }
        do {
            let (data, http) = try await APIClient.shared.send(baseURL: baseURL, token: resolvedToken, path: path, method: method, jsonBody: body, timeout: timeout)
            guard (200...299).contains(http.statusCode) else { return (false, Self.friendlyProviderError(statusCode: http.statusCode, data: data, action: errorPrefix)) }
            if parseInstancesFromResponse {
                let parsed = await Task.detached(priority: .userInitiated) { Self.parseInstances(from: data) }.value
                if !parsed.isEmpty { instances = parsed }
            }
            if refreshServerConfigAfter { await refreshServerConfig() }
            if refreshInstancesAfter { await refreshInstances() }
            return (true, successMessage)
        } catch { return (false, Self.friendlyProviderError(statusCode: nil, error: error, action: errorPrefix)) }
    }

    private func sendAndParseObject(path: String, body: [String: Any], timeout: TimeInterval, errorPrefix: String, refreshInstancesFirst: Bool = false, fallbackSuccess: String, parse: @Sendable @escaping ([String: Any]) -> (Bool, String)) async -> (ok: Bool, message: String) {
        guard isConfigured else { return (false, "还没连上电脑端，请先在设置中扫码连接。") }
        do {
            let (data, http) = try await APIClient.shared.send(baseURL: baseURL, token: resolvedToken, path: path, method: "POST", jsonBody: body, timeout: timeout)
            if refreshInstancesFirst { await refreshInstances() }
            guard (200...299).contains(http.statusCode) else { return (false, Self.friendlyProviderError(statusCode: http.statusCode, data: data, action: errorPrefix)) }
            return await Task.detached(priority: .userInitiated) {
                guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return (true, fallbackSuccess) }
                return parse(obj)
            }.value
        } catch { return (false, Self.friendlyProviderError(statusCode: nil, error: error, action: errorPrefix)) }
    }

    public func checkInstance(instanceId: String) async -> (ok: Bool, message: String) {
        await sendAndParseObject(path: "/api/instances/\(instanceId)/check", body: [:], timeout: 30, errorPrefix: "连接检测", refreshInstancesFirst: true, fallbackSuccess: "连接正常，可以正常使用") { obj in
            if (obj["ok"] as? Bool) == false {
                let raw = (obj["error"] as? String) ?? (obj["message"] as? String) ?? ""
                let hasCJK = raw.range(of: #"\p{Han}"#, options: .regularExpression) != nil
                return (false, (hasCJK && !raw.contains("HTTP ")) ? raw : "暂时连不上，请检查登录状态或密钥后重试")
            }
            return (true, "连接正常，可以正常使用")
        }
    }

    public func refreshInstanceModels(instanceId: String) async -> (ok: Bool, message: String) {
        await performJSONAction(path: "/api/instances/\(instanceId)/refresh-models", body: [:], timeout: 30, errorPrefix: "刷新模型失败", successMessage: "模型列表已刷新", parseInstancesFromResponse: true)
    }

    public func startInstanceAuth(instanceId: String) async -> (ok: Bool, flow: LunaMausAuthFlowState?, message: String) {
        guard isConfigured else { return (false, nil, "还没连上电脑端，请先在设置中扫码连接。") }
        do {
            let (data, http) = try await APIClient.shared.send(baseURL: baseURL, token: resolvedToken, path: "/api/instances/\(instanceId)/auth/start", method: "POST", jsonBody: [:], timeout: 30)
            guard (200...299).contains(http.statusCode) else { return (false, nil, Self.friendlyProviderError(statusCode: http.statusCode, data: data, action: "启动登录")) }
            let flow = await Task.detached(priority: .userInitiated) { ((try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["auth"] as? [String: Any]).map(Self.parseAuthFlow) }.value
            if let flow { if flow.phase == "succeeded" { await refreshInstances() }; return (true, flow, flow.phase == "succeeded" ? "登录成功" : "请按指引完成账号登录") }
            return (true, nil, "已发起登录流程")
        } catch { return (false, nil, Self.friendlyProviderError(statusCode: nil, error: error, action: "启动登录")) }
    }

    public func pollInstanceAuthStatus(instanceId: String, flowId: String) async -> LunaMausAuthFlowState? {
        guard isConfigured else { return nil }
        let q = flowId.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? flowId
        guard let res = try? await APIClient.shared.getDataWithCache(baseURL: baseURL, token: resolvedToken, path: "/api/instances/\(instanceId)/auth/status?flowId=\(q)", timeout: 15, coalesce: false, useETagCache: false) else { return nil }
        let flow = await Task.detached(priority: .userInitiated) { ((try? JSONSerialization.jsonObject(with: res.data) as? [String: Any])?["auth"] as? [String: Any]).map(Self.parseAuthFlow) }.value
        if flow?.phase == "succeeded" { await refreshInstances() }
        return flow
    }

    public func completeInstanceAuth(instanceId: String, flowId: String, codeOrCallback: String) async -> (ok: Bool, message: String) {
        let t = codeOrCallback.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return (false, "请粘贴授权码或回调链接") }
        return await performJSONAction(path: "/api/instances/\(instanceId)/auth/complete", body: t.lowercased().hasPrefix("http") ? ["flowId": flowId, "callbackUrl": t] : ["flowId": flowId, "code": t], timeout: 30, errorPrefix: "提交授权码失败", successMessage: "账号登录已完成", refreshInstancesAfter: true)
    }

    public func cancelInstanceAuth(instanceId: String, flowId: String) async {
        guard isConfigured, !flowId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        _ = try? await APIClient.shared.send(
            baseURL: baseURL,
            token: resolvedToken,
            path: "/api/instances/\(instanceId)/auth/cancel",
            method: "POST",
            jsonBody: ["flowId": flowId],
            timeout: 12
        )
    }

    public func fetchAvailableEngineCount() async -> Int? {
        reloadConfigFromPersistence()
        guard isConfigured else { return nil }
        do {
            let (data, http) = try await APIClient.shared.send(
                baseURL: baseURL,
                token: resolvedToken,
                path: "/api/health/engines",
                method: "GET",
                timeout: 8
            )
            guard (200...299).contains(http.statusCode) else { return nil }
            return LunaModelSetupOnboardingPolicyCore.parseEngineCount(from: data)
        } catch {
            return nil
        }
    }

    public func fetchDefaultModelSelection() async -> LunaMausBotModelSelection? {
        reloadConfigFromPersistence()
        guard isConfigured else { return nil }
        do {
            let (data, http) = try await APIClient.shared.send(
                baseURL: baseURL,
                token: resolvedToken,
                path: "/api/bot-defaults",
                method: "GET",
                timeout: 12
            )
            guard (200...299).contains(http.statusCode) else { return nil }
            return await Task.detached(priority: .userInitiated) {
                guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let sel = root["modelSelection"] as? [String: Any] else { return nil }
                let inst = (sel["instanceId"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let model = (sel["model"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                guard !inst.isEmpty || !model.isEmpty else { return nil }
                return LunaMausBotModelSelection(
                    instanceId: inst.isEmpty ? nil : inst,
                    model: model.isEmpty ? nil : model,
                    effort: (sel["effort"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                    variant: (sel["variant"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                )
            }.value
        } catch {
            return nil
        }
    }

    public func updateDefaultModelSelection(instanceId: String, model: String, effort: String? = nil) async -> (ok: Bool, message: String) {
        reloadConfigFromPersistence()
        guard isConfigured else { return (false, "还没连上电脑端，请先在设置中扫码连接。") }
        let cleanInst = instanceId.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanModel = model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanInst.isEmpty, !cleanModel.isEmpty else { return (false, "请先选好模型来源和模型名称。") }
        var sel: [String: Any] = ["instanceId": cleanInst, "model": cleanModel]
        if let e = effort?.trimmingCharacters(in: .whitespacesAndNewlines), !e.isEmpty {
            sel[isVariantEngine(cleanInst) ? "variant" : "effort"] = e
        }
        let shortModel = cleanModel.components(separatedBy: "/").last ?? cleanModel
        return await performJSONAction(
            path: "/api/bot-defaults",
            method: "PATCH",
            body: ["modelSelection": sel],
            timeout: 20,
            errorPrefix: "保存默认模型",
            successMessage: "已将默认模型设为 \(shortModel)",
            refreshInstancesAfter: false
        )
    }

    public func signOutInstance(instanceId: String) async -> (ok: Bool, message: String) {
        await performJSONAction(path: "/api/instances/\(instanceId)/auth/sign-out", body: [:], timeout: 20, errorPrefix: "退出登录失败", successMessage: "已退出当前账号", parseInstancesFromResponse: true)
    }

    public func addClaudeAccount(displayName: String, configDir: String = "") async -> (ok: Bool, message: String) {
        var body: [String: Any] = ["displayName": displayName.trimmingCharacters(in: .whitespacesAndNewlines)]
        let dir = configDir.trimmingCharacters(in: .whitespacesAndNewlines); if !dir.isEmpty { body["configDir"] = dir }
        return await performJSONAction(path: "/api/instances/claude-accounts", body: body, timeout: 20, errorPrefix: "新增 Claude 账号失败", successMessage: "已新增 Claude 账号「\(displayName)」", parseInstancesFromResponse: true)
    }

    public func addChatGPTAccount(displayName: String) async -> (ok: Bool, message: String) {
        await performJSONAction(path: "/api/instances/chatgpt-accounts", body: ["displayName": displayName.trimmingCharacters(in: .whitespacesAndNewlines)], timeout: 20, errorPrefix: "新增 ChatGPT 账号失败", successMessage: "已新增 ChatGPT 账号「\(displayName)」", parseInstancesFromResponse: true)
    }

    public func addAntigravityAccount(displayName: String, sourceInstanceId: String = "antigravity") async -> (ok: Bool, message: String) {
        await performJSONAction(path: "/api/instances/antigravity-accounts", body: ["displayName": displayName.trimmingCharacters(in: .whitespacesAndNewlines), "sourceInstanceId": sourceInstanceId.trimmingCharacters(in: .whitespacesAndNewlines)], timeout: 20, errorPrefix: "新增 Antigravity 账号失败", successMessage: "已新增 Antigravity 账号「\(displayName)」", parseInstancesFromResponse: true)
    }

    public func installInstance(instanceId: String) async -> (ok: Bool, message: String) {
        await performJSONAction(path: "/api/instances/\(instanceId)/install", body: [:], timeout: 180, errorPrefix: "安装失败", successMessage: "已安装并激活 \(instanceId) 官方运行环境", parseInstancesFromResponse: true)
    }

    public func fetchCLICandidates(name: String) async -> [String] {
        guard isConfigured else { return [] }
        let q = name.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? name
        guard let data = try? await APIClient.shared.getData(baseURL: baseURL, token: resolvedToken, path: "/api/cli-candidates?name=\(q)", timeout: 15, coalesce: true) else { return [] }
        return await Task.detached(priority: .userInitiated) { ((try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["candidates"] as? [String]) ?? [] }.value
    }

    public func testCLI(cli: String, driver: String) async -> (ok: Bool, message: String) {
        await sendAndParseObject(path: "/api/cli-test", body: ["cli": cli, "driver": driver], timeout: 20, errorPrefix: "CLI 检测失败", fallbackSuccess: "CLI 检测通过") { obj in
            let ok = (obj["ok"] as? Bool) ?? false; let ver = (obj["version"] as? String) ?? ""; let err = (obj["error"] as? String) ?? ""
            return (ok, ok ? "CLI 可用\(ver.isEmpty ? "" : " · \(ver)")" : (err.isEmpty ? "CLI 无法启动" : err))
        }
    }

    public func updateInstanceCLI(instanceId: String, cli: String) async -> (ok: Bool, message: String) {
        let t = cli.trimmingCharacters(in: .whitespacesAndNewlines)
        return await performJSONAction(path: "/api/instances/\(instanceId)", method: "PATCH", body: ["cli": t], timeout: 25, errorPrefix: "更新 CLI 路径失败", successMessage: t.isEmpty ? "已恢复默认 CLI 路径" : "已保存 CLI 路径并同步到 Luna Agent", parseInstancesFromResponse: true)
    }

    public func effectiveModelOptions(for instanceId: String) -> [String] {
        _ = catalogRevision
        let all = (AppConfigStore.shared.config.agentCatalog.customModelsByInstance[instanceId] ?? [])
            + (AppConfigStore.shared.config.agentCatalog.customAgents.first(where: { $0.id == instanceId })?.customModels ?? [])
            + (instances.first(where: { $0.id == instanceId })?.modelOptions ?? [])
        var seen: Set<String> = []
        return all.compactMap { let t = $0.trimmingCharacters(in: .whitespacesAndNewlines); return (!t.isEmpty && !LunaDeprecatedProviderFilter.isDeprecated(t) && seen.insert(t).inserted) ? t : nil }
    }

    private func mutateCatalog(message: String, _ block: (inout LunaAgentModelCatalogConfig) -> Bool) {
        var cat = AppConfigStore.shared.config.agentCatalog
        guard block(&cat) else { return }
        cat.updatedAt = LunaAgentConfigFile.isoNow(); AppConfigStore.shared.config.agentCatalog = cat
        _ = AppConfigStore.shared.save(message: message); catalogRevision &+= 1
    }

    public func addCustomModel(_ rawModel: String, to instanceId: String) {
        let m = rawModel.trimmingCharacters(in: .whitespacesAndNewlines); guard !m.isEmpty, !instanceId.isEmpty else { return }
        mutateCatalog(message: "已添加自定义模型 \(m)") { cat in
            var list = cat.customModelsByInstance[instanceId] ?? []; guard !list.contains(m) else { return false }
            list.insert(m, at: 0); cat.customModelsByInstance[instanceId] = list; return true
        }
    }

    public func removeCustomModel(_ model: String, from instanceId: String) {
        mutateCatalog(message: "已移除自定义模型 \(model)") { cat in
            cat.customModelsByInstance[instanceId]?.removeAll { $0 == model }
            if let i = cat.customAgents.firstIndex(where: { $0.id == instanceId }) { cat.customAgents[i].customModels.removeAll { $0 == model } }
            return true
        }
    }

    public func upsertCustomAgent(_ profile: LunaConfigurableAgentProfile) {
        mutateCatalog(message: "已保存自定义 Agent \(profile.displayName)") { cat in
            if let i = cat.customAgents.firstIndex(where: { $0.id == profile.id }) { cat.customAgents[i] = profile } else { cat.customAgents.append(profile) }
            if !profile.customModels.isEmpty { cat.customModelsByInstance[profile.id] = profile.customModels }
            return true
        }
    }

    public func deleteCustomAgent(id: String) { mutateCatalog(message: "已删除自定义 Agent") { $0.customAgents.removeAll { $0.id == id }; return true } }

    func oneClickSyncAll(pushToCloud: Bool, store: LunaStore? = nil) async -> (ok: Bool, message: String) {
        if pushToCloud {
            for p in AppConfigStore.shared.config.agentCatalog.customAgents where !p.cliPath.isEmpty && instances.contains(where: { $0.id == p.id }) { _ = await updateInstanceCLI(instanceId: p.id, cli: p.cliPath) }
            let cloudRes = await LunaRemoteConfigSyncService.shared.pushCurrentConfig(store: store, summary: "同步 Agent、CLI 与模型目录配置")
            await refreshInstances(); await refreshServerConfig(); await refreshBots()
            return (true, cloudRes.ok ? "已一键同步到 Luna Agent 电脑端与云端，手机和电脑均已最新。" : "已实时同步到 Luna Agent 电脑端（\(cloudRes.message)）")
        }
        if let store { _ = await LunaRemoteConfigSyncService.shared.syncIfNeeded(store: store, force: true) }
        await refreshInstances(); await refreshServerConfig(); await refreshBots(); catalogRevision &+= 1
        return (true, "已从云端与 Luna Agent 电脑端拉取最新助手及模型配置。")
    }

    public func addOpenAICompatEndpoint(displayName: String, url: String, key: String, models: [String] = []) async -> (ok: Bool, message: String) {
        var body: [String: Any] = ["displayName": displayName.trimmingCharacters(in: .whitespacesAndNewlines), "url": url.trimmingCharacters(in: .whitespacesAndNewlines), "key": key.trimmingCharacters(in: .whitespacesAndNewlines)]
        let clean = models.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }; if !clean.isEmpty { body["models"] = clean }
        return await performJSONAction(path: "/api/instances/openai-compat", body: body, timeout: 20, errorPrefix: "添加这条 API 线路", successMessage: "已新增 API 线路「\(displayName)」", parseInstancesFromResponse: true)
    }

    public func deleteInstance(instanceId: String) async -> (ok: Bool, message: String) {
        await performJSONAction(path: "/api/instances/\(instanceId)", method: "DELETE", timeout: 20, errorPrefix: "移除来源", successMessage: "已移除该模型来源", refreshInstancesAfter: true)
    }

    public func saveAPIProvider(provider: String, key: String, url: String? = nil, everyClaudeBot: Bool? = nil) async -> (ok: Bool, message: String) {
        var payload: [String: Any] = [:]
        let k = key.trimmingCharacters(in: .whitespacesAndNewlines); if !k.isEmpty { payload["key"] = k }
        if let url { payload["url"] = url.trimmingCharacters(in: .whitespacesAndNewlines) }
        if provider == "anthropic", let everyClaudeBot { payload["everyClaudeBot"] = everyClaudeBot }
        guard !payload.isEmpty else { return (false, "请填写连接密钥或地址") }
        return await performJSONAction(path: "/api/config", method: "PUT", body: [provider: payload], timeout: 25, errorPrefix: "保存设置", successMessage: "已保存配置并同步到电脑端", refreshInstancesAfter: true, refreshServerConfigAfter: true)
    }

    public func testAPIProviderKey(provider: String, key: String, url: String? = nil) async -> (ok: Bool, message: String) {
        var body: [String: Any] = ["provider": provider]
        let k = key.trimmingCharacters(in: .whitespacesAndNewlines); if !k.isEmpty { body["key"] = k }
        if let u = url?.trimmingCharacters(in: .whitespacesAndNewlines), !u.isEmpty { body["url"] = u }
        return await sendAndParseObject(path: "/api/keys/test", body: body, timeout: 25, errorPrefix: "验证密钥", fallbackSuccess: "连接密钥验证通过，可以正常使用") { obj in
            let ok = (obj["ok"] as? Bool) ?? false
            let raw = (obj["message"] as? String) ?? (obj["reason"] as? String) ?? ""
            let hasCJK = raw.range(of: #"\p{Han}"#, options: .regularExpression) != nil
            let cleanMsg = (hasCJK && !raw.contains("HTTP ")) ? raw : (ok ? "连接密钥验证通过，可以正常使用" : "密钥不对或已过期，请核对后再试")
            return (ok, cleanMsg)
        }
    }

    public func defaultDispatchBot(matchingHint hint: String? = nil) -> LunaMausBot? {
        if let h = hint?.trimmingCharacters(in: .whitespacesAndNewlines), !h.isEmpty {
            let low = h.lowercased()
            return bots.first(where: { $0.id == h || $0.id.lowercased() == low }) ?? bots.first(where: { $0.name.lowercased().contains(low) }) ?? primaryBot
        }
        return primaryBot
    }

    private func isVariantEngine(_ instanceId: String) -> Bool {
        instanceId == "antigravity" || instanceId.hasPrefix("antigravity-") || (instances.first(where: { $0.id == instanceId })?.usesModelVariants == true)
    }

    private func buildModelSelectionPayload(botId: String, instanceId: String, model: String, effort: String?, threadId: String?) -> (selection: [String: Any], resolvedThreadId: String?) {
        var sel: [String: Any] = ["instanceId": instanceId, "model": model]
        if let e = effort?.trimmingCharacters(in: .whitespacesAndNewlines), !e.isEmpty { sel[isVariantEngine(instanceId) ? "variant" : "effort"] = e }
        let tid = threadId?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? bots.first(where: { $0.id == botId })?.activeThreadId.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        return (sel, tid)
    }

    public func updateBotModelSelection(botId: String, instanceId: String, model: String, effort: String?, threadId: String? = nil) async -> (ok: Bool, message: String) {
        reloadConfigFromPersistence(); guard isConfigured else { return (false, "还没连上电脑端，请先在设置中扫码连接。") }
        let cleanInst = instanceId.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanModel = model.trimmingCharacters(in: .whitespacesAndNewlines)
        let built = buildModelSelectionPayload(botId: botId, instanceId: cleanInst, model: cleanModel, effort: effort, threadId: threadId)
        var payload: [String: Any] = ["modelSelection": built.selection]; if let tid = built.resolvedThreadId { payload["threadId"] = tid }
        do {
            let (data, http) = try await APIClient.shared.send(baseURL: baseURL, token: resolvedToken, path: "/api/bots/\(botId)", method: "PATCH", jsonBody: payload, timeout: 20)
            guard (200...299).contains(http.statusCode) else { return (false, Self.friendlyProviderError(statusCode: http.statusCode, data: data, action: "切换模型")) }
            if let idx = bots.firstIndex(where: { $0.id == botId }) {
                let isVar = isVariantEngine(cleanInst)
                let eff = effort?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
                bots[idx].modelSelection = LunaMausBotModelSelection(instanceId: cleanInst, model: cleanModel, effort: isVar ? nil : eff, variant: isVar ? eff : nil)
                localCache.saveBotsAsync(bots)
            }
            await APIClient.shared.invalidateCache(matchingPathSubstring: "/api/bots"); await refreshBots()
            let shortModel = cleanModel.components(separatedBy: "/").last ?? cleanModel
            return (true, "已切换为 \(shortModel)")
        } catch { return (false, Self.friendlyProviderError(statusCode: nil, error: error, action: "切换模型")) }
    }

    public func fetchFullBotDetail(botId: String) async -> LunaMausBot? {
        reloadConfigFromPersistence(); guard isConfigured else { return nil }
        guard let (data, http) = try? await APIClient.shared.send(baseURL: baseURL, token: resolvedToken, path: "/api/bots?messages=0", method: "GET", timeout: 18), (200...299).contains(http.statusCode) else { return nil }
        let list: [LunaMausBot]? = await Task.detached(priority: .userInitiated) {
            (try? APIClient.decoder.decode(MausBotsEnvelope.self, from: data))?.bots ?? (try? APIClient.decoder.decode([LunaMausBot].self, from: data))
        }.value
        return list?.first(where: { $0.id == botId })
    }

    public func updateBotProfile(botId: String, name: String, title: String, description: String, soul: String?, cwd: String?, instanceId: String?, model: String?, effort: String?, threadId: String? = nil) async -> (ok: Bool, message: String) {
        reloadConfigFromPersistence(); guard isConfigured else { return (false, "还没连上电脑端，请先在设置中扫码连接。") }
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines); guard !cleanName.isEmpty else { return (false, "助手名称不能为空") }
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines), cleanDesc = description.trimmingCharacters(in: .whitespacesAndNewlines), cleanCwd = cwd?.trimmingCharacters(in: .whitespacesAndNewlines)
        var payload: [String: Any] = ["name": cleanName, "title": cleanTitle, "description": cleanDesc]
        if let soul { payload["soul"] = soul }
        if let cleanCwd, !cleanCwd.isEmpty { payload["cwd"] = cleanCwd }
        let cleanInst = (instanceId ?? "").trimmingCharacters(in: .whitespacesAndNewlines), cleanModel = (model ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanInst.isEmpty && !cleanModel.isEmpty {
            let built = buildModelSelectionPayload(botId: botId, instanceId: cleanInst, model: cleanModel, effort: effort, threadId: threadId)
            payload["modelSelection"] = built.selection; if let tid = built.resolvedThreadId { payload["threadId"] = tid }
        }
        do {
            let (data, http) = try await APIClient.shared.send(baseURL: baseURL, token: resolvedToken, path: "/api/bots/\(botId)", method: "PATCH", jsonBody: payload, timeout: 22)
            guard (200...299).contains(http.statusCode) else { return (false, Self.friendlyProviderError(statusCode: http.statusCode, data: data, action: "保存助手设置")) }
            if let idx = bots.firstIndex(where: { $0.id == botId }) {
                bots[idx].name = cleanName; bots[idx].title = cleanTitle; bots[idx].description = cleanDesc
                if let soul { bots[idx].soul = soul }
                if let cleanCwd, !cleanCwd.isEmpty { bots[idx].cwd = cleanCwd }
                if !cleanInst.isEmpty && !cleanModel.isEmpty {
                    let isVar = isVariantEngine(cleanInst); let eff = effort?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
                    bots[idx].modelSelection = LunaMausBotModelSelection(instanceId: cleanInst, model: cleanModel, effort: isVar ? nil : eff, variant: isVar ? eff : nil)
                }
                localCache.saveBotsAsync(bots)
            }
            await APIClient.shared.invalidateCache(matchingPathSubstring: "/api/bots"); await refreshBots()
            return (true, "已保存「\(cleanName)」的设置")
        } catch { return (false, Self.friendlyProviderError(statusCode: nil, error: error, action: "保存助手设置")) }
    }

    public func deleteBot(botId: String) async -> (ok: Bool, message: String) {
        reloadConfigFromPersistence(); guard isConfigured else { return (false, "还没连上电脑端，请先在设置中扫码连接。") }
        let target = bots.first(where: { $0.id == botId })
        let displayName = target?.name.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? "该机器人"
        if let target {
            switch LunaBotRemovalPolicy.action(for: target, isPrimaryBot: isPrimaryBot(target)) {
            case .protectedPrimary(let reason):
                return (false, reason)
            case .hideBuiltInHelper(let reason, _):
                return (false, reason)
            case .deleteCustomBot:
                break
            }
        }
        let encBot = botId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? botId
        do {
            let (data, http) = try await APIClient.shared.send(baseURL: baseURL, token: resolvedToken, path: "/api/bots/\(encBot)", method: "DELETE", timeout: 22)
            if (200...299).contains(http.statusCode) || http.statusCode == 404 {
                bots.removeAll { $0.id == botId }
                localCache.saveBotsAsync(bots)
                if AppRouter.shared.selectedMacBotId == botId {
                    AppRouter.shared.selectedMacBotId = primaryBot?.id
                }
                await APIClient.shared.invalidateCache(matchingPathSubstring: "/api/bots")
                await refreshBots()
                return (true, "已删除「\(displayName)」")
            }
            if http.statusCode == 409 {
                return (false, "「\(displayName)」当前无法删除，可能是系统内置助手或正在执行迁移，请稍后再试。")
            }
            return (false, Self.friendlyProviderError(statusCode: http.statusCode, data: data, action: "删除机器人"))
        } catch {
            return (false, Self.friendlyProviderError(statusCode: nil, error: error, action: "删除机器人"))
        }
    }

    public func hideBuiltInBotFromSidebar(botId: String) async -> (ok: Bool, message: String) {
        reloadConfigFromPersistence(); guard isConfigured else { return (false, "还没连上电脑端，请先在设置中扫码连接。") }
        let target = bots.first(where: { $0.id == botId })
        let displayName = target?.name.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? "该助手"
        let encBot = botId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? botId
        do {
            let (data, http) = try await APIClient.shared.send(
                baseURL: baseURL,
                token: resolvedToken,
                path: "/api/bots/\(encBot)",
                method: "PATCH",
                jsonBody: ["sidebarHidden": true],
                timeout: 20
            )
            guard (200...299).contains(http.statusCode) else {
                return (false, Self.friendlyProviderError(statusCode: http.statusCode, data: data, action: "隐藏助手"))
            }
            if let idx = bots.firstIndex(where: { $0.id == botId }) {
                bots[idx].sidebarHidden = true
                localCache.saveBotsAsync(bots)
            }
            if AppRouter.shared.selectedMacBotId == botId {
                AppRouter.shared.selectedMacBotId = primaryBot?.id
            }
            await APIClient.shared.invalidateCache(matchingPathSubstring: "/api/bots")
            await refreshBots()
            return (true, "已将「\(displayName)」从列表隐藏")
        } catch {
            return (false, Self.friendlyProviderError(statusCode: nil, error: error, action: "隐藏助手"))
        }
    }

    public func fetchBotSkills(botId: String) async -> (ok: Bool, skills: [LunaMausBotSkill], message: String?) {
        reloadConfigFromPersistence(); guard isConfigured else { return (false, [], "尚未连接服务，连上网后即可查看技能") }
        let encBot = botId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? botId
        do {
            let (data, http) = try await APIClient.shared.send(baseURL: baseURL, token: resolvedToken, path: "/api/bots/\(encBot)/skills", method: "GET", timeout: 15)
            guard (200...299).contains(http.statusCode) else { return (false, [], "暂时读不到技能列表，请稍后重试") }
            let decoded: [LunaMausBotSkill] = await Task.detached(priority: .userInitiated) {
                (try? APIClient.decoder.decode(MausBotSkillsEnvelope.self, from: data))?.skills ?? (try? APIClient.decoder.decode([LunaMausBotSkill].self, from: data)) ?? []
            }.value
            let cleaned = decoded.filter { !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.sorted {
                if $0.isProjectSkill != $1.isProjectSkill { return !$0.isProjectSkill }
                if $0.enabled != $1.enabled { return $0.enabled }
                return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
            }
            return (true, cleaned, nil)
        } catch { return (false, [], "没连上服务，检查网络后再试一次") }
    }

    public func setBotSkillEnabled(botId: String, skillName: String, enabled: Bool) async -> (ok: Bool, skill: LunaMausBotSkill?, message: String) {
        reloadConfigFromPersistence(); guard isConfigured else { return (false, nil, "尚未连接服务，暂时无法同步开关") }
        let encBot = botId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? botId
        let encSkill = skillName.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? skillName
        do {
            let (data, http) = try await APIClient.shared.send(baseURL: baseURL, token: resolvedToken, path: "/api/bots/\(encBot)/skills/\(encSkill)", method: "PATCH", jsonBody: ["enabled": enabled], timeout: 15)
            guard (200...299).contains(http.statusCode) else { return (false, nil, "没能同步「\(skillName)」的开关，请点重试") }
            let updated = await Task.detached(priority: .userInitiated) {
                (try? APIClient.decoder.decode(MausBotSkillUpdateEnvelope.self, from: data))?.skill ?? (try? APIClient.decoder.decode(LunaMausBotSkill.self, from: data))
            }.value
            await APIClient.shared.invalidateCache(matchingPathSubstring: "/api/bots")
            return (true, updated, enabled ? "已开启「\(skillName)」" : "已关闭「\(skillName)」")
        } catch { return (false, nil, "网络波动导致开关未同步，请点重试") }
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
