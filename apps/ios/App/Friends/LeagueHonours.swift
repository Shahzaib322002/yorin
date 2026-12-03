import SwiftUI

/// This month's titles: a tile each, with who holds it.
struct LeagueTitlesCard: View {
    let snapshot: LeagueSnapshot

    @Environment(\.palette) private var palette

    var body: some View {
        LeagueCard(title: "Titles", systemImage: "crown.fill", trailing: "This month") {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                ForEach(snapshot.titles) { title in
                    tile(title)
                }
            }
        }
    }

    private func tile(_ title: LeagueTitle) -> some View {
        let holder = title.holder.flatMap(snapshot.member)
        let mine = title.holder == snapshot.me
        let color = title.holder.map { snapshot.color(for: $0, palette: palette) } ?? .secondary
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top) {
                Text(title.kind.emoji).font(.system(size: 28))
                Spacer(minLength: 0)
                if let holder {
                    FriendsAvatar(name: holder.displayName, url: holder.avatarURL, size: 26, color: color)
                }
            }
            Text(title.name)
                .font(.subheadline.weight(.bold))
                .lineLimit(2)
                .minimumScaleFactor(0.8)
            Group {
                if let holder {
                    Text(mine ? "You" : holder.displayName).fontWeight(.semibold).foregroundStyle(color)
                        + Text(title.detail.map { " · \($0)" } ?? "").foregroundStyle(.secondary)
                } else {
                    Text("Up for grabs").foregroundStyle(.secondary)
                }
            }
            .font(.caption)
            .lineLimit(1)
            Text(title.kind.rule)
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, minHeight: 118, alignment: .topLeading)
        .padding(10)
        .background(
            mine ? palette.primary.opacity(0.14) : Color.secondary.opacity(0.07),
            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(mine ? palette.primary.opacity(0.6) : .clear, lineWidth: 1.5)
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText(title, holder: holder, mine: mine))
    }

    private func accessibilityText(_ title: LeagueTitle, holder: BoardEntry?, mine: Bool) -> String {
        let held = if let holder {
            "Held by \(mine ? "you" : holder.displayName)"
        } else {
            "Up for grabs"
        }
        let detail: String = title.detail.map { ", \($0)" } ?? ""
        return "\(title.name). \(held)\(detail). \(title.kind.rule)"
    }
}

/// One player's medals: big totals, then a line per period type.
struct MedalShelf: View {
    let name: String
    /// The player's real name, for the avatar's initial when `name` is "You".
    var avatarName: String?
    let avatarURL: String?
    let color: Color
    let medals: [MedalPeriod: MedalCounts]

    var body: some View {
        let total = medals.values.reduce(into: MedalCounts()) { sum, counts in
            sum.gold += counts.gold
            sum.silver += counts.silver
            sum.bronze += counts.bronze
        }
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                FriendsAvatar(name: avatarName ?? name, url: avatarURL, size: 30, color: color)
                Text(name).font(.subheadline.weight(.semibold)).lineLimit(1)
                Spacer(minLength: 4)
                ForEach(Medal.allCases, id: \.self) { medal in
                    HStack(spacing: 2) {
                        Text(medal.emoji)
                        Text("\(total[medal])").font(.subheadline.weight(.bold).monospacedDigit())
                    }
                    .opacity(total[medal] > 0 ? 1 : 0.35)
                }
            }
            HStack(spacing: 12) {
                ForEach(MedalPeriod.allCases) { period in
                    let counts = medals[period] ?? MedalCounts()
                    Text("\(period.title) \(counts.gold)·\(counts.silver)·\(counts.bronze)")
                }
            }
            .font(.caption2.monospacedDigit())
            .foregroundStyle(.secondary)
            .padding(.leading, 40)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            "\(name): \(total.gold) gold, \(total.silver) silver, \(total.bronze) bronze"
        )
    }
}

/// Each player's most read series in the period, with covers.
struct TopSeriesCard: View {
    let snapshot: LeagueSnapshot

    @Environment(\.palette) private var palette

