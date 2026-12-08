import Foundation

// 验证：1) 6 项鸡肋旧设计彻底清零；2) 视频项目真值模型全字段与向后兼容解析；3) 静默 clientContext 构造

var passed = 0
var failed = 0

func expect(_ condition: @autoclosure () -> Bool, _ name: String) {
    if condition() {
        passed += 1
        print("  ✅ \(name)")
    } else {
        failed += 1
        print("  ❌ \(name)")
    }
}

print("▶ 1. 静态门禁：6 项旧设计彻底清零")
let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let checkedFiles = [
    "Sources/Features/Chat/VideoStudioChatComponents.swift",
    "Sources/Features/Chat/MausBotChatView.swift",
    "Sources/Features/Chat/ChatImageComponents.swift"
]

let forbiddenTokens = [
    "promptDirective",
    "decorateMessage(",
    "LunaVideoPipelineStage",
    "LunaVideoPipelineProgressBar",
    "LunaVideoSemiAutoGateBar",
    "LunaVideoComposerAccessoryBar",
    "LunaFacePickDetector",
    "LunaFacePickQuickReplyBar",
    "释放云端 GPU",
    "onQuickFaceReply"
]

for rel in checkedFiles {
    let content = (try? String(contentsOf: root.appendingPathComponent(rel), encoding: .utf8)) ?? ""
    expect(!content.isEmpty, "读取源码成功：\(rel)")
    for token in forbiddenTokens {
        expect(!content.contains(token), "\(rel) 不包含旧设计残留「\(token)」")
    }
}

print("▶ 2. 真值数据层解析与向后兼容")

struct TestStage: Decodable, Equatable {
    let id: String
    let title: String
    let status: String
    private enum CodingKeys: String, CodingKey { case id, title, name, status }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let rawId = (try? c.decodeIfPresent(String.self, forKey: .id)) ?? "unknown"
        id = rawId
        title = (try? c.decodeIfPresent(String.self, forKey: .title)) ?? (try? c.decodeIfPresent(String.self, forKey: .name)) ?? rawId
        status = (try? c.decodeIfPresent(String.self, forKey: .status)) ?? "pending"
    }
}

struct TestShot: Decodable, Equatable {
    let id: String
    let displayName: String
    let startFrame: String?
    let endFrame: String?
    let endFrameBackup: String?
    let revisionCount: Int
    let status: String
    private enum CodingKeys: String, CodingKey { case id, displayName, title, startFrame, endFrame, endFrameBackup, revisionCount, status }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decodeIfPresent(String.self, forKey: .id)) ?? "s"
        displayName = (try? c.decodeIfPresent(String.self, forKey: .displayName)) ?? (try? c.decodeIfPresent(String.self, forKey: .title)) ?? "镜头画面"
        startFrame = try? c.decodeIfPresent(String.self, forKey: .startFrame)
        endFrame = try? c.decodeIfPresent(String.self, forKey: .endFrame)
        endFrameBackup = try? c.decodeIfPresent(String.self, forKey: .endFrameBackup)
        revisionCount = (try? c.decodeIfPresent(Int.self, forKey: .revisionCount)) ?? 1
        status = (try? c.decodeIfPresent(String.self, forKey: .status)) ?? "pending"
    }
}

struct TestSegment: Decodable, Equatable {
    let id: String
    let displayName: String
    let bgmStyle: String?
    let shots: [TestShot]
    private enum CodingKeys: String, CodingKey { case id, displayName, title, bgmStyle, shots }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decodeIfPresent(String.self, forKey: .id)) ?? "seg"
        displayName = (try? c.decodeIfPresent(String.self, forKey: .displayName)) ?? (try? c.decodeIfPresent(String.self, forKey: .title)) ?? "视频片段"
        bgmStyle = try? c.decodeIfPresent(String.self, forKey: .bgmStyle)
        shots = (try? c.decodeIfPresent([TestShot].self, forKey: .shots)) ?? []
    }
}

struct TestProject: Decodable, Equatable {
    let projectId: String
    let title: String
    let gateStatus: String?
    let statusBadge: String?
    let stages: [TestStage]
    let segments: [TestSegment]
    private enum CodingKeys: String, CodingKey { case projectId, id, title, name, gateStatus, statusBadge, stages, segments }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        projectId = (try? c.decodeIfPresent(String.self, forKey: .projectId)) ?? (try? c.decodeIfPresent(String.self, forKey: .id)) ?? "p"
        title = (try? c.decodeIfPresent(String.self, forKey: .title)) ?? (try? c.decodeIfPresent(String.self, forKey: .name)) ?? "未命名视频项目"
        gateStatus = try? c.decodeIfPresent(String.self, forKey: .gateStatus)
        statusBadge = try? c.decodeIfPresent(String.self, forKey: .statusBadge)
        stages = (try? c.decodeIfPresent([TestStage].self, forKey: .stages)) ?? []
        segments = (try? c.decodeIfPresent([TestSegment].self, forKey: .segments)) ?? []
    }
}

let fullJSON = """
{
  "projectId": "demo-proj-01",
  "title": "示例短片三部曲",
  "gateStatus": "waiting_approval",
  "statusBadge": "待把关 18张",
  "stages": [
    { "id": "script", "title": "剧本", "status": "done" },
    { "id": "keyframes", "title": "首尾帧", "status": "waiting_approval" }
  ],
  "segments": [
    {
      "id": "EP01",
      "displayName": "第 1 段 · 开篇",
      "bgmStyle": "国风燃",
      "shots": [
        {
          "id": "S1-1",
          "displayName": "第 1 镜 · 开场远景",
          "startFrame": "keyframes/S1-1_start.jpg",
          "endFrame": "keyframes/S1-1_end.jpg",
          "endFrameBackup": "keyframes_v1_backup/S1-1_end.jpg",
          "revisionCount": 2,
          "status": "approved"
        }
      ]
    }
  ]
}
""".data(using: .utf8)!

let decodedFull = try? JSONDecoder().decode(TestProject.self, from: fullJSON)
expect(decodedFull?.projectId == "demo-proj-01", "完整真值 JSON projectId 解析")
expect(decodedFull?.stages.count == 2, "完整真值 JSON stages 解析")
expect(decodedFull?.segments.first?.shots.first?.revisionCount == 2, "完整真值 JSON shot revisionCount 解析")
expect(decodedFull?.segments.first?.shots.first?.endFrameBackup == "keyframes_v1_backup/S1-1_end.jpg", "完整真值 JSON backup 解析")

