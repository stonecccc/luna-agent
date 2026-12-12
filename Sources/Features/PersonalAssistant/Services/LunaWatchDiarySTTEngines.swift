import Foundation
import LunaCore

// MARK: - Google AI Studio (Gemini) 原生语音转写（支持多说话人识别）与连接测试器

struct GeminiNativeSTTEngine: SpeechTranscriptionEngine {
    let baseURL: String
    let model: String
    let apiKey: String

    private static let maxInlineAudioBytes = 20 * 1024 * 1024

    private static let transcriptionInstruction =
        "请将这段语音准确转写为简体中文文字（若含英文词或专有名词请保留原样）。要求：自动补全自然标点与中英文间距，适度去除无意义口头禅但绝不遗漏原意、数字和事实，只输出转写正文，不要加任何说明、标题或时间戳。"

    private static let diarizationInstruction = """
    请仔细聆听这段语音，准确识别不同说话人的声音并转写为简体中文（保留英文词和专有名词）。
    要求：
    1. 严格区分不同说话人，统一命名为「说话人 1」「说话人 2」「说话人 3」等，整段保持同一人标签一致；
    2. 自动补全自然标点与中英混说间距，去掉「嗯、啊、那个」等无意义口水词，绝不遗漏原意、数字和决定；
    3. 仅返回如下 JSON，不要输出任何额外说明：
    {"speakers":[{"speaker":"说话人 1","startSec":0,"endSec":8,"text":"..."}],"summary":"一句话概括要点"}
    """

    private var chosenModel: String {
        let trimmed = model.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? WatchDiarySTTProvider.googleAIStudio.defaultModel : trimmed
    }

    var engineName: String { "Gemini 转写（\(chosenModel)）" }

    func transcribe(audioURL: URL) async throws -> String {
        try await runGeminiAudioRequest(
            audioURL: audioURL,
            instruction: Self.transcriptionInstruction,
            preferJSONOutput: false
        )
    }

    func transcribeWithDiarization(audioURL: URL, enableDiarization: Bool) async throws -> WatchDiaryDiarizedResult {
        guard enableDiarization else {
            let plain = try await transcribe(audioURL: audioURL)
            return WatchDiaryDiarizedResult(turns: [], formattedText: plain, speakerCount: 1)
        }
        let raw: String
        do {
            raw = try await runGeminiAudioRequest(
                audioURL: audioURL,
                instruction: Self.diarizationInstruction,
                preferJSONOutput: true
            )
        } catch let WatchDiaryError.invalidResponse(message) where message.contains("HTTP 400") {
            // 部分专用模型不支持 responseMimeType=application/json 时自动回退纯提示词模式
            raw = try await runGeminiAudioRequest(
                audioURL: audioURL,
                instruction: Self.diarizationInstruction,
                preferJSONOutput: false
            )
        }
        let parsed = WatchDiaryDiarizationParser.parse(rawResponseText: raw)
        guard !parsed.formattedText.isEmpty else { throw WatchDiaryError.emptyTranscript }
        return parsed
    }

    private func runGeminiAudioRequest(
        audioURL: URL,
        instruction: String,
        preferJSONOutput: Bool
    ) async throws -> String {
        let req = try buildGeminiAudioRequest(
            audioURL: audioURL,
            instruction: instruction,
            preferJSONOutput: preferJSONOutput
        )
        let (data, resp) = try await performGeminiNetworkCall(req)
        guard let http = resp as? HTTPURLResponse else {
            throw WatchDiaryError.invalidResponse("云端语音整理响应异常，请稍后重试。")
        }
        guard (200 ..< 300).contains(http.statusCode) else {
            throw Self.mapHTTPError(statusCode: http.statusCode, model: chosenModel, data: data)
        }
        let text = Self.extractTranscriptText(from: data)
        guard !text.isEmpty else { throw WatchDiaryError.emptyTranscript }
        return text
    }

