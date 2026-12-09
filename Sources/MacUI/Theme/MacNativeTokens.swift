#if os(macOS)
import AppKit
import SwiftUI

// MARK: - macOS 原生系统语义色与材质标尺（零硬编码十六进制，随系统通透呼吸）

enum MacNativeColors {
    /// 主画布底色（对话 / 详情）：浅色纯净纸白，深色温润石墨 #1E1E1E
    static let canvasBackground = Color(nsColor: .textBackgroundColor)
    /// 工具 / 列表 / 工作台底色：浅色柔雾浅灰，深色系统窗口深灰
    static let windowBackground = Color(nsColor: .windowBackgroundColor)
    /// 卡片 / 控件表面底色
    static let controlSurface = Color(nsColor: .controlBackgroundColor)
    /// 发丝分割线
    static let separator = Color(nsColor: .separatorColor)

    static let label = Color(nsColor: .labelColor)
    static let secondaryLabel = Color(nsColor: .secondaryLabelColor)
    static let tertiaryLabel = Color(nsColor: .tertiaryLabelColor)

    static let systemBlue = Color(nsColor: .systemBlue)
    static let systemGreen = Color(nsColor: .systemGreen)
    static let systemOrange = Color(nsColor: .systemOrange)
    static let systemRed = Color(nsColor: .systemRed)

    /// 看板泳道列槽底色（浅色极浅雾灰、深色微亮槽面）
    static func boardLaneFill(_ scheme: ColorScheme) -> Color {
        Color.primary.opacity(scheme == .dark ? 0.036 : 0.028)
    }

    /// 用户消息气泡底色（绝对零描边、零阴影）
    static func userBubbleFill(_ scheme: ColorScheme) -> Color {
        Color.primary.opacity(scheme == .dark ? 0.095 : 0.055)
    }

    /// 代码块 / 次级内嵌块底色
    static func codeSurfaceFill(_ scheme: ColorScheme) -> Color {
        Color.primary.opacity(scheme == .dark ? 0.055 : 0.032)
    }

    /// 通用中性 Hover 底色（严禁用蓝色 accent 当通用 Hover）
    static func hoverFill(_ scheme: ColorScheme) -> Color {
        Color.primary.opacity(scheme == .dark ? 0.07 : 0.05)
    }
}

// MARK: - 桌面印刷级排版、图标与间距标尺（60cm 视距 · 全站 ≥12pt · 全量随 scale 联动）

enum MacIconSize {
    static let inline: CGFloat = 13
    static let control: CGFloat = 14
    static let toolbar: CGFloat = 15
    static let sidebar: CGFloat = 15
    static let tile: CGFloat = 22
    static let hero: CGFloat = 28
}

enum MacSpacing {
    static let windowPadding: CGFloat = 24
    static let sectionGap: CGFloat = 18
    static let cardPadding: CGFloat = 16
    static let cardCornerRadius: CGFloat = 12
    static let controlCornerRadius: CGFloat = 8
    static let bodyLineSpacing: CGFloat = 6.5
    static let cardLineSpacing: CGFloat = 3.5
    static let quoteLineSpacing: CGFloat = 6.0
    static let codeLineSpacing: CGFloat = 5.0
}

@MainActor
enum MacTypography {
    static let readingColumnMaxWidth: CGFloat = 760
    static let composerMaxWidth: CGFloat = 780
    static let readingHorizontalPadding: CGFloat = 28

    static var scale: CGFloat {
        CGFloat(AppRouter.shared.macFontScale)
    }

    static func scaled(_ base: CGFloat, weight: Font.Weight = .regular, design: Font.Design = .default) -> Font {
        .system(size: max(12, base * scale), weight: weight, design: design)
    }

    static var displayTitle: Font { .system(size: max(12, 24 * scale), weight: .semibold) }
    static var welcomeTitle: Font { displayTitle }
    static var pageTitle: Font { .system(size: max(12, 18 * scale), weight: .semibold) }
    static var toolbarTitle: Font { .system(size: max(12, 15 * scale), weight: .semibold) }
    static var sectionTitle: Font { .system(size: max(12, 14.5 * scale), weight: .semibold) }
    static var sidebarSection: Font { .system(size: max(12, 12.5 * scale), weight: .semibold) }
    static var sidebarRow: Font { .system(size: max(12, 14 * scale), weight: .regular) }
    static var sidebarRowSelected: Font { .system(size: max(12, 14 * scale), weight: .medium) }

    static var body: Font { .system(size: max(12, 15 * scale), weight: .regular) }
    static var bodyMedium: Font { .system(size: max(12, 15 * scale), weight: .medium) }
    static var cardTitle: Font { .system(size: max(12, 14.5 * scale), weight: .semibold) }
    static var cardSubtitle: Font { .system(size: max(12, 13.5 * scale), weight: .regular) }
    static var controlLabel: Font { .system(size: max(12, 13.5 * scale), weight: .medium) }
    static var metadata: Font { .system(size: max(12, 12.5 * scale), weight: .regular) }
    static var metadataMedium: Font { .system(size: max(12, 12.5 * scale), weight: .medium) }
    static var badge: Font { .system(size: max(12, 12 * scale), weight: .medium).monospacedDigit() }
    static var badgeRounded: Font { .system(size: max(12, 12 * scale), weight: .medium, design: .rounded) }

