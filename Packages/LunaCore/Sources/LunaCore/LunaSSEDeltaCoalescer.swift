import Foundation

/// SSE 增量合并器：首帧零延迟直刷 + 独立 trailing timer 兜底，彻底杜绝模型停顿憋尾字
public struct LunaSSEDeltaChunk: Sendable, Equatable {
    public var text: String
    public var turnId: String?
    public var mdName: String?

    public init(text: String, turnId: String?, mdName: String?) {
        self.text = text
        self.turnId = turnId
        self.mdName = mdName
    }
}

public actor LunaSSEDeltaCoalescer {
    private let window: Duration
    private let windowSeconds: TimeInterval
    private let onFlush: @Sendable ([String: LunaSSEDeltaChunk]) async -> Void
    private var buffer: [String: LunaSSEDeltaChunk] = [:]
    private var lastFlushTime: Date = .distantPast
    private var trailingTask: Task<Void, Never>?

    public init(
        windowMs: Int = 24,
        onFlush: @escaping @Sendable ([String: LunaSSEDeltaChunk]) async -> Void
    ) {
        let clampedMs = max(4, windowMs)
        self.window = .milliseconds(clampedMs)
        self.windowSeconds = Double(clampedMs) / 1000.0
        self.onFlush = onFlush
    }

    public func enqueue(threadIdKey: String, text: String, turnId: String?, mdName: String?) async {
        guard !text.isEmpty else { return }
        if let existing = buffer[threadIdKey],
           let existingTurn = existing.turnId,
           let incomingTurn = turnId,
           existingTurn != incomingTurn {
            await flushNow()
        }
        if var cur = buffer[threadIdKey] {
            cur.text += text
            if cur.turnId == nil, let turnId { cur.turnId = turnId }
            if cur.mdName == nil, let mdName { cur.mdName = mdName }
            buffer[threadIdKey] = cur
        } else {
            buffer[threadIdKey] = LunaSSEDeltaChunk(text: text, turnId: turnId, mdName: mdName)
        }

        if Date().timeIntervalSince(lastFlushTime) >= windowSeconds {
            await flushNow()
        } else if trailingTask == nil {
            let delay = window
            trailingTask = Task { [weak self] in
                try? await Task.sleep(for: delay)
                guard !Task.isCancelled else { return }
                await self?.flushFromTimer()
            }
        }
    }

    public func flushNow() async {
        trailingTask?.cancel()
        trailingTask = nil
        guard !buffer.isEmpty else { return }
        let batch = buffer
        buffer.removeAll(keepingCapacity: true)
        lastFlushTime = Date()
        await onFlush(batch)
    }

    private func flushFromTimer() async {
        trailingTask = nil
        await flushNow()
    }
}
