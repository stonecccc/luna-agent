import Foundation

/// 主会话顶栏网络情况红黄绿指示灯核心纯逻辑（零 UI 依赖，跨 iOS / macOS 共用并由单测锁定）
public enum LunaNetworkTrafficLightTone: String, Equatable, Sendable {
    case green
    case yellow
    case red
}

public enum LunaNetworkTrafficRouteKind: String, Equatable, Sendable {
    case lanDirect
    case ipv6Direct
    case publicRelay
    case disconnected

    public var displayTitle: String {
        switch self {
        case .lanDirect: return "局域网直连"
        case .ipv6Direct: return "IPv6 直连"
        case .publicRelay: return "公网中转"
        case .disconnected: return "未连接"
        }
    }

    public var symbolName: String {
        switch self {
        case .lanDirect: return "wifi"
        case .ipv6Direct: return "bolt.horizontal.fill"
        case .publicRelay: return "cloud.fill"
        case .disconnected: return "wifi.slash"
        }
    }

    public var isDirect: Bool {
        self == .lanDirect || self == .ipv6Direct
    }
}

public struct LunaNetworkTrafficLightInput: Equatable, Sendable {
    public var isConfigured: Bool
    public var isAuthExpired: Bool
    public var hasNetworkPath: Bool
    public var isNoNetworkGraceExpired: Bool
    public var isConnected: Bool
    public var isSSEConnected: Bool
    public var isWithinDisconnectGracePeriod: Bool
    public var isReconnecting: Bool
    public var isProbingOrSwitchingRoute: Bool
    public var isServerBusy: Bool
    public var consecutiveFailures: Int
    public var hasActiveSSETask: Bool
    public var routeKind: LunaNetworkTrafficRouteKind
    public var lastLatencyMs: Int?

    public init(
        isConfigured: Bool,
        isAuthExpired: Bool = false,
        hasNetworkPath: Bool = true,
        isNoNetworkGraceExpired: Bool = false,
        isConnected: Bool,
        isSSEConnected: Bool,
        isWithinDisconnectGracePeriod: Bool = false,
        isReconnecting: Bool = false,
        isProbingOrSwitchingRoute: Bool = false,
        isServerBusy: Bool = false,
        consecutiveFailures: Int = 0,
        hasActiveSSETask: Bool = true,
        routeKind: LunaNetworkTrafficRouteKind,
        lastLatencyMs: Int? = nil
    ) {
        self.isConfigured = isConfigured
        self.isAuthExpired = isAuthExpired
        self.hasNetworkPath = hasNetworkPath
        self.isNoNetworkGraceExpired = isNoNetworkGraceExpired
        self.isConnected = isConnected
        self.isSSEConnected = isSSEConnected
        self.isWithinDisconnectGracePeriod = isWithinDisconnectGracePeriod
        self.isReconnecting = isReconnecting
        self.isProbingOrSwitchingRoute = isProbingOrSwitchingRoute
        self.isServerBusy = isServerBusy
        self.consecutiveFailures = consecutiveFailures
        self.hasActiveSSETask = hasActiveSSETask
        self.routeKind = routeKind
        self.lastLatencyMs = lastLatencyMs
    }
}

public struct LunaNetworkTrafficLightPresentation: Equatable, Sendable {
    public let tone: LunaNetworkTrafficLightTone
    public let routeKind: LunaNetworkTrafficRouteKind
    public let routeTitle: String
    public let statusSummary: String
    public let latencyText: String
    public let shouldPulse: Bool
    public let accessibilityLabel: String

    public init(
        tone: LunaNetworkTrafficLightTone,
        routeKind: LunaNetworkTrafficRouteKind,
        routeTitle: String,
        statusSummary: String,
        latencyText: String,
        shouldPulse: Bool,
        accessibilityLabel: String
    ) {
        self.tone = tone
        self.routeKind = routeKind
        self.routeTitle = routeTitle
        self.statusSummary = statusSummary
        self.latencyText = latencyText
        self.shouldPulse = shouldPulse
        self.accessibilityLabel = accessibilityLabel
    }

