import MangaData
import SwiftUI

/// "Races": series you and a friend both read, who is on the higher chapter (README v6 §4).
struct ArenaRacesSection: View {
    let arena: ArenaSnapshot

    @Environment(AppModel.self) private var app
    /// Library manga by series key, to open a race's series.
    @State private var library: [String: Int64] = [:]

    var body: some View {
        if let first = arena.races.first {
            VStack(alignment: .leading, spacing: 12) {
                ArenaSectionTitle("Races", systemImage: "flag.pattern.checkered")
                Text(first.headline(rivalName: name(first.rival)))
                    .font(.system(.headline, design: .rounded).weight(.heavy))
                    .padding(.horizontal, 4)
                ForEach(arena.races.prefix(ArenaRaces.shown)) { race in
                    NavigationLink(value: route(race)) {
                        RaceCard(arena: arena, race: race)
                    }
                    .buttonStyle(.plain)
                }
            }
            .task(id: arena.races.map(\.seriesKey)) { await loadLibrary() }
        }
    }

    private func name(_ id: String) -> String {
        arena.player(id)?.name ?? "Your friend"
    }

    /// The manga's details when it is in the library, else a global search for the title.
    private func route(_ race: SeriesRace) -> Route {
        library[race.seriesKey].map { Route.manga(id: $0) } ?? .globalSearch(query: race.title)
    }

    private func loadLibrary() async {
        let items = await (try? app.database.library()) ?? []
        library = Self.keys(items)
    }

    nonisolated static func keys(_ items: [LibraryManga]) -> [String: Int64] {
        Dictionary(
            items.map { (FriendsHash.seriesKey(sourceID: $0.manga.source, mangaURL: $0.manga.url), $0.id) },
            uniquingKeysWith: { lhs, _ in lhs }
        )
    }
}

/// One race: cover, both players' chapters and last reads, and the gap.
private struct RaceCard: View {
    let arena: ArenaSnapshot
    let race: SeriesRace

    @Environment(\.palette) private var palette

    var body: some View {
        let rival = arena.player(race.rival)
        let rivalName = rival?.name ?? "Friend"
        let total = max(race.mine + race.theirs, 1)
        HStack(spacing: 12) {
            ArenaCover(key: race.seriesKey, url: race.coverURL, title: race.title, cornerRadius: 6)
                .frame(width: 44)
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(race.title).font(.subheadline.weight(.heavy)).lineLimit(1)
                    Spacer(minLength: 4)
                    Text(race.badge(rivalName: rivalName))
                        .font(.caption.weight(.black))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(badgeColor.opacity(0.2)))
                        .foregroundStyle(badgeColor)
                }
                side("You", number: race.mine, last: race.myLastRead, color: palette.primary)
                side(rivalName, number: race.theirs, last: race.theirLastRead, color: Color(hex: 0xFF6B6B))
                GeometryReader { proxy in
                    HStack(spacing: 2) {
                        Capsule().fill(palette.primary).frame(width: proxy.size.width * race.mine / total)
                        Capsule().fill(Color(hex: 0xFF6B6B))
                    }
                }
                .frame(height: 6)
            }
        }
        .themedCard(padding: 12, cornerRadius: 18)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(race.headline(rivalName: rivalName))
        .accessibilityHint("Opens the series")
    }

    private var badgeColor: Color {
        race.tied ? .secondary : race.youLead ? palette.primary : Color(hex: 0xFF6B6B)
    }

    private func side(_ name: String, number: Double, last: Date, color: Color) -> some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(name).font(.caption.weight(.bold)).lineLimit(1)
            Text("Ch. \(ArenaFormat.number(number))").font(.caption.monospacedDigit())
            Spacer(minLength: 4)
            Text(last.formatted(.relative(presentation: .named)))
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }
}
