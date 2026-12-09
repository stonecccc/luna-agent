import Foundation

/// 本地会话持久化缓存（按线程分文件存于 Application Support/LunaAgent/ChatCache/，350ms 防抖原子落盘）
final class ChatLocalCache: @unchecked Sendable {
    static let shared = ChatLocalCache()

    struct Meta: Codable, Equatable, Sendable {
        var lastActiveBotId: String?
        var lastActiveThreadId: String?
        var updatedAt: TimeInterval

        init(lastActiveBotId: String? = nil, lastActiveThreadId: String? = nil, updatedAt: TimeInterval = 0) {
            self.lastActiveBotId = lastActiveBotId
            self.lastActiveThreadId = lastActiveThreadId
            self.updatedAt = updatedAt
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            lastActiveBotId = try c.decodeIfPresent(String.self, forKey: .lastActiveBotId)
            lastActiveThreadId = try c.decodeIfPresent(String.self, forKey: .lastActiveThreadId)
            updatedAt = try c.decodeIfPresent(TimeInterval.self, forKey: .updatedAt) ?? 0
        }
    }

    struct ThreadSnapshot: Codable, Equatable {
        let threadId: String
        let messages: [LunaMausMessage]
        let digests: [String: LunaMausDigest]
        let boardSummary: LunaMausBoardSummary?
        let sessionLedger: LunaBoardSessionLedger?
        let updatedAt: TimeInterval

        init(threadId: String, messages: [LunaMausMessage], digests: [String: LunaMausDigest], boardSummary: LunaMausBoardSummary?, sessionLedger: LunaBoardSessionLedger? = nil, updatedAt: TimeInterval) {
            self.threadId = threadId; self.messages = messages; self.digests = digests; self.boardSummary = boardSummary; self.sessionLedger = sessionLedger; self.updatedAt = updatedAt
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            threadId = try c.decodeIfPresent(String.self, forKey: .threadId) ?? ""
            messages = try c.decodeIfPresent([LunaMausMessage].self, forKey: .messages) ?? []
            digests = try c.decodeIfPresent([String: LunaMausDigest].self, forKey: .digests) ?? [:]
            boardSummary = try c.decodeIfPresent(LunaMausBoardSummary.self, forKey: .boardSummary)
            sessionLedger = try c.decodeIfPresent(LunaBoardSessionLedger.self, forKey: .sessionLedger)
            updatedAt = try c.decodeIfPresent(TimeInterval.self, forKey: .updatedAt) ?? 0
        }
    }

    struct CollabGroupSnapshot: Codable, Equatable {
        let groupKey: String
        let collabDir: String?
        let orchestrator: LunaCollabOrchestratorInfo?
        let serverSummary: LunaCollabSummaryDTO?
        let members: [LunaCollabMemberDTO]
        let entries: [LunaCollabTimelineEntry]
        let artifacts: [LunaCollabArtifactItem]
        let latestMessageAt: Double
        let updatedAt: TimeInterval

        init(
            groupKey: String,
            collabDir: String?,
            orchestrator: LunaCollabOrchestratorInfo?,
            serverSummary: LunaCollabSummaryDTO?,
            members: [LunaCollabMemberDTO],
            entries: [LunaCollabTimelineEntry],
            artifacts: [LunaCollabArtifactItem],
            latestMessageAt: Double,
            updatedAt: TimeInterval
        ) {
            self.groupKey = groupKey
            self.collabDir = collabDir
            self.orchestrator = orchestrator
            self.serverSummary = serverSummary
            self.members = members
            self.entries = entries
            self.artifacts = artifacts
            self.latestMessageAt = latestMessageAt
            self.updatedAt = updatedAt
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            groupKey = try c.decodeIfPresent(String.self, forKey: .groupKey) ?? ""
            collabDir = try c.decodeIfPresent(String.self, forKey: .collabDir)
            orchestrator = try c.decodeIfPresent(LunaCollabOrchestratorInfo.self, forKey: .orchestrator)
            serverSummary = try c.decodeIfPresent(LunaCollabSummaryDTO.self, forKey: .serverSummary)
            members = try c.decodeIfPresent([LunaCollabMemberDTO].self, forKey: .members) ?? []
            entries = try c.decodeIfPresent([LunaCollabTimelineEntry].self, forKey: .entries) ?? []
            artifacts = try c.decodeIfPresent([LunaCollabArtifactItem].self, forKey: .artifacts) ?? []
            latestMessageAt = try c.decodeIfPresent(Double.self, forKey: .latestMessageAt) ?? 0
            updatedAt = try c.decodeIfPresent(TimeInterval.self, forKey: .updatedAt) ?? 0
        }
    }

