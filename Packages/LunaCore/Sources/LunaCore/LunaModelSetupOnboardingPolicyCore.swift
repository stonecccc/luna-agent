import Foundation

/// 新装零引擎开箱引导与模型服务预设的纯策略核心（无 UI 依赖、全端复用、100% 单测覆盖）。
public enum LunaModelSetupOnboardingPolicyCore: Sendable {
    public struct ServicePreset: Identifiable, Hashable, Sendable {
        public let id: String
        public let title: String
        public let subtitle: String
        public let providerKey: String
        public let defaultURL: String
        public let usesOpenAICompatEndpoint: Bool
        public let keyPlaceholder: String

        public init(
            id: String,
            title: String,
            subtitle: String,
            providerKey: String,
            defaultURL: String,
            usesOpenAICompatEndpoint: Bool,
            keyPlaceholder: String
        ) {
            self.id = id
            self.title = title
            self.subtitle = subtitle
            self.providerKey = providerKey
            self.defaultURL = defaultURL
            self.usesOpenAICompatEndpoint = usesOpenAICompatEndpoint
            self.keyPlaceholder = keyPlaceholder
        }
    }

    public static let quickServicePresets: [ServicePreset] = [
        ServicePreset(
            id: "llmrelay",
            title: "LLMRelay 中转站",
            subtitle: "一站接入主流模型，开箱推荐",
            providerKey: "openaiCompat",
            defaultURL: "https://llmrelay.ai/v1",
            usesOpenAICompatEndpoint: true,
            keyPlaceholder: "粘贴 LLMRelay 连接密钥"
        ),
        ServicePreset(
            id: "deepseek",
            title: "DeepSeek 官方",
            subtitle: "高性价比中文推理与写作",
            providerKey: "openaiCompat",
            defaultURL: "https://api.deepseek.com/v1",
            usesOpenAICompatEndpoint: true,
            keyPlaceholder: "粘贴 DeepSeek 连接密钥"
        ),
        ServicePreset(
            id: "openai",
            title: "OpenAI 官方",
            subtitle: "GPT 系列官方直连",
            providerKey: "openai",
            defaultURL: "",
            usesOpenAICompatEndpoint: false,
            keyPlaceholder: "粘贴 OpenAI 连接密钥"
        ),
        ServicePreset(
            id: "anthropic",
            title: "Anthropic 官方",
            subtitle: "Claude 系列官方直连",
            providerKey: "anthropic",
            defaultURL: "",
            usesOpenAICompatEndpoint: false,
            keyPlaceholder: "粘贴 Anthropic 连接密钥"
        ),
        ServicePreset(
            id: "openrouter",
            title: "OpenRouter",
            subtitle: "多模型聚合通道",
            providerKey: "openrouter",
            defaultURL: "",
            usesOpenAICompatEndpoint: false,
            keyPlaceholder: "粘贴 OpenRouter 连接密钥"
        ),
        ServicePreset(
            id: "custom",
            title: "其他兼容线路",
            subtitle: "自建或第三方模型服务地址",
            providerKey: "openaiCompat",
            defaultURL: "",
            usesOpenAICompatEndpoint: true,
            keyPlaceholder: "粘贴连接密钥"
        )
    ]

    /// 解析 `GET /api/health/engines` 返回的可用引擎数；解析失败返回 nil（绝不误判为 0）。
    public static func parseEngineCount(from data: Data) -> Int? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        if let n = obj["engines"] as? Int {
            return max(0, n)
        }
        if let num = obj["engines"] as? NSNumber {
            return max(0, num.intValue)
        }
        return nil
    }

    /// 仅当「已连上电脑端 + 明确探测到可用引擎数 == 0 + 本次会话未跳过」时弹出 1 屏引导。
    /// 老用户（engineCount > 0）或离线/探测失败（engineCount == nil）一律零打扰返回 false。
    public static func shouldPresentZeroEngineOnboarding(
        isConfigured: Bool,
        engineCount: Int?,
        dismissedInSession: Bool
    ) -> Bool {
        guard isConfigured, !dismissedInSession, let engineCount else { return false }
        return engineCount == 0
    }
}
