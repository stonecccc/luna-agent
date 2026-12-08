import Foundation

public enum LunaWhiteboardSyncPolicy {
    public static func parseServerTimestampMs(updatedAtMs: Double?, updatedAtISO: String?) -> Double {
        if let ms = updatedAtMs, ms > 0 { return ms }
        guard let raw = updatedAtISO?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return 0
        }
        let withFrac = ISO8601DateFormatter()
        withFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = withFrac.date(from: raw) {
            return d.timeIntervalSince1970 * 1000.0
        }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        if let d = plain.date(from: raw) {
            return d.timeIntervalSince1970 * 1000.0
        }
        return 0
    }

    public static func shouldAcceptRemoteDocument(
        localNodesCount: Int,
        localUpdatedAtMs: Double,
        lastServerRevision: String?,
        remoteNodesCount: Int,
        remoteUpdatedAtMs: Double,
        remoteRevision: String?,
        hasPendingLocalSave: Bool
    ) -> Bool {
        guard !hasPendingLocalSave else { return false }
        if localNodesCount == 0 && remoteNodesCount > 0 { return true }
        guard remoteNodesCount > 0 else { return false }
        if remoteUpdatedAtMs > localUpdatedAtMs { return true }
        if let rev = remoteRevision?.trimmingCharacters(in: .whitespacesAndNewlines),
           !rev.isEmpty,
           rev != lastServerRevision,
           (remoteUpdatedAtMs == 0 || remoteUpdatedAtMs >= localUpdatedAtMs - 1000.0) {
            return true
        }
        return false
    }
}
