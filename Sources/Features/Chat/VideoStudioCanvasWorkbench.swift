import PhotosUI
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif
#if canImport(AppKit)
import AppKit
#endif

// MARK: - 1. 视频项目真值模型（精准对接 02-后端接口契约.md，全字段向后兼容兜底）

public struct LunaVideoMediaAsset: Codable, Equatable, Sendable {
    public let assetPath: String?
    public let url: String?
    public let hasBackup: Bool
    public let backupAssetPath: String?
    public let backupUrl: String?
    public let sizeBytes: Int64?
    public let updatedAt: String?

    public var effectiveMediaRef: String? {
        if let u = url?.trimmingCharacters(in: .whitespacesAndNewlines), !u.isEmpty { return u }
        if let p = assetPath?.trimmingCharacters(in: .whitespacesAndNewlines), !p.isEmpty { return p }
        return nil
    }

    public var effectiveBackupRef: String? {
        if let u = backupUrl?.trimmingCharacters(in: .whitespacesAndNewlines), !u.isEmpty { return u }
        if let p = backupAssetPath?.trimmingCharacters(in: .whitespacesAndNewlines), !p.isEmpty { return p }
        return nil
    }

    private enum CodingKeys: String, CodingKey {
        case assetPath, url, hasBackup, backupAssetPath, backupUrl, sizeBytes, updatedAt
    }

    public init(
        assetPath: String? = nil, url: String? = nil, hasBackup: Bool = false,
        backupAssetPath: String? = nil, backupUrl: String? = nil,
        sizeBytes: Int64? = nil, updatedAt: String? = nil
    ) {
        self.assetPath = assetPath; self.url = url; self.hasBackup = hasBackup
        self.backupAssetPath = backupAssetPath; self.backupUrl = backupUrl
        self.sizeBytes = sizeBytes; self.updatedAt = updatedAt
    }

    public init(from decoder: Decoder) throws {
        if let singleStr = try? decoder.singleValueContainer().decode(String.self) {
            self.assetPath = singleStr
            self.url = nil
            self.hasBackup = false
            self.backupAssetPath = nil
            self.backupUrl = nil
            self.sizeBytes = nil
            self.updatedAt = nil
            return
        }
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.assetPath = try? c.decodeIfPresent(String.self, forKey: .assetPath)
        self.url = try? c.decodeIfPresent(String.self, forKey: .url)
        self.backupAssetPath = try? c.decodeIfPresent(String.self, forKey: .backupAssetPath)
        self.backupUrl = try? c.decodeIfPresent(String.self, forKey: .backupUrl)
        let explicitHasBackup = (try? c.decodeIfPresent(Bool.self, forKey: .hasBackup)) ?? false
        self.hasBackup = explicitHasBackup || (self.backupUrl?.isEmpty == false) || (self.backupAssetPath?.isEmpty == false)
        self.sizeBytes = try? c.decodeIfPresent(Int64.self, forKey: .sizeBytes)
        self.updatedAt = try? c.decodeIfPresent(String.self, forKey: .updatedAt)
    }
}

public struct LunaVideoBgmStyleOption: Codable, Identifiable, Equatable, Sendable {
    public let id: String
    public let label: String
}

public struct LunaVideoBgmInfo: Codable, Equatable, Sendable {
    public let style: String?
    public let label: String?
    public let trackUrl: String?
    public let trackAssetPath: String?
    public let availableStyles: [LunaVideoBgmStyleOption]

    private enum CodingKeys: String, CodingKey {
        case style, label, trackUrl, trackAssetPath, availableStyles
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.style = try? c.decodeIfPresent(String.self, forKey: .style)
        self.label = try? c.decodeIfPresent(String.self, forKey: .label)
        self.trackUrl = try? c.decodeIfPresent(String.self, forKey: .trackUrl)
        self.trackAssetPath = try? c.decodeIfPresent(String.self, forKey: .trackAssetPath)
        self.availableStyles = (try? c.decodeIfPresent([LunaVideoBgmStyleOption].self, forKey: .availableStyles)) ?? []
    }
}

public struct LunaVideoProjectStage: Codable, Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let status: String

    public var isDone: Bool { status == "done" || status == "completed" }
    public var isWaitingApproval: Bool { status == "waiting_approval" }
    public var isRunning: Bool { status == "running" || status == "in_progress" }

    public init(id: String, title: String, status: String) {
        self.id = id
        self.title = title
        self.status = status
    }

    private enum CodingKeys: String, CodingKey { case id, title, name, status }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let decodedTitle = (try? c.decodeIfPresent(String.self, forKey: .title))
            ?? (try? c.decodeIfPresent(String.self, forKey: .name))
        let statusVal = (try? c.decodeIfPresent(String.self, forKey: .status)) ?? "pending"
        let rawId = (try? c.decodeIfPresent(String.self, forKey: .id))?.trimmingCharacters(in: .whitespacesAndNewlines)
        let fallbackId = (decodedTitle?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : "stage-\($0)" } ?? "stage-\(statusVal)"
        self.id = (rawId?.isEmpty == false) ? rawId! : fallbackId
        self.title = decodedTitle ?? self.id
        self.status = statusVal
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(title, forKey: .title)
        try c.encode(status, forKey: .status)
    }
}

public struct LunaVideoCastOption: Codable, Identifiable, Equatable, Sendable {
    public let id: String
    public let label: String
    public let imagePath: String?
    public let imageUrl: String?
    public let selected: Bool

    public var effectiveMediaRef: String? {
        if let u = imageUrl?.trimmingCharacters(in: .whitespacesAndNewlines), !u.isEmpty { return u }
        if let p = imagePath?.trimmingCharacters(in: .whitespacesAndNewlines), !p.isEmpty { return p }
        return nil
    }

    private enum CodingKeys: String, CodingKey { case id, label, name, assetPath, imagePath, imageUrl, url, selected }

    public init(id: String, label: String, imagePath: String? = nil, imageUrl: String? = nil, selected: Bool = false) {
        self.id = id; self.label = label; self.imagePath = imagePath; self.imageUrl = imageUrl; self.selected = selected
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let decodedLabel = (try? c.decodeIfPresent(String.self, forKey: .label))
            ?? (try? c.decodeIfPresent(String.self, forKey: .name))
            ?? "候选方案"
        let imgPath = (try? c.decodeIfPresent(String.self, forKey: .assetPath))
            ?? (try? c.decodeIfPresent(String.self, forKey: .imagePath))
        let imgUrl = (try? c.decodeIfPresent(String.self, forKey: .url))
            ?? (try? c.decodeIfPresent(String.self, forKey: .imageUrl))
        let rawId = (try? c.decodeIfPresent(String.self, forKey: .id))?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.id = (rawId?.isEmpty == false) ? rawId! : "cast-\(decodedLabel)-\(imgUrl ?? imgPath ?? "default")"
        self.label = decodedLabel
        self.imagePath = imgPath
        self.imageUrl = imgUrl
        self.selected = (try? c.decodeIfPresent(Bool.self, forKey: .selected)) ?? false
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(label, forKey: .label)
        try c.encodeIfPresent(imagePath, forKey: .imagePath)
        try c.encodeIfPresent(imageUrl, forKey: .imageUrl)
        try c.encode(selected, forKey: .selected)
    }
}

public struct LunaVideoShotItem: Codable, Identifiable, Equatable, Sendable {
    public let id: String
    public let displayName: String
    public let speaker: String?
    public let dialogue: String?
    public let durationSec: Double?
    public let startAsset: LunaVideoMediaAsset?
    public let endAsset: LunaVideoMediaAsset?
    public let clipAsset: LunaVideoMediaAsset?
    public let revisionCount: Int
    public let status: String

    public var effectiveStartFrame: String? { startAsset?.effectiveMediaRef }
    public var effectiveStartAssetPath: String? { startAsset?.assetPath ?? startAsset?.effectiveMediaRef }
    public var effectiveStartBackup: String? { startAsset?.hasBackup == true ? startAsset?.effectiveBackupRef : nil }
    public var effectiveEndFrame: String? { endAsset?.effectiveMediaRef }
    public var effectiveEndAssetPath: String? { endAsset?.assetPath ?? endAsset?.effectiveMediaRef }
    public var effectiveEndBackup: String? { endAsset?.hasBackup == true ? endAsset?.effectiveBackupRef : nil }
    public var effectiveClip: String? { clipAsset?.effectiveMediaRef }

    public var isApproved: Bool { status == "approved" || status == "done" || status == "rendered" }
    public var isRevised: Bool { revisionCount > 1 || status == "revised" }

    private enum CodingKeys: String, CodingKey {
        case id, displayName, title, name, speaker, dialogue, durationSec
        case startFrame, startFrameUrl, startFrameBackup, startFrameBackupUrl
        case endFrame, endFrameUrl, endFrameBackup, endFrameBackupUrl
        case clip, clipPath, clipUrl, revisionCount, status
    }

    public init(
        id: String, displayName: String, speaker: String? = nil, dialogue: String? = nil, durationSec: Double? = nil,
        startAsset: LunaVideoMediaAsset? = nil, endAsset: LunaVideoMediaAsset? = nil, clipAsset: LunaVideoMediaAsset? = nil,
        revisionCount: Int = 1, status: String = "pending"
    ) {
        self.id = id; self.displayName = displayName; self.speaker = speaker; self.dialogue = dialogue
        self.durationSec = durationSec; self.startAsset = startAsset; self.endAsset = endAsset
        self.clipAsset = clipAsset; self.revisionCount = revisionCount; self.status = status
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let name = (try? c.decodeIfPresent(String.self, forKey: .displayName))
            ?? (try? c.decodeIfPresent(String.self, forKey: .title))
            ?? (try? c.decodeIfPresent(String.self, forKey: .name))
            ?? "镜头画面"
        let dlg = try? c.decodeIfPresent(String.self, forKey: .dialogue)
        let rawId = (try? c.decodeIfPresent(String.self, forKey: .id))?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.id = (rawId?.isEmpty == false) ? rawId! : "shot-\(name)-\(dlg?.prefix(24) ?? "")"
        self.displayName = name
        self.speaker = try? c.decodeIfPresent(String.self, forKey: .speaker)
        self.dialogue = dlg
        self.durationSec = try? c.decodeIfPresent(Double.self, forKey: .durationSec)

        if let sObj = try? c.decodeIfPresent(LunaVideoMediaAsset.self, forKey: .startFrame) {
            self.startAsset = sObj
        } else {
            let sp = try? c.decodeIfPresent(String.self, forKey: .startFrame)
            let su = try? c.decodeIfPresent(String.self, forKey: .startFrameUrl)
            let sbp = try? c.decodeIfPresent(String.self, forKey: .startFrameBackup)
            let sbu = try? c.decodeIfPresent(String.self, forKey: .startFrameBackupUrl)
            self.startAsset = (sp != nil || su != nil) ? LunaVideoMediaAsset(assetPath: sp, url: su, hasBackup: sbp != nil || sbu != nil, backupAssetPath: sbp, backupUrl: sbu) : nil
        }

        if let eObj = try? c.decodeIfPresent(LunaVideoMediaAsset.self, forKey: .endFrame) {
            self.endAsset = eObj
        } else {
            let ep = try? c.decodeIfPresent(String.self, forKey: .endFrame)
            let eu = try? c.decodeIfPresent(String.self, forKey: .endFrameUrl)
            let ebp = try? c.decodeIfPresent(String.self, forKey: .endFrameBackup)
            let ebu = try? c.decodeIfPresent(String.self, forKey: .endFrameBackupUrl)
            self.endAsset = (ep != nil || eu != nil) ? LunaVideoMediaAsset(assetPath: ep, url: eu, hasBackup: ebp != nil || ebu != nil, backupAssetPath: ebp, backupUrl: ebu) : nil
        }

        if let clObj = try? c.decodeIfPresent(LunaVideoMediaAsset.self, forKey: .clip) {
            self.clipAsset = clObj
        } else {
            let cp = try? c.decodeIfPresent(String.self, forKey: .clipPath)
            let cu = try? c.decodeIfPresent(String.self, forKey: .clipUrl)
            self.clipAsset = (cp != nil || cu != nil) ? LunaVideoMediaAsset(assetPath: cp, url: cu) : nil
        }

        self.revisionCount = (try? c.decodeIfPresent(Int.self, forKey: .revisionCount)) ?? 1
        self.status = (try? c.decodeIfPresent(String.self, forKey: .status)) ?? "pending"
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(displayName, forKey: .displayName)
        try c.encodeIfPresent(speaker, forKey: .speaker)
        try c.encodeIfPresent(dialogue, forKey: .dialogue)
        try c.encodeIfPresent(durationSec, forKey: .durationSec)
        try c.encodeIfPresent(startAsset, forKey: .startFrame)
        try c.encodeIfPresent(endAsset, forKey: .endFrame)
        try c.encodeIfPresent(clipAsset, forKey: .clip)
        try c.encode(revisionCount, forKey: .revisionCount)
        try c.encode(status, forKey: .status)
    }
}

