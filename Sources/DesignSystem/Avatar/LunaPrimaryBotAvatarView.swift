import SwiftUI

// MARK: - 纯 SwiftUI 原生矢量多状态主 Bot 动态头像（4 套皮肤 + 5 态动效 + 暂停零耗电）

public struct LunaPrimaryBotAvatarView: View {
    public let skin: BotAvatarSkin, state: BotAvatarState
    public var size: CGFloat = 40, animated = true, showStatusRing = true

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var idleEnteredAt = Date()
    @State private var isIdleSleeping = false

    public init(skin: BotAvatarSkin = .mochi, state: BotAvatarState = .idle, size: CGFloat = 40, animated: Bool = true, showStatusRing: Bool = true) {
        self.skin = skin; self.state = state; self.size = size; self.animated = animated; self.showStatusRing = showStatusRing
    }

    private var isPaused: Bool {
        !animated || reduceMotion || scenePhase != .active || (state == .idle && isIdleSleeping)
    }
    private var frameInterval: TimeInterval {
        let lp = ProcessInfo.processInfo.isLowPowerModeEnabled
        switch state {
        case .idle: return lp ? (1.0 / 8.0) : (1.0 / 16.0)
        case .thinking: return lp ? (1.0 / 12.0) : (1.0 / 24.0)
        case .delegating, .working, .done: return lp ? (1.0 / 15.0) : (1.0 / 30.0)
        }
    }

