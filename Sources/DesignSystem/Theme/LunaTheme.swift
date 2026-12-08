import SwiftUI
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

// MARK: - Design Tokens (Apple Pro Titanium — Dark Pro & Ceramic Light)

enum LunaColors {
    #if os(macOS)
    static let background = Color.lunaDynamic(light: 0xFFFFFF, dark: 0x121214)
    static let surfacePrimary = Color.lunaDynamic(light: 0xF5F5F7, dark: 0x1A1A1D)
    static let surfaceSecondary = Color.lunaDynamic(light: 0xF5F5F7, dark: 0x1D1D1F)
    static let surfaceElevated = Color.lunaDynamic(light: 0xE8E8ED, dark: 0x2C2C2E)
    static let surfaceRecessed = Color.lunaDynamic(light: 0xF0F0F5, dark: 0x0E0E10)
    #else
    static let background = Color.lunaDynamic(light: 0xFFFFFF, dark: 0x000000)
    static let surfacePrimary = Color.lunaDynamic(light: 0xF5F5F7, dark: 0x161617)
    static let surfaceSecondary = Color.lunaDynamic(light: 0xF5F5F7, dark: 0x1D1D1F)
    static let surfaceElevated = Color.lunaDynamic(light: 0xE8E8ED, dark: 0x2C2C2E)
    static let surfaceRecessed = Color.lunaDynamic(light: 0xF0F0F5, dark: 0x111113)
    #endif
    static let glassSurface = Color.lunaDynamicRGBA(light: (1, 1, 1, 0.82), dark: (29.0 / 255, 29.0 / 255, 31.0 / 255, 0.78))

    static let secondaryBackground = surfacePrimary, tertiaryBackground = surfaceElevated
    static let elevatedCard = surfacePrimary, cardBackground = surfacePrimary
    static let groupedBackground = background, surfaceBackground = surfacePrimary

    static let primaryText = Color.lunaDynamic(light: 0x1D1D1F, dark: 0xF5F5F7)
    static let secondaryText = Color.lunaDynamic(light: 0x6E6E73, dark: 0x86868B)
    #if os(macOS)
    static let tertiaryText = Color.lunaDynamic(light: 0x6E6E73, dark: 0x98989D)
    #else
    static let tertiaryText = Color.lunaDynamic(light: 0x86868B, dark: 0x6E6E73)
    #endif
    static let textPrimary = primaryText, textSecondary = secondaryText, textTertiary = tertiaryText

    static let separator = Color.lunaDynamicRGBA(light: (0, 0, 0, 0.08), dark: (1, 1, 1, 0.08))
    static let border = separator, cardBorder = separator

    static let accent = Color.lunaDynamic(light: 0x0071E3, dark: 0x2997FF)
    static let accentSecondary = accent
    static let accentSoft = Color.lunaDynamicRGBA(light: (0, 113.0 / 255, 227.0 / 255, 0.10), dark: (41.0 / 255, 151.0 / 255, 1, 0.14))

    static let success = Color.lunaDynamic(light: 0x248A3D, dark: 0x30D158)
    static let warning = Color.lunaDynamic(light: 0xB25000, dark: 0xFF9F0A)
    static let danger = Color.lunaDynamic(light: 0xD70015, dark: 0xFF453A)

    static let rimTop = Color.lunaDynamicRGBA(light: (0, 0, 0, 0.07), dark: (1, 1, 1, 0.10))
    static let rimBottom = Color.lunaDynamicRGBA(light: (0, 0, 0, 0.05), dark: (1, 1, 1, 0.06))

    static func hex(_ value: String, fallback: Color = accent) -> Color {
        let cleaned = value.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        guard cleaned.count == 6, let v = UInt32(cleaned, radix: 16) else { return fallback }
        return Color(red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255)
    }
}

enum LunaGradients {
    static var accent: LinearGradient { LinearGradient(colors: [LunaColors.accent, LunaColors.accent], startPoint: .topLeading, endPoint: .bottomTrailing) }
    static func cardRim(accentTint: Color? = nil) -> LinearGradient {
        LinearGradient(colors: [accentTint?.opacity(0.32) ?? LunaColors.rimTop, accentTint?.opacity(0.16) ?? LunaColors.rimBottom], startPoint: .top, endPoint: .bottom)
    }
    static var deepSpaceHero: LinearGradient { LinearGradient(colors: [LunaColors.surfacePrimary, LunaColors.surfacePrimary], startPoint: .topLeading, endPoint: .bottomTrailing) }
}

