#!/usr/bin/env swift
import Foundation

// 回归单测：验证 macOS 原生补齐按钮策略（代码仓库显隐、上下文进度标签、Git 徽标摘要与跨视图原生接入契约）

var passed = 0
var failed = 0

func check(_ condition: @autoclosure () -> Bool, _ message: String) {
    if condition() {
        passed += 1
        print("  [PASS] \(message)")
    } else {
        failed += 1
        print("  [FAIL] \(message)")
    }
}

/// 1. 与 MacChatActionButtonPolicy 保持 1:1 契约的纯逻辑校验
enum Policy {
    static func shouldShowInlineGitButton(isGitRepo: Bool, isDefinitelyNotGitRepo: Bool) -> Bool {
        !isDefinitelyNotGitRepo && isGitRepo
    }

    static func contextButtonLabel(usageFraction: Double, shouldSuggestFreshTopic: Bool) -> String? {
        if shouldSuggestFreshTopic { return "新话题" }
        guard usageFraction > 0 else { return nil }
        let percent = min(max(Int((usageFraction * 100).rounded()), 1), 100)
        return "\(percent)%"
    }

    static func gitStatusSummary(changedCount: Int, dirty: Bool, ahead: Int, behind: Int) -> String? {
        if changedCount > 0 { return "\(changedCount)改动" }
        if dirty { return "有改动" }
        var parts: [String] = []
        if ahead > 0 { parts.append("↑\(ahead)") }
        if behind > 0 { parts.append("↓\(behind)") }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }
}

print("1. MacChatActionButtonPolicy 纯逻辑单测")
check(Policy.shouldShowInlineGitButton(isGitRepo: true, isDefinitelyNotGitRepo: false) == true, "确认是 Git 仓库时显示输入舱分支按钮")
check(Policy.shouldShowInlineGitButton(isGitRepo: false, isDefinitelyNotGitRepo: true) == false, "非 Git 仓库时隐藏输入舱分支按钮")
check(Policy.shouldShowInlineGitButton(isGitRepo: false, isDefinitelyNotGitRepo: false) == false, "未确认仓库状态时不误显示空按钮")

check(Policy.contextButtonLabel(usageFraction: 0.0, shouldSuggestFreshTopic: false) == nil, "零占用且不建议新话题时仅显示轻量环")
check(Policy.contextButtonLabel(usageFraction: 0.426, shouldSuggestFreshTopic: false) == "43%", "正常占用显示四舍五入百分比")
check(Policy.contextButtonLabel(usageFraction: 0.92, shouldSuggestFreshTopic: true) == "新话题", "建议开启新话题时优先提示「新话题」")

check(Policy.gitStatusSummary(changedCount: 3, dirty: true, ahead: 1, behind: 0) == "3改动", "有未提交改动时优先显示改动文件数")
check(Policy.gitStatusSummary(changedCount: 0, dirty: true, ahead: 0, behind: 0) == "有改动", "dirty 为真但计数为 0 时显示「有改动」")
check(Policy.gitStatusSummary(changedCount: 0, dirty: false, ahead: 2, behind: 1) == "↑2 ↓1", "干净工作区存在领先/落后提交时显示 ↑/↓")
check(Policy.gitStatusSummary(changedCount: 0, dirty: false, ahead: 0, behind: 0) == nil, "完全同步时返回 nil 保持按钮简洁")

// 2. 源码级原生按钮契约核验
let repoRoot = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
func readSource(_ rel: String) -> String {
    (try? String(contentsOf: repoRoot.appendingPathComponent(rel), encoding: .utf8)) ?? ""
}

let controlsSrc = readSource("Sources/MacUI/Chat/MacChatActionControls.swift")
let dockSrc = readSource("Sources/MacUI/Chat/MacFloatingComposerDock.swift")
let canvasSrc = readSource("Sources/MacUI/Chat/MacChatCanvasView.swift")
let inspectorSrc = readSource("Sources/MacUI/Chat/MacInspectorView.swift")
let rowSrc = readSource("Sources/MacUI/Chat/MacMessageRowView.swift")
let workbenchSrc = readSource("Sources/MacUI/Workbench/MacWorkbenchView.swift")
let boardSrc = readSource("Sources/MacUI/Board/MacBoardWorkspaceView.swift")

print("2. 原生 macOS 按钮补齐契约核验")
check(controlsSrc.contains("struct MacSessionGitDockButton"), "独立原生控件包含 MacSessionGitDockButton")
check(controlsSrc.contains("struct MacContextDockControl"), "独立原生控件包含 MacContextDockControl")
check(controlsSrc.contains("struct MacChatSessionOverflowMenu"), "独立原生控件包含 MacChatSessionOverflowMenu")
check(
    dockSrc.contains("MacSessionGitDockButton(") && dockSrc.contains("MacContextDockControl("),
    "MacFloatingComposerDock 接入代码仓库与上下文管理控件"
)
check(dockSrc.contains("粘贴剪贴板图片或文件"), "MacFloatingComposerDock 附件菜单补齐剪贴板粘贴入口")
check(
    canvasSrc.contains("square.and.pencil") && canvasSrc.contains("MacChatSessionOverflowMenu("),
    "MacChatCanvasView 顶栏补齐新建独立话题按钮与低频操作原生菜单"
)
check(canvasSrc.contains("MacChatSecondarySheetsModifier("), "MacChatCanvasView 挂载代码仓库/换肤/清空重开弹窗")
check(inspectorSrc.contains("清空重开") && inspectorSrc.contains("代码仓库"), "MacInspectorView 补齐自动整理模式、清空重开与代码仓库入口")
check(rowSrc.contains(".contextMenu {") && rowSrc.contains("引用此消息"), "MacMessageRowView 补齐原生右键上下文菜单")
check(
    workbenchSrc.contains("手机 / iPad 扫码配对") && workbenchSrc.contains("切换主助手形象"),
    "MacWorkbenchView 顶栏原生菜单补齐回到主助手、扫码配对与换肤入口"
)
check(boardSrc.contains("刷新看板与任务状态 (⌘R)") && boardSrc.contains("清空全部筛选条件"), "MacBoardWorkspaceView 补齐顶栏刷新按钮与筛选重置按钮")

print("\n测试汇总：通过 \(passed) 项，失败 \(failed) 项")
if failed > 0 { exit(1) }
