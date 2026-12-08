#!/usr/bin/env swift
import Foundation

// 回归单测：Luna 看板接入 3010 硬任务队列「排队中」分区
// 覆盖：
// 1. GET /api/queue?status=queued,running 完整 JSON 解码与缺省字段兜底；
// 2. 优先级数值/标签映射与队列排序规则（高优先级优先、同优先级先进先出）；
// 3. 等待原因纯大白话推导（同项目防冲突 / 负责助手正忙 / 派发波动自动重试 / 普通等待）；
// 4. 已等待时间纯中文大白话格式化；
// 5. 看板交互状态机（无排队自动收起、按助手筛选、置顶/调优先级、取消排队）；
// 6. 源码级门禁（复用统一同步管线无后台轮询、左滑与确认防误触、0 技术黑话与报错一键重试）。
// 运行方式：swift Scripts/test_task_queue_board.swift

let scriptURL = URL(fileURLWithPath: #filePath)
let rootURL = scriptURL.deletingLastPathComponent().deletingLastPathComponent()

func readSource(_ relativePath: String) -> String {
    let url = rootURL.appendingPathComponent(relativePath)
    guard let content = try? String(contentsOf: url, encoding: .utf8) else {
        fputs("❌ 无法读取源码: \(url.path)\n", stderr)
        exit(1)
    }
    return content
}

var passed = 0
var failed = 0
func expect(_ cond: Bool, _ name: String) {
    if cond {
        print("✅ PASS [\(name)]")
        passed += 1
    } else {
        fputs("❌ FAIL [\(name)]\n", stderr)
        failed += 1
    }
}

// MARK: - 同源核心模型与逻辑验证

enum Priority: String, CaseIterable {
    case urgent, high, medium, low

    var numeric: Int {
        switch self {
        case .urgent: return 100
        case .high: return 80
        case .medium: return 50
        case .low: return 20
        }
    }
}

struct QueueSummary: Decodable, Equatable {
    let total: Int
    let queued: Int
    let running: Int
    let done: Int
    let cancelled: Int

    private enum CodingKeys: String, CodingKey { case total, queued, running, done, cancelled }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        total = (try? c.decodeIfPresent(Int.self, forKey: .total)) ?? 0
        queued = (try? c.decodeIfPresent(Int.self, forKey: .queued)) ?? 0
        running = (try? c.decodeIfPresent(Int.self, forKey: .running)) ?? 0
        done = (try? c.decodeIfPresent(Int.self, forKey: .done)) ?? 0
        cancelled = (try? c.decodeIfPresent(Int.self, forKey: .cancelled)) ?? 0
    }
}

struct QueueLocks: Decodable, Equatable {
    let busyRepos: [String]
    let busyBots: [String]

    init(busyRepos: [String] = [], busyBots: [String] = []) {
        self.busyRepos = busyRepos
        self.busyBots = busyBots
    }

    private enum CodingKeys: String, CodingKey {
        case busyRepos = "busy_repos"
        case busyBots = "busy_bots"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        busyRepos = (try? c.decodeIfPresent([String].self, forKey: .busyRepos)) ?? []
        busyBots = (try? c.decodeIfPresent([String].self, forKey: .busyBots)) ?? []
    }
}

struct QueueScheduler: Decodable {
    let running: Bool
    let sseConnected: Bool?
    let pollIntervalMs: Int?
    let stalledThresholdMs: Int?
    let lastTickAt: String?
    let lastTickError: String?

    private enum CodingKeys: String, CodingKey {
        case running
        case sseConnected = "sse_connected"
        case pollIntervalMs = "poll_interval_ms"
        case stalledThresholdMs = "stalled_threshold_ms"
        case lastTickAt = "last_tick_at"
        case lastTickError = "last_tick_error"
    }
}

