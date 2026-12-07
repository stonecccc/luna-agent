import SwiftUI
import OSLog

// MARK: - 1. 统一轻量级专属工作台会话模式定义

enum LunaChatWorkspaceMode: String, CaseIterable, Identifiable, Equatable {
    case standard = "standard", videoStudio = "video_studio", businessFinance = "business_finance"
    case meetingMinutes = "meeting_minutes", opsConsole = "ops_console", releaseDesk = "release_desk"

    var id: String { rawValue }

    /// 除标准聊天外的 5 大专属工作台
    static var specializedModes: [LunaChatWorkspaceMode] {
        [.meetingMinutes, .videoStudio, .businessFinance, .opsConsole, .releaseDesk]
    }

    /// 通用消费级工作台（陌生新用户默认开启）
    var isGeneralConsumerMode: Bool {
        self == .meetingMinutes || self == .videoStudio
    }

    /// 专业行业级工作台（默认按服务端能力清单开启，或由用户在设置页手动开启）
    var isProMode: Bool {
        self == .businessFinance || self == .opsConsole || self == .releaseDesk
    }

    var settingsSubtitle: String {
        switch self {
        case .standard: return "通用聊天对话"
        case .meetingMinutes: return "一键录音、转写音频并整理会议纪要与待办"
        case .videoStudio: return "全屏画布分镜审片、定点修帧与成片制作台"
        case .businessFinance: return "按周期、往来对象筛选订单、营收与账务"
        case .opsConsole: return "巡检服务器、告警、算力与网络通道状态"
        case .releaseDesk: return "跟踪编译打包、测试分发与版本上架进度"
        }
    }

    var displayName: String {
        switch self {
        case .standard: return "标准聊天"; case .videoStudio: return "视频工坊"; case .businessFinance: return "经营查数舱"
        case .meetingMinutes: return "会议纪要台"; case .opsConsole: return "运维控制台"; case .releaseDesk: return "发版工作台"
        }
    }
    var compactBadgeTitle: String? {
        switch self {
        case .standard: return nil; case .videoStudio: return "工坊"; case .businessFinance: return "查数舱"
        case .meetingMinutes: return "纪要台"; case .opsConsole: return "运维台"; case .releaseDesk: return "发版台"
        }
    }
    var symbolName: String {
        switch self {
        case .standard: return "bubble.left.and.bubble.right"; case .videoStudio: return "film.stack.fill"
        case .businessFinance: return "chart.bar.doc.horizontal.fill"; case .meetingMinutes: return "waveform.and.mic"
        case .opsConsole: return "server.rack"; case .releaseDesk: return "shippingbox.fill"
        }
    }
    var topStripTitle: String? {
        switch self {
        case .standard, .videoStudio: return nil; case .businessFinance: return "快捷筛选条"
        case .meetingMinutes: return "录音状态条"; case .opsConsole: return "巡检状态条"; case .releaseDesk: return "发版状态条"
        }
    }
    var accentColor: Color {
        switch self {
        case .standard, .videoStudio: return LunaColors.accent
        case .businessFinance: return Color(red: 0.16, green: 0.65, blue: 0.45)
        case .meetingMinutes: return Color(red: 0.90, green: 0.46, blue: 0.22)
        case .opsConsole: return Color(red: 0.16, green: 0.56, blue: 0.90)
        case .releaseDesk: return Color(red: 0.44, green: 0.42, blue: 0.92)
        }
    }
    func composerPlaceholder(botName: String) -> String {
        switch self {
        case .standard, .videoStudio: return "给 \(botName) 发消息…"
        case .businessFinance: return "输入客户、商品或想查的账务问题…"
        case .meetingMinutes: return "补充会议背景、粘贴纪要或直接点上方录音…"
        case .opsConsole: return "输入要排查的服务器、GPU、隧道或中转站问题…"
        case .releaseDesk: return "描述想改的功能或问题，也可先点上方传截图…"
        }
    }
}

// MARK: - 2. 通用行业关键词与会话上下文自动识别（高门槛 + 元讨论屏蔽 + 防抖粘性）

// BEGIN_WORKSPACE_DETECTOR_CORE
enum LunaWorkspaceIntentEngine {
    struct AttachmentInput {
        let name: String
        let mimeType: String
        let isVideo: Bool
    }

    struct MessageInput {
        let isUser: Bool
        let text: String
        let files: [AttachmentInput]
    }

    struct DetectionDecision: Equatable {
        let mode: LunaChatWorkspaceMode
        let reason: String
        let matchedTags: [String]
        let score: Int
        let scoreDelta: Int
    }

    /// 否定 / 修 Bug / 吐槽 / 元讨论屏蔽信号：命中即视为日常开发或总管对话，绝不误跳专属工作台
    static let metaSuppressionSignals: [String] = [
        "跳转逻辑", "自动跳转", "误跳", "乱跳", "无故跳", "又跳到", "跳到了",
        "跳到纪要台", "跳到视频工坊", "跳到查数舱", "跳到运维台", "跳到发版台",
        "不要跳", "别跳", "不触发", "工作台切换", "专属工作台", "专属界面", "收起专属",
        "按钮太大", "按钮改小", "排版太挤", "交互卡片", "卡片样式", "界面卡顿", "闪退", "崩溃",
        "修bug", "修 bug", "修复bug", "修复 bug", "改bug", "改 bug",
        "优化跳转", "重构跳转", "优化逻辑", "加单测", "跑单测", "自动化单测",
        "清理日志", "运维收口", "看板筛选", "看板待确认", "假待办", "零隐私", "双扫", "代码瘦身", "主线程热点"
    ]

    /// 局部否定词：若紧跟在对应场景词之前或同句否定该场景，压制对应模式加分
    static let meetingNegationSignals: [String] = [
        "不是纪要", "不是会议", "别进纪要", "不要纪要", "非会议", "不是录音", "别跳纪要", "不要跳纪要", "没开会"
    ]

    /// 健康咨询/健康打分语境：保持标准聊天，绝不误跳其他专属工作台
    static let healthContextSignals: [String] = [
        "苹果健康", "健康打分", "健康评分", "睡眠质量", "睡眠趋势", "心率趋势", "静息心率",
        "心率变异性", "hrv", "血氧", "运动趋势", "作息建议", "今日健康", "步数趋势"
    ]

    /// 简短延续/追问指令：已处于某工作台时保持粘性，不因窗口滑动突然弹回标准聊天
    static let shortContinuationCues: [String] = [
        "继续", "下一步", "好的", "可以", "行", "收到", "改一下", "调整一下", "再来一版",
        "再试一次", "导出", "发我", "确认", "通过", "开始", "执行", "按推荐", "再看看", "详细点"
    ]

