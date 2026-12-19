import Foundation
import Observation

// MARK: - 个人助理统一云端归档同步服务（先同步落盘确认，再清理 60 天前本地缓存；未确认绝不删除）

struct LunaVoiceDailyArchivePayload: Codable, Equatable {
    var dayKey: String; var updatedAt: Date; var segments: [WatchDiarySegment]; var notes: [WatchDiaryGeneratedNote]

    init(dayKey: String, updatedAt: Date = Date(), segments: [WatchDiarySegment] = [], notes: [WatchDiaryGeneratedNote] = []) {
        self.dayKey = dayKey; self.updatedAt = updatedAt; self.segments = segments; self.notes = notes
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        dayKey = try c.decodeIfPresent(String.self, forKey: .dayKey) ?? ""
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date()
        segments = try c.decodeIfPresent([WatchDiarySegment].self, forKey: .segments) ?? []
        notes = try c.decodeIfPresent([WatchDiaryGeneratedNote].self, forKey: .notes) ?? []
    }
}

@MainActor @Observable
final class LunaAssistantArchiveSyncService {
    static let shared = LunaAssistantArchiveSyncService()
    static let localRetentionDays: Int = 60

    enum ArchiveKind: String, CaseIterable, Codable, Sendable { case location, health, voice }

    struct SyncLedger: Codable, Equatable {
        var confirmedLocationDates: Set<String>; var confirmedHealthDates: Set<String>; var confirmedVoiceDates: Set<String>
        var locationFingerprints: [String: String]; var healthFingerprints: [String: String]; var voiceFingerprints: [String: String]
        var lastSyncAt: Date?; var serverArchiveSupported: Bool?

        init(confirmedLocationDates: Set<String> = [], confirmedHealthDates: Set<String> = [], confirmedVoiceDates: Set<String> = [],
             locationFingerprints: [String: String] = [:], healthFingerprints: [String: String] = [:], voiceFingerprints: [String: String] = [:],
             lastSyncAt: Date? = nil, serverArchiveSupported: Bool? = nil) {
            self.confirmedLocationDates = confirmedLocationDates; self.confirmedHealthDates = confirmedHealthDates; self.confirmedVoiceDates = confirmedVoiceDates
            self.locationFingerprints = locationFingerprints; self.healthFingerprints = healthFingerprints; self.voiceFingerprints = voiceFingerprints
            self.lastSyncAt = lastSyncAt; self.serverArchiveSupported = serverArchiveSupported
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            confirmedLocationDates = try c.decodeIfPresent(Set<String>.self, forKey: .confirmedLocationDates) ?? []
            confirmedHealthDates = try c.decodeIfPresent(Set<String>.self, forKey: .confirmedHealthDates) ?? []
            confirmedVoiceDates = try c.decodeIfPresent(Set<String>.self, forKey: .confirmedVoiceDates) ?? []
            locationFingerprints = try c.decodeIfPresent([String: String].self, forKey: .locationFingerprints) ?? [:]
            healthFingerprints = try c.decodeIfPresent([String: String].self, forKey: .healthFingerprints) ?? [:]
            voiceFingerprints = try c.decodeIfPresent([String: String].self, forKey: .voiceFingerprints) ?? [:]
            lastSyncAt = try c.decodeIfPresent(Date.self, forKey: .lastSyncAt)
            serverArchiveSupported = try c.decodeIfPresent(Bool.self, forKey: .serverArchiveSupported)
        }

        func confirmedDates(for kind: ArchiveKind) -> Set<String> { kind == .location ? confirmedLocationDates : (kind == .health ? confirmedHealthDates : confirmedVoiceDates) }
        mutating func addConfirmedDates(_ dates: [String], for kind: ArchiveKind) {
            switch kind { case .location: confirmedLocationDates.formUnion(dates); case .health: confirmedHealthDates.formUnion(dates); case .voice: confirmedVoiceDates.formUnion(dates) }
        }
        func fingerprints(for kind: ArchiveKind) -> [String: String] { kind == .location ? locationFingerprints : (kind == .health ? healthFingerprints : voiceFingerprints) }
        mutating func setFingerprint(_ fp: String, forDate date: String, kind: ArchiveKind) {
            switch kind { case .location: locationFingerprints[date] = fp; case .health: healthFingerprints[date] = fp; case .voice: voiceFingerprints[date] = fp }
        }
    }