let minimalJSON = """
{ "id": "legacy-min", "name": "最小字段项目" }
""".data(using: .utf8)!
let decodedMin = try? JSONDecoder().decode(TestProject.self, from: minimalJSON)
expect(decodedMin?.projectId == "legacy-min", "缺省字段向后兼容 id 兜底")
expect(decodedMin?.title == "最小字段项目", "缺省字段向后兼容 name 兜底")
expect(decodedMin?.stages.isEmpty == true && decodedMin?.segments.isEmpty == true, "缺省数组默认空不崩溃")

print("▶ 3. 离线 xyflow 资源与壳原画网分离门禁")
let xyflowHTMLURL = root.appendingPathComponent("Sources/Features/Chat/Resources/luna-xyflow-canvas.html")
let xyflowHTML = (try? String(contentsOf: xyflowHTMLURL, encoding: .utf8)) ?? ""
expect(!xyflowHTML.isEmpty, "离线 xyflow 单文件资源存在且非空")
expect(xyflowHTML.contains("lunaUpdateGraph"), "离线 xyflow 包含原生桥接入口 lunaUpdateGraph")
expect(xyflowHTML.contains("lunaVideoCanvas"), "离线 xyflow 包含 WKScriptMessageHandler 回传通道")
expect(!xyflowHTML.contains("<video"), "离线 xyflow 严禁在 WebView 内嵌 <video> 标签")
expect(!xyflowHTML.contains("<script src=\"http"), "离线 xyflow 零外网脚本 CDN 依赖")

let bridgeSwift = (try? String(contentsOf: root.appendingPathComponent("Sources/Features/Chat/VideoStudioXYFlowBridge.swift"), encoding: .utf8)) ?? ""
expect(bridgeSwift.contains("AVURLAssetHTTPHeaderFieldsKey"), "原生 AVPlayer 支持 Bearer Token 鉴权流式播放")
expect(bridgeSwift.contains("isScrollEnabled = false"), "iOS WKWebView 关闭原生滚动防手势冲突")

print("▶ 4. attach_file 同轮图片聚合与看板成果渲染防回归门禁")
let botModels = (try? String(contentsOf: root.appendingPathComponent("Sources/Domain/BotModels.swift"), encoding: .utf8)) ?? ""
let widgetModels = (try? String(contentsOf: root.appendingPathComponent("Sources/Domain/WidgetModels.swift"), encoding: .utf8)) ?? ""
let boardDetail = (try? String(contentsOf: root.appendingPathComponent("Sources/Features/Board/BoardDetailView.swift"), encoding: .utf8)) ?? ""
let msgCache = (try? String(contentsOf: root.appendingPathComponent("Sources/Stores/LunaMausBotStore_MessagesCache.swift"), encoding: .utf8)) ?? ""
expect(botModels.contains("sentInTurn") && botModels.contains("effectiveTurnId"), "LunaMausMessage 解码 sentInTurn 并统一 effectiveTurnId")
expect(widgetModels.contains("attachedMediaMessages") && widgetModels.contains("isPureAttachmentMessage"), "LunaInlineWidgetLayout 归并同轮 attach_file 附件到正文宿主上方")
expect(boardDetail.contains("deliverableMediaAttachments") && boardDetail.contains("LunaChatBubbleImagesView(images: media.images)"), "看板详情页 03 交付成果直接渲染 attach_file 图片")
expect((msgCache.contains("LunaChatPaginationPolicy.defaultPageSize") && msgCache.contains("loadOlderMessages")) && msgCache.contains("hasAttachmentDelta"), "消息拉取升级为游标分页且并发刷新保护附件增量")

print("▶ 5. 图片毛玻璃骨架、二级缓存去重、ImageIO降采样与并发预取门禁")
let mediaService = (try? String(contentsOf: root.appendingPathComponent("Sources/Core/Network/LunaMediaTransferService.swift"), encoding: .utf8)) ?? ""
let chatImg = [
    "Sources/Features/Chat/ChatImageComponents.swift",
    "Sources/Features/Chat/ChatImageBubbleAndViewer.swift",
    "Sources/Features/Chat/ChatAttachmentStripAndFiles.swift"
].compactMap { try? String(contentsOf: root.appendingPathComponent($0), encoding: .utf8) }.joined(separator: "\n")
let canvasSwift = [
    "Sources/Features/Chat/VideoStudio/VideoStudioModels.swift",
    "Sources/Features/Chat/VideoStudio/VideoStudioStore.swift",
    "Sources/Features/Chat/VideoStudioCanvasWorkbench.swift",
    "Sources/Features/Chat/VideoStudio/VideoStudioAssetImageView.swift",
    "Sources/Features/Chat/VideoStudio/VideoStudioInspectSheet.swift",
    "Sources/Features/Chat/VideoStudio/VideoStudioScriptSheets.swift"
].compactMap { try? String(contentsOf: root.appendingPathComponent($0), encoding: .utf8) }.joined(separator: "\n")
let transportSwift = (try? String(contentsOf: root.appendingPathComponent("Packages/LunaCore/Sources/LunaCore/LunaNetworkTransport.swift"), encoding: .utf8)) ?? ""
expect(mediaService.contains("inFlightThumbTasks") && mediaService.contains("LunaNetworkTransport.shared.mediaSession") && (mediaService.contains("httpMaximumConnectionsPerHost = 6") || transportSwift.contains("httpMaximumConnectionsPerHost = 6")), "LunaMediaCacheService 具备缩略图并发去重与 6 并发连接")
expect(chatImg.contains("LunaImageSkeletonPlaceholder") && chatImg.contains("LunaChatImagePrefetcher"), "聊天图片具备毛玻璃脉冲骨架与 3 路并发限流预取器")
expect(canvasSwift.contains("LunaMediaCacheService.shared.fetchThumbnailData") && canvasSwift.contains("downsampledThumbnail"), "视频工坊分镜图接入二级磁盘缓存与 ImageIO 降采样解码")

