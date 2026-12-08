import Foundation
import Observation

/// 看板卡片、协同任务组与硬任务队列独立小管家。
/// 独立 `@Observable` 隔离看板与队列状态变化，不干扰主聊天流渲染。
@MainActor
@Observable
public final class LunaBoardStore {
    public var boardCards: [LunaMausBoardCard] = [] {
        didSet {
            if boardCards != oldValue { invalidateBoardCache() }
        }
    }
    public var threadColumns: [String: LunaMausThreadBoardState] = [:] {
        didSet {
            if threadColumns != oldValue { invalidateBoardCache() }
        }
    }
    public var hiddenBoardThreadIds: Set<String> = [] {
        didSet {
            if hiddenBoardThreadIds != oldValue { invalidateBoardCache() }
        }
    }
    public var locallyClosedThreadIds: Set<String> = []
    public var isLoadingBoard = false

    public var queuedTasks: [LunaTaskQueueItem] = []
    public var taskQueueSummary: LunaTaskQueueSummary? = nil
    public var taskQueueLocks: LunaTaskQueueLocks = .empty
    public var isLoadingTaskQueue = false
    public var mutatingQueueTaskIds: Set<String> = []
    @ObservationIgnored var taskQueueUnsupportedBaseURL: String? = nil

    public var resumingCollabGroupIds: Set<String> = []
    public var isResumingInterruptedTasks = false
    public var lastCollabResumeNotice: String? = nil
    public internal(set) var boardVersion = 0

    @ObservationIgnored var cachedBoardVersion = -1
    @ObservationIgnored var cachedBoardItemsWithPrimary: [LunaMausUnifiedBoardItem] = []
    @ObservationIgnored var cachedBoardItemsSubOnly: [LunaMausUnifiedBoardItem] = []

    public init() {}

    public func invalidateBoardCache() {
        boardVersion &+= 1
    }
}
