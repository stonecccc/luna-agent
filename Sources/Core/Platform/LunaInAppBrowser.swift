import Observation
import SwiftUI
#if os(iOS)
import SafariServices
import UIKit
#endif

// MARK: - 应用内系统浏览器（iOS 通过 SwiftUI 原生 Sheet 承载 SFSafariViewController，避免旁路 UIKit 破坏底层 SafeArea/输入框布局）

public struct LunaInAppBrowserRequest: Identifiable, Equatable {
    public let id = UUID()
    public let url: URL
}

@MainActor
@Observable
public final class LunaInAppBrowserPresenter {
    public static let shared = LunaInAppBrowserPresenter()
    public var activeRequest: LunaInAppBrowserRequest? = nil
    private init() {}

    /// 尝试打开链接：若是 Markdown 文档则优先交由原生带格式阅读器；否则在 iOS 上用应用内 SFSafariViewController 打开 http/https 网页链接。
    /// 返回 true 表示已接管打开；返回 false 表示非网页链接或当前平台不适用（由系统默认处理）。
    @discardableResult
    public func open(_ url: URL) -> Bool {
        if LunaMarkdownReaderPresenter.shared.openIfMarkdownURL(url) {
            return true
        }
        return openRawWebURL(url)
    }

    /// 强制以浏览器方式打开 http/https 链接（跳过 Markdown 拦截，用于阅读器加载失败时的兜底退路）。
    @discardableResult
    public func openRawWebURL(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            return false
        }
        #if os(iOS)
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        activeRequest = LunaInAppBrowserRequest(url: url)
        return true
        #else
        return false
        #endif
    }

    public func dismiss() {
        activeRequest = nil
    }
}

#if os(iOS)
struct LunaSafariSheetView: UIViewControllerRepresentable {
    let url: URL
    let onDismiss: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onDismiss: onDismiss) }

    func makeUIViewController(context: Context) -> SFSafariViewController {
        let config = SFSafariViewController.Configuration()
        config.entersReaderIfAvailable = false
        config.barCollapsingEnabled = true

        let safariVC = SFSafariViewController(url: url, configuration: config)
        safariVC.dismissButtonStyle = .done
        safariVC.preferredControlTintColor = UIColor(LunaColors.accent)
        safariVC.delegate = context.coordinator
        return safariVC
    }

    func updateUIViewController(_ uiViewController: SFSafariViewController, context: Context) {}

    final class Coordinator: NSObject, SFSafariViewControllerDelegate {
        let onDismiss: () -> Void
        init(onDismiss: @escaping () -> Void) { self.onDismiss = onDismiss }

        func safariViewControllerDidFinish(_ controller: SFSafariViewController) {
            onDismiss()
        }
    }
}
#endif