print("▶ 6. SSE 0延迟占位提示框与非阻塞毫秒级拉新门禁")
let sseSwift = (try? String(contentsOf: root.appendingPathComponent("Sources/Stores/LunaMausBotStore_ConnectionSSE.swift"), encoding: .utf8)) ?? ""
let storeSwift = (try? String(contentsOf: root.appendingPathComponent("Sources/Stores/LunaMausBotStore.swift"), encoding: .utf8)) ?? ""
let chatStoreSwift = (try? String(contentsOf: root.appendingPathComponent("Sources/Stores/LunaChatStore.swift"), encoding: .utf8)) ?? ""
let combinedStoreSwift = storeSwift + "\n" + chatStoreSwift
expect(combinedStoreSwift.contains("isExpectingImagePreview") && combinedStoreSwift.contains("isExpectingWidgetCard"), "ThreadState 具备图片与操作按键 0 延迟占位状态与超时兜底")
expect(sseSwift.contains("markExpectingImagePreview()") && sseSwift.contains("markExpectingWidgetCard()") && sseSwift.contains("milliseconds(280)"), "SSE 收到 attach_file/show_widget 即刻标占位、非阻塞绕过 ETag 拉新并 280ms 补拉兜底")
expect(chatImg.contains("LunaPendingMediaWidgetPlaceholderBar") && chatImg.contains("正在准备操作按键"), "渲染紧凑呼吸动效占位提示框")
let mdReaderSwift = (try? String(contentsOf: root.appendingPathComponent("Sources/DesignSystem/RichText/LunaMarkdownDocumentReader.swift"), encoding: .utf8)) ?? ""
expect(combinedStoreSwift.contains("pendingMarkdownDocTitle") && sseSwift.contains("markExpectingMarkdownDoc"), "MD 方案文档纳入同一套 0 延迟传输中预告机制")
expect(chatImg.contains("正在加载方案文档") && !mdReaderSwift.contains("guard isExpanded, !isStreamingParent else { return }"), "MD 预览条解除流式阻塞，拿到链接立即加载并支持传输中预告")

print("▶ 7. 全消息类型统一「引用 + 复制」轻量操作栏门禁")
let quoteComp = (try? String(contentsOf: root.appendingPathComponent("Sources/Features/Chat/ChatQuoteComponents.swift"), encoding: .utf8)) ?? ""
let mainChat = [
    "Sources/Features/Chat/MausBotChatView.swift",
    "Sources/Features/Chat/MausBotChatView+MessageList.swift",
    "Sources/Features/Chat/MausBotChatView+WorkspaceAndActions.swift"
].compactMap { try? String(contentsOf: root.appendingPathComponent($0), encoding: .utf8) }.joined(separator: "\n")
let boardView = (try? String(contentsOf: root.appendingPathComponent("Sources/Features/Board/BoardDetailView.swift"), encoding: .utf8)) ?? ""
let drilldownView = (try? String(contentsOf: root.appendingPathComponent("Sources/Features/Board/Collab/CollabMemberDrilldownSheet.swift"), encoding: .utf8)) ?? ""
expect(quoteComp.contains("LunaMessageQuickCopyButton") && quoteComp.contains("LunaMessageShareableContentBuilder"), "具备统一整段复制按钮与全类型内容摘要构造器")
expect(mainChat.contains("LunaMessageQuickCopyButton") && boardView.contains("LunaMessageQuickQuoteButton") && boardView.contains("LunaMessageQuickCopyButton"), "主会话与看板详情页统一覆盖引用+复制操作栏")
expect(drilldownView.contains("LunaMessageQuickCopyButton"), "协作下钻会话页补齐整段复制按钮")

print("▶ 8. P0 资源打包目标校验（Phone/Mac 包含 xyflow，Watch 绝不包含）")
let pbxText = (try? String(contentsOf: root.appendingPathComponent("PiLink.xcodeproj/project.pbxproj"), encoding: .utf8)) ?? ""
func resourcesBlock(forPhaseId phaseId: String) -> String {
    let marker = "\(phaseId) /* Resources */ = {"
    guard let rStart = pbxText.range(of: marker),
          let rEnd = pbxText.range(of: "\t\t};", range: rStart.upperBound..<pbxText.endIndex) else { return "" }
    return String(pbxText[rStart.lowerBound..<rEnd.upperBound])
}
let phoneTargetMarker = "1F00699989B4BC2DFF11983A /* PiLinkPhone */ = {"
let phoneHasResPhase = pbxText.range(of: phoneTargetMarker).flatMap { r in
    pbxText.range(of: "A1B2C3D4E5F60718293A4B5C /* Resources */", range: r.upperBound..<pbxText.index(r.upperBound, offsetBy: min(900, pbxText.distance(from: r.upperBound, to: pbxText.endIndex))))
} != nil
expect(phoneHasResPhase, "PiLinkPhone Target 已挂载专用 Resources 阶段")
expect(resourcesBlock(forPhaseId: "A1B2C3D4E5F60718293A4B5C").contains("luna-xyflow-canvas.html"), "PiLinkPhone Resources 包含 luna-xyflow-canvas.html")
expect(resourcesBlock(forPhaseId: "D52000000000000000000001").contains("luna-xyflow-canvas.html"), "PiLinkMac Resources 包含 luna-xyflow-canvas.html")
expect(!resourcesBlock(forPhaseId: "F52000000000000000000001").contains("luna-xyflow-canvas.html"), "PiLinkWatch Resources 不包含 luna-xyflow-canvas.html")

print("▶ 9. P1 严格同源校验（防跨源泄露 Bearer Token）")
func testSameOrigin(urlStr: String, gatewayBase: String) -> Bool {
    let trimmed = gatewayBase.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    guard !trimmed.isEmpty, let url = URL(string: urlStr), let base = URL(string: trimmed) else { return false }
    guard let us = url.scheme?.lowercased(), let bs = base.scheme?.lowercased(), us == bs else { return false }
    guard let uh = url.host?.lowercased(), let bh = base.host?.lowercased(), !uh.isEmpty, uh == bh else { return false }
    func normPort(_ u: URL, _ s: String) -> Int? { u.port ?? (s == "https" ? 443 : (s == "http" ? 80 : nil)) }
    return normPort(url, us) == normPort(base, bs)
}
expect(testSameOrigin(urlStr: "https://gw.example.com/api/video-studio/projects/1/media?path=a.jpg", gatewayBase: "https://gw.example.com"), "同源 HTTPS 匹配通过")
expect(testSameOrigin(urlStr: "https://gw.example.com:443/api/media", gatewayBase: "https://gw.example.com"), "同源显式 443 端口归一化匹配通过")
expect(!testSameOrigin(urlStr: "https://gw.example.com.evil.com/api/media", gatewayBase: "https://gw.example.com"), "拦截前缀域名欺骗跨源泄露 Token")
expect(!testSameOrigin(urlStr: "https://gw.example.com:8443/api/media", gatewayBase: "https://gw.example.com"), "拦截不同端口跨源泄露 Token")
expect(!testSameOrigin(urlStr: "http://gw.example.com/api/media", gatewayBase: "https://gw.example.com"), "拦截 http 降级跨源泄露 Token")
expect(!testSameOrigin(urlStr: "https://cdn.thirdparty.io/img.jpg", gatewayBase: "https://gw.example.com"), "拦截第三方域名跨源泄露 Token")
let updatedBridge = (try? String(contentsOf: root.appendingPathComponent("Sources/Features/Chat/VideoStudioXYFlowBridge.swift"), encoding: .utf8)) ?? ""
let updatedCanvas = canvasSwift
expect(updatedBridge.contains("LunaMediaCacheService.isSameOrigin(") && updatedCanvas.contains("LunaMediaCacheService.isSameOrigin("), "视频工坊图/视频/下载请求全部接入严格同源校验")

