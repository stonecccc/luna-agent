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

// MARK: - 1. 视频工坊制作模式与偏好存储（静默透传，绝不拼接明文咒语）

enum LunaVideoExecutionMode: String, CaseIterable, Identifiable, Codable, Equatable {
    case semiAuto = "semi_auto", fullAuto = "full_auto"
    var id: String { rawValue }
    var shortTitle: String { self == .semiAuto ? "半自动" : "全自动" }
    var symbolName: String { self == .semiAuto ? "hand.raised.fill" : "bolt.fill" }
    var shortDescription: String { self == .semiAuto ? "每到关键关卡停下来等你把关，满意再继续" : "全程自动推进，直接交付成片" }
}

@MainActor
@Observable
final class LunaVideoStudioModeStore {
    static let shared = LunaVideoStudioModeStore()
    // 保持原有 UserDefaults 键名不变，确保老用户升级无损兼容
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
        executionModes[botId] = mode.rawValue
        UserDefaults.standard.set(executionModes, forKey: executionModeKey)
    }
}

// MARK: - 2. 创作设定选项（折叠进片子设定菜单，经 clientContext 静默透传）

enum LunaVideoStyleOption: String, CaseIterable, Identifiable, Codable, Equatable {
    case liveCinema = "真人电影", guofengFantasy = "国风玄幻", animatedExplainer = "动画讲解", liveFootageEdit = "实拍剪辑"
    var id: String { rawValue }
}

enum LunaVideoAspectOption: String, CaseIterable, Identifiable, Codable, Equatable {
    case portrait9x16 = "9:16 竖屏", landscape16x9 = "16:9 横屏"
    var id: String { rawValue }
    var apiValue: String { self == .portrait9x16 ? "9:16" : "16:9" }
}

enum LunaVideoDurationOption: String, CaseIterable, Identifiable, Codable, Equatable {
    case sec30 = "30秒", min1 = "1分钟", min3 = "3分钟", min5 = "5分钟"
    var id: String { rawValue }
}

struct LunaVideoCreativeParams: Equatable {
    var style: LunaVideoStyleOption? = nil
    var aspect: LunaVideoAspectOption? = .portrait9x16
    var duration: LunaVideoDurationOption? = nil

    /// 生成静默透传给后端的 videoPreferences 字典，不再往聊天正文拼接任何咒语
    func silentPreferencesDictionary(executionMode: LunaVideoExecutionMode) -> [String: Any] {
        var prefs: [String: Any] = ["executionMode": executionMode.rawValue]
        if let style { prefs["style"] = style.rawValue }
        if let aspect { prefs["aspect"] = aspect.apiValue }
        if let duration { prefs["duration"] = duration.rawValue }
        return prefs
    }
}

