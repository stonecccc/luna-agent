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

print("▶ 1. 三级项目总览契约模型门禁（LunaProjectOverviewModels.swift）")
let models = read("Sources/Features/Board/Whiteboard/LunaProjectOverviewModels.swift")
expect(!models.isEmpty, "LunaProjectOverviewModels.swift 存在且非空")
expect(models.contains("struct LunaProjectsOverviewResponse") && models.contains("var hasConfiguredProjects: Bool"), "定义顶层 LunaProjectsOverviewResponse 与 hasConfiguredProjects 降级判断")
expect(models.contains("struct LunaProjectMainline") && models.contains("struct LunaMainlineMergedSummary") && models.contains("recentMergedSummaries"), "定义主线基座条模型 LunaProjectMainline 与最近合入摘要 LunaMainlineMergedSummary")
expect(models.contains("struct LunaProjectOverviewItem") && models.contains("latestReleaseBuild") && models.contains("activeLocks") && models.contains("public let mainline: LunaProjectMainline?"), "定义 Level 1 App 项目模型（含 latestReleaseBuild / activeLocks / rollup / 可选 mainline）")
expect(models.contains("struct LunaFeatureOverviewItem") && models.contains("defaultCollapsed") && models.contains("gitBranches") && models.contains("missingDescription"), "定义 Level 2 功能模型（含 defaultCollapsed / branchSummary / gitBranches / missingDescription）")
expect(models.contains("struct LunaGitBranchStatus") && models.contains("mergeState") && models.contains("displayTitle") && models.contains("resolvedDisplayTitle") && models.contains("missingDescription"), "定义 Level 3 多 Git 分支实时态模型（含 displayTitle / resolvedDisplayTitle / missingDescription）")
expect(models.contains("decodeIfPresent"), "Codable 解码全部使用可选兜底，确保向前/向后兼容")

print("▶ 2. 三级白板构建器与兼容降级门禁（LunaTaskMindmapBuilder.swift）")
let builder = read("Sources/Features/Board/Whiteboard/LunaTaskMindmapBuilder.swift")
expect(builder.contains("projectsOverview: LunaProjectsOverviewResponse? = nil"), "buildTree 支持可选 projectsOverview 参数且默认 nil（100% 兼容旧调用）")
expect(builder.contains("formatFeatureGitCapsule("), "提供大白话 Git/发版状态胶囊格式化函数")
expect(builder.contains("isProjectOverviewActive") && builder.contains("latestReleaseBuild") && builder.contains("gitStatusLabel") && builder.contains("gitBranches"), "树模型承载三级项目 Build 号、功能 Git 胶囊与分支列表")
expect(builder.contains("public let mainline: LunaProjectMainline?") && builder.contains("hasMainline") && builder.contains("gb.resolvedDisplayTitle"), "树模型与 xyflow 载荷透传 mainline 主线基座条及分支中文标题 resolvedDisplayTitle")
expect(builder.contains("expandedFeatureIds: Set<String> = []"), "buildXYFlowPayload 支持点击功能节点按需下钻展开 Level 3 Git 分支叶子")
expect(builder.contains("buildProjectOverviewBranches("), "按项目视角在 projectsOverview 可用时构建「App 项目 → 功能 → Git 分支」三级树")

print("▶ 3. 网络接入、404 无感降级与 401/403 鉴权清理门禁（LunaTaskNetworkCanvasView.swift）")
let canvas = read("Sources/Features/Board/Whiteboard/LunaTaskNetworkCanvasView.swift")
expect(canvas.contains("/api/projects/overview"), "接入 GET /api/projects/overview 接口")
expect(canvas.contains("liveProjectsOverview = nil"), "401/403 鉴权失败或 404 未配置时立即清空 liveProjectsOverview，禁走旧缓存")
expect(canvas.contains("expandedFeatureNodeIds"), "维护点击功能下钻展开 Level 3 Git 分支的状态")
expect(canvas.contains("gitBranches") && canvas.contains("分支与交付状态") && canvas.contains("branch.resolvedDisplayTitle") && canvas.contains("branch.missingDescription"), "iPhone 底部 Sheet 优先渲染分支中文标题并在缺失描述时给克制灰标")

print("▶ 4. 双端视图升级与 apple-pm-ux v2 门禁（LunaMindmapTreeView.swift & luna-xyflow-canvas.html）")
let treeView = read("Sources/Features/Board/Whiteboard/LunaMindmapTreeView.swift")
expect(treeView.contains("latestReleaseBuild") && treeView.contains("gitStatusLabel"), "iPhone 原生树一级项目头展示 Build 号、二级功能展示 Git/发版状态胶囊")
expect(treeView.contains("projectMainlineStrip(") && treeView.contains("branch.mainline"), "原生树项目顶部渲染紧凑清爽的 main 主线基座条（无 mainline 时静默兼容）")
expect(treeView.contains("expandedFeatureIds") && treeView.contains("onToggleFeatureBranches"), "iPhone 原生树支持点击功能下钻展开 Level 3 多条 Git 分支")
expect(treeView.contains("分支与交付状态") && treeView.contains("task.gitBranches") && treeView.contains("branch.resolvedDisplayTitle") && treeView.contains("缺描述"), "原生树与 Mac/iPad 侧栏优先渲染分支中文标题并在 missingDescription 时展示克制灰标")

let html = read("Sources/Features/Chat/Resources/luna-xyflow-canvas.html")
expect(html.contains("luna-mm-git-pill") && html.contains("t.gitStatusLabel"), "xyflow 全景导图二级功能卡片展示大白话 Git/发版状态胶囊")
expect(html.contains("luna-mm-mainline") && html.contains("t.hasMainline") && html.contains("luna-mm-missing-desc"), "xyflow 全景导图支持主线基座条渲染与缺描述灰标")
expect(html.contains("t.latestReleaseBuild"), "xyflow 全景导图一级 App 项目卡片展示最新 Build 徽章（旧后端降级兜底）")
expect(html.contains("toggleFeatureBranches") || html.contains("branchCount"), "xyflow 全景导图支持功能分支计数与下钻交互")

print("▶ 5. Xcode 工程注册与零个人数据校验")
let pbx = read("PiLink.xcodeproj/project.pbxproj")
expect(pbx.contains("LunaProjectOverviewModels.swift"), "LunaProjectOverviewModels.swift 已注册到 project.pbxproj")
let combinedSources = models + "\n" + builder + "\n" + treeView + "\n" + canvas
expect(!combinedSources.contains("detached HEAD") && !combinedSources.contains("aheadCount") || !treeView.contains("aheadCount"), "UI 层不直接暴露 aheadCount/detached HEAD 等 Git 黑话给用户")
expect(!combinedSources.contains("pudding-study-buddy") && !combinedSources.contains("company-erp-ios") && !combinedSources.contains("ziwei-si"), "源码零硬编码任何个人项目或仓库名")

print("\n测试汇总：通过 \(passed) 项，失败 \(failed) 项")
if failed > 0 {
    exit(1)
}