    public static func evaluate(_ input: LunaNetworkTrafficLightInput) -> LunaNetworkTrafficLightPresentation {
        // 1. 未配对或口令失效 -> 红灯
        if !input.isConfigured {
            return make(
                tone: .red,
                route: .disconnected,
                summary: "还没连上电脑，去设置扫码即可开始使用",
                latency: "--",
                pulse: false
            )
        }
        if input.isAuthExpired {
            return make(
                tone: .red,
                route: .disconnected,
                summary: "连接口令已失效，重新扫码配对即可恢复",
                latency: "--",
                pulse: false
            )
        }

        // 2. 无网络且宽限期已过 -> 红灯
        if !input.hasNetworkPath && input.isNoNetworkGraceExpired {
            return make(
                tone: .red,
                route: .disconnected,
                summary: "当前没有连上网，连上网后会自动恢复",
                latency: "--",
                pulse: false
            )
        }

        let latencyDisplay: String = {
            if let ms = input.lastLatencyMs, ms >= 0 {
                return "\(ms) 毫秒"
            }
            return "检测中"
        }()

        // 3. 正在切网/重新竞速/重连中 -> 黄灯（呼吸）
        if input.isProbingOrSwitchingRoute || input.isReconnecting {
            let displayRoute: LunaNetworkTrafficRouteKind = (input.isConnected || input.isSSEConnected) ? input.routeKind : .disconnected
            let summary = input.isProbingOrSwitchingRoute
                ? "正在切换网络并选择最快线路…"
                : "正在重新连接电脑，请稍候…"
            return make(
                tone: .yellow,
                route: displayRoute,
                summary: summary,
                latency: displayRoute == .disconnected ? "--" : latencyDisplay,
                pulse: true
            )
        }

        // 4. 在线（SSE 已连上，或在断连静默宽限期内且此前有效路由）
        let isEffectivelyOnline = input.isSSEConnected || (input.isWithinDisconnectGracePeriod && input.hasNetworkPath) || (!input.hasNetworkPath && !input.isNoNetworkGraceExpired)
        if isEffectivelyOnline {
            let activeRoute = input.routeKind == .disconnected ? .publicRelay : input.routeKind
            if input.isServerBusy {
                return make(
                    tone: .yellow,
                    route: activeRoute,
                    summary: "电脑正在忙，稍候自动恢复流畅",
                    latency: latencyDisplay,
                    pulse: true
                )
            }
            if let ms = input.lastLatencyMs, ms >= 4000 {
                return make(
                    tone: .yellow,
                    route: activeRoute,
                    summary: "当前网络稍慢，可点击下方重新连接",
                    latency: latencyDisplay,
                    pulse: true
                )
            }
            switch activeRoute {
            case .lanDirect:
                return make(
                    tone: .green,
                    route: .lanDirect,
                    summary: "局域网直连畅通，响应最快",
                    latency: latencyDisplay,
                    pulse: false
                )
            case .ipv6Direct:
                return make(
                    tone: .green,
                    route: .ipv6Direct,
                    summary: "IPv6 直连畅通，外出也能快速响应",
                    latency: latencyDisplay,
                    pulse: false
                )
            case .publicRelay:
                return make(
                    tone: .yellow,
                    route: .publicRelay,
                    summary: "当前走公网中转，可点击下方尝试重连直连",
                    latency: latencyDisplay,
                    pulse: true
                )
            case .disconnected:
                return make(
                    tone: .red,
                    route: .disconnected,
                    summary: "暂时联系不上电脑，点击下方重新连接",
                    latency: "--",
                    pulse: false
                )
            }
        }

        // 5. 尚未完全断开，正在恢复长连接 -> 黄灯（呼吸）
        if (input.hasActiveSSETask && input.consecutiveFailures < 2) || input.isConnected {
            let displayRoute: LunaNetworkTrafficRouteKind = input.isConnected ? input.routeKind : .disconnected
            return make(
                tone: .yellow,
                route: displayRoute,
                summary: "正在恢复实时连接，请稍候…",
                latency: displayRoute == .disconnected ? "--" : latencyDisplay,
                pulse: true
            )
        }

        // 6. 已断开异常 -> 红灯
        return make(
            tone: .red,
            route: .disconnected,
            summary: "与电脑的连接已断开，点击下方重新连接",
            latency: "--",
            pulse: false
        )
    }