struct LunaVideoExecutionModeToggle: View {
    @Binding var mode: LunaVideoExecutionMode
    var compact = true
    var body: some View {
        HStack(spacing: 2) {
            ForEach(LunaVideoExecutionMode.allCases) { item in
                let active = mode == item
                Button {
                    guard mode != item else { return }
                    LunaHaptics.selection()
                    withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) { mode = item }
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: item.symbolName).font(compact ? .caption2.weight(.semibold) : .caption.weight(.semibold))
                        Text(item.shortTitle).font((compact ? Font.caption2 : Font.caption).weight(active ? .semibold : .medium))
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

// MARK: - 3. 会话内嵌视频播放器卡片（含内存封面缓存，滚动零重复解码）

private final class LunaVideoThumbMetaCache {
    static let shared = LunaVideoThumbMetaCache()
    final class Entry: NSObject { let image: UIImage?; let durationText: String?; init(image: UIImage?, durationText: String?) { self.image = image; self.durationText = durationText } }
    private let cache: NSCache<NSString, Entry> = { let c = NSCache<NSString, Entry>(); c.countLimit = 24; c.totalCostLimit = 8 * 1024 * 1024; LunaCacheRegistry.shared.register(id: "video.thumbMeta", cache: c); return c }()
    func get(_ key: String) -> Entry? { cache.object(forKey: key as NSString) }
    func set(_ entry: Entry, for key: String) {
        let cost = entry.image?.cgImage.map { max(1, $0.bytesPerRow * $0.height) } ?? 1024
        cache.setObject(entry, forKey: key as NSString, cost: cost)
    }
}

struct LunaInlineVideoPlayerCard: View {
    let file: LunaChatAttachmentItem; let thumbnail: UIImage?
    @State private var localVideoURL: URL? = nil; @State private var localThumbnail: UIImage? = nil; @State private var localDurationText: String? = nil
    @State private var player: AVPlayer? = nil; @State private var playerAssetURL: URL? = nil; @State private var isDownloading = false; @State private var downloadProgress: LunaMediaDownloadProgress? = nil
    @State private var errorMessage: String? = nil; @State private var saveToast: String? = nil; @State private var isSaving = false; @State private var showFullScreenPlayer = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let player, localVideoURL != nil {
                #if os(iOS)
                LunaInlineVideoPlaybackStage(
                    player: showFullScreenPlayer ? nil : player,
                    onTapFullScreen: {
                        configurePlaybackAudioSession()
                        showFullScreenPlayer = true
                    },
                    onPlaybackFailed: {
                        self.player?.pause()
                        self.player = nil
                        self.playerAssetURL = nil
                        errorMessage = "这个视频暂时播不出来，点右侧重新下载再试"
                    }
                )
                .frame(maxWidth: 300).frame(height: LunaChatFileCardStabilityPolicy.videoCardFixedHeight)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(LunaColors.separator.opacity(0.6), lineWidth: 0.6))
                #else
                LunaNativeAVPlayerView(
                    player: showFullScreenPlayer ? nil : player,
                    isFullScreen: false,
                    onPlaybackFailed: {
                        self.player?.pause()
                        self.player = nil
                        self.playerAssetURL = nil
                        errorMessage = "这个视频暂时播不出来，点下方重新下载再试"
                    }
                )
                    .frame(maxWidth: 300).frame(height: LunaChatFileCardStabilityPolicy.videoCardFixedHeight)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(LunaColors.separator.opacity(0.6), lineWidth: 0.6))
                #endif
            } else {
                Button { Task { await prepareAndPlay() } } label: {
                    ZStack {
                        if let thumb = thumbnail ?? localThumbnail { Image(uiImage: thumb).resizable().scaledToFill().frame(maxWidth: 300).frame(height: LunaChatFileCardStabilityPolicy.videoCardFixedHeight).clipped() }
                        else { RoundedRectangle(cornerRadius: 14, style: .continuous).fill(LunaColors.surfaceRecessed).frame(maxWidth: 300).frame(height: LunaChatFileCardStabilityPolicy.videoCardFixedHeight) }
                        Color.black.opacity(0.28)
                        VStack(spacing: 8) {
                            ZStack {
                                Circle().fill(.ultraThinMaterial).frame(width: 52, height: 52)
                                if isDownloading { ProgressView().tint(.white) }
                                else { Image(systemName: "play.fill").font(.title3.weight(.semibold)).foregroundStyle(.white).offset(x: 2) }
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
                                Label(localDurationText ?? "视频", systemImage: "film.fill").font(.caption2.weight(.semibold).monospacedDigit()).foregroundStyle(.white)
                                    .padding(.horizontal, 8).padding(.vertical, 4).background(Color.black.opacity(0.58), in: Capsule())
                                Spacer()
                                if let size = file.sizeBytes, size > 0 {
                                    Text(LunaAttachmentFormatters.byteSize(size)).font(.caption2.weight(.medium).monospacedDigit()).foregroundStyle(.white)
                                        .padding(.horizontal, 8).padding(.vertical, 4).background(Color.black.opacity(0.58), in: Capsule())
                                }
                            }.padding(10)
                            Spacer()
                        }
                    }
                    .frame(maxWidth: 300).frame(height: LunaChatFileCardStabilityPolicy.videoCardFixedHeight).clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(LunaColors.separator.opacity(0.6), lineWidth: 0.6))
                }.buttonStyle(.plain)
            }

