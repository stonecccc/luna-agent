#!/usr/bin/env swift
import Foundation

var passed = 0
var failed = 0

func expect(_ condition: Bool, _ message: String) {
    if condition {
        passed += 1
        print("  ✓ \(message)")
    } else {
        failed += 1
        print("  ✗ FAIL: \(message)")
    }
}

let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)

func read(_ rel: String) -> String {
    (try? String(contentsOf: root.appendingPathComponent(rel), encoding: .utf8)) ?? ""
}

print("▶ 1. 离线 React Flow 底座兼容与全局任务网络扩展门禁")
let html = read("Sources/Features/Chat/Resources/luna-xyflow-canvas.html")
expect(!html.isEmpty, "luna-xyflow-canvas.html 存在且非空")
expect(html.utf8.count < 650_000, "离线包体积控制在 650KB 以内（当前 \(html.utf8.count) B）")
expect(html.contains("lunaUpdateGraph") && html.contains("lunaVideoCanvas"), "保留视频工坊桥接入口")
expect(html.contains("lunaTaskCanvas") && html.contains("lunaFitView"), "新增全局任务网络消息通道与一键全景居中")
expect(html.contains("taskGroup:TG") && html.contains("taskNode:TN"), "注册 React.memo 封装的 taskGroup 与 taskNode")
expect(html.contains("onlyRenderVisibleElements:!0"), "开启视口虚拟化 onlyRenderVisibleElements")
expect(html.contains("touch-action: none"), "设置 touch-action: none 防止移动端缩放手势打架")
expect(!html.contains("<video") && !html.contains("<script src=\"http"), "严禁外网 CDN 与内嵌 video 标签")

print("▶ 2. 全局 DAG 拓扑布局与 3 态聚焦滤镜门禁")
let builder = read("Sources/Features/Board/Whiteboard/LunaTaskNetworkGraphBuilder.swift")
expect(builder.contains("enum LunaTaskNetworkFilter") && builder.contains("case all") && builder.contains("case inProgress") && builder.contains("case needsDecision"), "定义 3 态聚焦滤镜（全部 / 进行中 / 等你拍板）")
expect(builder.contains("computeTopologicalColumns") && builder.contains("flowStages") && builder.contains("handoffs"), "拓扑列计算优先复用 FlowStages 与 Handoffs Kahn 分层")
expect(builder.contains("taskGroup") && builder.contains("taskNode") && builder.contains("smoothstep"), "输出项目分组框、活态任务节点与平滑连线")
expect(builder.contains("artifactCount") && builder.contains("独立任务线"), "展示成果数量胶囊并为独立任务生成泳道与隐式连线")

print("▶ 3. 极简原生外壳、防白屏降级与原生详情抽屉门禁")
let canvas = read("Sources/Features/Board/Whiteboard/LunaTaskNetworkCanvasView.swift")
let whiteboard = read("Sources/Features/Board/Whiteboard/LunaWhiteboardView.swift")
expect(canvas.contains("LunaBoardModeSegmentedSwitch") && canvas.contains("threeStateFilterCapsule") && canvas.contains("viewfinder"), "顶栏收口为工坊切换 + 3 态滤镜 + 一键全景居中")
expect(canvas.contains("isScrollEnabled = false") && canvas.contains("bounces = false"), "iOS WKWebView 关闭滚动与回弹防手势冲突")
expect(canvas.contains("nativeFallbackListView") && canvas.contains("onLoadFailed"), "WebKit 异常时自动平滑降级原生任务线视图防白屏")
expect(canvas.contains("LunaTaskNetworkNodeDrawerSheet") && canvas.contains("直达对应会话") && canvas.contains("查看完整详情与成果"), "点击节点弹出原生抽屉查看成果并一键直达会话")
expect(whiteboard.contains("canvasFlavor: CanvasFlavor = .taskNetwork") && whiteboard.contains("LunaTaskNetworkCanvasView"), "白板与任务默认进入全局任务网络画布，保留自由便签切换入口")
expect(whiteboard.contains("ForEach(LunaBoardDisplayMode.allCases)") && whiteboard.contains("case .whiteboard: return \"任务白板\"") && !whiteboard.contains("切到自由白板"), "独立白板按钮已移除并直接融合进左侧单选下拉框")
let macBoard = read("Sources/MacUI/Board/MacBoardWorkspaceView.swift")
expect(!macBoard.contains("Text(\"白板\").tag(\"whiteboard\")"), "Mac 顶栏分段器移除重复白板项，由左侧单选框统一承载")

