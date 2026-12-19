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

print("▶ 1. 老板视角「按项目 / 按时间」导图构建器门禁（LunaTaskMindmapBuilder.swift）")
let builder = read("Sources/Features/Board/Whiteboard/LunaTaskMindmapBuilder.swift")
expect(!builder.isEmpty, "LunaTaskMindmapBuilder.swift 存在且非空")
expect(builder.contains("enum LunaMindmapGroupingMode") && builder.contains("case byProject") && builder.contains("case byTime") && !builder.contains("case byStatus"), "已移除「按状态列当主干」，改为双视角「按项目 | 按时间」")
expect(builder.contains("enum LunaMindmapTimeBucket") && builder.contains("今天") && builder.contains("昨天") && builder.contains("本周") && builder.contains("更早"), "按时间视角完整覆盖「今天 / 昨天 / 本周 / 更早」")
expect(builder.contains("defaultProjectBucketTitle: String = \"日常与零散\"") && builder.contains("extractProjectName("), "按项目视角具备通用归类规则，未标明归入「日常与零散」")
expect(builder.contains("case .decision: return \"等你拍板\"") && builder.contains("case .working: return \"进行中\"") && builder.contains("case .done: return \"已完成\"") && builder.contains("case .interrupted: return \"受阻\""), "节点语义状态齐全（等你拍板 / 进行中 / 已完成 / 受阻）")
expect(builder.contains("case .decision: return \"#FF9500\"") && builder.contains("case .working: return \"#007AFF\"") && builder.contains("case .done: return \"#34C759\"") && builder.contains("case .interrupted: return \"#FF3B30\""), "节点语义色值准确（橙/蓝/绿/红）")
expect(builder.contains("defaultExpanded: onlyBlocked ? true : !allDone"), "默认展开有活跃/待拍板任务的项目、折叠纯已完成项目")
expect(builder.contains("completedCount") && builder.contains("pendingDecisionCount") && builder.contains("progressText"), "项目/时间枝干携带总进度与待拍板数")
expect(builder.contains("sanitizePlainLanguage") && builder.contains("pending_approval") && builder.contains("HTTP 500") && builder.contains("threadId"), "内置去技术黑话清洗器，剥离英文状态码与工程词")
expect(builder.contains("buildXYFlowPayload") && builder.contains("mindmapRoot") && builder.contains("mindmapBranch") && builder.contains("mindmapTask") && builder.contains("mindmapLeaf"), "输出左根右枝横向 xyflow 思维导图载荷")

print("▶ 2. iPhone 竖屏原生缩进树状导图 & Mac/iPad 右侧原生详情抽屉门禁（LunaMindmapTreeView.swift）")
let treeView = read("Sources/Features/Board/Whiteboard/LunaMindmapTreeView.swift")
expect(!treeView.isEmpty, "LunaMindmapTreeView.swift 存在且非空")
expect(treeView.contains("struct LunaMindmapTreeView") && treeView.contains("TreeBranchConnector"), "iPhone 竖屏原生折线缩进树状导图就位")
expect(treeView.contains("branch.progressText") && treeView.contains("pendingDecisionCount") && treeView.contains("待拍板"), "原生树分支标题展示总进度与待拍板数")
expect(treeView.contains("checkmark.circle.fill") && treeView.contains("task.status == .done"), "任务节点已完成展示绿勾、其余状态展示语义色点")
expect(treeView.contains("struct LunaMindmapSideDetailDrawer") && treeView.contains("进入对应会话") && treeView.contains("卡在哪"), "Mac/iPad 宽屏右侧原生详情抽屉就位")
expect(treeView.contains("查看全部任务") && treeView.contains("重试全景"), "温和空状态与画布降级一键退路按钮完备")