    private struct SyncBatchRequest<T: Encodable>: Encodable { struct Item: Encodable { let date: String; let data: T }; let kind: String; let items: [Item] }
    private struct SyncBatchResponse: Decodable { let ok: Bool?; let kind: String?; let syncedDates: [String]?; let error: String? }
    private struct QueryResponse<T: Decodable>: Decodable { struct Item: Decodable { let date: String; let data: T?; let updatedAt: String? }; let ok: Bool?; let kind: String?; let items: [Item]? }
    private struct DatesResponse: Decodable { let ok: Bool?; let kind: String?; let dates: [String]? }
    private struct KindSyncOutcome { let succeeded: Bool; let unsupported: Bool }

    private(set) var isSyncing = false; private(set) var lastSyncAt: Date? = nil; private(set) var lastPrunedCount = 0
    private(set) var lastSyncNotice: String? = nil; private(set) var serverArchiveSupported = true; private(set) var ledger = SyncLedger()

    @ObservationIgnored private var remoteLocationCache: [String: LunaDailyLocationTrack] = [:]
    @ObservationIgnored private var remoteHealthCache: [String: LunaHealthDailyHistoryEntry] = [:]
    @ObservationIgnored private var remoteVoiceCache: [String: LunaVoiceDailyArchivePayload] = [:]
    @ObservationIgnored private var timeFormatter: DateFormatter { LunaFormatters.mmddHm }
    @ObservationIgnored private var ledgerFileURL: URL {
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("LunaAssistantArchive", isDirectory: true)
        if !FileManager.default.fileExists(atPath: dir.path) { try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true) }
        return dir.appendingPathComponent("sync_ledger.json")
    }

    private init() { loadLedger() }

    var totalConfirmedDaysCount: Int { ledger.confirmedLocationDates.union(ledger.confirmedHealthDates).union(ledger.confirmedVoiceDates).count }
    var isArchiveHealthyBadge: Bool { LunaMausBotStore.shared.isConfigured && serverArchiveSupported }
    var settingsStatusHeadline: String {
        if !LunaMausBotStore.shared.isConfigured { return "未连接服务端 · 本地数据完整保留" }
        return serverArchiveSupported ? "已同步至服务端永久保存 · 本地保留 60 天" : "已连接的服务端暂未开启归档 · 本地数据完整保留"
    }
    var settingsStatusDetail: String {
        if !LunaMausBotStore.shared.isConfigured { return "连接服务端后将自动增量同步，未确认同步的数据绝不会删除。" }
        if !serverArchiveSupported { return "升级服务端后将自动开启永久归档，当前不会清理任何本机历史。" }
        return [totalConfirmedDaysCount > 0 ? "已归档 \(totalConfirmedDaysCount) 天" : nil, lastSyncAt.map { "上次同步 \(timeFormatter.string(from: $0))" } ?? "打开或回前台自动同步"].compactMap { $0 }.joined(separator: " · ")
    }

    func syncAndPruneIfNeeded(force: Bool = false) async {
        guard !isSyncing else { return }
        let maus = LunaMausBotStore.shared, baseURL = maus.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard maus.isConfigured, !baseURL.isEmpty else { return }
        if !force, let last = lastSyncAt, Date().timeIntervalSince(last) < 60 { return }
        isSyncing = true; defer { isSyncing = false }
        LunaLocationTrackStore.shared.flushDirtyTracks()

        let token = maus.resolvedToken
        var anyUnsupported = false, anySucceeded = false
        for run in [{ await self.syncLocationTracks(baseURL: baseURL, token: token) }, { await self.syncHealthHistory(baseURL: baseURL, token: token) }, { await self.syncVoiceDiaries(baseURL: baseURL, token: token) }] where !anyUnsupported {
            let r = await run(); if r.unsupported { anyUnsupported = true }; if r.succeeded { anySucceeded = true }
        }
        if anyUnsupported {
            serverArchiveSupported = false; ledger.serverArchiveSupported = false
            lastSyncNotice = "已连接的服务端暂未开启归档，本地数据已完整保留。"; saveLedger(); return
        }
        if anySucceeded { let now = Date(); serverArchiveSupported = true; ledger.serverArchiveSupported = true; lastSyncAt = now; ledger.lastSyncAt = now; saveLedger() }

        let cutoff = retentionCutoffDayKey()
        let pruned = LunaLocationTrackStore.shared.pruneSyncedDaysOlderThan(cutoffDayKey: cutoff, confirmedDates: ledger.confirmedLocationDates)
            + LunaHealthManager.shared.pruneSyncedHistoryOlderThan(cutoffDayKey: cutoff, confirmedDates: ledger.confirmedHealthDates)
            + LunaWatchDiaryManager.shared.pruneSyncedVoiceOlderThan(cutoffDayKey: cutoff, confirmedDates: ledger.confirmedVoiceDates)
        lastPrunedCount = pruned
        if anySucceeded { lastSyncNotice = pruned > 0 ? "已同步至已连接的服务端，并清理 \(pruned) 天已归档的 60 天前本地缓存。" : "已同步至已连接的服务端永久保存。" }
        publishPersonalContextAndVoiceSummaryToICloud()
    }

    static let iCloudContextSummaryKey = "luna.icloud.personal.context.v1"

    struct PersonalContextCrossDeviceSummary: Codable, Equatable, Sendable {
        var city: String?
        var isAwayFromHome: Bool
        var recentVoiceHeadlines: [String]
        var updatedAt: Date
    }

    /// 将轻量位置情境摘要（仅城市与是否出差，绝不传高精度经纬度）与最近语音日记标题同步到 iCloud KVStore，供 Mac 端直读
    func publishPersonalContextAndVoiceSummaryToICloud() {
        #if os(iOS)
        let ctx = LunaContextManager.shared.snapshot
        let voiceNotes = LunaWatchDiaryManager.shared.dailyArchivePayloads()
            .sorted { $0.dayKey > $1.dayKey }
            .prefix(5)
            .flatMap { payload in
                payload.notes.map { note in
                    let firstLine = note.content.split(separator: "\n").first.map(String.init)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    return firstLine.isEmpty ? note.promptName : "\(note.promptName)：\(String(firstLine.prefix(60)))"
                }
            }
            .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        let resolvedCity = ctx.currentLocation?.city ?? ctx.homeCity
        let summary = PersonalContextCrossDeviceSummary(
            city: resolvedCity,
            isAwayFromHome: ctx.isAwayFromHome,
            recentVoiceHeadlines: Array(voiceNotes.prefix(8)),
            updatedAt: Date()
        )
        if let data = try? LunaJSON.encoder.encode(summary), data.count <= 16_000 {
            let kv = NSUbiquitousKeyValueStore.default
            kv.set(data, forKey: Self.iCloudContextSummaryKey)
            kv.synchronize()
        }
        #endif
    }

    func pullPersonalContextSummaryFromICloud() -> PersonalContextCrossDeviceSummary? {
        let kv = NSUbiquitousKeyValueStore.default
        kv.synchronize()
        guard let data = kv.data(forKey: Self.iCloudContextSummaryKey) else { return nil }
        return try? LunaJSON.decoder.decode(PersonalContextCrossDeviceSummary.self, from: data)
    }

    private func queryArchive<T: Decodable>(kind: ArchiveKind, from: String, to: String) async -> [QueryResponse<T>.Item]? {
        let maus = LunaMausBotStore.shared
        guard maus.isConfigured, !maus.baseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        guard let res = try? await APIClient.shared.getDataWithCache(baseURL: maus.baseURL, token: maus.resolvedToken, path: "/api/assistant/archive/query?kind=\(kind.rawValue)&from=\(from)&to=\(to)", timeout: 18, coalesce: true, useETagCache: false),
              let decoded = try? LunaJSON.decoder.decode(QueryResponse<T>.self, from: res.data), decoded.ok == true else { return nil }
        return decoded.items
    }

    func fetchRemoteLocationTrack(dayKey: String, forceRefresh: Bool = false) async -> LunaDailyLocationTrack? {
        if !forceRefresh, let c = remoteLocationCache[dayKey] { return c }
        guard let items: [QueryResponse<LunaDailyLocationTrack>.Item] = await queryArchive(kind: .location, from: dayKey, to: dayKey), let t = items.first?.data, !t.points.isEmpty else { return nil }
        remoteLocationCache[dayKey] = t; return t
    }

    func fetchRemoteHealthHistory(from fromDayKey: String, to toDayKey: String) async -> [LunaHealthDailyHistoryEntry] {
        guard let items: [QueryResponse<LunaHealthDailyHistoryEntry>.Item] = await queryArchive(kind: .health, from: fromDayKey, to: toDayKey) else {
            return remoteHealthCache.values.filter { $0.dayKey >= fromDayKey && $0.dayKey <= toDayKey }.sorted { $0.dayKey < $1.dayKey }
        }
        var entries: [LunaHealthDailyHistoryEntry] = []
        for item in items { if let e = item.data { remoteHealthCache[e.dayKey.isEmpty ? item.date : e.dayKey] = e; entries.append(e) } }
        return entries.sorted { $0.dayKey < $1.dayKey }
    }

    func fetchRemoteVoiceArchive(dayKey: String) async -> LunaVoiceDailyArchivePayload? {
        if let c = remoteVoiceCache[dayKey] { return c }
        guard let items: [QueryResponse<LunaVoiceDailyArchivePayload>.Item] = await queryArchive(kind: .voice, from: dayKey, to: dayKey), let p = items.first?.data else { return nil }
        remoteVoiceCache[dayKey] = p; return p
    }

    func fetchArchivedDates(kind: ArchiveKind) async -> [String] {
        let maus = LunaMausBotStore.shared
        guard maus.isConfigured, !maus.baseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let res = try? await APIClient.shared.getDataWithCache(baseURL: maus.baseURL, token: maus.resolvedToken, path: "/api/assistant/archive/dates?kind=\(kind.rawValue)", timeout: 15, coalesce: true, useETagCache: false),
              let d = try? LunaJSON.decoder.decode(DatesResponse.self, from: res.data) else { return [] }
        return d.dates ?? []
    }

    private func syncLocationTracks(baseURL: String, token: String) async -> KindSyncOutcome {
        #if os(macOS)
        // 位置与行动轨迹统一以手机端（iPhone）作为单一主源，Mac 端只读不上传覆盖
        return KindSyncOutcome(succeeded: true, unsupported: false)
        #else
        let store = LunaLocationTrackStore.shared, conf = ledger.confirmedDates(for: .location), fps = ledger.fingerprints(for: .location)
        let pending = store.allLocalDayKeys().compactMap { k -> (String, String, LunaDailyLocationTrack)? in
            let t = store.track(for: k); guard !t.points.isEmpty else { return nil }
            let fp = "\(t.points.count)-\(Int(t.updatedAt.timeIntervalSince1970))"
            return (!conf.contains(k) || fps[k] != fp) ? (k, fp, t) : nil
        }
        return pending.isEmpty ? KindSyncOutcome(succeeded: true, unsupported: false) : await uploadInChunks(kind: .location, pending: pending, chunkSize: 8, baseURL: baseURL, token: token)
        #endif
    }

    private func syncHealthHistory(baseURL: String, token: String) async -> KindSyncOutcome {
        let conf = ledger.confirmedDates(for: .health), fps = ledger.fingerprints(for: .health)
        let pending = LunaHealthManager.shared.dailyHistory.compactMap { e -> (String, String, LunaHealthDailyHistoryEntry)? in
            guard e.dayKey.count == 10 else { return nil }
            let fp = "\(Int(e.updatedAt.timeIntervalSince1970))-\(e.steps ?? 0)-\(e.behaviorTags.count)"
            return (!conf.contains(e.dayKey) || fps[e.dayKey] != fp) ? (e.dayKey, fp, e) : nil
        }
        return pending.isEmpty ? KindSyncOutcome(succeeded: true, unsupported: false) : await uploadInChunks(kind: .health, pending: pending, chunkSize: 25, baseURL: baseURL, token: token)
    }

    private func syncVoiceDiaries(baseURL: String, token: String) async -> KindSyncOutcome {
        let conf = ledger.confirmedDates(for: .voice), fps = ledger.fingerprints(for: .voice)
        let pending = LunaWatchDiaryManager.shared.dailyArchivePayloads().compactMap { p -> (String, String, LunaVoiceDailyArchivePayload)? in
            guard p.dayKey.count == 10 else { return nil }
            let fp = "\(p.segments.count)-\(p.notes.count)-\(Int(p.updatedAt.timeIntervalSince1970))"
            return (!conf.contains(p.dayKey) || fps[p.dayKey] != fp) ? (p.dayKey, fp, p) : nil
        }
        return pending.isEmpty ? KindSyncOutcome(succeeded: true, unsupported: false) : await uploadInChunks(kind: .voice, pending: pending, chunkSize: 15, baseURL: baseURL, token: token)
    }

    private func uploadInChunks<T: Encodable>(kind: ArchiveKind, pending: [(date: String, fp: String, payload: T)], chunkSize: Int, baseURL: String, token: String) async -> KindSyncOutcome {
        var anySucceeded = false; let enc = LunaJSON.encoder, dec = LunaJSON.decoder
        for idx in stride(from: 0, to: pending.count, by: chunkSize) {
            let slice = Array(pending[idx..<min(idx + chunkSize, pending.count)])
            guard let body = try? enc.encode(SyncBatchRequest(kind: kind.rawValue, items: slice.map { SyncBatchRequest.Item(date: $0.date, data: $0.payload) })) else { continue }
            do {
                let (data, http) = try await APIClient.shared.sendRawJSON(baseURL: baseURL, token: token, path: "/api/assistant/archive/sync", method: "POST", bodyData: body, timeout: 30)
                if http.statusCode == 404 || http.statusCode == 501 { return KindSyncOutcome(succeeded: false, unsupported: true) }
                guard (200...299).contains(http.statusCode), let resp = try? dec.decode(SyncBatchResponse.self, from: data), resp.ok == true, let dates = resp.syncedDates else { continue }
                let set = Set(dates); ledger.addConfirmedDates(dates, for: kind)
                slice.filter { set.contains($0.date) }.forEach { ledger.setFingerprint($0.fp, forDate: $0.date, kind: kind) }
                saveLedger(); anySucceeded = true
            } catch { return KindSyncOutcome(succeeded: anySucceeded, unsupported: false) }
        }
        return KindSyncOutcome(succeeded: anySucceeded, unsupported: false)
    }

    func retentionCutoffDayKey(now: Date = Date()) -> String {
        let start = Calendar.current.startOfDay(for: now)
        return LunaFormatters.ymd.string(from: Calendar.current.date(byAdding: .day, value: -Self.localRetentionDays, to: start) ?? start.addingTimeInterval(-Double(Self.localRetentionDays) * 86400))
    }

    private func loadLedger() {
        guard let d = try? Data(contentsOf: ledgerFileURL), let dec = try? LunaJSON.decoder.decode(SyncLedger.self, from: d) else {
            ledger = SyncLedger(); lastSyncAt = nil; serverArchiveSupported = true; return
        }
        ledger = dec; lastSyncAt = dec.lastSyncAt; serverArchiveSupported = dec.serverArchiveSupported ?? true
    }

    private func saveLedger() { if let d = try? LunaJSON.encoder.encode(ledger) { try? d.write(to: ledgerFileURL, options: .atomic) } }
}
