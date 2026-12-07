import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

// MARK: - 三端统一响应式布局引擎（iPhone / iPad / macOS 共享）

enum LunaLayoutClass: Equatable {
    case compact   // iPhone 或 iPad 分屏窄窗（Slide Over / 1/3 Split View）
    case regular   // iPad 全屏/宽屏 或 macOS 桌面窗口

    var isRegular: Bool { self == .regular }
}

private struct LunaLayoutClassKey: EnvironmentKey {
    static let defaultValue: LunaLayoutClass = {
        #if os(macOS)
        return .regular
        #else
        return .compact
        #endif
    }()
}

extension EnvironmentValues {
    var lunaLayoutClass: LunaLayoutClass {
        get { self[LunaLayoutClassKey.self] }
        set { self[LunaLayoutClassKey.self] = newValue }
    }
}

/// 根据 horizontalSizeClass 自动向子树注入统一布局级别（macOS 恒为 regular）
struct LunaAdaptiveEnvironmentModifier: ViewModifier {
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    #endif

    private var resolvedClass: LunaLayoutClass {
        #if os(macOS)
        return .regular
        #else
        return horizontalSizeClass == .regular ? .regular : .compact
        #endif
    }

    func body(content: Content) -> some View {
        content.environment(\.lunaLayoutClass, resolvedClass)
    }
}

/// 大屏阅读宽度限制（避免 iPad / macOS 宽屏下文字、表单、聊天气泡过度拉伸）
struct LunaReadableWidthModifier: ViewModifier {
    @Environment(\.lunaLayoutClass) private var layoutClass
    let maxWidth: CGFloat

    func body(content: Content) -> some View {
        if layoutClass.isRegular {
            content
                .frame(maxWidth: maxWidth)
                .frame(maxWidth: .infinity, alignment: .center)
        } else {
            content
        }
    }
}

/// 跨平台自适应网格（紧凑屏单列，iPad/macOS 大屏自动多列）
struct LunaAdaptiveGrid<Content: View>: View {
    @Environment(\.lunaLayoutClass) private var layoutClass
    let regularColumns: Int
    let spacing: CGFloat
    @ViewBuilder let content: () -> Content

    init(regularColumns: Int = 2, spacing: CGFloat = 12, @ViewBuilder content: @escaping () -> Content) {
        self.regularColumns = max(1, regularColumns)
        self.spacing = spacing
        self.content = content
    }

    var body: some View {
        if layoutClass.isRegular && regularColumns > 1 {
            let cols = Array(repeating: GridItem(.flexible(), spacing: spacing, alignment: .top), count: regularColumns)
            LazyVGrid(columns: cols, alignment: .leading, spacing: spacing) {
                content()
            }
        } else {
            LazyVStack(alignment: .leading, spacing: spacing) {
                content()
            }
        }
    }
}

// MARK: - 跨平台便捷修饰符与全局缓存格式化器（消除零散 #if os(...) 与重复 DateFormatter 分配）

extension View {
    func lunaAdaptiveEnvironment() -> some View {
        modifier(LunaAdaptiveEnvironmentModifier())
    }

    func lunaReadableWidth(_ maxWidth: CGFloat = 780) -> some View {
        modifier(LunaReadableWidthModifier(maxWidth: maxWidth))
    }

    @ViewBuilder
    func lunaHideNavigationBar() -> some View {
        #if os(iOS)
        self.toolbar(.hidden, for: .navigationBar)
        #else
        self
        #endif
    }

    @ViewBuilder
    func lunaAdaptiveSheetFrame(minWidth: CGFloat = 540, minHeight: CGFloat = 580) -> some View {
        #if os(macOS)
        self.frame(minWidth: minWidth, minHeight: minHeight)
        #else
        self
        #endif
    }
}

enum LunaFormatters {
    static let iso8601: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    static let iso8601Basic: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    static let ymd: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    static let hm: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "HH:mm"
        return f
    }()

    static let mdHm: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "M/d HH:mm"
        return f
    }()

    static let mmddHm: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "MM-dd HH:mm"
        return f
    }()

    static let ymdHm: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm"
        return f
    }()

    static let fileTimestamp: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd_HHmmss"
        return f
    }()

    static let hmPOSIX: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "HH:mm"
        return f
    }()

    static let cnMdHm: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.timeZone = .current
        f.dateFormat = "MM月dd日 HH:mm"
        return f
    }()

    static func formatISO(_ date: Date = Date()) -> String {
        iso8601.string(from: date)
    }

    static func parseISO(_ raw: String?) -> Date? {
        guard let s = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else { return nil }
        return iso8601.date(from: s) ?? iso8601Basic.date(from: s)
    }
}
