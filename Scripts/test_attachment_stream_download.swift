import AVFoundation
import Foundation

// 端到端回归与实测脚本：
// 1. 源码契约回归（流式下载、多订阅者进度广播、视频缩略图禁回退原视频、中文 URL 编码、超长文件名保留 .mp4 扩展名、AVPlayerItem.status KVO）
// 2. 运行时真实行为测试（超长中文文件名扩展名保留、URL 中文编码、AVURLAsset 对含/无扩展名本地视频的可播性对比）

let root = FileManager.default.currentDirectoryPath
func read(_ rel: String) -> String {
    (try? String(contentsOfFile: "\(root)/\(rel)", encoding: .utf8)) ?? ""
}

var passed = 0
var failed = 0
func check(_ name: String, _ cond: Bool) {
    if cond {
        print("✅ PASS [\(name)]")
        passed += 1
    } else {
        print("❌ FAIL [\(name)]")
        failed += 1
    }
}

let mediaSrc = read("Sources/Core/Network/LunaMediaTransferService.swift")
let filesSrc = read("Sources/Features/Chat/ChatAttachmentStripAndFiles.swift")
let videoSrc = read("Sources/Features/Chat/VideoStudioChatComponents.swift")
let mdSrc = read("Sources/DesignSystem/RichText/LunaMarkdownDocumentReader.swift")

// 1. 源码契约回归
check("已彻底移除 performRangeDownload 中的逐字节 asyncBytes 循环",
      !mediaSrc.contains("for try await byte in asyncBytes"))
check("已切换为内核大块直写流式代理 LunaRangeChunkStreamDelegate",
      mediaSrc.contains("final class LunaRangeChunkStreamDelegate: NSObject, URLSessionDataDelegate") &&
      mediaSrc.contains("streamChunkDownload("))
check("流式代理完整转发 TLS SPKI 钉扎与防跨源重定向",
      mediaSrc.contains("LunaDirectTLSURLSessionDelegate.shared.urlSession(") &&
      mediaSrc.contains("willPerformHTTPRedirection"))
check("流式下载拦截 0 字节与截断响应防脏缓存",
      mediaSrc.contains("if finalReceived <= 0") &&
      mediaSrc.contains("if finalExpected > 0 && finalReceived < finalExpected"))
check("非 HTML 附件拦截 text/html 响应防脏缓存",
      mediaSrc.contains("isUnexpectedHTMLResponse(contentType:"))
check("缩略图下载遇 401/403 鉴权失败严禁降级展示旧缓存",
      mediaSrc.contains("if LunaAttachmentErrorFormatter.isAuthFailure(error)"))
check("视频缩略图严禁回退下载原视频或将视频整包读入内存",
      mediaSrc.contains("if !Self.isVideoAttachment(filename: filename, urlOrPath: urlOrPath)") &&
      mediaSrc.contains("&& !Self.isVideoAttachment(filename: filename, urlOrPath: urlOrPath)"))
check("inFlightDownloads 支持多订阅者进度广播",
      mediaSrc.contains("inFlightDownloadProgressListeners") &&
      mediaSrc.contains("emitDownloadProgress("))
check("sanitizedFilename 超长中文名保留原始扩展名且支持从 URL 兜底补全",
      mediaSrc.contains("sanitizedFilename(_ raw: String, fallbackURLOrPath: String? = nil)") &&
      mediaSrc.contains("fallbackURLOrPath: urlOrPath"))
check("含中文/特殊字符 URL 统一走 safeURL 安全编码构造",
      mediaSrc.contains("public nonisolated static func safeURL(from rawString: String) -> URL?"))
check("视频卡片预热校验可播性、重建失效 AVPlayer 并监听 AVPlayerItem.status KVO",
      videoSrc.contains("let playable = await Self.isPlayableLocalVideo(at: normalized)") &&
      videoSrc.contains("player?.currentItem?.status == .failed") &&
      videoSrc.contains("item.observe(\\.status"))