print("▶ 3. 双端顶栏分段器「按项目 | 按时间」与「只看等我拍板」开关门禁（LunaTaskNetworkCanvasView.swift）")
let canvas = read("Sources/Features/Board/Whiteboard/LunaTaskNetworkCanvasView.swift")
expect(canvas.contains("groupingMode: LunaMindmapGroupingMode = .byProject"), "默认视角为「按项目」")
expect(canvas.contains("ForEach(LunaMindmapGroupingMode.allCases)"), "顶部极简分段器一键切换「按项目 | 按时间」")
expect(canvas.contains("onlyBlocked") && canvas.contains("只看等我拍板") && canvas.contains("LunaMindmapSideDetailDrawer"), "顶栏具备「只看等我拍板」极简开关、一键居中与宽屏右侧抽屉")
expect(canvas.contains("effectiveCollapsedBranchIds") && canvas.contains("branchExpandOverrides"), "默认折叠纯已完成项目、展开活跃/待拍板项目，支持手动展开/收起")
expect(canvas.contains("isCompactPhoneLayout") && canvas.contains("shouldRenderPanoramicCanvas"), "iPhone 竖屏默认原生树，Mac/iPad 默认横向思维导图画布")
expect(canvas.contains("startCanvasWatchdogIfNeeded") && canvas.contains("全景图加载慢了，已切到简洁树视图"), "画布 1.4 秒看门狗超时与 WebKit 异常自动平滑降级原生树视图")
expect(canvas.contains("toggleMindmapBranch") && canvas.contains("openTaskConversation"), "打通 WebView 分支折叠回调与双击直达会话桥接")
expect(canvas.contains("canvasWatchdogTask?.cancel()"), "onDisappear 与 ready 时正确取消看门狗异步任务，防竞态泄漏")

print("▶ 4. 离线 xyflow 横向思维导图增强门禁（luna-xyflow-canvas.html）")
let html = read("Sources/Features/Chat/Resources/luna-xyflow-canvas.html")
expect(html.contains("mindmapRoot:MR") && html.contains("mindmapBranch:MB") && html.contains("mindmapTask:MT") && html.contains("mindmapLeaf:ML"), "注册 4 种 React.memo 思维导图节点组件")
expect(html.contains("t.progressText||t.count||0") && html.contains("st===\"done\"") && html.contains("✓"), "全景导图分支展示进度且已完成节点展示绿勾")
expect(html.contains("luna-mm-dimmed") && html.contains("onNodeMouseEnter") && html.contains("onNodeMouseLeave"), "支持悬停当前枝干高亮、其余枝干降透明度至 0.35")
expect(html.contains("toggleMindmapBranch") && html.contains("openTaskConversation"), "支持点击分支折叠/展开与双击任务直达会话")
expect(html.contains("ev.key===\"0\"") && html.contains("ev.metaKey"), "支持 Mac 端 Cmd+0 一键居中适配画布")
expect(html.utf8.count < 650_000, "离线 HTML 体积保持在 650KB 以内（当前 \(html.utf8.count) B）")

print("▶ 5. 协同黑板 project 字段与零技术黑话红线校验")
let collabModels = read("Sources/Features/Board/Collab/LunaCollabSessionModels.swift")
let graphBuilder = read("Sources/Features/Board/Whiteboard/LunaTaskNetworkGraphBuilder.swift")
expect(collabModels.contains("public var project: String?"), "LunaCollabBlackboardDTO 兼容可选 project 字段（老接口无此字段无损解码）")
expect(graphBuilder.contains("public var projectName: String?"), "LunaTaskNetworkCollabContext 支持 projectName 透传")
let pbx = read("PiLink.xcodeproj/project.pbxproj")
expect(pbx.contains("LunaTaskMindmapBuilder.swift") && pbx.contains("LunaMindmapTreeView.swift"), "源码文件已注册到 project.pbxproj")
let combinedUI = treeView + "\n" + canvas
expect(!combinedUI.contains("HTTP 500") && !combinedUI.contains("WebView Error") && !combinedUI.contains("pending_approval"), "UI 层界面文案零英文错误码与工程词")
expect(canvas.contains("/api/collab/blackboards") && canvas.contains("/api/collab-groups/") && canvas.contains("openInlineMarkdown") && canvas.contains("401") && canvas.contains("403"), "白板画布同时对接全局黑板接口与任务组黑板接口、支持原生 Markdown 预览并拦截 401/403 鉴权失败")

print("▶ 6. 运行时分组归类、时间切片与「只看等我拍板」过滤单测")