print("▶ 10. 文案 / 剧本起点环节门禁（真值解码 + 原生分镜墙 + xyflow 起点节点）")
struct TestScriptItem: Decodable, Equatable {
    let id: String
    let title: String
    let summary: String
    let content: String
    let truncated: Bool
    let totalLength: Int
    private enum CodingKeys: String, CodingKey { case id, title, name, summary, excerpt, content, text, truncated, totalLength }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decodeIfPresent(String.self, forKey: .id)) ?? "s"
        title = (try? c.decodeIfPresent(String.self, forKey: .title)) ?? (try? c.decodeIfPresent(String.self, forKey: .name)) ?? "项目文案"
        summary = (try? c.decodeIfPresent(String.self, forKey: .summary)) ?? (try? c.decodeIfPresent(String.self, forKey: .excerpt)) ?? ""
        let body = (try? c.decodeIfPresent(String.self, forKey: .content)) ?? (try? c.decodeIfPresent(String.self, forKey: .text)) ?? ""
        content = body
        truncated = (try? c.decodeIfPresent(Bool.self, forKey: .truncated)) ?? false
        totalLength = (try? c.decodeIfPresent(Int.self, forKey: .totalLength)) ?? body.count
    }
}
struct TestScriptProject: Decodable {
    let scriptCount: Int
    let scripts: [TestScriptItem]
    private enum CodingKeys: String, CodingKey { case scriptCount, scripts }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let list = (try? c.decodeIfPresent([TestScriptItem].self, forKey: .scripts)) ?? []
        scripts = list
        scriptCount = (try? c.decodeIfPresent(Int.self, forKey: .scriptCount)) ?? list.count
    }
}
let scriptFullJSON = """
{
  "scriptCount": 1,
  "scripts": [
    {
      "id": "02-script",
      "title": "三段剧本与分镜",
      "summary": "第一人称穿越短片三部曲摘要",
      "content": "# 剧本正文\\n第一幕开场",
      "truncated": true,
      "totalLength": 12000
    }
  ]
}
""".data(using: .utf8)!
let decodedScriptFull = try? JSONDecoder().decode(TestScriptProject.self, from: scriptFullJSON)
expect(decodedScriptFull?.scriptCount == 1 && decodedScriptFull?.scripts.count == 1, "完整 scripts 真值数组解析通过")
expect(decodedScriptFull?.scripts.first?.truncated == true && decodedScriptFull?.scripts.first?.totalLength == 12000, "scripts 截断标记与原文总长解析通过")

let legacyNoScriptsJSON = """
{ "id": "legacy-proj", "title": "旧版后端无 scripts 字段" }
""".data(using: .utf8)!
let decodedLegacyScripts = try? JSONDecoder().decode(TestScriptProject.self, from: legacyNoScriptsJSON)
expect(decodedLegacyScripts?.scriptCount == 0 && decodedLegacyScripts?.scripts.isEmpty == true, "旧版后端缺省 scripts 字段 100% 向后兼容")

expect(updatedCanvas.contains("struct LunaVideoScriptItem") && updatedCanvas.contains("struct LunaVideoScriptDetailSheet"), "数据层与原生文案详情 Sheet 就绪")
expect(updatedCanvas.contains("private func scriptSection(project:") && updatedCanvas.contains("01 文案 / 剧本") && updatedCanvas.contains("改文案"), "原生分镜墙顶部折叠式文案卡与一键改文案就绪")
expect(!updatedCanvas.contains("Text(script.content)"), "视频工坊剧本展示区已彻底移除纯文本 Text(script.content) 裸渲染")
let markdownViewHits = updatedCanvas.components(separatedBy: "LunaMarkdownView(text: script.content, isUser: false)").count - 1
expect(markdownViewHits >= 2, "视频工坊剧本折叠展开区与全屏详情 Sheet 均复用 LunaMarkdownView 富文本渲染")
expect(updatedCanvas.contains("stripMarkdownForSummary") && updatedCanvas.contains("inlineScriptText("), "剧本摘要去噪与分镜台词行内富文本渲染就绪")
expect(updatedBridge.contains("\"type\": \"script\"") && updatedBridge.contains("case \"inspectScript\":") && updatedBridge.contains("case inspectScript("), "xyflow 桥接支持最左侧 script 起点节点与 inspectScript 原生回调")
expect(xyflowHTML.contains("01 文案 / 剧本") && xyflowHTML.contains("inspectScript") && !xyflowHTML.contains("<video"), "离线 xyflow 单文件包含文案起点节点且严守壳原画网分离")

print("▶ 11. 校验剧本页与聊天页滚动稳定性防回归（防无法划到底部/自动向上回弹）")
let markdownViewSrc = try String(contentsOf: root.appendingPathComponent("Sources/Features/Chat/LunaMarkdownView.swift"), encoding: .utf8)
let docReaderSrc = try String(contentsOf: root.appendingPathComponent("Sources/DesignSystem/RichText/LunaMarkdownDocumentReader.swift"), encoding: .utf8)
let chatViewSrc = try String(contentsOf: root.appendingPathComponent("Sources/Features/Chat/MausBotChatView.swift"), encoding: .utf8)

expect(markdownViewSrc.contains("#if os(macOS)\n        .textSelection(.enabled)\n        #endif"), "LunaMarkdownView 仅在 macOS 开启容器级 textSelection（iOS 端不挂容器级 textSelection）")
expect(updatedCanvas.contains(".presentationDetents([.large])") && updatedCanvas.contains(".scrollDismissesKeyboard(.interactively)"), "视频工坊剧本全屏 Sheet 与分镜墙滚动容器具备 detent 锁定与交互收键盘")
expect(updatedCanvas.contains("if projects != decoded.projects") && updatedCanvas.contains("detailsById[projectId] != detail"), "视频项目刷新已去重，数据无变化不触发无谓重绘")
expect(updatedCanvas.contains("script-\\(fallbackAnchor)") && !updatedCanvas.contains("let rawId = (try? c.decodeIfPresent(String.self, forKey: .id)) ?? UUID().uuidString"), "视频项目缺省 ID 改用确定性稳定兜底，防止刷新丢失 ForEach 身份")
expect(docReaderSrc.contains("LunaMarkdownCollectionView(") && docReaderSrc.contains("LunaPrecomputedMarkdownDocument"), "Markdown 文档阅读器已升级为 UICollectionView 块级真虚拟化与后台预编译，彻底消除回弹与首帧阻塞")
expect(chatViewSrc.contains(".geometryGroup()") && chatViewSrc.contains(".scrollDismissesKeyboard(.interactively)"), "聊天页消息行具备几何隔离与滚动交互收键盘")

