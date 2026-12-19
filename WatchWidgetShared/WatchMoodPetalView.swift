import LunaWatchCore
import SwiftUI

// MARK: - 苹果风 OLED 五档心情语义色系与有机多层花瓣光核

enum WatchMoodPalette {
    static let appleBlue = Color(red: 41.0 / 255.0, green: 151.0 / 255.0, blue: 1.0)
    static let recordRed = Color(red: 1.0, green: 69.0 / 255.0, blue: 58.0 / 255.0)
    static let safeGreen = Color(red: 48.0 / 255.0, green: 209.0 / 255.0, blue: 88.0 / 255.0)
    static let titaniumPrimary = Color(red: 245.0 / 255.0, green: 245.0 / 255.0, blue: 247.0 / 255.0)
    static let titaniumSecondary = Color(red: 134.0 / 255.0, green: 134.0 / 255.0, blue: 139.0 / 255.0)
    static let titaniumSurface = Color(red: 28.0 / 255.0, green: 28.0 / 255.0, blue: 30.0 / 255.0)

    static func primaryColor(for tier: WatchMoodTier) -> Color {
        switch tier {
        case .peak:
            Color(red: 48.0 / 255.0, green: 209.0 / 255.0, blue: 88.0 / 255.0)
        case .calm:
            Color(red: 41.0 / 255.0, green: 151.0 / 255.0, blue: 1.0)
        case .tired:
            Color(red: 1.0, green: 159.0 / 255.0, blue: 10.0 / 255.0)
        case .tense:
            Color(red: 1.0, green: 107.0 / 255.0, blue: 74.0 / 255.0)
        case .awaiting:
            Color(red: 134.0 / 255.0, green: 134.0 / 255.0, blue: 139.0 / 255.0)
        }
    }

    static func secondaryColor(for tier: WatchMoodTier) -> Color {
        switch tier {
        case .peak:
            Color(red: 100.0 / 255.0, green: 210.0 / 255.0, blue: 1.0)
        case .calm:
            Color(red: 90.0 / 255.0, green: 200.0 / 255.0, blue: 250.0 / 255.0)
        case .tired:
            Color(red: 1.0, green: 214.0 / 255.0, blue: 10.0 / 255.0)
        case .tense:
            Color(red: 1.0, green: 159.0 / 255.0, blue: 10.0 / 255.0)
        case .awaiting:
            Color(red: 72.0 / 255.0, green: 72.0 / 255.0, blue: 74.0 / 255.0)
        }
    }
}

/// 主屏动态有机多层花瓣光核（息屏常亮自动降级为 1pt 细线轮廓防烧屏）
struct WatchMoodPetalOrbView: View {
    let tier: WatchMoodTier
    var size: CGFloat = 86
    var animated: Bool = true
    var isLuminanceReduced: Bool = false

    @State private var isExpanded = false

    var body: some View {
        ZStack {
            if tier == .awaiting {
                awaitingRing
            } else if isLuminanceReduced {
                aodOutlinePetals
            } else {
                activePetals
            }
        }
        .frame(width: size, height: size)
        .onAppear {
            guard animated, !isLuminanceReduced else { return }
            withAnimation(.easeInOut(duration: tier.breathCycleSeconds / 2.0).repeatForever(autoreverses: true)) {
                isExpanded = true
            }
        }
        .onChange(of: isLuminanceReduced) { _, reduced in
            if reduced {
                isExpanded = false
            } else if animated {
                withAnimation(.easeInOut(duration: tier.breathCycleSeconds / 2.0).repeatForever(autoreverses: true)) {
                    isExpanded = true
                }
            }
        }
        .accessibilityHidden(true)
    }