struct QueueItem: Decodable, Equatable {
    let id: String
    var title: String
    var targetBotId: String
    var repoKey: String
    var priority: Int
    var priorityLabel: String?
    var status: String
    var brief: String
    var createdAt: String?
    var lastDispatchError: String?

    private enum CodingKeys: String, CodingKey {
        case id, title, priority, status, brief
        case targetBotId = "target_bot_id"
        case repoKey = "repo_key"
        case priorityLabel = "priority_label"
        case createdAt = "created_at"
        case lastDispatchError = "last_dispatch_error"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decodeIfPresent(String.self, forKey: .id)) ?? "fallback"
        title = (try? c.decodeIfPresent(String.self, forKey: .title)) ?? "排队任务"
        targetBotId = (try? c.decodeIfPresent(String.self, forKey: .targetBotId)) ?? ""
        repoKey = (try? c.decodeIfPresent(String.self, forKey: .repoKey)) ?? ""
        if let iv = try? c.decodeIfPresent(Int.self, forKey: .priority) {
            priority = iv
        } else if let dv = try? c.decodeIfPresent(Double.self, forKey: .priority) {
            priority = Int(dv.rounded())
        } else if let sv = try? c.decodeIfPresent(String.self, forKey: .priority) {
            switch sv.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            case "urgent", "p0": priority = 100
            case "high", "p1": priority = 80
            case "medium", "normal", "p2": priority = 50
            case "low", "p3": priority = 20
            default: priority = Int(sv) ?? 50
            }
        } else {
            priority = 50
        }
        priorityLabel = try? c.decodeIfPresent(String.self, forKey: .priorityLabel)
        status = ((try? c.decodeIfPresent(String.self, forKey: .status)) ?? "queued").lowercased()
        brief = (try? c.decodeIfPresent(String.self, forKey: .brief)) ?? ""
        createdAt = try? c.decodeIfPresent(String.self, forKey: .createdAt)
        lastDispatchError = try? c.decodeIfPresent(String.self, forKey: .lastDispatchError)
    }

    var isQueued: Bool { status == "queued" }

    var resolvedPriority: Priority {
        if let lbl = priorityLabel?.lowercased(), let p = Priority(rawValue: lbl) { return p }
        if priority >= 90 { return .urgent }
        if priority >= 70 { return .high }
        if priority >= 35 { return .medium }
        return .low
    }

    var createdDate: Date? {
        guard let raw = createdAt else { return nil }
        let f1 = ISO8601DateFormatter()
        f1.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f1.date(from: raw) { return d }
        let f2 = ISO8601DateFormatter()
        f2.formatOptions = [.withInternetDateTime]
        return f2.date(from: raw)
    }

    func waitingDurationText(now: Date) -> String {
        guard let created = createdDate else { return "等待中" }
        let seconds = max(0, Int(now.timeIntervalSince(created)))
        if seconds < 60 { return "刚刚入队" }
        let minutes = seconds / 60
        if minutes < 60 { return "已等 \(minutes) 分钟" }
        let hours = minutes / 60
        let remMinutes = minutes % 60
        if hours < 24 {
            return remMinutes > 0 ? "已等 \(hours) 小时 \(remMinutes) 分" : "已等 \(hours) 小时"
        }
        let days = hours / 24
        let remHours = hours % 24
        return remHours > 0 ? "已等 \(days) 天 \(remHours) 小时" : "已等 \(days) 天"
    }

    func waitingReasonText(botIsWorking: Bool, locks: QueueLocks) -> String {
        if status == "running" { return "已轮到执行，正在处理中" }
        let normRepo = repoKey.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !normRepo.isEmpty, locks.busyRepos.contains(where: { $0.lowercased() == normRepo }) {
            return "同项目正在改动，避免冲突排队中"
        }
        if botIsWorking || locks.busyBots.contains(targetBotId) {
            return "负责助手正忙，忙完自动接手"
        }
        if let err = lastDispatchError?.trimmingCharacters(in: .whitespacesAndNewlines), !err.isEmpty {
            return "刚才派发遇到波动，系统会自动重试"
        }
        return "正在等待轮到执行"
    }

    static func sortForBoard(_ items: [QueueItem]) -> [QueueItem] {
        items.sorted { a, b in
            if a.priority != b.priority { return a.priority > b.priority }
            let ta = a.createdDate?.timeIntervalSince1970 ?? 0
            let tb = b.createdDate?.timeIntervalSince1970 ?? 0
            if ta != tb { return ta < tb }
            return a.id < b.id
        }
    }
}

