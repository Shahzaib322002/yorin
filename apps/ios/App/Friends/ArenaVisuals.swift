import SwiftUI

// The Arena's game look: tier badges, level rings, the dark lobby panel, glow and shimmer.
// Every animation stops (or becomes a fade) with Reduce Motion on.

extension ArenaTier {
    var color: Color {
        Color(hex: hex)
    }

    /// Light top to deep bottom, as a minted medal.
    var colors: [Color] {
        switch self {
        case .legend: [Color(hex: 0xB06BFF), Color(hex: 0xFF5FA2)]
        default: [color.blended(with: .white, ratio: 0.35), color, color.blended(with: .black, ratio: 0.35)]
        }
    }

    /// The tier colour as text on a theme card: deepened on light cards so Silver stays legible.
    func textColor(dark: Bool) -> Color {
        dark ? color : color.blended(with: .black, ratio: self == .silver ? 0.5 : 0.3)
    }

    var gradient: LinearGradient {
        LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

extension Color {
    /// This colour lifted until it glows on the Arena's dark panel (some themes' accents are
    /// near black).
    var arenaVivid: Color {
        contrastRatio(with: Color(hex: 0x14112A)) >= 4 ? self : blended(with: .white, ratio: 0.45)
    }
}

/// A flat-topped hexagon, the badge's shape.
struct HexagonShape: InsettableShape {
    var inset: CGFloat = 0

    func path(in rect: CGRect) -> Path {
        let rect = rect.insetBy(dx: inset, dy: inset)
        let radius = min(rect.width, rect.height) / 2
        let center = CGPoint(x: rect.midX, y: rect.midY)
        var path = Path()
        for index in 0 ..< 6 {
            let angle = Angle.degrees(Double(index) * 60 - 90).radians
            let point = CGPoint(x: center.x + radius * cos(angle), y: center.y + radius * sin(angle))
            if index == 0 {
                path.move(to: point)
            } else {
                path.addLine(to: point)
            }
        }
        path.closeSubpath()
        return path
    }

    func inset(by amount: CGFloat) -> HexagonShape {
        HexagonShape(inset: inset + amount)
    }
}

/// A season tier badge: a minted hexagon with the tier's symbol; Legend shimmers.
struct TierBadge: View {
    let tier: ArenaTier
    var size: CGFloat = 28
    var glow = true

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            HexagonShape().fill(tier.gradient)
            if tier == .legend, !reduceMotion {
                TimelineView(.animation) { context in
                    let turn = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 4) / 4
                    HexagonShape().fill(AngularGradient(
                        colors: [
                            Color(hex: 0x8F5BFF),
                            Color(hex: 0xFF5FA2),
                            Color(hex: 0xFFC46B),
                            Color(hex: 0x8F5BFF),
                        ],
                        center: .center,
                        angle: .degrees(turn * 360)
                    ))
                }
            }
            HexagonShape().inset(by: size * 0.09).strokeBorder(.white.opacity(0.55), lineWidth: max(1, size / 22))
            HexagonShape().strokeBorder(.black.opacity(0.18), lineWidth: max(0.5, size / 40))
            Image(systemName: tier.symbol)
                .font(.system(size: size * 0.4, weight: .heavy))
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.35), radius: size / 30, y: size / 40)
        }
        .frame(width: size, height: size * 1.06)
        .shimmer(active: tier >= .platinum, duration: tier == .legend ? 1.8 : 3.2)
        .shadow(color: glow ? tier.color.opacity(0.55) : .clear, radius: size / 5)
        .accessibilityElement()
        .accessibilityLabel("\(tier.name) tier")
    }
}

/// A progress ring with a bright head, around whatever is inside.
struct LevelRing<Content: View>: View {
    let progress: Double
    var color: Color
    var lineWidth: CGFloat = 4
    @ViewBuilder var content: Content

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown: Double = 0

    var body: some View {
        ZStack {
            Circle().stroke(.white.opacity(0.16), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: max(shown, 0.001))
                .stroke(
                    AngularGradient(
                        colors: [color.opacity(0.55), color, color.blended(with: .white, ratio: 0.5)],
                        center: .center,
                        startAngle: .degrees(0),
                        endAngle: .degrees(360 * max(shown, 0.01))
                    ),
                    style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
                .shadow(color: color.opacity(0.7), radius: lineWidth)
            content.padding(lineWidth * 1.6)
        }
        .onAppear { animate(to: progress) }
        .onChange(of: progress) { _, new in animate(to: new) }
    }

    private func animate(to value: Double) {
        if reduceMotion {
            shown = value
        } else {
            withAnimation(.spring(response: 1.1, dampingFraction: 0.85).delay(0.1)) { shown = value }
        }
    }
}

/// A player's face for the Arena: avatar in a level ring, tier badge, level pill.
struct ArenaAvatar: View {
    let player: ArenaPlayer
    var size: CGFloat = 64
    var color: Color
    var glowing = false
    /// Today's leader wears a crown.
    var crowned = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pulse = false

