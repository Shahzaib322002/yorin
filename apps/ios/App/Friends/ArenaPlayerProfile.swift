import SwiftUI

/// A player's profile in the Arena: who they are, how they read, and everything they've won.
/// Read-only for other players; yours has Edit for your name, picture and title.
struct ArenaPlayerProfile: View {
    let playerID: String

    @Environment(\.dismiss) private var dismiss
    @Environment(\.palette) private var palette
    @State private var editing = false
    private var store: FriendsStore {
        .shared
    }

    var body: some View {
        Group {
            if let arena = store.arena, let player = arena.player(playerID) {
                content(arena, player)
            } else {
                ContentUnavailableView("Player not found", systemImage: "person.fill.questionmark")
            }
        }
        .themedBackground()
        .navigationTitle(playerID == store.arena?.me ? "Your profile" : store.arena?.player(playerID)?.name ?? "Player")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Done") { dismiss() }
            }
            if playerID == store.arena?.me {
                ToolbarItem(placement: .primaryAction) {
                    Button("Edit") { editing = true }
                }
            }
        }
        .sheet(isPresented: $editing) {
            NavigationStack { FriendsProfileView() }.formSheetSizing()
        }
    }

    private func content(_ arena: ArenaSnapshot, _ player: ArenaPlayer) -> some View {
        let stats = arena.stats(for: player.id)
        return ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                ProfileHeader(arena: arena, player: player)
                readingTime(stats)
                keyStats(stats, player: player)
                ArenaLibraryStatsCard(playerID: player.id, isMe: player.id == arena.me)
                ProfileCardsSection(playerID: player.id)
                LeagueCard(title: "XP over time", systemImage: "chart.line.uptrend.xyaxis") {
                    XPOverTime(points: arena.xpTimeline(for: player.id))
                    BetHistory(bets: arena.settledBets(for: player.id))
                }
                LeagueCard(title: "Favourite hours", systemImage: "clock.fill") {
                    HourStrip(hours: stats.hours)
                }
                LeagueCard(title: "Genres", systemImage: "theatermasks.fill") {
                    GenreBreakdown(genres: stats.genres)
                }
                if !stats.topSeries.isEmpty {
                    LeagueCard(title: "Top series", systemImage: "books.vertical.fill") {
                        TopSeriesCovers(series: stats.topSeries)
                    }
                }
                LeagueCard(title: "Season history", systemImage: "shield.lefthalf.filled") {
                    SeasonHistory(arena: arena, player: player)
                }
                honours(arena, player)
                ArenaActivitySection(playerID: player.id, zone: arena.zone)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(maxWidth: 720)
            .frame(maxWidth: .infinity)
        }
        .defaultScrollAnchor(ArenaView.debugAnchor)
    }

    /// Medals, trophies, achievements, titles and records.
    @ViewBuilder
    private func honours(_ arena: ArenaSnapshot, _ player: ArenaPlayer) -> some View {
        let snapshot = store.snapshot
        if let snapshot {
            LeagueCard(title: "Medals", systemImage: "medal.fill") {
                MedalShelf(
                    name: player.id == arena.me ? "You" : player.name,
                    avatarName: player.name,
                    avatarURL: player.avatarURL,
                    color: arena.cardColor(for: player.id, palette: palette),
                    medals: snapshot.medals(of: player.id)
                )
            }
        }
        LeagueCard(
            title: "Challenge trophies",
            systemImage: "trophy.fill",
            trailing: "\(player.trophies.count)"
        ) {
            TrophyList(trophies: player.trophies)
        }
        ArenaAchievementsCard(achievements: SuggestionRules.withTasteMaker(
            arena.achievements(for: player.id),
            accepted: SuggestionsStore.shared.accepted(by: player.id)
        ))
        if let snapshot {
            LeagueCard(title: "Titles held", systemImage: "crown.fill", trailing: "This month") {
                let held = snapshot.titles(heldBy: player.id)
                if held.isEmpty {
                    Text("No titles this month — yet.").font(.subheadline).foregroundStyle(.secondary)
                }
                ForEach(held) { title in
                    Label {
                        (Text(title.name).fontWeight(.semibold)
                            + Text(title.detail.map { " · \($0)" } ?? "").foregroundStyle(.secondary))
                            .font(.subheadline)
                    } icon: {
                        Text(title.kind.emoji)
                    }
                }
            }
        }
        if arena.players.count > 1 {
            LeagueCard(title: "Record vs rivals", systemImage: "flag.2.crossed.fill") {
                RivalRecords(arena: arena, player: player)
            }
        }
    }

    private func readingTime(_ stats: PlayerStats) -> some View {
        LeagueCard(title: "Reading time", systemImage: "hourglass") {
            HStack(spacing: 8) {
                bigNumber(LeagueFormat.duration(seconds: stats.allSeconds), "All time")
                bigNumber(LeagueFormat.duration(seconds: stats.seasonSeconds), "Season")
                bigNumber(LeagueFormat.duration(seconds: stats.weekSeconds), "Week")
            }
        }
    }

    private func keyStats(_ stats: PlayerStats, player: ArenaPlayer) -> some View {
        let average = stats.minutesPerChapter.map { String(format: "%.1f", $0) } ?? "–"
        let tiles = [
            ProfileStat(value: "\(stats.chapters)", label: "Chapters", symbol: "book.fill"),
            ProfileStat(value: "\(stats.series)", label: "Series", symbol: "square.stack.3d.up.fill"),
            ProfileStat(value: average, label: "Avg min / chapter", symbol: "speedometer"),
            ProfileStat(value: "\(stats.currentStreak)", label: "Current streak", symbol: "flame.fill"),
            ProfileStat(value: "\(stats.longestStreak)", label: "Longest streak", symbol: "bolt.fill"),
            ProfileStat(value: "\(stats.bestDay)", label: "Best day", symbol: "star.fill"),
            ProfileStat(value: "\(player.perfectDays)", label: "Perfect days", symbol: "sparkles"),
            ProfileStat(value: "\(player.questsDone)", label: "Quests done", symbol: "scroll.fill"),
            ProfileStat(
                value: "\(SuggestionsStore.shared.accepted(by: player.id))",
                label: "Suggestions accepted",
                symbol: "gift.fill"
            ),
        ]
        return LeagueCard(title: "Key stats", systemImage: "chart.bar.xaxis") {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 8)], spacing: 8) {
                ForEach(tiles, id: \.label) { tile in
                    let (value, label, symbol) = (tile.value, tile.label, tile.symbol)
                    VStack(spacing: 4) {
                        Image(systemName: symbol)
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(palette.readableAccent(on: palette.background))
                        Text(value)
                            .font(.system(.title3, design: .rounded).weight(.black).monospacedDigit())
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                        Text(label)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, minHeight: 84)
                    .padding(.horizontal, 4)
                    .background(
                        Color.secondary.opacity(0.08),
                        in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                    )
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(label): \(value)")
                }
            }
        }
    }

    private func bigNumber(_ value: String, _ label: String) -> some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.system(.title3, design: .rounded).weight(.heavy).monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(label).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}