            HStack(spacing: 8) {
                Button { Task { await saveVideoToLibrary() } } label: {
                    HStack(spacing: 4) {
                        if isSaving { ProgressView().controlSize(.mini) } else { Image(systemName: "square.and.arrow.down").font(.caption.weight(.semibold)) }
                        #if os(iOS)
                        Text("存相册").font(.caption.weight(.semibold))
                        #else
                        Text("保存视频").font(.caption.weight(.semibold))
                        #endif
                    }.foregroundStyle(LunaColors.accent).padding(.horizontal, 10).padding(.vertical, 6).background(LunaColors.accentSoft, in: Capsule())
                }.buttonStyle(LunaTactileButtonStyle(scale: 0.95)).disabled(isSaving || isDownloading)
                if let readyURL = localVideoURL {
                    ShareLink(item: readyURL) {
                        Label("分享", systemImage: "square.and.arrow.up").font(.caption.weight(.medium))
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
                    #if os(iOS)
                    Label("横屏全屏", systemImage: "rectangle.landscape.rotate").font(.caption.weight(.semibold))
                        .foregroundStyle(LunaColors.primaryText).padding(.horizontal, 10).padding(.vertical, 6).background(LunaColors.surfaceElevated, in: Capsule())
                    #else
                    Label("全屏", systemImage: "arrow.up.left.and.arrow.down.right").font(.caption.weight(.medium))
                        .foregroundStyle(LunaColors.primaryText).padding(.horizontal, 10).padding(.vertical, 6).background(LunaColors.surfaceElevated, in: Capsule())
                    #endif
                }.buttonStyle(LunaTactileButtonStyle(scale: 0.95)).disabled(isDownloading)
                #if os(iOS)
                .accessibilityLabel("横屏全屏播放")
                #endif
            }
            .frame(height: 30)

            if let toast = saveToast { Text(toast).font(.caption2.weight(.medium)).foregroundStyle(LunaColors.success).padding(.horizontal, 4) }
            if let err = errorMessage {
                HStack(spacing: 8) {
                    Text(err).font(.caption2).foregroundStyle(LunaColors.danger)
                    Button("重新下载") { Task { await prepareAndPlay(autoPlay: true, forceRedownload: true) } }.font(.caption2.weight(.semibold)).foregroundStyle(LunaColors.accent).buttonStyle(.plain)
                }.padding(.horizontal, 4)
            }
        }
        .task(id: file.stableIdentity) {
            let cached = LunaAttachmentDownloader.localCacheURL(for: file)
            let exists = await Task.detached(priority: .utility) {
                FileManager.default.fileExists(atPath: cached.path)
            }.value
            guard !Task.isCancelled, exists else { return }
            let normalized = Self.ensurePlayableExtensionURL(for: cached)
            let playable = await Self.isPlayableLocalVideo(at: normalized)
            guard !Task.isCancelled else { return }
            if !playable {
                try? FileManager.default.removeItem(at: cached)
                if normalized != cached { try? FileManager.default.removeItem(at: normalized) }
                return
            }
            if localVideoURL != normalized { localVideoURL = normalized }
            if thumbnail == nil && localThumbnail == nil {
                if let hit = LunaVideoThumbMetaCache.shared.get(normalized.path) {
                    localThumbnail = hit.image; localDurationText = hit.durationText
                } else {
                    let meta = await LunaVideoThumbnailExtractor.extract(from: normalized, maxDimension: 480)
                    guard !Task.isCancelled else { return }
                    let durText = meta.durationSeconds.flatMap { $0 > 0 ? LunaAttachmentFormatters.formatDuration($0) : nil }
                    LunaVideoThumbMetaCache.shared.set(.init(image: meta.thumbnail, durationText: durText), for: normalized.path)
                    localThumbnail = meta.thumbnail; localDurationText = durText
                }
            }
        }
        .onDisappear { if !showFullScreenPlayer { player?.pause() } }
        #if os(iOS)
        .fullScreenCover(isPresented: $showFullScreenPlayer) {
            if let url = localVideoURL, let player {
                LunaFullScreenVideoSheet(player: player, url: url, title: file.name, startInLandscape: true) { showFullScreenPlayer = false }
            }
        }
        #else
        .sheet(isPresented: $showFullScreenPlayer) {
            if let url = localVideoURL, let player {
                LunaFullScreenVideoSheet(player: player, url: url, title: file.name, startInLandscape: false) { showFullScreenPlayer = false }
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

    private static let playableVideoExtensions: Set<String> = ["mp4", "mov", "m4v", "webm", "3gp"]

    private static func ensurePlayableExtensionURL(for rawURL: URL) -> URL {
        let ext = rawURL.pathExtension.lowercased()
        if playableVideoExtensions.contains(ext) { return rawURL }
        let mp4URL = rawURL.appendingPathExtension("mp4")
        let fm = FileManager.default
        if fm.fileExists(atPath: mp4URL.path) {
            let rawSize = (try? fm.attributesOfItem(atPath: rawURL.path)[.size] as? NSNumber)?.int64Value ?? -1
            let mp4Size = (try? fm.attributesOfItem(atPath: mp4URL.path)[.size] as? NSNumber)?.int64Value ?? -2
            if rawSize > 0 && rawSize == mp4Size {
                return mp4URL
            }
            try? fm.removeItem(at: mp4URL)
        }
        if (try? fm.linkItem(at: rawURL, to: mp4URL)) != nil {
            return mp4URL
        }
        if (try? fm.copyItem(at: rawURL, to: mp4URL)) != nil {
            return mp4URL
        }
        return rawURL
    }

    private static func isPlayableLocalVideo(at url: URL) async -> Bool {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = attrs[.size] as? NSNumber, size.int64Value > 256 else {
            return false
        }
        let asset = AVURLAsset(url: url)
        return (try? await asset.load(.isPlayable)) == true
    }

    private func ensureLocalVideoURL(forceRedownload: Bool = false) async -> URL? {
        if !forceRedownload, let existing = localVideoURL, FileManager.default.fileExists(atPath: existing.path) {
            let normalized = Self.ensurePlayableExtensionURL(for: existing)
            if await Self.isPlayableLocalVideo(at: normalized) {
                localVideoURL = normalized
                return normalized
            }
            try? FileManager.default.removeItem(at: existing)
            if normalized != existing { try? FileManager.default.removeItem(at: normalized) }
            localVideoURL = nil
        }
        let cached = LunaAttachmentDownloader.localCacheURL(for: file)
        if !forceRedownload, FileManager.default.fileExists(atPath: cached.path) {
            let normalized = Self.ensurePlayableExtensionURL(for: cached)
            if await Self.isPlayableLocalVideo(at: normalized) {
                localVideoURL = normalized
                return normalized
            }
            try? FileManager.default.removeItem(at: cached)
            if normalized != cached { try? FileManager.default.removeItem(at: normalized) }
        }
        guard !isDownloading else { return nil }
        isDownloading = true; errorMessage = nil; defer { isDownloading = false }
        do {
            let res = try await LunaAttachmentDownloader.fetchOriginalWithRangeResume(for: file, forceRedownload: forceRedownload) { prog in Task { @MainActor in downloadProgress = prog } }
            downloadProgress = nil
            let normalized = Self.ensurePlayableExtensionURL(for: res.localURL)
            if await Self.isPlayableLocalVideo(at: normalized) {
                localVideoURL = normalized
                return normalized
            }
            // 若首次命中坏缓存则强制清缓存重下一次
            if !forceRedownload {
                try? FileManager.default.removeItem(at: res.localURL)
                if normalized != res.localURL { try? FileManager.default.removeItem(at: normalized) }
                let retryRes = try await LunaAttachmentDownloader.fetchOriginalWithRangeResume(for: file, forceRedownload: true) { prog in Task { @MainActor in downloadProgress = prog } }
                downloadProgress = nil
                let retryNormalized = Self.ensurePlayableExtensionURL(for: retryRes.localURL)
                if await Self.isPlayableLocalVideo(at: retryNormalized) {
                    localVideoURL = retryNormalized
                    return retryNormalized
                }
            }
            errorMessage = "这个视频文件暂时无法解码，点重新下载再试"
            return nil
        } catch {
            downloadProgress = nil
            errorMessage = LunaAttachmentErrorFormatter.userFacingMessage(for: error, isVideo: true)
            return nil
        }
    }

    private func prepareAndPlay(autoPlay: Bool = true, forceRedownload: Bool = false) async {
        if forceRedownload {
            player?.pause()
            player = nil
            playerAssetURL = nil
            localVideoURL = nil
        }
        guard let url = await ensureLocalVideoURL(forceRedownload: forceRedownload) else { return }
        configurePlaybackAudioSession()
        let needsRebuild = player == nil || playerAssetURL != url || player?.currentItem?.status == .failed
        if needsRebuild {
            player?.pause()
            let item = AVPlayerItem(asset: AVURLAsset(url: url))
            player = AVPlayer(playerItem: item)
            playerAssetURL = url
        }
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
    var startInLandscape: Bool = true
    let onDismiss: () -> Void

    #if os(iOS)
    private var orientationManager = LunaOrientationManager.shared
    #endif

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()
                LunaNativeAVPlayerView(player: player, isFullScreen: true)
                    .ignoresSafeArea(edges: .bottom)
            }
            .navigationTitle(title.isEmpty ? "视频预览" : title)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                #if os(iOS)
                ToolbarItem(placement: .topBarLeading) { ShareLink(item: url) { Label("分享", systemImage: "square.and.arrow.up") } }
                #else
                ToolbarItem(placement: .automatic) { ShareLink(item: url) { Label("分享", systemImage: "square.and.arrow.up") } }
                #endif
                #if os(iOS)
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        LunaHaptics.selection()
                        orientationManager.toggleLandscape()
                    } label: {
                        Label(
                            orientationManager.isLandscape ? "竖屏" : "横屏",
                            systemImage: orientationManager.isLandscape ? "rectangle.portrait.rotate" : "rectangle.landscape.rotate"
                        )
                        .labelStyle(.titleAndIcon)
                    }
                    .accessibilityLabel(orientationManager.isLandscape ? "切换为竖屏播放" : "切换为横屏全屏播放")
                }
                #endif
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") {
                        #if os(iOS)
                        orientationManager.restorePortraitAndUnlock()
                        #endif
                        onDismiss()
                    }
                }
            }
            .preferredColorScheme(.dark)
            .onAppear {
                #if os(iOS)
                orientationManager.syncCurrentOrientation()
                if startInLandscape {
                    orientationManager.setLandscape(true)
                }
                #endif
                if player.timeControlStatus != .playing {
                    player.play()
                }
            }
            #if os(iOS)
            .task {
                guard startInLandscape else { return }
                try? await Task.sleep(for: .milliseconds(260))
                guard !Task.isCancelled, orientationManager.isLandscape else { return }
                orientationManager.setLandscape(true)
            }
            .onDisappear {
                orientationManager.restorePortraitAndUnlock()
            }
            #endif
        }
    }
}