    let rootDirectoryURL: URL
    let threadsDirectoryURL: URL
    let collabGroupsDirectoryURL: URL
    private let botsFileURL: URL
    private let metaFileURL: URL
    private let writer = DebouncedDiskWriter(debounce: .milliseconds(350)) { key, error in
        LunaLog.cache.error("local cache write failed key=\(key, privacy: .public): \(error.localizedDescription, privacy: .public)")
    }
    private let writeSequenceLock = NSLock()
    private var nextWriteSequence: UInt64 = 0
    private let collabMemoryLock = NSLock()
    private var collabGroupMemoryCache: [String: CollabGroupSnapshot] = [:]
    private let nodeScopeLock = NSLock()
    private var activeNodeScopeValue: String = UserDefaults.standard.string(forKey: "luna.cache.activeNodeScope.v1") ?? ""

    func setActiveNodeScope(_ nodeId: String?) {
        let cleaned = (nodeId ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        nodeScopeLock.lock()
        activeNodeScopeValue = cleaned
        nodeScopeLock.unlock()
        UserDefaults.standard.set(cleaned, forKey: "luna.cache.activeNodeScope.v1")
    }

    private func allocateWriteSequence() -> UInt64 {
        writeSequenceLock.lock()
        defer { writeSequenceLock.unlock() }
        nextWriteSequence &+= 1
        return nextWriteSequence
    }

    typealias DebouncedDiskWriter = LunaCore.DebouncedDiskWriter

    private static var encoder: JSONEncoder {
        let e = JSONEncoder()
        e.outputFormatting = [.withoutEscapingSlashes]
        return e
    }
    private static var decoder: JSONDecoder { JSONDecoder() }

    private init() {
        let fm = FileManager.default
        let appSup = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ?? fm.temporaryDirectory
        let root = appSup.appendingPathComponent("LunaAgent/ChatCache", isDirectory: true)
        let threads = root.appendingPathComponent("threads", isDirectory: true)
        let collabGroups = root.appendingPathComponent("collab_groups", isDirectory: true)
        self.rootDirectoryURL = root
        self.threadsDirectoryURL = threads
        self.collabGroupsDirectoryURL = collabGroups
        self.botsFileURL = root.appendingPathComponent("bots.json")
        self.metaFileURL = root.appendingPathComponent("meta.json")
        try? fm.createDirectory(at: threads, withIntermediateDirectories: true)
        try? fm.createDirectory(at: collabGroups, withIntermediateDirectories: true)
        LunaCacheRegistry.markExcludedFromBackup(root)
    }

    var cachePathDisplay: String { rootDirectoryURL.path }

    private func decodeAsync<T: Decodable & Sendable>(_ type: T.Type, from url: URL) async -> T? {
        await Task.detached(priority: .userInitiated) {
            guard let data = try? Data(contentsOf: url) else { return nil }
            return try? Self.decoder.decode(type, from: data)
        }.value
    }

    private func decodeSync<T: Decodable>(_ type: T.Type, from url: URL) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? Self.decoder.decode(type, from: data)
    }

