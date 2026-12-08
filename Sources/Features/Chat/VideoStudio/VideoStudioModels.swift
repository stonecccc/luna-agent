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

public enum LunaVideoLookbookRole: String, Codable, Equatable, Sendable {
    case lead
    case supporting
    case unspecified

    public var displayTitle: String {
        switch self {
        case .lead: return "主角"
        case .supporting: return "配角"
        case .unspecified: return "人物"
        }
    }

    public static func parse(_ raw: String?) -> LunaVideoLookbookRole? {
        guard let normalized = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !normalized.isEmpty else {
            return nil
        }
        if ["lead", "protagonist", "main", "hero", "primary", "主角", "男主", "女主"].contains(where: { normalized.contains($0) }) {
            return .lead
        }
        if ["supporting", "secondary", "side", "co-star", "costar", "extra", "minor", "配角", "群演", "客串"].contains(where: { normalized.contains($0) }) {
            return .supporting
        }
        return nil
    }
}

public enum LunaVideoLookbookStatus: String, Codable, Equatable, Sendable {
    case confirmed
    case generating
    case pending

    public var displayTitle: String {
        switch self {
        case .confirmed: return "已确认"
        case .generating: return "生成中"
        case .pending: return "待确认"
        }
    }

    public static func resolve(selected: Bool, rawStatus: String?) -> LunaVideoLookbookStatus {
        let normalized = rawStatus?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        if ["generating", "running", "in_progress", "redrawing", "rendering", "queued"].contains(normalized) {
            return .generating
        }
        if selected || ["confirmed", "selected", "approved", "locked", "done", "ready"].contains(normalized) {
            return .confirmed
        }
        return .pending
    }
}

public struct LunaVideoCastOption: Codable, Identifiable, Equatable, Sendable {
    public let id: String
    public let label: String
    public let imagePath: String?
    public let imageUrl: String?
    public let selected: Bool
    public let role: LunaVideoLookbookRole?
    public let category: String?
    public let characterName: String?
    public let status: String?
    public let note: String?
    public let referenceRefs: [String]

    public var effectiveMediaRef: String? {
        if let u = imageUrl?.trimmingCharacters(in: .whitespacesAndNewlines), !u.isEmpty { return u }
        if let p = imagePath?.trimmingCharacters(in: .whitespacesAndNewlines), !p.isEmpty { return p }
        return referenceRefs.first
    }

    public var allMediaRefs: [String] {
        var result: [String] = []
        if let primary = effectiveMediaRef, !primary.isEmpty {
            result.append(primary)
        }
        for ref in referenceRefs {
            let trimmed = ref.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty, !result.contains(trimmed) {
                result.append(trimmed)
            }
        }
        return result
    }

    public var effectiveRole: LunaVideoLookbookRole {
        if let role, role != .unspecified { return role }
        if let fromLabel = LunaVideoLookbookRole.parse(label) { return fromLabel }
        if let fromName = LunaVideoLookbookRole.parse(characterName) { return fromName }
        return .unspecified
    }

    public var effectiveStatus: LunaVideoLookbookStatus {
        LunaVideoLookbookStatus.resolve(selected: selected, rawStatus: status)
    }

    public var isSceneCategory: Bool {
        guard let cat = category?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !cat.isEmpty else {
            return false
        }
        return ["scene", "background", "location", "setting", "environment", "场景", "背景"].contains(where: { cat.contains($0) })
    }

    private enum CodingKeys: String, CodingKey {
        case id, label, name, assetPath, imagePath, imageUrl, url, selected
        case role, characterRole, tier, category, kind, type
        case characterName, character, actorName, status, state
        case note, description, summary, styleNote
        case referenceRefs, referenceUrls, referenceImages, angles, views
    }

    public init(
        id: String,
        label: String,
        imagePath: String? = nil,
        imageUrl: String? = nil,
        selected: Bool = false,
        role: LunaVideoLookbookRole? = nil,
        category: String? = nil,
        characterName: String? = nil,
        status: String? = nil,
        note: String? = nil,
        referenceRefs: [String] = []
    ) {
        self.id = id
        self.label = label
        self.imagePath = imagePath
        self.imageUrl = imageUrl
        self.selected = selected
        self.role = role
        self.category = category
        self.characterName = characterName
        self.status = status
        self.note = note
        self.referenceRefs = referenceRefs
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

        let rawRole = (try? c.decodeIfPresent(String.self, forKey: .role))
            ?? (try? c.decodeIfPresent(String.self, forKey: .characterRole))
            ?? (try? c.decodeIfPresent(String.self, forKey: .tier))
        self.role = LunaVideoLookbookRole.parse(rawRole)
        self.category = (try? c.decodeIfPresent(String.self, forKey: .category))
            ?? (try? c.decodeIfPresent(String.self, forKey: .kind))
            ?? (try? c.decodeIfPresent(String.self, forKey: .type))
        self.characterName = (try? c.decodeIfPresent(String.self, forKey: .characterName))
            ?? (try? c.decodeIfPresent(String.self, forKey: .character))
            ?? (try? c.decodeIfPresent(String.self, forKey: .actorName))
        self.status = (try? c.decodeIfPresent(String.self, forKey: .status))
            ?? (try? c.decodeIfPresent(String.self, forKey: .state))
        self.note = (try? c.decodeIfPresent(String.self, forKey: .note))
            ?? (try? c.decodeIfPresent(String.self, forKey: .description))
            ?? (try? c.decodeIfPresent(String.self, forKey: .summary))
            ?? (try? c.decodeIfPresent(String.self, forKey: .styleNote))

        var refs: [String] = []
        for key in [CodingKeys.referenceRefs, .referenceUrls, .referenceImages] {
            if let list = try? c.decodeIfPresent([String].self, forKey: key) {
                refs.append(contentsOf: list)
            }
        }
        for key in [CodingKeys.angles, .views] {
            if let list = try? c.decodeIfPresent([LunaVideoSceneAngleRef].self, forKey: key) {
                refs.append(contentsOf: list.compactMap(\.effectiveMediaRef))
            }
        }
        var dedup: [String] = []
        for r in refs {
            let trimmed = r.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty, !dedup.contains(trimmed) { dedup.append(trimmed) }
        }
        self.referenceRefs = dedup
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(label, forKey: .label)
        try c.encodeIfPresent(imagePath, forKey: .imagePath)
        try c.encodeIfPresent(imageUrl, forKey: .imageUrl)
        try c.encode(selected, forKey: .selected)
        try c.encodeIfPresent(role, forKey: .role)
        try c.encodeIfPresent(category, forKey: .category)
        try c.encodeIfPresent(characterName, forKey: .characterName)
        try c.encodeIfPresent(status, forKey: .status)
        try c.encodeIfPresent(note, forKey: .note)
        if !referenceRefs.isEmpty {
            try c.encode(referenceRefs, forKey: .referenceRefs)
        }
    }

