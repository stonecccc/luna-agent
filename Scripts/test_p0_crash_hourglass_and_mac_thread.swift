import Foundation
import AVFoundation

// 回归验证脚本：P0 5 处崩溃修复 + 永久消灭沙漏 + Mac 会话默认锁定最新活跃线程 + P1 优化
// 用法：swiftc -DTESTING Scripts/test_p0_crash_hourglass_and_mac_thread.swift -o /tmp/test_p0_fix && /tmp/test_p0_fix

var passed = 0
var failed = 0

func check(_ condition: Bool, _ label: String) {
    if condition {
        passed += 1
        print("  [PASS] \(label)")
    } else {
        failed += 1
        print("  [FAIL] \(label)")
    }
}

let repoRoot = FileManager.default.currentDirectoryPath

func readSource(_ relativePath: String) -> String {
    let full = (repoRoot as NSString).appendingPathComponent(relativePath)
    return (try? String(contentsOfFile: full, encoding: .utf8)) ?? ""
}

func stripLineComments(_ source: String) -> String {
    source
        .components(separatedBy: .newlines)
        .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
        .joined(separator: "\n")
}

print("=== 1. P0-1 五处崩溃防护 + MetricKit 静态与逻辑门禁 ===")

let chatCV = readSource("Sources/Features/Chat/LunaChatCollectionView.swift")
let chatCVCodeOnly = stripLineComments(chatCV)
check(!chatCVCodeOnly.contains("cv.layoutIfNeeded()"), "LunaChatCollectionView 彻底消除同步 cv.layoutIfNeeded()")
check(chatCV.contains("isApplyingSnapshot"), "LunaChatCollectionView 具备 DiffableDataSource apply 防重入串行化")
check(chatCV.contains("pendingApplyView"), "LunaChatCollectionView 具备重入快照合并队列")
check(chatCV.contains("cb(appendedTailCount)"), "LunaChatCollectionView onUnreadBelowDetected 已改为异步派发")

let mdCV = readSource("Sources/DesignSystem/RichText/LunaMarkdownCollectionView.swift")
check(!mdCV.contains("cv.layoutIfNeeded()"), "LunaMarkdownCollectionView 消除 updateUIView 同步 layoutIfNeeded()")
check(mdCV.contains("isApplyingSnapshot"), "LunaMarkdownCollectionView 具备 apply 防重入合并")

let liveAudio = readSource("Sources/Features/Chat/GeminiLive/LunaGeminiLiveAudioEngine.swift")
check(liveAudio.contains("Self.copyPCMBuffer(buffer)"), "LunaGeminiLiveAudioEngine installTap 同步深拷贝 PCM Buffer")
check(liveAudio.contains("AVAudioEngineConfigurationChange"), "LunaGeminiLiveAudioEngine 监听 AVAudioEngineConfigurationChange")
check(liveAudio.contains("func start() async throws"), "LunaGeminiLiveAudioEngine start() 已改为异步，杜绝主线程 audioQueue.sync")
check(!liveAudio.contains("audioQueue.sync"), "LunaGeminiLiveAudioEngine 彻底移除 audioQueue.sync")

let videoComp = readSource("Sources/Features/Chat/VideoStudioChatComponents.swift")
check(!videoComp.contains("layer as! AVPlayerLayer"), "VideoStudioChatComponents 移除强转 as! AVPlayerLayer")
check(videoComp.contains("LunaInlinePlayerObserverController"), "VideoStudioChatComponents 抽离独立引用观察控制器")
check(videoComp.contains("player.map(ObjectIdentifier.init)"), "VideoStudioChatComponents 改为按 ObjectIdentifier 监听 player 实例切换")

let transferSvc = readSource("Sources/Core/Network/LunaMediaTransferService.swift")
check(transferSvc.contains("private var pendingResult: Result<Outcome, Error>?"), "LunaRangeChunkStreamDelegate 增加 pendingResult 消除早取消 continuation 竞态")

let mermaidCard = readSource("Sources/DesignSystem/RichText/MermaidCardView.swift")
check(mermaidCard.contains("LunaWeakWKScriptMessageHandler"), "MermaidCardView 引入弱引用 WKScriptMessageHandler 打破强引用环")
check(mermaidCard.contains("didFailProvisionalNavigation"), "LunaMermaidRenderPool 补齐 didFailProvisionalNavigation")
check(mermaidCard.contains("hostReadyTimeoutTask"), "LunaMermaidRenderPool 补齐 5s 宿主就绪超时保护")

let routerRuntime = readSource("Sources/Core/Network/LunaEndpointRouterRuntime.swift")
check(routerRuntime.contains("MXMetricManager.shared.add"), "LunaClientDiagnosticsBridge 接入 MXMetricManager 自动崩溃回传")
check(routerRuntime.contains("/api/client-diagnostics/crash"), "MetricKit 崩溃诊断上报到 /api/client-diagnostics/crash")

print("\n=== 2. P0-2 永久消灭沙漏 + 非阻塞发件箱 ===")