public struct LunaVideoSegmentItem: Codable, Identifiable, Equatable, Sendable {
    public let id: String
    public let displayName: String
    public let bgmStyle: String?
    public let finalVideoPath: String?
    public let finalVideoUrl: String?
    public let shots: [LunaVideoShotItem]

    public var effectiveFinalVideo: String? {
        if let u = finalVideoUrl?.trimmingCharacters(in: .whitespacesAndNewlines), !u.isEmpty { return u }
        if let p = finalVideoPath?.trimmingCharacters(in: .whitespacesAndNewlines), !p.isEmpty { return p }
        return nil
    }

    private enum CodingKeys: String, CodingKey {
        case id, displayName, title, name, bgmStyle, finalVideoPath, finalVideoUrl, shots
    }

    public init(id: String, displayName: String, bgmStyle: String? = nil, finalVideoPath: String? = nil, finalVideoUrl: String? = nil, shots: [LunaVideoShotItem] = []) {
        self.id = id; self.displayName = displayName; self.bgmStyle = bgmStyle
        self.finalVideoPath = finalVideoPath; self.finalVideoUrl = finalVideoUrl; self.shots = shots
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let name = (try? c.decodeIfPresent(String.self, forKey: .displayName))
            ?? (try? c.decodeIfPresent(String.self, forKey: .title))
            ?? (try? c.decodeIfPresent(String.self, forKey: .name))
            ?? "视频片段"
        let rawId = (try? c.decodeIfPresent(String.self, forKey: .id))?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.id = (rawId?.isEmpty == false) ? rawId! : "seg-\(name)"
        self.displayName = name
        self.bgmStyle = try? c.decodeIfPresent(String.self, forKey: .bgmStyle)
        self.finalVideoPath = try? c.decodeIfPresent(String.self, forKey: .finalVideoPath)
        self.finalVideoUrl = try? c.decodeIfPresent(String.self, forKey: .finalVideoUrl)
        self.shots = (try? c.decodeIfPresent([LunaVideoShotItem].self, forKey: .shots)) ?? []
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(displayName, forKey: .displayName)
        try c.encodeIfPresent(bgmStyle, forKey: .bgmStyle)
        try c.encodeIfPresent(finalVideoPath, forKey: .finalVideoPath)
        try c.encodeIfPresent(finalVideoUrl, forKey: .finalVideoUrl)
        try c.encode(shots, forKey: .shots)
    }
}

public struct LunaVideoScriptItem: Codable, Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let summary: String
    public let content: String
    public let truncated: Bool
    public let totalLength: Int
    public let relativePath: String?
    public let updatedAt: String?

    public var displaySummary: String {
        let trimmedSummary = Self.stripMarkdownForSummary(summary)
        if !trimmedSummary.isEmpty { return trimmedSummary }
        let trimmedContent = Self.stripMarkdownForSummary(content)
        if trimmedContent.isEmpty { return "暂无文案摘要" }
        return trimmedContent.count > 140 ? String(trimmedContent.prefix(140)) + "…" : trimmedContent
    }

    /// 将 Markdown 摘要/正文清洗为干净可读的纯文本，供折叠态预览与节点画布卡片展示，避免裸露 `###`/`**`/`>`/反引号源码。
    public static func stripMarkdownForSummary(_ raw: String) -> String {
        let normalized = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else { return "" }

        var cleanedLines: [String] = []
        for rawLine in normalized.components(separatedBy: "\n") {
            var line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            // 跳过围栏与分隔线
            if line.hasPrefix("```") || line.hasPrefix("~~~") { continue }
            let compactRule = line.replacingOccurrences(of: " ", with: "")
            if compactRule.count >= 3, (compactRule.allSatisfy { $0 == "-" } || compactRule.allSatisfy { $0 == "*" } || compactRule.allSatisfy { $0 == "_" }) {
                continue
            }
            // 剥离引用前缀 `>`
            while line.hasPrefix(">") {
                line = String(line.dropFirst()).trimmingCharacters(in: .whitespaces)
            }
            // 剥离标题前缀 `#`~`######`
            let hashes = line.prefix { $0 == "#" }
            if (1...6).contains(hashes.count) {
                let rest = line.dropFirst(hashes.count)
                if rest.isEmpty { continue }
                if hashes.count >= 2 || [" ", "\t", "\u{3000}"].contains(rest.first) {
                    line = String(rest).trimmingCharacters(in: .whitespaces)
                }
            }
            // 剥离任务列表与无序列表前缀
            let lower = line.lowercased()
            if lower.hasPrefix("- [x] ") || lower.hasPrefix("* [x] ") || lower.hasPrefix("- [ ] ") || lower.hasPrefix("* [ ] ") {
                line = String(line.dropFirst(6)).trimmingCharacters(in: .whitespaces)
            } else if ["- ", "* ", "+ ", "• "].contains(where: line.hasPrefix) {
                line = String(line.dropFirst(2)).trimmingCharacters(in: .whitespaces)
            }
            // 剥离行内链接 `[label](url)` -> `label`
            if line.contains("]("),
               let linkRegex = try? NSRegularExpression(pattern: #"\[([^\]]+)\]\([^)]+\)"#) {
                let ns = line as NSString
                line = linkRegex.stringByReplacingMatches(in: line, range: NSRange(location: 0, length: ns.length), withTemplate: "$1")
            }
            // 剥离行内强调与代码反引号
            line = line
                .replacingOccurrences(of: "**", with: "")
                .replacingOccurrences(of: "__", with: "")
                .replacingOccurrences(of: "~~", with: "")
                .replacingOccurrences(of: "`", with: "")
                .trimmingCharacters(in: .whitespaces)
            if !line.isEmpty {
                cleanedLines.append(line)
            }
        }
        return cleanedLines.joined(separator: "\n")
    }

    private enum CodingKeys: String, CodingKey {
        case id, title, name, summary, excerpt, content, text, body, truncated, totalLength, relativePath, updatedAt
    }

    public init(
        id: String,
        title: String,
        summary: String = "",
        content: String = "",
        truncated: Bool = false,
        totalLength: Int? = nil,
        relativePath: String? = nil,
        updatedAt: String? = nil
    ) {
        self.id = id
        self.title = title
        self.summary = summary
        self.content = content
        self.truncated = truncated
        self.totalLength = totalLength ?? content.count
        self.relativePath = relativePath
        self.updatedAt = updatedAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let decodedTitle = (try? c.decodeIfPresent(String.self, forKey: .title))
            ?? (try? c.decodeIfPresent(String.self, forKey: .name))
            ?? "项目文案"
        let relPath = try? c.decodeIfPresent(String.self, forKey: .relativePath)
        let rawId = (try? c.decodeIfPresent(String.self, forKey: .id))?.trimmingCharacters(in: .whitespacesAndNewlines)
        let fallbackAnchor = (relPath?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 } ?? decodedTitle
        self.id = (rawId?.isEmpty == false) ? rawId! : "script-\(fallbackAnchor)"
        self.title = decodedTitle
        self.summary = (try? c.decodeIfPresent(String.self, forKey: .summary))
            ?? (try? c.decodeIfPresent(String.self, forKey: .excerpt))
            ?? ""
        let body = (try? c.decodeIfPresent(String.self, forKey: .content))
            ?? (try? c.decodeIfPresent(String.self, forKey: .text))
            ?? (try? c.decodeIfPresent(String.self, forKey: .body))
            ?? ""
        self.content = body
        self.truncated = (try? c.decodeIfPresent(Bool.self, forKey: .truncated)) ?? false
        self.totalLength = (try? c.decodeIfPresent(Int.self, forKey: .totalLength)) ?? body.count
        self.relativePath = relPath
        self.updatedAt = try? c.decodeIfPresent(String.self, forKey: .updatedAt)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(title, forKey: .title)
        try c.encode(summary, forKey: .summary)
        try c.encode(content, forKey: .content)
        try c.encode(truncated, forKey: .truncated)
        try c.encode(totalLength, forKey: .totalLength)
        try c.encodeIfPresent(relativePath, forKey: .relativePath)
        try c.encodeIfPresent(updatedAt, forKey: .updatedAt)
    }
}

public struct LunaVideoProjectSnapshot: Codable, Identifiable, Equatable, Sendable {
    public let projectId: String
    public let title: String
    public let threadId: String?
    public let executionMode: String?
    public let aspect: String?
    public let currentStageId: String?
    public let currentStageLabel: String?
    public let gateStatus: String?
    public let waitingApproval: Bool
    public let statusBadge: String?
    public let statusLine: String?
    public let updatedAt: String?
    public let coverUrl: String?
    public let bgm: LunaVideoBgmInfo?
    public let scriptCount: Int
    public let stages: [LunaVideoProjectStage]
    public let scripts: [LunaVideoScriptItem]
    public let castOptions: [LunaVideoCastOption]
    public let segments: [LunaVideoSegmentItem]

    public var id: String { projectId }
    public var isWaitingApproval: Bool { waitingApproval || gateStatus == "waiting_approval" }
    public var isRunning: Bool { gateStatus == "running" || gateStatus == "in_progress" || stages.contains(where: \.isRunning) }

    public var totalShotCount: Int { segments.reduce(0) { $0 + $1.shots.count } }

    public var gateActionLabels: (primary: String, secondary: String, isHighCost: Bool) {
        switch currentStageId {
        case "script":
            return ("文案满意，开始定妆", "修改文案", false)
        case "casting":
            return ("就用这套造型，出首尾帧", "换一批造型", false)
        case "keyframes":
            return ("满意，开始拍片", "还要微调几张", true)
        case "render", "final":
            return ("成片满意，准备收片", "换配乐或重拍某镜", false)
        default:
            return ("满意，进入下一步", "再调整一下", false)
        }
    }

    private enum CodingKeys: String, CodingKey {
        case projectId, id, title, name, threadId, executionMode, aspect
        case currentStageId, currentStageLabel, gateStatus, waitingApproval
        case statusBadge, statusLine, updatedAt, coverUrl, bgm
        case scriptCount, stages, scripts, castOptions, segments
    }