    /// 高置信度业务意图短语（必须体现明确业务动作或专有流程，不靠单字或工作台名字碰瓷）
    static let contextStrongSignals: [(LunaChatWorkspaceMode, [String])] = [
        (.videoStudio, [
            "生成视频", "拍视频", "做视频", "做条视频", "做个视频", "视频方案", "视频生成", "视频剧本",
            "写剧本", "剧本分镜", "分镜脚本", "分镜提示词", "画面提示词", "定妆照", "定妆图",
            "选脸", "锁脸", "30秒半自动", "半自动停顿", "停顿点", "样片预演",
            "配音配乐", "情绪配音", "音频试演", "配音试演", "配音试听", "音色试听",
            "角色配音", "画外音", "口播视频", "剪辑视频", "剪辑出片", "拍大片", "拍短片",
            "生成短片", "生成大片", "ai视频", "ai大片", "ai短片", "运镜",
            "google flow", "flow生成", "flow视频", "veo", "kling", "可灵", "即梦", "sora", "runway"
        ]),
        (.businessFinance, [
            "查erp", "查 erp", "查公司erp", "查公司 erp", "进货价", "销售价", "采购价", "出货价",
            "查订单", "客户订单", "查采购", "查销售", "酒水进货", "酒水销售",
            "财务对账", "认款流水", "查认款", "核对账单", "查营收", "查毛利",
            "财务报表", "应收款", "应付款", "销售额", "利润表", "开单记录", "对一下账"
        ]),
        (.meetingMinutes, [
            "整理会议纪要", "生成会议纪要", "写会议纪要", "出会议纪要", "整理录音",
            "录音转写", "转写录音", "转写音频", "纪要整理", "纪要分流", "会议决策与待办",
            "提取会议决策", "提炼会议待办", "整理会议", "总结会议",
            "会议录音", "早会录音", "复盘会录音", "访谈录音", "纪要落库"
        ]),
        (.opsConsole, [
            "查服务器状态", "登录服务器", "云端gpu", "开gpu", "关gpu", "释放gpu",
            "重启中转站", "中转站报错", "隧道断了", "重启隧道", "查节点状态",
            "服务器巡检", "重启服务", "查容器日志", "算力实例", "comfyui实例"
        ]),
        (.releaseDesk, [
            "打包上传testflight", "推一版testflight", "推testflight", "推 testflight",
            "上传testflight", "打个ipa", "ios打包", "macos打包", "发一版testflight",
            "提审上架", "提交审核", "递增build号", "release打包", "xcode编译验签"
        ])
    ]

    /// 辅助软信号（单靠 1 个软信号永远无法突破触发门槛）
    static let contextSoftSignals: [(LunaChatWorkspaceMode, [String])] = [
        (.videoStudio, ["分镜", "定妆", "剪辑", "短片", "配音", "预演", "剧本", "成片", "口播", "旁白", "试演", "音色", "镜头", "画幅", "出片"]),
        (.businessFinance, ["erp", "财务", "账务", "毛利", "营收", "利润", "订单", "账单", "认款", "对账", "进销存", "流水", "应收", "应付"]),
        (.meetingMinutes, ["会议纪要", "纪要", "会议记录", "会议总结", "会议待办", "会议决策", "参会", "转写", "速记", "录音"]),
        (.opsConsole, ["gpu", "算力", "隧道", "节点", "容器", "巡检", "网关", "中转站"]),
        (.releaseDesk, ["testflight", "ipa", "dmg", "提审", "上架", "build号", "归档", "验签"])
    ]

    /// 纪要整理动作词（无强短语且无音频附件时，必须同时具备动作词 + 至少 2 个会议软信号才允许计为有效意图）
    static let meetingActionVerbs: [String] = [
        "整理", "转写", "提取", "提炼", "总结", "生成", "梳理", "分流", "导出", "汇总"
    ]

    /// 视频配音/试演音频特征词（用于区分「视频配音音频」与「会议录音音频」）
    static let videoAudioContextSignals: [String] = [
        "视频", "剧本", "分镜", "配音", "试演", "试听", "音色", "旁白", "口播", "画外音",
        "台词", "角色", "镜头", "成片", "短片", "大片", "flow", "veo", "tts", "voice", "dub", "narra"
    ]

    static let meetingAudioSignals: [String] = [
        "会议", "纪要", "录音", "转写", "速记", "访谈", "参会", "meeting", "minutes", "record", "memo"
    ]

    /// 助手长汇报特征（避免总管跨任务总结里顺口提到的词拉偏当前工作台）
    static let assistantSummaryCues: [String] = [
        "已办成", "进展汇报", "总结如下", "已完成以下", "巡检结果", "风险：", "未验证：", "需拍板："
    ]

    static let audioExts: Set<String> = ["m4a", "mp3", "wav", "aac", "ogg", "opus", "flac", "amr"]

    static func isAudioAttachment(_ item: AttachmentInput) -> Bool {
        if item.mimeType.lowercased().hasPrefix("audio/") { return true }
        let ext = (item.name as NSString).pathExtension.lowercased()
        return !ext.isEmpty && audioExts.contains(ext)
    }

    static func compactForMatching(_ lowerText: String) -> String {
        lowerText.replacingOccurrences(of: " ", with: "")
    }

    static func containsAny(_ signals: [String], in lowerText: String) -> Bool {
        let compact = compactForMatching(lowerText)
        return signals.contains { lowerText.contains($0) || compact.contains($0) }
    }

    static func isMetaOrSuppression(_ lowerText: String) -> Bool {
        guard !lowerText.isEmpty else { return false }
        return containsAny(metaSuppressionSignals, in: lowerText)
    }

    static func isHealthConsultation(_ lowerText: String) -> Bool {
        guard !lowerText.isEmpty else { return false }
        return containsAny(healthContextSignals, in: lowerText)
    }

    static func isShortContinuation(_ lowerText: String) -> Bool {
        let trimmed = lowerText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 18 else { return false }
        return shortContinuationCues.contains(where: trimmed.contains)
    }

    static func matchedSignals(for signals: [String], in lowerText: String, prefix: String, limit: Int = 5) -> [String] {
        guard !lowerText.isEmpty else { return [] }
        let compact = compactForMatching(lowerText)
        var out: [String] = []
        for s in signals where lowerText.contains(s) || compact.contains(s) {
            out.append("\(prefix):\(s)")
            if out.count >= limit { break }
        }
        return out
    }