    public var body: some View {
        Group {
            if isPaused {
                Canvas { ctx, sz in drawAvatar(in: &ctx, canvasSize: sz, time: 0.0) }
                    .frame(width: size, height: size)
            } else {
                TimelineView(.animation(minimumInterval: frameInterval, paused: false)) { timeline in
                    let t = timeline.date.timeIntervalSinceReferenceDate
                    Canvas { ctx, sz in drawAvatar(in: &ctx, canvasSize: sz, time: t) }.frame(width: size, height: size)
                }
            }
        }
        .task(id: state) {
            if state == .idle {
                idleEnteredAt = Date()
                isIdleSleeping = false
                try? await Task.sleep(for: .seconds(15))
                if !Task.isCancelled && state == .idle {
                    isIdleSleeping = true
                }
            } else {
                isIdleSleeping = false
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(skin.displayName)，当前\(state.displayName)")
    }

    // MARK: - 主绘制入口 & 律动计算

    private struct BodyMotion { var offsetX: CGFloat = 0, offsetY: CGFloat = 0, rotationDeg: Double = 0, scaleX: CGFloat = 1, scaleY: CGFloat = 1 }

    private func drawAvatar(in ctx: inout GraphicsContext, canvasSize: CGSize, time t: TimeInterval) {
        let s = min(canvasSize.width, canvasSize.height), center = CGPoint(x: canvasSize.width * 0.5, y: canvasSize.height * 0.5), showProps = s > 36
        drawBackdrop(in: &ctx, center: center, size: s, time: t)
        if showProps && state == .delegating { drawDelegatingWaves(in: &ctx, center: center, size: s, time: t) }

        let m = bodyMotion(for: state, time: t, size: s)
        var bodyCtx = ctx
        bodyCtx.translateBy(x: center.x + m.offsetX, y: center.y + m.offsetY)
        bodyCtx.rotate(by: .degrees(m.rotationDeg))
        bodyCtx.scaleBy(x: m.scaleX, y: m.scaleY)
        let blink = blinkFactor(state: state, time: t)

        switch skin {
        case .mochi: drawMochiSkin(in: &bodyCtx, size: s, time: t, blink: blink, showProps: showProps)
        case .kitty: drawKittySkin(in: &bodyCtx, size: s, time: t, blink: blink, showProps: showProps)
        case .miniBot: drawMiniBotSkin(in: &bodyCtx, size: s, time: t, blink: blink, showProps: showProps)
        case .crescent: drawCrescentSkin(in: &bodyCtx, size: s, time: t, blink: blink, showProps: showProps)
        }

        guard showProps else { return }
        switch state {
        case .idle: break
        case .thinking: drawThinkingBubbles(in: &ctx, center: center, size: s, time: t)
        case .delegating: drawPaperPlane(in: &ctx, center: center, size: s, time: t)
        case .working: drawWorkingSparkDots(in: &ctx, center: center, size: s, time: t)
        case .done: drawDoneCelebrationStars(in: &ctx, center: center, size: s, time: t)
        }
    }

    private func bodyMotion(for state: BotAvatarState, time t: TimeInterval, size s: CGFloat) -> BodyMotion {
        guard !isPaused else { return BodyMotion() }
        switch state {
        case .idle:
            let b = sin(t * (2 * .pi / 3.2))
            return BodyMotion(offsetY: CGFloat(-b) * s * 0.028, scaleX: 1 + CGFloat(b) * 0.018, scaleY: 1 - CGFloat(b) * 0.015)
        case .thinking:
            return BodyMotion(offsetY: CGFloat(cos(t * 2.1)) * s * 0.02, rotationDeg: sin(t * 2.1) * 6.0)
        case .delegating:
            let p = sin(t * 4.2)
            return BodyMotion(offsetX: CGFloat(p) * s * 0.025, offsetY: CGFloat(-abs(p)) * s * 0.032, rotationDeg: p * 4.5, scaleX: 1 + CGFloat(max(0, p)) * 0.025, scaleY: 1 - CGFloat(max(0, p)) * 0.02)
        case .working:
            let b = abs(sin(t * 5.5))
            return BodyMotion(offsetY: CGFloat(-b) * s * 0.032 + s * 0.015, rotationDeg: sin(t * 11.0) * 2.4, scaleX: 1 + CGFloat(b) * 0.025, scaleY: 1 - CGFloat(b) * 0.022)
        case .done:
            let h = abs(sin(t * 5.2))
            return BodyMotion(offsetY: CGFloat(-h) * s * 0.085, rotationDeg: sin(t * 5.2) * 5.5, scaleX: 1.02 - CGFloat(h) * 0.04, scaleY: 1 + CGFloat(h) * 0.055)
        }
    }

    private func blinkFactor(state: BotAvatarState, time t: TimeInterval) -> CGFloat {
        guard !isPaused, state != .done else { return 0 }
        let cycle = t.truncatingRemainder(dividingBy: 4.4)
        func pulse(_ start: Double, _ dur: Double = 0.16) -> CGFloat {
            (cycle >= start && cycle <= start + dur) ? CGFloat(sin((cycle - start) / dur * .pi)) : 0
        }
        return max(pulse(3.6), (Int(t / 4.4) % 2 == 0) ? pulse(3.84, 0.14) : 0)
    }

    private func drawBackdrop(in ctx: inout GraphicsContext, center: CGPoint, size s: CGFloat, time t: TimeInterval) {
        let r = s * 0.48, rect = CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2)
        let tint = state == .idle ? skin.previewTint : state.accentColor
        let glow = isPaused ? 0.5 : (0.5 + 0.5 * sin(t * (state == .idle ? 2.0 : 4.5)))
        ctx.fill(Path(ellipseIn: rect), with: .radialGradient(Gradient(colors: [tint.opacity(0.22 + glow * 0.08), tint.opacity(0.08)]), center: center, startRadius: s * 0.06, endRadius: r))
        guard showStatusRing else { return }
        let rw = max(1.0, s * 0.036), ringRect = rect.insetBy(dx: rw * 0.5, dy: rw * 0.5)
        ctx.stroke(Path(ellipseIn: ringRect), with: .color(tint.opacity(state == .idle ? 0.34 : (0.58 + glow * 0.28))), lineWidth: rw)
        if state == .thinking && !isPaused {
            let deg = (t * 140).truncatingRemainder(dividingBy: 360)
            var arc = Path(); arc.addArc(center: center, radius: ringRect.width * 0.5, startAngle: .degrees(deg), endAngle: .degrees(deg + 85), clockwise: false)
            ctx.stroke(arc, with: .color(tint.opacity(0.92)), style: StrokeStyle(lineWidth: rw * 1.15, lineCap: .round))
        }
    }

    private func drawWorkingPaws(in ctx: inout GraphicsContext, size s: CGFloat, time t: TimeInterval, spreadX: CGFloat, baseY: CGFloat, pawR: CGFloat, heightRatio: CGFloat, lift: CGFloat, fill: Color, stroke: Color? = nil, cornerRatio: CGFloat? = nil) {
        let tap = isPaused ? 0 : sin(t * 14.0)
        for (px, dy) in [(-spreadX, CGFloat(max(0, tap)) * lift), (spreadX, CGFloat(max(0, -tap)) * lift)] {
            let r = CGRect(x: px - pawR, y: baseY + dy, width: pawR * 2, height: pawR * heightRatio)
            let p = cornerRatio.map { Path(roundedRect: r, cornerRadius: pawR * $0) } ?? Path(ellipseIn: r)
            ctx.fill(p, with: .color(fill))
            if let stroke { ctx.stroke(p, with: .color(stroke), lineWidth: max(0.7, s * 0.018)) }
        }
    }

    // MARK: - 4 套可爱矢量皮肤

    private func drawMochiSkin(in ctx: inout GraphicsContext, size s: CGFloat, time t: TimeInterval, blink: CGFloat, showProps: Bool) {
        let w = s * 0.68, h = s * 0.60, rect = CGRect(x: -w * 0.5, y: -h * 0.46, width: w, height: h)
        var body = Path(); body.addRoundedRect(in: rect, cornerSize: CGSize(width: w * 0.46, height: h * 0.46))
        ctx.fill(body, with: .linearGradient(Gradient(colors: [Color(red: 1, green: 0.99, blue: 0.98), Color(red: 0.94, green: 0.96, blue: 1), Color(red: 0.87, green: 0.92, blue: 1)]), startPoint: CGPoint(x: 0, y: rect.minY), endPoint: CGPoint(x: 0, y: rect.maxY)))
        ctx.stroke(body, with: .color(Color(red: 0.58, green: 0.72, blue: 0.95).opacity(0.42)), lineWidth: max(0.8, s * 0.022))
        ctx.fill(Path(ellipseIn: CGRect(x: -w * 0.22, y: rect.minY + h * 0.10, width: w * 0.30, height: h * 0.13)), with: .color(.white.opacity(0.82)))
        drawCuteFace(in: &ctx, centerY: rect.midY + h * 0.03, eyeSpread: w * 0.22, eyeSize: s * 0.088, eyeColor: Color(red: 0.18, green: 0.22, blue: 0.34), cheekColor: Color(red: 1, green: 0.58, blue: 0.68), blink: blink, time: t, size: s, catMouth: false)
        if state == .working && showProps {
            let pawR = s * 0.072
            drawWorkingPaws(in: &ctx, size: s, time: t, spreadX: w * 0.23, baseY: rect.maxY - pawR * 1.1, pawR: pawR, heightRatio: 1.7, lift: s * 0.045, fill: .white, stroke: Color(red: 0.62, green: 0.75, blue: 0.95).opacity(0.55))
        }
    }

    private func drawKittySkin(in ctx: inout GraphicsContext, size s: CGFloat, time t: TimeInterval, blink: CGFloat, showProps: Bool) {
        let w = s * 0.64, h = s * 0.56, headRect = CGRect(x: -w * 0.5, y: -h * 0.40, width: w, height: h)
        let earTwitch = isPaused ? 0.0 : sin(t * (state == .idle ? 1.8 : 6.0)) * 0.06
        for side in [-1.0 as CGFloat, 1.0] {
            var ear = Path()
            ear.move(to: CGPoint(x: side * w * 0.44, y: headRect.minY + h * 0.26))
            ear.addQuadCurve(to: CGPoint(x: side * (w * 0.40 + CGFloat(earTwitch) * s * side), y: headRect.minY - h * 0.26), control: CGPoint(x: side * w * 0.48, y: headRect.minY - h * 0.05))
            ear.addQuadCurve(to: CGPoint(x: side * w * 0.14, y: headRect.minY + h * 0.06), control: CGPoint(x: side * w * 0.24, y: headRect.minY - h * 0.16))
            ear.closeSubpath()
            ctx.fill(ear, with: .color(Color(red: 1, green: 0.95, blue: 0.89)))
            ctx.stroke(ear, with: .color(Color(red: 0.90, green: 0.68, blue: 0.50).opacity(0.5)), lineWidth: max(0.8, s * 0.02))
            var inner = Path()
            inner.move(to: CGPoint(x: side * w * 0.36, y: headRect.minY + h * 0.18)); inner.addLine(to: CGPoint(x: side * w * 0.34, y: headRect.minY - h * 0.13)); inner.addLine(to: CGPoint(x: side * w * 0.19, y: headRect.minY + h * 0.05)); inner.closeSubpath()
            ctx.fill(inner, with: .color(Color(red: 1, green: 0.72, blue: 0.77).opacity(0.85)))
        }
        let head = Path(ellipseIn: headRect)
        ctx.fill(head, with: .linearGradient(Gradient(colors: [Color(red: 1, green: 0.98, blue: 0.95), Color(red: 1, green: 0.93, blue: 0.86)]), startPoint: CGPoint(x: 0, y: headRect.minY), endPoint: CGPoint(x: 0, y: headRect.maxY)))
        ctx.stroke(head, with: .color(Color(red: 0.88, green: 0.67, blue: 0.49).opacity(0.45)), lineWidth: max(0.8, s * 0.02))
        for dx in [-w * 0.08, 0, w * 0.08] {
            var st = Path(); st.move(to: CGPoint(x: dx, y: headRect.minY + h * 0.03)); st.addLine(to: CGPoint(x: dx, y: headRect.minY + h * 0.03 + (dx == 0 ? h * 0.12 : h * 0.09)))
            ctx.stroke(st, with: .color(Color(red: 0.94, green: 0.66, blue: 0.42).opacity(0.55)), style: StrokeStyle(lineWidth: max(1, s * 0.028), lineCap: .round))
        }
        drawCuteFace(in: &ctx, centerY: headRect.midY + h * 0.04, eyeSpread: w * 0.21, eyeSize: s * 0.092, eyeColor: Color(red: 0.24, green: 0.18, blue: 0.16), cheekColor: Color(red: 1, green: 0.56, blue: 0.62), blink: blink, time: t, size: s, catMouth: true)
        let bowY = headRect.maxY + s * 0.015, bowW = s * 0.11, bowH = s * 0.06
        for side in [-1.0 as CGFloat, 1.0] {
            var b = Path(); b.move(to: CGPoint(x: 0, y: bowY)); b.addLine(to: CGPoint(x: side * bowW, y: bowY - bowH)); b.addLine(to: CGPoint(x: side * bowW, y: bowY + bowH)); b.closeSubpath()
            ctx.fill(b, with: .color(Color(red: 0.30, green: 0.58, blue: 0.96)))
        }
        ctx.fill(Path(ellipseIn: CGRect(x: -s * 0.03, y: bowY - s * 0.03, width: s * 0.06, height: s * 0.06)), with: .color(Color(red: 0.20, green: 0.45, blue: 0.85)))
        if state == .working && showProps {
            let pawR = s * 0.068
            drawWorkingPaws(in: &ctx, size: s, time: t, spreadX: w * 0.28, baseY: headRect.maxY - pawR * 0.4, pawR: pawR, heightRatio: 1.65, lift: s * 0.045, fill: Color(red: 1, green: 0.96, blue: 0.91), stroke: Color(red: 0.88, green: 0.67, blue: 0.49).opacity(0.5))
        }
    }

    private func drawMiniBotSkin(in ctx: inout GraphicsContext, size s: CGFloat, time t: TimeInterval, blink: CGFloat, showProps: Bool) {
        let w = s * 0.64, h = s * 0.54, headRect = CGRect(x: -w * 0.5, y: -h * 0.38, width: w, height: h)
        let antSway = isPaused ? 0 : CGFloat(sin(t * (state == .delegating ? 10 : 3.0))) * s * 0.035
        let antTip = CGPoint(x: antSway, y: headRect.minY - s * 0.14)
        var stem = Path(); stem.move(to: CGPoint(x: 0, y: headRect.minY)); stem.addQuadCurve(to: antTip, control: CGPoint(x: antSway * 0.4, y: headRect.minY - s * 0.07))
        ctx.stroke(stem, with: .color(Color(red: 0.54, green: 0.72, blue: 0.90)), style: StrokeStyle(lineWidth: max(1.4, s * 0.038), lineCap: .round))
        let orbR = s * 0.056
        ctx.fill(Path(ellipseIn: CGRect(x: antTip.x - orbR, y: antTip.y - orbR, width: orbR * 2, height: orbR * 2)), with: .color(state == .idle ? Color(red: 0.35, green: 0.78, blue: 0.98) : state.accentColor))
        ctx.fill(Path(ellipseIn: CGRect(x: antTip.x - orbR * 0.45, y: antTip.y - orbR * 0.55, width: orbR * 0.6, height: orbR * 0.5)), with: .color(.white.opacity(0.75)))
        let earW = s * 0.075, earH = h * 0.40
        for ex in [headRect.minX - earW * 0.65, headRect.maxX - earW * 0.35] {
            ctx.fill(Path(roundedRect: CGRect(x: ex, y: headRect.midY - earH * 0.5, width: earW, height: earH), cornerRadius: earW * 0.5), with: .color(Color(red: 0.48, green: 0.76, blue: 0.98)))
        }
        let shell = Path(roundedRect: headRect, cornerRadius: s * 0.18)
        ctx.fill(shell, with: .linearGradient(Gradient(colors: [Color(red: 0.99, green: 1, blue: 1), Color(red: 0.89, green: 0.95, blue: 1), Color(red: 0.78, green: 0.89, blue: 0.99)]), startPoint: CGPoint(x: 0, y: headRect.minY), endPoint: CGPoint(x: 0, y: headRect.maxY)))
        ctx.stroke(shell, with: .color(Color(red: 0.46, green: 0.70, blue: 0.92).opacity(0.55)), lineWidth: max(0.9, s * 0.024))
        let visorRect = headRect.insetBy(dx: w * 0.12, dy: h * 0.16)
        ctx.fill(Path(roundedRect: visorRect, cornerRadius: s * 0.11), with: .linearGradient(Gradient(colors: [Color(red: 0.10, green: 0.15, blue: 0.25), Color(red: 0.16, green: 0.22, blue: 0.36)]), startPoint: CGPoint(x: 0, y: visorRect.minY), endPoint: CGPoint(x: 0, y: visorRect.maxY)))
        let ledColor: Color = switch state {
        case .idle: Color(red: 0.40, green: 0.92, blue: 1); case .thinking: Color(red: 0.74, green: 0.68, blue: 1)
        case .delegating: Color(red: 0.35, green: 0.95, blue: 0.92); case .working: Color(red: 1, green: 0.78, blue: 0.36); case .done: Color(red: 0.42, green: 0.96, blue: 0.64)
        }
        drawCuteFace(in: &ctx, centerY: visorRect.midY, eyeSpread: visorRect.width * 0.23, eyeSize: s * 0.082, eyeColor: ledColor, cheekColor: Color(red: 1, green: 0.48, blue: 0.66), blink: blink, time: t, size: s, catMouth: false, isLED: true)
        ctx.fill(Path(ellipseIn: CGRect(x: visorRect.minX + visorRect.width * 0.10, y: visorRect.minY + visorRect.height * 0.12, width: visorRect.width * 0.22, height: visorRect.height * 0.14)), with: .color(.white.opacity(0.18)))
        if state == .working && showProps {
            let pawR = s * 0.062
            drawWorkingPaws(in: &ctx, size: s, time: t, spreadX: w * 0.22, baseY: headRect.maxY - pawR * 0.15, pawR: pawR, heightRatio: 1.45, lift: s * 0.04, fill: Color(red: 0.56, green: 0.80, blue: 0.99), cornerRatio: 0.6)
        }
    }

    private func drawCrescentSkin(in ctx: inout GraphicsContext, size s: CGFloat, time t: TimeInterval, blink: CGFloat, showProps: Bool) {
        let r = s * 0.33
        var moon = Path()
        moon.addArc(center: CGPoint(x: -s * 0.02, y: 0), radius: r, startAngle: .degrees(38), endAngle: .degrees(322), clockwise: false)
        moon.addQuadCurve(to: CGPoint(x: -s * 0.02 + r * cos(38 * .pi / 180), y: r * sin(38 * .pi / 180)), control: CGPoint(x: s * 0.06, y: 0))
        moon.closeSubpath()
        ctx.fill(moon, with: .linearGradient(Gradient(colors: [Color(red: 1, green: 0.95, blue: 0.72), Color(red: 1, green: 0.82, blue: 0.42), Color(red: 0.98, green: 0.70, blue: 0.34)]), startPoint: CGPoint(x: -r, y: -r), endPoint: CGPoint(x: r, y: r)))
        ctx.stroke(moon, with: .color(Color(red: 0.94, green: 0.64, blue: 0.22).opacity(0.45)), lineWidth: max(0.8, s * 0.022))
        let starFloat = isPaused ? 0 : CGFloat(sin(t * 3.4)) * s * 0.025
        drawFourPointStar(in: &ctx, center: CGPoint(x: s * 0.21, y: -s * 0.16 + starFloat), radius: s * 0.075, color: Color(red: 1, green: 0.88, blue: 0.42))
        var faceCtx = ctx; faceCtx.translateBy(x: -s * 0.07, y: s * 0.02)
        drawCuteFace(in: &faceCtx, centerY: 0, eyeSpread: s * 0.105, eyeSize: s * 0.076, eyeColor: Color(red: 0.30, green: 0.20, blue: 0.12), cheekColor: Color(red: 1, green: 0.54, blue: 0.50), blink: blink, time: t, size: s, catMouth: false)
        if state == .working && showProps {
            let twinkle = isPaused ? 1.0 : (0.65 + 0.35 * sin(t * 10.0))
            drawFourPointStar(in: &ctx, center: CGPoint(x: s * 0.24, y: s * 0.15), radius: s * 0.055 * CGFloat(twinkle), color: Color(red: 0.98, green: 0.66, blue: 0.28))
        }
    }

    // MARK: - 通用萌系五官与前景道具

    private func drawCuteFace(in ctx: inout GraphicsContext, centerY: CGFloat, eyeSpread: CGFloat, eyeSize: CGFloat, eyeColor: Color, cheekColor: Color, blink: CGFloat, time t: TimeInterval, size s: CGFloat, catMouth: Bool, isLED: Bool = false) {
        let eyeY = centerY - s * 0.02, cheekAlpha = state == .done ? 0.58 : (isLED ? 0.34 : 0.40), cheekW = s * 0.095, cheekH = s * 0.055
        for cx in [-eyeSpread - s * 0.04, eyeSpread + s * 0.04] {
            ctx.fill(Path(ellipseIn: CGRect(x: cx - cheekW * 0.5, y: eyeY + s * 0.065, width: cheekW, height: cheekH)), with: .color(cheekColor.opacity(cheekAlpha)))
        }
        switch state {
        case .done:
            for ex in [-eyeSpread, eyeSpread] {
                var arc = Path(); arc.move(to: CGPoint(x: ex - eyeSize * 0.65, y: eyeY + eyeSize * 0.2))
                arc.addQuadCurve(to: CGPoint(x: ex + eyeSize * 0.65, y: eyeY + eyeSize * 0.2), control: CGPoint(x: ex, y: eyeY - eyeSize * 0.68))
                ctx.stroke(arc, with: .color(eyeColor), style: StrokeStyle(lineWidth: max(1.4, s * 0.042), lineCap: .round))
            }
        case .thinking:
            let lx = isPaused ? eyeSize * 0.18 : CGFloat(sin(t * 2.0)) * eyeSize * 0.22
            for ex in [-eyeSpread, eyeSpread] { drawSingleEye(in: &ctx, x: ex + lx, y: eyeY - eyeSize * 0.22, eyeSize: eyeSize, blink: blink, eyeColor: eyeColor, isLED: isLED) }
        case .working:
            let sx = isPaused ? 0 : CGFloat(sin(t * 7.5)) * eyeSize * 0.22
            for ex in [-eyeSpread, eyeSpread] { drawSingleEye(in: &ctx, x: ex + sx, y: eyeY, eyeSize: eyeSize, blink: max(blink, 0.22), eyeColor: eyeColor, isLED: isLED) }
        case .delegating:
            for ex in [-eyeSpread, eyeSpread] { drawSingleEye(in: &ctx, x: ex, y: eyeY - eyeSize * 0.06, eyeSize: eyeSize * 1.1, blink: blink, eyeColor: eyeColor, isLED: isLED) }
        case .idle:
            for ex in [-eyeSpread, eyeSpread] { drawSingleEye(in: &ctx, x: ex, y: eyeY, eyeSize: eyeSize, blink: blink, eyeColor: eyeColor, isLED: isLED) }
        }
        let mouthY = eyeY + s * 0.095, ms = max(1.1, s * 0.032)
        switch state {
        case .thinking:
            let r = s * 0.028; ctx.fill(Path(ellipseIn: CGRect(x: -r, y: mouthY - r * 0.6, width: r * 2, height: r * 1.6)), with: .color(eyeColor.opacity(0.85)))
        case .done:
            let mw = s * 0.085; var sm = Path(); sm.move(to: CGPoint(x: -mw, y: mouthY - s * 0.01)); sm.addQuadCurve(to: CGPoint(x: mw, y: mouthY - s * 0.01), control: CGPoint(x: 0, y: mouthY + s * 0.095)); sm.closeSubpath()
            ctx.fill(sm, with: .color(isLED ? eyeColor : Color(red: 0.96, green: 0.42, blue: 0.50)))
        case .delegating:
            let r = s * 0.034; ctx.stroke(Path(ellipseIn: CGRect(x: -r, y: mouthY - r * 0.7, width: r * 2, height: r * 1.6)), with: .color(eyeColor), lineWidth: ms)
        case .idle, .working:
            if catMouth {
                let mw = s * 0.068; var c = Path(); c.move(to: CGPoint(x: -mw, y: mouthY))
                c.addQuadCurve(to: CGPoint(x: 0, y: mouthY - s * 0.01), control: CGPoint(x: -mw * 0.5, y: mouthY + s * 0.05))
                c.addQuadCurve(to: CGPoint(x: mw, y: mouthY), control: CGPoint(x: mw * 0.5, y: mouthY + s * 0.05))
                ctx.stroke(c, with: .color(eyeColor), style: StrokeStyle(lineWidth: ms, lineCap: .round, lineJoin: .round))
            } else {
                let mw = state == .working ? s * 0.048 : s * 0.064; var sm = Path(); sm.move(to: CGPoint(x: -mw, y: mouthY - s * 0.005))
                sm.addQuadCurve(to: CGPoint(x: mw, y: mouthY - s * 0.005), control: CGPoint(x: 0, y: mouthY + (state == .working ? s * 0.02 : s * 0.05)))
                ctx.stroke(sm, with: .color(eyeColor), style: StrokeStyle(lineWidth: ms, lineCap: .round))
            }
        }
    }

    private func drawSingleEye(in ctx: inout GraphicsContext, x: CGFloat, y: CGFloat, eyeSize: CGFloat, blink: CGFloat, eyeColor: Color, isLED: Bool) {
        let open = max(0.14, 1.0 - blink * 0.92), eh = eyeSize * open
        ctx.fill(Path(ellipseIn: CGRect(x: x - eyeSize * 0.5, y: y - eh * 0.5, width: eyeSize, height: eh)), with: .color(eyeColor))
        if open > 0.45 && !isLED {
            let hl = eyeSize * 0.34
            ctx.fill(Path(ellipseIn: CGRect(x: x - eyeSize * 0.24, y: y - eh * 0.30, width: hl, height: hl)), with: .color(.white.opacity(0.92)))
        }
    }

    private func drawThinkingBubbles(in ctx: inout GraphicsContext, center: CGPoint, size s: CGFloat, time t: TimeInterval) {
        let tint = BotAvatarState.thinking.accentColor, phase = isPaused ? 0.5 : t * 2.6
        for d in [(0.24 as CGFloat, -0.22 as CGFloat, 0.032 as CGFloat, 0.0), (0.32, -0.30, 0.044, 0.9), (0.38, -0.39, 0.058, 1.8)] {
            let bob = isPaused ? 0 : CGFloat(sin(phase + d.3)) * s * 0.02, r = s * d.2
            let rect = CGRect(x: center.x + s * d.0 - r, y: center.y + s * d.1 + bob - r, width: r * 2, height: r * 2)
            ctx.fill(Path(ellipseIn: rect), with: .color(.white.opacity(0.92)))
            ctx.stroke(Path(ellipseIn: rect), with: .color(tint.opacity(isPaused ? 0.85 : (0.55 + 0.40 * sin(phase + d.3)))), lineWidth: max(1, s * 0.022))
        }
    }

    private func drawDelegatingWaves(in ctx: inout GraphicsContext, center: CGPoint, size s: CGFloat, time t: TimeInterval) {
        let tint = BotAvatarState.delegating.accentColor
        for i in 0..<2 {
            let p = isPaused ? (Double(i) * 0.4 + 0.3) : (t * 0.95 + Double(i) * 0.5).truncatingRemainder(dividingBy: 1.0)
            let r = s * (0.30 + CGFloat(p) * 0.19)
            ctx.stroke(Path(ellipseIn: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2)), with: .color(tint.opacity(max(0, (1.0 - p) * 0.55))), lineWidth: max(1, s * 0.024))
        }
    }