    public init(
        projectId: String, title: String, threadId: String? = nil, executionMode: String? = nil,
        aspect: String? = nil, currentStageId: String? = nil, currentStageLabel: String? = nil,
        gateStatus: String? = nil, waitingApproval: Bool = false,
        statusBadge: String? = nil, statusLine: String? = nil, updatedAt: String? = nil,
        coverUrl: String? = nil, bgm: LunaVideoBgmInfo? = nil,
        scriptCount: Int? = nil,
        stages: [LunaVideoProjectStage] = [],
        scripts: [LunaVideoScriptItem] = [],
        castOptions: [LunaVideoCastOption] = [],
        segments: [LunaVideoSegmentItem] = []
    ) {
        self.projectId = projectId; self.title = title; self.threadId = threadId
        self.executionMode = executionMode; self.aspect = aspect; self.currentStageId = currentStageId
        self.currentStageLabel = currentStageLabel; self.gateStatus = gateStatus
        self.waitingApproval = waitingApproval; self.statusBadge = statusBadge; self.statusLine = statusLine
        self.updatedAt = updatedAt; self.coverUrl = coverUrl; self.bgm = bgm
        self.scriptCount = scriptCount ?? scripts.count
        self.stages = stages; self.scripts = scripts; self.castOptions = castOptions; self.segments = segments
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let pid = (try? c.decodeIfPresent(String.self, forKey: .projectId))
            ?? (try? c.decodeIfPresent(String.self, forKey: .id))
            ?? UUID().uuidString
        self.projectId = pid
        self.title = (try? c.decodeIfPresent(String.self, forKey: .title))
            ?? (try? c.decodeIfPresent(String.self, forKey: .name))
            ?? "未命名视频项目"
        self.threadId = try? c.decodeIfPresent(String.self, forKey: .threadId)
        self.executionMode = try? c.decodeIfPresent(String.self, forKey: .executionMode)
        self.aspect = try? c.decodeIfPresent(String.self, forKey: .aspect)
        self.currentStageId = try? c.decodeIfPresent(String.self, forKey: .currentStageId)
        self.currentStageLabel = try? c.decodeIfPresent(String.self, forKey: .currentStageLabel)
        self.gateStatus = try? c.decodeIfPresent(String.self, forKey: .gateStatus)
        self.waitingApproval = (try? c.decodeIfPresent(Bool.self, forKey: .waitingApproval)) ?? (self.gateStatus == "waiting_approval")
        self.statusBadge = try? c.decodeIfPresent(String.self, forKey: .statusBadge)
        self.statusLine = try? c.decodeIfPresent(String.self, forKey: .statusLine)
        self.updatedAt = try? c.decodeIfPresent(String.self, forKey: .updatedAt)
        self.coverUrl = try? c.decodeIfPresent(String.self, forKey: .coverUrl)
        self.bgm = try? c.decodeIfPresent(LunaVideoBgmInfo.self, forKey: .bgm)
        self.stages = (try? c.decodeIfPresent([LunaVideoProjectStage].self, forKey: .stages)) ?? []
        let decodedScripts = (try? c.decodeIfPresent([LunaVideoScriptItem].self, forKey: .scripts)) ?? []
        self.scripts = decodedScripts
        self.scriptCount = (try? c.decodeIfPresent(Int.self, forKey: .scriptCount)) ?? decodedScripts.count
        self.castOptions = (try? c.decodeIfPresent([LunaVideoCastOption].self, forKey: .castOptions)) ?? []
        self.segments = (try? c.decodeIfPresent([LunaVideoSegmentItem].self, forKey: .segments)) ?? []
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(projectId, forKey: .projectId)
        try c.encode(title, forKey: .title)
        try c.encodeIfPresent(threadId, forKey: .threadId)
        try c.encodeIfPresent(executionMode, forKey: .executionMode)
        try c.encodeIfPresent(aspect, forKey: .aspect)
        try c.encodeIfPresent(currentStageId, forKey: .currentStageId)
        try c.encodeIfPresent(currentStageLabel, forKey: .currentStageLabel)
        try c.encodeIfPresent(gateStatus, forKey: .gateStatus)
        try c.encode(waitingApproval, forKey: .waitingApproval)
        try c.encodeIfPresent(statusBadge, forKey: .statusBadge)
        try c.encodeIfPresent(statusLine, forKey: .statusLine)
        try c.encodeIfPresent(updatedAt, forKey: .updatedAt)
        try c.encodeIfPresent(coverUrl, forKey: .coverUrl)
        try c.encodeIfPresent(bgm, forKey: .bgm)
        try c.encode(scriptCount, forKey: .scriptCount)
        try c.encode(stages, forKey: .stages)
        try c.encode(scripts, forKey: .scripts)
        try c.encode(castOptions, forKey: .castOptions)
        try c.encode(segments, forKey: .segments)
    }
}

private struct LunaVideoProjectDetailEnvelope: Decodable, Sendable {
    let ok: Bool?
    let project: LunaVideoProjectSnapshot?
}

/// 兼容服务端多种响应包络（{ activeProject, projects } / { project } / { items } / 数组 / 单对象）
public struct LunaVideoActiveProjectsResponse: Decodable, Sendable {
    public let activeProject: LunaVideoProjectSnapshot?
    public let projects: [LunaVideoProjectSnapshot]

    private enum CodingKeys: String, CodingKey {
        case activeProject, project, projects, items, data
    }

    public init(activeProject: LunaVideoProjectSnapshot?, projects: [LunaVideoProjectSnapshot]) {
        self.activeProject = activeProject
        self.projects = projects
    }

    public init(from decoder: Decoder) throws {
        if let arr = try? [LunaVideoProjectSnapshot](from: decoder) {
            self.projects = arr
            self.activeProject = arr.first
            return
        }
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let active = (try? c.decodeIfPresent(LunaVideoProjectSnapshot.self, forKey: .activeProject))
            ?? (try? c.decodeIfPresent(LunaVideoProjectSnapshot.self, forKey: .project))
        var list = (try? c.decodeIfPresent([LunaVideoProjectSnapshot].self, forKey: .projects))
            ?? (try? c.decodeIfPresent([LunaVideoProjectSnapshot].self, forKey: .items))
            ?? []
        if let active, !list.contains(where: { $0.projectId == active.projectId }) {
            list.insert(active, at: 0)
        }
        if list.isEmpty, active == nil, let single = try? LunaVideoProjectSnapshot(from: decoder), !single.title.isEmpty, single.title != "未命名视频项目" || !single.stages.isEmpty || !single.scripts.isEmpty || !single.segments.isEmpty {
            list = [single]
            self.activeProject = single
            self.projects = list
            return
        }
        self.activeProject = active ?? list.first
        self.projects = list
    }
}

// MARK: - 2. 静默指令元数据构造器（彻底替代明文拼接咒语）

public enum LunaVideoClientActionKind: String, Sendable {
    case editScript = "edit_script"
    case fixFrame = "fix_frame"
    case selectCast = "select_cast"
    case approveGate = "approve_gate"
    case changeBgm = "change_bgm"
    case revertFrame = "revert_frame"
}

public struct LunaVideoActionPayload: Sendable {
    public let projectId: String
    public let action: LunaVideoClientActionKind
    public var scriptId: String? = nil
    public var shotId: String? = nil
    public var frame: String? = nil // "start" | "end"
    public var assetPath: String? = nil
    public var castOptionId: String? = nil
    public var segmentId: String? = nil
    public var bgmStyle: String? = nil
    public var preserveOthers: Bool = true

    public func toDictionary() -> [String: Any] {
        var dict: [String: Any] = [
            "projectId": projectId,
            "action": action.rawValue,
            "preserveOthers": preserveOthers
        ]
        if let scriptId, !scriptId.isEmpty { dict["scriptId"] = scriptId }
        if let shotId, !shotId.isEmpty { dict["shotId"] = shotId }
        if let frame, !frame.isEmpty { dict["frame"] = frame }
        if let assetPath, !assetPath.isEmpty { dict["assetPath"] = assetPath }
        if let castOptionId, !castOptionId.isEmpty { dict["castOptionId"] = castOptionId }
        if let segmentId, !segmentId.isEmpty { dict["segmentId"] = segmentId }
        if let bgmStyle, !bgmStyle.isEmpty { dict["bgmStyle"] = bgmStyle }
        return dict
    }
}

enum LunaVideoClientContextBuilder {
    static func build(
        preferences: LunaVideoCreativeParams? = nil,
        executionMode: LunaVideoExecutionMode? = nil,
        action: LunaVideoActionPayload? = nil
    ) -> [String: Any]? {
        var ctx: [String: Any] = [:]
        if let executionMode {
            let prefs = (preferences ?? LunaVideoCreativeParams()).silentPreferencesDictionary(executionMode: executionMode)
            ctx["videoPreferences"] = prefs
        }
        if let action {
            ctx["videoAction"] = action.toDictionary()
        }
        return ctx.isEmpty ? nil : ctx
    }
}

// MARK: - 3. 视频项目真值 Store（精准对接 GET /api/video-studio/projects 与 /:id + 静默降级）

@MainActor
@Observable
public final class LunaVideoProjectStore {
    public static let shared = LunaVideoProjectStore()

    public private(set) var projects: [LunaVideoProjectSnapshot] = []
    public private(set) var detailsById: [String: LunaVideoProjectSnapshot] = [:]
    public var selectedProjectId: String? = nil
    public private(set) var isLoading = false
    public private(set) var isEndpointAvailable = true
    public private(set) var lastLoadError: String? = nil
    public private(set) var lastRefreshedAt: Date? = nil

    private var lastLoadedThreadId: String = ""

    private init() {}

    public var activeProject: LunaVideoProjectSnapshot? {
        let targetId = selectedProjectId ?? projects.first?.projectId
        guard let targetId else { return nil }
        return detailsById[targetId] ?? projects.first(where: { $0.projectId == targetId })
    }

    public var hasWaitingApprovalProject: Bool {
        projects.contains(where: \.isWaitingApproval)
    }

    public func selectProject(_ projectId: String) {
        selectedProjectId = projectId
        Task { await loadProjectDetail(projectId: projectId, force: false) }
    }

    public func refresh(threadId: String? = nil, force: Bool = false) async {
        let maus = LunaMausBotStore.shared
        let baseURL = APIClient.trimBaseURL(maus.baseURL)
        let token = maus.resolvedToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !baseURL.isEmpty, !token.isEmpty else { return }
        if isLoading && !force { return }

        isLoading = true
        defer { isLoading = false }

        let tid = (threadId ?? lastLoadedThreadId).trimmingCharacters(in: .whitespacesAndNewlines)
        if !tid.isEmpty { lastLoadedThreadId = tid }

        do {
            let data = try await APIClient.shared.getData(
                baseURL: baseURL,
                token: token,
                path: "/api/video-studio/projects",
                timeout: 15,
                coalesce: !force
            )
            let decoded = try LunaJSON.decoder.decode(LunaVideoActiveProjectsResponse.self, from: data)
            isEndpointAvailable = true
            lastLoadError = nil
            lastRefreshedAt = Date()
            if projects != decoded.projects {
                projects = decoded.projects
            }
            let nextSelected: String?
            if let currentId = selectedProjectId, decoded.projects.contains(where: { $0.projectId == currentId }) {
                nextSelected = currentId
            } else {
                nextSelected = decoded.activeProject?.projectId ?? decoded.projects.first?.projectId
            }
            if selectedProjectId != nextSelected {
                selectedProjectId = nextSelected
            }
            if let nextSelected {
                await loadProjectDetail(projectId: nextSelected, force: force)
            }
        } catch let APIClient.ClientError.httpStatus(code, _) where code == 404 || code == 501 {
            // 旧版电脑端尚未升级视频工坊接口时静默降级，绝不弹报错框
            isEndpointAvailable = false
            lastLoadError = nil
            projects = []
            detailsById = [:]
            selectedProjectId = nil
        } catch {
            lastLoadError = "视频项目暂时没刷新出来，点右上角重试即可"
        }
    }

    public func loadProjectDetail(projectId: String, force: Bool = false) async {
        let maus = LunaMausBotStore.shared
        let baseURL = APIClient.trimBaseURL(maus.baseURL)
        let token = maus.resolvedToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !baseURL.isEmpty, !token.isEmpty, !projectId.isEmpty else { return }
        if !force, let cached = detailsById[projectId], !cached.segments.isEmpty || !cached.stages.isEmpty || !cached.scripts.isEmpty { return }
        let encId = projectId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? projectId
        do {
            let data = try await APIClient.shared.getData(
                baseURL: baseURL,
                token: token,
                path: "/api/video-studio/projects/\(encId)",
                timeout: 18,
                coalesce: !force
            )
            let env = try LunaJSON.decoder.decode(LunaVideoProjectDetailEnvelope.self, from: data)
            if let detail = env.project, detailsById[projectId] != detail {
                detailsById[projectId] = detail
            }
        } catch {
            // 详情拉取失败保留列表摘要不崩溃
        }
    }

