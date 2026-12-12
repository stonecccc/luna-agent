import Foundation
import LunaCore
import Speech

// MARK: - 苹果本机离线语音识别与 OpenAI 兼容转写引擎（从 LunaWatchDiaryManager 拆出瘦身）

protocol SpeechTranscriptionEngine {
    var engineName: String { get }
    func transcribe(audioURL: URL) async throws -> String
}

enum WatchDiaryError: LocalizedError {
    case speechPermissionDenied, speechRecognizerUnavailable, audioFileMissing
    case missingAPIConfig(String), invalidResponse(String), emptyTranscript, microphoneDenied

    var errorDescription: String? {
        switch self {
        case .speechPermissionDenied: "尚未开启语音识别权限，请在系统设置中允许「语音识别」。"
        case .speechRecognizerUnavailable: "当前设备暂不可用中文语音识别，请稍后重试或切换为接口转文字。"
        case .audioFileMissing: "找不到这段录音的本地音频文件。"
        case let .missingAPIConfig(d), let .invalidResponse(d): d
        case .emptyTranscript: "未识别到清晰人声，可尝试播放原声确认或重新转写。"
        case .microphoneDenied: "尚未开启麦克风权限，请在系统设置中允许访问麦克风。"
        }
    }
}

struct AppleLocalSpeechEngine: SpeechTranscriptionEngine {
    let preferOnDevice: Bool
    var engineName: String { "手机本地识别" }

    func transcribe(audioURL: URL) async throws -> String {
        let status: SFSpeechRecognizerAuthorizationStatus = SFSpeechRecognizer.authorizationStatus() != .notDetermined
            ? SFSpeechRecognizer.authorizationStatus()
            : await withCheckedContinuation { c in SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0) } }
        guard status == .authorized else { throw WatchDiaryError.speechPermissionDenied }
        guard FileManager.default.fileExists(atPath: audioURL.path) else { throw WatchDiaryError.audioFileMissing }
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "zh-CN")),
              recognizer.isAvailable
        else {
            throw WatchDiaryError.speechRecognizerUnavailable
        }
        let req = SFSpeechURLRecognitionRequest(url: audioURL)
        req.shouldReportPartialResults = false
        req.addsPunctuation = true
        if preferOnDevice, recognizer.supportsOnDeviceRecognition {
            req.requiresOnDeviceRecognition = true
        }
        return try await withCheckedThrowingContinuation { cont in
            var resumed = false
            var task: SFSpeechRecognitionTask?
            task = recognizer.recognitionTask(with: req) { res, err in
                guard !resumed else { return }
                if let err {
                    resumed = true
                    task?.cancel()
                    cont.resume(throwing: err)
                    return
                }
                if let res, res.isFinal {
                    resumed = true
                    let text = res.bestTranscription.formattedString.trimmingCharacters(in: .whitespacesAndNewlines)
                    if text.isEmpty {
                        cont.resume(throwing: WatchDiaryError.emptyTranscript)
                    } else {
                        cont.resume(returning: text)
                    }
                }
            }
        }
    }
}

struct OpenAICompatibleSTTEngine: SpeechTranscriptionEngine {
    let baseURL: String
    let model: String
    let apiKey: String
    var engineName: String { "接口转文字（\(model)）" }

    func transcribe(audioURL: URL) async throws -> String {
        let req = try buildMultipartRequest(audioURL: audioURL)
        let (data, resp) = try await performNetworkCall(req)
        return try parseTranscriptResponse(data: data, resp: resp)
    }

    private func buildMultipartRequest(audioURL: URL) throws -> URLRequest {
        let base = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !base.isEmpty else {
            throw WatchDiaryError.missingAPIConfig("尚未连接语音转文字服务，请先「重新扫码」，或改用苹果本机离线识别。")
        }
        guard !key.isEmpty else {
            throw WatchDiaryError.missingAPIConfig("语音转文字连接凭证缺失，请先「重新扫码」，或改用苹果本机离线识别。")
        }
        guard let audioData = try? Data(contentsOf: audioURL), !audioData.isEmpty else {
            throw WatchDiaryError.audioFileMissing
        }
        guard let url = LunaWatchDiarySTTSessionPolicy.resolveTranscriptionURL(from: base),
              APIClient.isSecureBearerDestination(url)
        else {
            throw WatchDiaryError.missingAPIConfig("连接地址不安全或无效，请先「重新扫码」后再试。")
        }
        let boundary = "LunaWatchDiary-\(UUID().uuidString)"
        let m = model.trimmingCharacters(in: .whitespacesAndNewlines)
        let chosenModel = m.isEmpty ? "whisper-1" : m
        let mime = LunaWatchDiarySTTSessionPolicy.audioMIMEType(forFileExtension: audioURL.pathExtension)
        var body = Data()
        for (k, v) in [("model", chosenModel), ("language", "zh"), ("response_format", "json")] {
            body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(k)\"\r\n\r\n\(v)\r\n".utf8))
        }
        let fileHeader = "--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"\(audioURL.lastPathComponent)\"\r\nContent-Type: \(mime)\r\n\r\n"
        body.append(Data(fileHeader.utf8))
        body.append(audioData)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))
        return APIClient.makeBearerRequest(
            url: url,
            method: "POST",
            token: key,
            timeout: LunaWatchDiarySTTSessionPolicy.requestTimeoutSeconds,
            headers: ["Content-Type": "multipart/form-data; boundary=\(boundary)"],
            body: body
        )
    }

    private func performNetworkCall(_ req: URLRequest) async throws -> (Data, URLResponse) {
        do {
            return try await LunaWatchDiarySTTSessionPolicy.sharedSession.data(for: req)
        } catch let urlErr as URLError {
            if urlErr.code == .timedOut {
                throw WatchDiaryError.invalidResponse("语音转文字等待超时，录音较长或网络较慢，请稍后重试。")
            }
            throw WatchDiaryError.invalidResponse("网络连接不太稳定，语音转文字未能完成，请检查网络后重试。")
        } catch {
            throw WatchDiaryError.invalidResponse("语音转文字服务暂时不可用，请检查网络或配置后重试。")
        }
    }

    private func parseTranscriptResponse(data: Data, resp: URLResponse) throws -> String {
        guard let http = resp as? HTTPURLResponse else {
            throw WatchDiaryError.invalidResponse("语音转文字服务暂时不可用，请检查网络或配置后重试。")
        }
        guard (200 ..< 300).contains(http.statusCode) else {
            switch http.statusCode {
            case 401, 403:
                throw WatchDiaryError.invalidResponse("连接凭证已失效，请先「重新扫码」，或切回苹果本机离线识别。")
            case 404:
                throw WatchDiaryError.invalidResponse("当前中转站暂未开通语音转文字接口，请检查中转站配置或切回苹果本机离线识别。")
            default:
                throw WatchDiaryError.invalidResponse("语音转文字服务暂时不可用，请检查网络或中转站配置后重试。")
            }
        }
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let text = json["text"] as? String
        {
            let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if cleaned.isEmpty { throw WatchDiaryError.emptyTranscript }
            return cleaned
        }
        if let plain = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !plain.isEmpty
        {
            return plain
        }
        throw WatchDiaryError.emptyTranscript
    }
}
