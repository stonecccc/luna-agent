import Foundation

// Gemini Live Phase 1+2 协议解析、URL 构造、Barge-in 状态机、PCM16 编解码与能力降级回归测试
// 运行方式（在 pi-link 目录）：
//   swiftc Sources/Features/Chat/GeminiLive/LunaGeminiLiveModels.swift Scripts/test_gemini_live.swift -o /tmp/test_gemini_live && /tmp/test_gemini_live

@main
struct GeminiLiveTests {
    static var passed = 0
    static var failed = 0

    static func expect(_ condition: @autoclosure () -> Bool, _ name: String) {
        if condition() {
            passed += 1
            print("  ✅ \(name)")
        } else {
            failed += 1
            print("  ❌ \(name)")
        }
    }

    static func main() {
        print("▶ 1. WebSocket URL 构造与安全目标门禁")
        let wssURL = LunaGeminiLiveURLBuilder.makeWebSocketURL(
            baseURL: "https://example.com/",
            wsPath: "/api/ext/gemini-live/ws",
            model: "gemini-4-live",
            voice: "Aoede",
            threadId: "t-123",
            botId: "b-456",
            binaryAudio: true,
            autoStart: false
        )
        expect(wssURL?.scheme == "wss", "https 自动转为 wss")
        expect(wssURL?.path == "/api/ext/gemini-live/ws", "路径正确拼接")
        expect(wssURL?.absoluteString.contains("model=gemini-4-live") == true, "默认模型 gemini-4-live 正确透传")
        expect(wssURL?.absoluteString.contains("binaryAudio=1") == true, "默认 binaryAudio=1")
        expect(wssURL?.absoluteString.contains("threadId=t-123") == true, "threadId 正确透传")
        expect(wssURL?.absoluteString.contains("botId=b-456") == true, "botId 正确透传")
        expect(wssURL.map { LunaGeminiLiveURLBuilder.isSecureWebSocketDestination($0) } == true, "wss 公网地址允许携带 Bearer")

        let localWS = LunaGeminiLiveURLBuilder.makeWebSocketURL(baseURL: "http://127.0.0.1:3009")
        expect(localWS?.scheme == "ws", "http 转为 ws")
        expect(localWS.map { LunaGeminiLiveURLBuilder.isSecureWebSocketDestination($0) } == true, "127.0.0.1 本机 ws 允许")

        let insecurePublicWS = LunaGeminiLiveURLBuilder.makeWebSocketURL(baseURL: "http://public.example.com:3009")
        expect(insecurePublicWS.map { LunaGeminiLiveURLBuilder.isSecureWebSocketDestination($0) } == false, "公网明文 ws 拒绝携带 Bearer")

        expect(wssURL.map { LunaGeminiLiveURLBuilder.isSameOriginWithGateway(wsURL: $0, gatewayBaseURL: "https://example.com/") } == true, "https 网关与 wss 同源校验通过")
        expect(localWS.map { LunaGeminiLiveURLBuilder.isSameOriginWithGateway(wsURL: $0, gatewayBaseURL: "http://127.0.0.1:3009") } == true, "http 本机网关与 ws 同源校验通过")
        expect(wssURL.map { LunaGeminiLiveURLBuilder.isSameOriginWithGateway(wsURL: $0, gatewayBaseURL: "https://other.example.com") } == false, "跨域名拒绝携带 Bearer")
        expect(wssURL.map { LunaGeminiLiveURLBuilder.isSameOriginWithGateway(wsURL: $0, gatewayBaseURL: "https://example.com:8443") } == false, "跨端口拒绝携带 Bearer")
        if let downgraded = URL(string: "ws://example.com/api/ext/gemini-live/ws") {
            expect(LunaGeminiLiveURLBuilder.isSameOriginWithGateway(wsURL: downgraded, gatewayBaseURL: "https://example.com") == false, "https 降级 ws 拒绝携带 Bearer")
        }

        expect(LunaGeminiLiveURLBuilder.sanitizeModel("gemini-4-live; rm -rf /") == "gemini-4-liverm-rf", "模型名仅保留安全字符白名单")
        expect(LunaGeminiLiveURLBuilder.sanitizeModel("   ") == "gemini-4-live", "空模型名回落默认 gemini-4-live")

        print("▶ 2. 上行 JSON 消息构造")
        let startJSON = LunaGeminiLiveOutbound.sessionStartJSON(
            model: "gemini-4-live",
            voice: "Aoede",
            threadId: "t-1",
            botId: "b-1",
            binaryAudio: true,
            enableTools: true,
            writeSummary: true
        ) ?? ""
        expect(startJSON.contains("\"type\":\"session.start\""), "session.start 类型正确")
        expect(startJSON.contains("\"binaryAudio\":true"), "session.start binaryAudio=true")
        expect(startJSON.contains("\"writeSummary\":true"), "session.start writeSummary=true")
        expect(LunaGeminiLiveOutbound.audioStreamEndJSON() == #"{"type":"audio_stream_end"}"#, "audio_stream_end 帧格式精确")
        expect((LunaGeminiLiveOutbound.sessionEndJSON(writeSummary: true) ?? "").contains("\"type\":\"session.end\""), "session.end 帧格式精确")

        print("▶ 3. 下行事件解析与状态机（Phase 1 + Phase 2 全链路）")
        var state = LunaGeminiLiveSessionSnapshot()
        state.phase = .connecting

        // 3.1 session.ready
        let readyEvt = LunaGeminiLiveServerEvent.parse(text: """
        {"type":"session.ready","sessionId":"gl_1","model":"gemini-4-live","voice":"Aoede","binaryAudio":true,"resumed":false,"idleSleepSeconds":90,"tools":["dispatch_to_benben","get_team_status"]}
        """)
        expect(readyEvt != nil, "解析 session.ready")
        let readyEffects = LunaGeminiLiveReducer.apply(event: readyEvt!, to: &state)
        expect(state.phase == .listening, "session.ready 进入 listening")
        expect(state.idleSleepSeconds == 90, "idleSleepSeconds=90")
        expect(!readyEffects.shouldFlushPlaybackQueue, "session.ready 不清空队列")

        // 3.2 audio_chunk (JSON 兼容模式) + interrupted Barge-in
        let samplePCM = LunaPCM16Codec.encodeFloat32ToPCM16LE([0.0, 0.5, -0.5, 0.25])
        let audioEvt = LunaGeminiLiveServerEvent.parse(text: """
        {"type":"audio_chunk","data":"\(samplePCM.base64EncodedString())","mimeType":"audio/pcm;rate=24000"}
        """)
        let audioEffects = LunaGeminiLiveReducer.apply(event: audioEvt!, to: &state)
        expect(state.phase == .speaking, "收到下行音频进入 speaking")
        expect(audioEffects.decodedAudioPCM24k == samplePCM, "JSON audio_chunk Base64 解码一致")

        let intEvt = LunaGeminiLiveServerEvent.parse(text: #"{"type":"interrupted"}"#)!
        let intEffects = LunaGeminiLiveReducer.apply(event: intEvt, to: &state)
        expect(intEffects.shouldFlushPlaybackQueue, "收到 interrupted 必须立即触发清空播放队列")
        expect(state.phase == .listening, "打断后立刻切回 listening")

        // 3.3 双端实时转写（增量更新 + 终态）
        let t1 = LunaGeminiLiveServerEvent.parse(text: #"{"type":"transcript","role":"user","text":"帮我安排","final":false,"ts":1733552012000}"#)!
        let t2 = LunaGeminiLiveServerEvent.parse(text: #"{"type":"transcript","role":"user","text":"帮我安排一下代码审查","final":true,"ts":1733552012345}"#)!
        _ = LunaGeminiLiveReducer.apply(event: t1, to: &state)
        _ = LunaGeminiLiveReducer.apply(event: t2, to: &state)
        expect(state.transcripts.count == 1, "同角色未终态转写原地增量更新，不产生重复行")
        expect(state.transcripts.first?.text == "帮我安排一下代码审查", "转写终态文案完整")
        expect(state.transcripts.first?.isFinal == true, "转写标记 isFinal=true")

        // 3.4 异步工具胶囊（tool_call → dispatched → completed，不阻塞通话）
        let tc = LunaGeminiLiveServerEvent.parse(text: """
        {"type":"tool_call","callId":"call_001","name":"dispatch_to_benben","label":"正在派给主助手处理","status":"running","args":{"task":"代码审查"}}
        """)!
        _ = LunaGeminiLiveReducer.apply(event: tc, to: &state)
        expect(state.toolCapsules.count == 1 && state.toolCapsules[0].status == .running, "tool_call 创建 running 胶囊")
        expect(state.phase == .listening, "工具执行不阻塞通话状态")

        let tr1 = LunaGeminiLiveServerEvent.parse(text: """
        {"type":"tool_result","callId":"call_001","name":"dispatch_to_benben","status":"dispatched","summary":"已派发处理，完成后会自动播报","asyncPending":true,"threadId":"t-1"}
        """)!
        _ = LunaGeminiLiveReducer.apply(event: tr1, to: &state)
        expect(state.toolCapsules[0].status == .dispatched && state.toolCapsules[0].asyncPending, "tool_result 更新为 dispatched 异步态")

        let tr2 = LunaGeminiLiveServerEvent.parse(text: """
        {"type":"tool_result","callId":"call_001","name":"dispatch_to_benben","status":"completed","summary":"代码审查已完成","asyncPending":false}
        """)!
        _ = LunaGeminiLiveReducer.apply(event: tr2, to: &state)
        expect(state.toolCapsules[0].status == .completed && state.toolCapsules[0].displayText == "代码审查已完成", "异步完成后胶囊切为 completed")

        // 3.5 session.resuming / session.resumed 无感续接
        let resuming = LunaGeminiLiveServerEvent.parse(text: #"{"type":"session.resuming","reason":"go_away","attempt":1}"#)!
        _ = LunaGeminiLiveReducer.apply(event: resuming, to: &state)
        expect(state.phase == .reconnecting, "session.resuming 进入 reconnecting，不断开 WS")
        let resumed = LunaGeminiLiveServerEvent.parse(text: #"{"type":"session.resumed","attempt":1,"handle":"h_abc"}"#)!
        _ = LunaGeminiLiveReducer.apply(event: resumed, to: &state)
        expect(state.phase == .listening && state.resumptionHandle == "h_abc", "session.resumed 恢复 listening 并保存 handle")

        // 3.6 idle_warning 与 idle_sleep
        let warn = LunaGeminiLiveServerEvent.parse(text: #"{"type":"idle_warning","remainingSeconds":15,"message":"15 秒后将自动休眠"}"#)!
        _ = LunaGeminiLiveReducer.apply(event: warn, to: &state)
        expect(state.idleRemainingSeconds == 15 && state.idleWarningMessage != nil, "idle_warning 展示温和提示")

        let sleep = LunaGeminiLiveServerEvent.parse(text: #"{"type":"idle_sleep","reason":"silence_timeout","message":"已自动休眠并保存摘要"}"#)!
        let sleepEffects = LunaGeminiLiveReducer.apply(event: sleep, to: &state)
        expect(state.phase == .sleeping && sleepEffects.shouldStopAudioEngine, "idle_sleep 停止音频引擎并进入 sleeping")

        // 3.7 summary_saved 触发聊天流刷新
        let summary = LunaGeminiLiveServerEvent.parse(text: """
        {"type":"summary_saved","written":true,"threadId":"t-1","botId":"b-1","durationSeconds":128,"summary":"🎙️ 实时语音通话记录","dispatchedTasks":[{"task":"代码审查","status":"completed"}]}
        """)!
        let sumEffects = LunaGeminiLiveReducer.apply(event: summary, to: &state)
        expect(sumEffects.shouldRefreshChatThread, "summary_saved written=true 触发刷新聊天流")
        expect(state.summaryInfo?.durationSeconds == 128 && state.summaryInfo?.dispatchedTasks.count == 1, "摘要元数据解析准确")

        // 3.8 人话报错翻译（零英文错误码）
        let errEvt = LunaGeminiLiveServerEvent.parse(text: #"{"type":"error","code":"API_KEY_UNAVAILABLE","message":"raw","recoverable":false}"#)!
        let errEffects = LunaGeminiLiveReducer.apply(event: errEvt, to: &state)
        expect(errEffects.shouldStopAudioEngine, "不可恢复错误停止音频引擎")
        if case .failed(let msg) = state.phase {
            expect(!msg.contains("API_KEY_UNAVAILABLE") && !msg.contains("HTTP"), "报错文案为纯中文人话，零技术码")
        } else {
            expect(false, "不可恢复错误应进入 failed 状态")
        }

        print("▶ 4. PCM16LE 编解码与 RMS 电平精度")
        let (decoded, level) = LunaPCM16Codec.decodePCM16LEToFloat32(samplePCM)
        expect(decoded.count == 4, "PCM16LE 解码样本数准确")
        expect(abs(decoded[1] - 0.5) < 0.002 && abs(decoded[2] + 0.5) < 0.002, "PCM16LE 往返精度 < 0.2%")
        expect(level > 0.5 && level <= 1.0, "RMS 归一化电平处于合理区间")

        print("▶ 5. capabilities.geminiLive 解码与旧服务端优雅降级")
        struct CapAudio: Codable { let encoding: String?; let sampleRate: Int?; let channels: Int? }
        struct CapLive: Codable {
            let enabled: Bool
            let wsPath: String?
            let defaultModel: String?
            let audioInputFormat: CapAudio?
            let audioOutputFormat: CapAudio?
            let idleSleepSeconds: Int?
            let heartbeatIntervalSeconds: Int?
            init(from decoder: Decoder) throws {
                if let s = try? decoder.singleValueContainer(), let b = try? s.decode(Bool.self) {
                    self.enabled = b; self.wsPath = nil; self.defaultModel = nil
                    self.audioInputFormat = nil; self.audioOutputFormat = nil
                    self.idleSleepSeconds = nil; self.heartbeatIntervalSeconds = nil
                    return
                }
                let c = try decoder.container(keyedBy: CodingKeys.self)
                self.enabled = (try? c.decodeIfPresent(Bool.self, forKey: .enabled)) ?? false
                self.wsPath = try? c.decodeIfPresent(String.self, forKey: .wsPath)
                self.defaultModel = try? c.decodeIfPresent(String.self, forKey: .defaultModel)
                self.audioInputFormat = try? c.decodeIfPresent(CapAudio.self, forKey: .audioInputFormat)
                self.audioOutputFormat = try? c.decodeIfPresent(CapAudio.self, forKey: .audioOutputFormat)
                self.idleSleepSeconds = try? c.decodeIfPresent(Int.self, forKey: .idleSleepSeconds)
                self.heartbeatIntervalSeconds = try? c.decodeIfPresent(Int.self, forKey: .heartbeatIntervalSeconds)
            }
        }
        struct CapFlags: Codable { let geminiLive: CapLive? }
        struct CapEnvelope: Codable { let capabilities: CapFlags? }

        let fullCapJSON = """
        {"capabilities":{"geminiLive":{"enabled":true,"wsPath":"/api/ext/gemini-live/ws","defaultModel":"gemini-4-live","audioInputFormat":{"encoding":"pcm_s16le","sampleRate":16000,"channels":1},"audioOutputFormat":{"encoding":"pcm_s16le","sampleRate":24000,"channels":1},"idleSleepSeconds":90,"heartbeatIntervalSeconds":20}}}
        """
        let fullDecoded = try? JSONDecoder().decode(CapEnvelope.self, from: Data(fullCapJSON.utf8))
        expect(fullDecoded?.capabilities?.geminiLive?.enabled == true, "完整 capabilities.geminiLive.enabled=true")
        expect(fullDecoded?.capabilities?.geminiLive?.defaultModel == "gemini-4-live", "完整 capabilities.geminiLive.defaultModel=gemini-4-live")
        expect(fullDecoded?.capabilities?.geminiLive?.audioInputFormat?.sampleRate == 16000, "上行采样率 16000")
        expect(fullDecoded?.capabilities?.geminiLive?.audioOutputFormat?.sampleRate == 24000, "下行采样率 24000")

        let legacyCapJSON = #"{"capabilities":{"coreChat":true}}"#
        let legacyDecoded = try? JSONDecoder().decode(CapEnvelope.self, from: Data(legacyCapJSON.utf8))
        expect(legacyDecoded?.capabilities?.geminiLive == nil, "旧服务端缺省 geminiLive 字段时解码为 nil（自动隐藏入口）")

        let boolCapJSON = #"{"capabilities":{"geminiLive":false}}"#
        let boolDecoded = try? JSONDecoder().decode(CapEnvelope.self, from: Data(boolCapJSON.utf8))
        expect(boolDecoded?.capabilities?.geminiLive?.enabled == false, "布尔简写 false 兼容解码")

        print("▶ 6. 双通道路由择优（网关代理优先，本机 Keychain 密钥直连兜底）")
        expect(
            LunaGeminiLiveRouteResolver.resolve(serverSupportsGateway: true, gatewayBaseURL: "https://demo.example.com", hasDirectGoogleKey: true) == .gatewayProxy,
            "网关与直连同时就绪时优先走网关代理（支持工具派活与摘要回写）"
        )
        expect(
            LunaGeminiLiveRouteResolver.resolve(serverSupportsGateway: false, gatewayBaseURL: "https://demo.example.com", hasDirectGoogleKey: true) == .directGoogleAPI,
            "无网关扩展但有本机密钥时自动切 Google Live API 直连"
        )
        expect(
            LunaGeminiLiveRouteResolver.resolve(serverSupportsGateway: true, gatewayBaseURL: "", hasDirectGoogleKey: true) == .directGoogleAPI,
            "网关地址为空但有本机密钥时兜底直连"
        )
        expect(
            LunaGeminiLiveRouteResolver.resolve(serverSupportsGateway: false, gatewayBaseURL: "", hasDirectGoogleKey: false) == .unavailable,
            "两者均未配置时返回 unavailable 并引导一键填密钥"
        )

        print("▶ 7. Google Live API 官方直连协议编解码（v1beta BidiGenerateContent）")
        let directReq = LunaGoogleLiveDirectProtocol.makeWebSocketRequest(apiKey: "test-key-placeholder")
        expect(directReq?.url?.scheme == "wss", "直连协议强制 wss 加密通道")
        expect(directReq?.url?.host == "generativelanguage.googleapis.com", "直连目标域名准确")
        expect(directReq?.value(forHTTPHeaderField: "x-goog-api-key") == "test-key-placeholder", "密钥走 x-goog-api-key 请求头")
        expect(directReq?.url?.query == nil, "密钥绝不拼进 URL Query")
        expect(LunaGoogleLiveDirectProtocol.makeWebSocketRequest(apiKey: "   ") == nil, "空白密钥拒绝建连")

        let setupText = LunaGoogleLiveDirectProtocol.setupJSON(botDisplayName: "小助手") ?? ""
        expect(setupText.contains("models/gemini-2.5-flash-native-audio-preview-12-2025"), "setup 首帧携带标准 models/ 路径")
        expect(setupText.contains("AUDIO"), "setup 首帧启用 AUDIO 模态")
        expect(setupText.contains("inputAudioTranscription") && setupText.contains("outputAudioTranscription"), "setup 首帧开启双端实时字幕")

        let realtimeText = LunaGoogleLiveDirectProtocol.realtimeAudioJSON(pcm16kData: samplePCM) ?? ""
        expect(realtimeText.contains("realtimeInput") && realtimeText.contains("audio/pcm;rate=16000"), "realtimeInput 上行 16kHz PCM 帧格式正确")
        expect(LunaGoogleLiveDirectProtocol.audioStreamEndJSON() == #"{"realtimeInput":{"audioStreamEnd":true}}"#, "直连静音结束帧格式精确")

        let directReadyEvts = LunaGoogleLiveDirectProtocol.parseServerEvents(from: Data(#"{"setupComplete":{}}"#.utf8))
        expect(directReadyEvts.count == 1, "解析 setupComplete")
        var directState = LunaGeminiLiveSessionSnapshot()
        directState.activeMode = .directGoogleAPI
        if let first = directReadyEvts.first {
            _ = LunaGeminiLiveReducer.apply(event: first, to: &directState)
        }
        expect(directState.phase == .listening && directState.binaryAudio == false, "直连 setupComplete 进入 listening 且使用 JSON 音频通道")

        let directSampleB64 = samplePCM.base64EncodedString()
        let directTurnJSON = """
        {"serverContent":{"inputTranscription":{"text":"你好"},"outputTranscription":{"text":"我在听"},"modelTurn":{"parts":[{"inlineData":{"mimeType":"audio/pcm;rate=24000","data":"\(directSampleB64)"}}]}}}
        """
        let directTurnEvts = LunaGoogleLiveDirectProtocol.parseServerEvents(from: Data(directTurnJSON.utf8))
        var gotPCM = false
        for e in directTurnEvts {
            let fx = LunaGeminiLiveReducer.apply(event: e, to: &directState)
            if fx.decodedAudioPCM24k == samplePCM { gotPCM = true }
        }
        expect(gotPCM, "直连 serverContent 下行 24kHz PCM 解码准确")
        expect(directState.transcripts.count == 2, "直连双端字幕均已写入状态机")

        let directInterruptEvts = LunaGoogleLiveDirectProtocol.parseServerEvents(from: Data(#"{"serverContent":{"interrupted":true}}"#.utf8))
        var flushedOnInterrupt = false
        for e in directInterruptEvts {
            let fx = LunaGeminiLiveReducer.apply(event: e, to: &directState)
            if fx.shouldFlushPlaybackQueue { flushedOnInterrupt = true }
        }
        expect(flushedOnInterrupt && directState.phase == .listening, "直连 interrupted 立即清空播放队列并回到 listening")

        let directAuthErrEvts = LunaGoogleLiveDirectProtocol.parseServerEvents(from: Data(#"{"error":{"code":401,"status":"UNAUTHENTICATED","message":"API key not valid"}}"#.utf8))
        var stoppedOnAuthErr = false
        for e in directAuthErrEvts {
            let fx = LunaGeminiLiveReducer.apply(event: e, to: &directState)
            if fx.shouldStopAudioEngine { stoppedOnAuthErr = true }
        }
        expect(stoppedOnAuthErr, "直连 401 鉴权失败立即停止音频引擎，绝不降级")
        if case .failed(let msg) = directState.phase {
            expect(!msg.contains("401") && !msg.contains("UNAUTHENTICATED") && !msg.contains("API"), "直连鉴权失败报错为纯中文人话，零技术码")
        } else {
            expect(false, "直连鉴权失败应进入 failed 状态")
        }

        print("\n=== Gemini Live 回归测试完成：\(passed) 通过，\(failed) 失败 ===")
        if failed > 0 { exit(1) }
    }
}