    public func handleSSEProjectEvent() {
        Task { await refresh(threadId: lastLoadedThreadId, force: true) }
    }

    /// 统一解析项目媒体资源地址（精准对齐 /api/video-studio/projects/:id/media?path=...）
    public func resolvedAssetURL(projectId: String, rawRef: String) -> URL? {
        let trimmed = rawRef.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.hasPrefix("http://") || trimmed.hasPrefix("https://") {
            return URL(string: trimmed)
        }
        let base = APIClient.trimBaseURL(LunaMausBotStore.shared.baseURL)
        guard !base.isEmpty else { return nil }
        if trimmed.hasPrefix("/") {
            return URL(string: base + trimmed)
        }
        let encProject = projectId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? projectId
        let encPath = trimmed.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? trimmed
        return URL(string: "\(base)/api/video-studio/projects/\(encProject)/media?path=\(encPath)")
    }
}

// MARK: - 4. 鉴权媒体加载视图（报错说人话 + 原位一键重试）

private final class LunaVideoCanvasImageCache {
    static let shared = LunaVideoCanvasImageCache()
    private let cache: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        c.countLimit = 48
        c.totalCostLimit = 36 * 1024 * 1024
        return c
    }()
    func image(for key: String) -> UIImage? { cache.object(forKey: key as NSString) }
    func set(_ image: UIImage, for key: String) {
        let cost = image.cgImage.map { max(1, $0.bytesPerRow * $0.height) } ?? 1024
        cache.setObject(image, forKey: key as NSString, cost: cost)
    }
}

struct LunaVideoAssetImageView: View {
    let projectId: String
    let assetRef: String
    var aspectRatio: CGFloat = 9.0 / 16.0
    var cornerRadius: CGFloat = 12
    var highResolution: Bool = false

    @State private var image: UIImage? = nil
    @State private var isLoading = false
    @State private var loadFailed = false
    @State private var reloadToken = 0

    private var cacheKey: String { "\(projectId)|\(assetRef)|\(highResolution ? "hd" : "thumb")" }

    init(projectId: String, assetRef: String, aspectRatio: CGFloat = 9.0 / 16.0, cornerRadius: CGFloat = 12, highResolution: Bool = false) {
        self.projectId = projectId
        self.assetRef = assetRef
        self.aspectRatio = aspectRatio
        self.cornerRadius = cornerRadius
        self.highResolution = highResolution
        let key = "\(projectId)|\(assetRef)|\(highResolution ? "hd" : "thumb")"
        let hit = LunaVideoCanvasImageCache.shared.image(for: key)
        self._image = State(initialValue: hit)
        self._isLoading = State(initialValue: hit == nil)
    }

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .transition(.opacity)
            } else if loadFailed {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(LunaColors.surfaceRecessed)
                    .overlay {
                        VStack(spacing: 8) {
                            Image(systemName: "photo.badge.exclamationmark")
                                .font(.system(size: 18))
                                .foregroundStyle(LunaColors.secondaryText)
                            Text("这张画面暂时没刷出来")
                                .font(.caption2)
                                .foregroundStyle(LunaColors.secondaryText)
                                .multilineTextAlignment(.center)
                            Button("重新加载") {
                                LunaHaptics.selection()
                                reloadToken += 1
                            }
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(LunaColors.accent)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(LunaColors.accentSoft, in: Capsule())
                            .buttonStyle(.plain)
                        }
                        .padding(8)
                    }
            } else {
                LunaImageSkeletonPlaceholder(caption: "加载画面…", cornerRadius: cornerRadius)
            }
        }
        .aspectRatio(aspectRatio, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).strokeBorder(LunaColors.separator, lineWidth: 0.6))
        .task(id: "\(cacheKey)#\(reloadToken)") {
            await loadImage(forceRefresh: reloadToken > 0)
        }
    }

    private func loadImage(forceRefresh: Bool) async {
        if !forceRefresh, let hit = LunaVideoCanvasImageCache.shared.image(for: cacheKey) {
            image = hit
            loadFailed = false
            isLoading = false
            return
        }
        guard let url = LunaVideoProjectStore.shared.resolvedAssetURL(projectId: projectId, rawRef: assetRef) else {
            loadFailed = true
            isLoading = false
            return
        }
        isLoading = true
        loadFailed = false
        defer { isLoading = false }
        let maus = LunaMausBotStore.shared
        let safeToken = LunaMediaCacheService.isSameOrigin(url: url, gatewayBaseURL: maus.baseURL) ? maus.resolvedToken : ""
        let maxPx: CGFloat = highResolution ? 1800 : 520
        do {
            let res = try await LunaMediaCacheService.shared.fetchThumbnailData(
                urlOrPath: url.absoluteString,
                thumbUrl: nil,
                filename: (assetRef as NSString).lastPathComponent,
                baseURL: maus.baseURL,
                token: safeToken,
                width: highResolution ? 1600 : 480,
                forceRefresh: forceRefresh
            )
            let decoded = await Task.detached(priority: .userInitiated) {
                LunaChatImageMemoryCache.downsampledThumbnail(from: res.data, maxPixelSize: maxPx)
            }.value
            guard let decoded else {
                loadFailed = true
                return
            }
            LunaVideoCanvasImageCache.shared.set(decoded, for: cacheKey)
            withAnimation(.easeInOut(duration: 0.16)) {
                image = decoded
            }
        } catch {
            loadFailed = true
        }
    }
}

// MARK: - 5. 方案 B：双层差异化全屏画布视频工坊（iPhone 原生分镜墙 + 大屏/可选 xyflow 节点画布）

enum LunaVideoCanvasViewMode: String, CaseIterable, Identifiable {
    case storyboardWall = "分镜墙"
    case nodeCanvas = "节点画布"
    var id: String { rawValue }
    var symbolName: String { self == .storyboardWall ? "rectangle.grid.1x2.fill" : "point.3.connected.trianglepath.dotted" }
}

enum LunaVideoStudioComposerPolicy {
    static func trimmedDraft(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 与主聊天输入栏保持一致：只要有非空内容且不在当前发送中就允许发送，不被外部 isBusy 静默锁死。
    static func canSendComposer(text: String, isSending: Bool, isBusy: Bool) -> Bool {
        let _ = isBusy
        return !trimmedDraft(text).isEmpty && !isSending
    }

    /// 关卡放行按钮仅防当前并发发送，不被外部 isBusy 静默锁死。
    static func canTriggerGateAction(isSending: Bool, isBusy: Bool) -> Bool {
        let _ = isBusy
        return !isSending
    }

    static func canSendFrameFix(note: String, referenceImageCount: Int) -> Bool {
        !trimmedDraft(note).isEmpty || referenceImageCount > 0
    }

    static func canSendScriptEdit(note: String) -> Bool {
        !trimmedDraft(note).isEmpty
    }
}

struct LunaVideoStudioCanvasView: View {
    let bot: LunaMausBot
    let threadId: String
    let botDisplayName: String
    let isBusy: Bool
    @Binding var executionMode: LunaVideoExecutionMode
    @Binding var creativeParams: LunaVideoCreativeParams
    let onBackToChat: () -> Void
    let onSendCommand: (_ text: String, _ images: [LunaPendingChatImage], _ clientContext: [String: Any]?) async -> Bool

    private var projectStore = LunaVideoProjectStore.shared
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    #endif
    @State private var viewMode: LunaVideoCanvasViewMode? = nil
    @State private var selectedSegmentId: String? = nil
    @State private var composerText: String = ""
    @State private var isSending = false
    @FocusState private var isComposerFocused: Bool
    @State private var toastMessage: String? = nil
    @State private var focusedFrameTarget: FocusedFrameTarget? = nil
    @State private var focusedScriptTarget: FocusedScriptTarget? = nil
    @State private var isScriptCardExpanded = false
    @State private var activeVideoPlayTarget: VideoPlayTarget? = nil
    @State private var pendingHighCostAction: PendingHighCostAction? = nil
    @State private var highCostCountdownTask: Task<Void, Never>? = nil

    private struct FocusedScriptTarget: Identifiable {
        let id = UUID()
        let projectId: String
        let scripts: [LunaVideoScriptItem]
        let initialScriptId: String?
        let segments: [LunaVideoSegmentItem]
    }

    private struct VideoPlayTarget: Identifiable {
        let id = UUID()
        let projectId: String
        let mediaRef: String
        let title: String
    }

    private var isLargeScreen: Bool {
        #if os(macOS)
        return true
        #else
        return horizontalSizeClass == .regular
        #endif
    }

    private var effectiveViewMode: LunaVideoCanvasViewMode {
        viewMode ?? (isLargeScreen ? .nodeCanvas : .storyboardWall)
    }

    private struct FocusedFrameTarget: Identifiable {
        let id = UUID()
        let projectId: String
        let shot: LunaVideoShotItem
        let frameRole: String // "start" | "end"
        let assetRef: String
        let backupRef: String?
        var roleLabel: String { frameRole == "start" ? "首帧" : "尾帧" }
    }

    private struct PendingHighCostAction {
        let label: String
        let message: String
        let context: [String: Any]?
        var secondsLeft: Double
    }

    private var canSendComposer: Bool {
        LunaVideoStudioComposerPolicy.canSendComposer(text: composerText, isSending: isSending, isBusy: isBusy)
    }

    private var canTriggerGateAction: Bool {
        LunaVideoStudioComposerPolicy.canTriggerGateAction(isSending: isSending, isBusy: isBusy)
    }

    private var activeProject: LunaVideoProjectSnapshot? { projectStore.activeProject }

    private var currentSegment: LunaVideoSegmentItem? {
        guard let project = activeProject, !project.segments.isEmpty else { return nil }
        if let id = selectedSegmentId, let hit = project.segments.first(where: { $0.id == id }) {
            return hit
        }
        return project.segments.first
    }