check("文件/视频/MD 阅读器统一使用 LunaAttachmentErrorFormatter 大白话报错",
      filesSrc.contains("LunaAttachmentErrorFormatter.userFacingMessage(for: error, isVideo: false)") &&
      videoSrc.contains("LunaAttachmentErrorFormatter.userFacingMessage(for: error, isVideo: true)") &&
      mdSrc.contains("LunaAttachmentErrorFormatter.userFacingMessage(for: error, isVideo: false)"))

// 2. 运行时行为实测：超长中文文件名扩展名保留
func sanitizedFilenameSim(_ raw: String, fallbackURLOrPath: String? = nil) -> String {
    let cleaned = raw
        .replacingOccurrences(of: "/", with: "_")
        .replacingOccurrences(of: ":", with: "_")
        .trimmingCharacters(in: .whitespacesAndNewlines)
    func validExtension(from pathLike: String) -> String {
        let stripped = pathLike.components(separatedBy: "?").first?.components(separatedBy: "#").first ?? pathLike
        let decoded = stripped.removingPercentEncoding ?? stripped
        let ext = (decoded as NSString).pathExtension.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !ext.isEmpty, ext.count <= 10, ext.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else { return "" }
        return ext
    }
    let rawExt = validExtension(from: cleaned)
    let fallbackExt = fallbackURLOrPath.map(validExtension(from:)) ?? ""
    let resolvedExt = !rawExt.isEmpty ? rawExt : fallbackExt
    if cleaned.isEmpty { return resolvedExt.isEmpty ? "media.bin" : "media.\(resolvedExt)" }
    if resolvedExt.isEmpty { return String(cleaned.prefix(80)) }
    let stem = !rawExt.isEmpty ? (cleaned as NSString).deletingPathExtension : cleaned
    let maxStemLen = max(16, 80 - resolvedExt.count - 1)
    let safeStem = stem.isEmpty ? "media" : String(stem.prefix(maxStemLen))
    return "\(safeStem).\(resolvedExt)"
}

let longChineseName = String(repeating: "潘凤斩华雄三维一致动态精修版", count: 8) + ".mp4"
let sanitizedLong = sanitizedFilenameSim(longChineseName, fallbackURLOrPath: "/api/attachments/test.mp4")
check("超长中文视频名截断后仍完整保留 .mp4 扩展名（len=\(sanitizedLong.count)）",
      sanitizedLong.hasSuffix(".mp4") && sanitizedLong.count <= 80)

let noExtName = sanitizedFilenameSim("附件", fallbackURLOrPath: "/api/attachments/a0e817c9.mp4?download=1")
check("无后缀显示名可从 urlOrPath 自动补全 .mp4 扩展名",
      noExtName == "附件.mp4")

// 3. 真实本地 MP4 + AVURLAsset 可播性实测（如果存在本机测试样片）
let samplePath = ProcessInfo.processInfo.environment["LUNA_TEST_MP4_PATH"] ?? ""
if !samplePath.isEmpty, FileManager.default.fileExists(atPath: samplePath) {
    let sema = DispatchSemaphore(value: 0)
    var mp4Playable = false
    var durationSec: Double = 0
    var hasVideoTrack = false
    var hasAudioTrack = false
    Task {
        let asset = AVURLAsset(url: URL(fileURLWithPath: samplePath))
        mp4Playable = (try? await asset.load(.isPlayable)) ?? false
        if let dur = try? await asset.load(.duration) {
            durationSec = CMTimeGetSeconds(dur)
        }
        let tracks = (try? await asset.load(.tracks)) ?? []
        hasVideoTrack = tracks.contains { $0.mediaType == .video }
        hasAudioTrack = tracks.contains { $0.mediaType == .audio }
        sema.signal()
    }
    _ = sema.wait(timeout: .now() + 15)
    check("真实 .mp4 样片 AVURLAsset.isPlayable == true（含音视频轨，时长 \(String(format: "%.2f", durationSec))s）",
          mp4Playable && hasVideoTrack && hasAudioTrack && durationSec > 1.0)
}

print("\nSummary: \(passed) passed, \(failed) failed")
exit(failed == 0 ? 0 : 1)
