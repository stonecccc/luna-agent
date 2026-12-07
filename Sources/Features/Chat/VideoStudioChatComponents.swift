import AVFoundation
import AVKit
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif
#if canImport(Photos)
import Photos
#endif
#if canImport(AppKit)
import AppKit
#endif

// MARK: - 1. 视频工坊双模式与 6 步流程模型

enum LunaVideoExecutionMode: String, CaseIterable, Identifiable, Codable, Equatable {
    case semiAuto = "semi_auto", fullAuto = "full_auto"
    var id: String { rawValue }
    var shortTitle: String { self == .semiAuto ? "半自动" : "全自动" }
    var symbolName: String { self == .semiAuto ? "hand.raised.fill" : "bolt.fill" }
    var shortDescription: String { self == .semiAuto ? "每完成一步停下发通知，等你确认再继续" : "一路自动跑完全部步骤，直接交付成片" }
    var promptDirective: String {
        self == .semiAuto
            ? "【制作模式：半自动（按「剧本→声音→定妆→预演→出片→成片」流程，每完成一步请停下来汇总成果并通知我确认，经我确认后再进入下一步）】"
            : "【制作模式：全自动（按「剧本→声音→定妆→预演→出片→成片」一路自动推进完成，中途无需停下等待确认，直接交付最终成片）】"
    }
}

@MainActor
@Observable
final class LunaVideoStudioModeStore {
    static let shared = LunaVideoStudioModeStore()
    private let pipelineCollapsedKey = "luna.videoStudioPipelineCollapsed.v1"
    private let executionModeKey = "luna.videoStudioExecutionMode.v1"
    private(set) var executionModes: [String: String] = [:]
    var isPipelineCollapsed = false { didSet { UserDefaults.standard.set(isPipelineCollapsed, forKey: pipelineCollapsedKey) } }

    private init() {
        executionModes = (UserDefaults.standard.dictionary(forKey: executionModeKey) as? [String: String]) ?? [:]
        isPipelineCollapsed = UserDefaults.standard.bool(forKey: pipelineCollapsedKey)
    }

    func executionMode(for botId: String) -> LunaVideoExecutionMode {
        executionModes[botId].flatMap(LunaVideoExecutionMode.init(rawValue:)) ?? .semiAuto
    }
    func setExecutionMode(_ mode: LunaVideoExecutionMode, for botId: String) {
        executionModes[botId] = mode.rawValue; UserDefaults.standard.set(executionModes, forKey: executionModeKey)
    }
}

enum LunaVideoPipelineStage: Int, CaseIterable, Identifiable {
    case script = 0, voice, casting, preview, render, finalCut
    var id: Int { rawValue }
    var title: String { ["剧本", "声音", "定妆", "预演", "出片", "成片"][rawValue] }
    var fullTitle: String { ["剧本分镜", "配音配乐", "定妆选美", "样片预演", "出片精剪", "成片交付"][rawValue] }
    var symbolName: String { ["doc.text.fill", "waveform", "person.crop.rectangle.stack", "photo.on.rectangle.angled", "film.stack", "play.rectangle.fill"][rawValue] }
    var nextStage: LunaVideoPipelineStage? { LunaVideoPipelineStage(rawValue: rawValue + 1) }

    var quickActionPrompt: String {
        switch self {
        case .script: return "请先帮我写完整剧本与分镜脚本，拆出每个镜头的画面、台词和时长。"
        case .voice: return "请根据已确认的剧本，先做配音试听与配乐方案供我确认。"
        case .casting: return "请出 4 版人物定妆照让我挑脸（4合1编号1-4），满意后锁定人物形象。"
        case .preview: return "请按已定剧本和人物定妆照，先出关键镜头的样片/首帧预演供我把关。"
        case .render: return "预演确认没问题，请开始正式出片渲染与精剪合成。"
        case .finalCut: return "请完成最终成片导出并把可播放的视频发我验收。"
        }
    }
    var confirmContinuePrompt: String {
        nextStage.map { "「\(fullTitle)」这一步我确认通过，请继续下一步「\($0.fullTitle)」。" } ?? "最终成片我已确认收货，辛苦了！"
    }
    var reviseStepPrompt: String { "先停在「\(fullTitle)」这一步，不急着往下走，我想微调一下这部分内容，请列出当前可调整的重点等我补充意见。" }

