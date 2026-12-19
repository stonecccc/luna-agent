#if os(macOS)
    import SwiftUI

    struct MacScrollMetrics: Equatable {
        let offsetY: CGFloat
        let distanceFromBottom: CGFloat
    }

    private final class MacScrollDistanceBox {
        var value: CGFloat = 0
    }

    struct MacScrollFocusObserverModifier: ViewModifier {
        @Binding var focusState: LunaChatScrollFocusState
        @Binding var isUserScrolling: Bool
        let isHydratingThread: Bool
        let programmaticScrollUntil: Date
        let pinToBottomNonce: Int
        let pinToBottomAnimated: Bool
        let onReattachedToBottom: () -> Void

        func body(content: Content) -> some View {
            if #available(macOS 15.0, *) {
                content.modifier(
                    MacOS15ScrollPositionObserverModifier(
                        focusState: $focusState,
                        isUserScrolling: $isUserScrolling,
                        isHydratingThread: isHydratingThread,
                        programmaticScrollUntil: programmaticScrollUntil,
                        pinToBottomNonce: pinToBottomNonce,
                        pinToBottomAnimated: pinToBottomAnimated,
                        onReattachedToBottom: onReattachedToBottom
                    )
                )
            } else {
                content
                    .defaultScrollAnchor(.bottom)
            }
        }
    }

    @available(macOS 15.0, *)
    private struct MacOS15ScrollPositionObserverModifier: ViewModifier {
        @Binding var focusState: LunaChatScrollFocusState
        @Binding var isUserScrolling: Bool
        let isHydratingThread: Bool
        let programmaticScrollUntil: Date
        let pinToBottomNonce: Int
        let pinToBottomAnimated: Bool
        let onReattachedToBottom: () -> Void

        @State private var scrollPosition = ScrollPosition(edge: .bottom)
        @State private var distanceBox = MacScrollDistanceBox()

        func body(content: Content) -> some View {
            content
                .scrollPosition($scrollPosition)
                .defaultScrollAnchor(.bottom, for: .initialOffset)
                .defaultScrollAnchor(focusState == .followingBottom ? .bottom : nil, for: .sizeChanges)
                .onChange(of: pinToBottomNonce) { _, _ in
                    if pinToBottomAnimated {
                        withAnimation(.easeOut(duration: 0.2)) { scrollPosition.scrollTo(edge: .bottom) }
                    } else {
                        scrollPosition.scrollTo(edge: .bottom)
                    }
                }
                .onScrollPhaseChange { _, newPhase in
                    handleScrollPhaseChange(newPhase)
                }
                .onScrollGeometryChange(for: MacScrollMetrics.self) { geo in
                    let distance = LunaChatCollectionAnchorPolicy.distanceFromBottom(
                        contentHeight: geo.contentSize.height,
                        contentOffsetY: geo.contentOffset.y,
                        viewportHeight: geo.containerSize.height,
                        bottomInset: geo.contentInsets.bottom
                    )
                    return MacScrollMetrics(offsetY: geo.contentOffset.y, distanceFromBottom: distance)
                } action: { old, new in
                    handleScrollGeometryChange(old: old, new: new)
                }
        }

        private func handleScrollPhaseChange(_ newPhase: ScrollPhase) {
            let active = (newPhase == .tracking || newPhase == .interacting || newPhase == .decelerating)
            if isUserScrolling != active { isUserScrolling = active }
            // 首屏水合或程序回底期间绝不将 focusState 误降级为 .readingHistory
            guard !isHydratingThread, Date() >= programmaticScrollUntil, newPhase == .idle else { return }
            let next = LunaChatCollectionAnchorPolicy.nextFocusStateOnUserScroll(
                current: focusState,
                distanceFromBottom: distanceBox.value,
                upwardDelta: 0,
                isUserInteracting: false,
                isSettled: true
            )
            applyFocusStateIfChanged(next)
        }

        private func handleScrollGeometryChange(old: MacScrollMetrics, new: MacScrollMetrics) {
            distanceBox.value = new.distanceFromBottom
            guard !isHydratingThread, Date() >= programmaticScrollUntil else { return }
            // 仅内容/容器高度变化（图片异步撑高、流式吐字）而视口未滚动时，不误判为用户上滑脱锁
            if !isUserScrolling, abs(new.offsetY - old.offsetY) < 0.5 { return }
            let upwardDelta = max(0, old.offsetY - new.offsetY)
            // 仅当检测到真实用户滚动手势或显著向上滚轮时才允许脱锁进入 .readingHistory
            let effectiveUserScrolling = isUserScrolling || upwardDelta > LunaChatCollectionAnchorPolicy
                .leaveBottomUpwardDelta
            guard effectiveUserScrolling || focusState != .followingBottom else { return }
            let next = LunaChatCollectionAnchorPolicy.nextFocusStateOnUserScroll(
                current: focusState,
                distanceFromBottom: new.distanceFromBottom,
                upwardDelta: upwardDelta,
                isUserInteracting: effectiveUserScrolling,
                isSettled: !effectiveUserScrolling
            )
            applyFocusStateIfChanged(next)
        }

        private func applyFocusStateIfChanged(_ next: LunaChatScrollFocusState) {
            guard next != focusState else { return }
            focusState = next
            if next == .followingBottom { onReattachedToBottom() }
        }
    }
#endif