    var body: some View {
        VStack(spacing: 0) {
            topDirectorBar
            if let project = activeProject, !project.stages.isEmpty {
                realStageStrip(project: project)
            }
            Divider().overlay(LunaColors.separator)

            // 主画布容器区（后续可无缝替换为 GitHub 选定的成熟无限画布/分镜墙实现）
            ZStack(alignment: .top) {
                canvasStageViewport
                if let toast = toastMessage {
                    Text(toast)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background(Color.black.opacity(0.78), in: Capsule())
                        .padding(.top, 10)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            bottomOverlayDock
                .zIndex(10)
        }
        .background(LunaColors.background)
        .task(id: threadId) {
            await projectStore.refresh(threadId: threadId)
        }
        .onDisappear {
            highCostCountdownTask?.cancel()
        }
        .sheet(item: $focusedFrameTarget) { target in
            LunaVideoFrameFocusSheet(
                projectId: target.projectId,
                shot: target.shot,
                frameRole: target.frameRole,
                assetRef: target.assetRef,
                backupRef: target.backupRef,
                onFixFrame: { note, refImages in
                    let action = LunaVideoActionPayload(
                        projectId: target.projectId,
                        action: .fixFrame,
                        shotId: target.shot.id,
                        frame: target.frameRole,
                        assetPath: target.assetRef,
                        preserveOthers: true
                    )
                    let ctx = LunaVideoClientContextBuilder.build(
                        preferences: creativeParams,
                        executionMode: executionMode,
                        action: action
                    )
                    let cleanText = "只修这一张（\(target.shot.displayName) \(target.roleLabel)）：\(note)"
                    Task {
                        let ok = await onSendCommand(cleanText, refImages, ctx)
                        showToast(ok ? "已发送定点重修要求" : "发送没成功，请稍后重试")
                    }
                },
                onRevertFrame: target.backupRef == nil ? nil : {
                    let action = LunaVideoActionPayload(
                        projectId: target.projectId,
                        action: .revertFrame,
                        shotId: target.shot.id,
                        frame: target.frameRole,
                        assetPath: target.backupRef,
                        preserveOthers: true
                    )
                    let ctx = LunaVideoClientContextBuilder.build(
                        preferences: creativeParams,
                        executionMode: executionMode,
                        action: action
                    )
                    Task {
                        let ok = await onSendCommand("把「\(target.shot.displayName) \(target.roleLabel)」退回上一版画面", [], ctx)
                        showToast(ok ? "已通知退回上一版" : "发送没成功，请稍后重试")
                    }
                }
            )
        }
        .sheet(item: $focusedScriptTarget) { target in
            LunaVideoScriptDetailSheet(
                projectId: target.projectId,
                scripts: target.scripts,
                initialScriptId: target.initialScriptId,
                segments: target.segments,
                onEditScript: { script, instruction in
                    let cleanInstruction = instruction.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !cleanInstruction.isEmpty else { return }
                    let action = LunaVideoActionPayload(
                        projectId: target.projectId,
                        action: .editScript,
                        scriptId: script?.id,
                        preserveOthers: true
                    )
                    let ctx = LunaVideoClientContextBuilder.build(
                        preferences: creativeParams,
                        executionMode: executionMode,
                        action: action
                    )
                    let prefix = script.map { "修改文案（\($0.title)）：" } ?? "修改文案："
                    Task {
                        let ok = await onSendCommand("\(prefix)\(cleanInstruction)", [], ctx)
                        showToast(ok ? "已发送改文案要求" : "发送没成功，请稍后重试")
                    }
                },
                onPrefillComposer: { script in
                    if let script {
                        composerText = "修改文案（\(script.title)）："
                    } else {
                        composerText = "修改文案："
                    }
                    showToast("已填入底部指令条，继续补充修改要求即可")
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(150))
                        isComposerFocused = true
                    }
                }
            )
            #if os(iOS)
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
            #endif
        }
        #if os(iOS)
        .fullScreenCover(item: $activeVideoPlayTarget) { target in
            LunaVideoStudioNativePlayerSheet(projectId: target.projectId, mediaRef: target.mediaRef, title: target.title)
        }
        #else
        .sheet(item: $activeVideoPlayTarget) { target in
            LunaVideoStudioNativePlayerSheet(projectId: target.projectId, mediaRef: target.mediaRef, title: target.title)
                .frame(minWidth: 760, minHeight: 520)
        }
        #endif
    }

    // MARK: 顶部导演栏（一键返回聊天 + 项目切换 + 片子设定折叠菜单）

