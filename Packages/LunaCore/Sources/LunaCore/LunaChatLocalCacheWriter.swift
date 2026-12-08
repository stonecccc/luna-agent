import Foundation

/// 苹果原生 Swift Concurrency 防抖落盘执行器（带单调递增序号防并发乱序覆盖）
public actor DebouncedDiskWriter {
    private let debounce: Duration
    private let onError: (@Sendable (String, Error) -> Void)?
    private var pendingTasks: [String: Task<Void, Never>] = [:]
    private var latestSequenceByKey: [String: UInt64] = [:]
    private var clearSequence: UInt64 = 0

    public init(debounce: Duration, onError: (@Sendable (String, Error) -> Void)? = nil) {
        self.debounce = debounce
        self.onError = onError
    }

    @discardableResult
    public func schedule(
        key: String,
        sequence: UInt64,
        dir: URL,
        fileURL: URL,
        buildData: @escaping @Sendable () throws -> Data
    ) -> Bool {
        let floorSeq = max(clearSequence, latestSequenceByKey[key] ?? 0)
        guard sequence > floorSeq else { return false }
        latestSequenceByKey[key] = sequence
        pendingTasks[key]?.cancel()
        let errorHandler = onError
        let delay = debounce
        pendingTasks[key] = Task(priority: .utility) { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            guard let self, await self.isCurrentWrite(key: key, sequence: sequence) else { return }
            do {
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                let payload = try buildData()
                guard !Task.isCancelled, await self.isCurrentWrite(key: key, sequence: sequence) else { return }
                try payload.write(to: fileURL, options: .atomic)
            } catch {
                errorHandler?(key, error)
            }
        }
        return true
    }

    private func isCurrentWrite(key: String, sequence: UInt64) -> Bool {
        sequence > clearSequence && latestSequenceByKey[key] == sequence
    }

    public func clearAll(sequence: UInt64, root: URL, threads: URL, collabGroups: URL) {
        guard sequence > clearSequence else { return }
        clearSequence = sequence
        pendingTasks.values.forEach { $0.cancel() }
        pendingTasks.removeAll()
        latestSequenceByKey.removeAll()
        try? FileManager.default.removeItem(at: root)
        try? FileManager.default.createDirectory(at: threads, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: collabGroups, withIntermediateDirectories: true)
    }
}
