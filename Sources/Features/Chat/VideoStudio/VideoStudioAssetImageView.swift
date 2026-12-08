import PhotosUI
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif
#if canImport(AppKit)
import AppKit
#endif


// MARK: - 4. 鉴权媒体加载视图（报错说人话 + 原位一键重试）

private enum LunaVideoCanvasImageCache {
    static let shared = LunaChatImageMemoryCache.shared
}

struct LunaVideoAssetImageView: View {
    let projectId: String
    let assetRef: String
    var aspectRatio: CGFloat = 9.0 / 16.0
    var cornerRadius: CGFloat = 12
    var highResolution: Bool = false
    var allowsRetryButton: Bool = true
    var refreshNonce: Int = 0

    @State private var image: UIImage? = nil
    @State private var loadedCacheKey: String? = nil
    @State private var isLoading = false
    @State private var loadFailed = false
    @State private var reloadToken = 0

    private static func makeCacheKey(projectId: String, assetRef: String, highResolution: Bool) -> String {
        let resolved = LunaVideoProjectStore.shared.resolvedAssetURL(projectId: projectId, rawRef: assetRef)?.absoluteString ?? assetRef
        return "\(projectId)|\(resolved)|\(highResolution ? "hd" : "thumb")"
    }

    private var cacheKey: String { Self.makeCacheKey(projectId: projectId, assetRef: assetRef, highResolution: highResolution) }

    init(
        projectId: String,
        assetRef: String,
        aspectRatio: CGFloat = 9.0 / 16.0,
        cornerRadius: CGFloat = 12,
        highResolution: Bool = false,
        allowsRetryButton: Bool = true,
        refreshNonce: Int = 0
    ) {
        self.projectId = projectId
        self.assetRef = assetRef
        self.aspectRatio = aspectRatio
        self.cornerRadius = cornerRadius
        self.highResolution = highResolution
        self.allowsRetryButton = allowsRetryButton
        self.refreshNonce = refreshNonce
        let key = Self.makeCacheKey(projectId: projectId, assetRef: assetRef, highResolution: highResolution)
        let hit = refreshNonce == 0 ? LunaVideoCanvasImageCache.shared.image(for: key) : nil
        self._image = State(initialValue: hit)
        self._loadedCacheKey = State(initialValue: hit != nil ? key : nil)
        self._isLoading = State(initialValue: hit == nil)
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        Color.clear
            .aspectRatio(aspectRatio, contentMode: .fit)
            .overlay {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .transition(.opacity)
                } else if loadFailed {
                    shape
                        .fill(LunaColors.surfaceRecessed)
                        .overlay {
                            VStack(spacing: 8) {
                                Image(systemName: "photo.badge.exclamationmark")
                                    .font(.title3)
                                    .foregroundStyle(LunaColors.secondaryText)
                                Text("这张画面暂时没刷出来")
                                    .font(.caption2)
                                    .foregroundStyle(LunaColors.secondaryText)
                                    .multilineTextAlignment(.center)
                                if allowsRetryButton {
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
                            }
                            .padding(8)
                        }
                } else {
                    LunaImageSkeletonPlaceholder(caption: "加载画面…", cornerRadius: cornerRadius)
                }
            }
            .clipped()
            .clipShape(shape)
            .contentShape(shape)
            .overlay(shape.strokeBorder(LunaColors.separator, lineWidth: 0.6))
            .task(id: "\(cacheKey)#\(refreshNonce)#\(reloadToken)") {
                await loadImage(forceRefresh: reloadToken > 0 || refreshNonce > 0)
            }
    }

    private func loadImage(forceRefresh: Bool) async {
        let key = cacheKey
        if loadedCacheKey != key {
            if !forceRefresh, let hit = LunaVideoCanvasImageCache.shared.image(for: key) {
                image = hit
                loadedCacheKey = key
                loadFailed = false
                isLoading = false
                return
            }
            // URL 版本戳 (?v=...) 变化时立即清掉旧图引用，防止加载期间继续展示过期预览图
            image = nil
            loadedCacheKey = nil
        } else if !forceRefresh, image != nil {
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
            guard !Task.isCancelled else { return }
            guard let decoded else {
                loadFailed = true
                return
            }
            LunaVideoCanvasImageCache.shared.set(decoded, for: key)
            withAnimation(.easeInOut(duration: 0.16)) {
                image = decoded
                loadedCacheKey = key
            }
        } catch {
            if !Task.isCancelled {
                loadFailed = true
            }
        }
    }
}