    var body: some View {
        LevelRing(progress: player.level.progress, color: color, lineWidth: max(3, size / 16)) {
            FriendsAvatar(name: player.name, url: player.avatarURL, size: size, color: color)
        }
        .frame(width: size + max(3, size / 16) * 3.2, height: size + max(3, size / 16) * 3.2)
        .background {
            if glowing {
                Circle()
                    .fill(RadialGradient(
                        colors: [color.opacity(0.75), .clear],
                        center: .center,
                        startRadius: 0,
                        endRadius: size
                    ))
                    .scaleEffect(pulse ? 1.25 : 1.0)
                    .opacity(pulse ? 0.65 : 1)
                    .blur(radius: 6)
            }
        }
        .overlay(alignment: .bottomTrailing) {
            TierBadge(tier: player.tier, size: size * 0.38).offset(x: size * 0.04, y: size * 0.02)
        }
        .overlay(alignment: .bottom) {
            Text("Lv \(player.level.level)")
                .font(.system(size: max(9, size * 0.17), weight: .heavy, design: .rounded).monospacedDigit())
                .foregroundStyle(.white)
                .padding(.horizontal, size * 0.09)
                .padding(.vertical, size * 0.025)
                .background(Capsule().fill(Color(hex: ArenaXP.colorHex)))
                .overlay(Capsule().strokeBorder(.white.opacity(0.6), lineWidth: 1))
                .offset(y: size * 0.12)
        }
        .overlay(alignment: .top) {
            if crowned {
                Text("👑")
                    .font(.system(size: max(12, size * 0.32)))
                    .rotationEffect(.degrees(-12))
                    .offset(x: -size * 0.12, y: -size * 0.2)
                    .transition(.scale.combined(with: .opacity))
            }
        }
        .onAppear {
            guard glowing, !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 1.4).repeatForever(autoreverses: true)) { pulse = true }
        }
        .accessibilityHidden(true)
    }
}

/// The Arena's dark lobby panel: a deep gradient with each side lit in a player's colour.
struct ArenaPanelBackground: View {
    var left: Color
    var right: Color
    var cornerRadius: CGFloat = 26

    @Environment(\.palette) private var palette

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let base = Color(hex: 0x14112A).blended(with: palette.primary, ratio: 0.12)
        ZStack {
            shape.fill(LinearGradient(
                colors: [base.blended(with: .white, ratio: 0.06), base, base.blended(with: .black, ratio: 0.35)],
                startPoint: .top,
                endPoint: .bottom
            ))
            GeometryReader { proxy in
                let width = proxy.size.width
                ZStack {
                    RadialGradient(
                        colors: [left.opacity(0.55), .clear],
                        center: .init(x: 0.12, y: 0.3),
                        startRadius: 0,
                        endRadius: width * 0.55
                    )
                    RadialGradient(
                        colors: [right.opacity(0.5), .clear],
                        center: .init(x: 0.88, y: 0.3),
                        startRadius: 0,
                        endRadius: width * 0.55
                    )
                    // A faint diagonal light streak across the middle.
                    LinearGradient(
                        colors: [.clear, .white.opacity(0.07), .clear],
                        startPoint: .init(x: 0.3, y: 0),
                        endPoint: .init(x: 0.7, y: 1)
                    )
                }
            }
            .clipShape(shape)
            shape.strokeBorder(
                LinearGradient(
                    colors: [.white.opacity(0.28), .white.opacity(0.04)],
                    startPoint: .top,
                    endPoint: .bottom
                ),
                lineWidth: 1
            )
        }
        .compositingGroup()
        .shadow(color: .black.opacity(0.28), radius: 14, y: 8)
    }
}

/// Today's tug-of-war: your share from the left, theirs from the right, a spark where they meet
/// and a glow on the leader's side.
struct TugOfWarBar: View {
    /// Your share, 0…1.
    let share: Double
    let left: Color
    let right: Color
    /// -1 they lead, 0 tied, 1 you lead.
    let lead: Int
    var height: CGFloat = 14

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = 0.5

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let split = width * min(max(shown, 0.04), 0.96)
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.1))
                HStack(spacing: 0) {
                    side(left, width: split, leading: true)
                    side(right, width: width - split, leading: false)
                }
                .clipShape(Capsule())
                Circle()
                    .fill(.white)
                    .frame(width: height * 1.5, height: height * 1.5)
                    .overlay(Image(systemName: "bolt.fill").font(.system(size: height * 0.8, weight: .black))
                        .foregroundStyle(lead > 0 ? left : lead < 0 ? right : .gray))
                    .shadow(color: .white.opacity(0.9), radius: height * 0.6)
                    .shadow(color: (lead >= 0 ? left : right).opacity(0.9), radius: height)
                    .offset(x: split - height * 0.75)
            }
            .frame(height: height)
            .frame(maxHeight: .infinity)
        }
        .frame(height: height * 1.6)
        .onAppear { move(to: share, delay: 0.25) }
        .onChange(of: share) { _, new in move(to: new, delay: 0) }
    }

    private func side(_ color: Color, width: CGFloat, leading: Bool) -> some View {
        let leads = leading ? lead > 0 : lead < 0
        return Rectangle()
            .fill(LinearGradient(
                colors: leading ? [color.opacity(0.75), color] : [color, color.opacity(0.75)],
                startPoint: .leading,
                endPoint: .trailing
            ))
            .frame(width: max(width, 0))
            .overlay {
                if leads {
                    Rectangle().fill(.clear).shimmer(active: true, duration: 1.6, band: .white.opacity(0.45))
                }
            }
            .shadow(color: leads ? color : .clear, radius: 8)
    }

    private func move(to value: Double, delay: Double) {
        if reduceMotion {
            shown = value
        } else {
            withAnimation(.spring(response: 0.9, dampingFraction: 0.6).delay(delay)) { shown = value }
        }
    }
}