    private static let inferRules: [(LunaVideoPipelineStage, [String])] = [
        (.finalCut, ["成片", "最终视频", "最终成片", "交付成片", "已导出", "成片已出"]),
        (.render, ["出片", "精剪", "云端渲染", "正式渲染", "生成视频", "gpu", "云端算力", "剪辑合成"]),
        (.preview, ["预演", "样片", "首帧", "关键帧", "分镜图", "画面确认", "试看"]),
        (.casting, ["定妆", "选脸", "选美", "锁脸", "挑脸", "四宫格", "4合1", "4 版", "4版"]),
        (.voice, ["配音", "配乐", "声音", "音色", "旁白", "bgm", "音频试听"]),
        (.script, ["剧本", "分镜", "脚本", "大纲", "台词"])
    ]

    static func infer(from messages: [LunaMausMessage]) -> LunaVideoPipelineStage {
        for msg in messages.suffix(8).reversed() {
            let ext = LunaMessageAttachmentsExtractor.extract(from: msg)
            if ext.files.contains(where: \.isVideo) { return .finalCut }
            let raw = ext.cleanText
            let text = (raw.count > 800 ? String(raw.prefix(800)) : raw).lowercased()
            if !text.isEmpty, let hit = inferRules.first(where: { $0.1.contains(where: text.contains) })?.0 { return hit }
        }
        return .script
    }
}

// MARK: - 2. 创作参数与双模式切换组件

enum LunaVideoStyleOption: String, CaseIterable, Identifiable { case liveCinema = "真人电影", guofengFantasy = "国风玄幻", animatedExplainer = "动画讲解", liveFootageEdit = "实拍剪辑"; var id: String { rawValue } }
enum LunaVideoAspectOption: String, CaseIterable, Identifiable { case landscape16x9 = "16:9 横屏", portrait9x16 = "9:16 竖屏"; var id: String { rawValue } }
enum LunaVideoDurationOption: String, CaseIterable, Identifiable { case sec30 = "30秒", min1 = "1分钟", min3 = "3分钟", min5 = "5分钟"; var id: String { rawValue } }

struct LunaVideoCreativeParams: Equatable {
    var style: LunaVideoStyleOption? = nil, aspect: LunaVideoAspectOption? = nil, duration: LunaVideoDurationOption? = nil
    var hasAnySelection: Bool { style != nil || aspect != nil || duration != nil }

    func decorateMessage(_ rawText: String, executionMode: LunaVideoExecutionMode? = nil) -> String {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        var extra: [String] = []
        if let executionMode, !trimmed.contains("【制作模式：") { extra.append(executionMode.promptDirective) }
        if hasAnySelection, !trimmed.contains("【创作参数：") {
            let parts = [style.map { "画风：\($0.rawValue)" }, aspect.map { "画幅：\($0.rawValue)" }, duration.map { "时长：\($0.rawValue)" }].compactMap { $0 }
            extra.append("【创作参数：\(parts.joined(separator: " · "))】")
        }
        guard !extra.isEmpty else { return trimmed }
        return trimmed.isEmpty ? extra.joined(separator: "\n") : "\(trimmed)\n\(extra.joined(separator: "\n"))"
    }
}

struct LunaVideoExecutionModeToggle: View {
    @Binding var mode: LunaVideoExecutionMode; var compact = true
    var body: some View {
        HStack(spacing: 2) {
            ForEach(LunaVideoExecutionMode.allCases) { item in
                let active = mode == item
                Button {
                    guard mode != item else { return }
                    LunaHaptics.selection(); withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) { mode = item }
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: item.symbolName).font(.system(size: compact ? 9.5 : 11, weight: .semibold))
                        Text(item.shortTitle).font(.system(size: compact ? 11 : 12, weight: active ? .semibold : .medium))
                    }
                    .foregroundStyle(active ? .white : LunaColors.secondaryText)
                    .padding(.horizontal, compact ? 8 : 11).padding(.vertical, compact ? 4.5 : 6)
                    .background(active ? (item == .semiAuto ? LunaColors.accent : LunaColors.success) : .clear, in: Capsule())
                }.buttonStyle(.plain).accessibilityLabel("切换为\(item.shortTitle)模式")
            }
        }
        .padding(2).background(LunaColors.surfaceElevated, in: Capsule()).overlay(Capsule().strokeBorder(LunaColors.separator, lineWidth: 0.6))
    }
}

