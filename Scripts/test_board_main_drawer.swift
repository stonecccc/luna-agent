import Foundation

// 运行期真编译单测：联合编译
// LunaProjectOverviewModels.swift + LunaTaskMindmapModels.swift + LunaGitMetroPresentation.swift +
// LunaGitMainDrawerModel.swift
// 覆盖：1) 左半边 main 大衣柜模块抽屉与三层隔板；2) 右半边 Tag 小旗子与折叠胶囊；
// 3) 支线合并进 main 后左柜计数 +1、右侧施工支线自动擦除；4) 大白话与专业术语并存与工程注册门禁

@main
enum BoardMainDrawerRuntimeTest {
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

        func makeTask(
            id: String,
            title: String,
            status: LunaMindmapNodeStatus,
            branch: LunaGitBranchStatus,
            releaseBuild: String? = nil
        ) -> LunaMindmapTaskNode {
            LunaMindmapTaskNode(
                id: id, itemId: id, groupId: "", threadId: "", botId: "", title: title,
                projectName: "DemoApp", timeBucket: .today, botName: "开发", botInitial: "开",
                avatarColorHex: "#007AFF", status: status, statusLabel: status.label,
                plainSummary: title, durationText: nil, actionLabel: status.actionLabel,
                artifactCount: 0, hasBlackboard: false, blackboardTaskId: nil, blackboardDocCount: 0,
                blackboardSummary: nil, blackboardMembers: [], isMultiBotCollab: false,
                specialistCount: 1, isInterrupted: status == .interrupted, updatedAtMs: 100,
                leaves: [], gitReleaseBuild: releaseBuild, gitBranches: [branch], isProjectFeatureNode: true
            )
        }

        print("▶ 1. 三层隔板自动归类（界面层 UI / 逻辑层 Logic / 数据层 Data）")
        expect(
            LunaGitMainDrawerBuilder.classifyLayer(title: "白板画布暗黑样式优化", branchHint: "feat/board-ui") == .ui,
            "界面与画布类任务归入界面层（UI）"
        )
        expect(
            LunaGitMainDrawerBuilder.classifyLayer(title: "离线缓存与同步存储模型", branchHint: "feat/sync-cache") == .data,
            "缓存同步存储类任务归入数据层（Data）"
        )
        expect(
            LunaGitMainDrawerBuilder.classifyLayer(title: "任务自动派单规则引擎", branchHint: "feat/dispatch-rule") == .logic,
            "业务规则与流程类任务归入逻辑层（Logic）"
        )
        expect(LunaMainDrawerLayer.ui.bilingualTitle == "界面层（UI）", "界面层保留大白话+专业术语")
        expect(LunaMainDrawerLayer.logic.bilingualTitle == "逻辑层（Logic）", "逻辑层保留大白话+专业术语")
        expect(LunaMainDrawerLayer.data.bilingualTitle == "数据层（Data）", "数据层保留大白话+专业术语")

        print("▶ 2. 左右分治闭环：合并进 main 后左柜计数 +1，右侧支线自动擦除")
        let devBranch = LunaGitBranchStatus(repoId: "r1", branchName: "feat/voice-query", mergeState: "developing")
        let conflictBranch = LunaGitBranchStatus(
            repoId: "r1",
            branchName: "fix/header-layout",
            hasConflict: true,
            mergeState: "conflict"
        )
        let mergedBranch = LunaGitBranchStatus(
            repoId: "r1", branchName: "feat/board-drawer", isMergedToMain: true, mergeState: "merged_unreleased"
        )
        let releasedBranch = LunaGitBranchStatus(
            repoId: "r1", branchName: "feat/sync-store", isMergedToMain: true,
            isInLatestRelease: true, releaseBuild: "2026121006", mergeState: "released"
        )