    private var topDirectorBar: some View {
        HStack(spacing: 10) {
            Button {
                LunaHaptics.selection()
                onBackToChat()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.left").font(.system(size: 13, weight: .semibold))
                    Text("返回聊天").font(.system(size: 14, weight: .semibold))
                }
                .foregroundStyle(LunaColors.accent)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(LunaColors.accentSoft, in: Capsule())
            }
            .buttonStyle(.plain)

            Spacer(minLength: 4)

            if projectStore.projects.count > 1 {
                Menu {
                    ForEach(projectStore.projects) { proj in
                        Button {
                            LunaHaptics.selection()
                            projectStore.selectProject(proj.projectId)
                            selectedSegmentId = nil
                        } label: {
                            Label(proj.title, systemImage: proj.projectId == activeProject?.projectId ? "checkmark" : "film")
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(activeProject?.title ?? "视频工坊")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(LunaColors.primaryText)
                            .lineLimit(1)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(LunaColors.secondaryText)
                    }
                }
            } else {
                Text(activeProject?.title ?? "视频工坊")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(LunaColors.primaryText)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            if activeProject != nil {
                Button {
                    LunaHaptics.selection()
                    withAnimation(.easeInOut(duration: 0.2)) {
                        viewMode = (effectiveViewMode == .storyboardWall) ? .nodeCanvas : .storyboardWall
                    }
                } label: {
                    let nextMode: LunaVideoCanvasViewMode = (effectiveViewMode == .storyboardWall) ? .nodeCanvas : .storyboardWall
                    HStack(spacing: 4) {
                        Image(systemName: nextMode.symbolName).font(.system(size: 11, weight: .semibold))
                        Text(nextMode.rawValue).font(.system(size: 11.5, weight: .semibold)).lineLimit(1)
                    }
                    .foregroundStyle(LunaColors.accent)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .background(LunaColors.accentSoft, in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("切换分镜墙与节点画布")
            }

            Menu {
                Section("制作节奏") {
                    ForEach(LunaVideoExecutionMode.allCases) { mode in
                        Button {
                            LunaHaptics.selection()
                            executionMode = mode
                        } label: {
                            Label(mode.shortTitle, systemImage: executionMode == mode ? "checkmark" : mode.symbolName)
                        }
                    }
                }
                Section("画幅比例") {
                    ForEach(LunaVideoAspectOption.allCases) { opt in
                        Button {
                            LunaHaptics.selection()
                            creativeParams.aspect = opt
                        } label: {
                            Label(opt.rawValue, systemImage: creativeParams.aspect == opt ? "checkmark" : "aspectratio")
                        }
                    }
                }
                Section("画面风格") {
                    Button {
                        creativeParams.style = nil
                    } label: {
                        Label("默认不限", systemImage: creativeParams.style == nil ? "checkmark" : "circle")
                    }
                    ForEach(LunaVideoStyleOption.allCases) { opt in
                        Button {
                            creativeParams.style = opt
                        } label: {
                            Label(opt.rawValue, systemImage: creativeParams.style == opt ? "checkmark" : "paintpalette")
                        }
                    }
                }
                Section("单集时长") {
                    Button {
                        creativeParams.duration = nil
                    } label: {
                        Label("自动适配", systemImage: creativeParams.duration == nil ? "checkmark" : "circle")
                    }
                    ForEach(LunaVideoDurationOption.allCases) { opt in
                        Button {
                            creativeParams.duration = opt
                        } label: {
                            Label(opt.rawValue, systemImage: creativeParams.duration == opt ? "checkmark" : "clock")
                        }
                    }
                }
            } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(LunaColors.secondaryText)
                    .frame(width: 32, height: 32)
                    .background(LunaColors.surfaceElevated, in: Circle())
                    .overlay(Circle().strokeBorder(LunaColors.separator, lineWidth: 0.5))
            }
            .accessibilityLabel("片子设定")

            Button {
                LunaHaptics.selection()
                Task { await projectStore.refresh(threadId: threadId, force: true) }
            } label: {
                Group {
                    if projectStore.isLoading {
                        ProgressView().controlSize(.mini)
                    } else {
                        Image(systemName: "arrow.clockwise").font(.system(size: 13, weight: .semibold))
                    }
                }
                .foregroundStyle(LunaColors.secondaryText)
                .frame(width: 32, height: 32)
                .background(LunaColors.surfaceElevated, in: Circle())
                .overlay(Circle().strokeBorder(LunaColors.separator, lineWidth: 0.5))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("刷新项目进度")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(LunaColors.surfacePrimary.opacity(0.94))
    }

    // MARK: 真实关卡进度条（纯真值驱动，最多 4 关）

    private func realStageStrip(project: LunaVideoProjectSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                ForEach(Array(project.stages.prefix(4).enumerated()), id: \.element.id) { idx, st in
                    HStack(spacing: 4) {
                        if st.isDone {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(LunaColors.success)
                        } else if st.isWaitingApproval {
                            Circle().fill(LunaColors.warning).frame(width: 7, height: 7)
                        } else if st.isRunning {
                            Circle().fill(LunaColors.accent).frame(width: 7, height: 7)
                        } else {
                            Circle().stroke(LunaColors.tertiaryText, lineWidth: 1.2).frame(width: 7, height: 7)
                        }
                        Text(st.title)
                            .font(.caption.weight(st.isWaitingApproval || st.isRunning ? .semibold : .medium))
                            .foregroundStyle(st.isDone || st.isWaitingApproval || st.isRunning ? LunaColors.primaryText : LunaColors.secondaryText)
                            .lineLimit(1)
                    }
                    if idx < min(project.stages.count, 4) - 1 {
                        Spacer(minLength: 2)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 8.5, weight: .semibold))
                            .foregroundStyle(LunaColors.tertiaryText.opacity(0.7))
                        Spacer(minLength: 2)
                    }
                }
            }
            if let line = project.statusLine, !line.isEmpty {
                Text(line)
                    .font(.caption2)
                    .foregroundStyle(LunaColors.secondaryText)
                    .lineLimit(2)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(LunaColors.surfaceSecondary.opacity(0.55))
    }

    // MARK: 主画布区域（iPhone 默认原生分镜墙 / 大屏默认离线 xyflow 节点画布，支持一键互切）

    @ViewBuilder
    private var canvasStageViewport: some View {
        if let project = activeProject {
            if effectiveViewMode == .nodeCanvas {
                LunaVideoXYFlowCanvasContainer(
                    project: project,
                    showMiniMap: isLargeScreen
                ) { event in
                    switch event {
                    case .inspectScript(let scriptId, _):
                        focusedScriptTarget = FocusedScriptTarget(
                            projectId: project.projectId,
                            scripts: project.scripts,
                            initialScriptId: scriptId,
                            segments: project.segments
                        )
                    case .inspectFrame(let shotId, let frameRole):
                        if let shot = project.segments.flatMap(\.shots).first(where: { $0.id == shotId }) {
                            let ref = frameRole == "start" ? shot.effectiveStartFrame : shot.effectiveEndFrame
                            let backup = frameRole == "start" ? shot.effectiveStartBackup : shot.effectiveEndBackup
                            if let ref {
                                focusedFrameTarget = FocusedFrameTarget(
                                    projectId: project.projectId,
                                    shot: shot,
                                    frameRole: frameRole,
                                    assetRef: ref,
                                    backupRef: backup
                                )
                            }
                        }
                    case .playVideo(let mediaRef, let title):
                        activeVideoPlayTarget = VideoPlayTarget(projectId: project.projectId, mediaRef: mediaRef, title: title)
                    case .selectCast(let castId, let label):
                        let action = LunaVideoActionPayload(projectId: project.projectId, action: .selectCast, castOptionId: castId)
                        let ctx = LunaVideoClientContextBuilder.build(preferences: creativeParams, executionMode: executionMode, action: action)
                        Task {
                            let ok = await onSendCommand("就用「\(label)」这套人物造型，继续出首尾帧", [], ctx)
                            showToast(ok ? "已锁定造型「\(label)」" : "发送没成功，请稍后重试")
                        }
                    }
                }
            } else {
                nativeStoryboardScrollView(project: project)
            }
        } else {
            emptyCanvasGuide
        }
    }

    private func nativeStoryboardScrollView(project: LunaVideoProjectSnapshot) -> some View {
        ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    // 01 文案 / 剧本起步卡（支持折叠展开、查看全文与分镜台词、一键改文案；旧版无文案且已推进到后续阶段时平滑隐藏）
                    scriptSection(project: project)

                    // 定妆选角区（若当前处于定妆关或有候选造型）
                    if !project.castOptions.isEmpty {
                        castingSection(project: project)
                    }

                    // 分段切换 + 首尾帧分镜画布墙
                    if !project.segments.isEmpty {
                        if project.segments.count > 1 {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 8) {
                                    ForEach(project.segments) { seg in
                                        let active = seg.id == currentSegment?.id
                                        Button {
                                            LunaHaptics.selection()
                                            selectedSegmentId = seg.id
                                        } label: {
                                            Text(seg.displayName)
                                                .font(.caption.weight(active ? .semibold : .medium))
                                                .foregroundStyle(active ? .white : LunaColors.primaryText)
                                                .padding(.horizontal, 12)
                                                .padding(.vertical, 6)
                                                .background(active ? LunaColors.accent : LunaColors.surfaceElevated, in: Capsule())
                                                .overlay(Capsule().strokeBorder(active ? .clear : LunaColors.separator, lineWidth: 0.6))
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                                .padding(.horizontal, 14)
                            }
                        }

                        if let seg = currentSegment {
                            segmentStoryboardWall(project: project, segment: seg)
                        }
                    } else if project.castOptions.isEmpty {
                        VStack(spacing: 10) {
                            Image(systemName: project.scripts.isEmpty ? "film.stack" : "sparkles.rectangle.stack")
                                .font(.system(size: 28))
                                .foregroundStyle(LunaColors.accent)
                            Text(project.scripts.isEmpty ? "正在准备文案与分镜" : "文案已就绪，等待进入定妆与分镜")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(LunaColors.primaryText)
                            Text(project.statusLine ?? (project.scripts.isEmpty ? "写好文案或画好首尾帧后，会自动铺开在这里供你单指把关。" : "确认上方文案满意后，定妆照和首尾帧会自动铺开在这里。"))
                                .font(.caption)
                                .foregroundStyle(LunaColors.secondaryText)
                                .multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, project.scripts.isEmpty ? 36 : 24)
                        .padding(.horizontal, 24)
                    }
                }
                .padding(.top, 14)
                .padding(.bottom, 32)
                .geometryGroup()
            }
            .scrollDismissesKeyboard(.interactively)
            .scrollIndicators(.visible)
    }

    @ViewBuilder
    private func scriptSection(project: LunaVideoProjectSnapshot) -> some View {
        let shotDialogues: [(shotName: String, speaker: String?, dialogue: String)] = project.segments.flatMap { seg in
            seg.shots.compactMap { shot in
                guard let d = shot.dialogue?.trimmingCharacters(in: .whitespacesAndNewlines), !d.isEmpty else { return nil }
                return (shot.displayName, shot.speaker, d)
            }
        }
        let primaryScript = project.scripts.first
        let isScriptStage = project.currentStageId == "script" || (project.castOptions.isEmpty && project.segments.isEmpty)

        if let script = primaryScript {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .center, spacing: 8) {
                    Image(systemName: "doc.text.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(LunaColors.accent)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text("01 文案 / 剧本")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(LunaColors.accent)
                            if project.scripts.count > 1 {
                                Text("共 \(project.scripts.count) 份")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(LunaColors.secondaryText)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(LunaColors.surfaceRecessed, in: Capsule())
                            }
                        }
                        Text(script.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(LunaColors.primaryText)
                            .lineLimit(isScriptCardExpanded ? 3 : 1)
                    }
                    Spacer(minLength: 6)
                    Button {
                        LunaHaptics.selection()
                        composerText = "修改文案（\(script.title)）："
                        isComposerFocused = true
                        showToast("已填入底部指令条，直接写怎么改即可")
                    } label: {
                        Label("改文案", systemImage: "pencil")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(LunaColors.accent)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(LunaColors.accentSoft, in: Capsule())
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }

                if isScriptCardExpanded {
                    if !script.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        LunaMarkdownView(text: script.content, isUser: false)
                            .equatable()
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12)
                            .background(LunaColors.surfaceRecessed.opacity(0.75), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(LunaColors.separator.opacity(0.6), lineWidth: 0.6))
                        if script.truncated {
                            Text("已展示前 \(script.content.count) 字预览（全文共 \(script.totalLength) 字）")
                                .font(.caption2)
                                .foregroundStyle(LunaColors.tertiaryText)
                        }
                    }

                    if !shotDialogues.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("分镜台词速览")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(LunaColors.secondaryText)
                            ForEach(Array(shotDialogues.prefix(12).enumerated()), id: \.offset) { _, item in
                                HStack(alignment: .top, spacing: 6) {
                                    Text(item.speaker?.isEmpty == false ? "\(item.speaker!)：" : "\(item.shotName)：")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(LunaColors.accent)
                                    inlineScriptText(item.dialogue)
                                        .font(.caption2)
                                        .foregroundStyle(LunaColors.primaryText)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                            }
                        }
                        .padding(10)
                        .background(LunaColors.surfaceSecondary.opacity(0.6), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                } else {
                    Text(script.displaySummary)
                        .font(.caption)
                        .foregroundStyle(LunaColors.secondaryText)
                        .lineLimit(3)
                }

                HStack(spacing: 12) {
                    Button {
                        LunaHaptics.selection()
                        withAnimation(.easeInOut(duration: 0.2)) {
                            isScriptCardExpanded.toggle()
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(isScriptCardExpanded ? "收起文案" : "展开全文与台词")
                                .font(.caption.weight(.semibold))
                            Image(systemName: isScriptCardExpanded ? "chevron.up" : "chevron.down")
                                .font(.system(size: 10, weight: .semibold))
                        }
                        .foregroundStyle(LunaColors.accent)
                    }
                    .buttonStyle(.plain)

                    Spacer()

                    Button {
                        LunaHaptics.selection()
                        let copyPayload = script.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? script.displaySummary : script.content
                        LunaClipboard.copy(copyPayload)
                        showToast("已复制文案全文")
                    } label: {
                        Label("复制", systemImage: "doc.on.doc")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(LunaColors.secondaryText)
                    }
                    .buttonStyle(.plain)

                    Button {
                        LunaHaptics.selection()
                        focusedScriptTarget = FocusedScriptTarget(
                            projectId: project.projectId,
                            scripts: project.scripts,
                            initialScriptId: script.id,
                            segments: project.segments
                        )
                    } label: {
                        Label("全屏看剧本", systemImage: "arrow.up.left.and.arrow.down.right")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(LunaColors.secondaryText)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(12)
            .background(LunaColors.surfaceElevated, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(LunaColors.separator, lineWidth: 0.6))
            .padding(.horizontal, 14)
        } else if !shotDialogues.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label("01 文案 / 分镜台词", systemImage: "doc.text")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(LunaColors.accent)
                    Spacer()
                    Button {
                        LunaHaptics.selection()
                        composerText = "修改文案台词："
                        isComposerFocused = true
                        showToast("已填入底部指令条")
                    } label: {
                        Label("改文案", systemImage: "pencil")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(LunaColors.accent)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(LunaColors.accentSoft, in: Capsule())
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
                let shown = isScriptCardExpanded ? shotDialogues : Array(shotDialogues.prefix(2))
                ForEach(Array(shown.enumerated()), id: \.offset) { _, item in
                    HStack(alignment: .top, spacing: 6) {
                        Text(item.speaker?.isEmpty == false ? "\(item.speaker!)：" : "\(item.shotName)：")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(LunaColors.secondaryText)
                        inlineScriptText(item.dialogue)
                            .font(.caption2)
                            .foregroundStyle(LunaColors.primaryText)
                            .lineLimit(isScriptCardExpanded ? nil : 1)
                    }
                }
                if shotDialogues.count > 2 {
                    Button(isScriptCardExpanded ? "收起台词" : "展开全部 \(shotDialogues.count) 条台词") {
                        LunaHaptics.selection()
                        withAnimation(.easeInOut(duration: 0.2)) { isScriptCardExpanded.toggle() }
                    }
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(LunaColors.accent)
                    .buttonStyle(.plain)
                }
            }
            .padding(12)
            .background(LunaColors.surfaceElevated, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(LunaColors.separator, lineWidth: 0.6))
            .padding(.horizontal, 14)
        } else if isScriptStage {
            HStack(spacing: 10) {
                Image(systemName: "doc.badge.clock")
                    .font(.system(size: 18))
                    .foregroundStyle(LunaColors.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text("01 文案 / 剧本 · 等待生成文案")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(LunaColors.primaryText)
                    Text("在下方说出故事主题，写好文案后会第一时间展示在这里。")
                        .font(.caption2)
                        .foregroundStyle(LunaColors.secondaryText)
                }
                Spacer(minLength: 4)
                Button {
                    LunaHaptics.selection()
                    composerText = "帮我写一版短视频文案："
                    isComposerFocused = true
                    showToast("已填入底部指令条")
                } label: {
                    Text("写文案")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(LunaColors.accent)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(LunaColors.accentSoft, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
            .padding(12)
            .background(LunaColors.surfaceElevated, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(LunaColors.separator, lineWidth: 0.6))
            .padding(.horizontal, 14)
        }
    }

    private func castingSection(project: LunaVideoProjectSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("人物定妆候选（点选锁定）")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(LunaColors.primaryText)
                .padding(.horizontal, 14)

            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                ForEach(project.castOptions) { option in
                    Button {
                        LunaHaptics.light()
                        let action = LunaVideoActionPayload(
                            projectId: project.projectId,
                            action: .selectCast,
                            assetPath: option.effectiveMediaRef,
                            castOptionId: option.id
                        )
                        let ctx = LunaVideoClientContextBuilder.build(
                            preferences: creativeParams,
                            executionMode: executionMode,
                            action: action
                        )
                        Task {
                            let ok = await onSendCommand("就用「\(option.label)」这套人物造型，继续出首尾帧", [], ctx)
                            showToast(ok ? "已锁定造型「\(option.label)」" : "发送没成功，请稍后重试")
                        }
                    } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            if let ref = option.effectiveMediaRef {
                                LunaVideoAssetImageView(projectId: project.projectId, assetRef: ref, aspectRatio: 3.0 / 4.0)
                            }
                            HStack(spacing: 4) {
                                Image(systemName: option.selected ? "checkmark.circle.fill" : "circle")
                                    .font(.caption)
                                    .foregroundStyle(option.selected ? LunaColors.success : LunaColors.tertiaryText)
                                Text(option.label)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(LunaColors.primaryText)
                                    .lineLimit(1)
                            }
                        }
                        .padding(8)
                        .background(LunaColors.surfaceElevated, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(option.selected ? LunaColors.success : LunaColors.separator, lineWidth: option.selected ? 1.5 : 0.6)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 14)
        }
    }

    private func segmentStoryboardWall(project: LunaVideoProjectSnapshot, segment: LunaVideoSegmentItem) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            if let finalRef = segment.effectiveFinalVideo {
                Button {
                    LunaHaptics.light()
                    activeVideoPlayTarget = VideoPlayTarget(projectId: project.projectId, mediaRef: finalRef, title: segment.displayName)
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "play.circle.fill")
                            .font(.system(size: 24))
                            .foregroundStyle(.white)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("播放本段成片（\(segment.displayName)）")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                            Text("原生全屏播放 · 支持一键存相册")
                                .font(.caption2)
                                .foregroundStyle(.white.opacity(0.85))
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.white.opacity(0.85))
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 11)
                    .background(LunaColors.accent, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 14)
            }

            // 若该段已有背景音乐设定或成片，提供一键换背景音乐胶囊（优先使用后端 bgm.availableStyles）
            if segment.effectiveFinalVideo != nil || segment.bgmStyle != nil || project.bgm != nil {
                let bgmChoices: [String] = {
                    let fromApi = project.bgm?.availableStyles.map(\.label) ?? []
                    return fromApi.isEmpty ? ["保持原声", "国风燃", "轻快搞笑", "大气史诗"] : fromApi
                }()
                VStack(alignment: .leading, spacing: 8) {
                    Text("背景音乐")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(LunaColors.secondaryText)
                        .padding(.horizontal, 14)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(bgmChoices, id: \.self) { style in
                                let isSelected = segment.bgmStyle == style
                                Button {
                                    LunaHaptics.selection()
                                    let action = LunaVideoActionPayload(
                                        projectId: project.projectId,
                                        action: .changeBgm,
                                        segmentId: segment.id,
                                        bgmStyle: style
                                    )
                                    let ctx = LunaVideoClientContextBuilder.build(
                                        preferences: creativeParams,
                                        executionMode: executionMode,
                                        action: action
                                    )
                                    Task {
                                        let ok = await onSendCommand("把「\(segment.displayName)」的背景音乐换成：\(style)", [], ctx)
                                        showToast(ok ? "已通知切换背景音乐" : "发送没成功，请稍后重试")
                                    }
                                } label: {
                                    Text(style)
                                        .font(.caption.weight(isSelected ? .semibold : .medium))
                                        .foregroundStyle(isSelected ? .white : LunaColors.primaryText)
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 6)
                                        .background(isSelected ? LunaColors.accent : LunaColors.surfaceElevated, in: Capsule())
                                        .overlay(Capsule().strokeBorder(isSelected ? .clear : LunaColors.separator, lineWidth: 0.6))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 14)
                    }
                }
            }