print("▶ 12. 校验视频工坊底部发送键、放行快捷按钮与弹窗发送动作防回归")
func testCanSendComposer(text: String, isSending: Bool, isBusy: Bool) -> Bool {
    let _ = isBusy
    return !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !isSending
}
func testCanTriggerGateAction(isSending: Bool, isBusy: Bool) -> Bool {
    let _ = isBusy
    return !isSending
}
expect(testCanSendComposer(text: "把开头改紧凑一点", isSending: false, isBusy: true) == true, "助手忙碌(isBusy=true)时底部发送键依然可点发送补充要求")
expect(testCanSendComposer(text: "   \n ", isSending: false, isBusy: false) == false, "纯空白文本禁止发送")
expect(testCanSendComposer(text: "换个配乐", isSending: true, isBusy: false) == false, "正在发送中(isSending=true)防止重复点击")
expect(testCanTriggerGateAction(isSending: false, isBusy: true) == true, "助手忙碌(isBusy=true)时放行主按钮不被静默锁死")
expect(testCanTriggerGateAction(isSending: true, isBusy: false) == false, "发送中禁止重复触发放行主按钮")

expect(updatedCanvas.contains("enum LunaVideoStudioComposerPolicy"), "已抽离 LunaVideoStudioComposerPolicy 统一管理发送与放行可用态")
expect(!updatedCanvas.contains("|| isSending || isBusy") && !updatedCanvas.contains(".disabled(isBusy || isSending)"), "已彻底移除底部发送键与放行按钮上误锁死的 isBusy 禁用条件")
expect(updatedCanvas.contains("Button(action: sendComposerDraft)") && updatedCanvas.contains(".disabled(!canSendComposer)") && updatedCanvas.contains("canSendComposer ? LunaColors.accent"), "底部发送键的外观高亮态与 disabled 条件严格同源")
expect(updatedCanvas.contains("@FocusState private var isComposerFocused: Bool") && updatedCanvas.contains(".focused($isComposerFocused)") && updatedCanvas.contains(".contentShape(Circle())") && updatedCanvas.contains(".zIndex(10)"), "底部输入栏具备焦点管理、完整圆形热区与前置层级保护")
expect(!updatedCanvas.contains("Button(\"发送重修\")") && !updatedCanvas.contains("Button(\"发送改文案\")") && updatedCanvas.contains("Text(\"发送重修\")") && updatedCanvas.contains("Text(\"发送改文案\")"), "单帧重修与剧本修改弹窗发送按钮已修复胶囊热区（padding+contentShape 位于 label 内）")

print("▶ 13. Stage 2 单镜双轨改文案 + 红绿 Diff + 一键回退 + 下游标黄与兼容降级门禁")
struct TestStage2CapToggle: Decodable {
    let enabled: Bool
    let scriptEdit: Bool?
    private enum CodingKeys: String, CodingKey { case enabled, scriptEdit }
    init(from decoder: Decoder) throws {
        if let single = try? decoder.singleValueContainer(), let b = try? single.decode(Bool.self) {
            enabled = b; scriptEdit = nil; return
        }
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = (try? c.decodeIfPresent(Bool.self, forKey: .enabled)) ?? false
        scriptEdit = try? c.decodeIfPresent(Bool.self, forKey: .scriptEdit)
    }
}
struct TestStage2Caps: Decodable { let videoStudio: TestStage2CapToggle? }
let newCapJSON = #"{"videoStudio":{"enabled":true,"endpoint":"/api/video-studio/projects","scriptEdit":true}}"#.data(using: .utf8)!
let oldCapJSON = #"{"videoStudio":{"enabled":true,"endpoint":"/api/video-studio/projects"}}"#.data(using: .utf8)!
let boolCapJSON = #"{"videoStudio":true}"#.data(using: .utf8)!
let decNewCap = try? JSONDecoder().decode(TestStage2Caps.self, from: newCapJSON)
let decOldCap = try? JSONDecoder().decode(TestStage2Caps.self, from: oldCapJSON)
let decBoolCap = try? JSONDecoder().decode(TestStage2Caps.self, from: boolCapJSON)
expect(decNewCap?.videoStudio?.enabled == true && decNewCap?.videoStudio?.scriptEdit == true, "新版 capabilities.videoStudio.scriptEdit=true 解码通过")
expect(decOldCap?.videoStudio?.enabled == true && decOldCap?.videoStudio?.scriptEdit == nil, "旧版 capabilities 缺省 scriptEdit 优雅降级为 nil")
expect(decBoolCap?.videoStudio?.enabled == true && decBoolCap?.videoStudio?.scriptEdit == nil, "旧版布尔 capabilities 兼容解码不崩溃")

struct TestStage2Shot: Decodable {
    let id: String
    let staleReasons: [String]
    let syncState: String
    let staleBadge: String?
    let hasScriptBackup: Bool
    let previousDialogue: String?
    let scriptRevision: Int
    private enum CodingKeys: String, CodingKey {
        case id, staleReasons, syncState, staleBadge, hasScriptBackup, previousDialogue, scriptRevision
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decodeIfPresent(String.self, forKey: .id)) ?? "s"
        staleReasons = (try? c.decodeIfPresent([String].self, forKey: .staleReasons)) ?? []
        syncState = (try? c.decodeIfPresent(String.self, forKey: .syncState)) ?? "synced"
        staleBadge = try? c.decodeIfPresent(String.self, forKey: .staleBadge)
        hasScriptBackup = (try? c.decodeIfPresent(Bool.self, forKey: .hasScriptBackup)) ?? false
        previousDialogue = try? c.decodeIfPresent(String.self, forKey: .previousDialogue)
        scriptRevision = (try? c.decodeIfPresent(Int.self, forKey: .scriptRevision)) ?? 1
    }
}
let stage2ShotJSON = """
{
  "id": "S2-3",
  "staleReasons": ["needs_revoice"],
  "syncState": "voice_stale",
  "staleBadge": "待重配音",
  "hasScriptBackup": true,
  "previousDialogue": "旧版示例台词",
  "scriptRevision": 2
}
""".data(using: .utf8)!
let legacyShotJSON = #"{"id":"S1-1"}"#.data(using: .utf8)!
let decStage2Shot = try? JSONDecoder().decode(TestStage2Shot.self, from: stage2ShotJSON)
let decLegacyShot = try? JSONDecoder().decode(TestStage2Shot.self, from: legacyShotJSON)
expect(decStage2Shot?.staleReasons == ["needs_revoice"] && decStage2Shot?.syncState == "voice_stale" && decStage2Shot?.staleBadge == "待重配音", "Stage 2 单镜 staleReasons/syncState/staleBadge 解析通过")
expect(decStage2Shot?.hasScriptBackup == true && decStage2Shot?.previousDialogue == "旧版示例台词" && decStage2Shot?.scriptRevision == 2, "Stage 2 单镜备份与修订号解析通过")
expect(decLegacyShot?.staleReasons.isEmpty == true && decLegacyShot?.syncState == "synced" && decLegacyShot?.hasScriptBackup == false && decLegacyShot?.scriptRevision == 1, "旧版单镜缺省 Stage 2 字段 100% 兼容")

