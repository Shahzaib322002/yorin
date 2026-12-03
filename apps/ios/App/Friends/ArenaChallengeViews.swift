import SwiftUI

/// Running challenges with live boards, the next one's teaser, and past results.
struct ArenaChallengesSection: View {
    let arena: ArenaSnapshot

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ArenaSectionTitle("Challenges", systemImage: "flag.checkered", trailing: trophySummary)
            ForEach(arena.active) { standing in
                ActiveChallengeCard(arena: arena, standing: standing)
                if ArenaBets.isWeekly(standing.challenge) {
                    ArenaBetPanel(arena: arena, challenge: standing.challenge)
                }
            }
            if let next = arena.upcoming {
                UpcomingChallengeCard(challenge: next)
            }
            if !arena.past.isEmpty {
                PastChallengesRow(arena: arena)
            }
            if arena.active.isEmpty, arena.upcoming == nil, arena.past.isEmpty {
                Text("No challenges scheduled right now.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .themedCard(padding: 14, cornerRadius: 18)
            }
        }
    }

    private var trophySummary: String? {
        guard let mine = arena.mine, !mine.trophies.isEmpty else { return nil }
        return "🏆 × \(mine.trophies.count)"
    }
}

/// A running challenge: big emoji, LIVE, countdown, and everyone's score as racing bars.
struct ActiveChallengeCard: View {
    let arena: ArenaSnapshot
    let standing: ChallengeStanding

    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var grown = false

    var body: some View {
        let challenge = standing.challenge
        let leaderColor = standing.leaders.first.map { arena.color(for: $0, palette: palette) } ?? .orange
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                Text(challenge.emoji)
                    .font(.system(size: 34))
                    .frame(width: 58, height: 58)
                    .background(Circle().fill(RadialGradient(
                        colors: [leaderColor.opacity(0.55), .white.opacity(0.06)],
                        center: .center,
                        startRadius: 2,
                        endRadius: 34
                    )))
                    .overlay(Circle().strokeBorder(.white.opacity(0.25), lineWidth: 1))
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        LiveBadge()
                        Label(metricLabel(challenge), systemImage: challenge.metric.symbol)
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.white.opacity(0.7))
                    }
                    Text(challenge.title).font(.title3.weight(.black)).foregroundStyle(.white)
                    Text(challenge.description)
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.7))
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            HStack(spacing: 6) {
                Image(systemName: "timer").symbolEffect(.pulse, isActive: !reduceMotion)
                CountdownText(target: challenge.endsAt)
                Spacer()
                Text(arena.leaderText(standing))
            }
            .font(.system(.subheadline, design: .rounded).weight(.heavy))
            .foregroundStyle(.white)
            VStack(spacing: 8) {
                ForEach(Array(standing.scores.enumerated()), id: \.element.userID) { index, score in
                    row(score, rank: index, top: standing.scores.first?.score ?? 0)
                }
            }
        }
        .padding(16)
        .background(ArenaPanelBackground(
            left: leaderColor,
            right: arena.color(for: arena.rivalry?.rival ?? arena.me, palette: palette),
            cornerRadius: 24
        ))
        .onAppear {
            withAnimation(reduceMotion ? nil : .spring(response: 0.9, dampingFraction: 0.75).delay(0.15)) {
                grown = true
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }

    private func metricLabel(_ challenge: Challenge) -> String {
        switch challenge.metric {
        case .genre: challenge.genre ?? "Genre"
        case .minutes: "Minutes"
        case .series: "Series"
        case .night: "Night"
        case .early: "Early"
        case .weekend: "Weekend"
        case .bestDay: "Best day"
        case .streak: "Streak"
        case .chapters, .unknown: "Chapters"
        }
    }

    private func row(_ score: ChallengeScore, rank: Int, top: Double) -> some View {
        let player = arena.player(score.userID)
        let color = arena.color(for: score.userID, palette: palette)
        let leads = standing.leaders.contains(score.userID)
        let fraction = top > 0 ? score.score / top : 0
        return HStack(spacing: 8) {
            Text(leads ? "👑" : "\(rank + 1)")
                .font(.system(.subheadline, design: .rounded).weight(.black))
                .foregroundStyle(.white.opacity(0.8))
                .frame(width: 24)
            FriendsAvatar(name: player?.name ?? "?", url: player?.avatarURL, size: 28, color: color)
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(score.userID == arena.me ? "You" : player?.name ?? "Player")
                        .font(.caption.weight(.bold))
                    Spacer()
                    Text(standing.challenge.format(score.score))
                        .font(.caption.weight(.heavy).monospacedDigit())
                        .rollingNumber(score.score)
                }
                .foregroundStyle(.white)
                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Capsule().fill(.white.opacity(0.1))
                        Capsule()
                            .fill(LinearGradient(
                                colors: [color.opacity(0.7), color],
                                startPoint: .leading,
                                endPoint: .trailing
                            ))
                            .frame(width: max(fraction > 0 ? 8 : 0, proxy.size.width * (grown ? fraction : 0)))
                            .shadow(color: leads ? color : .clear, radius: 6)
                            .shimmer(active: leads, duration: 2)
                    }
                }
                .frame(height: 8)
            }
        }
    }

    private var accessibilityText: String {
        let challenge = standing.challenge
        let left = ArenaChallenges.countdown(challenge.endsAt.timeIntervalSince(arena.now))
        let scores = standing.scores.map { score in
            let name = score.userID == arena.me ? "You" : arena.player(score.userID)?.name ?? "Player"
            return "\(name) \(challenge.format(score.score))"
        }
        return "Live challenge \(challenge.title). \(challenge.description) \(left) left. "
            + "\(arena.leaderText(standing)). " + scores.joined(separator: ", ")
    }
}

