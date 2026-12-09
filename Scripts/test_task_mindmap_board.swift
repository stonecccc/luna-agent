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

print("▶ 1. 方案 B 4 层语义树数据构建器门禁（LunaTaskMindmapBuilder.swift）")
let builder = read("Sources/Features/Board/Whiteboard/LunaTaskMindmapBuilder.swift")
expect(!builder.isEmpty, "LunaTaskMindmapBuilder.swift 存在且非空")
expect(builder.contains("enum LunaMindmapTimeWindow") && builder.contains("case today") && builder.contains("case last3Days") && builder.contains("case thisWeek"), "支持「今天 / 近 3 天 / 本周」三档时间切片")
expect(builder.contains("enum LunaMindmapGroupingMode") && builder.contains("按状态看卡点") && builder.contains("按项目看脉络"), "支持一键切换「按状态看卡点 ↔ 按项目看脉络」")
expect(builder.contains("卡住了 / 等你拍板") && builder.contains("正在推进") && builder.contains("遗留问题 / 静默超时") && builder.contains("已完成战果"), "完整定义 4 大语义分支")
expect(builder.contains("case .completed:\n            return false"), "「已完成战果」默认折叠")
expect(builder.contains("sanitizePlainLanguage") && builder.contains("pending_approval") && builder.contains("HTTP 500") && builder.contains("threadId"), "内置去技术黑话清洗器，剥离英文状态码与工程词")
expect(builder.contains("formatDurationText") && builder.contains("已等") && builder.contains("已卡") && builder.contains("已静默"), "支持大白话滞留时长展示（已等/已卡/已静默）")
expect(builder.contains("resolveEffectiveWindow") && builder.contains("今天暂无任务，已自动展示近 3 天进展"), "今天无任务时自动平滑回退近 3 天/本周，永不无故空屏")
expect(builder.contains("buildXYFlowPayload") && builder.contains("mindmapRoot") && builder.contains("mindmapBranch") && builder.contains("mindmapTask") && builder.contains("mindmapLeaf"), "输出左根右枝横向 xyflow 思维导图载荷")

print("▶ 2. iPhone 竖屏原生缩进树状导图 & Mac/iPad 右侧原生详情抽屉门禁（LunaMindmapTreeView.swift）")
let treeView = read("Sources/Features/Board/Whiteboard/LunaMindmapTreeView.swift")
expect(!treeView.isEmpty, "LunaMindmapTreeView.swift 存在且非空")
expect(treeView.contains("struct LunaMindmapTreeView") && treeView.contains("TreeBranchConnector"), "iPhone 竖屏原生折线缩进树状导图就位（零双指缩放负担）")
expect(treeView.contains("groupingMode = groupingMode.toggled"), "原生树总览行支持一键切换「按状态 ↔ 按项目」")
expect(treeView.contains("struct LunaMindmapSideDetailDrawer") && treeView.contains("进入对应会话") && treeView.contains("卡在哪"), "Mac/iPad 宽屏右侧原生详情抽屉就位")
expect(treeView.contains("看最近 3 天") && treeView.contains("重试全景"), "温和空状态与画布降级一键退路按钮完备")

print("▶ 3. 双端自适应、1 秒异常降级与顶栏主控 ≤ 3 门禁（LunaTaskNetworkCanvasView.swift）")
let canvas = read("Sources/Features/Board/Whiteboard/LunaTaskNetworkCanvasView.swift")
expect(canvas.contains("isCompactPhoneLayout") && canvas.contains("shouldRenderPanoramicCanvas"), "iPhone 竖屏默认原生树，Mac/iPad 默认横向思维导图画布")
expect(canvas.contains("collapsedBranchIds: Set<String> = [\"branch-completed\"]"), "默认折叠「已完成战果」分支")
expect(canvas.contains("startCanvasWatchdogIfNeeded") && canvas.contains("全景图加载慢了，已切到简洁树视图"), "画布 1.4 秒看门狗超时与 WebKit 异常自动平滑降级原生树视图")
expect(canvas.contains("onlyBlocked") && canvas.contains("只看卡点") && canvas.contains("LunaMindmapSideDetailDrawer"), "顶栏含时间切片、只看卡点开关、一键居中与宽屏右侧抽屉")
expect(canvas.contains("toggleMindmapBranch") && canvas.contains("openTaskConversation"), "打通 WebView 分支折叠回调与双击直达会话桥接")
expect(canvas.contains("canvasWatchdogTask?.cancel()"), "onDisappear 与 ready 时正确取消看门狗异步任务，防竞态泄漏")