    var body: some View {
        let players = snapshot.board.filter { !$0.topSeries.isEmpty }
        if !players.isEmpty {
            LeagueCard(title: "Top series", systemImage: "books.vertical.fill", trailing: snapshot.period.title) {
                ForEach(players) { player in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 6) {
                            FriendsAvatar(
                                name: player.displayName,
                                url: player.avatarURL,
                                size: 20,
                                color: snapshot.color(for: player.userID, palette: palette)
                            )
                            Text(player.userID == snapshot.me ? "You" : player.displayName)
                                .font(.subheadline.weight(.semibold))
                        }
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(alignment: .top, spacing: 10) {
                                ForEach(player.topSeries) { series in
                                    cover(series)
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private func cover(_ series: TopSeries) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            ArenaCover(key: series.key, url: series.cover, title: series.title, cornerRadius: 8)
                .frame(width: 72)
                .overlay(alignment: .bottomTrailing) {
                    Text("\(series.chapters)")
                        .font(.caption2.weight(.bold).monospacedDigit())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(.black.opacity(0.6), in: Capsule())
                        .padding(4)
                }
            Text(series.title)
                .font(.caption2.weight(.medium))
                .lineLimit(2)
                .frame(width: 72, alignment: .leading)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(series.title), \(LeagueFormat.chapters(series.chapters))")
    }
}

/// The latest reads of everyone.
struct LeagueFeedCard: View {
    let snapshot: LeagueSnapshot

    @Environment(\.palette) private var palette

    var body: some View {
        // Reads merged with R+ card pulls (v7), newest first.
        let items = CardAlbum.merged(reads: snapshot.feed, pulls: CardStore.shared.feed, limit: 15)
        if !items.isEmpty {
            let shown = items.compactMap { item -> FeedRow? in
                if case let .read(row) = item {
                    return row
                }
                return nil
            }
            LeagueCard(title: "Feed", systemImage: "bolt.fill") {
                ForEach(Array(items.enumerated()), id: \.offset) { _, entry in
                    switch entry {
                    case let .pull(card):
                        CardFeedRow(card: card)
                    case let .read(item):
                        VStack(alignment: .leading, spacing: 6) {
                            Button {
                                FriendsStore.shared.showPlayer(item.userID)
                            } label: {
                                row(item).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityHint("Opens their profile")
                            // Reactions and comments (v6).
                            FeedSocialBar(row: item).padding(.leading, 42)
                        }
                    }
                }
            }
            .task(id: shown.compactMap(\.clientID)) { await ArenaSocialStore.shared.load(shown) }
        }
    }

    private func row(_ item: FeedRow) -> some View {
        let member = snapshot.member(item.userID)
        let name = item.userID == snapshot.me ? "You" : member?.displayName ?? "Someone"
        let chapter = Self.chapterText(item)
        return HStack(spacing: 10) {
            FriendsAvatar(
                name: member?.displayName ?? name,
                url: member?.avatarURL,
                size: 32,
                color: snapshot.color(for: item.userID, palette: palette)
            )
            VStack(alignment: .leading, spacing: 2) {
                (Text(name).fontWeight(.semibold) + Text(" read \(chapter)"))
                    .font(.subheadline)
                    .lineLimit(1)
                Text("\(item.seriesTitle) · \(item.readAt.formatted(.relative(presentation: .named)))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            ArenaCover(key: item.seriesKey, url: item.coverURL, title: item.seriesTitle, cornerRadius: 4)
                .frame(width: 28)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            "\(name) read \(chapter) of \(item.seriesTitle), \(item.readAt.formatted(.relative(presentation: .named)))"
        )
    }

    /// "Ch. 40" from the number, else the chapter's name.
    static func chapterText(_ item: FeedRow) -> String {
        if let number = item.chapterNumber, number >= 0 {
            let text = number.truncatingRemainder(dividingBy: 1) == 0 ? "\(Int(number))" : "\(number)"
            return "Ch. \(text)"
        }
        return item.chapterName ?? "a chapter"
    }
}