    public func withSelected(_ isSelected: Bool) -> LunaVideoCastOption {
        LunaVideoCastOption(
            id: id,
            label: label,
            imagePath: imagePath,
            imageUrl: imageUrl,
            selected: isSelected,
            role: role,
            category: category,
            characterName: characterName,
            status: isSelected ? "confirmed" : (status == "confirmed" ? "pending" : status),
            note: note,
            referenceRefs: referenceRefs
        )
    }
}

public struct LunaVideoSceneAngleRef: Codable, Identifiable, Equatable, Sendable {
    public let id: String
    public let label: String
    public let imagePath: String?
    public let imageUrl: String?

    public var effectiveMediaRef: String? {
        if let u = imageUrl?.trimmingCharacters(in: .whitespacesAndNewlines), !u.isEmpty { return u }
        if let p = imagePath?.trimmingCharacters(in: .whitespacesAndNewlines), !p.isEmpty { return p }
        return nil
    }

    private enum CodingKeys: String, CodingKey {
        case id, label, name, angle, title, assetPath, imagePath, imageUrl, url
    }

    public init(id: String, label: String, imagePath: String? = nil, imageUrl: String? = nil) {
        self.id = id
        self.label = label
        self.imagePath = imagePath
        self.imageUrl = imageUrl
    }

    public init(from decoder: Decoder) throws {
        if let single = try? decoder.singleValueContainer().decode(String.self) {
            let trimmed = single.trimmingCharacters(in: .whitespacesAndNewlines)
            self.id = "angle-\(trimmed)"
            self.label = "参考视角"
            if trimmed.hasPrefix("http://") || trimmed.hasPrefix("https://") || trimmed.hasPrefix("/") {
                self.imageUrl = trimmed
                self.imagePath = nil
            } else {
                self.imagePath = trimmed
                self.imageUrl = nil
            }
            return
        }
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let lblKeys: [CodingKeys] = [.label, .angle, .title, .name]
        let lbl = lblKeys.lazy.compactMap { try? c.decodeIfPresent(String.self, forKey: $0) }.first ?? "参考视角"
        let imgPath = (try? c.decodeIfPresent(String.self, forKey: .assetPath))
            ?? (try? c.decodeIfPresent(String.self, forKey: .imagePath))
        let imgUrl = (try? c.decodeIfPresent(String.self, forKey: .url))
            ?? (try? c.decodeIfPresent(String.self, forKey: .imageUrl))
        let rawId = (try? c.decodeIfPresent(String.self, forKey: .id))?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.id = (rawId?.isEmpty == false) ? rawId! : "angle-\(lbl)-\(imgUrl ?? imgPath ?? "default")"
        self.label = lbl
        self.imagePath = imgPath
        self.imageUrl = imgUrl
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(label, forKey: .label)
        try c.encodeIfPresent(imagePath, forKey: .imagePath)
        try c.encodeIfPresent(imageUrl, forKey: .imageUrl)
    }
}

public struct LunaVideoSceneLookbookItem: Codable, Identifiable, Equatable, Sendable {
    public let id: String
    public let label: String
    public let imagePath: String?
    public let imageUrl: String?
    public let angles: [LunaVideoSceneAngleRef]
    public let dynamicHint: String?
    public let timeOfDay: String?
    public let selected: Bool
    public let status: String?

    public var effectiveMediaRef: String? {
        if let u = imageUrl?.trimmingCharacters(in: .whitespacesAndNewlines), !u.isEmpty { return u }
        if let p = imagePath?.trimmingCharacters(in: .whitespacesAndNewlines), !p.isEmpty { return p }
        return angles.compactMap(\.effectiveMediaRef).first
    }

    public var allAngles: [LunaVideoSceneAngleRef] {
        if !angles.isEmpty { return angles }
        if let ref = effectiveMediaRef {
            return [LunaVideoSceneAngleRef(id: "\(id)-primary", label: "主视角", imagePath: imagePath, imageUrl: imageUrl ?? ref)]
        }
        return []
    }

    public var effectiveStatus: LunaVideoLookbookStatus {
        LunaVideoLookbookStatus.resolve(selected: selected, rawStatus: status)
    }

    private enum CodingKeys: String, CodingKey {
        case id, label, name, title, assetPath, imagePath, imageUrl, url
        case angles, views, referenceUrls, referenceImages, frames
        case dynamicHint, motionNote, lighting, mood, atmosphere, description, summary
        case timeOfDay, time, period, selected, status, state
    }

