import Foundation

// 运行期真解码单测：与 Sources/Features/Board/Whiteboard/LunaProjectOverviewModels.swift 联合编译执行
// 覆盖：1) 新后端 mainline + displayTitle + missingDescription 完整解码；2) 旧后端无新字段 100% 向后兼容；3) 状态/相对时间/标题优先级

@main
enum BoardMainlineRuntimeTest {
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

        let decoder = JSONDecoder()

        print("▶ 1. 新后端 JSON（含项目/仓库 mainline + displayTitle + missingDescription）真解码")
        let nowMs = 1_796_852_000_000.0
        let fiveMinAgoMs = nowMs - 5 * 60 * 1000.0
        let newPayload = """
        {
          "ok": true,
          "schemaVersion": 1,
          "configured": true,
          "projects": [
            {
              "id": "demo-app",
              "displayName": "示例应用",
              "icon": "sparkles",
              "pinned": true,
              "note": "置顶演示",
              "status": "ready_to_release",
              "statusLabel": "1 项已合主干 · 待发版",
              "latestReleaseBuild": "2026120939",
              "latestReleaseAtMs": \(fiveMinAgoMs),
              "mainline": {
                "branchName": "main",
                "repoId": "demo-repo",
                "repoLabel": "主仓库",
                "latestSha": "abc1234",
                "latestCommitSummary": "修复连接状态与底栏遮挡",
                "latestCommitRaw": "fix(ui): 修复连接状态与底栏遮挡",
                "updatedAtMs": \(fiveMinAgoMs),
                "latestReleaseBuild": "2026120939",
                "latestReleaseAtMs": \(fiveMinAgoMs),
                "unreleasedCommitCount": 2,
                "mergedUnreleasedFeatureCount": 1,
                "hasUncommittedChanges": false,
                "hasConflict": false,
                "status": "ready_to_release",
                "statusLabel": "有 1 项已合待发版",
                "recentMergedSummaries": [
                  {
                    "sha": "abc1234",
                    "summary": "修复连接状态与底栏遮挡",
                    "rawSubject": "fix(ui): 修复连接状态与底栏遮挡",
                    "updatedAtMs": \(fiveMinAgoMs),
                    "isInLatestRelease": false
                  }
                ]
              },
              "activeWorktreeCount": 1,
              "activeLocks": [],
              "repos": [
                {
                  "repoId": "demo-repo",
                  "label": "主仓库",
                  "defaultBranch": "main",
                  "available": true,
                  "latestReleaseBuild": "2026120939",
                  "activeWorktreeCount": 1,
                  "branchCount": 2,
                  "mainline": {
                    "branchName": "main",
                    "latestCommitSummary": "修复连接状态与底栏遮挡",
                    "unreleasedCommitCount": 2,
                    "status": "ready_to_release",
                    "statusLabel": "有 2 笔新合入 · 待发版"
                  }
                }
              ],
              "rollup": {
                "totalFeatures": 2,
                "activeFeatures": 2,
                "mergedUnreleasedCount": 1
              },
              "features": [
                {
                  "id": "feat-1",
                  "projectId": "demo-app",
                  "title": "白板主线基座条",
                  "pinned": true,
                  "missingDescription": false,
                  "status": "developing",
                  "statusLabel": "开发中",
                  "defaultCollapsed": false,
                  "branchSummary": { "total": 2, "developing": 2 },
                  "gitBranches": [
                    {
                      "repoId": "demo-repo",
                      "repoLabel": "主仓库",
                      "branchName": "feat/board-mainline-strip",
                      "branchDescription": "白板顶部主线基座条与中文标题",
                      "displayTitle": "白板顶部主线基座条与中文标题",
                      "titleSource": "git_description",
                      "missingDescription": false,
                      "worktreeActive": true,
                      "mergeState": "developing",
                      "statusLabel": "开发中",
                      "lastCommitSummary": "接入顶部主线基座条"
                    },
                    {
                      "repoId": "demo-repo",
                      "repoLabel": "主仓库",
                      "branchName": "fix/legacy-unlabelled-branch",
                      "branchDescription": null,
                      "displayTitle": "fix/legacy-unlabelled-branch",
                      "titleSource": "branch_name",
                      "missingDescription": true,
                      "worktreeActive": false,
                      "mergeState": "ready_to_merge",
                      "statusLabel": "待合入主干",
                      "lastCommitSummary": "wip"
                    }
                  ]
                }
              ]
            }
          ]
        }
        """