        let tDev = makeTask(id: "t-dev", title: "语音查库存", status: .working, branch: devBranch)
        let tConflict = makeTask(id: "t-cnf", title: "顶栏布局调整", status: .interrupted, branch: conflictBranch)
        let tMerged = makeTask(id: "t-mrg", title: "白板抽屉收纳界面", status: .working, branch: mergedBranch)
        let tReleased = makeTask(
            id: "t-rel", title: "离线数据同步缓存", status: .done, branch: releasedBranch, releaseBuild: "2026121006"
        )

        let mainline = LunaProjectMainline(
            branchName: "main",
            latestReleaseBuild: "2026121006",
            unreleasedCommitCount: 1,
            mergedUnreleasedFeatureCount: 1,
            status: "ready_to_release",
            recentMergedSummaries: [
                LunaMainlineMergedSummary(sha: "aaa1111", summary: "白板地铁轨道视图", isInLatestRelease: true),
                LunaMainlineMergedSummary(sha: "bbb2222", summary: "主线状态规则引擎", isInLatestRelease: true),
            ]
        )

        // 合并前：tDev 仍在开发
        let branchBefore = LunaMindmapBranch(
            id: "p-demo", kind: .project, title: "DemoApp", subtitle: "演示项目",
            completedCount: 1, pendingDecisionCount: 1, activeCount: 3, defaultExpanded: true,
            tasks: [tDev, tConflict, tMerged, tReleased],
            latestReleaseBuild: "2026121006", isProjectOverviewBranch: true, mainline: mainline
        )
        let snapBefore = LunaGitMainDrawerBuilder.buildSnapshot(for: branchBefore)

        expect(
            snapBefore.activeBranches.map(\.id) == ["t-cnf", "t-dev"],
            "右侧活跃施工支线仅保留冲突与施工中，已并入与已上线支线已自动擦除"
        )
        expect(snapBefore.cleanedMergedBranchCount == 2, "已并入主线并擦除的支线计数准确（2 条）")
        expect(snapBefore.newlyMergedCount == 1, "刚并入待发版计数准确（+1）")
        expect(!snapBefore.drawerModules.isEmpty, "左半边 main 大衣柜生成业务模块抽屉")

        let workspaceDrawer = snapBefore.drawerModules.first { $0.category == .workspace }
        expect(workspaceDrawer != nil && workspaceDrawer!.newlyMergedCount == 1, "白板模块抽屉显示 +1 刚入柜计数")
        expect(
            workspaceDrawer?.countBadgeText.contains("+1") == true,
            "抽屉计数徽章包含 +1 联动提示"
        )
        expect(
            (workspaceDrawer?.items(in: .ui).count ?? 0) >= 1,
            "拉开抽屉可在界面层（UI）看到已收纳功能"
        )

        // 模拟 tDev（「语音查库存」）合并进 main：右侧施工支线立刻消失，左侧对话抽屉计数 +1
        let mergedDevBranch = LunaGitBranchStatus(
            repoId: "r1", branchName: "feat/voice-query", isMergedToMain: true, mergeState: "merged_unreleased"
        )
        let tDevAfterMerge = makeTask(id: "t-dev", title: "语音查库存", status: .working, branch: mergedDevBranch)
        let branchAfter = LunaMindmapBranch(
            id: "p-demo", kind: .project, title: "DemoApp", subtitle: "演示项目",
            completedCount: 1, pendingDecisionCount: 1, activeCount: 2, defaultExpanded: true,
            tasks: [tDevAfterMerge, tConflict, tMerged, tReleased],
            latestReleaseBuild: "2026121006", isProjectOverviewBranch: true, mainline: mainline
        )
        let snapAfter = LunaGitMainDrawerBuilder.buildSnapshot(for: branchAfter)

        expect(snapAfter.activeBranches.map(\.id) == ["t-cnf"], "合并后「语音查库存」施工支线从右侧自动擦除")
        expect(snapAfter.drawerTotalCount == snapBefore.drawerTotalCount + 1, "合并后左半边大衣柜总收纳计数 +1")
        expect(snapAfter.newlyMergedCount == snapBefore.newlyMergedCount + 1, "合并后刚入柜增量计数 +1")
        let chatDrawer = snapAfter.drawerModules.first { $0.category == .interaction }
        expect(chatDrawer != nil && chatDrawer!.newlyMergedCount == 1, "对应「对话与交互」抽屉实时 +1")

