import Foundation

// 轻量无侵入回归验收：验证客户端附件流式下载、HTML 脏缓存拦截与 401/403/404/截断大白话错误分流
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

check("已彻底移除 performRangeDownload 中的逐字节 asyncBytes 循环",
      !mediaSrc.contains("for try await byte in asyncBytes"))
check("已切换为内核大块直写流式代理 LunaRangeChunkStreamDelegate",
      mediaSrc.contains("final class LunaRangeChunkStreamDelegate: NSObject, URLSessionDataDelegate") &&
      mediaSrc.contains("streamChunkDownload("))
check("流式代理完整转发 TLS SPKI 钉扎与防跨源重定向",
      mediaSrc.contains("LunaDirectTLSURLSessionDelegate.shared.urlSession(") &&
      mediaSrc.contains("willPerformHTTPRedirection"))
check("流式下载拦截截断响应（expectedTotal > 0 && received < expectedTotal）防脏缓存",
      mediaSrc.contains("if finalExpected > 0 && finalReceived < finalExpected"))
check("非 HTML 附件拦截 text/html 响应（登录页/错误页）防脏缓存",
      mediaSrc.contains("isUnexpectedHTMLResponse(contentType:"))
check("缩略图下载遇 401/403 鉴权失败严禁降级展示旧缓存",
      mediaSrc.contains("if LunaAttachmentErrorFormatter.isAuthFailure(error)"))
check("文件卡片统一使用 LunaAttachmentErrorFormatter 大白话报错",
      filesSrc.contains("LunaAttachmentErrorFormatter.userFacingMessage(for: error, isVideo: false)"))
check("视频卡片统一使用 LunaAttachmentErrorFormatter 大白话报错",
      videoSrc.contains("LunaAttachmentErrorFormatter.userFacingMessage(for: error, isVideo: true)"))
check("Markdown 阅读器统一使用 LunaAttachmentErrorFormatter 且 401/403 不提供网页兜底",
      mdSrc.contains("LunaAttachmentErrorFormatter.isAuthFailure(error)") &&
      mdSrc.contains("LunaAttachmentErrorFormatter.userFacingMessage(for: error, isVideo: false)"))

print("\nSummary: \(passed) passed, \(failed) failed")
exit(failed == 0 ? 0 : 1)
