import SwiftUI

/// Today's three quests with rings, bars and their XP, plus the perfect-day badge.
struct ArenaQuestsCard: View {
    let arena: ArenaSnapshot

    @Environment(\.palette) private var palette

    private static let green = Color(hex: 0x34D399)

    var body: some View {
        let done = arena.quests.count(where: \.done)
        VStack(alignment: .leading, spacing: 12) {
            ArenaSectionTitle(
                "Daily quests",
                systemImage: "scroll.fill",
                trailing: "\(done)/\(arena.quests.count) done"
            )
            VStack(spacing: 12) {
                ForEach(arena.quests) { progress in
                    QuestRow(progress: progress)
                }
                perfectDay
            }
            .padding(16)
            .background(ArenaPanelBackground(left: Self.green, right: palette.primary.arenaVivid, cornerRadius: 24))
            .overlay { ParticleBurst(trigger: done, colors: [Self.green, .white, .yellow], count: 34) }
        }
    }

    private var perfectDay: some View {
        let perfect = arena.perfectToday
        let tomorrow = LeagueCalendar.interval(.today, now: arena.now, zone: arena.zone).end
        return HStack(spacing: 8) {
            Text("🌟").font(.title3).saturation(perfect ? 1 : 0).opacity(perfect ? 1 : 0.5)
            VStack(alignment: .leading, spacing: 1) {
                Text(perfect ? "Perfect day!" : "Finish all three for a Perfect day")
                    .font(.subheadline.weight(.heavy))
                if let mine = arena.mine {
                    Text("\(mine.questsDone) quests done · \(mine.perfectDays) perfect days")
                        .font(.caption2.weight(.semibold))
                        .opacity(0.65)
                }
            }
            Spacer(minLength: 4)
            VStack(alignment: .trailing, spacing: 0) {
                Text("new quests in").font(.system(size: 9, weight: .semibold)).opacity(0.6)
                CountdownText(target: tomorrow, suffix: "").font(.caption.weight(.heavy))
            }
        }
        .foregroundStyle(.white)
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(perfect
                ? AnyShapeStyle(LinearGradient(
                    colors: [Color(hex: 0xF5C542).opacity(0.55), Color(hex: 0xFF8A3D).opacity(0.35)],
                    startPoint: .leading,
                    endPoint: .trailing
                ))
                : AnyShapeStyle(.white.opacity(0.07))))
        .shimmer(active: perfect, duration: 2.4)
        .accessibilityElement(children: .combine)
    }
}

/// One quest: a ring with its emoji (a check when done), the goal, a bar, and +50 XP.
private struct QuestRow: View {
    let progress: QuestProgress

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let green = Color(hex: 0x34D399)

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle().stroke(.white.opacity(0.14), lineWidth: 4)
                Circle()
                    .trim(from: 0, to: progress.fraction)
                    .stroke(Self.green, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .shadow(color: Self.green.opacity(0.8), radius: progress.done ? 6 : 0)
                if progress.done {
                    Image(systemName: "checkmark")
                        .font(.system(size: 18, weight: .black))
                        .foregroundStyle(Self.green)
                        .symbolEffect(.bounce, value: progress.done)
                        .transition(.scale.combined(with: .opacity))
                } else {
                    Text(progress.quest.emoji).font(.system(size: 20))
                }
            }
            .frame(width: 46, height: 46)
            VStack(alignment: .leading, spacing: 5) {
                Text(progress.quest.title)
                    .font(.subheadline.weight(.bold))
                    .strikethrough(progress.done, color: .white.opacity(0.5))
                    .opacity(progress.done ? 0.75 : 1)
                XPBar(progress: progress.fraction, colors: [Self.green.opacity(0.7), Self.green], height: 6)
                Text(progress.done ? "Completed" : progress.label)
                    .font(.caption2.weight(.semibold).monospacedDigit())
                    .opacity(0.65)
            }
            Text("+\(ArenaXP.perQuest) XP")
                .font(.system(size: 11, weight: .black, design: .rounded))
                .foregroundStyle(.white.opacity(progress.done ? 1 : 0.75))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Capsule().fill(progress.done
                        ? AnyShapeStyle(Color(hex: ArenaXP.colorHex).gradient)
                        : AnyShapeStyle(.white.opacity(0.1))))
                .shadow(color: progress.done ? Color(hex: ArenaXP.colorHex).opacity(0.8) : .clear, radius: 6)
        }
        .foregroundStyle(.white)
        .animation(reduceMotion ? nil : .spring(response: 0.5, dampingFraction: 0.7), value: progress.done)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(progress.quest.title). \(progress.done ? "Completed, 50 XP" : progress.label)")
    }
}

