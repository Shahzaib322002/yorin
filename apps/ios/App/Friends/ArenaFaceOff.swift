import SwiftUI

extension ArenaSnapshot {
    /// A player's colour on the dark panel: you in the theme colour, rivals in theirs.
    func color(for id: String, palette: Palette) -> Color {
        let members = players.keys.sorted()
        return LeagueColors.color(for: id, me: me, members: members, palette: palette).arenaVivid
    }

    /// "You lead by 2 today 🔥" and friends.
    var tugHeadline: String {
        guard let rivalry, let rival else { return "Waiting for a rival to join the Arena" }
        let gap = abs(rivalry.gap)
        if rivalry.leader == me {
            return rivalry.gap > 0 ? "You lead by \(gap) today 🔥" : "You lead on reading time 🔥"
        }
        if rivalry.leader != nil {
            return rivalry.gap < 0
                ? "\(rival.name) is ahead by \(gap) — catch up!"
                : "\(rival.name) leads on time — catch up!"
        }
        return "Tied — make your move"
    }

    /// The VoiceOver summary of the face-off, challenge and quests.
    var accessibilitySummary: String {
        var parts = ["Reading Arena, \(season.shortName)"]
        if let mine {
            let today = LeagueFormat.chapters(mine.today.chapters)
            parts.append("You: level \(mine.level.level), \(mine.tier.name), \(today) today")
        }
        if let rival {
            parts.append("\(rival.name): level \(rival.level.level), \(rival.tier.name), "
                + "\(LeagueFormat.chapters(rival.today.chapters)) today")
        }
        parts.append(tugHeadline)
        if let active = active.first {
            let left = ArenaChallenges.countdown(active.challenge.endsAt.timeIntervalSince(now))
            parts.append("Challenge \(active.challenge.title), \(left) left, \(leaderText(active))")
        }
        let quests = quests.map { "\($0.quest.title) \($0.done ? "done" : $0.label)" }
        if !quests.isEmpty {
            parts.append("Quests: " + quests.joined(separator: ", "))
        }
        return parts.joined(separator: ". ")
    }

    /// "Kai leads", "You lead", "Tied at the top", "No score yet".
    func leaderText(_ standing: ChallengeStanding, finished: Bool = false) -> String {
        let names = standing.leaders.sorted().map { $0 == me ? "You" : players[$0]?.name ?? "Someone" }
        switch names.count {
        case 0: return finished ? "Nobody won" : "No score yet"
        case 1:
            if finished {
                return names[0] == "You" ? "You won" : "\(names[0]) won"
            }
            return names[0] == "You" ? "You lead" : "\(names[0]) leads"
        default: return finished ? "Shared win" : "Tied at the top"
        }
    }
}

/// You and your rival, avatars facing each other across a glowing "VS".
struct ArenaFaceOff: View {
    let arena: ArenaSnapshot
    var avatarSize: CGFloat = 58
    /// One row (avatar, name and count on each side), for the library card.
    var compact = false
    /// Tapping a player opens their profile (nil: not tappable, e.g. inside the library card).
    var onPlayer: ((String) -> Void)?

    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var flare = false