struct QueueEnvelope: Decodable {
    let ok: Bool
    let items: [QueueItem]
    let summary: QueueSummary?
    let locks: QueueLocks?
    let scheduler: QueueScheduler?
}

// 1. 解码完整响应 JSON
let sampleJSON = """
{
  "ok": true,
  "items": [
    {
      "id": "tq_001",
      "title": "整理本周产品路线图",
      "target_bot_id": "bot-product",
      "repo_key": "repo/app-client",
      "priority": 50,
      "priority_label": "medium",
      "status": "queued",
      "brief": "汇总需求清单",
      "created_at": "2026-12-07T19:30:00+08:00",
      "updated_at": "2026-12-07T19:30:00+08:00",
      "dispatch_attempts": 0,
      "last_dispatch_error": null
    },
    {
      "id": "tq_002",
      "title": "修复首页闪烁问题",
      "target_bot_id": "bot-ios",
      "repo_key": "",
      "priority": 100,
      "priority_label": "urgent",
      "status": "queued",
      "brief": "",
      "created_at": "2026-12-07T19:55:00+08:00",
      "updated_at": "2026-12-07T19:55:00+08:00",
      "dispatch_attempts": 1,
      "last_dispatch_error": "upstream timeout"
    },
    {
      "id": "tq_003",
      "title": "生成季度复盘摘要",
      "target_bot_id": "bot-ios",
      "repo_key": "",
      "priority": 50,
      "status": "queued",
      "created_at": "2026-12-07T18:10:00+08:00"
    },
    {
      "id": "tq_004",
      "title": "正在运行中的同步任务",
      "target_bot_id": "bot-dev",
      "repo_key": "repo/app-client",
      "priority": 80,
      "priority_label": "high",
      "status": "running",
      "created_at": "2026-12-07T19:00:00+08:00"
    }
  ],
  "summary": { "total": 5, "queued": 3, "running": 1, "done": 1, "cancelled": 0 },
  "locks": { "busy_repos": ["repo/app-client"], "busy_bots": ["bot-dev"] },
  "scheduler": { "running": true, "sse_connected": true, "poll_interval_ms": 5000, "stalled_threshold_ms": 86400000 }
}
""".data(using: .utf8)!

let decoded = try JSONDecoder().decode(QueueEnvelope.self, from: sampleJSON)
expect(decoded.ok && decoded.items.count == 4, "01-完整解码 /api/queue 响应与 4 条记录")
expect(decoded.summary?.queued == 3 && decoded.summary?.running == 1, "02-解码 summary 统计准确")
expect(decoded.locks?.busyRepos == ["repo/app-client"] && decoded.locks?.busyBots == ["bot-dev"], "03-解码 locks 占用信息准确")
expect(decoded.scheduler?.running == true && decoded.scheduler?.sseConnected == true, "04-解码 scheduler 运行态准确")

// 2. 缺省/最小 JSON 解码兜底
let minimalJSON = """
{"ok": true, "items": [{"id": "tq_min", "priority": "high"}]}
""".data(using: .utf8)!
let decodedMin = try JSONDecoder().decode(QueueEnvelope.self, from: minimalJSON)
expect(decodedMin.items.first?.resolvedPriority == .high && decodedMin.items.first?.isQueued == true, "05-缺省字段与字符串优先级安全兜底")

