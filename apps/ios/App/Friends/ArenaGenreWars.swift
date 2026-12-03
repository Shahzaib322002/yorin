import SwiftUI

extension ArenaSnapshot {
    /// A player's colour on the theme's cards (the dark panel uses `color(for:)`).
    func cardColor(for id: String, palette: Palette) -> Color {
        LeagueColors.color(for: id, me: me, members: players.keys.sorted(), palette: palette)
    }
}

/// Genre Wars: a territory per genre with its 👑 owner, the crowns tally, a genre's leaderboard
/// on tap, you against your rival in the genres you share, and both top-5 lists.
struct GenreWarsCard: View {
    let arena: ArenaSnapshot

    enum Scope: String, CaseIterable, Identifiable {
        case week = "Week"
        case season = "Season"
        case allTime = "All"

        var id: Self {
            self
        }
    }

    @Environment(\.palette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var scope = Scope.season
    @State private var selected: String?

    private var board: [BoardEntry] {
        switch scope {
        case .week: arena.inputs.value.week
        case .season: arena.inputs.value.month
        case .allTime: arena.inputs.value.allTime
        }
    }

    var body: some View {
        let territories = GenreWars.territories(board, genres: arena.arenaGenres, live: Set(arena.activeGenres.keys))
        let current = territories.first { $0.genre == selected } ?? territories.first { $0.total > 0 }
        LeagueCard(title: "Genre Wars", systemImage: "flag.2.crossed.fill") {
            Picker("Range", selection: $scope) {
                ForEach(Scope.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            if territories.isEmpty {
                Text("No genres read yet. Every chapter claims ground.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                crowns(GenreWars.owned(territories))
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 10)], spacing: 10) {
                    ForEach(territories) { territory in
                        GenreTile(arena: arena, territory: territory, selected: territory.genre == current?.genre) {
                            Haptics.play(.selection)
                            selected = territory.genre
                        }
                    }
                }
                if let current {
                    GenreLeaderboard(arena: arena, territory: current)
                }
                versus
            }
        }
        .animation(reduceMotion ? nil : .snappy, value: scope)
        .animation(reduceMotion ? nil : .snappy, value: selected)
    }

    /// "👑 You 3 · Milo 2".
    private func crowns(_ owned: [String: Int]) -> some View {
        HStack(spacing: 10) {
            ForEach(arena.ranking, id: \.self) { id in
                HStack(spacing: 4) {
                    Text("👑")
                    Text(id == arena.me ? "You" : arena.player(id)?.name ?? "Player")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(arena.cardColor(for: id, palette: palette))
                        .lineLimit(1)
                    Text("\(owned[id] ?? 0)")
                        .font(.subheadline.weight(.black).monospacedDigit())
                        .contentTransition(.numericText(value: Double(owned[id] ?? 0)))
                }
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Crowns: " + arena.ranking.map {
            "\($0 == arena.me ? "you" : arena.player($0)?.name ?? "player") \(owned[$0] ?? 0)"
        }.joined(separator: ", "))
    }

    /// You against your rival in the genres you both read, then each top 5.
    @ViewBuilder
    private var versus: some View {
        if let rival = arena.rival {
            let mine = arena.cardColor(for: arena.me, palette: palette)
            let theirs = arena.cardColor(for: rival.id, palette: palette)
            let shared = GenreWars.shared(arena.me, rival.id, board: board)
            if !shared.isEmpty {
                VStack(spacing: 8) {
                    HStack {
                        Text("You").foregroundStyle(mine)
                        Spacer()
                        Text(rival.name).foregroundStyle(theirs)
                    }
                    .font(.caption.weight(.heavy))
                    ForEach(shared, id: \.genre) { item in
                        VersusBar(
                            name: item.genre,
                            left: item.mine,
                            right: item.theirs,
                            leftColor: mine,
                            rightColor: theirs
                        )
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("\(item.genre): you \(item.mine), \(rival.name) \(item.theirs)")
                    }
                }
            }
            HStack(alignment: .top, spacing: 12) {
                topList("Your top genres", GenreWars.genres(of: arena.me, board: board, limit: 5), color: mine)
                topList("\(rival.name)'s", GenreWars.genres(of: rival.id, board: board, limit: 5), color: theirs)
            }
        }
    }

    private func topList(_ title: String, _ genres: [GenreCount], color: Color) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.caption.weight(.heavy)).foregroundStyle(color).lineLimit(1).minimumScaleFactor(0.8)
            if genres.isEmpty {
                Text("—").font(.caption).foregroundStyle(.secondary)
            }
            ForEach(Array(genres.enumerated()), id: \.element.id) { index, genre in
                HStack(spacing: 4) {
                    Text("\(index + 1).").font(.caption.weight(.bold).monospacedDigit()).foregroundStyle(.secondary)
                    Text(genre.genre).font(.caption.weight(.semibold)).lineLimit(1)
                    Spacer(minLength: 2)
                    Text("\(genre.chapters)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// One territory: genre (🔥 when a challenge runs for it), its owner with 👑 or Contested /
/// Unclaimed, the chapter count and everyone's share.
private struct GenreTile: View {
    let arena: ArenaSnapshot
    let territory: GenreTerritory
    let selected: Bool
    let action: () -> Void

    @Environment(\.palette) private var palette
    @Environment(\.colorScheme) private var colorScheme

    private static let live = Color(hex: 0xFF3B5C)

    var body: some View {
        let owner = territory.owner.flatMap(arena.player)
        let color = territory.owner.map { arena.cardColor(for: $0, palette: palette) } ?? .secondary
        let card = palette.card(dark: colorScheme == .dark)
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top, spacing: 6) {
                    Text(territory.live ? "🔥 \(territory.genre)" : territory.genre)
                        .font(.subheadline.weight(.heavy))
                        .lineLimit(2)
                        .minimumScaleFactor(0.8)
                        .multilineTextAlignment(.leading)
                    Spacer(minLength: 2)
                    if territory.live {
                        LiveBadge()
                    }
                }
                HStack(spacing: 6) {
                    status(owner: owner, color: color)
                    Spacer(minLength: 0)
                    Text("\(territory.total)")
                        .font(.caption.weight(.heavy).monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                shares.frame(height: 6)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                LinearGradient(
                    colors: [color.opacity(owner == nil ? 0.05 : 0.22), card],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(
                        territory.live ? Self.live : selected ? color.opacity(0.8) : .clear,
                        lineWidth: territory.live || selected ? 1.5 : 0
                    )
            )
            .shadow(color: territory.live ? Self.live.opacity(0.35) : .clear, radius: 6)
            .opacity(territory.status == .unclaimed ? 0.6 : 1)
        }
        .buttonStyle(PressableStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }

    @ViewBuilder
    private func status(owner: ArenaPlayer?, color: Color) -> some View {
        switch territory.status {
        case .owned:
            if let owner {
                FriendsAvatar(name: owner.name, url: owner.avatarURL, size: 24, color: color)
                    .overlay(alignment: .bottomTrailing) { Text("👑").font(.system(size: 10)).offset(x: 4, y: 3) }
                Text(owner.id == arena.me ? "Yours" : owner.name)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(color)
                    .lineLimit(1)
            }
        case .contested:
            Image(systemName: "flag.2.crossed.fill").font(.caption).foregroundStyle(.secondary)
            Text("Contested").font(.caption.weight(.bold)).foregroundStyle(.secondary)
        case .unclaimed:
            Image(systemName: "flag").font(.caption).foregroundStyle(.secondary)
            Text("Unclaimed").font(.caption.weight(.bold)).foregroundStyle(.secondary)
        }
    }

    /// Everyone's share, side by side in their colours.
    private var shares: some View {
        GeometryReader { proxy in
            HStack(spacing: 2) {
                if territory.total == 0 {
                    Capsule().fill(Color.secondary.opacity(0.15))
                }
                ForEach(territory.counts.filter { $0.chapters > 0 }, id: \.player) { item in
                    Capsule()
                        .fill(arena.cardColor(for: item.player, palette: palette).gradient)
                        .frame(width: max(
                            4,
                            (proxy.size.width - 4) * Double(item.chapters) / Double(max(territory.total, 1))
                        ))
                }
            }
        }
    }

    private var accessibilityText: String {
        let status = switch territory.status {
        case let .owned(id): id == arena.me ? "You own it" : "\(arena.player(id)?.name ?? "Someone") owns it"
        case .contested: "Contested"
        case .unclaimed: "Unclaimed"
        }
        let live = territory.live ? ". A challenge is live for it" : ""
        return "\(territory.genre): \(status), \(LeagueFormat.chapters(territory.total))\(live)"
    }
}

/// One genre's leaderboard; tap a player for their profile.
private struct GenreLeaderboard: View {
    let arena: ArenaSnapshot
    let territory: GenreTerritory

    @Environment(\.palette) private var palette

    var body: some View {
        let top = max(territory.counts.first?.chapters ?? 1, 1)
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(territory.genre).font(.headline.weight(.heavy))
                if let live = arena.activeGenres[territory.genre.lowercased()] {
                    Text("\(live.emoji) \(live.title) is live")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(Color(hex: 0xFF3B5C))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
            }
            ForEach(Array(territory.counts.enumerated()), id: \.element.player) { index, item in
                row(rank: index, item: item, top: top)
            }
        }
        .padding(12)
        .background(Color.secondary.opacity(0.07), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func row(rank: Int, item: PlayerCount, top: Int) -> some View {
        let player = arena.player(item.player)
        let color = arena.cardColor(for: item.player, palette: palette)
        let name = item.player == arena.me ? "You" : player?.name ?? "Player"
        return Button {
            FriendsStore.shared.showPlayer(item.player)
        } label: {
            HStack(spacing: 8) {
                Text(territory.owner == item.player ? "👑" : "\(rank + 1)")
                    .font(.subheadline.weight(.black))
                    .frame(width: 24)
                FriendsAvatar(name: player?.name ?? "?", url: player?.avatarURL, size: 26, color: color)
                Text(name).font(.subheadline.weight(.semibold)).lineLimit(1).frame(minWidth: 50, alignment: .leading)
                GeometryReader { proxy in
                    Capsule()
                        .fill(color.gradient)
                        .frame(width: max(
                            item.chapters > 0 ? 6 : 2,
                            proxy.size.width * Double(item.chapters) / Double(top)
                        ))
                        .frame(maxHeight: .infinity)
                }
                .frame(height: 8)
                Text("\(item.chapters)")
                    .font(.subheadline.weight(.heavy).monospacedDigit())
                    .frame(minWidth: 28, alignment: .trailing)
            }
            .foregroundStyle(.primary)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(name): \(LeagueFormat.chapters(item.chapters)) of \(territory.genre)")
        .accessibilityHint("Opens their profile")
    }
}

/// Two bars growing out from a centred label: yours to the left, theirs to the right.
private struct VersusBar: View {
    let name: String
    let left: Int
    let right: Int
    let leftColor: Color
    let rightColor: Color

    var body: some View {
        let top = Double(max(left, right, 1))
        VStack(spacing: 3) {
            HStack {
                Text("\(left)").fontWeight(left > right ? .black : .regular)
                Spacer()
                Text(name).foregroundStyle(.secondary).lineLimit(1)
                Spacer()
                Text("\(right)").fontWeight(right > left ? .black : .regular)
            }
            .font(.caption.monospacedDigit())
            HStack(spacing: 4) {
                bar(Double(left) / top, color: leftColor, alignment: .trailing)
                bar(Double(right) / top, color: rightColor, alignment: .leading)
            }
            .frame(height: 7)
        }
    }

    private func bar(_ fraction: Double, color: Color, alignment: Alignment) -> some View {
        GeometryReader { proxy in
            ZStack(alignment: alignment) {
                Capsule().fill(Color.secondary.opacity(0.12))
                Capsule().fill(color.gradient).frame(width: max(fraction > 0 ? 6 : 0, proxy.size.width * fraction))
            }
        }
    }
}