        print("▶ 3. 右半边里程碑 Tag 小旗子 + 折叠胶囊校验")
        expect(snapAfter.tagMilestones.count >= 2, "生成待发版里程碑与已发版 Tag 小旗子")
        expect(
            snapAfter.tagMilestones.contains { $0.isPendingRelease && $0.bilingualTagTitle.contains("Next Release") },
            "待发版里程碑保留大白话与专业术语"
        )
        expect(
            snapAfter.tagMilestones
                .contains {
                    !$0.isPendingRelease && $0.bilingualTagTitle.contains("Build 2026121006") && $0.capsuleTitle
                        .contains("Commits")
                },
            "已发版 Tag 小旗子与日常小提交折叠胶囊双语并存"
        )

        print("▶ 4. 完整历史多版本 releaseBuild 分组与无截断校验")
        let multiBuildCommits: [LunaMainlineMergedSummary] = [
            LunaMainlineMergedSummary(sha: "c001", summary: "未发版新功能", isInLatestRelease: false, releaseBuild: nil),
            LunaMainlineMergedSummary(
                sha: "c002",
                summary: "白板全量历史视图",
                isInLatestRelease: true,
                releaseBuild: "2026121007"
            ),
            LunaMainlineMergedSummary(
                sha: "c003",
                summary: "左右分治抽屉上线",
                isInLatestRelease: true,
                releaseBuild: "2026121006"
            ),
            LunaMainlineMergedSummary(
                sha: "c004",
                summary: "地铁轨道图卡片优化",
                isInLatestRelease: true,
                releaseBuild: "2026121005"
            ),
            LunaMainlineMergedSummary(
                sha: "c005",
                summary: "主线基座显式展示",
                isInLatestRelease: true,
                releaseBuild: "2026121004"
            ),
            LunaMainlineMergedSummary(
                sha: "c006",
                summary: "跨设备同步底座",
                isInLatestRelease: false,
                releaseBuild: "2026121003"
            ),
        ] + (1 ... 10).map { idx in
            LunaMainlineMergedSummary(
                sha: "bulk\(idx)",
                summary: "历史批量优化提交 \(idx)",
                isInLatestRelease: true,
                releaseBuild: "2026121007"
            )
        }
        let multiBuildMainline = LunaProjectMainline(
            branchName: "main",
            latestReleaseBuild: "2026121007",
            unreleasedCommitCount: 1,
            status: "ready_to_release",
            recentMergedSummaries: multiBuildCommits,
            releaseMilestones: [
                LunaMainlineReleaseMilestone(build: "2026121007", sha: "c002", commitCount: 11),
                LunaMainlineReleaseMilestone(build: "2026121002", sha: "c000", commitCount: 0),
            ]
        )
        let multiBranch = LunaMindmapBranch(
            id: "p-full", kind: .project, title: "FullHistoryApp", subtitle: "全历史演示",
            completedCount: 6, pendingDecisionCount: 0, activeCount: 0, defaultExpanded: true,
            tasks: [], latestReleaseBuild: "2026121007", isProjectOverviewBranch: true, mainline: multiBuildMainline
        )
        let fullSnap = LunaGitMainDrawerBuilder.buildSnapshot(for: multiBranch)
        let releasedTags = fullSnap.tagMilestones.filter { !$0.isPendingRelease }.map(\.tagLabel)
        expect(
            releasedTags == [
                "Build 2026121007",
                "Build 2026121006",
                "Build 2026121005",
                "Build 2026121004",
                "Build 2026121003",
                "Build 2026121002",
            ],
            "按每条提交的真实 releaseBuild 分组并按 Build 倒序展示全部 6 个历史里程碑（不归入 fallbackTag）"
        )
        let pendingMilestone = fullSnap.tagMilestones.first(where: \.isPendingRelease)
        expect(
            pendingMilestone?.commits.count == 1 && pendingMilestone?.commits.first?.summary == "未发版新功能",
            "带 releaseBuild 的历史提交不会误入待发版里程碑"
        )
        let build07 = fullSnap.tagMilestones.first { $0.tagLabel == "Build 2026121007" }
        expect(
            (build07?.commits.count ?? 0) == 11,
            "单个里程碑胶囊保留全部 11 笔提交（不截断为 6 或 8 条）"
        )