    var body: some View {
        if compact {
            HStack(spacing: 8) {
                if let mine = arena.mine {
                    row(mine, isMe: true)
                }
                versus.frame(width: avatarSize * 0.8)
                if let rival = arena.rival {
                    row(rival, isMe: false)
                } else {
                    Text("Rival waiting…").font(.caption.weight(.semibold)).foregroundStyle(.white.opacity(0.6))
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
        } else {
            HStack(alignment: .top, spacing: 4) {
                if let mine = arena.mine {
                    tappable(mine.id) { column(mine, isMe: true) }
                }
                versus.padding(.top, avatarSize * 0.32)
                if let rival = arena.rival {
                    tappable(rival.id) { column(rival, isMe: false) }
                } else {
                    waiting
                }
            }
        }
    }

    @ViewBuilder
    private func tappable(_ id: String, @ViewBuilder content: () -> some View) -> some View {
        if let onPlayer {
            Button {
                onPlayer(id)
            } label: {
                content()
            }
            .buttonStyle(PressableStyle())
            .accessibilityHint("Opens their profile")
        } else {
            content()
        }
    }

    /// Compact: avatar beside name and today's count, mirrored for the rival.
    private func row(_ player: ArenaPlayer, isMe: Bool) -> some View {
        let leads = arena.rivalry?.leader == player.id
        let color = arena.color(for: player.id, palette: palette)
        let text = VStack(alignment: isMe ? .leading : .trailing, spacing: 0) {
            Text(isMe ? "You" : player.name)
                .font(.subheadline.weight(.bold))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text("\(player.today.chapters)")
                    .font(.system(size: avatarSize * 0.5, weight: .black, design: .rounded).monospacedDigit())
                    .shadow(color: leads ? color : .clear, radius: 8)
                    .rollingNumber(Double(player.today.chapters))
                Text("today").font(.caption2.weight(.semibold)).foregroundStyle(.white.opacity(0.6))
            }
        }
        .foregroundStyle(.white)
        let avatar = ArenaAvatar(player: player, size: avatarSize, color: color, glowing: leads, crowned: leads)
        return HStack(spacing: 8) {
            if isMe {
                avatar
                text
                Spacer(minLength: 0)
            } else {
                Spacer(minLength: 0)
                text
                avatar
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func column(_ player: ArenaPlayer, isMe: Bool) -> some View {
        let leads = arena.rivalry?.leader == player.id
        let color = arena.color(for: player.id, palette: palette)
        return VStack(spacing: 6) {
            ArenaAvatar(player: player, size: avatarSize, color: color, glowing: leads, crowned: leads)
                .padding(.bottom, avatarSize * 0.1)
            Text(isMe ? "You" : player.name)
                .font(.system(size: avatarSize * 0.26, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text("\(player.today.chapters)")
                    .font(.system(size: avatarSize * 0.42, weight: .black, design: .rounded).monospacedDigit())
                    .foregroundStyle(.white)
                    .shadow(color: leads ? color : .clear, radius: 10)
                    .shadow(color: leads ? color.opacity(0.8) : .clear, radius: 3)
                    .rollingNumber(Double(player.today.chapters))
                Text("today").font(.caption2.weight(.semibold)).foregroundStyle(.white.opacity(0.6))
            }
            Text("\(player.tier.name.uppercased()) · \(player.level.name)")
                .font(.system(size: 9, weight: .heavy, design: .rounded))
                .kerning(0.4)
                .foregroundStyle(player.tier.color.blended(with: .white, ratio: 0.2))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity)
    }

    private var versus: some View {
        ZStack {
            Circle()
                .fill(RadialGradient(
                    colors: [.orange.opacity(0.55), .clear],
                    center: .center,
                    startRadius: 0,
                    endRadius: avatarSize * 0.55
                ))
                .frame(width: avatarSize * 1.1, height: avatarSize * 1.1)
                .scaleEffect(flare ? 1.15 : 0.9)
                .opacity(flare ? 1 : 0.6)
            Text("VS")
                .font(.system(size: avatarSize * 0.4, weight: .black, design: .rounded))
                .italic()
                .foregroundStyle(LinearGradient(
                    colors: [.white, Color(hex: 0xFFD66B), Color(hex: 0xFF8A3D)],
                    startPoint: .top,
                    endPoint: .bottom
                ))
                .shadow(color: .orange.opacity(0.9), radius: 6)
                .shadow(color: .black.opacity(0.4), radius: 1, y: 1)
        }
        .frame(width: avatarSize * 0.9)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 1.6).repeatForever(autoreverses: true)) { flare = true }
        }
        .accessibilityHidden(true)
    }

    private var waiting: some View {
        VStack(spacing: 6) {
            Circle()
                .strokeBorder(.white.opacity(0.35), style: StrokeStyle(lineWidth: 2, dash: [5, 5]))
                .frame(width: avatarSize, height: avatarSize)
                .overlay(Image(systemName: "questionmark").font(.title2.weight(.bold))
                    .foregroundStyle(.white.opacity(0.6)))
            Text("Rival").font(.headline).foregroundStyle(.white.opacity(0.7))
            Text("waiting…").font(.caption2).foregroundStyle(.white.opacity(0.5))
        }
        .frame(maxWidth: .infinity)
    }
}

/// The tug-of-war with its headline under it.
struct ArenaTugOfWar: View {
    let arena: ArenaSnapshot
    var height: CGFloat = 14
    var compactHeadline = false

    @Environment(\.palette) private var palette

    var body: some View {
        if let rivalry = arena.rivalry {
            let lead = rivalry.leader == arena.me ? 1 : rivalry.leader == nil ? 0 : -1
            VStack(spacing: compactHeadline ? 2 : 6) {
                TugOfWarBar(
                    share: rivalry.share,
                    left: arena.color(for: arena.me, palette: palette),
                    right: arena.color(for: rivalry.rival, palette: palette),
                    lead: lead,
                    height: height
                )
                Text(arena.tugHeadline)
                    .font(compactHeadline ? .caption.weight(.bold) : .subheadline.weight(.bold))
                    .foregroundStyle(.white)
                    .contentTransition(.opacity)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
        }
    }
}

/// The running challenge on one line: emoji, title, LIVE, countdown and leader.
struct ArenaChallengeChip: View {
    let arena: ArenaSnapshot
    let standing: ChallengeStanding

    @Environment(\.palette) private var palette

    var body: some View {
        let challenge = standing.challenge
        let leader = standing.leaders.count == 1 ? standing.leaders.first.flatMap(arena.player) : nil
        HStack(spacing: 10) {
            Text(challenge.emoji)
                .font(.system(size: 18))
                .frame(width: 32, height: 32)
                .background(Circle().fill(.white.opacity(0.12)))
                .overlay(Circle().strokeBorder(.white.opacity(0.2), lineWidth: 1))
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(challenge.title).font(.subheadline.weight(.heavy)).foregroundStyle(.white).lineLimit(1)
                    LiveBadge()
                }
                HStack(spacing: 4) {
                    Image(systemName: "timer").font(.caption2.weight(.bold))
                    CountdownText(target: challenge.endsAt)
                    Text("·")
                    Text(arena.leaderText(standing)).lineLimit(1)
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white.opacity(0.75))
            }
            Spacer(minLength: 0)
            if let leader {
                FriendsAvatar(
                    name: leader.name,
                    url: leader.avatarURL,
                    size: 24,
                    color: arena.color(for: leader.id, palette: palette),
                    ring: Color(hex: 0xF5C542)
                )
                .overlay(alignment: .top) { Text("👑").font(.system(size: 13)).offset(y: -12) }
            }
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(.white.opacity(0.08)))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(
            .white.opacity(0.14),
            lineWidth: 1
        ))
    }
}

