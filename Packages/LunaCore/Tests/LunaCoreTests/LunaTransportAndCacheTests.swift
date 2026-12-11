import Foundation
import Testing
@testable import LunaCore

@Suite("LunaNetworkTransport & LunaCacheRegistry")
struct LunaTransportAndCacheTests {
    @Test("切网重置原子替换路由敏感与探活池并递增代数且触发钩子，webSocket/stt/ephemeral 保持不断开")
    func routeSwitchResetsAllSessionPoolsAndHooks() {
        let transport = LunaNetworkTransport.shared
        let beforeGen = transport.routeGeneration
        let beforeSessions = Dictionary(
            uniqueKeysWithValues: LunaNetworkTransport.PoolKind.allCases.map { ($0, ObjectIdentifier(transport.session(for: $0))) }
        )

        final class Counter: @unchecked Sendable {
            private let lock = NSLock()
            var count = 0
            func inc() { lock.lock(); count += 1; lock.unlock() }
        }
        let hookCounter = Counter()
        let hookId = "test.routeSwitch.\(UUID().uuidString)"
        transport.registerRouteSwitchHook(id: hookId) {
            hookCounter.inc()
        }

        let afterGen = transport.resetAllSessionsForRouteSwitch(mode: .gracefulDrain)
        #expect(afterGen == beforeGen + 1)
        #expect(transport.routeGeneration == afterGen)
        #expect(hookCounter.count == 1)

        let expectedReset: Set<LunaNetworkTransport.PoolKind> = [.api, .gatewayRPC, .gatewayLongAI, .sse, .media, .upload, .probe]
        #expect(LunaNetworkTransport.routeSwitchResetPools == expectedReset)
        for kind in LunaNetworkTransport.PoolKind.allCases {
            let afterID = ObjectIdentifier(transport.session(for: kind))
            if expectedReset.contains(kind) {
                #expect(afterID != beforeSessions[kind], "连接池 \(kind.rawValue) 切网后必须重建")
            } else {
                #expect(afterID == beforeSessions[kind], "连接池 \(kind.rawValue) 切网后不应被误掐断")
            }
        }
    }

    @Test("统一缓存注册中心应一键清空所有已注册 NSCache 与自定义缓存")
    func cacheRegistryPurgesAllRegisteredCaches() {
        let registry = LunaCacheRegistry()
        let cacheA = NSCache<NSString, NSString>()
        let cacheB = NSCache<NSString, NSString>()
        cacheA.setObject("valueA", forKey: "keyA")
        cacheB.setObject("valueB", forKey: "keyB")

        final class CustomCache: LunaPurgeableCache, @unchecked Sendable {
            let cacheIdentifier = "test.custom"
            private let lock = NSLock()
            private var _purged = false
            var purged: Bool { lock.lock(); defer { lock.unlock() }; return _purged }
            func purgeMemoryCache() { lock.lock(); _purged = true; lock.unlock() }
        }
        let custom = CustomCache()

        registry.register(id: "test.cacheA", cache: cacheA)
        registry.register(id: "test.cacheB", cache: cacheB)
        registry.register(custom)

        #expect(registry.registeredCacheIDs == ["test.cacheA", "test.cacheB", "test.custom"])
        let purgedCount = registry.purgeAllMemoryCaches()
        #expect(purgedCount == 3)
        #expect(cacheA.object(forKey: "keyA") == nil)
        #expect(cacheB.object(forKey: "keyB") == nil)
        #expect(custom.purged == true)
    }

    @Test("存储红线：markExcludedFromBackup 应真实设置 isExcludedFromBackup = true")
    func markExcludedFromBackupSetsResourceFlag() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("luna-backup-flag-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let ok = LunaCacheRegistry.markExcludedFromBackup(tmpDir)
        #expect(ok == true)
        let values = try tmpDir.resourceValues(forKeys: [.isExcludedFromBackupKey])
        #expect(values.isExcludedFromBackup == true)
    }