    static func strongMatchCount(for mode: LunaChatWorkspaceMode, in lowerText: String) -> Int {
        guard let phrases = contextStrongSignals.first(where: { $0.0 == mode })?.1 else { return 0 }
        let compact = compactForMatching(lowerText)
        return phrases.reduce(0) { $0 + ((lowerText.contains($1) || compact.contains($1)) ? 1 : 0) }
    }

    static func softMatchCount(for mode: LunaChatWorkspaceMode, in lowerText: String) -> Int {
        guard let words = contextSoftSignals.first(where: { $0.0 == mode })?.1 else { return 0 }
        let compact = compactForMatching(lowerText)
        return words.reduce(0) { $0 + ((lowerText.contains($1) || compact.contains($1)) ? 1 : 0) }
    }

    /// 核心判定入口（便捷返回目标模式）
    static func detectMode(
        threadTitle: String?,
        messages: [MessageInput],
        currentMode: LunaChatWorkspaceMode = .standard
    ) -> LunaChatWorkspaceMode {
        detectDecision(threadTitle: threadTitle, messages: messages, currentMode: currentMode).mode
    }

    /// 结构化判定入口：返回目标模式 + 命中规则标签 + 置信分差，供切换日志与手动纠偏追踪使用
    static func detectDecision(
        threadTitle: String?,
        messages: [MessageInput],
        currentMode: LunaChatWorkspaceMode = .standard
    ) -> DetectionDecision {
        let cleanTitle = (threadTitle ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let recent = Array(messages.suffix(6)).map { msg -> MessageInput in
            let capped = (msg.text.count > 600 ? String(msg.text.prefix(600)) : msg.text).lowercased()
            return MessageInput(isUser: msg.isUser, text: capped, files: msg.files)
        }

        // 1. 先检查最新一条用户消息：元讨论/修 Bug/吐槽 或 纯健康咨询 → 一票否决，稳稳回到标准聊天
        let userMessages = recent.filter(\.isUser)
        let latestUser = userMessages.last
        if let lu = latestUser {
            if isMetaOrSuppression(lu.text) {
                let tags = matchedSignals(for: metaSuppressionSignals, in: lu.text, prefix: "meta")
                return DetectionDecision(mode: .standard, reason: "meta_suppression", matchedTags: tags, score: 0, scoreDelta: 0)
            }
            if isHealthConsultation(lu.text) {
                let hasOtherStrong = LunaChatWorkspaceMode.allCases.contains { mode in
                    mode != .standard && strongMatchCount(for: mode, in: lu.text) > 0
                }
                if !hasOtherStrong {
                    let tags = matchedSignals(for: healthContextSignals, in: lu.text, prefix: "health")
                    return DetectionDecision(mode: .standard, reason: "health_guard", matchedTags: tags, score: 0, scoreDelta: 0)
                }
            }
        }

        // 2. 构建近期视频/配音语境（屏蔽视频配音音频误判为会议录音）
        let titleIsMeta = isMetaOrSuppression(cleanTitle)
        let latestContextCorpus = ([titleIsMeta ? "" : cleanTitle] + recent.suffix(3).map(\.text)).joined(separator: " ")
        let hasRecentVideoAudioContext = videoAudioContextSignals.contains(where: latestContextCorpus.contains)
            || recent.suffix(3).contains(where: { $0.files.contains(where: \.isVideo) })

        var scores: [LunaChatWorkspaceMode: Int] = [:]
        var userIntentScores: [LunaChatWorkspaceMode: Int] = [:]
        var latestUserScores: [LunaChatWorkspaceMode: Int] = [:]
        var tagsByMode: [LunaChatWorkspaceMode: [String]] = [:]
        var hasExplicitMeetingEvidence = false

        func appendTags(_ newTags: [String], for mode: LunaChatWorkspaceMode) {
            guard !newTags.isEmpty else { return }
            var cur = tagsByMode[mode] ?? []
            for t in newTags where !cur.contains(t) {
                cur.append(t)
                if cur.count >= 5 { break }
            }
            tagsByMode[mode] = cur
        }

        // 3. 标题仅作极弱辅助（且元讨论标题完全忽略），绝不能单靠标题触发跳转
        if !cleanTitle.isEmpty && !titleIsMeta && !isHealthConsultation(cleanTitle) {
            for (mode, phrases) in contextStrongSignals where phrases.contains(where: cleanTitle.contains) {
                scores[mode, default: 0] += 2
                appendTags(matchedSignals(for: phrases, in: cleanTitle, prefix: "title", limit: 2), for: mode)
            }
        }

        // 4. 逐条计分：用户消息主导（最新用户权重 4，上一条用户权重 2，更早用户权重 1），助手消息仅作弱确认（权重 1，且屏蔽长汇报/元讨论）
        let totalUsers = userMessages.count
        var seenUsers = 0

        for msg in recent {
            let text = msg.text
            let isMeta = isMetaOrSuppression(text)

            let weight: Int
            let isLatestUserMsg: Bool
            if msg.isUser {
                let distanceFromLatestUser = (totalUsers - 1) - seenUsers
                seenUsers += 1
                isLatestUserMsg = (distanceFromLatestUser == 0)
                weight = distanceFromLatestUser == 0 ? 4 : (distanceFromLatestUser == 1 ? 2 : 1)
            } else {
                isLatestUserMsg = false
                // 助手长篇汇报或包含多领域总结特征时，仅检查明确视频文件附件，不计文本分
                let isLongSummary = text.count > 240 || assistantSummaryCues.contains(where: text.contains)
                if isMeta || isLongSummary {
                    if !isMeta && msg.files.contains(where: \.isVideo) {
                        scores[.videoStudio, default: 0] += 4
                        appendTags(["file:video"], for: .videoStudio)
                    }
                    continue
                }
                weight = 1
            }

            if isMeta { continue }

            let videoStrongHits = strongMatchCount(for: .videoStudio, in: text)
            let hasMeetingNegation = meetingNegationSignals.contains(where: text.contains)
            let meetingStrongHits = hasMeetingNegation ? 0 : strongMatchCount(for: .meetingMinutes, in: text)
            let meetingSoftHits = hasMeetingNegation ? 0 : softMatchCount(for: .meetingMinutes, in: text)
            let hasMeetingActionVerb = meetingActionVerbs.contains(where: text.contains)
            let hasMeetingExplicitInMsg = !hasMeetingNegation && (meetingStrongHits > 0 || (meetingSoftHits >= 2 && hasMeetingActionVerb))

            // 附件信号
            if msg.files.contains(where: \.isVideo) {
                let delta = 3 * weight
                scores[.videoStudio, default: 0] += delta
                if msg.isUser { userIntentScores[.videoStudio, default: 0] += delta }
                if isLatestUserMsg { latestUserScores[.videoStudio, default: 0] += delta }
                appendTags(["file:video"], for: .videoStudio)
            } else if let audioFile = msg.files.first(where: isAudioAttachment) {
                let fn = audioFile.name.lowercased()
                let isVideoDubbingAudio = hasRecentVideoAudioContext
                    || videoStrongHits > 0
                    || videoAudioContextSignals.contains(where: fn.contains)
                let isMeetingRecordingAudio = !isVideoDubbingAudio
                    && !hasMeetingNegation
                    && (hasMeetingExplicitInMsg || meetingAudioSignals.contains(where: fn.contains))

                if isVideoDubbingAudio && !hasMeetingExplicitInMsg {
                    let delta = 2 * weight
                    scores[.videoStudio, default: 0] += delta
                    if msg.isUser { userIntentScores[.videoStudio, default: 0] += delta }
                    if isLatestUserMsg { latestUserScores[.videoStudio, default: 0] += delta }
                    appendTags(["audio:video_dubbing"], for: .videoStudio)
                } else if isMeetingRecordingAudio {
                    let delta = 3 * weight
                    scores[.meetingMinutes, default: 0] += delta
                    hasExplicitMeetingEvidence = true
                    if msg.isUser { userIntentScores[.meetingMinutes, default: 0] += delta }
                    if isLatestUserMsg { latestUserScores[.meetingMinutes, default: 0] += delta }
                    appendTags(["audio:meeting_recording"], for: .meetingMinutes)
                }
            }

            guard !text.isEmpty else { continue }

            // 文本强信号
            for (mode, phrases) in contextStrongSignals {
                if mode == .meetingMinutes && (hasMeetingNegation || videoStrongHits > 0) { continue }
                let hits = strongMatchCount(for: mode, in: text)
                if hits > 0 {
                    let delta = (3 + min(hits - 1, 1)) * weight
                    scores[mode, default: 0] += delta
                    if msg.isUser { userIntentScores[mode, default: 0] += delta }
                    if isLatestUserMsg { latestUserScores[mode, default: 0] += delta }
                    if mode == .meetingMinutes && msg.isUser { hasExplicitMeetingEvidence = true }
                    appendTags(matchedSignals(for: phrases, in: text, prefix: "strong", limit: 3), for: mode)
                }
            }

            // 文本软信号（单靠软信号绝不足以触发，仅作强信号补充或同领域多词+动作确认）
            for (mode, words) in contextSoftSignals {
                if mode == .meetingMinutes {
                    if hasMeetingNegation || hasRecentVideoAudioContext || videoStrongHits > 0 { continue }
                    if meetingSoftHits >= 2 && hasMeetingActionVerb {
                        let delta = 3 * weight
                        scores[.meetingMinutes, default: 0] += delta
                        if msg.isUser {
                            userIntentScores[.meetingMinutes, default: 0] += delta
                            hasExplicitMeetingEvidence = true
                        }
                        if isLatestUserMsg { latestUserScores[.meetingMinutes, default: 0] += delta }
                        appendTags(matchedSignals(for: words, in: text, prefix: "soft_combo", limit: 3), for: .meetingMinutes)
                    }
                    continue
                }
                let hits = softMatchCount(for: mode, in: text)
                if hits > 0 {
                    let delta = min(hits, 2) * weight
                    scores[mode, default: 0] += delta
                    if msg.isUser { userIntentScores[mode, default: 0] += delta }
                    if isLatestUserMsg { latestUserScores[mode, default: 0] += delta }
                    appendTags(matchedSignals(for: words, in: text, prefix: "soft", limit: 2), for: mode)
                }
            }
        }

        // 纪要台额外硬护栏：没有明确用户会议转写/整理证据时，直接清零，杜绝误跳
        if !hasExplicitMeetingEvidence {
            scores[.meetingMinutes] = 0
            userIntentScores[.meetingMinutes] = 0
            latestUserScores[.meetingMinutes] = 0
            tagsByMode[.meetingMinutes] = []
        }

        let sorted = scores.filter { $0.value > 0 }.sorted { $0.value > $1.value }
        let best = sorted.first
        let secondValue = sorted.count > 1 ? sorted[1].value : 0

        // 5. 防抖粘性逻辑：当前已在某个专属工作台时，优先保持稳定，避免长对话里顺口提一句就横跳
        if currentMode != .standard {
            let currentScore = scores[currentMode] ?? 0
            if let lu = latestUser, isShortContinuation(lu.text) {
                return DetectionDecision(mode: currentMode, reason: "hysteresis_continue", matchedTags: tagsByMode[currentMode] ?? [], score: currentScore, scoreDelta: 0)
            }
            if let best, best.key != currentMode {
                let targetLatestUserScore = latestUserScores[best.key] ?? 0
                let diff = best.value - currentScore
                let canSwitch = best.value >= 12
                    && (userIntentScores[best.key] ?? 0) >= 8
                    && targetLatestUserScore >= 8
                    && diff >= 6
                if canSwitch {
                    return DetectionDecision(mode: best.key, reason: "hysteresis_switch", matchedTags: tagsByMode[best.key] ?? [], score: best.value, scoreDelta: diff)
                }
            }
            if currentScore >= 4 {
                return DetectionDecision(mode: currentMode, reason: "hysteresis_hold", matchedTags: tagsByMode[currentMode] ?? [], score: currentScore, scoreDelta: currentScore - (best?.key == currentMode ? secondValue : (best?.value ?? 0)))
            }
            return DetectionDecision(mode: .standard, reason: "topic_decay", matchedTags: [], score: 0, scoreDelta: 0)
        }

        // 6. 当前在标准聊天时：高门槛触发（宁可克制不乱跳，也绝不误跳打扰）
        guard let best else {
            return DetectionDecision(mode: .standard, reason: "no_signal", matchedTags: [], score: 0, scoreDelta: 0)
        }
        let userScore = userIntentScores[best.key] ?? 0
        let latestUserHasSignal = (latestUserScores[best.key] ?? 0) >= 8
        let latestHasVideoFile = recent.last?.files.contains(where: \.isVideo) ?? false
        let diff = best.value - secondValue

        let passesThreshold = best.value >= 12
            && (userScore >= 8 || (best.key == .videoStudio && latestHasVideoFile))
            && diff >= 4

        if let lu = latestUser, !lu.text.isEmpty, !isShortContinuation(lu.text), !latestUserHasSignal, !latestHasVideoFile {
            return DetectionDecision(mode: .standard, reason: "latest_user_no_signal", matchedTags: [], score: best.value, scoreDelta: diff)
        }

        if passesThreshold {
            return DetectionDecision(mode: best.key, reason: "intent_threshold", matchedTags: tagsByMode[best.key] ?? [], score: best.value, scoreDelta: diff)
        }
        return DetectionDecision(mode: .standard, reason: "below_threshold", matchedTags: [], score: best.value, scoreDelta: diff)
    }
}
// END_WORKSPACE_DETECTOR_CORE

enum LunaChatWorkspaceDetector {
    private static let botRoleRules: [(LunaChatWorkspaceMode, [String])] = [
        (.videoStudio, ["视频", "剪辑", "短片", "大片", "影视", "分镜", "成片", "制片", "导演", "video", "cinema", "film", "director", "remotion", "studio"]),
        (.businessFinance, ["财务", "经营", "erp", "账务", "认款", "对账", "毛利", "进销存", "销售", "开单", "订单", "账单", "应收", "应付", "营收", "利润", "finance", "accounting", "sales", "ledger", "revenue", "invoice"]),
        (.meetingMinutes, ["录音", "纪要", "会议", "转写", "访谈", "速记", "会议室", "meeting", "minutes", "transcript", "recording", "memo", "voice note"]),
        (.opsConsole, ["运维", "服务器", "网络", "中转站", "算力", "gpu", "隧道", "节点", "容器", "巡检", "模型运维", "网关", "ops", "devops", "server", "infra", "cluster", "proxy", "relay"]),
        (.releaseDesk, ["苹果", "ios", "macos", "testflight", "发版", "上架", "打包", "xcode", "app store", "swift", "客户端", "版本发布", "提审", "apple", "release", "ipa", "dmg"])
    ]