// MARK: - Dynamic Typography, Spacing & Radius Tokens

enum LunaTypography {
    static let largeTitle: Font = .largeTitle
    static let title: Font = .title
    static let title2: Font = .title2
    static let title3: Font = .title3
    static let headline: Font = .headline
    static let subheadline: Font = .subheadline
    static let body: Font = .body
    static let callout: Font = .callout
    static let footnote: Font = .footnote
    static let caption: Font = .caption
    static let caption2: Font = .caption2

    static func dynamic(
        _ style: Font.TextStyle,
        weight: Font.Weight? = nil,
        design: Font.Design? = nil
    ) -> Font {
        var font = Font.system(style, design: design ?? .default)
        if let weight {
            font = font.weight(weight)
        }
        return font
    }
}

enum LunaSpacing {
    static let xxs: CGFloat = 4
    static let xs: CGFloat = 6
    static let sm: CGFloat = 8
    static let md: CGFloat = 12
    static let lg: CGFloat = 16
    static let xl: CGFloat = 20
    static let xxl: CGFloat = 24
}

enum LunaRadius {
    static let sm: CGFloat = 8
    static let md: CGFloat = 12
    static let lg: CGFloat = 16
    static let xl: CGFloat = 22
    static let pill: CGFloat = 999
}

enum LunaMotion {
    static let spring = Animation.spring(response: 0.34, dampingFraction: 0.86)
    static let snappy = Animation.spring(response: 0.22, dampingFraction: 0.90)
    static let gentle = Animation.spring(response: 0.40, dampingFraction: 0.88)
}

struct LunaTactileButtonStyle: ButtonStyle {
    var scale: CGFloat = 0.97
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.scaleEffect(configuration.isPressed ? scale : 1.0).opacity(configuration.isPressed ? 0.92 : 1.0).animation(LunaMotion.snappy, value: configuration.isPressed)
    }
}

struct LunaCardSurfaceModifier: ViewModifier {
    var cornerRadius: CGFloat = 22, isElevated = true, accentTint: Color? = nil
    @Environment(\.colorScheme) private var colorScheme
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .background(isElevated ? LunaColors.surfacePrimary : LunaColors.surfaceSecondary, in: shape)
            .overlay(shape.strokeBorder(accentTint?.opacity(0.30) ?? LunaColors.rimTop, lineWidth: 0.5))
            .shadow(color: Color.black.opacity(colorScheme == .dark ? (isElevated ? 0.28 : 0.14) : (isElevated ? 0.05 : 0.025)), radius: isElevated ? 10 : 4, x: 0, y: isElevated ? 4 : 1.5)
    }
}

struct LunaGlassCapsuleModifier: ViewModifier {
    var isActive = false, tint: Color = LunaColors.accent
    func body(content: Content) -> some View {
        content
            .background(isActive ? tint.opacity(0.14) : LunaColors.surfaceElevated, in: Capsule())
            .overlay(Capsule().strokeBorder(isActive ? tint.opacity(0.32) : LunaColors.separator, lineWidth: 0.5))
    }
}

extension View {
    func lunaCardSurface(cornerRadius: CGFloat = 22, isElevated: Bool = true, accentTint: Color? = nil) -> some View {
        modifier(LunaCardSurfaceModifier(cornerRadius: cornerRadius, isElevated: isElevated, accentTint: accentTint))
    }
    func lunaGlassCapsule(isActive: Bool = false, tint: Color = LunaColors.accent) -> some View {
        modifier(LunaGlassCapsuleModifier(isActive: isActive, tint: tint))
    }
}

extension Color {
    static func lunaDynamic(light: UInt32, dark: UInt32) -> Color {
        #if canImport(UIKit)
        return Color(uiColor: UIColor { let h = $0.userInterfaceStyle == .dark ? dark : light; return UIColor(red: CGFloat((h >> 16) & 0xFF) / 255, green: CGFloat((h >> 8) & 0xFF) / 255, blue: CGFloat(h & 0xFF) / 255, alpha: 1) })
        #elseif canImport(AppKit)
        return Color(nsColor: NSColor(name: nil) { let h = $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light; return NSColor(srgbRed: CGFloat((h >> 16) & 0xFF) / 255, green: CGFloat((h >> 8) & 0xFF) / 255, blue: CGFloat(h & 0xFF) / 255, alpha: 1) })
        #else
        return LunaColors.hex(String(format: "%06X", light))
        #endif
    }