    static var heading1: Font { .system(size: max(12, 22 * scale), weight: .bold) }
    static var heading2: Font { .system(size: max(12, 18.5 * scale), weight: .semibold) }
    static var heading3: Font { .system(size: max(12, 16.5 * scale), weight: .semibold) }
    static var heading4: Font { .system(size: max(12, 15 * scale), weight: .semibold) }
    static var quote: Font { .system(size: max(12, 14.5 * scale), weight: .regular) }
    static var code: Font { .system(size: max(12, 13.5 * scale), weight: .regular, design: .monospaced) }
    static var tableHeader: Font { .system(size: max(12, 13.5 * scale), weight: .semibold) }
    static var tableCell: Font { .system(size: max(12, 14 * scale), weight: .regular) }
}

// MARK: - Liquid Glass 渐进增强浮层材质（仅用于 4 个悬浮控制层，严禁玻璃叠玻璃）

struct MacFloatingControlSurface<S: InsettableShape>: ViewModifier {
    let shape: S
    var isFocused: Bool = false
    var isDropTargeted: Bool = false
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        let highlightBorder = isDropTargeted || isFocused
        if #available(macOS 26.0, *) {
            content
                .glassEffect(.regular, in: shape)
                .overlay(
                    shape.strokeBorder(
                        isDropTargeted
                            ? Color.accentColor.opacity(0.85)
                            : (isFocused ? Color.accentColor.opacity(0.42) : Color.clear),
                        lineWidth: isDropTargeted ? 1.5 : 1.0
                    )
                )
        } else {
            content
                .background(.regularMaterial, in: shape)
                .overlay(
                    shape.strokeBorder(
                        isDropTargeted
                            ? Color.accentColor.opacity(0.85)
                            : (highlightBorder
                                ? Color.accentColor.opacity(0.45)
                                : MacNativeColors.separator.opacity(scheme == .dark ? 0.9 : 0.65)),
                        lineWidth: isDropTargeted ? 1.5 : (highlightBorder ? 1.0 : 0.5)
                    )
                )
                .shadow(
                    color: Color.black.opacity(scheme == .dark ? 0.34 : 0.09),
                    radius: scheme == .dark ? 20 : 14,
                    x: 0,
                    y: scheme == .dark ? 8 : 4
                )
        }
    }
}

// MARK: - 苹果原生中性 Hover 修饰器

struct MacNativeHoverModifier: ViewModifier {
    let cornerRadius: CGFloat
    @State private var isHovered = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(isHovered ? MacNativeColors.hoverFill(scheme) : Color.clear)
            )
            .onHover { hovering in
                if reduceMotion {
                    isHovered = hovering
                } else {
                    withAnimation(.easeOut(duration: 0.08)) {
                        isHovered = hovering
                    }
                }
            }
    }
}

extension View {
    func macFloatingControlSurface<S: InsettableShape>(
        in shape: S,
        isFocused: Bool = false,
        isDropTargeted: Bool = false
    ) -> some View {
        modifier(MacFloatingControlSurface(shape: shape, isFocused: isFocused, isDropTargeted: isDropTargeted))
    }

    func macNativeHover(cornerRadius: CGFloat = 6) -> some View {
        modifier(MacNativeHoverModifier(cornerRadius: cornerRadius))
    }
}

// MARK: - 零发光绿点的原生 Mac 干净助手头像

struct MacCleanBotAvatar: View {
    let bot: LunaMausBot?
    var fallbackName: String = "助手"
    var size: CGFloat = 20
    private var avatarStore = LunaBotAvatarStore.shared
    @Environment(\.colorScheme) private var scheme

    private var cornerRadius: CGFloat {
        max(4.5, min(12, size * 0.28))
    }

    private var displayInitial: String {
        let name = (bot?.name ?? fallbackName).trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = name.first else { return "L" }
        return String(first)
    }

    var body: some View {
        Group {
            if let bot, let asset = avatarStore.resolvedAssetName(for: bot) {
                Image(asset)
                    .resizable()
                    .scaledToFill()
            } else if let bot, let emoji = avatarStore.resolvedEmoji(for: bot), !emoji.isEmpty {
                ZStack {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(Color.primary.opacity(scheme == .dark ? 0.12 : 0.06))
                    Text(emoji)
                        .font(.system(size: max(12, size * 0.56)))
                }
            } else if let bot {
                ZStack {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(Color.primary.opacity(scheme == .dark ? 0.12 : 0.06))
                    Image(systemName: avatarStore.resolvedSymbol(for: bot))
                        .font(.system(size: max(12, size * 0.50), weight: .medium))
                        .foregroundStyle(MacNativeColors.secondaryLabel)
                }
            } else {
                ZStack {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(Color.primary.opacity(scheme == .dark ? 0.12 : 0.06))
                    Text(displayInitial)
                        .font(.system(size: max(12, size * 0.48), weight: .semibold, design: .rounded))
                        .foregroundStyle(MacNativeColors.secondaryLabel)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }
}
#endif
