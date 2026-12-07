import SwiftUI

// MARK: - 兼容薄封装：统一委派到 LunaMarkdownView，保持全项目单一 Markdown 解析与渲染真值

public struct LunaRichMessageView: View, Equatable {
    public static func == (lhs: LunaRichMessageView, rhs: LunaRichMessageView) -> Bool {
        lhs.text == rhs.text && lhs.isUser == rhs.isUser && lhs.isStreaming == rhs.isStreaming
    }

    public let text: String
    public let isUser: Bool
    public var isStreaming: Bool = false

    public init(text: String, isUser: Bool, isStreaming: Bool = false) {
        self.text = text
        self.isUser = isUser
        self.isStreaming = isStreaming
    }

    public var body: some View {
        LunaMarkdownView(text: text, isUser: isUser, isStreaming: isStreaming)
            .equatable()
    }

    public static func simplifyLocalFileLinks(_ input: String) -> String {
        LunaMarkdownView.simplifyLocalFileLinks(input)
    }

    public static func parseBlocks(_ raw: String, isStreaming: Bool = false) -> [LunaRichBlock] {
        LunaMarkdownView.parseBlocks(raw, isStreaming: isStreaming)
    }
}