    func loadBotsAsync() async -> [LunaMausBot] { await decodeAsync([LunaMausBot].self, from: botsFileURL) ?? [] }
    func loadMetaAsync() async -> Meta? { await decodeAsync(Meta.self, from: metaFileURL) }
    func loadThreadAsync(threadId: String, nodeId: String? = nil) async -> ThreadSnapshot? {
        guard !threadId.isEmpty else { return nil }
        let scoped = scopedThreadFileURL(for: threadId, nodeId: nodeId)
        if let hit = await decodeAsync(ThreadSnapshot.self, from: scoped) { return hit }
        // 100% 向后兼容老版本无 nodeId 前缀的缓存文件
        let legacy = threadFileURL(for: threadId)
        if legacy != scoped { return await decodeAsync(ThreadSnapshot.self, from: legacy) }
        return nil
    }

    func loadBotsSync() -> [LunaMausBot] { decodeSync([LunaMausBot].self, from: botsFileURL) ?? [] }
    func loadMetaSync() -> Meta? { decodeSync(Meta.self, from: metaFileURL) }
    func loadThreadSync(threadId: String, nodeId: String? = nil) -> ThreadSnapshot? {
        guard !threadId.isEmpty else { return nil }
        let scoped = scopedThreadFileURL(for: threadId, nodeId: nodeId)
        if let hit = decodeSync(ThreadSnapshot.self, from: scoped) { return hit }
        let legacy = threadFileURL(for: threadId)
        if legacy != scoped { return decodeSync(ThreadSnapshot.self, from: legacy) }
        return nil
    }

    /// 0ms 同步读取多人协作群缓存（优先命中内存热缓存，未命中时同步读本地磁盘并回填内存）
    func loadCollabGroupSync(groupKey: String) -> CollabGroupSnapshot? {
        guard !groupKey.isEmpty else { return nil }
        collabMemoryLock.lock()
        let memHit = collabGroupMemoryCache[groupKey]
        collabMemoryLock.unlock()
        if let memHit { return memHit }
        guard let diskHit = decodeSync(CollabGroupSnapshot.self, from: collabGroupFileURL(for: groupKey)) else {
            return nil
        }
        collabMemoryLock.lock()
        collabGroupMemoryCache[groupKey] = diskHit
        collabMemoryLock.unlock()
        return diskHit
    }

    /// 立即更新内存热缓存并 350ms 防抖原子落盘到统一缓存目录
    func saveCollabGroupAsync(_ snapshot: CollabGroupSnapshot) {
        guard !snapshot.groupKey.isEmpty else { return }
        let trimmedEntries = snapshot.entries.count > 150 ? Array(snapshot.entries.suffix(150)) : snapshot.entries
        let normalized = CollabGroupSnapshot(
            groupKey: snapshot.groupKey,
            collabDir: snapshot.collabDir,
            orchestrator: snapshot.orchestrator,
            serverSummary: snapshot.serverSummary,
            members: snapshot.members,
            entries: trimmedEntries,
            artifacts: snapshot.artifacts,
            latestMessageAt: snapshot.latestMessageAt,
            updatedAt: snapshot.updatedAt
        )
        collabMemoryLock.lock()
        collabGroupMemoryCache[normalized.groupKey] = normalized
        collabMemoryLock.unlock()
        scheduleWrite(
            key: "collab:\(normalized.groupKey)",
            dir: collabGroupsDirectoryURL,
            fileURL: collabGroupFileURL(for: normalized.groupKey)
        ) {
            try Self.encoder.encode(normalized)
        }
    }

    private func scheduleWrite(key: String, dir: URL, fileURL: URL, buildData: @escaping @Sendable () throws -> Data) {
        let seq = allocateWriteSequence()
        let writer = self.writer
        Task(priority: .utility) {
            await writer.schedule(key: key, sequence: seq, dir: dir, fileURL: fileURL, buildData: buildData)
        }
    }

    func saveBotsAsync(_ bots: [LunaMausBot]) {
        scheduleWrite(key: "__bots__", dir: rootDirectoryURL, fileURL: botsFileURL) { try Self.encoder.encode(bots) }
    }