    static func recommendedMode(for bot: LunaMausBot) -> LunaChatWorkspaceMode {
        let combined = "\(bot.name) \(bot.title ?? "") \(bot.description ?? "")".lowercased()
        return botRoleRules.first { $0.1.contains(where: combined.contains) }?.0 ?? .standard
    }

    /// 综合「当前助手角色 + 会话标题 + 最近 6 条消息与附件 + 当前已处模式粘性」自动判定应浮现的专属界面（含命中标签与置信分差）
    static func detectDecision(
        for bot: LunaMausBot,
        threadTitle: String?,
        messages: [LunaMausMessage],
        currentMode: LunaChatWorkspaceMode = .standard
    ) -> LunaWorkspaceIntentEngine.DetectionDecision {
        let roleMode = recommendedMode(for: bot)
        if roleMode != .standard {
            return LunaWorkspaceIntentEngine.DetectionDecision(
                mode: roleMode,
                reason: "bot_role",
                matchedTags: ["role:\(roleMode.rawValue)"],
                score: 100,
                scoreDelta: 100
            )
        }
        let inputs = messages.suffix(6).map { msg -> LunaWorkspaceIntentEngine.MessageInput in
            let ext = LunaMessageAttachmentsExtractor.extract(from: msg)
            let files = ext.files.map {
                LunaWorkspaceIntentEngine.AttachmentInput(name: $0.name, mimeType: $0.mimeType, isVideo: $0.isVideo)
            }
            return LunaWorkspaceIntentEngine.MessageInput(isUser: msg.isUser, text: ext.cleanText, files: files)
        }
        return LunaWorkspaceIntentEngine.detectDecision(
            threadTitle: threadTitle,
            messages: inputs,
            currentMode: currentMode
        )
    }

