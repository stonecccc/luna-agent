import Foundation

// 运行期真编译单测：联合编译 LunaProjectOverviewModels.swift + LunaTaskMindmapModels.swift + LunaGitMetroPresentation.swift
// 覆盖：1) 大白话与专业术语并存文案；2) 地铁轨道优先级排序（冲突置顶）；3) 底板偏旧提醒；4) 冲突退路指引；5) 双端视图与画布门禁

@main
enum BoardGitMetroRuntimeTest {
    static func main() {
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

        print("▶ 1. 主线（main）大白话 + 专业术语并存校验")
        let stableMainline = LunaProjectMainline(
            branchName: "main",
            latestReleaseBuild: "2026121005",
            status: "released"
        )
        let stablePres = LunaGitMetroPresentation.mainlinePresentation(for: stableMainline)
        expect(stablePres.bilingualTitle == "正式版主线（main）", "主线标题保留大白话与专业术语：正式版主线（main）")
        expect(
            stablePres.bilingualStatusLabel.contains("当前正式版") && stablePres.bilingualStatusLabel
                .contains("Build 2026121005"),
            "稳定态主线状态含大白话与 Build 号"
        )

        let unreleasedMainline = LunaProjectMainline(
            branchName: "main",
            mergedUnreleasedFeatureCount: 2,
            status: "ready_to_release"
        )
        let unreleasedPres = LunaGitMetroPresentation.mainlinePresentation(for: unreleasedMainline)
        expect(
            unreleasedPres.bilingualStatusLabel.contains("已并入·待发版") && unreleasedPres.bilingualStatusLabel
                .contains("Merged"),
            "待发版主线同时保留大白话与 Merged"
        )

        let conflictMainline = LunaProjectMainline(branchName: "main", hasConflict: true, status: "conflict")
        let conflictPres = LunaGitMetroPresentation.mainlinePresentation(for: conflictMainline)
        expect(conflictPres.bilingualStatusLabel == "主线撞车·需拍板（Conflict）" && conflictPres.hasConflict, "冲突主线显示红灯双语状态")

        print("▶ 2. 分支双语文案与底板偏旧（Behind）标签校验")
        let conflictBranch = LunaGitBranchStatus(
            repoId: "r1",
            branchName: "fix/button-color",
            hasConflict: true,
            behindCount: 3,
            mergeState: "conflict"
        )
        let readyBranch = LunaGitBranchStatus(
            repoId: "r1",
            branchName: "fix/dark-text",
            aheadCount: 2,
            behindCount: 0,
            mergeState: "ready_to_merge"
        )
        let devBehindBranch = LunaGitBranchStatus(
            repoId: "r1",
            branchName: "feat/voice-split",
            aheadCount: 4,
            behindCount: 2,
            mergeState: "developing"
        )
        let mergedBranch = LunaGitBranchStatus(
            repoId: "r1",
            branchName: "feat/mainline-node",
            behindCount: 1,
            isMergedToMain: true,
            mergeState: "merged_unreleased"
        )
        let releasedBranch = LunaGitBranchStatus(
            repoId: "r1",
            branchName: "feat/old-win",
            isMergedToMain: true,
            isInLatestRelease: true,
            releaseBuild: "2026121005",
            mergeState: "released"
        )

        expect(LunaGitMetroPresentation.bilingualStatusLabel(for: conflictBranch) == "改重了·需拍板（Conflict）", "冲突分支文案双语并存")
        expect(LunaGitMetroPresentation.bilingualStatusLabel(for: readyBranch) == "做好待并入（Ready）", "待并入分支文案双语并存")
        expect(
            LunaGitMetroPresentation.bilingualStatusLabel(for: devBehindBranch) == "正在施工（feat/voice-split）",
            "开发中分支文案保留大白话与分支名"
        )
        expect(LunaGitMetroPresentation.bilingualStatusLabel(for: mergedBranch) == "已并入·待发版（Merged）", "已合待发版文案双语并存")
        expect(
            LunaGitMetroPresentation.bilingualStatusLabel(for: releasedBranch) == "已上线 Build 2026121005（Released）",
            "已上线分支文案保留 Build 与 Released"
        )

        expect(LunaGitMetroPresentation.behindNotice(for: devBehindBranch) == "底板偏旧（Behind）", "落后主线的开发分支显示底板偏旧（Behind）")
        expect(LunaGitMetroPresentation.behindNotice(for: readyBranch) == nil, "未落后主线不显示底板偏旧")
        expect(LunaGitMetroPresentation.behindNotice(for: mergedBranch) == nil, "已并入主线不显示底板偏旧")

        print("▶ 3. 地铁轨道紧急度排序与分组（冲突永远置顶）")
        func makeTask(
            id: String,
            title: String,
            status: LunaMindmapNodeStatus,
            branch: LunaGitBranchStatus
        ) -> LunaMindmapTaskNode {
            LunaMindmapTaskNode(
                id: id, itemId: id, groupId: "", threadId: "", botId: "", title: title,
                projectName: "Demo", timeBucket: .today, botName: "开发", botInitial: "开",
                avatarColorHex: "#007AFF", status: status, statusLabel: status.label,
                plainSummary: title, durationText: nil, actionLabel: status.actionLabel,
                artifactCount: 0, hasBlackboard: false, blackboardTaskId: nil, blackboardDocCount: 0,
                blackboardSummary: nil, blackboardMembers: [], isMultiBotCollab: false,
                specialistCount: 1, isInterrupted: status == .interrupted, updatedAtMs: 100,
                leaves: [], gitBranches: [branch], isProjectFeatureNode: true
            )
        }

        let tReleased = makeTask(id: "t-rel", title: "历史已上线", status: .done, branch: releasedBranch)
        let tDev = makeTask(id: "t-dev", title: "语音分段", status: .working, branch: devBehindBranch)
        let tMerged = makeTask(id: "t-mrg", title: "主线显式节点", status: .working, branch: mergedBranch)
        let tReady = makeTask(id: "t-rdy", title: "夜间模式文字修复", status: .working, branch: readyBranch)
        let tConflict = makeTask(id: "t-cnf", title: "首页按钮配色调整", status: .interrupted, branch: conflictBranch)

        let sorted = LunaGitMetroPresentation.sortedByMetroPriority([tReleased, tDev, tMerged, tReady, tConflict])
        expect(
            sorted.map(\.id) == ["t-cnf", "t-rdy", "t-dev", "t-mrg", "t-rel"],
            "轨道排序严格为：冲突 → 待并入 → 正在施工 → 已并入待发版 → 已上线"
        )

        let groups = LunaGitMetroPresentation.groupedSections(from: [tReleased, tDev, tConflict])
        expect(groups.map(\.lane) == [.conflict, .developing, .released], "分组自动跳过空轨道并保持优先级顺序")

        let conflictBadge = LunaGitMetroPresentation.cardBadge(for: tConflict)
        expect(
            conflictBadge.primaryActionLabel == "去拍板（Resolve）" && conflictBadge.toneHex == "#FF3B30",
            "冲突卡片带红灯语义色与去拍板按钮"
        )

        let devBadge = LunaGitMetroPresentation.cardBadge(for: tDev)
        expect(
            devBadge.primaryActionLabel == nil && devBadge.behindNoticeLabel == "底板偏旧（Behind）",
            "普通施工卡片不堆按钮且保留底板偏旧标签"
        )

        print("▶ 4. 冲突退路指引（大白话 + 专业术语并存）")
        let guidance = LunaGitMetroPresentation.conflictFallbackGuidance(for: tConflict)
        expect(
            guidance.whatHappened.contains("fix/button-color") && guidance.whatHappened.contains("Merge Conflict"),
            "冲突说明同时给大白话和专业术语"
        )
        expect(guidance.howToResolve.contains("不会丢失"), "冲突解决提示给出安全退路")

        print("▶ 5. 双端文件注册与轨道画布门禁校验")
        let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        func read(_ rel: String) -> String {
            (try? String(contentsOf: root.appendingPathComponent(rel), encoding: .utf8)) ?? ""
        }
        let pbx = read("PiLink.xcodeproj/project.pbxproj")
        expect(
            pbx.contains("LunaGitMetroPresentation.swift") && pbx.contains("LunaGitMetroTreeSectionView.swift") && pbx
                .contains("LunaGitMetroGraphPayload.swift"),
            "3 个新增轨道图 Swift 文件已全部注册到 project.pbxproj"
        )
        let html = read("Sources/Features/Chat/Resources/luna-xyflow-canvas.html")
        expect(
            html.contains("is-metro-mainline") && html.contains("is-metro-conflict") && html
                .contains("luna-mm-behind-chip") && html.contains("is-metro-station"),
            "XYFlow 画布包含地铁主干道、红灯冲突、底板偏旧与汇入站样式"
        )

        print("\n地铁轨道图单测汇总：通过 \(passed) 项，失败 \(failed) 项")
        if failed > 0 { exit(1) }
    }
}
