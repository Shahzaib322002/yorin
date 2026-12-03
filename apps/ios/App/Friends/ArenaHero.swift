import SwiftUI

/// The season banner: your tier badge in a burst of light, season XP toward the next tier, and
/// your level ring with XP toward the next level.
struct ArenaHeroHeader: View {
    let arena: ArenaSnapshot

    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if let mine = arena.mine {
            let tier = mine.tier
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 8) {
                    Text(arena.season.shortName.uppercased())
                        .font(.system(size: 12, weight: .black, design: .rounded))
                        .kerning(1.4)
                    Text(arena.season.monthName).font(.caption.weight(.semibold)).opacity(0.7)
                    Spacer(minLength: 4)
                    HStack(spacing: 4) {
                        Image(systemName: "hourglass").font(.caption2.weight(.bold))
                        CountdownText(target: arena.season.interval.end, suffix: "")
                    }
                    .font(.caption.weight(.bold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(.white.opacity(0.14)))
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("Season ends in \(seasonLeft)")
                }
                HStack(spacing: 18) {
                    ZStack {
                        LightRays(color: tier.color)
                            .frame(width: 150, height: 150)
                        TierBadge(tier: tier, size: 86)
                    }
                    .frame(width: 96, height: 100)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(tier.name.uppercased())
                            .font(.system(size: 34, weight: .black, design: .rounded))
                            .kerning(1)
                            .foregroundStyle(LinearGradient(
                                colors: [.white, tier.colors.first ?? tier.color],
                                startPoint: .top,
                                endPoint: .bottom
                            ))
                            .shimmer(active: tier == .legend, duration: 2)
                            .shadow(color: tier.color.opacity(0.8), radius: 10)
                            .minimumScaleFactor(0.6)
                            .lineLimit(1)
                        HStack(alignment: .firstTextBaseline, spacing: 4) {
                            Text("\(mine.seasonXP)")
                                .font(.system(.title3, design: .rounded).weight(.heavy).monospacedDigit())
                                .rollingNumber(Double(mine.seasonXP))
                            Text("season XP").font(.caption.weight(.semibold)).opacity(0.75)
                        }
                        XPBar(progress: ArenaTier.progress(xp: mine.seasonXP), colors: tier.next?.colors ?? tier.colors)
                        Text(tierHint(mine))
                            .font(.caption.weight(.bold))
                            .foregroundStyle((tier.next ?? tier).color.blended(with: .white, ratio: 0.35))
                    }
                }
                levelRow(mine)
            }
            .foregroundStyle(.white)
            .padding(18)
            .background(background(tier))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(accessibilityText(mine))
        }
    }

    private func levelHint(_ level: ArenaLevel) -> String {
        "\(level.toNext) XP to level \(level.level + 1) · \(ArenaLevel.name(level.level + 1))"
    }

    private var seasonLeft: String {
        ArenaChallenges.countdown(arena.season.interval.end.timeIntervalSince(arena.now))
    }

    private func tierHint(_ mine: ArenaPlayer) -> String {
        guard let next = mine.tier.next else { return "Top tier — you're a Legend" }
        return "\(next.threshold - mine.seasonXP) XP to \(next.name)"
    }

    private func levelRow(_ mine: ArenaPlayer) -> some View {
        let color = arena.color(for: arena.me, palette: palette)
        return HStack(spacing: 12) {
            LevelRing(progress: mine.level.progress, color: Color(hex: ArenaXP.colorHex), lineWidth: 4) {
                Text("\(mine.level.level)")
                    .font(.system(size: 18, weight: .black, design: .rounded).monospacedDigit())
                    .rollingNumber(Double(mine.level.level))
            }
            .frame(width: 50, height: 50)
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Level \(mine.level.level) · \(mine.level.name)").font(.subheadline.weight(.heavy))
                    Spacer(minLength: 4)
                    Text("\(mine.level.xp) XP")
                        .font(.caption.weight(.bold).monospacedDigit())
                        .opacity(0.75)
                        .rollingNumber(Double(mine.level.xp))
                }
                XPBar(
                    progress: mine.level.progress,
                    colors: [
                        Color(hex: ArenaXP.colorHex).blended(with: .white, ratio: 0.3),
                        Color(hex: ArenaXP.colorHex),
                    ],
                    height: 6
                )
                Text(levelHint(mine.level))
                    .font(.caption2.weight(.semibold))
                    .opacity(0.7)
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(.black.opacity(0.22)))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.white.opacity(0.1), lineWidth: 1))
    }

    private func background(_ tier: ArenaTier) -> some View {
        let shape = RoundedRectangle(cornerRadius: 28, style: .continuous)
        let base = Color(hex: 0x14112A).blended(with: palette.primary, ratio: 0.1)
        return ZStack {
            shape.fill(LinearGradient(
                colors: [tier.color.blended(with: base, ratio: 0.45), base, base.blended(with: .black, ratio: 0.3)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            ))
            shape.fill(RadialGradient(
                colors: [tier.color.opacity(0.45), .clear],
                center: .init(x: 0.18, y: 0.45),
                startRadius: 0,
                endRadius: 220
            ))
            shape.strokeBorder(
                LinearGradient(
                    colors: [tier.color.opacity(0.8), .white.opacity(0.05)],
                    startPoint: .top,
                    endPoint: .bottom
                ),
                lineWidth: 1.2
            )
        }
        .compositingGroup()
        .shadow(color: tier.color.opacity(0.35), radius: 18, y: 8)
    }

    private func accessibilityText(_ mine: ArenaPlayer) -> String {
        "\(arena.season.name). \(mine.tier.name) tier, \(mine.seasonXP) season XP. \(tierHint(mine)). "
            + "Level \(mine.level.level), \(mine.level.name), \(mine.level.toNext) XP to the next level."
    }
}