#if os(iOS)
/// 纯 UIViewRepresentable + AVPlayerLayer 承载内联视频播放：
/// 彻底规避 UIHostingConfiguration（UICollectionViewCell）内嵌 UIViewControllerRepresentable 触发系统黄底红禁止符的限制。
private final class LunaPlayerLayerHostUIView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer? { layer as? AVPlayerLayer }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        playerLayer?.videoGravity = .resizeAspect
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

private struct LunaInlineAVPlayerLayerView: UIViewRepresentable {
    let player: AVPlayer?

    func makeUIView(context: Context) -> LunaPlayerLayerHostUIView {
        let view = LunaPlayerLayerHostUIView()
        view.playerLayer?.player = player
        return view
    }

    func updateUIView(_ uiView: LunaPlayerLayerHostUIView, context: Context) {
        if uiView.playerLayer?.player !== player {
            uiView.playerLayer?.player = player
        }
    }
}

/// 独立引用型 AVPlayer 观察控制器：所有 KVO / Notification / timeObserver 均弱引用回调并在 deinit 强制解绑，杜绝 UICollectionViewCell 复用悬空崩溃。
@MainActor
@Observable
private final class LunaInlinePlayerObserverController {
    var isPlaying = false
    var isMuted = false
    var currentSeconds: Double = 0
    var durationSeconds: Double = 0
    var isScrubbing = false

