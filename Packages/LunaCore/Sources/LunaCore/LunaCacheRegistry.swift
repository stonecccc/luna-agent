import Foundation

/// 可清理内存缓存协议，用于统一接入 `LunaCacheRegistry`。
public protocol LunaPurgeableCache: Sendable {
    var cacheIdentifier: String { get }
    func purgeMemoryCache()
}

private final class LunaWeakNSCacheBox<Key: AnyObject, Value: AnyObject>: @unchecked Sendable {
    weak var cache: NSCache<Key, Value>?
    init(_ cache: NSCache<Key, Value>) { self.cache = cache }
}

/// 全 App 统一缓存注册中心（内存告警与「一键清缓存」一处全清）。
/// 所有模块在创建 `NSCache` 时向本中心注册，彻底消除散落缓存漏清与内存峰值累积。
public final class LunaCacheRegistry: @unchecked Sendable {
    public static let shared = LunaCacheRegistry()

    private let lock = NSLock()
    private var entries: [String: @Sendable () -> Void] = [:]

    public init() {}

    /// 注册任意自定义清理回调。
    public func register(id: String, purge: @escaping @Sendable () -> Void) {
        lock.lock()
        entries[id] = purge
        lock.unlock()
    }

    /// 注册遵循 `LunaPurgeableCache` 的缓存对象。
    public func register(_ cache: any LunaPurgeableCache) {
        register(id: cache.cacheIdentifier) {
            cache.purgeMemoryCache()
        }
    }

    /// 便捷注册 `NSCache` 实例（弱引用避免循环持有）。
    public func register<Key: AnyObject, Value: AnyObject>(
        id: String,
        cache: NSCache<Key, Value>
    ) {
        let box = LunaWeakNSCacheBox(cache)
        register(id: id) {
            box.cache?.removeAllObjects()
        }
    }

    /// 注销指定缓存（主要用于测试隔离）。
    public func unregister(id: String) {
        lock.lock()
        entries.removeValue(forKey: id)
        lock.unlock()
    }

    /// 当前已注册缓存标识列表。
    public var registeredCacheIDs: [String] {
        lock.lock()
        defer { lock.unlock() }
        return Array(entries.keys).sorted()
    }

    /// 一键清空所有已注册的内存缓存，返回本次触发清理的缓存数量。
    @discardableResult
    public func purgeAllMemoryCaches() -> Int {
        lock.lock()
        let handlers = Array(entries.values)
        lock.unlock()
        for handler in handlers {
            handler()
        }
        return handlers.count
    }

    /// 将指定目录标记为不参与 iCloud / iTunes 整机备份（遵循 Apple iOS Data Storage Guidelines）。
    @discardableResult
    public static func markExcludedFromBackup(_ url: URL) -> Bool {
        var mutable = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        do {
            try mutable.setResourceValues(values)
            return true
        } catch {
            return false
        }
    }
}