    private func drawPaperPlane(in ctx: inout GraphicsContext, center: CGPoint, size s: CGFloat, time t: TimeInterval) {
        let p = isPaused ? 0.45 : (t * 0.85).truncatingRemainder(dividingBy: 1.0)
        let alpha = p < 0.15 ? (p / 0.15) : (p > 0.8 ? (1.0 - p) / 0.2 : 1.0), ps = s * 0.13
        let pos = CGPoint(x: center.x + s * (0.12 + CGFloat(p) * 0.28), y: center.y - s * (0.14 + CGFloat(p) * 0.24 + CGFloat(sin(p * .pi)) * 0.05))
        var plane = Path()
        plane.move(to: CGPoint(x: pos.x + ps * 0.65, y: pos.y - ps * 0.42)); plane.addLine(to: CGPoint(x: pos.x - ps * 0.55, y: pos.y - ps * 0.02))
        plane.addLine(to: CGPoint(x: pos.x - ps * 0.06, y: pos.y + ps * 0.16)); plane.addLine(to: CGPoint(x: pos.x + ps * 0.12, y: pos.y + ps * 0.52)); plane.closeSubpath()
        ctx.fill(plane, with: .color(.white.opacity(alpha)))
        ctx.stroke(plane, with: .color(BotAvatarState.delegating.accentColor.opacity(alpha)), style: StrokeStyle(lineWidth: max(1, s * 0.022), lineJoin: .round))
    }