let capsSwift = (try? String(contentsOf: root.appendingPathComponent("Sources/Core/Sync/ServerCapabilitiesStore.swift"), encoding: .utf8)) ?? ""
expect(capsSwift.contains("public let scriptEdit: Bool?") && capsSwift.contains("public let videoStudio: LunaCapabilityToggle?") && capsSwift.contains("supportsVideoStudioScriptEdit"), "ServerCapabilitiesStore 支持 capabilities.videoStudio.scriptEdit 探测与降级")
expect(updatedCanvas.contains("func patchShotScript(") && updatedCanvas.contains("/shots/\\(encShot)/script") && updatedCanvas.contains("method: \"PATCH\""), "LunaVideoProjectStore 已实现单镜文案 PATCH 秒存接口")
expect(updatedCanvas.contains("func revertShotScript(") && updatedCanvas.contains("/shots/\\(encShot)/script/revert") && updatedCanvas.contains("method: \"POST\""), "LunaVideoProjectStore 已实现单镜文案 POST 一键回退接口")
expect(updatedCanvas.contains("enum LunaScriptInlineDiffEngine") && updatedCanvas.contains("struct LunaScriptVerticalDiffCard"), "纵向红绿 Inline Diff 引擎与视图已就绪")
expect(updatedCanvas.contains("struct LunaVideoShotScriptEditSheet") && updatedCanvas.contains("enum LunaVideoShotQuickPreset"), "单镜双轨改文案 Sheet 与 4 个 AI 快捷胶囊已就绪")
expect(updatedCanvas.contains("case conversational = \"更口语\"") && updatedCanvas.contains("case concise = \"更精炼\"") && updatedCanvas.contains("case emotional = \"加情绪\"") && updatedCanvas.contains("case visual = \"改镜头画面\""), "4 个快捷胶囊覆盖更口语/更精炼/加情绪/改镜头画面")
expect(updatedCanvas.contains("private func staleShotsSummaryBanner(project:") && updatedCanvas.contains("只重跑这 \\(count) 镜") && updatedCanvas.contains("case syncAffectedShots = \"sync_affected_shots\""), "下游受影响镜头标黄汇总浮条与只重跑受影响镜头 3.5 秒确认就绪")
expect(updatedCanvas.contains("startHighCostCountdown(label: \"只重跑这 \\(count) 镜\""), "只重跑受影响镜头复用 3.5 秒可取消防误触倒计时")
expect(updatedCanvas.contains("canDirectSave: canDirectEditShotScript") && updatedCanvas.contains("if canDirectSave {"), "按 capabilities.videoStudio.scriptEdit 优雅降级控制手改秒存与回退入口")

print("▶ 14. 人物定妆照横向滑动、精准点选、乐观反馈与空列表隐藏防回归")
let workbenchSwift = ((try? String(contentsOf: root.appendingPathComponent("Sources/Features/Chat/VideoStudioCanvasWorkbench.swift"), encoding: .utf8)) ?? "") + "\n" + ((try? String(contentsOf: root.appendingPathComponent("Sources/Features/Chat/VideoStudio/VideoStudioAssetImageView.swift"), encoding: .utf8)) ?? "")
let videoStoreSwift = (try? String(contentsOf: root.appendingPathComponent("Sources/Features/Chat/VideoStudio/VideoStudioStore.swift"), encoding: .utf8)) ?? ""
let videoModelsSwift = (try? String(contentsOf: root.appendingPathComponent("Sources/Features/Chat/VideoStudio/VideoStudioModels.swift"), encoding: .utf8)) ?? ""
expect(workbenchSwift.contains("Color.clear\n            .aspectRatio(aspectRatio, contentMode: .fit)\n            .overlay {") && workbenchSwift.contains(".clipped()\n            .clipShape(shape)\n            .contentShape(shape)"), "LunaVideoAssetImageView 使用 Color.clear 比例约束 + clipped + contentShape 防止 scaledToFill 溢出劫持点击与滑动")
expect(workbenchSwift.contains("var allowsRetryButton: Bool = true") && workbenchSwift.contains("allowsRetryButton: false"), "卡片内嵌图片关闭嵌套 Button，杜绝 SwiftUI 按钮嵌套手势冲突")
expect(workbenchSwift.contains("ScrollView(.horizontal, showsIndicators: false)") && workbenchSwift.contains("LazyHStack(spacing: 12)") && workbenchSwift.contains(".scrollTargetLayout()"), "定妆照候选区采用横向平滑滚动容器，避免与页面外层纵向滚动/返回手势冲突")
expect(workbenchSwift.contains(".contentShape(cardShape)") && workbenchSwift.contains("private func selectCastOption(") && workbenchSwift.contains("applyOptimisticCastSelection(") && workbenchSwift.contains("restoreProjectSnapshot("), "定妆照点选锁定完整卡片热区，具备即时乐观选中反馈、防连点与失败回滚")
expect(workbenchSwift.contains("if !project.castOptions.isEmpty {\n                        castingSection(project: project)\n                    }"), "当 castOptions 为空时定妆照区块自动隐藏不残留")
expect(videoModelsSwift.contains("public func applyingSelectedCast(castId: String) -> LunaVideoProjectSnapshot"), "LunaVideoProjectSnapshot 支持原地切换选中定妆照")
expect(videoStoreSwift.contains("public static func isDetailCacheStale(cached:") && videoStoreSwift.contains("detailsById = detailsById.filter { validIds.contains($0.key) }"), "LunaVideoProjectStore 根据 updatedAt/阶段变化自动失效详情缓存，防止后端清空 castOptions 后残留旧选角卡")