    func saveMetaAsync(botId: String?, threadId: String?) {
        let meta = Meta(lastActiveBotId: botId, lastActiveThreadId: threadId, updatedAt: Date().timeIntervalSince1970)
        scheduleWrite(key: "__meta__", dir: rootDirectoryURL, fileURL: metaFileURL) { try Self.encoder.encode(meta) }
    }

    func saveThreadAsync(threadId: String, nodeId: String? = nil, messages: [LunaMausMessage], digests: [String: LunaMausDigest], boardSummary: LunaMausBoardSummary? = nil, sessionLedger: LunaBoardSessionLedger? = nil) {
        guard !threadId.isEmpty else { return }
        let effectiveNode = resolveNodeScope(nodeId)
        let writeKey = effectiveNode.isEmpty ? "thread:\(threadId)" : "thread:\(effectiveNode)::\(threadId)"
        scheduleWrite(key: writeKey, dir: threadsDirectoryURL, fileURL: scopedThreadFileURL(for: threadId, nodeId: nodeId)) {
            let trimmed = messages.count > 200 ? Array(messages.suffix(200)) : messages
            let turnIds = Set(trimmed.compactMap(\.turnId))
            let snap = ThreadSnapshot(
                threadId: threadId, messages: trimmed,
                digests: digests.filter { turnIds.contains($0.key) },
                boardSummary: boardSummary, sessionLedger: sessionLedger, updatedAt: Date().timeIntervalSince1970
            )
            return try Self.encoder.encode(snap)
        }
    }

    func clearAllAsync() {
        let seq = allocateWriteSequence()
        collabMemoryLock.lock()
        collabGroupMemoryCache.removeAll()
        collabMemoryLock.unlock()
        let writer = self.writer
        let root = rootDirectoryURL, threads = threadsDirectoryURL, collabGroups = collabGroupsDirectoryURL
        Task(priority: .utility) {
            await writer.clearAll(sequence: seq, root: root, threads: threads, collabGroups: collabGroups)
        }
    }

    private func resolveNodeScope(_ explicitNodeId: String?) -> String {
        if let n = explicitNodeId?.trimmingCharacters(in: .whitespacesAndNewlines), !n.isEmpty { return n }
        nodeScopeLock.lock()
        let active = activeNodeScopeValue
        nodeScopeLock.unlock()
        return active
    }

    func scopedThreadFileURL(for threadId: String, nodeId: String? = nil) -> URL {
        let scope = resolveNodeScope(nodeId)
        guard !scope.isEmpty else { return threadFileURL(for: threadId) }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        let safeNode = String(scope.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" }.prefix(40))
        let safeThread = String(threadId.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" }.prefix(80))
        return threadsDirectoryURL.appendingPathComponent("\(safeNode)__\(safeThread.isEmpty ? "default" : safeThread).json")
    }

    private func threadFileURL(for threadId: String) -> URL {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        let name = String(threadId.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" })
        return threadsDirectoryURL.appendingPathComponent("\(name.isEmpty ? "default" : String(name.prefix(120))).json")
    }

    /// 按 groupKey 生成唯一且文件系统安全的缓存文件名（FNV-1a 64-bit 稳定哈希避免中文/符号 groupKey 碰撞）
    private func collabGroupFileURL(for groupKey: String) -> URL {
        var hash: UInt64 = 14695981039346656037
        for byte in groupKey.utf8 {
            hash ^= UInt64(byte)
            hash &*= 1099511628211
        }
        let hexHash = String(format: "%016llx", hash)
        let asciiAllowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_")
        let prefix = String(groupKey.unicodeScalars.filter { asciiAllowed.contains($0) }.map { Character($0) }.prefix(36))
        let fileName = prefix.isEmpty ? "grp_\(hexHash).json" : "\(prefix)_\(hexHash).json"
        return collabGroupsDirectoryURL.appendingPathComponent(fileName)
    }
}