        do {
            let decoded = try decoder.decode(LunaProjectsOverviewResponse.self, from: Data(newPayload.utf8))
            expect(decoded.hasConfiguredProjects, "新后端响应 hasConfiguredProjects == true")
            let proj = decoded.projects?.first
            expect(proj?.pinned == true && proj?.note == "置顶演示", "项目 pinned 与 note 解码正确")
            let ml = proj?.mainline
            expect(ml != nil, "项目 mainline 解码非空")
            expect(ml?.branchName == "main", "mainline.branchName == main")
            expect(ml?.latestReleaseBuild == "2026120939", "mainline.latestReleaseBuild 解码正确")
            expect(ml?.plainLatestSummary == "修复连接状态与底栏遮挡", "mainline.plainLatestSummary 返回中文摘要")
            expect(ml?.plainStatusLabel == "有 1 项已合待发版", "mainline.plainStatusLabel 返回后端状态文案")
            expect(ml?.statusToneHex == "#D97706", "待发版主线使用琥珀语义色")
            expect(ml?.unreleasedSummaryText == "1 项待发版", "未发版合入数文案正确")
            let nowDate = Date(timeIntervalSince1970: nowMs / 1000.0)
            expect(ml?.relativeUpdatedText(now: nowDate) == "5 分钟前", "相对更新时间计算正确")
            expect(ml?.recentMergedSummaries.count == 1, "recentMergedSummaries 解码正确")
            expect(proj?.repos.first?.mainline?.unreleasedCommitCount == 2, "仓库级 repo.mainline 解码正确")

            let branches = proj?.features.first?.gitBranches ?? []
            expect(branches.count == 2, "两条分支解码完整")
            expect(branches[0].resolvedDisplayTitle == "白板顶部主线基座条与中文标题", "优先返回中文 displayTitle")
            expect(branches[0].missingDescription == false, "有中文描述时 missingDescription == false")
            expect(branches[1].resolvedDisplayTitle == "fix/legacy-unlabelled-branch", "无中文描述时回退分支名")
            expect(branches[1].missingDescription == true, "缺失描述时 missingDescription == true")
        } catch {
            expect(false, "新后端 JSON 解码异常: \(error)")
        }

        print("▶ 2. 旧后端 JSON（无 mainline / displayTitle / missingDescription / pinned）100% 向后兼容")
        let legacyPayload = """
        {
          "ok": true,
          "schemaVersion": 1,
          "configured": true,
          "projects": [
            {
              "id": "legacy-app",
              "displayName": "旧版应用",
              "status": "active",
              "statusLabel": "1 分支开发中",
              "latestReleaseBuild": "2026120801",
              "activeWorktreeCount": 0,
              "activeLocks": [],
              "repos": [
                {
                  "repoId": "legacy-repo",
                  "label": "旧仓库",
                  "defaultBranch": "main",
                  "available": true,
                  "activeWorktreeCount": 0,
                  "branchCount": 1
                }
              ],
              "rollup": { "totalFeatures": 1, "activeFeatures": 1 },
              "features": [
                {
                  "id": "legacy-feat",
                  "projectId": "legacy-app",
                  "title": "旧功能",
                  "status": "developing",
                  "statusLabel": "开发中",
                  "defaultCollapsed": false,
                  "branchSummary": { "total": 1, "developing": 1 },
                  "gitBranches": [
                    {
                      "repoId": "legacy-repo",
                      "repoLabel": "旧仓库",
                      "branchName": "feat/old-feature",
                      "worktreeActive": false,
                      "hasUncommittedChanges": false,
                      "hasConflict": false,
                      "aheadCount": 1,
                      "behindCount": 0,
                      "isMergedToMain": false,
                      "isInLatestRelease": false,
                      "mergeState": "developing",
                      "statusLabel": "开发中",
                      "lastCommitSummary": "old commit"
                    }
                  ]
                }
              ]
            }
          ]
        }
        """

        do {
            let legacy = try decoder.decode(LunaProjectsOverviewResponse.self, from: Data(legacyPayload.utf8))
            let proj = legacy.projects?.first
            expect(legacy.hasConfiguredProjects, "旧后端响应平滑解码，不报错")
            expect(proj?.mainline == nil, "旧后端无 mainline 时平滑为 nil")
            expect(proj?.repos.first?.mainline == nil, "旧后端仓库无 mainline 时平滑为 nil")
            expect(proj?.pinned == false, "旧后端无 pinned 默认 false")
            let feat = proj?.features.first
            expect(feat?.missingDescription == false, "旧后端 feature.missingDescription 默认 false")
            let branch = feat?.gitBranches.first
            expect(branch?.resolvedDisplayTitle == "feat/old-feature", "旧后端无 displayTitle 时平滑回退 branchName")
            expect(branch?.missingDescription == false, "旧后端 branch.missingDescription 默认 false")
        } catch {
            expect(false, "旧后端 JSON 解码失败: \(error)")
        }