    static func lunaDynamicRGBA(light: (Double, Double, Double, Double), dark: (Double, Double, Double, Double)) -> Color {
        #if canImport(UIKit)
        return Color(uiColor: UIColor { let c = $0.userInterfaceStyle == .dark ? dark : light; return UIColor(red: c.0, green: c.1, blue: c.2, alpha: c.3) })
        #elseif canImport(AppKit)
        return Color(nsColor: NSColor(name: nil) { let c = $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light; return NSColor(srgbRed: c.0, green: c.1, blue: c.2, alpha: c.3) })
        #else
        return Color(red: light.0, green: light.1, blue: light.2).opacity(light.3)
        #endif
    }
}

enum LunaTone {
    case neutral, accent, success, warning, danger
    var foreground: Color { switch self { case .neutral: return LunaColors.secondaryText; case .accent: return LunaColors.accent; case .success: return LunaColors.success; case .warning: return LunaColors.warning; case .danger: return LunaColors.danger } }
    var background: Color { switch self { case .neutral: return LunaColors.surfaceElevated; case .accent: return LunaColors.accentSoft; case .success: return LunaColors.success.opacity(0.14); case .warning: return LunaColors.warning.opacity(0.14); case .danger: return LunaColors.danger.opacity(0.14) } }
    var border: Color { switch self { case .neutral: return LunaColors.separator; case .accent: return LunaColors.accent.opacity(0.28); case .success: return LunaColors.success.opacity(0.28); case .warning: return LunaColors.warning.opacity(0.30); case .danger: return LunaColors.danger.opacity(0.30) } }
}

// MARK: - Shared UI Primitives

struct LunaStatusBadge: View {
    let text: String; var tone: LunaTone = .neutral; var showDot = false
    var body: some View {
        HStack(spacing: 5) {
            if showDot || tone == .success || tone == .warning || tone == .danger { Circle().fill(tone.foreground).frame(width: 6, height: 6) }
            Text(text).font(.caption.weight(.medium)).foregroundStyle(tone.foreground).lineLimit(1)
        }
        .padding(.horizontal, 9).padding(.vertical, 4)
        .background(tone.background, in: Capsule()).overlay(Capsule().strokeBorder(tone.border, lineWidth: 0.5))
    }
}

struct LunaNoticeBanner: View {
    let title: String?, message: String; var tone: LunaTone = .neutral
    init(title: String? = nil, message: String, tone: LunaTone = .neutral) { self.title = title; self.message = message; self.tone = tone }
    init(text: String, tone: LunaTone = .neutral) { self.title = nil; self.message = text; self.tone = tone }
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let title, !title.isEmpty { Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(tone == .neutral ? LunaColors.primaryText : tone.foreground) }
            Text(message).font(.footnote).foregroundStyle(LunaColors.secondaryText).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(14)
        .background(tone == .neutral ? LunaColors.secondaryBackground : tone.background, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(tone.border, lineWidth: 0.5))
    }
}

struct LunaFooterCaption: View {
    let text: String
    var body: some View { Text(text).font(.caption2).foregroundStyle(LunaColors.secondaryText).frame(maxWidth: .infinity).padding(.vertical, 12) }
}