struct LunaVideoPipelineProgressBar: View {
    let currentStage: LunaVideoPipelineStage; @Binding var executionMode: LunaVideoExecutionMode; @Binding var isCollapsed: Bool
    let isBusy: Bool; let onTapStage: (LunaVideoPipelineStage) -> Void

    var body: some View {
        LunaWorkspaceCollapsibleBar(isCollapsed: $isCollapsed, collapseAccessibilityLabel: "收起制作进度条") {
            Image(systemName: executionMode.symbolName).font(.system(size: 10.5, weight: .semibold)).foregroundStyle(executionMode == .semiAuto ? LunaColors.accent : LunaColors.success)
            Text("\(executionMode.shortTitle) · \(currentStage.title)").font(.caption.weight(.semibold)).foregroundStyle(LunaColors.primaryText)
            Text("(\(currentStage.rawValue + 1)/\(LunaVideoPipelineStage.allCases.count))").font(.caption2.monospacedDigit()).foregroundStyle(LunaColors.secondaryText)
        } expanded: {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 5) {
                    LunaVideoExecutionModeToggle(mode: $executionMode, compact: true)
                    Rectangle().fill(LunaColors.separator).frame(width: 1, height: 15).padding(.horizontal, 2)
                    ForEach(LunaVideoPipelineStage.allCases) { stage in
                        let isCur = stage == currentStage, isDone = stage.rawValue < currentStage.rawValue
                        Button { LunaHaptics.light(); onTapStage(stage) } label: {
                            HStack(spacing: 4) {
                                if isDone { Image(systemName: "checkmark.circle.fill").font(.system(size: 10, weight: .semibold)).foregroundStyle(LunaColors.success) }
                                else { Circle().fill(isCur ? LunaColors.accent : LunaColors.tertiaryText.opacity(0.5)).frame(width: isCur ? 6 : 5, height: isCur ? 6 : 5) }
                                Text(stage.title).font(.system(size: 12, weight: isCur ? .semibold : .medium))
                                    .foregroundStyle(isCur ? LunaColors.accent : (isDone ? LunaColors.primaryText : LunaColors.secondaryText))
                            }
                            .padding(.horizontal, 9).padding(.vertical, 5.5)
                            .background(isCur ? LunaColors.accentSoft : LunaColors.surfaceElevated.opacity(0.65), in: Capsule())
                            .overlay(Capsule().strokeBorder(isCur ? LunaColors.accent.opacity(0.45) : LunaColors.separator, lineWidth: isCur ? 0.8 : 0.5))
                        }.buttonStyle(LunaTactileButtonStyle(scale: 0.95)).disabled(isBusy).opacity(isBusy ? 0.6 : 1).help("点击进入「\(stage.fullTitle)」步骤")
                        if stage.rawValue < LunaVideoPipelineStage.allCases.count - 1 {
                            Image(systemName: "chevron.right").font(.system(size: 8.5, weight: .semibold)).foregroundStyle(LunaColors.tertiaryText.opacity(0.75))
                        }
                    }
                }.padding(.vertical, 2)
            }
        }
    }
}