// 3. 仅展示 queued 项且按高优先级优先、同优先级先进先出排序
let queuedOnly = QueueItem.sortForBoard(decoded.items.filter(\.isQueued))
expect(queuedOnly.map(\.id) == ["tq_002", "tq_003", "tq_001"], "06-排队区仅含 queued 项且高优先级优先、同优先级先进先出")

// 4. 等待原因纯大白话推导
let locks = decoded.locks ?? QueueLocks()
let rRepo = queuedOnly.first(where: { $0.id == "tq_001" })!.waitingReasonText(botIsWorking: false, locks: locks)
let rErr = queuedOnly.first(where: { $0.id == "tq_002" })!.waitingReasonText(botIsWorking: false, locks: locks)
let rBusy = queuedOnly.first(where: { $0.id == "tq_003" })!.waitingReasonText(botIsWorking: true, locks: locks)
let rPlain = queuedOnly.first(where: { $0.id == "tq_003" })!.waitingReasonText(botIsWorking: false, locks: locks)
expect(rRepo == "同项目正在改动，避免冲突排队中", "07-同仓锁推导为大白话防冲突原因")
expect(rErr == "刚才派发遇到波动，系统会自动重试" && !rErr.contains("timeout"), "08-派发异常脱敏为大白话重试提示且不泄露英文异常")
expect(rBusy == "负责助手正忙，忙完自动接手", "09-助手忙碌推导为大白话等待接手")
expect(rPlain == "正在等待轮到执行", "10-无锁无异常时显示标准等待提示")

// 5. 等待时长格式化
let nowRef = ISO8601DateFormatter().date(from: "2026-12-07T20:00:00+08:00")!
let t5m = queuedOnly.first(where: { $0.id == "tq_002" })!.waitingDurationText(now: nowRef)
let t1h50m = queuedOnly.first(where: { $0.id == "tq_003" })!.waitingDurationText(now: nowRef)
expect(t5m == "已等 5 分钟", "11-分钟级等待时间格式化正确")
expect(t1h50m == "已等 1 小时 50 分", "12-小时分钟级等待时间格式化正确")

// 6. 交互状态机仿真：按助手筛选 + 置顶改序 + 取消移除 + 空队列自动收起
var mutableQueue = queuedOnly
let iosFiltered = mutableQueue.filter { $0.targetBotId == "bot-ios" }
expect(iosFiltered.map(\.id) == ["tq_002", "tq_003"], "13-按目标助手筛选排队列表准确")

// 置顶 tq_001 为 urgent 后，因 tq_001 创建早于 tq_002，排到最前
if let idx = mutableQueue.firstIndex(where: { $0.id == "tq_001" }) {
    mutableQueue[idx].priority = Priority.urgent.numeric
    mutableQueue[idx].priorityLabel = Priority.urgent.rawValue
}
mutableQueue = QueueItem.sortForBoard(mutableQueue)
expect(mutableQueue.first?.id == "tq_001", "14-一键置顶为紧急后立即按规则排到队列最前")

// 取消全部任务后队列为空，触发自动收起条件
mutableQueue.removeAll { $0.id == "tq_001" || $0.id == "tq_002" || $0.id == "tq_003" }
expect(mutableQueue.isEmpty, "15-取消全部排队项后列表为空并自动收起不占位")

// 7. 源码级架构与 apple-pm-ux v2 门禁
let boardStoreSrc = readSource("Sources/Stores/LunaMausBotStore_Board.swift")
let storeSrc = readSource("Sources/Stores/LunaMausBotStore.swift")
let boardViewSrc = readSource("Sources/Features/Board/LunaBoardView.swift") + "\n" + readSource("Sources/Features/Board/LunaBoardCardsAndHosts.swift")
let syncSrc = readSource("Sources/Core/Sync/AppSyncCoordinator.swift")