    public init(
        id: String,
        label: String,
        imagePath: String? = nil,
        imageUrl: String? = nil,
        angles: [LunaVideoSceneAngleRef] = [],
        dynamicHint: String? = nil,
        timeOfDay: String? = nil,
        selected: Bool = false,
        status: String? = nil
    ) {
        self.id = id
        self.label = label
        self.imagePath = imagePath
        self.imageUrl = imageUrl
        self.angles = angles
        self.dynamicHint = dynamicHint
        self.timeOfDay = timeOfDay
        self.selected = selected
        self.status = status
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let decodedLabel = (try? c.decodeIfPresent(String.self, forKey: .label))
            ?? (try? c.decodeIfPresent(String.self, forKey: .title))
            ?? (try? c.decodeIfPresent(String.self, forKey: .name))
            ?? "场景参考"
        let imgPath = (try? c.decodeIfPresent(String.self, forKey: .assetPath))
            ?? (try? c.decodeIfPresent(String.self, forKey: .imagePath))
        let imgUrl = (try? c.decodeIfPresent(String.self, forKey: .url))
            ?? (try? c.decodeIfPresent(String.self, forKey: .imageUrl))
        let rawId = (try? c.decodeIfPresent(String.self, forKey: .id))?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.id = (rawId?.isEmpty == false) ? rawId! : "scene-\(decodedLabel)-\(imgUrl ?? imgPath ?? "default")"
        self.label = decodedLabel
        self.imagePath = imgPath
        self.imageUrl = imgUrl

        var decodedAngles: [LunaVideoSceneAngleRef] = []
        for key in [CodingKeys.angles, .views, .frames, .referenceUrls, .referenceImages] {
            if let list = try? c.decodeIfPresent([LunaVideoSceneAngleRef].self, forKey: key), !list.isEmpty {
                decodedAngles.append(contentsOf: list)
            }
        }
        var seen = Set<String>()
        self.angles = decodedAngles.filter { item in
            let k = item.effectiveMediaRef ?? item.id
            if seen.contains(k) { return false }
            seen.insert(k)
            return true
        }

        let hintKeys: [CodingKeys] = [.dynamicHint, .motionNote, .atmosphere, .mood, .lighting, .description, .summary]
        self.dynamicHint = hintKeys.lazy.compactMap { try? c.decodeIfPresent(String.self, forKey: $0) }.first
        let timeKeys: [CodingKeys] = [.timeOfDay, .time, .period]
        self.timeOfDay = timeKeys.lazy.compactMap { try? c.decodeIfPresent(String.self, forKey: $0) }.first
        self.selected = (try? c.decodeIfPresent(Bool.self, forKey: .selected)) ?? false
        self.status = (try? c.decodeIfPresent(String.self, forKey: .status))
            ?? (try? c.decodeIfPresent(String.self, forKey: .state))
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(label, forKey: .label)
        try c.encodeIfPresent(imagePath, forKey: .imagePath)
        try c.encodeIfPresent(imageUrl, forKey: .imageUrl)
        if !angles.isEmpty { try c.encode(angles, forKey: .angles) }
        try c.encodeIfPresent(dynamicHint, forKey: .dynamicHint)
        try c.encodeIfPresent(timeOfDay, forKey: .timeOfDay)
        try c.encode(selected, forKey: .selected)
        try c.encodeIfPresent(status, forKey: .status)
    }

    public func withSelected(_ isSelected: Bool) -> LunaVideoSceneLookbookItem {
        LunaVideoSceneLookbookItem(
            id: id,
            label: label,
            imagePath: imagePath,
            imageUrl: imageUrl,
            angles: angles,
            dynamicHint: dynamicHint,
            timeOfDay: timeOfDay,
            selected: isSelected,
            status: isSelected ? "confirmed" : (status == "confirmed" ? "pending" : status)
        )
    }
}

public struct LunaVideoLookbookSnapshot: Codable, Equatable, Sendable {
    public let characters: [LunaVideoCastOption]
    public let scenes: [LunaVideoSceneLookbookItem]
    public let summary: String?

    private enum CodingKeys: String, CodingKey {
        case characters, cast, castOptions, people
        case scenes, backgrounds, locations, sceneOptions, environmentRefs
        case summary, note
    }

    public init(
        characters: [LunaVideoCastOption] = [],
        scenes: [LunaVideoSceneLookbookItem] = [],
        summary: String? = nil
    ) {
        self.characters = characters
        self.scenes = scenes
        self.summary = summary
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let charKeys: [CodingKeys] = [.characters, .cast, .castOptions, .people]
        self.characters = charKeys.lazy.compactMap { try? c.decodeIfPresent([LunaVideoCastOption].self, forKey: $0) }.first ?? []
        let sceneKeys: [CodingKeys] = [.scenes, .backgrounds, .locations, .sceneOptions, .environmentRefs]
        self.scenes = sceneKeys.lazy.compactMap { try? c.decodeIfPresent([LunaVideoSceneLookbookItem].self, forKey: $0) }.first ?? []
        self.summary = (try? c.decodeIfPresent(String.self, forKey: .summary))
            ?? (try? c.decodeIfPresent(String.self, forKey: .note))
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(characters, forKey: .characters)
        try c.encode(scenes, forKey: .scenes)
        try c.encodeIfPresent(summary, forKey: .summary)
    }
}

public struct LunaVideoShotItem: Codable, Identifiable, Equatable, Sendable {
    public let id: String
    public let index: Int?
    public let title: String?
    public let displayName: String
    public let speaker: String?
    public let dialogue: String?
    public let visualPrompt: String?
    public let visualSummary: String?
    public let durationSec: Double?
    public let startAsset: LunaVideoMediaAsset?
    public let endAsset: LunaVideoMediaAsset?
    public let clipAsset: LunaVideoMediaAsset?
    public let revisionCount: Int
    public let status: String
    public let staleReasons: [String]
    public let syncState: String
    public let staleBadge: String?
    public let hasScriptBackup: Bool
    public let previousDialogue: String?
    public let previousSpeaker: String?
    public let previousVisualPrompt: String?
    public let scriptRevision: Int
    public let scriptUpdatedAt: String?

    public var effectiveStartFrame: String? { startAsset?.effectiveMediaRef }
    public var effectiveStartAssetPath: String? { startAsset?.assetPath ?? startAsset?.effectiveMediaRef }
    public var effectiveStartBackup: String? { startAsset?.hasBackup == true ? startAsset?.effectiveBackupRef : nil }
    public var effectiveEndFrame: String? { endAsset?.effectiveMediaRef }
    public var effectiveEndAssetPath: String? { endAsset?.assetPath ?? endAsset?.effectiveMediaRef }
    public var effectiveEndBackup: String? { endAsset?.hasBackup == true ? endAsset?.effectiveBackupRef : nil }
    public var effectiveClip: String? { clipAsset?.effectiveMediaRef }