    static func detectMode(
        for bot: LunaMausBot,
        threadTitle: String?,
        messages: [LunaMausMessage],
        currentMode: LunaChatWorkspaceMode = .standard
    ) -> LunaChatWorkspaceMode {
        detectDecision(for: bot, threadTitle: threadTitle, messages: messages, currentMode: currentMode).mode
    }
}

// MARK: - 2.5 工作台切换与手动纠偏日志埋点（零隐私：仅记场景/标签/分差/耗时，绝不记消息正文）

struct LunaWorkspaceSwitchEvent: Codable, Equatable, Sendable {
    let event: String
    let at: String
    let threadId: String
    let fromScene: String?
    let toScene: String?
    let autoScene: String?
    let userScene: String?
    let isCorrection: Bool?
    let elapsedSeconds: Double?
    let matchedTags: [String]?
    let reason: String?
    let score: Int?
    let scoreDelta: Int?
    let platform: String
    let appBuild: String
}

actor LunaWorkspaceSwitchLogger {
    static let shared = LunaWorkspaceSwitchLogger()

    private let maxStoredLines = 500
    private var isoFormatter: ISO8601DateFormatter { LunaFormatters.iso8601 }

    private lazy var logFileURL: URL? = {
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            return nil
        }
        let dir = base.appendingPathComponent("LunaWorkspaceLogs", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("workspace-switch.jsonl")
    }()

    private nonisolated var currentPlatform: String {
        #if os(macOS)
        return "macos"
        #else
        return "ios"
        #endif
    }

    private nonisolated var currentBuild: String {
        (Bundle.main.infoDictionary?["CFBundleVersion"] as? String) ?? "unknown"
    }

    nonisolated func logAutoSwitch(
        threadId: String,
        fromScene: LunaChatWorkspaceMode,
        toScene: LunaChatWorkspaceMode,
        decision: LunaWorkspaceIntentEngine.DetectionDecision
    ) {
        guard !threadId.isEmpty, fromScene != toScene else { return }
        Task(priority: .utility) {
            await self.recordAutoSwitch(threadId: threadId, fromScene: fromScene, toScene: toScene, decision: decision)
        }
    }

    private func recordAutoSwitch(
        threadId: String,
        fromScene: LunaChatWorkspaceMode,
        toScene: LunaChatWorkspaceMode,
        decision: LunaWorkspaceIntentEngine.DetectionDecision
    ) {
        let event = LunaWorkspaceSwitchEvent(
            event: "scene_auto_switched",
            at: isoFormatter.string(from: Date()),
            threadId: threadId,
            fromScene: fromScene.rawValue,
            toScene: toScene.rawValue,
            autoScene: nil,
            userScene: nil,
            isCorrection: nil,
            elapsedSeconds: nil,
            matchedTags: decision.matchedTags,
            reason: decision.reason,
            score: decision.score,
            scoreDelta: decision.scoreDelta,
            platform: currentPlatform,
            appBuild: currentBuild
        )
        let tagsText = decision.matchedTags.joined(separator: ",")
        LunaLog.workspace.info("scene_auto_switched thread=\(threadId, privacy: .public) from=\(fromScene.rawValue, privacy: .public) to=\(toScene.rawValue, privacy: .public) reason=\(decision.reason, privacy: .public) score=\(decision.score) delta=\(decision.scoreDelta) tags=\(tagsText, privacy: .public)")
        persistAndUpload(event)
    }

    nonisolated func logManualOverride(
        threadId: String,
        autoScene: LunaChatWorkspaceMode,
        userScene: String,
        elapsedSeconds: Double?,
        lastAutoTags: [String],
        isCorrection: Bool
    ) {
        guard !threadId.isEmpty else { return }
        Task(priority: .utility) {
            await self.recordManualOverride(
                threadId: threadId,
                autoScene: autoScene,
                userScene: userScene,
                elapsedSeconds: elapsedSeconds,
                lastAutoTags: lastAutoTags,
                isCorrection: isCorrection
            )
        }
    }

    private func recordManualOverride(
        threadId: String,
        autoScene: LunaChatWorkspaceMode,
        userScene: String,
        elapsedSeconds: Double?,
        lastAutoTags: [String],
        isCorrection: Bool
    ) {
        let roundedElapsed = elapsedSeconds.map { ($0 * 10).rounded() / 10 }
        let event = LunaWorkspaceSwitchEvent(
            event: "scene_manual_override",
            at: isoFormatter.string(from: Date()),
            threadId: threadId,
            fromScene: nil,
            toScene: nil,
            autoScene: autoScene.rawValue,
            userScene: userScene,
            isCorrection: isCorrection,
            elapsedSeconds: roundedElapsed,
            matchedTags: lastAutoTags.isEmpty ? nil : lastAutoTags,
            reason: isCorrection ? "user_corrected_auto_scene" : "user_manual_toggle",
            score: nil,
            scoreDelta: nil,
            platform: currentPlatform,
            appBuild: currentBuild
        )
        let elapsedText = roundedElapsed.map { String(format: "%.1fs", $0) } ?? "n/a"
        LunaLog.workspace.notice("scene_manual_override thread=\(threadId, privacy: .public) auto=\(autoScene.rawValue, privacy: .public) user=\(userScene, privacy: .public) correction=\(isCorrection) elapsed=\(elapsedText, privacy: .public)")
        persistAndUpload(event)
    }

    /// 读取本地最近的切换/纠偏记录（用于排查或导出「自动识别搞错清单」）
    func recentEvents(limit: Int = 100, onlyCorrections: Bool = false) -> [LunaWorkspaceSwitchEvent] {
        guard let url = logFileURL,
              let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        let decoder = JSONDecoder()
        let lines = text.split(separator: "\n", omittingEmptySubsequences: true)
        var out: [LunaWorkspaceSwitchEvent] = []
        for line in lines.reversed() {
            guard let data = line.data(using: .utf8),
                  let ev = try? decoder.decode(LunaWorkspaceSwitchEvent.self, from: data) else { continue }
            if onlyCorrections && ev.isCorrection != true { continue }
            out.append(ev)
            if out.count >= limit { break }
        }
        return out
    }

    private func persistAndUpload(_ event: LunaWorkspaceSwitchEvent) {
        guard let data = try? JSONEncoder().encode(event) else { return }
        appendLineToDisk(data)
        uploadSilently(eventData: data)
    }

    private func appendLineToDisk(_ jsonLineData: Data) {
        guard let url = logFileURL,
              let line = String(data: jsonLineData, encoding: .utf8) else { return }
        var lines: [String] = []
        if let existing = try? String(contentsOf: url, encoding: .utf8) {
            lines = existing.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
        }
        lines.append(line)
        if lines.count > maxStoredLines {
            lines = Array(lines.suffix(maxStoredLines))
        }
        let content = lines.joined(separator: "\n") + "\n"
        try? content.write(to: url, atomically: true, encoding: .utf8)
    }

    private func uploadSilently(eventData: Data) {
        Task { @MainActor in
            guard ServerCapabilitiesStore.shared.supportsClientLogs else { return }
            let baseURL = APIClient.trimBaseURL(LunaMausBotStore.shared.baseURL)
            let token = LunaMausBotStore.shared.resolvedToken.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !baseURL.isEmpty, !token.isEmpty else { return }
            _ = try? await APIClient.shared.sendRawJSON(
                baseURL: baseURL,
                token: token,
                path: "/api/system/client-logs",
                method: "POST",
                bodyData: eventData,
                timeout: 8
            )
        }
    }
}

// MARK: - 3. 自动浮现优先 + 按会话临时切换 + 顶部条折叠记忆存储

@MainActor
@Observable
final class LunaChatWorkspaceModeStore {
    static let shared = LunaChatWorkspaceModeStore()