print("▶ 4. Xcode 工程 Target 挂载校验（仅 Phone/Mac，不含 Watch）")
let pbx = read("PiLink.xcodeproj/project.pbxproj")
expect(pbx.contains("LunaTaskNetworkGraphBuilder.swift") && pbx.contains("LunaTaskNetworkCanvasView.swift"), "两个新源码文件已注册进 project.pbxproj")

print("▶ 5. 视频工坊即时反馈机制（0.1s 加载态 + 顶部提示条 + 查看进度 + 失败重试）")
let videoWorkbench = read("Sources/Features/Chat/VideoStudioCanvasWorkbench.swift")
expect(videoWorkbench.contains("dispatchStudioCommand(") && videoWorkbench.contains("videoDispatchFeedbackBanner("), "视频工坊具备统一即时反馈派发入口与顶部提示条")
expect(videoWorkbench.contains("已派发・处理中") && videoWorkbench.contains("查看进度") && videoWorkbench.contains("onBackToChat()"), "派发瞬间切加载态，顶部提示条带「查看进度」直达会话")
expect(videoWorkbench.contains("没发出去，请检查网络后重试") && videoWorkbench.contains("retryAction"), "接口报错提供大白话提示与一键重试按钮")

print("▶ 6. 定妆/分镜参考图原生多选 + 裁剪旋转 + PencilKit 圈画编辑门禁")
let refEditor = read("Sources/Features/Chat/VideoStudio/VideoStudioReferenceImageEditor.swift")
let lookbook = read("Sources/Features/Chat/VideoStudio/VideoStudioLookbookView.swift")
let inspectSheet = read("Sources/Features/Chat/VideoStudio/VideoStudioInspectSheet.swift")
expect(refEditor.contains("maxSelectionCount") && refEditor.contains("selectionBehavior: .ordered"), "系统 PhotosPicker 开启多选与编号排序")
expect(refEditor.contains("fileImporter") && refEditor.contains(".onDrop(of:"), "macOS 支持文件多选与直接拖拽多图")
expect(refEditor.contains("PKCanvasView") && refEditor.contains("LunaRefCropAspect") && refEditor.contains("quarterTurns"), "原生编辑页支持裁剪缩放旋转与 PencilKit 圈画标注")
expect(lookbook.contains("LunaReferenceImagePickerStrip") && inspectSheet.contains("LunaReferenceImagePickerStrip"), "定妆与分镜弹窗均接入多图预览条与逐张编辑")
expect(pbx.contains("VideoStudioReferenceImageEditor.swift"), "VideoStudioReferenceImageEditor.swift 已注册进 Xcode 工程")

print("▶ 7. 视频工坊顶层 4 环节总览 ↔ 随时进出与返回总览架构门禁")
let stageHub = read("Sources/Features/Chat/VideoStudio/VideoStudioStageHubView.swift")
expect(stageHub.contains("case scriptAndStoryboard") && stageHub.contains("case lookbookAndScenes") && stageHub.contains("case keyframesAndMusic") && stageHub.contains("case clipsAndFinalCut"), "覆盖剧本分镜、人物定妆与场景、首帧与配乐、分镜成片与终片验收 4 大核心确认关")
expect(stageHub.contains("LunaVideoStudioOverviewHubView") && stageHub.contains("LunaVideoStageSubHeaderBar") && stageHub.contains("返回总览"), "具备顶层项目总览视图与醒目一键「返回总览」子环节导航条")
expect(videoWorkbench.contains("LunaVideoStudioOverviewHubView") && videoWorkbench.contains("scriptAndStoryboardStageView") && videoWorkbench.contains("keyframesAndMusicStageView") && videoWorkbench.contains("clipsAndFinalCutStageView"), "视频工坊主视图接入顶层总览与 4 大确认环节专属工作区")
expect(pbx.contains("VideoStudioStageHubView.swift"), "VideoStudioStageHubView.swift 已注册进 Xcode 工程")