    public var isApproved: Bool { status == "approved" || status == "done" || status == "rendered" }
    public var isRevised: Bool { revisionCount > 1 || status == "revised" }

    public var needsReframe: Bool {
        staleReasons.contains("needs_reframe") || syncState == "frame_stale" || syncState == "both_stale"
    }

    public var needsRevoice: Bool {
        staleReasons.contains("needs_revoice") || syncState == "voice_stale" || syncState == "both_stale"
    }

    public var isStale: Bool {
        needsReframe || needsRevoice || !staleReasons.isEmpty || (syncState != "synced" && !syncState.isEmpty)
    }

    public var effectiveStaleBadge: String? {
        if let badge = staleBadge?.trimmingCharacters(in: .whitespacesAndNewlines), !badge.isEmpty {
            return badge
        }
        if needsReframe && needsRevoice { return "待重绘与重配音" }
        if needsReframe { return "待重绘首尾帧" }
        if needsRevoice { return "待重配音" }
        return nil
    }

    public var effectiveVisualSummary: String? {
        if let summary = visualSummary?.trimmingCharacters(in: .whitespacesAndNewlines), !summary.isEmpty {
            return summary
        }
        if let prompt = visualPrompt?.trimmingCharacters(in: .whitespacesAndNewlines), !prompt.isEmpty {
            return prompt.count > 80 ? String(prompt.prefix(80)) + "…" : prompt
        }
        return nil
    }

    public var editableTitle: String {
        if let t = title?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty { return t }
        return displayName
    }

    public var canShowScriptDiff: Bool {
        guard hasScriptBackup else { return false }
        let dlgChanged = previousDialogue != nil && previousDialogue != dialogue
        let spkChanged = previousSpeaker != nil && previousSpeaker != speaker
        let visChanged = previousVisualPrompt != nil && previousVisualPrompt != visualPrompt
        return dlgChanged || spkChanged || visChanged
    }

    public static func estimatedSpeechSeconds(for text: String) -> Double {
        let stripped = text.unicodeScalars.filter { scalar in
            !CharacterSet.whitespacesAndNewlines.contains(scalar) && !CharacterSet.punctuationCharacters.contains(scalar)
        }
        let count = stripped.count
        guard count > 0 else { return 0 }
        return (Double(count) / 4.2 * 10).rounded() / 10.0
    }

    private enum CodingKeys: String, CodingKey {
        case id, index, displayName, title, name, speaker, dialogue, visualPrompt, visualSummary, durationSec
        case startFrame, startFrameUrl, startFrameBackup, startFrameBackupUrl
        case endFrame, endFrameUrl, endFrameBackup, endFrameBackupUrl
        case clip, clipPath, clipUrl, revisionCount, status
        case staleReasons, syncState, staleBadge
        case hasScriptBackup, previousDialogue, previousSpeaker, previousVisualPrompt
        case scriptRevision, scriptUpdatedAt
    }

    public init(
        id: String, index: Int? = nil, title: String? = nil, displayName: String,
        speaker: String? = nil, dialogue: String? = nil,
        visualPrompt: String? = nil, visualSummary: String? = nil, durationSec: Double? = nil,
        startAsset: LunaVideoMediaAsset? = nil, endAsset: LunaVideoMediaAsset? = nil, clipAsset: LunaVideoMediaAsset? = nil,
        revisionCount: Int = 1, status: String = "pending",
        staleReasons: [String] = [], syncState: String = "synced", staleBadge: String? = nil,
        hasScriptBackup: Bool = false, previousDialogue: String? = nil, previousSpeaker: String? = nil, previousVisualPrompt: String? = nil,
        scriptRevision: Int = 1, scriptUpdatedAt: String? = nil
    ) {
        self.id = id; self.index = index; self.title = title; self.displayName = displayName
        self.speaker = speaker; self.dialogue = dialogue
        self.visualPrompt = visualPrompt; self.visualSummary = visualSummary; self.durationSec = durationSec
        self.startAsset = startAsset; self.endAsset = endAsset; self.clipAsset = clipAsset
        self.revisionCount = revisionCount; self.status = status
        self.staleReasons = staleReasons; self.syncState = syncState; self.staleBadge = staleBadge
        self.hasScriptBackup = hasScriptBackup; self.previousDialogue = previousDialogue
        self.previousSpeaker = previousSpeaker; self.previousVisualPrompt = previousVisualPrompt
        self.scriptRevision = scriptRevision; self.scriptUpdatedAt = scriptUpdatedAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let decodedTitle = try? c.decodeIfPresent(String.self, forKey: .title)
        let name = (try? c.decodeIfPresent(String.self, forKey: .displayName))
            ?? decodedTitle
            ?? (try? c.decodeIfPresent(String.self, forKey: .name))
            ?? "镜头画面"
        let dlg = try? c.decodeIfPresent(String.self, forKey: .dialogue)
        let rawId = (try? c.decodeIfPresent(String.self, forKey: .id))?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.id = (rawId?.isEmpty == false) ? rawId! : "shot-\(name)-\(dlg?.prefix(24) ?? "")"
        self.index = try? c.decodeIfPresent(Int.self, forKey: .index)
        self.title = decodedTitle
        self.displayName = name
        self.speaker = try? c.decodeIfPresent(String.self, forKey: .speaker)
        self.dialogue = dlg
        self.visualPrompt = try? c.decodeIfPresent(String.self, forKey: .visualPrompt)
        self.visualSummary = try? c.decodeIfPresent(String.self, forKey: .visualSummary)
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
        self.staleReasons = (try? c.decodeIfPresent([String].self, forKey: .staleReasons)) ?? []
        self.syncState = (try? c.decodeIfPresent(String.self, forKey: .syncState)) ?? "synced"
        self.staleBadge = try? c.decodeIfPresent(String.self, forKey: .staleBadge)
        self.hasScriptBackup = (try? c.decodeIfPresent(Bool.self, forKey: .hasScriptBackup)) ?? false
        self.previousDialogue = try? c.decodeIfPresent(String.self, forKey: .previousDialogue)
        self.previousSpeaker = try? c.decodeIfPresent(String.self, forKey: .previousSpeaker)
        self.previousVisualPrompt = try? c.decodeIfPresent(String.self, forKey: .previousVisualPrompt)
        self.scriptRevision = (try? c.decodeIfPresent(Int.self, forKey: .scriptRevision)) ?? 1
        self.scriptUpdatedAt = try? c.decodeIfPresent(String.self, forKey: .scriptUpdatedAt)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encodeIfPresent(index, forKey: .index)
        try c.encodeIfPresent(title, forKey: .title)
        try c.encode(displayName, forKey: .displayName)
        try c.encodeIfPresent(speaker, forKey: .speaker)
        try c.encodeIfPresent(dialogue, forKey: .dialogue)
        try c.encodeIfPresent(visualPrompt, forKey: .visualPrompt)
        try c.encodeIfPresent(visualSummary, forKey: .visualSummary)
        try c.encodeIfPresent(durationSec, forKey: .durationSec)
        try c.encodeIfPresent(startAsset, forKey: .startFrame)
        try c.encodeIfPresent(endAsset, forKey: .endFrame)
        try c.encodeIfPresent(clipAsset, forKey: .clip)
        try c.encode(revisionCount, forKey: .revisionCount)
        try c.encode(status, forKey: .status)
        try c.encode(staleReasons, forKey: .staleReasons)
        try c.encode(syncState, forKey: .syncState)
        try c.encodeIfPresent(staleBadge, forKey: .staleBadge)
        try c.encode(hasScriptBackup, forKey: .hasScriptBackup)
        try c.encodeIfPresent(previousDialogue, forKey: .previousDialogue)
        try c.encodeIfPresent(previousSpeaker, forKey: .previousSpeaker)
        try c.encodeIfPresent(previousVisualPrompt, forKey: .previousVisualPrompt)
        try c.encode(scriptRevision, forKey: .scriptRevision)
        try c.encodeIfPresent(scriptUpdatedAt, forKey: .scriptUpdatedAt)
    }

