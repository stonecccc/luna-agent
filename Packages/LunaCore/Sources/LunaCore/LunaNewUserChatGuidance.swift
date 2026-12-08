import Foundation

// MARK: - 新用户首次对话开场卡、未配模型拦截与休眠/5G 断连横幅纯函数（Luna Agent 业务文案，归属 LunaCore）

public struct LunaStarterPromptItem: Identifiable, Equatable, Sendable {
    public let id: String
    public let icon: String
    public let title: String
    public let subtitle: String
    public let prompt: String

    public init(id: String, icon: String, title: String, subtitle: String, prompt: String) {
        self.id = id
        self.icon = icon
        self.title = title
        self.subtitle = subtitle
        self.prompt = prompt
    }
}

public enum LunaNewUserChatGuidance {
    public static let defaultStarterPrompts: [LunaStarterPromptItem] = [
        LunaStarterPromptItem(
            id: "plan-today",
            icon: "calendar.badge.clock",
            title: "帮我规划今天的工作",
            subtitle: "按轻重缓急排个清单",
            prompt: "帮我规划今天的工作，按轻重缓急给我一份清晰待办清单。"
        ),
        LunaStarterPromptItem(
            id: "summarize-text",
            icon: "doc.text.magnifyingglass",
            title: "总结一段文字",
            subtitle: "提炼 3 条核心要点",
            prompt: "我等下发一段文字给你，帮我用大白话提炼成 3 条核心要点。"
        ),
        LunaStarterPromptItem(
            id: "check-mac-status",
            icon: "desktopcomputer",
            title: "看看电脑当前状态",
            subtitle: "确认助手和服务都正常",
            prompt: "帮我看看电脑当前状态，确认各项服务是不是都在正常运行。"
        ),
        LunaStarterPromptItem(
            id: "draft-reply",
            icon: "envelope.badge",
            title: "写一封礼貌的回复",
            subtitle: "快速起草简洁得体文案",
            prompt: "帮我起草一封礼貌简洁的工作回复，先问我需要交代哪几个要点。"
        )
    ]

    /// 判断发送消息报错是否属于「电脑端尚未配置/激活 AI 模型」
    public static func isUnconfiguredModelError(_ rawError: String) -> Bool {
        let low = rawError.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !low.isEmpty else { return false }
        let needles = [
            "no model", "model not configured", "no provider", "provider not configured",
            "no engine", "no available instance", "no instance", "missing api key",
            "api key required", "invalid_api_key", "not signed in", "no credentials",
            "unconfigured model", "未配置模型", "没有可用模型", "尚未配置模型",
            "无可用引擎", "未登录模型账号", "请先配置模型"
        ]
        return needles.contains { low.contains($0) }
    }

    public static func noModelFriendlyGuide() -> (title: String, detail: String, primaryTitle: String) {
        (
            title: "电脑端还没激活 AI 模型",
            detail: "只需选一个已登录的 AI 账号或填好接口，就能马上开始对话。",
            primaryTitle: "去一键激活模型"
        )
    }

    /// 电脑休眠 / 5G 切流 / 断连顶部大白话状态条文案（内置 2.5s 静默宽限期、无网 1.0s 防抖与「电脑繁忙」区分）
    public static func connectionBannerCopy(
        isConfigured: Bool,
        isConnected: Bool,
        isReconnecting: Bool,
        isSwitchingRoute: Bool,
        isOnCellularOnly: Bool,
        hasNetworkPath: Bool,
        activeNetworkHint: String?,
        isWithinGracePeriod: Bool = false,
        isAuthExpired: Bool = false,
        noNetworkDuration: TimeInterval = 2.0,
        isServerBusy: Bool = false
    ) -> (text: String, isError: Bool)? {
        guard isConfigured else { return nil }
        if isAuthExpired {
            return ("连接口令已失效，扫一下电脑新二维码就能立刻恢复", true)
        }
        if !hasNetworkPath {
            guard LunaConnectionGracePolicy.shouldShowNoNetworkBanner(offlineFor: noNetworkDuration) else {
                return nil
            }
            return ("手机现在没有连上网，连上网后会自动恢复", true)
        }
        if isWithinGracePeriod {
            return nil
        }
        if isServerBusy && isConnected {
            return ("电脑正在忙，稍候自动刷新", false)
        }
        if isSwitchingRoute {
            return ("正在为你切换更稳定的连接，请稍候…", false)
        }
        if let hint = activeNetworkHint?.trimmingCharacters(in: .whitespacesAndNewlines), !hint.isEmpty {
            return (hint, false)
        }
        if isReconnecting {
            return ("电脑可能休眠了，正在为你重新连接…", false)
        }
        if !isConnected {
            if isOnCellularOnly {
                return ("暂时联系不上你的电脑，点击重试即可恢复", true)
            }
            return ("暂时联系不上你的电脑，请确认电脑在线后点击重试", true)
        }
        return nil
    }
}