    private func buildGeminiAudioRequest(
        audioURL: URL,
        instruction: String,
        preferJSONOutput: Bool
    ) throws -> URLRequest {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else {
            throw WatchDiaryError.missingAPIConfig("尚未填写 Google AI Studio 密钥，请先在「语音转文字设置」中填入后再试。")
        }
        guard let audioData = try? Data(contentsOf: audioURL), !audioData.isEmpty else {
            throw WatchDiaryError.audioFileMissing
        }
        guard audioData.count <= Self.maxInlineAudioBytes else {
            throw WatchDiaryError.invalidResponse("单段录音超过 20 MB，建议分段录制或改用手机本地快速整理。")
        }
        guard let url = LunaWatchDiarySTTSessionPolicy.resolveGeminiGenerateContentURL(
                  from: baseURL,
                  model: chosenModel
              ),
              APIClient.isSecureBearerDestination(url)
        else {
            throw WatchDiaryError.missingAPIConfig("语音整理接口地址无效或不安全，请检查设置后重试。")
        }

        let mimeType = LunaWatchDiarySTTSessionPolicy.audioMIMEType(forFileExtension: audioURL.pathExtension)
        var generationConfig: [String: Any] = ["temperature": 0.1]
        if preferJSONOutput {
            generationConfig["responseMimeType"] = "application/json"
        }
        let payload: [String: Any] = [
            "contents": [[
                "parts": [
                    ["text": instruction],
                    ["inlineData": ["mimeType": mimeType, "data": audioData.base64EncodedString()]],
                ],
            ]],
            "generationConfig": generationConfig,
        ]
        guard let body = try? JSONSerialization.data(withJSONObject: payload) else {
            throw WatchDiaryError.invalidResponse("音频编码失败，请重试。")
        }
        var req = URLRequest(url: url, timeoutInterval: LunaWatchDiarySTTSessionPolicy.requestTimeoutSeconds)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        req.httpBody = body
        return req
    }

    private func performGeminiNetworkCall(_ req: URLRequest) async throws -> (Data, URLResponse) {
        do {
            return try await LunaWatchDiarySTTSessionPolicy.sharedSession.data(for: req)
        } catch let urlErr as URLError {
            if urlErr.code == .timedOut {
                throw WatchDiaryError.invalidResponse("精细整理等待超时，录音较长或网络较慢，请稍后重试。")
            }
            throw WatchDiaryError.invalidResponse("网络连接不太稳定，未能连上云端整理服务，请检查网络后重试。")
        } catch {
            throw WatchDiaryError.invalidResponse("云端语音整理暂时不可用，请检查网络后重试。")
        }
    }