    /// 合并 PATCH/REVERT 返回的精简 shot 对象，保留原有媒体资产等未回传字段
    public func merged(with updated: LunaVideoShotItem) -> LunaVideoShotItem {
        LunaVideoShotItem(
            id: updated.id,
            index: updated.index ?? index,
            title: updated.title ?? title,
            displayName: updated.displayName == "镜头画面" && displayName != "镜头画面" ? displayName : updated.displayName,
            speaker: updated.speaker ?? speaker,
            dialogue: updated.dialogue ?? dialogue,
            visualPrompt: updated.visualPrompt ?? visualPrompt,
            visualSummary: updated.visualSummary ?? visualSummary,
            durationSec: updated.durationSec ?? durationSec,
            startAsset: updated.startAsset ?? startAsset,
            endAsset: updated.endAsset ?? endAsset,
            clipAsset: updated.clipAsset ?? clipAsset,
            revisionCount: max(updated.revisionCount, revisionCount),
            status: updated.status == "pending" && status != "pending" ? status : updated.status,
            staleReasons: updated.staleReasons,
            syncState: updated.syncState,
            staleBadge: updated.staleBadge,
            hasScriptBackup: updated.hasScriptBackup,
            previousDialogue: updated.previousDialogue,
            previousSpeaker: updated.previousSpeaker,
            previousVisualPrompt: updated.previousVisualPrompt,
            scriptRevision: updated.scriptRevision,
            scriptUpdatedAt: updated.scriptUpdatedAt ?? scriptUpdatedAt
        )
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

    private static let inlineLinkRegex = try? NSRegularExpression(pattern: #"\[([^\]]+)\]\([^)]+\)"#)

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
               let linkRegex = Self.inlineLinkRegex {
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
    public let staleShotCount: Int
    public let staleShotIds: [String]
    public let stages: [LunaVideoProjectStage]
    public let scripts: [LunaVideoScriptItem]
    public let castOptions: [LunaVideoCastOption]
    public let lookbook: LunaVideoLookbookSnapshot?
    public let sceneOptions: [LunaVideoSceneLookbookItem]
    public let segments: [LunaVideoSegmentItem]

    public var id: String { projectId }
    public var isWaitingApproval: Bool { waitingApproval || gateStatus == "waiting_approval" }
    public var isRunning: Bool { gateStatus == "running" || gateStatus == "in_progress" || stages.contains(where: \.isRunning) }

    public var totalShotCount: Int { segments.reduce(0) { $0 + $1.shots.count } }

    /// 合并 lookbook.characters 与历史 castOptions（过滤被标注为 scene 的项并按 id 去重），老项目 100% 平滑兼容
    public var effectiveCharacterLookbookItems: [LunaVideoCastOption] {
        var merged: [LunaVideoCastOption] = []
        var seenIds = Set<String>()
        let sources = (lookbook?.characters ?? []) + castOptions
        for item in sources where !item.isSceneCategory {
            if seenIds.insert(item.id).inserted {
                merged.append(item)
            }
        }
        return merged
    }

    /// 主角定妆列表（若存在配角，将未标注角色项归入主角以便老项目不丢失）
    public var leadCharacterLookbookItems: [LunaVideoCastOption] {
        effectiveCharacterLookbookItems.filter { $0.effectiveRole != .supporting }
    }

    /// 配角定妆列表
    public var supportingCharacterLookbookItems: [LunaVideoCastOption] {
        effectiveCharacterLookbookItems.filter { $0.effectiveRole == .supporting }
    }

    /// 合并 lookbook.scenes、顶层 sceneOptions 以及 castOptions 中标注为 scene 类别的条目并去重
    public var effectiveSceneLookbookItems: [LunaVideoSceneLookbookItem] {
        var merged: [LunaVideoSceneLookbookItem] = []
        var seenIds = Set<String>()
        for item in (lookbook?.scenes ?? []) + sceneOptions {
            if seenIds.insert(item.id).inserted {
                merged.append(item)
            }
        }
        for cast in castOptions where cast.isSceneCategory {
            if seenIds.insert(cast.id).inserted {
                let angles = cast.referenceRefs.enumerated().map { idx, ref in
                    LunaVideoSceneAngleRef(id: "\(cast.id)-angle-\(idx)", label: "视角 \(idx + 1)", imageUrl: ref)
                }
                merged.append(LunaVideoSceneLookbookItem(
                    id: cast.id,
                    label: cast.label,
                    imagePath: cast.imagePath,
                    imageUrl: cast.imageUrl,
                    angles: angles,
                    dynamicHint: cast.note,
                    selected: cast.selected,
                    status: cast.status
                ))
            }
        }
        return merged
    }

    public var hasAnyLookbookData: Bool {
        !effectiveCharacterLookbookItems.isEmpty || !effectiveSceneLookbookItems.isEmpty
    }

    public var isCastingStage: Bool {
        let sid = currentStageId?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        return sid == "casting" || sid == "lookbook" || sid == "character_design"
    }

    public var effectiveStaleShotIds: [String] {
        if !staleShotIds.isEmpty { return staleShotIds }
        return segments.flatMap(\.shots).filter(\.isStale).map(\.id)
    }

    public var effectiveStaleShotCount: Int {
        max(staleShotCount, effectiveStaleShotIds.count)
    }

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
        case scriptCount, staleShotCount, staleShotIds, stages, scripts, castOptions
        case lookbook, sceneOptions, scenes, sceneReferences, backgroundReferences, backgrounds
        case segments
    }

    public init(
        projectId: String, title: String, threadId: String? = nil, executionMode: String? = nil,
        aspect: String? = nil, currentStageId: String? = nil, currentStageLabel: String? = nil,
        gateStatus: String? = nil, waitingApproval: Bool = false,
        statusBadge: String? = nil, statusLine: String? = nil, updatedAt: String? = nil,
        coverUrl: String? = nil, bgm: LunaVideoBgmInfo? = nil,
        scriptCount: Int? = nil,
        staleShotCount: Int? = nil,
        staleShotIds: [String]? = nil,
        stages: [LunaVideoProjectStage] = [],
        scripts: [LunaVideoScriptItem] = [],
        castOptions: [LunaVideoCastOption] = [],
        lookbook: LunaVideoLookbookSnapshot? = nil,
        sceneOptions: [LunaVideoSceneLookbookItem] = [],
        segments: [LunaVideoSegmentItem] = []
    ) {
        self.projectId = projectId; self.title = title; self.threadId = threadId
        self.executionMode = executionMode; self.aspect = aspect; self.currentStageId = currentStageId
        self.currentStageLabel = currentStageLabel; self.gateStatus = gateStatus
        self.waitingApproval = waitingApproval; self.statusBadge = statusBadge; self.statusLine = statusLine
        self.updatedAt = updatedAt; self.coverUrl = coverUrl; self.bgm = bgm
        self.scriptCount = scriptCount ?? scripts.count
        let derivedStaleIds = staleShotIds ?? segments.flatMap(\.shots).filter(\.isStale).map(\.id)
        self.staleShotIds = derivedStaleIds
        self.staleShotCount = staleShotCount ?? derivedStaleIds.count
        self.stages = stages; self.scripts = scripts; self.castOptions = castOptions
        self.lookbook = lookbook; self.sceneOptions = sceneOptions; self.segments = segments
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
        self.lookbook = try? c.decodeIfPresent(LunaVideoLookbookSnapshot.self, forKey: .lookbook)
        let sceneListKeys: [CodingKeys] = [.sceneOptions, .scenes, .sceneReferences, .backgroundReferences, .backgrounds]
        self.sceneOptions = sceneListKeys.lazy.compactMap { try? c.decodeIfPresent([LunaVideoSceneLookbookItem].self, forKey: $0) }.first ?? []
        let decodedSegments = (try? c.decodeIfPresent([LunaVideoSegmentItem].self, forKey: .segments)) ?? []
        self.segments = decodedSegments
        let decodedStaleIds = (try? c.decodeIfPresent([String].self, forKey: .staleShotIds))
            ?? decodedSegments.flatMap(\.shots).filter(\.isStale).map(\.id)
        self.staleShotIds = decodedStaleIds
        self.staleShotCount = (try? c.decodeIfPresent(Int.self, forKey: .staleShotCount)) ?? decodedStaleIds.count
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
        try c.encode(staleShotCount, forKey: .staleShotCount)
        try c.encode(staleShotIds, forKey: .staleShotIds)
        try c.encode(stages, forKey: .stages)
        try c.encode(scripts, forKey: .scripts)
        try c.encode(castOptions, forKey: .castOptions)
        try c.encodeIfPresent(lookbook, forKey: .lookbook)
        if !sceneOptions.isEmpty {
            try c.encode(sceneOptions, forKey: .sceneOptions)
        }
        try c.encode(segments, forKey: .segments)
    }

    /// PATCH / REVERT 成功后原地刷新对应单镜与顶层 staleSummary，无需等待整项目轮询
    public func applyingUpdatedShot(
        _ updatedShot: LunaVideoShotItem?,
        staleSummary: LunaVideoStaleSummary?,
        updatedAt nextUpdatedAt: String? = nil
    ) -> LunaVideoProjectSnapshot {
        let nextSegments: [LunaVideoSegmentItem]
        if let updatedShot {
            let targetKey = updatedShot.id.uppercased()
            nextSegments = segments.map { seg in
                let newShots = seg.shots.map { shot in
                    shot.id.uppercased() == targetKey ? shot.merged(with: updatedShot) : shot
                }
                return LunaVideoSegmentItem(
                    id: seg.id,
                    displayName: seg.displayName,
                    bgmStyle: seg.bgmStyle,
                    finalVideoPath: seg.finalVideoPath,
                    finalVideoUrl: seg.finalVideoUrl,
                    shots: newShots
                )
            }
        } else {
            nextSegments = segments
        }
        let nextStaleIds = staleSummary?.staleShotIds ?? nextSegments.flatMap(\.shots).filter(\.isStale).map(\.id)
        let nextStaleCount = staleSummary?.staleShotCount ?? nextStaleIds.count
        return LunaVideoProjectSnapshot(
            projectId: projectId,
            title: title,
            threadId: threadId,
            executionMode: executionMode,
            aspect: aspect,
            currentStageId: currentStageId,
            currentStageLabel: currentStageLabel,
            gateStatus: gateStatus,
            waitingApproval: waitingApproval,
            statusBadge: statusBadge,
            statusLine: statusLine,
            updatedAt: nextUpdatedAt ?? updatedAt,
            coverUrl: coverUrl,
            bgm: bgm,
            scriptCount: scriptCount,
            staleShotCount: nextStaleCount,
            staleShotIds: nextStaleIds,
            stages: stages,
            scripts: scripts,
            castOptions: castOptions,
            lookbook: lookbook,
            sceneOptions: sceneOptions,
            segments: nextSegments
        )
    }

    /// 选定某套人物定妆照后原地更新选中态，避免网络往返期间界面无反馈
    public func applyingSelectedCast(castId: String) -> LunaVideoProjectSnapshot {
        let targetItem = effectiveCharacterLookbookItems.first(where: { $0.id == castId })
        let targetRole = targetItem?.effectiveRole
        let hasExplicitSupporting = effectiveCharacterLookbookItems.contains(where: { $0.effectiveRole == .supporting })

        func updateList(_ list: [LunaVideoCastOption]) -> [LunaVideoCastOption] {
            list.map { opt in
                if opt.isSceneCategory { return opt }
                if opt.id == castId {
                    return opt.withSelected(true)
                }
                // 当项目区分主角与配角时，只互斥同一角色分组；老项目未分角色时保持整组单选
                if hasExplicitSupporting, let targetRole, opt.effectiveRole != targetRole {
                    return opt
                }
                return opt.withSelected(false)
            }
        }

        let nextCast = updateList(castOptions)
        let nextLookbook = lookbook.map { lb in
            LunaVideoLookbookSnapshot(
                characters: updateList(lb.characters),
                scenes: lb.scenes,
                summary: lb.summary
            )
        }
        return LunaVideoProjectSnapshot(
            projectId: projectId,
            title: title,
            threadId: threadId,
            executionMode: executionMode,
            aspect: aspect,
            currentStageId: currentStageId,
            currentStageLabel: currentStageLabel,
            gateStatus: gateStatus,
            waitingApproval: waitingApproval,
            statusBadge: statusBadge,
            statusLine: statusLine,
            updatedAt: updatedAt,
            coverUrl: coverUrl,
            bgm: bgm,
            scriptCount: scriptCount,
            staleShotCount: staleShotCount,
            staleShotIds: staleShotIds,
            stages: stages,
            scripts: scripts,
            castOptions: nextCast,
            lookbook: nextLookbook,
            sceneOptions: sceneOptions,
            segments: segments
        )
    }

    /// 选定某个场景动态背景参考后原地更新选中态，避免网络往返期间界面无反馈
    public func applyingSelectedScene(sceneId: String) -> LunaVideoProjectSnapshot {
        let nextSceneOptions = sceneOptions.map { item in
            item.id == sceneId ? item.withSelected(true) : item
        }
        let nextLookbook = lookbook.map { lb in
            LunaVideoLookbookSnapshot(
                characters: lb.characters,
                scenes: lb.scenes.map { $0.id == sceneId ? $0.withSelected(true) : $0 },
                summary: lb.summary
            )
        }
        let nextCast = castOptions.map { opt in
            (opt.isSceneCategory && opt.id == sceneId) ? opt.withSelected(true) : opt
        }
        return LunaVideoProjectSnapshot(
            projectId: projectId,
            title: title,
            threadId: threadId,
            executionMode: executionMode,
            aspect: aspect,
            currentStageId: currentStageId,
            currentStageLabel: currentStageLabel,
            gateStatus: gateStatus,
            waitingApproval: waitingApproval,
            statusBadge: statusBadge,
            statusLine: statusLine,
            updatedAt: updatedAt,
            coverUrl: coverUrl,
            bgm: bgm,
            scriptCount: scriptCount,
            staleShotCount: staleShotCount,
            staleShotIds: staleShotIds,
            stages: stages,
            scripts: scripts,
            castOptions: nextCast,
            lookbook: nextLookbook,
            sceneOptions: nextSceneOptions,
            segments: segments
        )
    }
}

public struct LunaVideoStaleSummary: Codable, Equatable, Sendable {
    public let staleShotCount: Int
    public let staleShotIds: [String]

    public init(staleShotCount: Int, staleShotIds: [String]) {
        self.staleShotCount = staleShotCount
        self.staleShotIds = staleShotIds
    }

    private enum CodingKeys: String, CodingKey { case staleShotCount, staleShotIds }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let ids = (try? c.decodeIfPresent([String].self, forKey: .staleShotIds)) ?? []
        self.staleShotIds = ids
        self.staleShotCount = (try? c.decodeIfPresent(Int.self, forKey: .staleShotCount)) ?? ids.count
    }
}

public struct LunaVideoFieldDiff: Codable, Equatable, Sendable {
    public let before: String?
    public let after: String?
}

public struct LunaVideoShotScriptPatchRequest: Codable, Equatable, Sendable {
    public var dialogue: String?
    public var speaker: String?
    public var visualPrompt: String?
    public var title: String?
    public var durationSec: Double?
    public var source: String?