            // 分镜首尾帧画布墙
            ForEach(segment.shots) { shot in
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(shot.displayName)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(LunaColors.primaryText)
                            .lineLimit(1)
                        Spacer()
                        if let clipRef = shot.effectiveClip {
                            Button {
                                LunaHaptics.light()
                                activeVideoPlayTarget = VideoPlayTarget(projectId: project.projectId, mediaRef: clipRef, title: shot.displayName)
                            } label: {
                                Label("试看本镜", systemImage: "play.fill")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(LunaColors.accent)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(LunaColors.accentSoft, in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                        if shot.isRevised {
                            Text("已重修")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(LunaColors.accent)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 2)
                                .background(LunaColors.accentSoft, in: Capsule())
                        } else if shot.isApproved {
                            Text("已确认")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(LunaColors.success)
                        }
                    }

                    HStack(spacing: 10) {
                        frameCard(projectId: project.projectId, shot: shot, role: "start", title: "首帧", ref: shot.effectiveStartFrame, backup: shot.effectiveStartBackup)
                        Image(systemName: "arrow.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(LunaColors.tertiaryText)
                        frameCard(projectId: project.projectId, shot: shot, role: "end", title: "尾帧", ref: shot.effectiveEndFrame, backup: shot.effectiveEndBackup)
                    }
                }
                .padding(12)
                .background(LunaColors.surfaceElevated, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(LunaColors.separator, lineWidth: 0.6))
                .padding(.horizontal, 14)
            }
        }
    }

    @ViewBuilder
    private func frameCard(projectId: String, shot: LunaVideoShotItem, role: String, title: String, ref: String?, backup: String?) -> some View {
        if let ref {
            Button {
                LunaHaptics.selection()
                focusedFrameTarget = FocusedFrameTarget(
                    projectId: projectId,
                    shot: shot,
                    frameRole: role,
                    assetRef: ref,
                    backupRef: backup
                )
            } label: {
                VStack(alignment: .leading, spacing: 5) {
                    LunaVideoAssetImageView(projectId: projectId, assetRef: ref, aspectRatio: 9.0 / 16.0, cornerRadius: 10)
                    HStack {
                        Text(title).font(.caption2.weight(.semibold)).foregroundStyle(LunaColors.secondaryText)
                        Spacer()
                        Text("点图精修").font(.caption2).foregroundStyle(LunaColors.accent)
                    }
                }
            }
            .buttonStyle(.plain)
            .frame(maxWidth: .infinity)
        } else {
            VStack(spacing: 6) {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(LunaColors.surfaceRecessed)
                    .aspectRatio(9.0 / 16.0, contentMode: .fit)
                    .overlay {
                        Text("待生成\(title)")
                            .font(.caption2)
                            .foregroundStyle(LunaColors.tertiaryText)
                    }
                Text(title).font(.caption2).foregroundStyle(LunaColors.tertiaryText)
            }
            .frame(maxWidth: .infinity)
        }
    }