/// A slim bar filling toward a goal, with a light sheen.
struct XPBar: View {
    let progress: Double
    var colors: [Color]
    var height: CGFloat = 8

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown: Double = 0

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.14))
                Capsule()
                    .fill(LinearGradient(colors: colors, startPoint: .leading, endPoint: .trailing))
                    .frame(width: max(height, proxy.size.width * min(max(shown, 0), 1)))
                    .shimmer(active: true, duration: 2.6, band: .white.opacity(0.5))
                    .shadow(color: (colors.last ?? .white).opacity(0.7), radius: 5)
            }
        }
        .frame(height: height)
        .onAppear { animate(progress) }
        .onChange(of: progress) { _, new in animate(new) }
    }

    private func animate(_ value: Double) {
        if reduceMotion {
            shown = value
        } else {
            withAnimation(.spring(response: 1.2, dampingFraction: 0.85).delay(0.2)) { shown = value }
        }
    }
}

/// Slowly turning rays of light behind a badge.
struct LightRays: View {
    let color: Color

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(paused: reduceMotion)) { context in
            let turn = reduceMotion ? 0 : context.date.timeIntervalSinceReferenceDate
                .truncatingRemainder(dividingBy: 24) / 24
            Canvas { canvas, size in
                let center = CGPoint(x: size.width / 2, y: size.height / 2)
                let radius = min(size.width, size.height) / 2
                for index in 0 ..< 12 {
                    let angle = (Double(index) / 12 + turn) * 2 * .pi
                    var path = Path()
                    path.move(to: center)
                    path.addArc(
                        center: center,
                        radius: radius,
                        startAngle: .radians(angle - 0.09),
                        endAngle: .radians(angle + 0.09),
                        clockwise: false
                    )
                    path.closeSubpath()
                    canvas.fill(path, with: .radialGradient(
                        Gradient(colors: [color.opacity(0.55), color.opacity(0)]),
                        center: center,
                        startRadius: 0,
                        endRadius: radius
                    ))
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Today's duel: the face-off, the tug-of-war, and the rivalry's record.
struct ArenaDuelPanel: View {
    let arena: ArenaSnapshot

    @Environment(\.palette) private var palette

    var body: some View {
        let left = arena.color(for: arena.me, palette: palette)
        let right = arena.rivalry.map { arena.color(for: $0.rival, palette: palette) } ?? .orange
        VStack(spacing: 16) {
            HStack {
                Text("RIVALRY").font(.system(size: 12, weight: .black, design: .rounded)).kerning(1.4)
                Spacer()
                if arena.players.count > 2 {
                    Text("vs the player next to you").font(.caption2.weight(.semibold)).opacity(0.6)
                }
                if let place = arena.todayPlace {
                    PlacePill(place: place)
                }
            }
            .foregroundStyle(.white)
            ArenaFaceOff(arena: arena, avatarSize: 76) { FriendsStore.shared.showPlayer($0) }
            ArenaTugOfWar(arena: arena, height: 16)
            if let rivalry = arena.rivalry {
                stats(rivalry)
            }
        }
        .padding(18)
        .background(ArenaPanelBackground(left: left, right: right, cornerRadius: 28))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }

    private func stats(_ rivalry: Rivalry) -> some View {
        let streakName = rivalry.streakHolder == arena.me ? "You" : arena.rival?.name ?? "Rival"
        return HStack(spacing: 8) {
            stat(
                value: "\(rivalry.won)–\(rivalry.lost)–\(rivalry.tied)",
                label: "Days W–L–T",
                symbol: "flag.2.crossed.fill"
            )
            stat(value: "\(rivalry.leadChanges)", label: "Lead changes", symbol: "arrow.left.arrow.right")
            stat(
                value: rivalry.streakDays > 0 ? "\(rivalry.streakDays)" : "–",
                label: rivalry.streakDays > 0 ? "\(streakName) won in a row" : "Win streak",
                symbol: "flame.fill",
                hot: rivalry.streakHolder == arena.me && rivalry.streakDays > 1
            )
        }
    }

    private func stat(value: String, label: String, symbol: String, hot: Bool = false) -> some View {
        VStack(spacing: 3) {
            HStack(spacing: 4) {
                Image(systemName: symbol)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(hot ? Color.orange : .white.opacity(0.7))
                    .symbolEffect(.bounce, options: .repeat(2), value: value)
                Text(value)
                    .font(.system(.headline, design: .rounded).weight(.black).monospacedDigit())
                    .contentTransition(.numericText())
            }
            Text(label).font(.system(size: 10, weight: .semibold)).opacity(0.65).lineLimit(1).minimumScaleFactor(0.7)
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 9)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.white.opacity(0.08)))
    }

    private var accessibilityText: String {
        var parts = [arena.tugHeadline]
        if let rivalry = arena.rivalry, let rival = arena.rival {
            parts.append("Today: you \(rivalry.mine.chapters), \(rival.name) \(rivalry.theirs.chapters)")
            parts.append("Record since joining: \(rivalry.won) days won, \(rivalry.lost) lost, \(rivalry.tied) tied")
            parts.append("\(rivalry.leadChanges) lead changes this week")
            if rivalry.streakDays > 0 {
                let name = rivalry.streakHolder == arena.me ? "You" : rival.name
                parts.append("\(name) won the last \(rivalry.streakDays) days")
            }
        }
        return parts.joined(separator: ". ")
    }
}