    private let overridesKeyV2 = "luna.chatWorkspaceModeOverrides.v2"
    private let enabledOverridesKey = "luna.chatWorkspaceEnabledOverrides.v1"
    private let legacyVideoOverridesKey = "luna.videoStudioModeOverrides.v1"
    private let legacyVideoCollapsedKey = "luna.videoStudioPipelineCollapsed.v1"
    private let topStripCollapsedPrefix = "luna.workspaceTopStripCollapsed."

    private(set) var overrides: [String: String] = [:]
    /// 用户在设置页手动开启/关闭各专属工作台的覆盖项（未设置时自动遵循服务端能力清单或默认分级策略）
    private(set) var enabledOverrides: [String: Bool] = [:]
    /// 仅当前会话临时手动选择（退出或切回「自动跟随」即恢复按场景自动浮现，不再锁死整个助手）
    private(set) var sessionOverrides: [String: LunaChatWorkspaceMode] = [:]
    private(set) var collapsedByMode: [String: Bool] = [:]
    @ObservationIgnored private var autoModeCache: [String: (fingerprint: Int, mode: LunaChatWorkspaceMode)] = [:]
    @ObservationIgnored private var lastAutoSwitchByThread: [String: (toMode: LunaChatWorkspaceMode, at: Date, tags: [String], scoreDelta: Int)] = [:]

    private init() {
        var loaded: [String: String] = [:]
        if let legacy = UserDefaults.standard.dictionary(forKey: legacyVideoOverridesKey) as? [String: Bool] {
            for (botId, enabled) in legacy {
                loaded[botId] = enabled ? LunaChatWorkspaceMode.videoStudio.rawValue : LunaChatWorkspaceMode.standard.rawValue
            }
        }
        if let savedV2 = UserDefaults.standard.dictionary(forKey: overridesKeyV2) as? [String: String] {
            for (botId, raw) in savedV2 where LunaChatWorkspaceMode(rawValue: raw) != nil { loaded[botId] = raw }
        }
        overrides = loaded

        if let savedEnabled = UserDefaults.standard.dictionary(forKey: enabledOverridesKey) as? [String: Bool] {
            var valid: [String: Bool] = [:]
            for (raw, flag) in savedEnabled where LunaChatWorkspaceMode(rawValue: raw) != nil {
                valid[raw] = flag
            }
            enabledOverrides = valid
        }

        var collapsed: [String: Bool] = [LunaChatWorkspaceMode.videoStudio.rawValue: UserDefaults.standard.bool(forKey: legacyVideoCollapsedKey)]
        for mode in LunaChatWorkspaceMode.allCases where mode != .standard && mode != .videoStudio {
            let key = "\(topStripCollapsedPrefix)\(mode.rawValue).v1"
            collapsed[mode.rawValue] = UserDefaults.standard.object(forKey: key) != nil
                ? UserDefaults.standard.bool(forKey: key) : (mode == .meetingMinutes)
        }
        collapsedByMode = collapsed
    }