struct LunaVideoSemiAutoGateBar: View {
    let stage: LunaVideoPipelineStage; let isBusy: Bool; let onConfirmNext, onReviseCurrent, onDismiss: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "bell.badge.fill").font(.system(size: 12, weight: .semibold)).foregroundStyle(LunaColors.accent)
                Text(stage.nextStage != nil ? "「\(stage.fullTitle)」已完成，等你确认" : "「\(stage.fullTitle)」已就绪，请验收")
                    .font(.caption.weight(.semibold)).foregroundStyle(LunaColors.primaryText).lineLimit(1)
                Spacer(minLength: 4)
                Button { LunaHaptics.selection(); onDismiss() } label: {
                    Image(systemName: "xmark").font(.system(size: 10, weight: .semibold)).foregroundStyle(LunaColors.tertiaryText)
                        .frame(width: 22, height: 22).background(LunaColors.surfaceElevated, in: Circle())
                }.buttonStyle(.plain).accessibilityLabel("暂时收起确认条")
            }
            HStack(spacing: 8) {
                Button { LunaHaptics.light(); onConfirmNext() } label: {
                    Label(stage.nextStage.map { "确认，进入\($0.title)" } ?? "确认收片", systemImage: stage.nextStage != nil ? "checkmark.circle.fill" : "hand.thumbsup.fill")
                        .font(.caption.weight(.semibold)).lineLimit(1).foregroundStyle(.white)
                        .padding(.horizontal, 13).padding(.vertical, 7.5).background(LunaColors.accent, in: Capsule())
                }.buttonStyle(LunaTactileButtonStyle(scale: 0.96)).disabled(isBusy)
                Button { LunaHaptics.selection(); onReviseCurrent() } label: {
                    Label("调整本步", systemImage: "slider.horizontal.3").font(.caption.weight(.medium)).lineLimit(1)
                        .foregroundStyle(LunaColors.primaryText).padding(.horizontal, 12).padding(.vertical, 7.5)
                        .background(LunaColors.surfaceElevated, in: Capsule()).overlay(Capsule().strokeBorder(LunaColors.separator, lineWidth: 0.6))
                }.buttonStyle(LunaTactileButtonStyle(scale: 0.96)).disabled(isBusy)
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, 13).padding(.vertical, 10)
        .background(LunaColors.accentSoft.opacity(0.55), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(LunaColors.accent.opacity(0.32), lineWidth: 0.8))
    }
}

// MARK: - 3. 创作参数栏、定妆一键选脸与空态卡

struct LunaVideoComposerAccessoryBar: View {
    @Binding var params: LunaVideoCreativeParams; let isBusy: Bool; let onQuickCommand: (String) -> Void
    var body: some View {
        LunaWorkspaceAccessoryScroll {
            paramMenu(title: "画风", noneTitle: "不限画风", icon: "paintpalette", itemIcon: "sparkles", selection: $params.style)
            paramMenu(title: "画幅", noneTitle: "不限画幅", icon: "aspectratio", itemIcon: "aspectratio", selection: $params.aspect)
            paramMenu(title: "时长", noneTitle: "不限时", icon: "clock", itemIcon: "clock", selection: $params.duration)
            Rectangle().fill(LunaColors.separator).frame(width: 1, height: 16).padding(.horizontal, 2)
            LunaWorkspaceChipButton(title: "先出4版定妆照", symbol: "person.2.crop.square.stack", isDisabled: isBusy) { onQuickCommand("先出4版定妆照让我挑脸（4合1编号1-4）") }
            LunaWorkspaceChipButton(title: "查渲染进度", symbol: "gauge.with.dots.needle.67percent", isDisabled: isBusy) { onQuickCommand("帮我查一下当前视频渲染进度，大概还要多久出片？") }
            LunaWorkspaceChipButton(title: "释放云端 GPU", symbol: "power", isDisabled: isBusy) { onQuickCommand("请帮我释放当前不再使用的云端 GPU，避免继续计费。") }
        }
    }

    private func paramMenu<T: RawRepresentable & CaseIterable & Identifiable & Equatable>(
        title: String, noneTitle: String, icon: String, itemIcon: String, selection: Binding<T?>
    ) -> some View where T.RawValue == String, T.AllCases: RandomAccessCollection {
        let isSelected = selection.wrappedValue != nil
        return Menu {
            Button { LunaHaptics.selection(); selection.wrappedValue = nil } label: { Label(noneTitle, systemImage: !isSelected ? "checkmark" : "circle") }
            Divider()
            ForEach(Array(T.allCases)) { opt in
                Button { LunaHaptics.selection(); selection.wrappedValue = opt } label: { Label(opt.rawValue, systemImage: selection.wrappedValue == opt ? "checkmark" : itemIcon) }
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 11, weight: .semibold))
                Text(selection.wrappedValue?.rawValue ?? title).font(.system(size: 12, weight: isSelected ? .semibold : .medium))
                Image(systemName: "chevron.down").font(.system(size: 8.5, weight: .semibold)).opacity(0.7)
            }
            .foregroundStyle(isSelected ? LunaColors.accent : LunaColors.primaryText).padding(.horizontal, 10).padding(.vertical, 6)
            .background(isSelected ? LunaColors.accentSoft : LunaColors.surfaceElevated, in: Capsule())
            .overlay(Capsule().strokeBorder(isSelected ? LunaColors.accent.opacity(0.45) : LunaColors.separator, lineWidth: isSelected ? 0.8 : 0.5))
        }
    }
}