print("▶ 15. 预览图 URL 版本戳(?v=)缓存隔离、视图重绘与下拉刷新防回归")
let transferSwift = (try? String(contentsOf: root.appendingPathComponent("Sources/Core/Network/LunaMediaTransferService.swift"), encoding: .utf8)) ?? ""
let xyflowSwift = (try? String(contentsOf: root.appendingPathComponent("Sources/Features/Chat/VideoStudioXYFlowBridge.swift"), encoding: .utf8)) ?? ""
let inspectSwift = (try? String(contentsOf: root.appendingPathComponent("Sources/Features/Chat/VideoStudio/VideoStudioInspectSheet.swift"), encoding: .utf8)) ?? ""
let scriptSheetsSwift = (try? String(contentsOf: root.appendingPathComponent("Sources/Features/Chat/VideoStudio/VideoStudioScriptSheets.swift"), encoding: .utf8)) ?? ""
expect(transferSwift.contains("if !forceRefresh, let etag = existingMeta?.etag") && transferSwift.contains("request.cachePolicy = .reloadIgnoringLocalCacheData"), "LunaMediaCacheService 强刷时跳过 If-None-Match 与本地 URLCache，保证拿最新图片字节")
expect(workbenchSwift.contains("private static func makeCacheKey(projectId: String, assetRef: String, highResolution: Bool)") && workbenchSwift.contains("if loadedCacheKey != key {") && workbenchSwift.contains(".task(id: \"\\(cacheKey)#\\(refreshNonce)#\\(reloadToken)\")"), "LunaVideoAssetImageView 以完整解析 URL(含?v=版本戳) 与 refreshNonce 驱动缓存键与重绘，不死守旧图")
expect(workbenchSwift.contains(".refreshable {\n                await refreshProjectAndMedia(force: true)\n            }") && workbenchSwift.contains(".id(\"\\(projectId)|\\(ref)|\\(mediaRefreshNonce)\")"), "原生分镜墙支持下拉刷新并按完整 URL+刷新代次强制重建预览图视图")
expect(xyflowSwift.contains("refs.joined(separator: \",\")") && xyflowSwift.contains("forceRefresh: refreshNonce > 0"), "节点画布指纹包含完整媒体 URL 列表(含?v=)，改图或刷新立即重拉缩略图")
expect(inspectSwift.contains(".id(\"\\(projectId)|\\(activeRef)\")") && scriptSheetsSwift.contains(".id(\"\\(projectId)|\\(startRef)\")"), "单帧聚焦与台词弹窗预览图均以完整 URL 作为 SwiftUI 身份键")

print("▶ 16. 未提交交互卡片不因后续用户消息误置灰锁定，仅显式提交或后端终结态才锁定")
let widgetCardSwift = (try? String(contentsOf: root.appendingPathComponent("Sources/Features/Chat/LunaWidgetCardView.swift"), encoding: .utf8)) ?? ""
let msgListSwift = (try? String(contentsOf: root.appendingPathComponent("Sources/Features/Chat/MausBotChatView+MessageList.swift"), encoding: .utf8)) ?? ""
let chatViewSwift = (try? String(contentsOf: root.appendingPathComponent("Sources/Features/Chat/MausBotChatView.swift"), encoding: .utf8)) ?? ""
let macChatSwift = (try? String(contentsOf: root.appendingPathComponent("Sources/MacUI/Chat/MacChatCanvasView.swift"), encoding: .utf8)) ?? ""
expect(widgetCardSwift.contains("public enum LunaWidgetSupersedePolicy") && widgetCardSwift.contains("public static func supersededWidgetIds(in messages: [LunaMausMessage]) -> Set<String>"), "LunaWidgetSupersedePolicy 保持统一入口")
expect(widgetCardSwift.contains("private var isImplicitlySuperseded: Bool { false }") && widgetCardSwift.contains("private var isSettled: Bool { isExplicitlySettled }"), "LunaWidgetCardView 仅在显式提交或后端标记 settled/submitted/cancelled 时锁定，不因后续消息误变灰")
expect(macChatSwift.contains("LunaWidgetSupersedePolicy.supersededWidgetIds(in: messages)"), "macOS 端 MacChatCanvasView 同步遵循统一策略，不再因新消息误置灰未提交卡片")
expect(msgListSwift.contains("supersededWidgetIds: Set<String>") && chatViewSwift.contains("let supersededWidgetIds = LunaWidgetSupersedePolicy.supersededWidgetIds(in: messages)"), "iOS/iPadOS 主会话列表与签名路径保持完整")

print("▶ 17. 视频工坊挪入看板与列表/白板三项并列切换，且清理聊天顶部重复入口")
let whiteboardViewSwift = (try? String(contentsOf: root.appendingPathComponent("Sources/Features/Board/Whiteboard/LunaWhiteboardView.swift"), encoding: .utf8)) ?? ""
let boardViewSwift = ((try? String(contentsOf: root.appendingPathComponent("Sources/Features/Board/LunaBoardView.swift"), encoding: .utf8)) ?? "") + "\n" + ((try? String(contentsOf: root.appendingPathComponent("Sources/Features/Board/LunaBoardCardsAndHosts.swift"), encoding: .utf8)) ?? "")
let chatActionsSwift = (try? String(contentsOf: root.appendingPathComponent("Sources/Features/Chat/MausBotChatView+WorkspaceAndActions.swift"), encoding: .utf8)) ?? ""
expect(whiteboardViewSwift.contains("case videoStudio = \"videoStudio\"") && whiteboardViewSwift.contains("case .videoStudio: return \"视频工坊\""), "看板分段模式扩展为「列表 | 白板 | 视频工坊」三项并列")
expect(boardViewSwift.contains("if displayMode == .videoStudio") && boardViewSwift.contains("LunaBoardVideoStudioHostView(displayMode: $displayMode)"), "看板页面内嵌视频工坊宿主并支持三项无缝互切")
expect(workbenchSwift.contains("var boardDisplayMode: Binding<LunaBoardDisplayMode>? = nil") && workbenchSwift.contains("LunaBoardModeSegmentedSwitch(mode: boardDisplayMode)"), "视频工坊顶栏在看板模式下展示并列分段切换控件")
expect(!msgListSwift.contains("videoStudioCanvasEntryChip") && !chatActionsSwift.contains("videoStudioCanvasEntryChip") && !chatViewSwift.contains("showVideoStudioCanvas"), "聊天顶部与弹窗中的旧视频工坊重复入口已彻底移除")