/// Lifetime achievements: unlocked ones glow in their colour, locked ones show their progress.
struct ArenaAchievementsCard: View {
    let achievements: [AchievementProgress]

    var body: some View {
        let unlocked = achievements.count(where: \.unlocked)
        LeagueCard(title: "Achievements", systemImage: "rosette", trailing: "\(unlocked)/\(achievements.count)") {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 92), spacing: 10)], spacing: 14) {
                ForEach(achievements
                    .sorted { ($0.unlocked ? 0 : 1, -$0.fraction) < ($1.unlocked ? 0 : 1, -$1.fraction) }) {
                        AchievementBadge(progress: $0)
                    }
            }
        }
    }
}

struct AchievementBadge: View {
    let progress: AchievementProgress
    var size: CGFloat = 56

    var body: some View {
        let achievement = progress.achievement
        let color = Color(hex: achievement.hex)
        VStack(spacing: 6) {
            ZStack {
                if progress.unlocked {
                    Circle().fill(LinearGradient(
                        colors: [
                            color.blended(with: .white, ratio: 0.3),
                            color,
                            color.blended(with: .black, ratio: 0.3),
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ))
                    Circle().inset(by: size * 0.07).strokeBorder(.white.opacity(0.5), lineWidth: 1.5)
                } else {
                    Circle().fill(Color.secondary.opacity(0.1))
                    Circle()
                        .trim(from: 0, to: progress.fraction)
                        .stroke(color.opacity(0.8), style: StrokeStyle(lineWidth: 3, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .padding(1.5)
                }
                Image(systemName: achievement.symbol)
                    .font(.system(size: size * 0.4, weight: .bold))
                    .foregroundStyle(progress.unlocked ? AnyShapeStyle(.white) : AnyShapeStyle(.secondary))
                    .opacity(progress.unlocked ? 1 : 0.55)
            }
            .frame(width: size, height: size)
            .shadow(color: progress.unlocked ? color.opacity(0.55) : .clear, radius: 8)
            .shimmer(active: progress.unlocked, duration: 3.6)
            Text(achievement.name)
                .font(.caption.weight(.bold))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            Text(progress.unlocked ? "Unlocked" : "\(min(progress.value, achievement.target))/\(achievement.target)")
                .font(.caption2.monospacedDigit())
                .foregroundStyle(progress.unlocked ? AnyShapeStyle(color) : AnyShapeStyle(.secondary))
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            "\(achievement.name): \(achievement.rule). "
                + (progress.unlocked ? "Unlocked" : "\(progress.value) of \(achievement.target)")
        )
    }
}

/// Medals (v1), challenge trophies and finished seasons, per player.
struct ArenaCabinetCard: View {
    let arena: ArenaSnapshot
    let snapshot: LeagueSnapshot

    @Environment(\.palette) private var palette

    var body: some View {
        let ids = arena.ranking
        LeagueCard(title: "Trophy cabinet", systemImage: "trophy.fill") {
            ForEach(Array(ids.enumerated()), id: \.element) { index, id in
                if index > 0 {
                    Divider().overlay(palette.onSurface.opacity(0.08))
                }
                if let player = arena.player(id) {
                    shelf(player)
                }
            }
            Text("Medals for every finished day, week and month; 🏆 for each challenge won.")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    private func shelf(_ player: ArenaPlayer) -> some View {
        let isMe = player.id == arena.me
        return VStack(alignment: .leading, spacing: 8) {
            MedalShelf(
                name: isMe ? "You" : player.name,
                avatarName: player.name,
                avatarURL: player.avatarURL,
                color: snapshot.color(for: player.id, palette: palette),
                medals: snapshot.medals(of: player.id)
            )
            if !player.trophies.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(player.trophies) { challenge in
                            HStack(spacing: 4) {
                                Text("🏆")
                                Text("\(challenge.emoji) \(challenge.title)").font(.caption.weight(.bold))
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Capsule().fill(Color(hex: 0xF5C542).opacity(0.2)))
                            .overlay(Capsule().strokeBorder(Color(hex: 0xF5C542).opacity(0.6), lineWidth: 1))
                        }
                    }
                }
                .padding(.leading, 40)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Challenge trophies: " + player.trophies.map(\.title).joined(separator: ", "))
            }
            if isMe, !arena.pastSeasons.isEmpty {
                HStack(spacing: 10) {
                    ForEach(arena.pastSeasons.prefix(6)) { past in
                        HStack(spacing: 4) {
                            TierBadge(tier: past.tier, size: 18, glow: false)
                            Text("S\(past.season.number) · #\(past.place)")
                                .font(.caption2.weight(.bold).monospacedDigit())
                        }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("\(past.season.name): \(past.tier.name), place \(past.place)")
                    }
                }
                .padding(.leading, 40)
            }
        }
    }
}