struct LunaStatusBanner: View {
    let icon, text: String; var tint: Color = LunaColors.success
    var actionTitle: String? = nil; var onAction: (() -> Void)? = nil; var onDismiss: (() -> Void)? = nil
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: icon).foregroundStyle(tint)
            Text(text).font(.caption.weight(.medium)).foregroundStyle(LunaColors.primaryText).lineLimit(3)
            Spacer(minLength: 4)
            if let actionTitle, let onAction { Button(actionTitle, action: onAction).font(.caption.weight(.semibold)).foregroundStyle(tint).buttonStyle(.plain) }
            if let onDismiss { Button(action: onDismiss) { Image(systemName: "xmark").font(.caption2.weight(.bold)).foregroundStyle(LunaColors.secondaryText) }.buttonStyle(.plain) }
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .background(tint.opacity(0.11), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

struct LunaEmptyStateCard: View {
    let icon, title: String; var subtitle: String? = nil; var tint: Color = LunaColors.accent
    var actionTitle: String? = nil; var onAction: (() -> Void)? = nil
    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: icon).font(.title.weight(.semibold)).foregroundStyle(tint)
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(LunaColors.primaryText)
            if let subtitle, !subtitle.isEmpty { Text(subtitle).font(.caption).foregroundStyle(LunaColors.secondaryText).multilineTextAlignment(.center) }
            if let actionTitle, let onAction {
                Button(action: onAction) { Text(actionTitle).font(.subheadline.weight(.semibold)).foregroundStyle(.white).padding(.horizontal, 18).padding(.vertical, 9).background(tint, in: Capsule()) }
                    .buttonStyle(LunaTactileButtonStyle(scale: 0.97)).padding(.top, 2)
            }
        }
        .frame(maxWidth: .infinity).padding(.vertical, 28).padding(.horizontal, 18)
        .background(LunaColors.elevatedCard, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(LunaColors.cardBorder, lineWidth: 1))
    }
}

struct LunaBrandMark: View {
    var size: CGFloat = 28, showGlow = false
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
        ZStack {
            #if canImport(UIKit)
            if UIImage(named: "LunaBrandIcon") != nil { Image("LunaBrandIcon").resizable().scaledToFill().frame(width: size, height: size).clipShape(shape) }
            else { fallbackVectorMark(shape: shape) }
            #elseif canImport(AppKit)
            if NSImage(named: "LunaBrandIcon") != nil { Image("LunaBrandIcon").resizable().scaledToFill().frame(width: size, height: size).clipShape(shape) }
            else { fallbackVectorMark(shape: shape) }
            #else
            fallbackVectorMark(shape: shape)
            #endif
        }
        .overlay(shape.strokeBorder(LinearGradient(colors: [Color.white.opacity(0.32), LunaColors.accent.opacity(0.35), LunaColors.accentSecondary.opacity(0.22)], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: max(0.5, size * 0.015)))
        .shadow(color: showGlow ? LunaColors.accent.opacity(0.35) : Color.black.opacity(0.18), radius: showGlow ? size * 0.22 : 4, y: showGlow ? 4 : 1.5)
        .frame(width: size, height: size).accessibilityHidden(true)
    }

    private func fallbackVectorMark(shape: RoundedRectangle) -> some View {
        ZStack {
            shape.fill(LinearGradient(colors: [Color(red: 0.04, green: 0.07, blue: 0.14), Color(red: 0.09, green: 0.15, blue: 0.28)], startPoint: .topLeading, endPoint: .bottomTrailing))
            Image(systemName: "moon.stars.fill").font(.system(size: size * 0.48, weight: .semibold)).foregroundStyle(LunaGradients.accent)
        }
    }
}

struct LunaOfficeIllustration: View {
    let appearance: OfficeAppearanceKind; var compact = false
    private var iconName: String {
        switch appearance { case .macMini: return "macmini.fill"; case .macbook, .laptop: return "laptopcomputer"; case .allInOne: return "desktopcomputer"; case .desktop: return "macpro.gen3.fill"; case .server: return "server.rack" }
    }
    private var tint: Color {
        switch appearance {
        case .macMini: return LunaColors.accent; case .macbook: return LunaColors.accentSecondary
        case .allInOne: return Color(red: 0.34, green: 0.56, blue: 0.78); case .desktop: return Color(red: 0.12, green: 0.62, blue: 0.90)
        case .laptop: return LunaColors.warning; case .server: return LunaColors.success
        }
    }
    var body: some View {
        let r: CGFloat = compact ? 11 : 14
        ZStack {
            RoundedRectangle(cornerRadius: r, style: .continuous).fill(LinearGradient(colors: [tint.opacity(0.20), tint.opacity(0.06)], startPoint: .topLeading, endPoint: .bottomTrailing))
            Image(systemName: iconName).font(.system(size: compact ? 22 : 30, weight: .medium)).foregroundStyle(tint)
        }
        .frame(width: compact ? 52 : 76, height: compact ? 42 : 60)
        .overlay(RoundedRectangle(cornerRadius: r, style: .continuous).strokeBorder(tint.opacity(0.32), lineWidth: 0.75))
        .accessibilityHidden(true)
    }
}
