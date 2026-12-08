import Foundation
import Observation

/// 模型、AI 引擎实例与服务端配置独立小管家。
/// 独立 `@Observable` 隔离供应商目录与配置变更，避免设置页刷新牵连聊天或看板视图。
@MainActor
@Observable
public final class LunaProviderStore {
    public var instances: [LunaMausInstance] = []
    public var serverAPIConfig: LunaMausServerAPIConfig = .empty
    public internal(set) var catalogRevision = 0

    public init() {}

    public func bumpCatalogRevision() {
        catalogRevision &+= 1
    }
}