    static func extractTranscriptText(from data: Data) -> String {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let candidates = root["candidates"] as? [[String: Any]],
              let first = candidates.first,
              let content = first["content"] as? [String: Any],
              let parts = content["parts"] as? [[String: Any]]
        else {
            return ""
        }
        return parts
            .compactMap { $0["text"] as? String }
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func mapHTTPError(statusCode: Int, model: String, data: Data) -> WatchDiaryError {
        switch statusCode {
        case 401, 403:
            return .invalidResponse("Google AI Studio API Key 无效或无权访问，请在设置中核对 API Key。")
        case 404:
            return .invalidResponse("未找到模型「\(model)」，请在设置中核对模型名或切换为 gemini-2.5-flash。")
        case 429:
            return .invalidResponse("Google AI Studio 额度受限或触发限流，请稍后再试或临时切回手机本地转文字。")
        default:
            if let errMsg = extractGoogleErrorMessage(from: data), !errMsg.isEmpty {
                return .invalidResponse("语音转文字失败（HTTP \(statusCode)）：\(String(errMsg.prefix(90)))")
            }
            return .invalidResponse("语音转文字服务暂时不可用（HTTP \(statusCode)），请稍后重试。")
        }
    }

    static func extractGoogleErrorMessage(from data: Data) -> String? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let err = root["error"] as? [String: Any],
              let msg = err["message"] as? String else { return nil }
        return msg.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

enum LunaWatchDiarySTTConnectionTester {
    struct Result: Equatable {
        let isSuccess: Bool
        let message: String
        let latencyMs: Int?
    }

    static func testConnection(
        provider: WatchDiarySTTProvider,
        baseURL: String,
        model: String,
        apiKey: String
    ) async -> Result {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else {
            return Result(isSuccess: false, message: "请先填写 API Key 再测试连接。", latencyMs: nil)
        }
        let trimmedModel = model.trimmingCharacters(in: .whitespacesAndNewlines)
        let chosenModel = trimmedModel.isEmpty ? provider.defaultModel : trimmedModel
        let built = buildTestRequest(provider: provider, baseURL: baseURL, model: chosenModel, key: key)
        guard let request = built.request else {
            return Result(isSuccess: false, message: built.errorMessage ?? "API 地址无效。", latencyMs: nil)
        }

        let start = Date()
        do {
            let (data, resp) = try await LunaNetworkTransport.shared.probeSession.data(for: request)
            let latencyMs = max(1, Int(Date().timeIntervalSince(start) * 1000))
            guard let http = resp as? HTTPURLResponse else {
                return Result(isSuccess: false, message: "服务未返回有效响应，请检查地址与网络。", latencyMs: latencyMs)
            }
            return interpretTestResponse(
                provider: provider,
                statusCode: http.statusCode,
                model: chosenModel,
                data: data,
                latencyMs: latencyMs
            )
        } catch let err as URLError {
            let msg = err.code == .timedOut
                ? "连接超时（15 秒），请检查网络或代理设置。"
                : "无法连接到接口地址，请检查网络或地址拼写。"
            return Result(isSuccess: false, message: msg, latencyMs: nil)
        } catch {
            return Result(isSuccess: false, message: "测试连接失败，请稍后重试。", latencyMs: nil)
        }
    }

    private static func buildTestRequest(
        provider: WatchDiarySTTProvider,
        baseURL: String,
        model: String,
        key: String
    ) -> (request: URLRequest?, errorMessage: String?) {
        switch provider {
        case .googleAIStudio:
            guard let url = LunaWatchDiarySTTSessionPolicy.resolveGeminiModelCheckURL(from: baseURL, model: model),
                  APIClient.isSecureBearerDestination(url)
            else {
                return (nil, "API 地址无效或不安全，请使用 HTTPS 地址。")
            }
            var req = URLRequest(url: url, timeoutInterval: 15)
            req.httpMethod = "GET"
            req.setValue(key, forHTTPHeaderField: "x-goog-api-key")
            return (req, nil)
        case .openAICompatible:
            let effectiveBase = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !effectiveBase.isEmpty,
                  let url = LunaWatchDiarySTTSessionPolicy.resolveOpenAIModelsURL(from: effectiveBase),
                  APIClient.isSecureBearerDestination(url)
            else {
                return (nil, "请先填写有效的 HTTPS API 地址（或先完成主服务配对）。")
            }
            return (APIClient.makeBearerRequest(url: url, method: "GET", token: key, timeout: 15), nil)
        }
    }

    private static func interpretTestResponse(
        provider: WatchDiarySTTProvider,
        statusCode: Int,
        model: String,
        data: Data,
        latencyMs: Int
    ) -> Result {
        if (200 ..< 300).contains(statusCode) {
            let detail = provider == .googleAIStudio
                ? "连接成功 · 模型 \(model) 可用（\(latencyMs)ms）"
                : "连接成功 · 语音转文字接口可用（\(latencyMs)ms）"
            return Result(isSuccess: true, message: detail, latencyMs: latencyMs)
        }
        switch statusCode {
        case 401, 403:
            return Result(isSuccess: false, message: "API Key 无效或没有访问权限，请核对后重试。", latencyMs: latencyMs)
        case 404, 405:
            if provider == .googleAIStudio {
                return Result(
                    isSuccess: false,
                    message: "地址已连通，但未找到模型「\(model)」，可改用 gemini-2.5-flash 再测。",
                    latencyMs: latencyMs
                )
            }
            return Result(isSuccess: true, message: "地址可达（未开放模型列表接口，\(latencyMs)ms），可直接录一段实测转写。", latencyMs: latencyMs)
        case 429:
            return Result(isSuccess: false, message: "API Key 有效，但当前额度已满或触发限流，请稍后再试。", latencyMs: latencyMs)
        default:
            let extra = GeminiNativeSTTEngine.extractGoogleErrorMessage(from: data).map { "：\($0.prefix(60))" } ?? ""
            return Result(isSuccess: false, message: "接口返回 HTTP \(statusCode)\(extra)", latencyMs: latencyMs)
        }
    }
}

// MARK: - 语音转文字通道真值解析（从 LunaWatchDiaryManager 拆出）

extension LunaWatchDiaryManager {
    struct ResolvedSTTChannel: Equatable {
        let baseURL: String
        let apiKey: String
        let endpointPreview: String
        let usesLegacyOverride: Bool
        let isReady: Bool
    }

    var sttModeBadgeText: String {
        switch settings.transcriptionMode {
        case .hybrid:
            settings.enableSpeakerDiarization ? "智能整理 · 分人" : "智能整理"
        case .local:
            "快速草稿"
        case .api:
            "精细整理 · \(settings.apiProvider.shortLabel)"
        }
    }

    func resolvedSTTChannel() -> ResolvedSTTChannel {
        let customBase = settings.apiBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let customKey = WatchDiaryKeychain.loadSTTAPIKey(for: settings.apiProvider)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        switch settings.apiProvider {
        case .googleAIStudio:
            let chosenBase = customBase.isEmpty ? LunaWatchDiarySTTSessionPolicy.defaultGeminiBaseURL : customBase
            let model = settings.apiModel.trimmingCharacters(in: .whitespacesAndNewlines)
            let chosenModel = model.isEmpty ? WatchDiarySTTProvider.googleAIStudio.defaultModel : model
            let resolvedURL = LunaWatchDiarySTTSessionPolicy.resolveGeminiGenerateContentURL(
                from: chosenBase,
                model: chosenModel
            )
            let isSecure = resolvedURL.map { APIClient.isSecureBearerDestination($0) } ?? false
            return ResolvedSTTChannel(
                baseURL: chosenBase,
                apiKey: customKey,
                endpointPreview: resolvedURL?.absoluteString ?? chosenBase,
                usesLegacyOverride: !customBase.isEmpty || !customKey.isEmpty,
                isReady: !chosenBase.isEmpty && !customKey.isEmpty && isSecure
            )
        case .openAICompatible:
            let api = AppConfigStore.shared.config.api
            let globalBase = api.effectiveRelayBaseURL
            let globalKey = (LunaKeychain.loadRelayAPIKey() ?? api.relayAPIKey)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let chosenBase = customBase.isEmpty ? globalBase : customBase
            let chosenKey = customKey.isEmpty ? globalKey : customKey
            let resolvedURL = LunaWatchDiarySTTSessionPolicy.resolveTranscriptionURL(from: chosenBase)
            let isSecure = resolvedURL.map { APIClient.isSecureBearerDestination($0) } ?? false
            return ResolvedSTTChannel(
                baseURL: chosenBase,
                apiKey: chosenKey,
                endpointPreview: resolvedURL?.absoluteString ?? chosenBase,
                usesLegacyOverride: !customBase.isEmpty || !customKey.isEmpty,
                isReady: !chosenBase.isEmpty && !chosenKey.isEmpty && isSecure
            )
        }
    }

    func resetSTTToUnifiedRelay() {
        settings.apiBaseURL = ""
        WatchDiaryKeychain.saveSTTAPIKey("")
        saveSettings()
        LunaHaptics.success()
    }
}