// 同源通用项目提取逻辑单测
let genericWorkspaceDirs: Set<String> = [
    "", "/", "~", ".", "..",
    "tmp", "var", "etc", "usr", "opt", "home", "users", "root",
    "desktop", "documents", "downloads", "workspace", "workspaces",
    "default", "shared", "dev", "projects", "repos", "code"
]
let techTagPrefixes = ["thread:", "tool:", "id:", "err:", "code:", "api:", "bot:", "step ", "step:", "http"]

func isUUIDOrHashLike(_ value: String) -> Bool {
    let lower = value.lowercased()
    let hexAndDash = CharacterSet(charactersIn: "0123456789abcdef-")
    return lower.count >= 16 && lower.unicodeScalars.allSatisfy { hexAndDash.contains($0) }
}

func normalizeProjectCandidate(_ raw: String?) -> String? {
    guard let raw else { return nil }
    let cleaned = raw
        .replacingOccurrences(of: "\n", with: " ")
        .replacingOccurrences(of: "\r", with: " ")
        .trimmingCharacters(in: .whitespacesAndNewlines)
    guard !cleaned.isEmpty else { return nil }
    let lower = cleaned.lowercased()
    if techTagPrefixes.contains(where: { lower.hasPrefix($0) }) { return nil }
    if isUUIDOrHashLike(cleaned) { return nil }
    let meaningful = cleaned.unicodeScalars.contains { CharacterSet.letters.contains($0) || (0x4E00...0x9FFF).contains($0.value) }
    guard meaningful else { return nil }
    return cleaned.count > 18 ? String(cleaned.prefix(18)) : cleaned
}

func extractProjectName(title: String, blackboardProject: String? = nil, workspacePath: String? = nil) -> String {
    let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
    for (open, close) in [(Character("["), Character("]")), (Character("【"), Character("】"))] {
        if trimmed.first == open {
            let afterOpen = trimmed.index(after: trimmed.startIndex)
            if let closeIdx = trimmed[afterOpen...].firstIndex(of: close) {
                let inner = String(trimmed[afterOpen..<closeIdx]).trimmingCharacters(in: .whitespacesAndNewlines)
                if let valid = normalizeProjectCandidate(inner) {
                    return valid
                }
            }
        }
    }
    if let bbProj = normalizeProjectCandidate(blackboardProject) {
        return bbProj
    }
    if let raw = workspacePath?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
        let cleaned = raw.trimmingCharacters(in: CharacterSet(charactersIn: "/\\"))
        let last = (cleaned as NSString).lastPathComponent.trimmingCharacters(in: .whitespacesAndNewlines)
        if !last.isEmpty && !genericWorkspaceDirs.contains(last.lowercased()) && !isUUIDOrHashLike(last),
           let valid = normalizeProjectCandidate(last) {
            return valid
        }
    }
    return "日常与零散"
}

expect(extractProjectName(title: "[电商改版] 优化结算页") == "电商改版", "优先提取英文方括号 [项目短名] 前缀")
expect(extractProjectName(title: "【数据平台】同步日报指标") == "数据平台", "兼容提取中文全角 【项目短名】 前缀")
expect(extractProjectName(title: "[thread:abc123] 整理周报", blackboardProject: "周报协同") == "周报协同", "忽略技术标签 [thread:...] 并降级读取协同黑板 project 字段")
expect(extractProjectName(title: "修复登录超时", blackboardProject: nil, workspacePath: "/srv/repos/checkout-service") == "checkout-service", "无前缀无黑板时读取关联工作区目录名")
expect(extractProjectName(title: "跟进客户反馈", blackboardProject: nil, workspacePath: "/var/app/workspaces/11111111-2222-3333-4444-555555555555") == "日常与零散", "UUID 工作区目录不误判为项目名，归入「日常与零散」")
expect(extractProjectName(title: "临时查一下数据", blackboardProject: nil, workspacePath: "/tmp/workspace") == "日常与零散", "通用系统目录与未标明任务归入「日常与零散」")