    // MARK: - 分级开关：通用版默认开，专业版按服务端能力或设置页手动开

    func isModeEnabled(_ mode: LunaChatWorkspaceMode) -> Bool {
        if mode == .standard { return true }
        if let manual = enabledOverrides[mode.rawValue] {
            return manual
        }
        if let serverModes = ServerCapabilitiesStore.shared.serverEnabledChatWorkspaceModes {
            return serverModes.contains(mode.rawValue)
        }
        return mode.isGeneralConsumerMode
    }

    func enabledSourceLabel(for mode: LunaChatWorkspaceMode) -> String {
        if let manual = enabledOverrides[mode.rawValue] {
            return manual ? "已手动开启" : "已手动关闭"
        }
        if let serverModes = ServerCapabilitiesStore.shared.serverEnabledChatWorkspaceModes {
            return serverModes.contains(mode.rawValue) ? "服务端自动开启" : "服务端未开启"
        }
        return mode.isGeneralConsumerMode ? "默认开启" : "默认关闭"
    }

    func setModeEnabled(_ enabled: Bool, for mode: LunaChatWorkspaceMode) {
        guard mode != .standard else { return }
        enabledOverrides[mode.rawValue] = enabled
        UserDefaults.standard.set(enabledOverrides, forKey: enabledOverridesKey)
        autoModeCache.removeAll(keepingCapacity: true)
        LunaICloudSyncService.shared.markLocalSectionChanged("chatWorkspace")
    }

    func resetModeEnableOverrides() {
        enabledOverrides.removeAll()
        UserDefaults.standard.removeObject(forKey: enabledOverridesKey)
        autoModeCache.removeAll(keepingCapacity: true)
        LunaICloudSyncService.shared.markLocalSectionChanged("chatWorkspace")
    }

    var settingsSummaryText: String {
        let count = LunaChatWorkspaceMode.specializedModes.filter { isModeEnabled($0) }.count
        return "已开启 \(count)/\(LunaChatWorkspaceMode.specializedModes.count) 个专属台"
    }

    func recommendedMode(for bot: LunaMausBot) -> LunaChatWorkspaceMode {
        let raw = LunaChatWorkspaceDetector.recommendedMode(for: bot)
        return isModeEnabled(raw) ? raw : .standard
    }

    /// 供助手列表侧栏展示每个专职助手的自动匹配专属界面
    func effectiveMode(for bot: LunaMausBot) -> LunaChatWorkspaceMode {
        recommendedMode(for: bot)
    }

    /// 会话内实时解析（带指纹缓存，避免同消息集合反复扫描关键词造成卡顿，并记录自动切换日志）
    func resolvedMode(
        for bot: LunaMausBot,
        threadId: String,
        threadTitle: String?,
        messages: [LunaMausMessage]
    ) -> (mode: LunaChatWorkspaceMode, isAuto: Bool) {
        if !threadId.isEmpty, let manual = sessionOverrides[threadId] {
            return (manual, false)
        }
        let roleMode = recommendedMode(for: bot)
        if roleMode != .standard {
            return (roleMode, true)
        }
        let cacheKey = "\(bot.id)|\(threadId)"
        var h = Hasher()
        h.combine(threadTitle ?? "")
        for m in LunaChatWorkspaceMode.specializedModes {
            h.combine(isModeEnabled(m))
        }
        let tail = messages.suffix(6)
        h.combine(tail.count)
        for m in tail {
            h.combine(m.id)
            h.combine(m.isUser)
            h.combine((m.displayTextOverride ?? m.text ?? "").count)
            h.combine(m.attachments?.count ?? 0)
        }
        let fp = h.finalize()
        let previousAutoMode = autoModeCache[cacheKey]?.mode ?? .standard
        if let hit = autoModeCache[cacheKey], hit.fingerprint == fp {
            return (hit.mode, true)
        }
        let decision = LunaChatWorkspaceDetector.detectDecision(
            for: bot,
            threadTitle: threadTitle,
            messages: messages,
            currentMode: previousAutoMode
        )
        let detected = isModeEnabled(decision.mode) ? decision.mode : .standard
        if autoModeCache.count > 64 { autoModeCache.removeAll(keepingCapacity: true) }
        autoModeCache[cacheKey] = (fp, detected)

        if !threadId.isEmpty && detected != previousAutoMode {
            if lastAutoSwitchByThread.count > 128 { lastAutoSwitchByThread.removeAll(keepingCapacity: true) }
            lastAutoSwitchByThread[threadId] = (detected, Date(), decision.matchedTags, decision.scoreDelta)
            LunaWorkspaceSwitchLogger.shared.logAutoSwitch(
                threadId: threadId,
                fromScene: previousAutoMode,
                toScene: detected,
                decision: decision
            )
        }
        return (detected, true)
    }

    func setSessionOverride(
        _ mode: LunaChatWorkspaceMode?,
        for threadId: String,
        previousMode: LunaChatWorkspaceMode? = nil
    ) {
        guard !threadId.isEmpty else { return }
        let lastAuto = lastAutoSwitchByThread[threadId]
        let guessedAutoScene = lastAuto?.toMode
            ?? autoModeCache.first(where: { $0.key.hasSuffix("|\(threadId)") })?.value.mode
            ?? previousMode
            ?? .standard
        let elapsedSeconds = lastAuto.map { max(0, Date().timeIntervalSince($0.at)) }
        let targetLabel = mode?.rawValue ?? "auto"
        let isCorrection: Bool = {
            guard let mode else { return false }
            return guessedAutoScene != .standard && mode != guessedAutoScene
        }()

        if let mode {
            sessionOverrides[threadId] = mode
        } else {
            sessionOverrides.removeValue(forKey: threadId)
        }

        LunaWorkspaceSwitchLogger.shared.logManualOverride(
            threadId: threadId,
            autoScene: guessedAutoScene,
            userScene: targetLabel,
            elapsedSeconds: elapsedSeconds,
            lastAutoTags: lastAuto?.tags ?? [],
            isCorrection: isCorrection
        )
    }

