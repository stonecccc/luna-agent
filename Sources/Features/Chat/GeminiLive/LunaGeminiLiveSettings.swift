import Foundation
import Observation

/// 实时语音连接偏好（默认自动：有电脑端走电脑端，无电脑端走本机直连）
public enum LunaGeminiLiveRoutePreference: String, CaseIterable, Codable, Identifiable, Sendable {
    case auto
    case gatewayOnly
    case directOnly

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .auto: "自动选择（推荐）"
        case .gatewayOnly: "仅通过电脑端"
        case .directOnly: "仅手机/本机直连"
        }
    }

    public var shortDescription: String {
        switch self {
        case .auto: "连上电脑时优先走电脑端，外出未连电脑时自动改走本机密钥"
        case .gatewayOnly: "始终经由你的电脑端接通，可联动后台任务与记录摘要"
        case .directOnly: "跳过电脑端，直接使用你保存在本机的 Google 语音密钥"
        }
    }
}

/// 实时语音路由解析结果（与 LunaGeminiLiveRouteResolution 语义一致，零外部依赖供纯单测）
public enum LunaLiveVoiceResolvedRoute: Equatable, Sendable {
    case gatewayProxy
    case directGoogleAPI
    case unavailable
}

/// Gemini Live 官方预置音色（中文大白话说明）
public enum LunaGeminiLiveVoiceOption: String, CaseIterable, Codable, Identifiable, Sendable {
    case aoede = "Aoede"
    case kore = "Kore"
    case puck = "Puck"
    case charon = "Charon"
    case fenrir = "Fenrir"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .aoede: "温润女声（默认）"
        case .kore: "清亮女声"
        case .puck: "轻快男声"
        case .charon: "沉稳男声"
        case .fenrir: "磁性低音"
        }
    }

    public var shortLabel: String {
        switch self {
        case .aoede: "温润女声"
        case .kore: "清亮女声"
        case .puck: "轻快男声"
        case .charon: "沉稳男声"
        case .fenrir: "磁性低音"
        }
    }
}

/// 实时语音对话用户偏好（非敏感配置，支持向后兼容解码）
public struct LunaGeminiLivePreferences: Codable, Equatable, Sendable {
    public var voice: LunaGeminiLiveVoiceOption
    public var routePreference: LunaGeminiLiveRoutePreference
    public var writeSummaryEnabled: Bool
    public var customModel: String
    public var customInstruction: String

    public static let `default` = LunaGeminiLivePreferences(
        voice: .aoede,
        routePreference: .auto,
        writeSummaryEnabled: true,
        customModel: "",
        customInstruction: ""
    )

    public init(
        voice: LunaGeminiLiveVoiceOption = .aoede,
        routePreference: LunaGeminiLiveRoutePreference = .auto,
        writeSummaryEnabled: Bool = true,
        customModel: String = "",
        customInstruction: String = ""
    ) {
        self.voice = voice
        self.routePreference = routePreference
        self.writeSummaryEnabled = writeSummaryEnabled
        self.customModel = customModel
        self.customInstruction = customInstruction
    }

    enum CodingKeys: String, CodingKey {
        case voice, routePreference, writeSummaryEnabled, customModel, customInstruction
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        voice = (try? c.decodeIfPresent(LunaGeminiLiveVoiceOption.self, forKey: .voice)) ?? .aoede
        routePreference = (try? c.decodeIfPresent(LunaGeminiLiveRoutePreference.self, forKey: .routePreference)) ??
            .auto
        writeSummaryEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .writeSummaryEnabled)) ?? true
        customModel = (try? c.decodeIfPresent(String.self, forKey: .customModel)) ?? ""
        customInstruction = (try? c.decodeIfPresent(String.self, forKey: .customInstruction)) ?? ""
    }

    public static func sanitizedCustomModel(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789._-/")
        return String(trimmed.unicodeScalars.filter { allowed.contains($0) })
    }

    public static func resolveRoute(
        preference: LunaGeminiLiveRoutePreference,
        serverSupportsGateway: Bool,
        gatewayBaseURL: String,
        hasDirectGoogleKey: Bool
    ) -> LunaLiveVoiceResolvedRoute {
        let hasGateway = serverSupportsGateway && !gatewayBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
            .isEmpty
        switch preference {
        case .auto:
            if hasGateway { return .gatewayProxy }
            if hasDirectGoogleKey { return .directGoogleAPI }
            return .unavailable
        case .gatewayOnly:
            return hasGateway ? .gatewayProxy : .unavailable
        case .directOnly:
            return hasDirectGoogleKey ? .directGoogleAPI : .unavailable
        }
    }

    public static func statusSummaryText(
        preferences: LunaGeminiLivePreferences,
        serverSupportsGateway: Bool,
        gatewayBaseURL: String,
        hasDirectGoogleKey: Bool
    ) -> String {
        let resolved = resolveRoute(
            preference: preferences.routePreference,
            serverSupportsGateway: serverSupportsGateway,
            gatewayBaseURL: gatewayBaseURL,
            hasDirectGoogleKey: hasDirectGoogleKey
        )
        let voiceLabel = preferences.voice.shortLabel
        switch resolved {
        case .gatewayProxy:
            return "电脑端已就绪 · \(voiceLabel)"
        case .directGoogleAPI:
            return "本机直连已就绪 · \(voiceLabel)"
        case .unavailable:
            return "待配置语音密钥 · \(voiceLabel)"
        }
    }
}

/// 实时语音配置中心（持久化到独立 UserDefaults Key，密钥仍严格走 Keychain）
@MainActor
@Observable
public final class LunaGeminiLiveSettingsStore {
    public static let shared = LunaGeminiLiveSettingsStore()
    private static let defaultsKey = "luna.geminiLive.settings.v1"

    public var preferences: LunaGeminiLivePreferences {
        didSet { save() }
    }

    private init() {
        if let data = UserDefaults.standard.data(forKey: Self.defaultsKey),
           let decoded = try? JSONDecoder().decode(LunaGeminiLivePreferences.self, from: data)
        {
            preferences = decoded
        } else {
            preferences = .default
        }
    }

    public func resetToDefault() {
        preferences = .default
    }

    private func save() {
        if let data = try? JSONEncoder().encode(preferences) {
            UserDefaults.standard.set(data, forKey: Self.defaultsKey)
        }
    }
}