    public init(
        dialogue: String? = nil,
        speaker: String? = nil,
        visualPrompt: String? = nil,
        title: String? = nil,
        durationSec: Double? = nil,
        source: String? = "manual"
    ) {
        self.dialogue = dialogue
        self.speaker = speaker
        self.visualPrompt = visualPrompt
        self.title = title
        self.durationSec = durationSec
        self.source = source
    }

    public func toDictionary() -> [String: Any] {
        var dict: [String: Any] = [:]
        if let dialogue { dict["dialogue"] = dialogue }
        if let speaker { dict["speaker"] = speaker }
        if let visualPrompt { dict["visualPrompt"] = visualPrompt }
        if let title { dict["title"] = title }
        if let durationSec { dict["durationSec"] = durationSec }
        if let source, !source.isEmpty { dict["source"] = source }
        return dict
    }
}

public struct LunaVideoShotScriptPatchResponse: Decodable, Sendable {
    public let ok: Bool
    public let changed: Bool
    public let projectId: String?
    public let shotId: String?
    public let changedFields: [String]
    public let shot: LunaVideoShotItem?
    public let diff: [String: LunaVideoFieldDiff]?
    public let staleSummary: LunaVideoStaleSummary?
    public let updatedAt: String?

    private enum CodingKeys: String, CodingKey {
        case ok, changed, projectId, shotId, changedFields, shot, diff, staleSummary, updatedAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.ok = (try? c.decodeIfPresent(Bool.self, forKey: .ok)) ?? false
        self.changed = (try? c.decodeIfPresent(Bool.self, forKey: .changed)) ?? false
        self.projectId = try? c.decodeIfPresent(String.self, forKey: .projectId)
        self.shotId = try? c.decodeIfPresent(String.self, forKey: .shotId)
        self.changedFields = (try? c.decodeIfPresent([String].self, forKey: .changedFields)) ?? []
        self.shot = try? c.decodeIfPresent(LunaVideoShotItem.self, forKey: .shot)
        self.diff = try? c.decodeIfPresent([String: LunaVideoFieldDiff].self, forKey: .diff)
        self.staleSummary = try? c.decodeIfPresent(LunaVideoStaleSummary.self, forKey: .staleSummary)
        self.updatedAt = try? c.decodeIfPresent(String.self, forKey: .updatedAt)
    }
}

public struct LunaVideoShotScriptRevertResponse: Decodable, Sendable {
    public let ok: Bool
    public let reverted: Bool
    public let projectId: String?
    public let shotId: String?
    public let revertedFields: [String]
    public let shot: LunaVideoShotItem?
    public let staleSummary: LunaVideoStaleSummary?
    public let updatedAt: String?

