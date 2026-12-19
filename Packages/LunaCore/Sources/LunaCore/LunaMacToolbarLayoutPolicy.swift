import Foundation

/// macOS 顶栏标题与模型标签布局策略：
/// 1) 强制折叠换行与多余空白为单行，避免多行标题撑破 Unified Toolbar 高度；
/// 2) 严格约束左侧会话标题与右侧模型名称的最大宽度，确保在最小窗口宽度下
///    `.navigation` 与 `.primaryAction` 不发生宽度竞争，根治 macOS 26 NSToolbar 约束震荡闪烁。
public enum LunaMacToolbarLayoutPolicy {
    public static let maxThreadTitleWidth: Double = 280
    public static let maxModelTitleWidth: Double = 160

    private static let placeholderTitles: Set<String> = [
        "new thread",
        "新对话",
        "子话题",
    ]

    public static func sanitizedSingleLine(_ raw: String?) -> String {
        guard let raw else { return "" }
        let collapsed = raw
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        return collapsed.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func resolvedThreadTitle(
        taskTitle: String?,
        botDisplayName: String,
        isMainThread: Bool
    ) -> String {
        let cleanedTask = sanitizedSingleLine(taskTitle)
        if !cleanedTask.isEmpty, !placeholderTitles.contains(cleanedTask.lowercased()) {
            return cleanedTask
        }
        let cleanedBot = sanitizedSingleLine(botDisplayName)
        let safeBot = cleanedBot.isEmpty ? "主助手" : cleanedBot
        return isMainThread ? "\(safeBot) · 主会话" : safeBot
    }

    public static func sanitizedModelLabel(_ raw: String) -> String {
        let cleaned = sanitizedSingleLine(raw)
        return cleaned.isEmpty ? "默认模型" : cleaned
    }
}