/// A pulsing "LIVE" capsule.
struct LiveBadge: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var on = false

    var body: some View {
        HStack(spacing: 4) {
            Circle().fill(.white).frame(width: 6, height: 6)
                .scaleEffect(on ? 1.35 : 0.8)
                .opacity(on ? 1 : 0.55)
            Text("LIVE").font(.system(size: 10, weight: .black, design: .rounded)).kerning(0.8)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(Capsule().fill(LinearGradient(
            colors: [Color(hex: 0xFF3B5C), Color(hex: 0xFF7A3D)],
            startPoint: .leading,
            endPoint: .trailing
        )))
        .shadow(color: Color(hex: 0xFF3B5C).opacity(on ? 0.85 : 0.35), radius: on ? 7 : 3)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true)) { on = true }
        }
        .accessibilityLabel("Live")
    }
}

/// "2d 4h left", ticking.
struct CountdownText: View {
    let target: Date
    var suffix = " left"

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            Text(ArenaChallenges.countdown(target.timeIntervalSince(context.date)) + suffix)
                .monospacedDigit()
                .contentTransition(.numericText(countsDown: true))
        }
    }
}

extension View {
    /// A light band sweeping across the view now and then.
    func shimmer(active: Bool, duration: Double = 2.4, band: Color = .white.opacity(0.55)) -> some View {
        modifier(Shimmer(active: active, duration: duration, band: band))
    }

    /// Rolls the digits when `value` changes, unless Reduce Motion is on.
    func rollingNumber(_ value: Double) -> some View {
        modifier(RollingNumber(value: value))
    }
}

private struct Shimmer: ViewModifier {
    let active: Bool
    let duration: Double
    let band: Color

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        if active, !reduceMotion {
            content.overlay {
                TimelineView(.animation) { context in
                    let phase = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: duration)
                        / duration
                    GeometryReader { proxy in
                        let width = proxy.size.width
                        LinearGradient(colors: [.clear, band, .clear], startPoint: .leading, endPoint: .trailing)
                            .frame(width: max(width * 0.45, 16))
                            .rotationEffect(.degrees(18))
                            .offset(x: -width * 0.6 + phase * width * 2.2)
                            .blendMode(.plusLighter)
                    }
                }
                .mask(content)
                .allowsHitTesting(false)
            }
        } else {
            content
        }
    }
}

private struct RollingNumber: ViewModifier {
    let value: Double

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .contentTransition(reduceMotion ? .opacity : .numericText(value: value))
            .animation(reduceMotion ? nil : .spring(response: 0.5, dampingFraction: 0.8), value: value)
    }
}

/// Sparks flying out from the middle, once per `trigger` change. Nothing with Reduce Motion.
struct ParticleBurst: View {
    let trigger: Int
    var colors: [Color] = [.yellow, .orange, .pink, .mint, .white]
    var count = 26

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var start: Date?

    private static let duration: TimeInterval = 1.1

    var body: some View {
        TimelineView(.animation(paused: start == nil)) { context in
            Canvas { canvas, size in
                guard let start else { return }
                let elapsed = context.date.timeIntervalSince(start)
                guard elapsed < Self.duration else { return }
                let progress = elapsed / Self.duration
                let center = CGPoint(x: size.width / 2, y: size.height / 2)
                let reach = min(size.width, size.height) * 0.75
                for index in 0 ..< count {
                    let seed = Double(index)
                    let angle = seed / Double(count) * 2 * .pi + sin(seed * 3.3) * 0.3
                    let speed = 0.55 + (sin(seed * 12.9898) * 0.5 + 0.5) * 0.45
                    let distance = reach * speed * (1 - pow(1 - progress, 3))
                    let point = CGPoint(x: center.x + cos(angle) * distance, y: center.y + sin(angle) * distance)
                    let radius = (2.6 + seed.truncatingRemainder(dividingBy: 3)) * (1 - progress * 0.6)
                    var spark = canvas
                    spark.opacity = 1 - progress
                    let rect = CGRect(x: point.x - radius, y: point.y - radius, width: radius * 2, height: radius * 2)
                    spark.fill(Path(ellipseIn: rect), with: .color(colors[index % colors.count]))
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onChange(of: trigger) {
            guard !reduceMotion else { return }
            start = Date()
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(Self.duration))
                start = nil
            }
        }
    }
}
