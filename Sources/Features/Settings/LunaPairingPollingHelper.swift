import Foundation
import LunaCore

/// 统一的本地配对票据 1 秒轮询器：绑定视图 `.task` 生命周期，消除多处手写 `while !Task.isCancelled` 轮询与退出泄漏。
enum LunaPairingPollingHelper {
    @MainActor
    static func runLoop(
        isPairedSuccess: @escaping @MainActor () -> Bool,
        currentTicket: @escaping @MainActor () -> LunaLocalPairingTicket?,
        localBaseURL: @escaping @MainActor () -> String,
        refreshTicket: @escaping @MainActor () async -> Void,
        onRemainingSeconds: @escaping @MainActor (Int) -> Void,
        onRedeemed: @escaping @MainActor () async -> Void,
        onIdleWithoutTicket: (@MainActor () async -> Void)? = nil
    ) async {
        await refreshTicket()
        while !Task.isCancelled, !isPairedSuccess() {
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled, !isPairedSuccess() else { break }

            if let ticket = currentTicket() {
                let left = Int(ticket.expiresAt.timeIntervalSinceNow)
                onRemainingSeconds(max(0, left))
                if await LunaEndpointRouter.shared.checkLocalPairingRedeemed(
                    localBaseURL: localBaseURL(),
                    pairingId: ticket.pairingId
                ) {
                    await onRedeemed()
                    return
                }
                if left <= 5 {
                    await refreshTicket()
                }
            } else if let onIdleWithoutTicket {
                await onIdleWithoutTicket()
            }
        }
    }
}