    @ObservationIgnored private var timeObserver: Any? = nil
    @ObservationIgnored private weak var observedPlayer: AVPlayer? = nil
    @ObservationIgnored private var itemStatusObservation: NSKeyValueObservation? = nil
    @ObservationIgnored private var timeControlObservation: NSKeyValueObservation? = nil
    @ObservationIgnored private var failedToPlayObserver: NSObjectProtocol? = nil
    @ObservationIgnored private var onPlaybackFailed: (() -> Void)? = nil

    deinit {
        itemStatusObservation?.invalidate()
        timeControlObservation?.invalidate()
        if let obs = failedToPlayObserver {
            NotificationCenter.default.removeObserver(obs)
        }
        if let obs = timeObserver, let p = observedPlayer {
            p.removeTimeObserver(obs)
        }
    }

    func attach(to target: AVPlayer?, onPlaybackFailed: @escaping () -> Void) {
        if observedPlayer === target && target != nil {
            self.onPlaybackFailed = onPlaybackFailed
            return
        }
        detach()
        self.onPlaybackFailed = onPlaybackFailed
        guard let target else { return }
        observedPlayer = target
        isMuted = target.isMuted
        isPlaying = target.timeControlStatus == .playing
        currentSeconds = 0
        durationSeconds = 0

        if let item = target.currentItem {
            if item.status == .failed {
                onPlaybackFailed()
                return
            }
            itemStatusObservation = item.observe(\.status, options: [.initial, .new]) { [weak self] observedItem, _ in
                if observedItem.status == .failed {
                    Task { @MainActor [weak self] in
                        self?.onPlaybackFailed?()
                    }
                }
            }
            failedToPlayObserver = NotificationCenter.default.addObserver(
                forName: .AVPlayerItemFailedToPlayToEndTime,
                object: item,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.onPlaybackFailed?()
                }
            }
        }
        timeControlObservation = target.observe(\.timeControlStatus, options: [.initial, .new]) { [weak self] observedPlayer, _ in
            let playingNow = observedPlayer.timeControlStatus == .playing
            Task { @MainActor [weak self] in
                guard let self, self.observedPlayer === observedPlayer else { return }
                self.isPlaying = playingNow
            }
        }
        let interval = CMTime(seconds: 0.25, preferredTimescale: 600)
        timeObserver = target.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self, weak target] time in
            Task { @MainActor [weak self, weak target] in
                guard let self, let target, self.observedPlayer === target,
                      let item = target.currentItem else { return }
                if item.status == .failed {
                    self.onPlaybackFailed?()
                    return
                }
                let dur = CMTimeGetSeconds(item.duration)
                if dur.isFinite && dur > 0 {
                    self.durationSeconds = dur
                }
                let sec = CMTimeGetSeconds(time)
                if !self.isScrubbing && sec.isFinite && sec >= 0 {
                    self.currentSeconds = sec
                }
                self.isPlaying = target.timeControlStatus == .playing
            }
        }
    }

    func detach() {
        itemStatusObservation?.invalidate()
        itemStatusObservation = nil
        timeControlObservation?.invalidate()
        timeControlObservation = nil
        if let obs = failedToPlayObserver {
            NotificationCenter.default.removeObserver(obs)
            failedToPlayObserver = nil
        }
        if let obs = timeObserver, let p = observedPlayer {
            p.removeTimeObserver(obs)
        }
        timeObserver = nil
        observedPlayer = nil
        onPlaybackFailed = nil
    }
}