    private var awaitingRing: some View {
        let primary = WatchMoodPalette.primaryColor(for: .awaiting)
        let secondary = WatchMoodPalette.secondaryColor(for: .awaiting)
        return ZStack {
            Circle()
                .stroke(
                    LinearGradient(
                        colors: [primary.opacity(0.65), secondary.opacity(0.35)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: isLuminanceReduced ? 1 : 2.5
                )
                .frame(width: size * 0.72, height: size * 0.72)
                .scaleEffect(isExpanded && !isLuminanceReduced ? 1.04 : 0.96)
            Circle()
                .fill(primary.opacity(isLuminanceReduced ? 0.12 : 0.22))
                .frame(width: size * 0.28, height: size * 0.28)
        }
    }

    private var aodOutlinePetals: some View {
        let count = tier.petalCount
        let petalWidth = size * 0.44
        let petalHeight = size * 0.64
        let offsetY = -size * 0.14
        return ZStack {
            ForEach(0 ..< count, id: \.self) { idx in
                Ellipse()
                    .stroke(WatchMoodPalette.titaniumSecondary.opacity(0.65), lineWidth: 1)
                    .frame(width: petalWidth, height: petalHeight)
                    .offset(y: offsetY)
                    .rotationEffect(.degrees(Double(idx) * (360.0 / Double(count))))
            }
        }
    }

    private var activePetals: some View {
        let count = tier.petalCount
        let primary = WatchMoodPalette.primaryColor(for: tier)
        let secondary = WatchMoodPalette.secondaryColor(for: tier)
        let scale: CGFloat = isExpanded ? (tier == .tense ? 1.05 : 1.08) : 0.94
        let petalWidth = size * (tier == .tense ? 0.50 : 0.44)
        let petalHeight = size * (tier == .tense ? 0.54 : 0.62)
        let offsetY = -size * (tier == .tense ? 0.08 : 0.14)

        return ZStack {
            Circle()
                .fill(primary.opacity(0.22))
                .frame(width: size * 0.78, height: size * 0.78)
                .blur(radius: size * 0.12)

            ForEach(0 ..< count, id: \.self) { idx in
                let angle = Double(idx) * (360.0 / Double(count))
                Ellipse()
                    .fill(
                        LinearGradient(
                            colors: [
                                (idx.isMultiple(of: 2) ? primary : secondary).opacity(0.62),
                                primary.opacity(0.22),
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .frame(width: petalWidth, height: petalHeight)
                    .offset(y: offsetY)
                    .rotationEffect(.degrees(angle + (isExpanded ? 6 : -6)))
            }

            Circle()
                .fill(
                    RadialGradient(
                        colors: [Color.white.opacity(0.75), secondary.opacity(0.55), primary.opacity(0.05)],
                        center: .center,
                        startRadius: 1,
                        endRadius: size * 0.24
                    )
                )
                .frame(width: size * 0.34, height: size * 0.34)
        }
        .scaleEffect(scale)
    }
}

/// 静态迷你花瓣徽章（供表盘小组件和首屏胶囊复用，兼容 Accented 单色表盘）
struct WatchMoodPetalBadge: View {
    let tier: WatchMoodTier
    var size: CGFloat = 20

    var body: some View {
        let primary = WatchMoodPalette.primaryColor(for: tier)
        let secondary = WatchMoodPalette.secondaryColor(for: tier)
        let count = tier.petalCount

        ZStack {
            if tier == .awaiting {
                Circle()
                    .stroke(primary.opacity(0.8), lineWidth: max(1.2, size * 0.08))
                    .frame(width: size * 0.78, height: size * 0.78)
                Circle()
                    .fill(primary.opacity(0.4))
                    .frame(width: size * 0.28, height: size * 0.28)
            } else {
                ForEach(0 ..< count, id: \.self) { idx in
                    Ellipse()
                        .fill((idx.isMultiple(of: 2) ? primary : secondary).opacity(0.78))
                        .frame(width: size * 0.42, height: size * 0.60)
                        .offset(y: -size * 0.14)
                        .rotationEffect(.degrees(Double(idx) * (360.0 / Double(count))))
                }
                Circle()
                    .fill(Color.white.opacity(0.85))
                    .frame(width: size * 0.24, height: size * 0.24)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}