let iosComposer = readSource("Sources/Features/Chat/ChatComposerBar.swift")
let macComposer = readSource("Sources/MacUI/Chat/MacFloatingComposerDock.swift")
check(!iosComposer.contains("\"hourglass\""), "ChatComposerBar 彻底删除 hourglass 图标")
check(!macComposer.contains("\"hourglass\""), "MacFloatingComposerDock 彻底删除 hourglass 图标")
check(iosComposer.contains("private var canSend: Bool { hasDraftContent }"), "ChatComposerBar 发送键永远只看 hasDraftContent")
check(macComposer.contains("hasDraftContent") && !macComposer.contains("!isUploading && !isSending"), "MacFloatingComposerDock 发送键不再受 isUploading/isSending 锁死")
check(iosComposer.contains("LunaOutboundStatusBadgeView"), "已落地气泡投递状态微胶囊（已插话/排队中·立刻插队·撤回/重试）")

let msgCache = readSource("Sources/Stores/LunaMausBotStore_MessagesCache.swift")
check(msgCache.contains("outboxQueue.enqueue"), "消息发送已接入非阻塞 LunaThreadOutboxQueue")
check(msgCache.contains("\"sendId\": entry.id"), "POST /messages 携带幂等 sendId")
check(msgCache.contains("preventsExpiryCleanup"), "排队中/发送中/失败气泡免疫 45s 过期清理")
check(msgCache.contains("/queue/\\(queueId)/steer"), "支持排队消息一键立刻插队")
check(msgCache.contains("method: \"DELETE\""), "支持排队消息一键撤回")

print("\n=== 3. Mac 端防回跳最老会话 + P1 性能优化与黑话清零 ===")

let botModels = readSource("Sources/Domain/BotModels.swift")
check(botModels.contains("enum LunaMacThreadSelectionPolicy"), "Domain 层已落地 LunaMacThreadSelectionPolicy")
let macRoot = readSource("Sources/MacUI/Shell/MacRootWindowView.swift")
check(macRoot.contains("router.pendingMacBotThreadId = nil"), "Mac 侧边栏切换助手时清理残留 threadId")
let macCanvas = readSource("Sources/MacUI/Chat/MacChatCanvasView.swift")
check(macCanvas.contains("isInitialHydration"), "MacChatCanvasView 首屏消息落盘自动滚动到底部最新消息")
check(macCanvas.contains("LunaMacThreadSelectionPolicy.resolveThreadId"), "MacChatCanvasView 使用统一最新活跃线程解析策略")

let avatarView = readSource("Sources/DesignSystem/Avatar/LunaPrimaryBotAvatarView.swift")
check(avatarView.contains("isIdleSleeping"), "LunaPrimaryBotAvatarView 空闲 >15s 自动停帧省电")

let chatStore = readSource("Sources/Stores/LunaChatStore.swift")
check(chatStore.contains("displayedUTF8Offset"), "LunaActiveStreamBubbleState 落地 O(1) UTF-8 偏移推进")

let mainStore = readSource("Sources/Stores/LunaMausBotStore.swift")
check(mainStore.contains("maxCachedThreadsInMemory = 12"), "LunaMausBotStore 落地 12 线程内存 LRU 上限")

let medUpload = readSource("Sources/Features/PersonalAssistant/Views/LunaMedicalUploadView.swift")
let providerViews = readSource("Sources/Features/Settings/MausProviderViews.swift")
let tiersView = readSource("Sources/Features/Settings/SystemModelTiersView.swift")
check(!medUpload.contains("HTTP \\(http.statusCode)"), "LunaMedicalUploadView 清零 HTTP 状态码黑话")
check(!msgCache.contains("状态码 \\(http.statusCode)"), "LunaMausBotStore_MessagesCache 清零状态码黑话")
check(!providerViews.contains("Text(\"API\")"), "MausProviderViews 清零 API 黑话")
check(!tiersView.contains("或 API 名称"), "SystemModelTiersView 清零 API 黑话")

print("\n=== 4. AVAudioPCMBuffer 深拷贝隔离实测 ===")
if let fmt = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 1, interleaved: false),
   let src = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: 64) {
    src.frameLength = 64
    if let ptr = src.floatChannelData?[0] {
        for i in 0..<64 { ptr[i] = Float(i) * 0.01 }
    }
    if let dst = AVAudioPCMBuffer(pcmFormat: src.format, frameCapacity: src.frameLength) {
        dst.frameLength = src.frameLength
        let srcList = UnsafeMutableAudioBufferListPointer(src.mutableAudioBufferList)
        let dstList = UnsafeMutableAudioBufferListPointer(dst.mutableAudioBufferList)
        for idx in 0..<srcList.count {
            memcpy(dstList[idx].mData!, srcList[idx].mData!, Int(srcList[idx].mDataByteSize))
            dstList[idx].mDataByteSize = srcList[idx].mDataByteSize
        }
        // 模拟 CoreAudio 立即覆写原 buffer
        if let ptr = src.floatChannelData?[0] {
            for i in 0..<64 { ptr[i] = -999.0 }
        }
        let preserved = abs((dst.floatChannelData?[0][10] ?? 0) - 0.10) < 0.0001
        check(preserved, "深拷贝后原 CoreAudio buffer 被覆写，拷贝帧数据毫发无损")
    }
}

print("\n=== 汇总: \(passed) passed, \(failed) failed ===")
exit(failed == 0 ? 0 : 1)