/// The profile's banner: avatar with level ring and tier badge, name, title, level and tier.
private struct ProfileHeader: View {
    let arena: ArenaSnapshot
    let player: ArenaPlayer

    @Environment(\.palette) private var palette

    var body: some View {
        let color = arena.color(for: player.id, palette: palette)
        let violet = Color(hex: ArenaXP.colorHex)
        VStack(spacing: 12) {
            ArenaAvatar(player: player, size: 92, color: color, glowing: true)
                .padding(.bottom, 8)
            Text(player.name)
                .font(.title2.weight(.black))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if let title = player.title, !title.isEmpty {
                Text(title)
                    .font(.caption.weight(.bold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(.white.opacity(0.14)))
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 14) { level(violet); tier }
                VStack(spacing: 10) { level(violet); tier }
            }
            VStack(alignment: .leading, spacing: 4) {
                XPBar(
                    progress: player.level.progress,
                    colors: [violet.blended(with: .white, ratio: 0.3), violet],
                    height: 8
                )
                Text("\(player.level.xp) XP · \(player.level.toNext) to level \(player.level.level + 1)")
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .opacity(0.75)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity)
        .padding(18)
        .background(ArenaPanelBackground(left: color, right: player.tier.color, cornerRadius: 28))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            "\(player.name). Level \(player.level.level), \(player.level.name). \(player.tier.name) tier, "
                + "\(player.seasonXP) season XP. \(player.level.xp) XP in all."
        )
    }

    private func level(_ violet: Color) -> some View {
        HStack(spacing: 8) {
            LevelRing(progress: player.level.progress, color: violet, lineWidth: 3) {
                Text("\(player.level.level)").font(.system(size: 15, weight: .black, design: .rounded))
            }
            .frame(width: 40, height: 40)
            Text(player.level.name)
                .font(.subheadline.weight(.heavy))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var tier: some View {
        HStack(spacing: 8) {
            TierBadge(tier: player.tier, size: 32)
            VStack(alignment: .leading, spacing: 0) {
                Text(player.tier.name).font(.subheadline.weight(.heavy))
                Text("\(player.seasonXP) season XP").font(.caption2.weight(.semibold)).opacity(0.7)
            }
        }
    }
}

private struct ProfileStat {
    let value: String
    let label: String
    let symbol: String
}