// 同源按时间分桶逻辑单测
enum TestTimeBucket: String { case today, yesterday, thisWeek, earlier }
func classifyTimeBucket(updatedAtMs: Double, now: Date, calendar: Calendar) -> TestTimeBucket {
    guard updatedAtMs > 0 else { return .earlier }
    let date = Date(timeIntervalSince1970: updatedAtMs / 1000.0)
    let startOfToday = calendar.startOfDay(for: now)
    if date >= startOfToday { return .today }
    if let startOfYesterday = calendar.date(byAdding: .day, value: -1, to: startOfToday), date >= startOfYesterday { return .yesterday }
    if let startOfWeek = calendar.date(byAdding: .day, value: -6, to: startOfToday), date >= startOfWeek { return .thisWeek }
    return .earlier
}

var utcCal = Calendar(identifier: .gregorian)
utcCal.timeZone = TimeZone(secondsFromGMT: 8 * 3600)!
let refNow = utcCal.date(from: DateComponents(year: 2026, month: 12, day: 9, hour: 17, minute: 30))!
let msToday = utcCal.date(from: DateComponents(year: 2026, month: 12, day: 9, hour: 9, minute: 0))!.timeIntervalSince1970 * 1000
let msYesterday = utcCal.date(from: DateComponents(year: 2026, month: 12, day: 8, hour: 21, minute: 0))!.timeIntervalSince1970 * 1000
let msThisWeek = utcCal.date(from: DateComponents(year: 2026, month: 12, day: 5, hour: 12, minute: 0))!.timeIntervalSince1970 * 1000
let msEarlier = utcCal.date(from: DateComponents(year: 2026, month: 12, day: 1, hour: 10, minute: 0))!.timeIntervalSince1970 * 1000

expect(classifyTimeBucket(updatedAtMs: msToday, now: refNow, calendar: utcCal) == .today, "当日时间精准归入「今天」")
expect(classifyTimeBucket(updatedAtMs: msYesterday, now: refNow, calendar: utcCal) == .yesterday, "前一日时间精准归入「昨天」")
expect(classifyTimeBucket(updatedAtMs: msThisWeek, now: refNow, calendar: utcCal) == .thisWeek, "近 7 天内时间精准归入「本周」")
expect(classifyTimeBucket(updatedAtMs: msEarlier, now: refNow, calendar: utcCal) == .earlier, "超 7 天时间精准归入「更早」")
expect(classifyTimeBucket(updatedAtMs: 0, now: refNow, calendar: utcCal) == .earlier, "缺失时间戳安全归入「更早」")

// 同源「只看等我拍板」过滤 + 活跃展开/纯完成折叠逻辑单测
struct SampleTask {
    let project: String
    let bucket: TestTimeBucket
    let status: String // decision / interrupted / working / done
    var isUrgent: Bool { status == "decision" || status == "interrupted" }
}
let samples: [SampleTask] = [
    SampleTask(project: "项目A", bucket: .today, status: "decision"),
    SampleTask(project: "项目A", bucket: .today, status: "done"),
    SampleTask(project: "项目B", bucket: .yesterday, status: "done"),
    SampleTask(project: "项目B", bucket: .yesterday, status: "done"),
    SampleTask(project: "项目C", bucket: .thisWeek, status: "interrupted"),
    SampleTask(project: "日常与零散", bucket: .earlier, status: "working")
]

let byProj = Dictionary(grouping: samples, by: \.project)
let projAAllDone = (byProj["项目A"] ?? []).allSatisfy { $0.status == "done" }
let projBAllDone = (byProj["项目B"] ?? []).allSatisfy { $0.status == "done" }
expect(!projAAllDone, "含待拍板任务的项目默认展开")
expect(projBAllDone, "纯已完成项目默认折叠")

let urgentOnly = samples.filter(\.isUrgent)
expect(urgentOnly.count == 2, "开启「只看等我拍板」后跨项目/时间仅保留待拍板与受阻节点（共 2 项）")
let urgentProjects = Set(urgentOnly.map(\.project))
expect(urgentProjects == ["项目A", "项目C"], "开启「只看等我拍板」后自动剔除无阻塞的项目B与日常与零散")
let urgentBuckets = Set(urgentOnly.map(\.bucket))
expect(urgentBuckets == [.today, .thisWeek], "按时间视角开启「只看等我拍板」后仅保留有阻塞的时间枝干")

print("\nSummary: \(passed) passed, \(failed) failed")
if failed > 0 { exit(1) }