    private func drawWorkingSparkDots(in ctx: inout GraphicsContext, center: CGPoint, size s: CGFloat, time t: TimeInterval) {
        let colors = [Color(red: 1, green: 0.64, blue: 0.26), Color(red: 0.34, green: 0.74, blue: 0.98), Color(red: 0.66, green: 0.52, blue: 0.98)]
        for i in 0..<3 {
            let lift = CGFloat(abs(sin((isPaused ? 0 : t * 5.2) + Double(i) * 1.15))) * s * 0.06, r = s * 0.030
            let px = center.x + CGFloat(sin(-0.75 + Double(i) * 0.75)) * s * 0.36, py = center.y - s * 0.32 - lift
            ctx.fill(Path(ellipseIn: CGRect(x: px - r, y: py - r, width: r * 2, height: r * 2)), with: .color(colors[i].opacity(0.92)))
        }
    }

    private func drawDoneCelebrationStars(in ctx: inout GraphicsContext, center: CGPoint, size s: CGFloat, time t: TimeInterval) {
        let palette = [Color(red: 1, green: 0.78, blue: 0.24), Color(red: 1, green: 0.48, blue: 0.64), Color(red: 0.30, green: 0.84, blue: 0.58), Color(red: 0.42, green: 0.70, blue: 1)]
        for (idx, c) in [(-0.34 as CGFloat, -0.30 as CGFloat, 0.062 as CGFloat), (0.35, -0.28, 0.068), (-0.14, -0.40, 0.050), (0.16, -0.39, 0.054)].enumerated() {
            let pulse = isPaused ? 1.0 : (0.72 + 0.32 * sin(t * 7.0 + Double(idx) * 1.4))
            drawFourPointStar(in: &ctx, center: CGPoint(x: center.x + s * c.0, y: center.y + s * c.1), radius: s * c.2 * CGFloat(pulse), color: palette[idx])
        }
    }

    private func drawFourPointStar(in ctx: inout GraphicsContext, center: CGPoint, radius r: CGFloat, color: Color) {
        var path = Path(); let inner = r * 0.32
        path.move(to: CGPoint(x: center.x, y: center.y - r))
        path.addQuadCurve(to: CGPoint(x: center.x + r, y: center.y), control: CGPoint(x: center.x + inner, y: center.y - inner))
        path.addQuadCurve(to: CGPoint(x: center.x, y: center.y + r), control: CGPoint(x: center.x + inner, y: center.y + inner))
        path.addQuadCurve(to: CGPoint(x: center.x - r, y: center.y), control: CGPoint(x: center.x - inner, y: center.y + inner))
        path.addQuadCurve(to: CGPoint(x: center.x, y: center.y - r), control: CGPoint(x: center.x - inner, y: center.y - inner))
        path.closeSubpath()
        ctx.fill(path, with: .color(color))
    }
}