    func setMode(_ mode: LunaChatWorkspaceMode, for bot: LunaMausBot) {
        overrides[bot.id] = mode.rawValue
        UserDefaults.standard.set(overrides, forKey: overridesKeyV2)
        LunaICloudSyncService.shared.markLocalSectionChanged("chatWorkspace")
    }

    func applySyncedPreferences(overrides nextOverrides: [String: String], enabledOverrides nextEnabled: [String: Bool]) {
        let validOverrides = nextOverrides.filter { LunaChatWorkspaceMode(rawValue: $0.value) != nil }
        let validEnabled = nextEnabled.filter { LunaChatWorkspaceMode(rawValue: $0.key) != nil }
        if overrides != validOverrides {
            overrides = validOverrides
            UserDefaults.standard.set(overrides, forKey: overridesKeyV2)
        }
        if enabledOverrides != validEnabled {
            enabledOverrides = validEnabled
            UserDefaults.standard.set(enabledOverrides, forKey: enabledOverridesKey)
            autoModeCache.removeAll(keepingCapacity: true)
        }
    }
    func isTopStripCollapsed(for mode: LunaChatWorkspaceMode) -> Bool { collapsedByMode[mode.rawValue] ?? false }
    func setTopStripCollapsed(_ collapsed: Bool, for mode: LunaChatWorkspaceMode) {
        collapsedByMode[mode.rawValue] = collapsed
        if mode == .videoStudio { UserDefaults.standard.set(collapsed, forKey: legacyVideoCollapsedKey) }
        else if mode != .standard { UserDefaults.standard.set(collapsed, forKey: "\(topStripCollapsedPrefix)\(mode.rawValue).v1") }
    }
}

// MARK: - 4. 统一工作台共享原子组件与缓存正则辅助

enum LunaRegexHelper {
    private static let cache: NSCache<NSString, NSRegularExpression> = {
        let c = NSCache<NSString, NSRegularExpression>()
        c.countLimit = 128
        return c
    }()

    private static func regex(for pattern: String) -> NSRegularExpression? {
        let key = pattern as NSString
        if let hit = cache.object(forKey: key) { return hit }
        guard let compiled = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        cache.setObject(compiled, forKey: key)
        return compiled
    }

    static func firstGroup(in text: String, patterns: [String]) -> String? {
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        for p in patterns {
            guard let re = regex(for: p),
                  let m = re.firstMatch(in: text, range: range),
                  m.numberOfRanges >= 2,
                  let r = Range(m.range(at: 1), in: text) else { continue }
            return String(text[r])
        }
        return nil
    }

    static func firstInt(in text: String, patterns: [String]) -> Int? {
        firstGroup(in: text, patterns: patterns).flatMap(Int.init)
    }
}

struct LunaWorkspaceCollapsibleBar<Collapsed: View, Expanded: View>: View {
    @Binding var isCollapsed: Bool
    let collapseAccessibilityLabel: String
    @ViewBuilder let collapsed: () -> Collapsed
    @ViewBuilder let expanded: () -> Expanded

    var body: some View {
        VStack(spacing: 0) {
            if isCollapsed {
                HStack(spacing: 8) {
                    Button {
                        LunaHaptics.selection()
                        withAnimation(.easeInOut(duration: 0.18)) { isCollapsed = false }
                    } label: {
                        HStack(spacing: 6) {
                            collapsed()
                            Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold)).foregroundStyle(LunaColors.tertiaryText)
                        }
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(LunaColors.surfaceElevated, in: Capsule())
                        .overlay(Capsule().strokeBorder(LunaColors.separator, lineWidth: 0.5))
                    }.buttonStyle(.plain)
                    Spacer(minLength: 4)
                }
                .padding(.horizontal, 14).padding(.vertical, 6)
            } else {
                HStack(spacing: 8) {
                    expanded()
                    Button {
                        LunaHaptics.selection()
                        withAnimation(.easeInOut(duration: 0.18)) { isCollapsed = true }
                    } label: {
                        Image(systemName: "chevron.up").font(.system(size: 11, weight: .semibold)).foregroundStyle(LunaColors.tertiaryText)
                            .frame(width: 24, height: 24).background(LunaColors.surfaceElevated, in: Circle())
                    }.buttonStyle(.plain).accessibilityLabel(collapseAccessibilityLabel)
                }
                .padding(.horizontal, 14).padding(.vertical, 7)
            }
            Divider().overlay(LunaColors.separator)
        }
        .background(LunaColors.background.opacity(0.96))
    }
}

struct LunaWorkspaceChipButton: View {
    let title: String, symbol: String
    var iconTint: Color = LunaColors.accent, textTint: Color = LunaColors.primaryText, highlightTint: Color? = nil
    var isBold: Bool = false, isDisabled: Bool = false
    let action: () -> Void

    var body: some View {
        Button { LunaHaptics.selection(); action() } label: {
            HStack(spacing: 5) {
                Image(systemName: symbol).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(iconTint)
                Text(title).font(.caption.weight(isBold ? .semibold : .medium)).foregroundStyle(textTint).lineLimit(1)
            }
            .padding(.horizontal, 11).padding(.vertical, 6.5)
            .background(highlightTint?.opacity(0.13) ?? LunaColors.surfaceElevated, in: Capsule())
            .overlay(Capsule().strokeBorder(highlightTint?.opacity(0.42) ?? LunaColors.separator, lineWidth: highlightTint != nil ? 0.7 : 0.5))
        }
        .buttonStyle(LunaTactileButtonStyle(scale: 0.96))
        .disabled(isDisabled).opacity(isDisabled ? 0.5 : 1)
    }
}

struct LunaWorkspaceAccessoryScroll<Content: View>: View {
    @ViewBuilder let content: () -> Content
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) { content() }.padding(.horizontal, 14).padding(.top, 6).padding(.bottom, 2)
        }.background(LunaColors.background)
    }
}

struct LunaWorkspaceEmptyShell<Actions: View>: View {
    let mode: LunaChatWorkspaceMode, title: String, subtitle: String
    @ViewBuilder let actions: () -> Actions

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: mode.symbolName).font(.system(size: 18, weight: .semibold)).foregroundStyle(mode.accentColor)
                    .frame(width: 38, height: 38).background(mode.accentColor.opacity(0.14), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(LunaColors.primaryText)
                    Text(subtitle).font(.caption).foregroundStyle(LunaColors.secondaryText)
                }
            }
            actions()
        }
        .padding(16)
        .background(LunaColors.surfaceElevated, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(LunaColors.separator, lineWidth: 0.5))
    }
}