    private static func make(
        tone: LunaNetworkTrafficLightTone,
        route: LunaNetworkTrafficRouteKind,
        summary: String,
        latency: String,
        pulse: Bool
    ) -> LunaNetworkTrafficLightPresentation {
        let toneName: String
        switch tone {
        case .green: toneName = "绿灯"
        case .yellow: toneName = "黄灯"
        case .red: toneName = "红灯"
        }
        return LunaNetworkTrafficLightPresentation(
            tone: tone,
            routeKind: route,
            routeTitle: route.displayTitle,
            statusSummary: summary,
            latencyText: latency,
            shouldPulse: pulse,
            accessibilityLabel: "网络状态：\(toneName)，\(route.displayTitle)"
        )
    }
}

// MARK: - IPv6 大白话诊断状态（供主会话红黄绿指示灯弹窗展示）

public enum LunaIPv6FailureReason: String, Equatable, Sendable {
    case timeout
    case tlsMismatch
    case serverMismatch
    case blockedOrUnreachable
}

public enum LunaIPv6ProbeStatus: Equatable, Sendable {
    case untested
    case ok(latencyMs: Int)
    case failed(reason: LunaIPv6FailureReason)
}

public struct LunaIPv6DiagnosticInput: Equatable, Sendable {
    public var hasIPv6Candidate: Bool
    public var isActiveOnIPv6: Bool
    public var isOnline: Bool
    public var activeLatencyMs: Int?
    public var cooldownRemainingSeconds: Int
    public var pathSupportsIPv6: Bool
    public var isVPNActive: Bool
    public var lastProbeStatus: LunaIPv6ProbeStatus

    public init(
        hasIPv6Candidate: Bool,
        isActiveOnIPv6: Bool = false,
        isOnline: Bool = true,
        activeLatencyMs: Int? = nil,
        cooldownRemainingSeconds: Int = 0,
        pathSupportsIPv6: Bool = true,
        isVPNActive: Bool = false,
        lastProbeStatus: LunaIPv6ProbeStatus = .untested
    ) {
        self.hasIPv6Candidate = hasIPv6Candidate
        self.isActiveOnIPv6 = isActiveOnIPv6
        self.isOnline = isOnline
        self.activeLatencyMs = activeLatencyMs
        self.cooldownRemainingSeconds = cooldownRemainingSeconds
        self.pathSupportsIPv6 = pathSupportsIPv6
        self.isVPNActive = isVPNActive
        self.lastProbeStatus = lastProbeStatus
    }
}

public struct LunaIPv6DiagnosticPresentation: Equatable, Sendable {
    public let tone: LunaNetworkTrafficLightTone
    public let summaryText: String

    public init(tone: LunaNetworkTrafficLightTone, summaryText: String) {
        self.tone = tone
        self.summaryText = summaryText
    }

    public static func evaluate(_ input: LunaIPv6DiagnosticInput) -> LunaIPv6DiagnosticPresentation {
        guard input.hasIPv6Candidate else {
            return .init(tone: .yellow, summaryText: "未配置 IPv6 直连")
        }
        if input.cooldownRemainingSeconds > 0 {
            return .init(tone: .yellow, summaryText: "IPv6 冷却剩余 \(input.cooldownRemainingSeconds) 秒")
        }
        if input.isActiveOnIPv6 && input.isOnline {
            if let ms = input.activeLatencyMs, ms >= 0 {
                return .init(tone: .green, summaryText: "IPv6 正常（\(ms) 毫秒）")
            }
            return .init(tone: .green, summaryText: "IPv6 正常")
        }
        switch input.lastProbeStatus {
        case .ok(let ms):
            return .init(tone: .green, summaryText: "IPv6 正常（\(ms) 毫秒）")
        case .failed(let reason):
            if input.isVPNActive {
                return .init(tone: .yellow, summaryText: "IPv6 被代理拦住或超时")
            }
            if !input.pathSupportsIPv6 {
                return .init(tone: .yellow, summaryText: "当前网络不支持 IPv6")
            }
            switch reason {
            case .timeout:
                return .init(tone: .yellow, summaryText: "IPv6 连接超时")
            case .tlsMismatch:
                return .init(tone: .red, summaryText: "IPv6 安全校验未通过")
            case .serverMismatch:
                return .init(tone: .red, summaryText: "IPv6 身份校验未通过")
            case .blockedOrUnreachable:
                return .init(tone: .yellow, summaryText: "IPv6 被代理拦住或超时")
            }
        case .untested:
            if !input.pathSupportsIPv6 {
                return .init(tone: .yellow, summaryText: "当前网络不支持 IPv6")
            }
            return .init(tone: .yellow, summaryText: "IPv6 待检测")
        }
    }
}