    @Test("Watch 语音日记 STT 超时与地址归一化策略保持 120s/150s 且剥离聊天后缀")
    func watchDiarySTTSessionPolicy() {
        let cfg = LunaWatchDiarySTTSessionPolicy.makeSessionConfiguration()
        #expect(cfg.timeoutIntervalForRequest == 120)
        #expect(cfg.timeoutIntervalForResource == 150)
        #expect(cfg.waitsForConnectivity == false)
        #expect(cfg.urlCache == nil)

        #expect(
            LunaWatchDiarySTTSessionPolicy.resolveTranscriptionURL(from: "https://example.com/v1/chat/completions")?.absoluteString
            == "https://example.com/v1/audio/transcriptions"
        )
        #expect(
            LunaWatchDiarySTTSessionPolicy.resolveTranscriptionURL(from: "https://example.com/")?.absoluteString
            == "https://example.com/v1/audio/transcriptions"
        )
        #expect(
            LunaWatchDiarySTTSessionPolicy.resolveTranscriptionURL(from: "https://example.com/v1/audio/transcriptions")?.absoluteString
            == "https://example.com/v1/audio/transcriptions"
        )
        #expect(LunaWatchDiarySTTSessionPolicy.resolveTranscriptionURL(from: "   ") == nil)
        #expect(
            LunaWatchDiarySTTSessionPolicy.resolveOpenAIModelsURL(from: "https://example.com/v1/audio/transcriptions")?.absoluteString
            == "https://example.com/v1/models"
        )
        #expect(
            LunaWatchDiarySTTSessionPolicy.resolveGeminiGenerateContentURL(from: "", model: "gemini-transcribe-1")?.absoluteString
            == "https://generativelanguage.googleapis.com/v1beta/models/gemini-transcribe-1:generateContent"
        )
        #expect(
            LunaWatchDiarySTTSessionPolicy.resolveGeminiGenerateContentURL(
                from: "https://proxy.example.com/v1beta/models/old:generateContent",
                model: "models/gemini-2.5-flash"
            )?.absoluteString
            == "https://proxy.example.com/v1beta/models/gemini-2.5-flash:generateContent"
        )
        #expect(
            LunaWatchDiarySTTSessionPolicy.resolveGeminiModelCheckURL(from: "https://generativelanguage.googleapis.com/v1beta/", model: "gemini-transcribe-1")?.absoluteString
            == "https://generativelanguage.googleapis.com/v1beta/models/gemini-transcribe-1"
        )
        #expect(LunaWatchDiarySTTSessionPolicy.audioMIMEType(forFileExtension: "m4a") == "audio/mp4")
        #expect(LunaWatchDiarySTTSessionPolicy.audioMIMEType(forFileExtension: "WAV") == "audio/wav")
        #expect(LunaWatchDiarySTTSessionPolicy.audioMIMEType(forFileExtension: "mp3") == "audio/mpeg")
    }

    @Test("业务 API 会话开启 waitsForConnectivity=true，探活与临时测速保持快失败")
    func apiSessionWaitsForConnectivityWhileProbeFailsFast() {
        let transport = LunaNetworkTransport.shared
        #expect(transport.apiSession.configuration.waitsForConnectivity == true)
        #expect(transport.probeSession.configuration.waitsForConnectivity == false)
        #expect(transport.ephemeralSession.configuration.waitsForConnectivity == false)
    }

    @Test("跨源重定向强制剥离 x-goog-api-key 与 x-api-key，同源重定向保留")
    func crossOriginRedirectStripsAPIKeyHeaders() {
        let pinStore = LunaDirectTLSPinningStore(userDefaults: nil)
        var crossReq = URLRequest(url: URL(string: "https://other.example.test/v1beta/models")!)
        crossReq.setValue("Bearer secret-tok", forHTTPHeaderField: "Authorization")
        crossReq.setValue("goog-secret-key", forHTTPHeaderField: "x-goog-api-key")
        crossReq.setValue("x-api-secret-key", forHTTPHeaderField: "x-api-key")

        let crossDecision = LunaDirectTLSURLSessionDelegate.resolveRedirectDecision(
            originalURL: URL(string: "https://generativelanguage.googleapis.com/v1beta/models"),
            newRequest: crossReq,
            pinStore: pinStore
        )
        #expect(crossDecision != nil)
        #expect(crossDecision?.value(forHTTPHeaderField: "Authorization") == nil)
        #expect(crossDecision?.value(forHTTPHeaderField: "x-goog-api-key") == nil)
        #expect(crossDecision?.value(forHTTPHeaderField: "x-api-key") == nil)

        var sameReq = URLRequest(url: URL(string: "https://generativelanguage.googleapis.com/v1beta/models/gemini-transcribe-1")!)
        sameReq.setValue("goog-secret-key", forHTTPHeaderField: "x-goog-api-key")
        let sameDecision = LunaDirectTLSURLSessionDelegate.resolveRedirectDecision(
            originalURL: URL(string: "https://generativelanguage.googleapis.com/v1beta/models"),
            newRequest: sameReq,
            pinStore: pinStore
        )
        #expect(sameDecision?.value(forHTTPHeaderField: "x-goog-api-key") == "goog-secret-key")
    }
}