        print("▶ 3. 主线冲突与稳定态兜底逻辑校验")
        let conflictMainline = LunaProjectMainline(hasConflict: true, status: "conflict")
        expect(
            conflictMainline.plainStatusLabel == "主线有冲突待处理" && conflictMainline.statusToneHex == "#FF3B30",
            "主线冲突显示红标与中文提示"
        )

        let releasedMainline = LunaProjectMainline(latestReleaseBuild: "2026120939", status: "released")
        expect(
            releasedMainline.plainStatusLabel == "已发版 · Build 2026120939" && releasedMainline
                .statusToneHex == "#34C759",
            "已发版主线显示绿标与 Build 号"
        )

        let descOnlyBranch = LunaGitBranchStatus(branchName: "feat/x", branchDescription: "仅分支描述兜底")
        expect(descOnlyBranch.resolvedDisplayTitle == "仅分支描述兜底", "displayTitle 为空时优先回退 branchDescription")

        print("▶ 4. 分支树多仓 main 主线节点模型校验（LunaMindmapBranch）")
        let repoA = LunaProjectRepoSummary(
            repoId: "demo-client",
            label: "客户端仓库",
            defaultBranch: "main",
            available: true,
            latestReleaseBuild: "2026121004",
            mainline: LunaProjectMainline(
                branchName: "main",
                latestCommitSummary: "优化白板主线展示",
                latestReleaseBuild: "2026121004",
                status: "released",
                statusLabel: "已发版 · Build 2026121004",
                recentMergedSummaries: [
                    LunaMainlineMergedSummary(sha: "aaa1111", summary: "优化白板主线展示", isInLatestRelease: true),
                ]
            )
        )
        let repoB = LunaProjectRepoSummary(
            repoId: "demo-web",
            label: "网页端仓库",
            defaultBranch: "main",
            available: true,
            mainline: LunaProjectMainline(
                branchName: "main",
                latestCommitSummary: "新增看板缓存优化",
                unreleasedCommitCount: 2,
                status: "ready_to_release",
                statusLabel: "有 2 笔新合入 · 待发版",
                recentMergedSummaries: [
                    LunaMainlineMergedSummary(sha: "bbb2222", summary: "新增看板缓存优化", isInLatestRelease: false),
                ]
            )
        )
        let multiRepoBranch = LunaMindmapBranch(
            id: "proj-ov-demo-multi",
            kind: .project,
            title: "多仓示例项目",
            subtitle: "2 个仓库",
            completedCount: 0,
            pendingDecisionCount: 0,
            activeCount: 0,
            defaultExpanded: true,
            tasks: [],
            repoCount: 2,
            isProjectOverviewBranch: true,
            mainline: repoA.mainline,
            repos: [repoA, repoB]
        )
        expect(multiRepoBranch.hasMainlineTreeNode, "无活跃功能分支时依然展示 main 主线节点")
        expect(multiRepoBranch.mainlineRepos.count == 2, "多仓项目完整保留两个仓库各自的 main 状态")
        expect(multiRepoBranch.mainlineNodeId == "mainline-proj-ov-demo-multi", "主线节点 ID 生成规则稳定")
        expect(multiRepoBranch.mainlineRepos[1].mainline?.unreleasedCommitCount == 2, "第二仓库 main 待发版计数准确")

        let fallbackBranch = LunaMindmapBranch(
            id: "proj-ov-demo-single",
            kind: .project,
            title: "单仓示例项目",
            subtitle: "1 个仓库",
            completedCount: 0,
            pendingDecisionCount: 0,
            activeCount: 0,
            defaultExpanded: true,
            tasks: [],
            isProjectOverviewBranch: true,
            mainline: releasedMainline,
            repos: []
        )
        expect(
            fallbackBranch.hasMainlineTreeNode && fallbackBranch.mainlineRepos.count == 1,
            "旧格式无 repo.mainline 时自动兜底生成单仓主线条目"
        )

        print("\n运行期真解码单测汇总：通过 \(passed) 项，失败 \(failed) 项")
        if failed > 0 {
            exit(1)
        }
    }
}