enum LunaFacePickDetector {
    private static let textSignals = ["定妆", "选脸", "锁脸", "挑脸", "4版", "四版", "4合1", "4 合 1", "四宫格", "1号", "2号", "3号", "4号", "1 号", "2 号", "3 号", "4 号", "候选"]
    private static let nameSignals = ["cast", "face", "grid", "定妆", "选脸"]
    static func isLikelyFourChoiceCasting(messageText: String, images: [LunaChatAttachmentItem]) -> Bool {
        guard !images.isEmpty else { return false }
        if images.count == 4 { return true }
        let lower = messageText.lowercased()
        return textSignals.contains(where: lower.contains) || images.contains { img in nameSignals.contains(where: img.name.lowercased().contains) }
    }
}

struct LunaFacePickQuickReplyBar: View {
    let isAutoExpanded, isBusy: Bool; let onSelectReply: (String) -> Void
    @State private var manuallyExpanded = false; @State private var pickedLabel: String? = nil

    var body: some View {
        if isAutoExpanded || manuallyExpanded {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 5) {
                    Image(systemName: "face.smiling").font(.system(size: 11, weight: .semibold)).foregroundStyle(LunaColors.accent)
                    Text("一键选脸拍板").font(.system(size: 11.5, weight: .semibold)).foregroundStyle(LunaColors.secondaryText)
                    if let picked = pickedLabel { Text("· 已发送「\(picked)」").font(.system(size: 11, weight: .medium)).foregroundStyle(LunaColors.success) }
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 7) {
                        ForEach(1...4, id: \.self) { num in
                            let label = "选 \(num) 号", isPicked = pickedLabel == label
                            Button { LunaHaptics.light(); pickedLabel = label; onSelectReply("我选 \(num) 号定妆照，请锁定这张脸继续下一步。") } label: {
                                Text(label).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(isPicked ? .white : LunaColors.accent)
                                    .padding(.horizontal, 12).padding(.vertical, 6.5).background(isPicked ? LunaColors.accent : LunaColors.accentSoft, in: Capsule())
                                    .overlay(Capsule().strokeBorder(LunaColors.accent.opacity(0.35), lineWidth: 0.6))
                            }.buttonStyle(LunaTactileButtonStyle(scale: 0.94)).disabled(isBusy).opacity(isBusy ? 0.55 : 1)
                        }
                        LunaWorkspaceChipButton(title: "重出 4 版", symbol: "arrow.clockwise", iconTint: LunaColors.secondaryText, textTint: LunaColors.secondaryText, isDisabled: isBusy) {
                            pickedLabel = "重出 4 版"; onSelectReply("这 4 版定妆照都不太满意，请重新出 4 版让我挑。")
                        }
                    }
                }
            }.padding(.top, 2)
        } else {
            Button { LunaHaptics.selection(); withAnimation(.easeInOut(duration: 0.18)) { manuallyExpanded = true } } label: {
                Label("展开 1/2/3/4 一键选脸", systemImage: "face.smiling").font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(LunaColors.accent).padding(.horizontal, 10).padding(.vertical, 5).background(LunaColors.accentSoft, in: Capsule())
            }.buttonStyle(.plain)
        }
    }
}

struct LunaVideoStudioEmptyCard: View {
    let botName: String; @Binding var executionMode: LunaVideoExecutionMode; let onStartPrompt: (String) -> Void
    var body: some View {
        LunaWorkspaceEmptyShell(mode: .videoStudio, title: "\(botName) · 视频工坊", subtitle: executionMode.shortDescription) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Text("制作模式").font(.caption.weight(.medium)).foregroundStyle(LunaColors.secondaryText)
                    LunaVideoExecutionModeToggle(mode: $executionMode, compact: false)
                }
                HStack(spacing: 8) {
                    Button { LunaHaptics.light(); onStartPrompt("我想拍一条新视频，请先从第一步「剧本分镜」开始。") } label: {
                        Label(executionMode == .semiAuto ? "分步开始制作" : "一键全自动出片", systemImage: executionMode.symbolName)
                            .font(.caption.weight(.semibold)).foregroundStyle(.white).padding(.horizontal, 13).padding(.vertical, 8).background(LunaColors.accent, in: Capsule())
                    }.buttonStyle(LunaTactileButtonStyle(scale: 0.96))
                    LunaWorkspaceChipButton(title: "查渲染进度", symbol: "gauge.with.dots.needle.67percent") { onStartPrompt("帮我查一下当前云端渲染任务和算力状态。") }
                }
            }
        }
    }
}