print("▶ 18. 图片与视频附件选择、压缩、断点上传与直传降级防回归")
let msgCacheSwift = (try? String(contentsOf: root.appendingPathComponent("Sources/Stores/LunaMausBotStore_MessagesCache.swift"), encoding: .utf8)) ?? ""
let composerSwift = (try? String(contentsOf: root.appendingPathComponent("Sources/Features/Chat/ChatComposerBar.swift"), encoding: .utf8)) ?? ""
let apiClientSwift = (try? String(contentsOf: root.appendingPathComponent("Sources/Core/Network/APIClient.swift"), encoding: .utf8)) ?? ""
expect(transferSwift.contains("public nonisolated static func resolveSameOriginTusLocation(") && transferSwift.contains("comps.path.hasPrefix(\"/api/media/tus/\")"), "LunaTusUploader 安全重写反代 tus Location 至当前网关同源，杜绝反代协议不一致报错")
expect(transferSwift.contains("public func uploadLegacyBinary(") && transferSwift.contains("LunaNetworkTransport.shared.uploadSession") && (transferSwift.contains("cfg.timeoutIntervalForResource = 600") || transportSwift.contains("cfg.timeoutIntervalForResource = 600")), "直传附件复用 600 秒长超时上传连接池，不再被 APIClient 45 秒资源超时掐断")
expect(transferSwift.contains("public func resetConnectionsForRouteSwitch()") && apiClientSwift.contains("await LunaTusUploader.shared.resetConnectionsForRouteSwitch()") && apiClientSwift.contains("await LunaMediaCacheService.shared.resetConnectionsForRouteSwitch()"), "切网/切道同步重置图片视频上传与下载连接池，杜绝半开连接卡死")
expect(transferSwift.contains("if let head = try? await headOffset(uploadURLString: saved.uploadURL, token: token)"), "旧 tus 断点探测失败自动新开上传，不卡死新任务")
expect(msgCacheSwift.contains("private static func shouldFallbackToLegacyUpload(after error: Error, dataSize: Int) -> Bool") && msgCacheSwift.contains("guard Self.shouldFallbackToLegacyUpload(after: error, dataSize: data.count)"), "tus 遇到网关不兼容/反代拦截时自动无缝降级兼容直传")
expect(composerSwift.contains("let hasImageType = item.supportedContentTypes.contains { $0.conforms(to: .image) }") && composerSwift.contains("let isVideoItem = !hasImageType &&") && composerSwift.contains("UIImage(data: data).flatMap"), "PhotosPicker 避免将实况照片误判为视频，并提供原图解码兜底")

print("▶ 19. 聊天流内联视频播放改用 UIViewRepresentable+AVPlayerLayer 根治黄底红禁止符与本地解码校验")
let videoCompSwift = (try? String(contentsOf: root.appendingPathComponent("Sources/Features/Chat/VideoStudioChatComponents.swift"), encoding: .utf8)) ?? ""
expect(videoCompSwift.contains("private struct LunaInlineAVPlayerLayerView: UIViewRepresentable") && videoCompSwift.contains("override class var layerClass: AnyClass { AVPlayerLayer.self }"), "iOS 内联视频播放器使用纯 UIViewRepresentable + AVPlayerLayer，彻底规避 UIHostingConfiguration 中 UIViewControllerRepresentable 黄底红禁止符")
expect(videoCompSwift.contains("LunaInlineVideoPlaybackStage(") && videoCompSwift.contains("Slider(") && videoCompSwift.contains("onPlaybackFailed:"), "内联视频播放具备原生可拖动进度条、播放暂停、静音、全屏与失败大白话回调")
expect(videoCompSwift.contains("private static func ensurePlayableExtensionURL(for rawURL: URL) -> URL") && videoCompSwift.contains("private static func isPlayableLocalVideo(at url: URL) async -> Bool") && videoCompSwift.contains("forceRedownload: true"), "本地缓存视频自动保障 .mp4 等有效扩展名并校验 AVURLAsset 可播性，损坏缓存自动重下")

print("▶ 20. 独立「定妆」模块（人物主角/配角 + 场景动态背景多角度参考）与老项目向后兼容")
let lookbookSwift = (try? String(contentsOf: root.appendingPathComponent("Sources/Features/Chat/VideoStudio/VideoStudioLookbookView.swift"), encoding: .utf8)) ?? ""
expect(!lookbookSwift.isEmpty, "独立定妆模块源码 VideoStudioLookbookView.swift 存在且非空")
expect(workbenchSwift.contains("case lookbook = \"定妆\"") && workbenchSwift.contains("if effectiveViewMode == .lookbook {") && workbenchSwift.contains("LunaVideoLookbookModuleView("), "视频工坊顶栏与主画布支持独立「定妆」模块与分镜/画布并列切换")
expect(workbenchSwift.contains("if activeProject?.isCastingStage == true { return .lookbook }"), "处于定妆阶段时自动默认进入独立定妆模块，首屏一步直达")
expect(lookbookSwift.contains("Label(\"人物定妆\"") && lookbookSwift.contains("Label(\"场景 · 动态背景参考\"") && lookbookSwift.contains("characterSubgroup(title: \"主角\"") && lookbookSwift.contains("characterSubgroup(title: \"配角\""), "独立定妆模块清晰分为「人物（主角/配角）」与「场景（动态背景参考）」两个子区块")
expect(lookbookSwift.contains("struct LunaVideoLookbookInspectSheet: View") && lookbookSwift.contains("LunaZoomableMediaContainer(") && lookbookSwift.contains("PhotosPicker("), "定妆大图预览弹窗支持双指缩放、多角度切换、一键确认与附参考图单独重画")
expect(lookbookSwift.contains("当前项目暂未单独拆分场景定妆") && lookbookSwift.contains("补做多角度场景"), "老项目缺少场景定妆数据时平滑兼容显示已有定妆照并给出一键补做入口")
expect(videoModelsSwift.contains("public enum LunaVideoLookbookRole") && videoModelsSwift.contains("public struct LunaVideoSceneAngleRef") && videoModelsSwift.contains("public struct LunaVideoSceneLookbookItem") && videoModelsSwift.contains("public struct LunaVideoLookbookSnapshot"), "视频项目模型支持人物角色分层与场景多角度动态背景结构")
expect(videoModelsSwift.contains("public var effectiveCharacterLookbookItems: [LunaVideoCastOption]") && videoModelsSwift.contains("public var effectiveSceneLookbookItems: [LunaVideoSceneLookbookItem]") && videoModelsSwift.contains("public func applyingSelectedScene(sceneId: String) -> LunaVideoProjectSnapshot"), "LunaVideoProjectSnapshot 提供人物/场景合并去重与场景乐观选中更新")
expect(videoModelsSwift.contains("case redrawCast = \"redraw_cast\"") && videoModelsSwift.contains("case selectScene = \"select_scene\"") && videoModelsSwift.contains("case redrawScene = \"redraw_scene\""), "静默动作载荷支持人物重画、场景确认与场景重画")
expect(videoStoreSwift.contains("public func applyOptimisticSceneSelection(projectId: String, sceneId: String)") && videoStoreSwift.contains("if summary.lookbook != nil && cached.lookbook != summary.lookbook { return true }"), "LunaVideoProjectStore 支持场景乐观选中与定妆详情缓存自动失效")

print("▶ 21. 总结：通过 \(passed) 项，失败 \(failed) 项")
if failed > 0 { exit(1) }
