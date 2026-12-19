import Foundation
import Observation

public enum LunaConnectionHealth: Equatable {
    case green, yellow(reason: String, isSlow: Bool = false), red(reason: String)
}

/// 连接、SSE 长连、路由健康灯与断连宽限期独立小管家。
/// 独立 `@Observable` 隔离连接态高频波动，避免连接状态变化触发无关业务视图重绘。
@MainActor
@Observable
public final class LunaConnectionStore {
    public var isLoadingBots = false
    public var isConnected = false
    public var isSSEConnected = false
    public var isReconnecting = false
    public var lastLatencyMs: Int? = nil
    public var consecutiveFailures = 0
    public var lastError: String? = nil
    public var lastSyncAt: Date? = nil

    public internal(set) var routeEpoch: UInt64 = 0
    public internal(set) var activeMeshNodeId: String? = nil
    public internal(set) var activeMeshBaseURL: String? = nil
    public internal(set) var isAuthExpiredError = false
    public internal(set) var isServerBusy = false
    public internal(set) var hasEverConnectedInSession = false
    public internal(set) var isDisconnectGraceExpired = false
    public internal(set) var disconnectGraceStartedAt: Date? = nil

    @ObservationIgnored var sseTask: Task<Void, Never>?
    @ObservationIgnored var sseGeneration = 0
    @ObservationIgnored var sseBoundBaseURL: String = ""
    @ObservationIgnored var lastSSEEventId: String? = nil
    @ObservationIgnored var sseSleepTask: Task<Void, Never>? = nil
    @ObservationIgnored var lastFailureBucketAt: Date = .distantPast
    @ObservationIgnored var lastAutoRouteEvalTriggeredAt: Date = .distantPast
    @ObservationIgnored var disconnectGraceTimerTask: Task<Void, Never>? = nil
    @ObservationIgnored var serverBusyClearTask: Task<Void, Never>? = nil
    @ObservationIgnored var lastSSEActivityAt: Date = .distantPast
    @ObservationIgnored let sseStaleThresholdSeconds: TimeInterval = 35
    @ObservationIgnored var activeThreadIdForSSE: String?
    @ObservationIgnored public internal(set) var lastActiveThreadId: String?
    @ObservationIgnored var lastBotsRefreshAt: Date = .distantPast

    public init() {}
}