// MARK: - 4. 会话内嵌视频播放器卡片（含内存封面缓存，滚动零重复解码）

private final class LunaVideoThumbMetaCache {
    static let shared = LunaVideoThumbMetaCache()
    final class Entry: NSObject { let image: UIImage?; let durationText: String?; init(image: UIImage?, durationText: String?) { self.image = image; self.durationText = durationText } }
    private let cache: NSCache<NSString, Entry> = { let c = NSCache<NSString, Entry>(); c.countLimit = 24; c.totalCostLimit = 8 * 1024 * 1024; return c }()
    func get(_ key: String) -> Entry? { cache.object(forKey: key as NSString) }
    func set(_ entry: Entry, for key: String) {
        let cost = entry.image?.cgImage.map { max(1, $0.bytesPerRow * $0.height) } ?? 1024
        cache.setObject(entry, forKey: key as NSString, cost: cost)
    }
}

struct LunaInlineVideoPlayerCard: View {
    let file: LunaChatAttachmentItem; let thumbnail: UIImage?
    @State private var localVideoURL: URL? = nil; @State private var localThumbnail: UIImage? = nil; @State private var localDurationText: String? = nil
    @State private var player: AVPlayer? = nil; @State private var isDownloading = false; @State private var downloadProgress: LunaMediaDownloadProgress? = nil
    @State private var errorMessage: String? = nil; @State private var saveToast: String? = nil; @State private var isSaving = false; @State private var showFullScreenPlayer = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let player, localVideoURL != nil {
                LunaNativeAVPlayerView(player: showFullScreenPlayer ? nil : player, isFullScreen: false)
                    .frame(maxWidth: 320).frame(height: 196)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(LunaColors.separator.opacity(0.6), lineWidth: 0.6))
            } else {
                Button { Task { await prepareAndPlay() } } label: {
                    ZStack {
                        if let thumb = thumbnail ?? localThumbnail { Image(uiImage: thumb).resizable().scaledToFill().frame(maxWidth: 300).frame(height: 176).clipped() }
                        else { RoundedRectangle(cornerRadius: 14, style: .continuous).fill(LunaColors.surfaceRecessed).frame(maxWidth: 300).frame(height: 176) }
                        Color.black.opacity(0.28)
                        VStack(spacing: 8) {
                            ZStack {
                                Circle().fill(.ultraThinMaterial).frame(width: 52, height: 52)
                                if isDownloading { ProgressView().tint(.white) }
                                else { Image(systemName: "play.fill").font(.system(size: 20, weight: .semibold)).foregroundStyle(.white).offset(x: 2) }
                            }
                            if isDownloading {
                                let label: String = {
                                    if let dp = downloadProgress, dp.totalBytes > 0 {
                                        return "\(dp.isResumed ? "续传加载" : "加载视频") \(dp.percentInt)%"
                                    }
                                    return "正在缓冲视频…"
                                }()
                                Text(label).font(.caption2.weight(.semibold).monospacedDigit()).foregroundStyle(.white)
                                    .padding(.horizontal, 10).padding(.vertical, 4).background(Color.black.opacity(0.65), in: Capsule())
                            }
                        }
                        VStack {
                            HStack {
                                Label(localDurationText ?? "视频", systemImage: "film.fill").font(.system(size: 10.5, weight: .semibold).monospacedDigit()).foregroundStyle(.white)
                                    .padding(.horizontal, 8).padding(.vertical, 4).background(Color.black.opacity(0.58), in: Capsule())
                                Spacer()
                                if let size = file.sizeBytes, size > 0 {
                                    Text(LunaAttachmentFormatters.byteSize(size)).font(.system(size: 10.5, weight: .medium).monospacedDigit()).foregroundStyle(.white)
                                        .padding(.horizontal, 8).padding(.vertical, 4).background(Color.black.opacity(0.58), in: Capsule())
                                }
                            }.padding(10)
                            Spacer()
                        }
                    }
                    .frame(maxWidth: 300).frame(height: 176).clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(LunaColors.separator.opacity(0.6), lineWidth: 0.6))
                }.buttonStyle(.plain)
            }

            HStack(spacing: 8) {
                Button { Task { await saveVideoToLibrary() } } label: {
                    HStack(spacing: 4) {
                        if isSaving { ProgressView().controlSize(.mini) } else { Image(systemName: "square.and.arrow.down").font(.system(size: 11.5, weight: .semibold)) }
                        #if os(iOS)
                        Text("存相册").font(.system(size: 12, weight: .semibold))
                        #else
                        Text("保存视频").font(.system(size: 12, weight: .semibold))
                        #endif
                    }.foregroundStyle(LunaColors.accent).padding(.horizontal, 10).padding(.vertical, 6).background(LunaColors.accentSoft, in: Capsule())
                }.buttonStyle(LunaTactileButtonStyle(scale: 0.95)).disabled(isSaving || isDownloading)
                if let readyURL = localVideoURL {
                    ShareLink(item: readyURL) {
                        Label("分享", systemImage: "square.and.arrow.up").font(.system(size: 12, weight: .medium))
                            .foregroundStyle(LunaColors.primaryText).padding(.horizontal, 10).padding(.vertical, 6).background(LunaColors.surfaceElevated, in: Capsule())
                    }.buttonStyle(.plain)
                }
                Button {
                    Task {
                        if localVideoURL == nil || player == nil {
                            await prepareAndPlay(autoPlay: false)
                        }
                        if player != nil, localVideoURL != nil {
                            configurePlaybackAudioSession()
                            showFullScreenPlayer = true
                        }
                    }
                } label: {
                    Label("全屏", systemImage: "arrow.up.left.and.arrow.down.right").font(.system(size: 12, weight: .medium))
                        .foregroundStyle(LunaColors.primaryText).padding(.horizontal, 10).padding(.vertical, 6).background(LunaColors.surfaceElevated, in: Capsule())
                }.buttonStyle(LunaTactileButtonStyle(scale: 0.95)).disabled(isDownloading)
            }

            if let toast = saveToast { Text(toast).font(.caption2.weight(.medium)).foregroundStyle(LunaColors.success).padding(.horizontal, 4) }
            if let err = errorMessage {
                HStack(spacing: 8) {
                    Text(err).font(.caption2).foregroundStyle(LunaColors.danger)
                    Button("重试") { Task { await prepareAndPlay() } }.font(.caption2.weight(.semibold)).foregroundStyle(LunaColors.accent).buttonStyle(.plain)
                }.padding(.horizontal, 4)
            }
        }
        .onAppear {
            let cached = LunaAttachmentDownloader.localCacheURL(for: file)
            guard FileManager.default.fileExists(atPath: cached.path) else { return }
            localVideoURL = cached
            if thumbnail == nil && localThumbnail == nil {
                if let hit = LunaVideoThumbMetaCache.shared.get(cached.path) {
                    localThumbnail = hit.image; localDurationText = hit.durationText
                } else {
                    Task {
                        let meta = await LunaVideoThumbnailExtractor.extract(from: cached, maxDimension: 480)
                        let durText = meta.durationSeconds.flatMap { $0 > 0 ? LunaAttachmentFormatters.formatDuration($0) : nil }
                        LunaVideoThumbMetaCache.shared.set(.init(image: meta.thumbnail, durationText: durText), for: cached.path)
                        localThumbnail = meta.thumbnail; localDurationText = durText
                    }
                }
            }
        }
        .onDisappear { if !showFullScreenPlayer { player?.pause() } }
        #if os(iOS)
        .fullScreenCover(isPresented: $showFullScreenPlayer) {
            if let url = localVideoURL, let player {
                LunaFullScreenVideoSheet(player: player, url: url, title: file.name) { showFullScreenPlayer = false }
            }
        }
        #else
        .sheet(isPresented: $showFullScreenPlayer) {
            if let url = localVideoURL, let player {
                LunaFullScreenVideoSheet(player: player, url: url, title: file.name) { showFullScreenPlayer = false }
                    .frame(minWidth: 760, minHeight: 500)
            }
        }
        #endif
    }

    private func configurePlaybackAudioSession() {
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .moviePlayback, options: [.allowAirPlay])
        try? session.setActive(true)
        #endif
    }

    private func ensureLocalVideoURL() async -> URL? {
        if let existing = localVideoURL, FileManager.default.fileExists(atPath: existing.path) { return existing }
        let cached = LunaAttachmentDownloader.localCacheURL(for: file)
        if FileManager.default.fileExists(atPath: cached.path) { localVideoURL = cached; return cached }
        guard !isDownloading else { return nil }
        isDownloading = true; errorMessage = nil; defer { isDownloading = false }
        do {
            let res = try await LunaAttachmentDownloader.fetchOriginalWithRangeResume(for: file, forceRedownload: false) { prog in Task { @MainActor in downloadProgress = prog } }
            downloadProgress = nil; localVideoURL = res.localURL; return res.localURL
        } catch { errorMessage = "视频下载中断，已保留进度，点重试继续"; return nil }
    }

    private func prepareAndPlay(autoPlay: Bool = true) async {
        guard let url = await ensureLocalVideoURL() else { return }
        configurePlaybackAudioSession()
        if player == nil { player = AVPlayer(url: url) }
        if autoPlay { player?.play() }
    }

    private func saveVideoToLibrary() async {
        guard !isSaving else { return }
        isSaving = true; saveToast = nil; errorMessage = nil; defer { isSaving = false }
        guard let url = await ensureLocalVideoURL() else { return }
        #if os(iOS)
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else { errorMessage = "未获得相册写入权限，请在系统设置中允许保存视频"; return }
        do {
            try await PHPhotoLibrary.shared().performChanges { PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: url) }
            LunaHaptics.success(); saveToast = "已保存到系统相册"
        } catch { errorMessage = "保存相册失败，可点击「分享」另存视频" }
        #else
        let panel = NSSavePanel(); panel.nameFieldStringValue = file.name.isEmpty ? "video.mp4" : file.name
        if panel.runModal() == .OK, let dest = panel.url {
            do {
                if FileManager.default.fileExists(atPath: dest.path) { try FileManager.default.removeItem(at: dest) }
                try FileManager.default.copyItem(at: url, to: dest); saveToast = "已保存到 \(dest.lastPathComponent)"
            } catch { errorMessage = "保存失败，请换一个目录再试" }
        }
        #endif
    }
}