/// A quest as a small pill: a progress ring with its emoji (a check when done) and its count.
struct QuestPill: View {
    let progress: QuestProgress
    var showsTitle = true

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let done = Color(hex: 0x34D399)

    var body: some View {
        HStack(spacing: 5) {
            ZStack {
                Circle().stroke(.white.opacity(0.18), lineWidth: 2.5)
                Circle()
                    .trim(from: 0, to: progress.fraction)
                    .stroke(progress.done ? .white : Self.done, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                if progress.done {
                    Image(systemName: "checkmark")
                        .font(.system(size: 9, weight: .black))
                        .foregroundStyle(.white)
                        .transition(.scale.combined(with: .opacity))
                } else {
                    Text(progress.quest.emoji).font(.system(size: 10))
                }
            }
            .frame(width: 20, height: 20)
            if showsTitle {
                Text(progress.done ? progress.quest.shortTitle : "\(progress.quest.shortTitle) · \(progress.label)")
                    .font(.system(size: 11, weight: .bold, design: .rounded).monospacedDigit())
                    .lineLimit(1)
            }
        }
        .foregroundStyle(.white)
        .padding(.leading, 4)
        .padding(.trailing, showsTitle ? 9 : 4)
        .padding(.vertical, 4)
        .background {
            Capsule().fill(progress.done
                ? AnyShapeStyle(LinearGradient(
                    colors: [Self.done, Color(hex: 0x10B981)],
                    startPoint: .leading,
                    endPoint: .trailing
                ))
                : AnyShapeStyle(.white.opacity(0.1)))
        }
        .overlay(Capsule().strokeBorder(.white.opacity(progress.done ? 0.35 : 0.12), lineWidth: 1))
        .shadow(color: progress.done ? Self.done.opacity(0.6) : .clear, radius: 6)
        .animation(reduceMotion ? nil : .spring(response: 0.45, dampingFraction: 0.65), value: progress.done)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(progress.quest.title), \(progress.done ? "done" : progress.label)")
    }
}

/// Today's three quests in a row, shortened to rings when space is tight.
struct QuestPillRow: View {
    let quests: [QuestProgress]

    var body: some View {
        ViewThatFits(in: .horizontal) {
            row(titles: true)
            row(titles: false)
        }
    }

    private func row(titles: Bool) -> some View {
        HStack(spacing: 6) {
            ForEach(quests) { QuestPill(progress: $0, showsTitle: titles) }
            if !titles {
                Text("Daily quests").font(.caption2.weight(.semibold)).foregroundStyle(.white.opacity(0.6))
            }
        }
        .frame(maxWidth: .infinity, alignment: titles ? .center : .leading)
    }
}