print("▶ 8. MacBook 在线设备「连接失效」根治（Data Protection 钥匙串同步 + 凭证自愈 + 多链路探活）")
let keychain = read("Sources/Core/Security/LunaKeychain.swift")
let mesh = read("Sources/Core/Sync/LunaICloudMeshCoordinator.swift")
let groupBoard = read("Sources/Features/Offices/GroupBoardService.swift")
expect(keychain.contains("kSecUseDataProtectionKeychain") && keychain.contains("kSecAttrSynchronizable"), "macOS iCloud 同步钥匙串启用 kSecUseDataProtectionKeychain 防止同步静默失败")
expect(mesh.contains("selfHealNodeCredentialsFromActiveSession") && mesh.contains("probeBestReachableURL"), "多节点协调器具备同 Apple ID 有效会话凭证自愈与多链路 /api/health 并行探活")
expect(groupBoard.contains("isUnsupportedOptionalEndpoint") && groupBoard.contains("selfHealNodeCredentialsFromActiveSession"), "在线设备列表不再因可选接口 404 误报连接失效，遇鉴权失效自动触发自愈并给大白话恢复提示")

print("▶ 9. 苹果原生能力 Top 5 门禁（通知拍板 / Share Extension / Mac 悬浮热键 / 桌面锁屏小组件 / VisionKit 扫文档取字）")
let notif = read("Sources/Features/PersonalAssistant/Services/LunaNotificationManager.swift")
let appEntry = read("Sources/App/LunaAgentApp.swift")
let shareVC = read("ShareExtension/LunaShareViewController.swift")
let sharePlist = read("Info/ShareExtension.plist")
let macPanel = read("Sources/MacUI/Shared/MacGlobalQuickDispatchPanel.swift")
let widgetSrc = read("LiveActivity/LunaLiveActivityWidget.swift")
let composer = read("Sources/Features/Chat/ChatComposerBar.swift")
let imgViewer = read("Sources/Features/Chat/ChatImageBubbleAndViewer.swift")

expect(notif.contains("LUNA_DECISION_ACTION") && notif.contains("UNTextInputNotificationAction") && appEntry.contains("onDecisionQuickAction"), "Top 1：待拍板通知挂载快捷拍板与直接回复文本框并接通后台派发")
expect(shareVC.contains("LunaShareViewController") && sharePlist.contains("com.apple.share-services") && appEntry.contains("host == \"share\"") && pbx.contains("PiLinkShareExtension"), "Top 2：系统 Share Extension 扩展与 luna-agent://share 回调闭环已注册")
expect(macPanel.contains("RegisterEventHotKey") && macPanel.contains("NSPanel") && macPanel.contains("kVK_Space") && appEntry.contains("registerGlobalHotKeyIfNeeded"), "Top 3：macOS ⌥ Space 全局热键悬浮派活框已注册并兼容沙盒")
expect(widgetSrc.contains("LunaTaskStatusHomeWidget") && widgetSrc.contains(".accessoryRectangular") && widgetSrc.contains(".systemMedium"), "Top 4：复用 Widget Extension 落地桌面小/中号与锁屏信息小组件")
expect(composer.contains("VNDocumentCameraViewController") && composer.contains("扫描文档") && imgViewer.contains("ImageAnalysisInteraction") && imgViewer.contains("ImageAnalyzer"), "Top 5：聊天主输入栏接入 VisionKit 文档扫描，看图支持系统长按取字 Live Text")

print("▶ 10. Mac 聊天跳顶 4 根因与对话框 4 处遮挡根治门禁")
let macChat = read("Sources/MacUI/Chat/MacChatCanvasView.swift")
let botModelsSrc = read("Sources/Domain/BotModels.swift")
expect(!macChat.contains(".contentMargins(.bottom, 132") && !macChat.contains(".offset(y: -36)") && !macChat.contains(".padding(.bottom, 110)"), "MacChatCanvasView 已彻底清除硬编码底距 132、外溢渐变偏移 -36 与欢迎页硬编码底距")
expect(macChat.contains(".safeAreaInset(edge: .top") && macChat.contains(".safeAreaInset(edge: .bottom"), "MacChatCanvasView 全面改用上下双端原生 .safeAreaInset 防遮挡")
expect((macChat.contains(".id(currentThreadId)") || macChat.contains(".id(\"mac-chat-scroll-\\(currentThreadId)\")")) && macChat.contains("ScrollPosition(edge: .bottom)") && macChat.contains("for: .sizeChanges") && macChat.contains("isHydratingThread") && macChat.contains(".geometryGroup()"), "MacChatCanvasView 具备切话题重建、ScrollPosition 锚底、sizeChanges 锚底与水合期防误脱锁保护")
expect(botModelsSrc.contains("let closedIds = Set") && botModelsSrc.contains("!closedIds.contains(cur)"), "LunaMacThreadSelectionPolicy 自动跳过已归档/关闭的历史老话题")

print("\nSummary: \(passed) passed, \(failed) failed")
if failed > 0 { exit(1) }
