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

    /// 将全局中转站地址安全归一化为 OpenAI 兼容的 `/v1/audio/transcriptions` 接口地址
    /// 自动清理末尾多余斜杠与误填的聊天后缀（`/chat/completions`、`/responses`、`/messages`）
    public static func resolveTranscriptionURL(from rawBaseURL: String) -> URL? {
        var norm = rawBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        while norm.hasSuffix("/") { norm.removeLast() }
        guard !norm.isEmpty else { return nil }
        let removableSuffixes = ["/chat/completions", "/responses", "/messages"]
        for suffix in removableSuffixes where norm.lowercased().hasSuffix(suffix) {
            norm = String(norm.dropLast(suffix.count))
            while norm.hasSuffix("/") { norm.removeLast() }
            break
        }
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
}