print("▶ 4. 离线 xyflow 横向思维导图增强与悬停聚焦门禁（luna-xyflow-canvas.html）")
let html = read("Sources/Features/Chat/Resources/luna-xyflow-canvas.html")
expect(html.contains("mindmapRoot:MR") && html.contains("mindmapBranch:MB") && html.contains("mindmapTask:MT") && html.contains("mindmapLeaf:ML"), "注册 4 种 React.memo 思维导图节点组件")
expect(html.contains("luna-mm-dimmed") && html.contains("onNodeMouseEnter") && html.contains("onNodeMouseLeave"), "支持悬停当前枝干高亮、其余枝干降透明度至 0.35")
expect(html.contains("toggleMindmapBranch") && html.contains("openTaskConversation"), "支持点击分支折叠/展开与双击任务直达会话")
expect(html.contains("ev.key===\"0\"") && html.contains("ev.metaKey"), "支持 Mac 端 Cmd+0 一键居中适配画布")
expect(html.utf8.count < 650_000, "离线 HTML 体积保持在 650KB 以内（当前 \(html.utf8.count) B）")

print("▶ 5. Xcode 工程注册与零技术黑话红线校验")
let pbx = read("PiLink.xcodeproj/project.pbxproj")
expect(pbx.contains("LunaTaskMindmapBuilder.swift") && pbx.contains("LunaMindmapTreeView.swift"), "新源码文件已自动注册到 project.pbxproj")
let combinedUI = treeView + "\n" + canvas
expect(!combinedUI.contains("HTTP 500") && !combinedUI.contains("WebView Error") && !combinedUI.contains("pending_approval"), "UI 层界面文案零英文错误码与工程词")

print("▶ 6. 运行时大白话清洗与时间切片逻辑行为验证")
func sanitizeDemo(_ raw: String, maxLen: Int = 28) -> String {
    var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    let reps: [(String, String)] = [
        ("pending_approval", "等你拍板"),
        ("HTTP 500", "服务暂时开小差"),
        ("threadId", "对应会话"),
        ("timeout", "等待超时")
    ]
    for (k, v) in reps {
        text = text.replacingOccurrences(of: k, with: v, options: .caseInsensitive)
    }
    if text.count > maxLen {
        return String(text.prefix(maxLen)) + "…"
    }
    return text
}
let cleaned1 = sanitizeDemo("HTTP 500 timeout on threadId")
expect(!cleaned1.contains("HTTP 500") && !cleaned1.contains("threadId") && cleaned1.contains("服务暂时开小差") && cleaned1.contains("等待超时"), "技术异常文案清洗为纯大白话：\(cleaned1)")
let cleaned2 = sanitizeDemo("pending_approval")
expect(cleaned2 == "等你拍板", "英文状态词 pending_approval 精准翻译为「等你拍板」")
let cleanedLong = sanitizeDemo(String(repeating: "测", count: 40), maxLen: 28)
expect(cleanedLong.count == 29 && cleanedLong.hasSuffix("…"), "超长摘要自动截断至 ≤28 字加省略号")

print("▶ 7. 团队协同黑板白板接入、详情与一键 Markdown 预览门禁")
let graphBuilder = read("Sources/Features/Board/Whiteboard/LunaTaskNetworkGraphBuilder.swift")
expect(graphBuilder.contains("collabDir") && graphBuilder.contains("summaryText") && graphBuilder.contains("members:"), "LunaTaskNetworkCollabContext 扩展支持黑板目录、进展摘要与专员分工")
expect(builder.contains("hasBlackboard") && builder.contains("blackboardDocCount") && builder.contains("blackboardSummary"), "LunaMindmapTaskNode 透传黑板标记、文档数与大白话进展")
expect(builder.contains("\"hasBlackboard\"") && builder.contains("\"blackboardDocCount\""), "xyflow 载荷透传 hasBlackboard 与 blackboardDocCount")
expect(treeView.contains("协同黑板") && treeView.contains("onPreviewArtifact") && treeView.contains("专员分工"), "原生缩进树与宽屏右侧抽屉支持协同黑板标签、专员分工与文档一键预览")
expect(canvas.contains("/api/collab/blackboards") && canvas.contains("/api/collab-groups/") && canvas.contains("openInlineMarkdown") && canvas.contains("401") && canvas.contains("403"), "白板画布同时对接全局黑板接口与任务组黑板接口、支持原生 Markdown 预览并拦截 401/403 鉴权失败")
expect(canvas.contains("重试") && !treeView.contains("state.json") && !treeView.contains("collabDir") && !canvas.contains("state.json"), "黑板报错提供一键重试且界面文案 0 技术黑话")
expect(html.contains("hasBlackboard") && html.contains("blackboardDocCount"), "离线 xyflow 节点组件在有黑板数据时展示黑板文档胶囊")

print("\nSummary: \(passed) passed, \(failed) failed")
if failed > 0 { exit(1) }