/// The next challenge, locked until it starts.
struct UpcomingChallengeCard: View {
    let challenge: Challenge

    @Environment(\.palette) private var palette
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 12) {
            Text(challenge.emoji)
                .font(.system(size: 28))
                .frame(width: 50, height: 50)
                .background(Circle().fill(palette.primary.opacity(0.14)))
                .overlay(alignment: .bottomTrailing) {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(palette.onPrimary)
                        .padding(4)
                        .background(Circle().fill(palette.primary))
                }
            VStack(alignment: .leading, spacing: 3) {
                Text("NEXT UP").font(.system(size: 10, weight: .black, design: .rounded)).kerning(1.2)
                    .foregroundStyle(palette.readableAccent(on: palette.card(dark: colorScheme == .dark)))
                Text(challenge.title).font(.headline.weight(.heavy))
                Text(challenge.description).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer(minLength: 4)
            VStack(spacing: 1) {
                Text("starts in").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                CountdownText(target: challenge.startsAt, suffix: "")
                    .font(.system(.subheadline, design: .rounded).weight(.heavy))
            }
        }
        .themedCard(padding: 14, cornerRadius: 20)
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(palette.primary.opacity(0.35), style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Next challenge \(challenge.title), \(challenge.description)")
    }
}

/// Finished challenges as trophy tiles, newest first.
struct PastChallengesRow: View {
    let arena: ArenaSnapshot

    @Environment(\.palette) private var palette
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(arena.past.prefix(12)) { standing in
                    tile(standing)
                }
            }
            .padding(.vertical, 6)
            .padding(.horizontal, 2)
        }
        .scrollClipDisabled()
    }

    /// Your settled bet on it (v6).
    @ViewBuilder
    private func betResult(_ standing: ChallengeStanding) -> some View {
        if let bet = arena.bets(on: standing.challenge.id).first(where: { $0.userID == arena.me }),
           let xp = ArenaBets.result(bet, challenge: standing.challenge, scores: standing.scores, now: arena.now) {
            Text(ArenaBets.resultLine(xp))
                .font(.caption2.weight(.bold))
                .foregroundStyle(Color(hex: xp >= 0 ? 0x34C759 : 0xFF6B6B))
        }
    }

    private func tile(_ standing: ChallengeStanding) -> some View {
        let mine = standing.leaders.contains(arena.me)
        let winner = standing.leaders.count == 1 ? standing.leaders.first.flatMap(arena.player) : nil
        let best = standing.scores.first?.score ?? 0
        let card = palette.card(dark: colorScheme == .dark)
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(standing.challenge.emoji).font(.system(size: 26))
                Spacer()
                Image(systemName: mine ? "trophy.fill" : "flag.checkered")
                    .foregroundStyle(mine ? Color(hex: 0xF5C542) : .secondary)
            }
            Text(standing.challenge.title).font(.subheadline.weight(.heavy)).lineLimit(1)
            HStack(spacing: 5) {
                if let winner {
                    FriendsAvatar(
                        name: winner.name,
                        url: winner.avatarURL,
                        size: 18,
                        color: arena.color(for: winner.id, palette: palette)
                    )
                }
                Text(arena.leaderText(standing, finished: true)).font(.caption.weight(.bold)).lineLimit(1)
            }
            Text(best > 0 ? standing.challenge.format(best) : "No score")
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
            betResult(standing)
        }
        .frame(width: 140, alignment: .leading)
        .padding(12)
        .background(
            mine
                ? AnyShapeStyle(LinearGradient(
                    colors: [Color(hex: 0xF5C542).opacity(0.28), card],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ))
                : AnyShapeStyle(card),
            in: RoundedRectangle(cornerRadius: 18, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(mine ? Color(hex: 0xF5C542).opacity(0.8) : .clear, lineWidth: 1.5)
        )
        .shadow(color: mine ? Color(hex: 0xF5C542).opacity(0.35) : .clear, radius: 8)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(standing.challenge.title), finished. \(arena.leaderText(standing, finished: true))")
    }
}