    private var emptyCanvasGuide: some View {
        VStack(spacing: 14) {
            Spacer()
            Image(systemName: "film.stack.fill")
                .font(.system(size: 36))
                .foregroundStyle(LunaColors.accent)
                .padding(16)
                .background(LunaColors.accentSoft, in: Circle())
            Text("视频工坊已就绪")
                .font(.headline.weight(.semibold))
                .foregroundStyle(LunaColors.primaryText)
            Text(projectStore.lastLoadError ?? "当前还没有进行中的视频项目。你可以直接在下方说出想拍的故事，或先返回聊天继续其他工作。")
                .font(.caption)
                .foregroundStyle(LunaColors.secondaryText)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 300)
            Button {
                LunaHaptics.selection()
                onBackToChat()
            } label: {
                Text("返回聊天")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(LunaColors.accent)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 9)
                    .background(LunaColors.accentSoft, in: Capsule())
            }
            .buttonStyle(.plain)
            Spacer()
        }
        .padding(.horizontal, 24)
    }

    // MARK: 底部浮层：真关卡放行 + 3.5 秒真可取消缓冲 + 极简指令条

    private var bottomOverlayDock: some View {
        VStack(spacing: 8) {
            if let pending = pendingHighCostAction {
                HStack(spacing: 10) {
                    Text("\(Int(ceil(pending.secondsLeft))) 秒后\(pending.label)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white)
                    Spacer()
                    Button {
                        let act = pending
                        cancelHighCostCountdown()
                        Task { @MainActor in
                            isSending = true
                            defer { isSending = false }
                            let ok = await onSendCommand(act.message, [], act.context)
                            showToast(ok ? "已通知开始执行" : "发送没成功，请稍后重试")
                        }
                    } label: {
                        Text("立即开始")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white.opacity(0.9))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)

                    Button {
                        LunaHaptics.selection()
                        cancelHighCostCountdown()
                        showToast("已取消，未消耗任何额度")
                    } label: {
                        Text("取消")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(LunaColors.warning)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(Color.white.opacity(0.16), in: Capsule())
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(Color.black.opacity(0.84), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .padding(.horizontal, 14)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            } else if let project = activeProject, project.isWaitingApproval {
                let labels = project.gateActionLabels
                HStack(spacing: 10) {
                    Button {
                        guard canTriggerGateAction else { return }
                        LunaHaptics.light()
                        let action = LunaVideoActionPayload(projectId: project.projectId, action: .approveGate)
                        let ctx = LunaVideoClientContextBuilder.build(preferences: creativeParams, executionMode: executionMode, action: action)
                        if labels.isHighCost {
                            startHighCostCountdown(label: "开始拍片", message: labels.primary, context: ctx)
                        } else {
                            Task { @MainActor in
                                isSending = true
                                defer { isSending = false }
                                let ok = await onSendCommand(labels.primary, [], ctx)
                                showToast(ok ? "已放行进入下一步" : "发送没成功，请稍后重试")
                            }
                        }
                    } label: {
                        Text(labels.primary)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(canTriggerGateAction ? LunaColors.accent : LunaColors.tertiaryText.opacity(0.45), in: Capsule())
                            .contentShape(Capsule())
                    }
                    .buttonStyle(LunaTactileButtonStyle(scale: 0.97))
                    .disabled(!canTriggerGateAction)

                    Button {
                        LunaHaptics.selection()
                        isComposerFocused = true
                        showToast("点上方任意画面即可单独微调，或在下方直接说")
                    } label: {
                        Text(labels.secondary)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(LunaColors.primaryText)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                            .background(LunaColors.surfaceElevated, in: Capsule())
                            .overlay(Capsule().strokeBorder(LunaColors.separator, lineWidth: 0.6))
                            .contentShape(Capsule())
                    }
                    .buttonStyle(LunaTactileButtonStyle(scale: 0.97))
                }
                .padding(.horizontal, 14)
            }

            // 底部极简指令条
            HStack(alignment: .bottom, spacing: 8) {
                TextField("给 \(botDisplayName) 补充文案、画面或配乐要求…", text: $composerText, axis: .vertical)
                    .lineLimit(1...3)
                    .font(.subheadline)
                    .focused($isComposerFocused)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(LunaColors.surfaceElevated, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .strokeBorder(isComposerFocused ? LunaColors.accent.opacity(0.6) : LunaColors.separator, lineWidth: isComposerFocused ? 0.9 : 0.6)
                    )

                Button(action: sendComposerDraft) {
                    Group {
                        if isSending {
                            ProgressView().controlSize(.mini).tint(.white)
                        } else {
                            Image(systemName: "arrow.up").font(.system(size: 14, weight: .bold))
                        }
                    }
                    .foregroundStyle(.white)
                    .frame(width: 36, height: 36)
                    .background(canSendComposer ? LunaColors.accent : LunaColors.tertiaryText.opacity(0.45), in: Circle())
                    .contentShape(Circle())
                }
                .buttonStyle(LunaTactileButtonStyle(scale: 0.92))
                .disabled(!canSendComposer)
                .accessibilityLabel("发送要求")
                #if os(macOS)
                .keyboardShortcut(.return, modifiers: .command)
                #endif
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 10)
            .padding(.top, 4)
        }
        .background(LunaColors.surfacePrimary.opacity(0.96))
        .contentShape(Rectangle())
        .overlay(alignment: .top) { Divider().overlay(LunaColors.separator) }
    }

    private func sendComposerDraft() {
        let text = LunaVideoStudioComposerPolicy.trimmedDraft(composerText)
        guard !text.isEmpty, !isSending else { return }
        LunaHaptics.light()
        isComposerFocused = false
        isSending = true
        let ctx = LunaVideoClientContextBuilder.build(
            preferences: creativeParams,
            executionMode: executionMode,
            action: nil
        )
        Task { @MainActor in
            defer { isSending = false }
            let ok = await onSendCommand(text, [], ctx)
            if ok {
                composerText = ""
                showToast("已发送给 \(botDisplayName)")
            } else {
                showToast("没发出去，请稍后重试")
            }
        }
    }

    private func startHighCostCountdown(label: String, message: String, context: [String: Any]?) {
        highCostCountdownTask?.cancel()
        withAnimation(.easeInOut(duration: 0.2)) {
            pendingHighCostAction = PendingHighCostAction(label: label, message: message, context: context, secondsLeft: 3.5)
        }
        highCostCountdownTask = Task {
            var remaining = 3.5
            while remaining > 0 {
                try? await Task.sleep(for: .milliseconds(500))
                guard !Task.isCancelled else { return }
                remaining = max(0, remaining - 0.5)
                pendingHighCostAction?.secondsLeft = remaining
            }
            guard !Task.isCancelled, let act = pendingHighCostAction else { return }
            pendingHighCostAction = nil
            let ok = await onSendCommand(act.message, [], act.context)
            showToast(ok ? "已通知开始拍片" : "发送没成功，请稍后重试")
        }
    }

    private func cancelHighCostCountdown() {
        highCostCountdownTask?.cancel()
        highCostCountdownTask = nil
        withAnimation(.easeOut(duration: 0.18)) {
            pendingHighCostAction = nil
        }
    }

    private func showToast(_ text: String) {
        withAnimation(.easeInOut(duration: 0.2)) { toastMessage = text }
        Task {
            try? await Task.sleep(for: .seconds(2.8))
            if toastMessage == text {
                withAnimation(.easeOut(duration: 0.2)) { toastMessage = nil }
            }
        }
    }
}

// MARK: - 6. 单帧聚焦审片与定点重修 Sheet（支持双指缩放 / 对比上一版 / 退回上一版 / 附实拍参考图只修这一张）

private struct LunaVideoFrameFocusSheet: View {
    let projectId: String
    let shot: LunaVideoShotItem
    let frameRole: String
    let assetRef: String
    let backupRef: String?
    let onFixFrame: (_ note: String, _ referenceImages: [LunaPendingChatImage]) -> Void
    let onRevertFrame: (() -> Void)?

    @Environment(\.dismiss) private var dismiss
    @State private var showPreviousVersion = false
    @State private var fixNote = ""
    @State private var zoomScale: CGFloat = 1.0
    @State private var lastZoomScale: CGFloat = 1.0
    @State private var pickedPhotoItem: PhotosPickerItem? = nil
    @State private var referenceImages: [LunaPendingChatImage] = []

    private var roleTitle: String { frameRole == "start" ? "首帧" : "尾帧" }

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                LunaVideoAssetImageView(
                    projectId: projectId,
                    assetRef: (showPreviousVersion ? backupRef : nil) ?? assetRef,
                    aspectRatio: 9.0 / 16.0,
                    cornerRadius: 16,
                    highResolution: true
                )
                .scaleEffect(zoomScale)
                .gesture(
                    MagnificationGesture()
                        .onChanged { value in
                            zoomScale = min(max(lastZoomScale * value, 1.0), 4.0)
                        }
                        .onEnded { _ in
                            lastZoomScale = zoomScale
                        }
                )
                .onTapGesture(count: 2) {
                    withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                        zoomScale = zoomScale > 1.2 ? 1.0 : 2.2
                        lastZoomScale = zoomScale
                    }
                }
                .frame(maxHeight: 420)
                .clipped()
                .padding(.horizontal, 16)

                if backupRef != nil {
                    HStack(spacing: 10) {
                        Button {
                            LunaHaptics.selection()
                            showPreviousVersion.toggle()
                        } label: {
                            Label(showPreviousVersion ? "切回当前新版" : "对比上一版", systemImage: "arrow.left.arrow.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(LunaColors.accent)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .background(LunaColors.accentSoft, in: Capsule())
                        }
                        .buttonStyle(.plain)

                        if let onRevertFrame {
                            Button {
                                LunaHaptics.light()
                                onRevertFrame()
                                dismiss()
                            } label: {
                                Label("退回上一版", systemImage: "arrow.uturn.backward")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(LunaColors.primaryText)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 7)
                                    .background(LunaColors.surfaceElevated, in: Capsule())
                                    .overlay(Capsule().strokeBorder(LunaColors.separator, lineWidth: 0.6))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                Spacer(minLength: 4)

                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("只修这一张（\(shot.displayName) · \(roleTitle)）")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(LunaColors.secondaryText)
                        Spacer()
                        if !referenceImages.isEmpty {
                            HStack(spacing: 4) {
                                Text("已附 \(referenceImages.count) 张参考图")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(LunaColors.success)
                                Button {
                                    referenceImages.removeAll()
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.caption2)
                                        .foregroundStyle(LunaColors.tertiaryText)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    HStack(spacing: 8) {
                        PhotosPicker(selection: $pickedPhotoItem, matching: .images) {
                            Image(systemName: "photo.badge.plus")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(LunaColors.accent)
                                .frame(width: 36, height: 36)
                                .background(LunaColors.accentSoft, in: Circle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("附实拍参考图")

                        TextField("说说这张画面要怎么改…", text: $fixNote, axis: .vertical)
                            .lineLimit(1...3)
                            .font(.subheadline)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(LunaColors.surfaceElevated, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(LunaColors.separator, lineWidth: 0.6))
                        let canFix = LunaVideoStudioComposerPolicy.canSendFrameFix(note: fixNote, referenceImageCount: referenceImages.count)
                        Button {
                            let clean = LunaVideoStudioComposerPolicy.trimmedDraft(fixNote)
                            guard !clean.isEmpty || !referenceImages.isEmpty else { return }
                            LunaHaptics.light()
                            onFixFrame(clean.isEmpty ? "请按所附实拍参考图修正这一帧" : clean, referenceImages)
                            dismiss()
                        } label: {
                            Text("发送重修")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 9)
                                .background(canFix ? LunaColors.accent : LunaColors.tertiaryText.opacity(0.45), in: Capsule())
                                .contentShape(Capsule())
                        }
                        .buttonStyle(LunaTactileButtonStyle(scale: 0.96))
                        .disabled(!canFix)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 16)
            }
            .padding(.top, 12)
            .background(LunaColors.background)
            .navigationTitle("\(shot.displayName) · \(roleTitle)")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .onChange(of: pickedPhotoItem) { _, newItem in
                guard let newItem else { return }
                Task {
                    if let data = try? await newItem.loadTransferable(type: Data.self),
                       let img = UIImage(data: data) {
                        #if os(iOS)
                        let jpeg = img.jpegData(compressionQuality: 0.85) ?? data
                        #else
                        let jpeg = data
                        #endif
                        let pending = LunaPendingChatImage(
                            filename: "ref-\(Int(Date().timeIntervalSince1970)).jpg",
                            jpegData: jpeg,
                            previewImage: img
                        )
                        referenceImages = [pending]
                    }
                    pickedPhotoItem = nil
                }
            }
        }
    }
}

// MARK: - 7. 文案 / 剧本原生详情与改文案 Sheet（供分镜墙与 xyflow 文案节点共用，严格壳原画网分离）

private func inlineScriptText(_ raw: String) -> Text {
    let cleaned = LunaMarkdownView.simplifyLocalFileLinks(raw)
    if let attr = InlineMarkdownCache.shared.attributedString(for: cleaned, highlightStatusKeywords: false) {
        return Text(attr)
    }
    return Text(InlineMarkdownCache.stripResidualMarkers(cleaned))
}

private struct LunaVideoScriptDetailSheet: View {
    let projectId: String
    let scripts: [LunaVideoScriptItem]
    let initialScriptId: String?
    let segments: [LunaVideoSegmentItem]
    let onEditScript: (_ script: LunaVideoScriptItem?, _ instruction: String) -> Void
    let onPrefillComposer: (_ script: LunaVideoScriptItem?) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var selectedScriptId: String?
    @State private var editNote: String = ""
    @State private var didCopyScript = false

    init(
        projectId: String,
        scripts: [LunaVideoScriptItem],
        initialScriptId: String?,
        segments: [LunaVideoSegmentItem],
        onEditScript: @escaping (_ script: LunaVideoScriptItem?, _ instruction: String) -> Void,
        onPrefillComposer: @escaping (_ script: LunaVideoScriptItem?) -> Void
    ) {
        self.projectId = projectId
        self.scripts = scripts
        self.initialScriptId = initialScriptId
        self.segments = segments
        self.onEditScript = onEditScript
        self.onPrefillComposer = onPrefillComposer
        self._selectedScriptId = State(initialValue: initialScriptId ?? scripts.first?.id)
    }

    private var currentScript: LunaVideoScriptItem? {
        if let id = selectedScriptId, let hit = scripts.first(where: { $0.id == id }) {
            return hit
        }
        return scripts.first
    }

    private var shotDialogues: [(segmentName: String, shotName: String, speaker: String?, dialogue: String)] {
        segments.flatMap { seg in
            seg.shots.compactMap { shot in
                guard let d = shot.dialogue?.trimmingCharacters(in: .whitespacesAndNewlines), !d.isEmpty else { return nil }
                return (seg.displayName, shot.displayName, shot.speaker, d)
            }
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if scripts.count > 1 {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(scripts) { item in
                                let active = item.id == currentScript?.id
                                Button {
                                    LunaHaptics.selection()
                                    selectedScriptId = item.id
                                } label: {
                                    Text(item.title)
                                        .font(.caption.weight(active ? .semibold : .medium))
                                        .foregroundStyle(active ? .white : LunaColors.primaryText)
                                        .lineLimit(1)
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 6)
                                        .background(active ? LunaColors.accent : LunaColors.surfaceElevated, in: Capsule())
                                        .overlay(Capsule().strokeBorder(active ? .clear : LunaColors.separator, lineWidth: 0.6))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                    }
                    Divider().overlay(LunaColors.separator)
                }

                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        if let script = currentScript {
                            VStack(alignment: .leading, spacing: 8) {
                                HStack(alignment: .center, spacing: 8) {
                                    Text(script.title)
                                        .font(.headline.weight(.semibold))
                                        .foregroundStyle(LunaColors.primaryText)
                                    Spacer(minLength: 8)
                                    Button {
                                        LunaHaptics.selection()
                                        let payload = script.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? script.displaySummary : script.content
                                        LunaClipboard.copy(payload)
                                        didCopyScript = true
                                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                                            didCopyScript = false
                                        }
                                    } label: {
                                        Label(didCopyScript ? "已复制" : "复制全文", systemImage: didCopyScript ? "checkmark" : "doc.on.doc")
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(didCopyScript ? LunaColors.success : LunaColors.accent)
                                            .padding(.horizontal, 9)
                                            .padding(.vertical, 5)
                                            .background(LunaColors.accentSoft, in: Capsule())
                                    }
                                    .buttonStyle(.plain)
                                }
                                if !script.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                    LunaMarkdownView(text: script.content, isUser: false)
                                        .equatable()
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .padding(14)
                                        .background(LunaColors.surfaceElevated, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(LunaColors.separator, lineWidth: 0.6))
                                    if script.truncated {
                                        Text("当前展示前 \(script.content.count) 字预览（全文共 \(script.totalLength) 字）")
                                            .font(.caption2)
                                            .foregroundStyle(LunaColors.tertiaryText)
                                    }
                                } else {
                                    Text(script.displaySummary)
                                        .font(.subheadline)
                                        .foregroundStyle(LunaColors.secondaryText)
                                        #if os(macOS)
                                        .textSelection(.enabled)
                                        #endif
                                        .padding(12)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .background(LunaColors.surfaceElevated, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                                }
                            }
                        } else {
                            VStack(spacing: 8) {
                                Image(systemName: "doc.badge.clock")
                                    .font(.system(size: 28))
                                    .foregroundStyle(LunaColors.accent)
                                Text("等待生成文案")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(LunaColors.primaryText)
                                Text("在下方直接告诉我想拍的主题或修改要求，我会先产出完整文案与分镜。")
                                    .font(.caption)
                                    .foregroundStyle(LunaColors.secondaryText)
                                    .multilineTextAlignment(.center)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 28)
                        }

                        if !shotDialogues.isEmpty {
                            VStack(alignment: .leading, spacing: 8) {
                                Text("分镜台词清单（\(shotDialogues.count) 句）")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(LunaColors.secondaryText)
                                ForEach(Array(shotDialogues.enumerated()), id: \.offset) { _, item in
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text("\(item.segmentName) · \(item.shotName)")
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(LunaColors.accent)
                                        HStack(alignment: .top, spacing: 4) {
                                            if let speaker = item.speaker, !speaker.isEmpty {
                                                Text("\(speaker)：")
                                                    .font(.caption.weight(.semibold))
                                                    .foregroundStyle(LunaColors.primaryText)
                                            }
                                            inlineScriptText(item.dialogue)
                                                .font(.caption)
                                                .foregroundStyle(LunaColors.primaryText)
                                                #if os(macOS)
                                                .textSelection(.enabled)
                                                #endif
                                        }
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(10)
                                    .background(LunaColors.surfaceElevated, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(LunaColors.separator, lineWidth: 0.5))
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 16)
                    .padding(.bottom, 36)
                    .geometryGroup()
                }
                .scrollDismissesKeyboard(.interactively)
                .scrollIndicators(.visible)

                Divider().overlay(LunaColors.separator)

                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("修改文案要求")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(LunaColors.secondaryText)
                        Spacer()
                        Button("带回底部指令条") {
                            LunaHaptics.selection()
                            onPrefillComposer(currentScript)
                            dismiss()
                        }
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(LunaColors.accent)
                        .buttonStyle(.plain)
                    }
                    HStack(spacing: 8) {
                        TextField("例如：开头更有冲击力，台词更口语化…", text: $editNote, axis: .vertical)
                            .lineLimit(1...3)
                            .font(.subheadline)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(LunaColors.surfaceElevated, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(LunaColors.separator, lineWidth: 0.6))
                        let canEdit = LunaVideoStudioComposerPolicy.canSendScriptEdit(note: editNote)
                        Button {
                            let clean = LunaVideoStudioComposerPolicy.trimmedDraft(editNote)
                            guard !clean.isEmpty else { return }
                            LunaHaptics.light()
                            onEditScript(currentScript, clean)
                            dismiss()
                        } label: {
                            Text("发送改文案")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 9)
                                .background(canEdit ? LunaColors.accent : LunaColors.tertiaryText.opacity(0.45), in: Capsule())
                                .contentShape(Capsule())
                        }
                        .buttonStyle(LunaTactileButtonStyle(scale: 0.96))
                        .disabled(!canEdit)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .background(LunaColors.surfacePrimary)
            }
            .background(LunaColors.background)
            .navigationTitle("01 文案 / 剧本")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 640, minHeight: 540)
        #endif
    }
}
