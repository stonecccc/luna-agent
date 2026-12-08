import Foundation

public enum LunaChatWorkspaceMode: String, CaseIterable, Identifiable, Equatable, Sendable {
    case standard = "standard", videoStudio = "video_studio", businessFinance = "business_finance"
    case meetingMinutes = "meeting_minutes", opsConsole = "ops_console", releaseDesk = "release_desk"

    public var id: String { rawValue }

    /// 除标准聊天外的 5 大专属工作台
    public static var specializedModes: [LunaChatWorkspaceMode] {
        [.meetingMinutes, .videoStudio, .businessFinance, .opsConsole, .releaseDesk]
    }

    /// 通用消费级工作台（陌生新用户默认开启）
    public var isGeneralConsumerMode: Bool {
        self == .meetingMinutes || self == .videoStudio
    }

    /// 专业行业级工作台（默认按服务端能力清单开启，或由用户在设置页手动开启）
    public var isProMode: Bool {
        self == .businessFinance || self == .opsConsole || self == .releaseDesk
    }

    public var settingsSubtitle: String {
        switch self {
        case .standard: return "通用聊天对话"
        case .meetingMinutes: return "一键录音、转写音频并整理会议纪要与待办"
        case .videoStudio: return "全屏画布分镜审片、定点修帧与成片制作台"
        case .businessFinance: return "按周期、往来对象筛选订单、营收与账务"
        case .opsConsole: return "巡检服务器、告警、算力与网络通道状态"
        case .releaseDesk: return "跟踪编译打包、测试分发与版本上架进度"
        }
    }

    public var displayName: String {
        switch self {
        case .standard: return "标准聊天"; case .videoStudio: return "视频工坊"; case .businessFinance: return "经营查数舱"
        case .meetingMinutes: return "会议纪要台"; case .opsConsole: return "运维控制台"; case .releaseDesk: return "发版工作台"
        }
    }

    public var compactBadgeTitle: String? {
        switch self {
        case .standard: return nil; case .videoStudio: return "工坊"; case .businessFinance: return "查数舱"
        case .meetingMinutes: return "纪要台"; case .opsConsole: return "运维台"; case .releaseDesk: return "发版台"
        }
    }

    public var symbolName: String {
        switch self {
        case .standard: return "bubble.left.and.bubble.right"; case .videoStudio: return "film.stack.fill"
        case .businessFinance: return "chart.bar.doc.horizontal.fill"; case .meetingMinutes: return "waveform.and.mic"
        case .opsConsole: return "server.rack"; case .releaseDesk: return "shippingbox.fill"
        }
    }

    public var topStripTitle: String? {
        switch self {
        case .standard, .videoStudio: return nil; case .businessFinance: return "快捷筛选条"
        case .meetingMinutes: return "录音状态条"; case .opsConsole: return "巡检状态条"; case .releaseDesk: return "发版状态条"
        }
    }

    public func composerPlaceholder(botName: String) -> String {
        switch self {
        case .standard, .videoStudio: return "给 \(botName) 发消息…"
        case .businessFinance: return "输入客户、商品或想查的账务问题…"
        case .meetingMinutes: return "补充会议背景、粘贴纪要或直接点上方录音…"
        case .opsConsole: return "输入要排查的服务器、GPU、隧道或中转站问题…"
        case .releaseDesk: return "描述想改的功能或问题，也可先点上方传截图…"
        }
    }
}

public enum LunaWorkspaceIntentEngine {
    public struct AttachmentInput: Sendable {
        public let name: String
        public let mimeType: String
        public let isVideo: Bool

        public init(name: String, mimeType: String, isVideo: Bool) {
            self.name = name
            self.mimeType = mimeType
            self.isVideo = isVideo
        }
    }

    public struct MessageInput: Sendable {
        public let isUser: Bool
        public let text: String
        public let files: [AttachmentInput]

        public init(isUser: Bool, text: String, files: [AttachmentInput] = []) {
            self.isUser = isUser
            self.text = text
            self.files = files
        }
    }

    public struct DetectionDecision: Equatable, Sendable {
        public let mode: LunaChatWorkspaceMode
        public let reason: String
        public let matchedTags: [String]
        public let score: Int
        public let scoreDelta: Int

        public init(mode: LunaChatWorkspaceMode, reason: String, matchedTags: [String], score: Int, scoreDelta: Int) {
            self.mode = mode
            self.reason = reason
            self.matchedTags = matchedTags
            self.score = score
            self.scoreDelta = scoreDelta
        }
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

    public static func isAudioAttachment(_ item: AttachmentInput) -> Bool {
        if item.mimeType.lowercased().hasPrefix("audio/") { return true }
        let ext = (item.name as NSString).pathExtension.lowercased()
        return !ext.isEmpty && audioExts.contains(ext)
    }

    public static func compactForMatching(_ lowerText: String) -> String {
        lowerText.replacingOccurrences(of: " ", with: "")
    }

    public static func containsAny(_ signals: [String], in lowerText: String) -> Bool {
        let compact = compactForMatching(lowerText)
        return signals.contains { lowerText.contains($0) || compact.contains($0) }
    }

    public static func isMetaOrSuppression(_ lowerText: String) -> Bool {
        guard !lowerText.isEmpty else { return false }
        return containsAny(metaSuppressionSignals, in: lowerText)
    }

    public static func isHealthConsultation(_ lowerText: String) -> Bool {
        guard !lowerText.isEmpty else { return false }
        return containsAny(healthContextSignals, in: lowerText)
    }

    public static func isShortContinuation(_ lowerText: String) -> Bool {
        let trimmed = lowerText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 18 else { return false }
        return shortContinuationCues.contains(where: trimmed.contains)
    }

    public static func matchedSignals(for signals: [String], in lowerText: String, prefix: String, limit: Int = 5) -> [String] {
        guard !lowerText.isEmpty else { return [] }
        let compact = compactForMatching(lowerText)
        var out: [String] = []
        for s in signals where lowerText.contains(s) || compact.contains(s) {
            out.append("\(prefix):\(s)")
            if out.count >= limit { break }
        }
        return out
    }

    public static func strongMatchCount(for mode: LunaChatWorkspaceMode, in lowerText: String) -> Int {
        guard let phrases = contextStrongSignals.first(where: { $0.0 == mode })?.1 else { return 0 }
        let compact = compactForMatching(lowerText)
        return phrases.reduce(0) { $0 + ((lowerText.contains($1) || compact.contains($1)) ? 1 : 0) }
    }

    public static func softMatchCount(for mode: LunaChatWorkspaceMode, in lowerText: String) -> Int {
        guard let words = contextSoftSignals.first(where: { $0.0 == mode })?.1 else { return 0 }
        let compact = compactForMatching(lowerText)
        return words.reduce(0) { $0 + ((lowerText.contains($1) || compact.contains($1)) ? 1 : 0) }
    }

    /// 核心判定入口（便捷返回目标模式）
    public static func detectMode(
        threadTitle: String?,
        messages: [MessageInput],
        currentMode: LunaChatWorkspaceMode = .standard
    ) -> LunaChatWorkspaceMode {
        detectDecision(threadTitle: threadTitle, messages: messages, currentMode: currentMode).mode
    }

    /// 结构化判定入口：返回目标模式 + 命中规则标签 + 置信分差，供切换日志与手动纠偏追踪使用
    public static func detectDecision(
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