private struct LunaFullScreenVideoSheet: View {
    let player: AVPlayer
    let url: URL
    let title: String
    let onDismiss: () -> Void

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()
                LunaNativeAVPlayerView(player: player, isFullScreen: true)
                    .ignoresSafeArea(edges: .bottom)
            }
            .navigationTitle(title.isEmpty ? "视频预览" : title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { ShareLink(item: url) { Label("分享", systemImage: "square.and.arrow.up") } }
                ToolbarItem(placement: .confirmationAction) { Button("完成") { onDismiss() } }
            }
            .onAppear {
                if player.timeControlStatus != .playing {
                    player.play()
                }
            }
        }
    }
}

#if os(iOS)
private struct LunaNativeAVPlayerView: UIViewControllerRepresentable {
    let player: AVPlayer?
    let isFullScreen: Bool

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let vc = AVPlayerViewController()
        vc.player = player
        vc.showsPlaybackControls = true
        vc.allowsPictureInPicturePlayback = true
        vc.canStartPictureInPictureAutomaticallyFromInline = true
        vc.entersFullScreenWhenPlaybackBegins = false
        vc.exitsFullScreenWhenPlaybackEnds = false
        vc.updatesNowPlayingInfoCenter = true
        vc.videoGravity = .resizeAspect
        return vc
    }

    func updateUIViewController(_ uiViewController: AVPlayerViewController, context: Context) {
        if uiViewController.player !== player {
            uiViewController.player = player
        }
    }
}
#elseif os(macOS)
private struct LunaNativeAVPlayerView: NSViewRepresentable {
    let player: AVPlayer?
    let isFullScreen: Bool

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.player = player
        view.controlsStyle = isFullScreen ? .floating : .inline
        view.allowsPictureInPicturePlayback = true
        view.showsFullScreenToggleButton = true
        view.showsSharingServiceButton = true
        return view
    }

    func updateNSView(_ nsView: AVPlayerView, context: Context) {
        if nsView.player !== player {
            nsView.player = player
        }
    }
}
#endif