        let jsonWithReleaseBuild = """
        {
          "branchName": "main",
          "latestReleaseBuild": "2026121007",
          "recentMergedSummaries": [
            {"sha": "abc1234", "summary": "测试版本字段", "isInLatestRelease": true, "releaseBuild": "2026121005"}
          ],
          "releaseMilestones": [
            {"build": "2026121005", "sha": "abc1234", "commitCount": 3}
          ]
        }
        """
        let decodedMainline = try? JSONDecoder().decode(
            LunaProjectMainline.self,
            from: Data(jsonWithReleaseBuild.utf8)
        )
        expect(
            decodedMainline?.recentMergedSummaries.first?.releaseBuild == "2026121005"
                && decodedMainline?.releaseMilestones.first?.build == "2026121005",
            "JSON 解码正确消费 recentMergedSummaries[].releaseBuild 与 releaseMilestones"
        )

        print("▶ 5. 工程注册、画布样式与无硬截断门禁校验")
        let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        func read(_ rel: String) -> String {
            (try? String(contentsOf: root.appendingPathComponent(rel), encoding: .utf8)) ?? ""
        }
        let pbx = read("PiLink.xcodeproj/project.pbxproj")
        expect(
            pbx.contains("LunaGitMainDrawerModel.swift")
                && pbx.contains("LunaGitMainDrawerSectionView.swift")
                && pbx.contains("LunaGitDrawerGraphPayload.swift"),
            "3 个左右分治新 Swift 文件已全部注册到 project.pbxproj"
        )
        let html = read("Sources/Features/Chat/Resources/luna-xyflow-canvas.html")
        expect(
            html.contains("is-drawer-module")
                && html.contains("is-drawer-layer")
                && html.contains("is-tag-milestone")
                && html.contains("is-commit-capsule"),
            "XYFlow 画布包含抽屉、三层隔板、Tag 小旗子与提交胶囊样式"
        )
        let drawerPayloadSrc = read("Sources/Features/Board/Whiteboard/LunaGitDrawerGraphPayload.swift")
        let metroPayloadSrc = read("Sources/Features/Board/Whiteboard/LunaGitMetroGraphPayload.swift")
        let drawerSectionSrc = read("Sources/Features/Board/Whiteboard/LunaGitMainDrawerSectionView.swift")
        expect(
            !drawerPayloadSrc.contains("tagMilestones.prefix(3)")
                && !drawerPayloadSrc.contains("milestone.commits.prefix(6)")
                && !drawerPayloadSrc.contains("min(milestone.commits.count, 6)"),
            "LunaGitDrawerGraphPayload 已解除 3 个里程碑与 6 条胶囊硬截断"
        )
        expect(
            !metroPayloadSrc.contains("tagMilestones.prefix(3)")
                && !metroPayloadSrc.contains("min(milestone.commits.count, 6)"),
            "LunaGitMetroGraphPayload 已解除 3 个里程碑与 6 条胶囊高度硬截断"
        )
        expect(
            !drawerSectionSrc.contains("milestone.commits.prefix(8)")
                && drawerSectionSrc.contains("expandedLayerKeys")
                && drawerSectionSrc.contains("showAllMilestones"),
            "LunaGitMainDrawerSectionView 已解除 8 条胶囊硬截断并支持三层与里程碑点开看全量"
        )

        print("\n左右分治白板单测汇总：通过 \(passed) 项，失败 \(failed) 项")
        if failed > 0 { exit(1) }
    }
}
