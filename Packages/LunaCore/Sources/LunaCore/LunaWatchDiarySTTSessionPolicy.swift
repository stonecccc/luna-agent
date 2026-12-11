import Foundation

public enum LunaWatchDiarySTTSessionPolicy {
    public static let requestTimeoutSeconds: TimeInterval = 120
    public static let resourceTimeoutSeconds: TimeInterval = 150

    public static func makeSessionConfiguration() -> URLSessionConfiguration {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = requestTimeoutSeconds
        cfg.timeoutIntervalForResource = resourceTimeoutSeconds
        cfg.waitsForConnectivity = false
        cfg.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        cfg.urlCache = nil
        return cfg
    }

    public static var sharedSession: URLSession {
        LunaNetworkTransport.shared.sttSession
    }

    public static let defaultGeminiBaseURL = "https://generativelanguage.googleapis.com"

    /// 将全局中转站地址安全归一化为 OpenAI 兼容的 `/v1/audio/transcriptions` 接口地址
    /// 自动清理末尾多余斜杠与误填的聊天后缀（`/chat/completions`、`/responses`、`/messages`）
    public static func resolveTranscriptionURL(from rawBaseURL: String) -> URL? {
        guard let norm = normalizedOpenAIBaseURL(rawBaseURL) else { return nil }
        let low = norm.lowercased()
        let target: String
        if low.hasSuffix("/audio/transcriptions") {
            target = norm
        } else if low.hasSuffix("/v1") {
            target = norm + "/audio/transcriptions"
        } else {
            target = norm + "/v1/audio/transcriptions"
        }
        return URL(string: target)
    }

    /// 将 OpenAI 兼容地址归一化为 `/v1/models`（用于一键测试连接）
    public static func resolveOpenAIModelsURL(from rawBaseURL: String) -> URL? {
        guard var norm = normalizedOpenAIBaseURL(rawBaseURL) else { return nil }
        let low = norm.lowercased()
        if low.hasSuffix("/audio/transcriptions") {
            norm = String(norm.dropLast("/audio/transcriptions".count))
        }
        while norm.hasSuffix("/") { norm.removeLast() }
        guard !norm.isEmpty else { return nil }
        let target = norm.lowercased().hasSuffix("/v1") ? (norm + "/models") : (norm + "/v1/models")
        return URL(string: target)
    }

    /// 将 Google AI Studio 地址与模型名归一化为 `/v1beta/models/{model}:generateContent`
    public static func resolveGeminiGenerateContentURL(from rawBaseURL: String, model: String) -> URL? {
        guard let base = normalizedGeminiBaseURL(rawBaseURL),
              let cleanModel = normalizedGeminiModelPathComponent(model) else { return nil }
        return URL(string: "\(base)/v1beta/models/\(cleanModel):generateContent")
    }

    /// 将 Google AI Studio 地址与模型名归一化为 `/v1beta/models/{model}`（用于一键测试连接与模型可用性）
    public static func resolveGeminiModelCheckURL(from rawBaseURL: String, model: String) -> URL? {
        guard let base = normalizedGeminiBaseURL(rawBaseURL),
              let cleanModel = normalizedGeminiModelPathComponent(model) else { return nil }
        return URL(string: "\(base)/v1beta/models/\(cleanModel)")
    }

    /// 根据录音文件后缀推断标准音频 MIME Type
    public static func audioMIMEType(forFileExtension ext: String) -> String {
        switch ext.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "wav": return "audio/wav"
        case "mp3": return "audio/mpeg"
        case "aac": return "audio/aac"
        case "ogg", "opus": return "audio/ogg"
        case "flac": return "audio/flac"
        case "webm": return "audio/webm"
        default: return "audio/mp4"
        }
    }

    private static func normalizedOpenAIBaseURL(_ rawBaseURL: String) -> String? {
        var norm = rawBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        while norm.hasSuffix("/") { norm.removeLast() }
        guard !norm.isEmpty else { return nil }
        let removableSuffixes = ["/chat/completions", "/responses", "/messages"]
        for suffix in removableSuffixes where norm.lowercased().hasSuffix(suffix) {
            norm = String(norm.dropLast(suffix.count))
            while norm.hasSuffix("/") { norm.removeLast() }
            break
        }
        return norm.isEmpty ? nil : norm
    }

    private static func normalizedGeminiBaseURL(_ rawBaseURL: String) -> String? {
        var norm = rawBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if norm.isEmpty { norm = defaultGeminiBaseURL }
        while norm.hasSuffix("/") { norm.removeLast() }
        if let range = norm.range(of: "/v1beta/models/", options: .caseInsensitive) {
            norm = String(norm[..<range.lowerBound])
        } else if let range = norm.range(of: "/v1/models/", options: .caseInsensitive) {
            norm = String(norm[..<range.lowerBound])
        }
        for suffix in ["/v1beta", "/v1"] where norm.lowercased().hasSuffix(suffix) {
            norm = String(norm.dropLast(suffix.count))
            while norm.hasSuffix("/") { norm.removeLast() }
            break
        }
        return norm.isEmpty ? nil : norm
    }

    private static func normalizedGeminiModelPathComponent(_ rawModel: String) -> String? {
        var model = rawModel.trimmingCharacters(in: .whitespacesAndNewlines)
        if model.lowercased().hasPrefix("models/") {
            model = String(model.dropFirst("models/".count))
        }
        if let colonRange = model.range(of: ":") {
            model = String(model[..<colonRange.lowerBound])
        }
        model = model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !model.isEmpty else { return nil }
        return model.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed)
    }
}