    private enum CodingKeys: String, CodingKey {
        case ok, reverted, projectId, shotId, revertedFields, shot, staleSummary, updatedAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.ok = (try? c.decodeIfPresent(Bool.self, forKey: .ok)) ?? false
        self.reverted = (try? c.decodeIfPresent(Bool.self, forKey: .reverted)) ?? false
        self.projectId = try? c.decodeIfPresent(String.self, forKey: .projectId)
        self.shotId = try? c.decodeIfPresent(String.self, forKey: .shotId)
        self.revertedFields = (try? c.decodeIfPresent([String].self, forKey: .revertedFields)) ?? []
        self.shot = try? c.decodeIfPresent(LunaVideoShotItem.self, forKey: .shot)
        self.staleSummary = try? c.decodeIfPresent(LunaVideoStaleSummary.self, forKey: .staleSummary)
        self.updatedAt = try? c.decodeIfPresent(String.self, forKey: .updatedAt)
    }
}

struct LunaVideoScriptAPIErrorEnvelope: Decodable, Sendable {
    let ok: Bool?
    let code: String?
    let error: String?
}

public enum LunaVideoScriptEditError: LocalizedError, Sendable {
    case notConfigured
    case emptyPatch
    case serverMessage(String)

    public var errorDescription: String? {
        switch self {
        case .notConfigured:
            return "还没连上电脑端，请先确认连接状态再试。"
        case .emptyPatch:
            return "还没有改动内容，修改后再点保存即可。"
        case .serverMessage(let msg):
            return msg
        }
    }
}

struct LunaVideoProjectDetailEnvelope: Decodable, Sendable {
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
    case redrawCast = "redraw_cast"
    case selectScene = "select_scene"
    case redrawScene = "redraw_scene"
    case approveGate = "approve_gate"
    case changeBgm = "change_bgm"
    case revertFrame = "revert_frame"
    case syncAffectedShots = "sync_affected_shots"
}

public struct LunaVideoActionPayload: Sendable {
    public let projectId: String
    public let action: LunaVideoClientActionKind
    public var scriptId: String? = nil
    public var shotId: String? = nil
    public var frame: String? = nil // "start" | "end"
    public var assetPath: String? = nil
    public var castOptionId: String? = nil
    public var sceneId: String? = nil
    public var lookbookKind: String? = nil // "character" | "scene"
    public var characterRole: String? = nil // "lead" | "supporting"
    public var segmentId: String? = nil
    public var bgmStyle: String? = nil
    public var preserveOthers: Bool = true
    public var scope: String? = nil // "shot" | "segment" | "all"
    public var staleShotIds: [String]? = nil
    public var quickPreset: String? = nil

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
        if let sceneId, !sceneId.isEmpty { dict["sceneId"] = sceneId }
        if let lookbookKind, !lookbookKind.isEmpty { dict["lookbookKind"] = lookbookKind }
        if let characterRole, !characterRole.isEmpty { dict["characterRole"] = characterRole }
        if let segmentId, !segmentId.isEmpty { dict["segmentId"] = segmentId }
        if let bgmStyle, !bgmStyle.isEmpty { dict["bgmStyle"] = bgmStyle }
        if let scope, !scope.isEmpty { dict["scope"] = scope }
        if let staleShotIds, !staleShotIds.isEmpty { dict["staleShotIds"] = staleShotIds }
        if let quickPreset, !quickPreset.isEmpty { dict["quickPreset"] = quickPreset }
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