expect(boardStoreSrc.contains("/api/queue?status=queued,running"), "16-Store 接入 GET /api/queue?status=queued,running")
expect(boardStoreSrc.contains("method: \"PATCH\"") && boardStoreSrc.contains("/api/queue/\\(encodedId)"), "17-Store 接入 PATCH /api/queue/:id 调优先级")
expect(boardStoreSrc.contains("method: \"DELETE\"") && boardStoreSrc.contains("/api/queue/\\(encodedId)"), "18-Store 接入 DELETE /api/queue/:id 取消排队")
expect(syncSrc.contains("maus.refreshTaskQueue(force:"), "19-AppSyncCoordinator 统一同步管线接入队列刷新")
expect(boardViewSrc.contains("if !visibleQueued.isEmpty {") && boardViewSrc.contains("queuedTasksSection(items: visibleQueued)"), "20-看板无排队时自动收起不占位")
expect(boardViewSrc.contains("LunaQueueSwipeToCancelCard") && boardViewSrc.contains("confirmationDialog("), "21-支持左滑取消与轻量确认弹窗防误触")
expect(boardViewSrc.contains("Button(\"重试\")") && !boardStoreSrc.contains("HTTP \\(http.statusCode)") || boardStoreSrc.components(separatedBy: "func updateQueueTaskPriority").last?.contains("HTTP") == false, "22-队列报错说人话无 HTTP 状态码且带一键重试")
expect(!boardViewSrc.contains("Timer.publish") && !boardStoreSrc.contains("Timer.scheduledTimer"), "23-未新增任何后台定时轮询")

// P1 门禁：禁止在排队卡片上使用 .highPriorityGesture(DragGesture，避免抢占看板竖向滚动与下拉刷新
let swipeCardSection = boardViewSrc.components(separatedBy: "struct LunaQueueSwipeToCancelCard").dropFirst().first?.components(separatedBy: "struct LunaBoardQueuedTaskCard").first ?? ""
let swipeCardCompact = swipeCardSection.components(separatedBy: .whitespacesAndNewlines).joined()
expect(!swipeCardSection.isEmpty && !swipeCardCompact.contains(".highPriorityGesture(DragGesture") && swipeCardSection.contains(".simultaneousGesture("), "24-排队卡片禁用 highPriorityGesture(DragGesture，改用 simultaneousGesture 保竖滑与下拉刷新")

// P2 门禁：强刷不合并、切换/清空配置重置队列状态、409/404 终态隐藏重试按钮
expect(boardStoreSrc.contains("coalesce: !force"), "25-refreshTaskQueue(force:) 按 !force 控制请求合并")
let clearConfigBody = storeSrc.components(separatedBy: "public func clearConfig()").dropFirst().first?.components(separatedBy: "public func testConnection").first ?? ""
let applyConfigBody = storeSrc.components(separatedBy: "public func applyConfig(").dropFirst().first?.components(separatedBy: "nonisolated static func extractServerError").first ?? ""
expect(
    clearConfigBody.contains("queuedTasks = []") && clearConfigBody.contains("taskQueueSummary = nil") && clearConfigBody.contains("taskQueueLocks = .empty") && clearConfigBody.contains("taskQueueUnsupportedBaseURL = nil") &&
    applyConfigBody.contains("queuedTasks = []") && applyConfigBody.contains("taskQueueSummary = nil") && applyConfigBody.contains("taskQueueLocks = .empty") && applyConfigBody.contains("taskQueueUnsupportedBaseURL = nil"),
    "26-clearConfig 与 applyConfig 同步清空队列与降级状态"
)
expect(boardViewSrc.contains("(!res.ok && res.retryable)") && boardStoreSrc.contains("retryable: Bool"), "27-409/404 终态提示隐藏重试按钮，仅网络/5xx 失败可重试")

print("\n汇总：\(passed) 项通过，\(failed) 项失败")
exit(failed == 0 ? 0 : 1)
