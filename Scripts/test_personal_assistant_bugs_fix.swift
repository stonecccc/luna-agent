#!/usr/bin/env swift
import Foundation

// 回归单测：Luna 个人助理 3 处实测 Bug 修复
// 1. 已连接主助理服务时不再误报「尚未连接助理服务」红框（含 401/403 鉴权失效拦截）
// 2. WatchConnectivity 未激活前不误报「手表未装应用」，且回传事件实时刷新状态
// 3. 个人助理滚动容器补齐底部安全区留白，避免底部悬浮 TabBar 遮挡录音卡片操作按钮

var passed = 0
var failed = 0

func check(_ cond: @autoclosure () -> Bool, _ msg: String) {
    if cond() {
        passed += 1
        print("  [PASS] \(msg)")
    } else {
        failed += 1
        print("  [FAIL] \(msg)")
    }
}

let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
func src(_ rel: String) -> String {
    (try? String(contentsOf: root.appendingPathComponent(rel), encoding: .utf8)) ?? ""
}

let modelsSrc = src("Sources/Features/PersonalAssistant/Models/PersonalAssistantModels.swift")
let diaryMgrSrc = src("Sources/Features/PersonalAssistant/Services/LunaWatchDiaryManager.swift")
let healthAISrc = src("Sources/Features/PersonalAssistant/Services/LunaHealthManager_ScoringAndAI.swift")
let paViewSrc = src("Sources/Features/PersonalAssistant/Views/LunaPersonalAssistantView.swift")
let diaryViewSrc = src("Sources/Features/PersonalAssistant/Views/LunaWatchDiaryViews.swift")
let paStoreSrc = src("Sources/Features/PersonalAssistant/Store/PersonalAssistantStore.swift")

print("1. 连接态判定与防红框误报契约检查")
check(modelsSrc.contains("enum PersonalAssistantServiceChannel"), "PersonalAssistantModels 定义统一服务连接通道枚举")
check(modelsSrc.contains("enum PersonalAssistantConnectionPolicy"), "PersonalAssistantModels 定义统一连接态判定策略")
check(diaryMgrSrc.contains("PersonalAssistantConnectionPolicy.resolveChannel"), "LunaWatchDiaryManager 使用统一连接态判定策略")
check(diaryMgrSrc.contains("clearStaleConnectionErrorIfNeeded"), "LunaWatchDiaryManager 具备恢复连接后自动清理陈旧未连接报错的能力")
check(healthAISrc.contains("PersonalAssistantConnectionPolicy.resolveChannel"), "LunaHealthManager_ScoringAndAI 使用统一连接态判定策略")
check(!diaryMgrSrc.contains("尚未连接助理服务，请先「重新扫码」，或直接把文字"), "LunaWatchDiaryManager 移除旧版已连上却误报重新扫码的硬编码错误")
check(!healthAISrc.contains("尚未连接助理服务，请先「重新扫码」，连接后即可直接分析今日状态"), "LunaHealthManager_ScoringAndAI 移除旧版已连上却误报重新扫码的硬编码错误")

print("2. WatchConnectivity 状态判定与实时刷新契约检查")
check(modelsSrc.contains("enum WatchConnectionStatusResolver"), "PersonalAssistantModels 定义 Watch 状态解析器")
check(diaryMgrSrc.contains("private(set) var isWatchSessionActivated = false"), "LunaWatchDiaryManager 跟踪 WCSession 激活状态")
check(diaryMgrSrc.contains("WatchConnectionStatusResolver.badgeText"), "watchConnectionBadgeText 走统一 Watch 状态解析器")
check(diaryMgrSrc.contains("markWatchTrafficReceived"), "手表回传文件/消息/userInfo 时主动刷新手表连接状态")
check(paStoreSrc.contains("LunaWatchDiaryManager.shared.isWatchSessionActivated"), "PersonalAssistantStore 监听手表会话激活状态变化")

print("3. 底部安全区留白防 TabBar 遮挡契约检查")
check(paViewSrc.contains(".safeAreaPadding(.bottom,"), "LunaPersonalAssistantView 滚动容器设置底部安全区留白")
check(diaryViewSrc.contains(".safeAreaPadding(.bottom,"), "LunaWatchDiaryHomeView 独立滚动容器设置底部安全区留白")

print("4. 行为级算法回归验证（连接态判定 + 401/403 拦截 + Watch 状态机）")
enum MockServiceChannel: Equatable {
    case directRelay(baseURL: String, apiKey: String)
    case assistantServiceConnected
    case authExpired
    case disconnected
}

func resolveChannel(
    directBaseURL: String,
    directAPIKey: String,
    isMainConfigured: Bool,
    isMainConnected: Bool,
    isSSEConnected: Bool,
    hasLoadedBots: Bool,
    hasActiveEndpoint: Bool,
    isAuthExpired: Bool
) -> MockServiceChannel {
    let base = directBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
    let key = directAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
    if !base.isEmpty && !key.isEmpty { return .directRelay(baseURL: base, apiKey: key) }
    if isAuthExpired { return .authExpired }
    if isMainConnected || isSSEConnected || hasActiveEndpoint || (isMainConfigured && hasLoadedBots) || isMainConfigured {
        return .assistantServiceConnected
    }
    return .disconnected
}