private struct LunaInlineVideoPlaybackStage: View {
    let player: AVPlayer?
    let onTapFullScreen: () -> Void
    let onPlaybackFailed: () -> Void

    @State private var observer = LunaInlinePlayerObserverController()
    @State private var showControls = true

    var body: some View {
        ZStack {
            LunaInlineAVPlayerLayerView(player: player)
                .contentShape(Rectangle())
                .onTapGesture {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        showControls.toggle()
                    }
                }

            if showControls || !observer.isPlaying {
                VStack(spacing: 0) {
                    HStack {
                        Spacer()
                        Button {
                            guard let player else { return }
                            LunaHaptics.selection()
                            observer.isMuted.toggle()
                            player.isMuted = observer.isMuted
                        } label: {
                            Image(systemName: observer.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.white)
                                .frame(width: 28, height: 28)
                                .background(Color.black.opacity(0.55), in: Circle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(observer.isMuted ? "取消静音" : "静音")
                    }
                    .padding(8)

                    Spacer()

                    Button {
                        togglePlayPause()
                    } label: {
                        Image(systemName: observer.isPlaying ? "pause.fill" : "play.fill")
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(.white)
                            .offset(x: observer.isPlaying ? 0 : 1.5)
                            .frame(width: 44, height: 44)
                            .background(Color.black.opacity(0.55), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(observer.isPlaying ? "暂停视频" : "播放视频")

                    Spacer()

                    HStack(spacing: 6) {
                        Text(LunaAttachmentFormatters.formatDuration(observer.currentSeconds))
                            .font(.caption2.weight(.semibold).monospacedDigit())
                            .foregroundStyle(.white)
                        Slider(
                            value: Binding(
                                get: { observer.durationSeconds > 0 ? min(max(observer.currentSeconds, 0), observer.durationSeconds) : 0 },
                                set: { newVal in
                                    observer.currentSeconds = newVal
                                    seek(to: newVal)
                                }
                            ),
                            in: 0...max(observer.durationSeconds, 1),
                            onEditingChanged: { editing in
                                observer.isScrubbing = editing
                            }
                        )
                        .tint(.white)
                        Text(LunaAttachmentFormatters.formatDuration(observer.durationSeconds))
                            .font(.caption2.weight(.medium).monospacedDigit())
                            .foregroundStyle(.white.opacity(0.85))
                        Button {
                            LunaHaptics.selection()
                            onTapFullScreen()
                        } label: {
                            Image(systemName: "arrow.up.left.and.arrow.down.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.white)
                                .frame(width: 24, height: 24)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("全屏播放")
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(
                        LinearGradient(
                            colors: [.clear, Color.black.opacity(0.72)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                }
            }
        }
        .onAppear { observer.attach(to: player, onPlaybackFailed: onPlaybackFailed) }
        .onChange(of: player.map(ObjectIdentifier.init)) { _, _ in
            observer.attach(to: player, onPlaybackFailed: onPlaybackFailed)
        }
        .onDisappear { observer.detach() }
    }

    private func togglePlayPause() {
        guard let player else { return }
        LunaHaptics.light()
        if player.timeControlStatus == .playing {
            player.pause()
            observer.isPlaying = false
        } else {
            if observer.durationSeconds > 0 && observer.currentSeconds >= observer.durationSeconds - 0.15 {
                player.seek(to: .zero)
                observer.currentSeconds = 0
            }
            player.play()
            observer.isPlaying = true
        }
    }

    private func seek(to seconds: Double) {
        guard let player else { return }
        let target = CMTime(seconds: seconds, preferredTimescale: 600)
        player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
    }
}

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
    var onPlaybackFailed: (() -> Void)? = nil

    final class Coordinator {
        var statusObservation: NSKeyValueObservation?
        var failedObserver: NSObjectProtocol?
        weak var observedItem: AVPlayerItem?
        var onPlaybackFailed: (() -> Void)?

        func bind(player: AVPlayer?) {
            let item = player?.currentItem
            if observedItem === item { return }
            clear()
            guard let item else { return }
            observedItem = item
            if item.status == .failed {
                let cb = onPlaybackFailed
                Task { @MainActor in cb?() }
                return
            }
            statusObservation = item.observe(\.status, options: [.initial, .new]) { [weak self] observed, _ in
                if observed.status == .failed {
                    Task { @MainActor [weak self] in self?.onPlaybackFailed?() }
                }
            }
            failedObserver = NotificationCenter.default.addObserver(
                forName: .AVPlayerItemFailedToPlayToEndTime,
                object: item,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in self?.onPlaybackFailed?() }
            }
        }

        func clear() {
            statusObservation?.invalidate()
            statusObservation = nil
            if let obs = failedObserver {
                NotificationCenter.default.removeObserver(obs)
                failedObserver = nil
            }
            observedItem = nil
        }

        deinit { clear() }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.player = player
        view.controlsStyle = isFullScreen ? .floating : .inline
        view.allowsPictureInPicturePlayback = true
        view.showsFullScreenToggleButton = true
        view.showsSharingServiceButton = true
        context.coordinator.onPlaybackFailed = onPlaybackFailed
        context.coordinator.bind(player: player)
        return view
    }

    func updateNSView(_ nsView: AVPlayerView, context: Context) {
        if nsView.player !== player {
            nsView.player = player
        }
        context.coordinator.onPlaybackFailed = onPlaybackFailed
        context.coordinator.bind(player: player)
    }
}
#endif