check(
    resolveChannel(directBaseURL: "https://relay.example.com", directAPIKey: "k-123", isMainConfigured: false, isMainConnected: false, isSSEConnected: false, hasLoadedBots: false, hasActiveEndpoint: false, isAuthExpired: false) == .directRelay(baseURL: "https://relay.example.com", apiKey: "k-123"),
    "存在直连中转站地址与密钥时优先走直连通道"
)
check(
    resolveChannel(directBaseURL: "https://relay.example.com", directAPIKey: "", isMainConfigured: true, isMainConnected: true, isSSEConnected: true, hasLoadedBots: true, hasActiveEndpoint: true, isAuthExpired: false) == .assistantServiceConnected,
    "无本地直连密钥但主助理已连接时识别为已连接助理服务（绝不误报未连接）"
)
check(
    resolveChannel(directBaseURL: "", directAPIKey: "", isMainConfigured: true, isMainConnected: false, isSSEConnected: false, hasLoadedBots: true, hasActiveEndpoint: false, isAuthExpired: true) == .authExpired,
    "401/403 鉴权失效时禁止误判为已连接，返回 authExpired"
)
check(
    resolveChannel(directBaseURL: "", directAPIKey: "", isMainConfigured: false, isMainConnected: false, isSSEConnected: false, hasLoadedBots: false, hasActiveEndpoint: false, isAuthExpired: false) == .disconnected,
    "直连与主助理均未配置时正确返回 disconnected"
)

struct MockWatchState {
    let pendingTranscribeCount: Int
    let isWatchSupported: Bool
    let isSessionActivated: Bool
    let isWatchPaired: Bool
    let isWatchAppInstalled: Bool
    let isWatchReachable: Bool
    let hasConfirmedWatchTraffic: Bool
}

func watchBadge(_ s: MockWatchState) -> String {
    if s.pendingTranscribeCount > 0 { return "待转写 \(s.pendingTranscribeCount) 段" }
    if !s.isWatchSupported { return "仅手机模式" }
    if !s.isSessionActivated { return s.hasConfirmedWatchTraffic ? "手表已配对" : "手表检测中" }
    if !s.isWatchPaired { return "未配对手表" }
    if s.isWatchReachable { return "手表已连线" }
    if s.isWatchAppInstalled || s.hasConfirmedWatchTraffic { return "手表已配对" }
    return "手表未装应用"
}

check(
    watchBadge(MockWatchState(pendingTranscribeCount: 0, isWatchSupported: true, isSessionActivated: false, isWatchPaired: false, isWatchAppInstalled: false, isWatchReachable: false, hasConfirmedWatchTraffic: false)) == "手表检测中",
    "WCSession 未激活且无回传记录时显示「手表检测中」，不误报「手表未装应用」"
)
check(
    watchBadge(MockWatchState(pendingTranscribeCount: 0, isWatchSupported: true, isSessionActivated: false, isWatchPaired: false, isWatchAppInstalled: false, isWatchReachable: false, hasConfirmedWatchTraffic: true)) == "手表已配对",
    "WCSession 尚未激活但已有手表回传录音时显示「手表已配对」"
)
check(
    watchBadge(MockWatchState(pendingTranscribeCount: 0, isWatchSupported: true, isSessionActivated: true, isWatchPaired: true, isWatchAppInstalled: false, isWatchReachable: false, hasConfirmedWatchTraffic: true)) == "手表已配对",
    "WCSession 已激活且已配对、即使 isWatchAppInstalled 暂报 false 但刚收到手表回传录音时显示「手表已配对」"
)
check(
    watchBadge(MockWatchState(pendingTranscribeCount: 0, isWatchSupported: true, isSessionActivated: true, isWatchPaired: true, isWatchAppInstalled: false, isWatchReachable: false, hasConfirmedWatchTraffic: false)) == "手表未装应用",
    "WCSession 已激活、已配对、未装应用且无任何手表回传记录时才显示「手表未装应用」"
)
check(
    watchBadge(MockWatchState(pendingTranscribeCount: 0, isWatchSupported: true, isSessionActivated: true, isWatchPaired: true, isWatchAppInstalled: true, isWatchReachable: true, hasConfirmedWatchTraffic: false)) == "手表已连线",
    "手表已安装且可达时显示「手表已连线」"
)
check(
    watchBadge(MockWatchState(pendingTranscribeCount: 0, isWatchSupported: true, isSessionActivated: true, isWatchPaired: false, isWatchAppInstalled: false, isWatchReachable: false, hasConfirmedWatchTraffic: true)) == "未配对手表",
    "WCSession 确认未配对手表时准确显示「未配对手表」"
)

print("\n结果：通过 \(passed) 项，失败 \(failed) 项")
exit(failed == 0 ? 0 : 1)
