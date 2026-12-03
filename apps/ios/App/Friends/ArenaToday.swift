import Observation
import SwiftUI

/// One player's chapters on their own local day (README v9, "Today").
struct TodayEntry: Equatable, Sendable, Identifiable {
    var userID: String
    var name: String
    var score: LeagueScore
    /// Competition style; nil for nobody's medal (0 chapters).
    var place: Int
    var zone: TimeZone

    var id: String {
        userID
    }

    /// 🥇/🥈/🥉 for players with at least one chapter.
    var medal: Medal? {
        score.chapters > 0 ? Medal(rawValue: place) : nil
    }
}

/// The pure rules: each player's zone, the boards to fetch, and the ranked row.
enum LeagueToday {
    /// A player's zone from their published stats, else the Arena's.
    static func zone(_ identifier: String?, fallback: TimeZone) -> TimeZone {
        identifier.flatMap { $0.isEmpty ? nil : TimeZone(identifier: $0) } ?? fallback
    }

    /// Players grouped by zone identifier: one board per distinct zone.
    static func byZone(_ zones: [String: TimeZone]) -> [String: [String]] {
        Dictionary(grouping: zones.keys.sorted()) { zones[$0]?.identifier ?? "" }
    }

    /// Each player's score from the board of their own zone, ranked chapters, then seconds, then
    /// name; places shared on ties (equal chapters and seconds).
    static func entries(
        names: [String: String],
        zones: [String: TimeZone],
        boards: [String: [BoardEntry]]
    ) -> [TodayEntry] {
        var scores: [String: LeagueScore] = [:]
        for (id, zone) in zones {
            let row = boards[zone.identifier]?.first { $0.userID == id }
            scores[id] = LeagueScore(chapters: row?.chapters ?? 0, seconds: row?.seconds ?? 0)
        }
        let places = LeagueMath.places(scores)
        return scores.map { id, score in
            TodayEntry(
                userID: id,
                name: names[id] ?? "Unknown player",
                score: score,
                place: places[id] ?? 1,
                zone: zones[id] ?? .current
            )
        }
        .sorted { lhs, rhs in
            if lhs.score.chapters != rhs.score.chapters {
                return lhs.score.chapters > rhs.score.chapters
            }
            if lhs.score.seconds != rhs.score.seconds {
                return lhs.score.seconds > rhs.score.seconds
            }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }
}

/// Loads the Today row with every Arena load: the players' zones from `profile_stats`, then one
/// `league_board` per distinct zone over that zone's local day.
@MainActor
@Observable
final class ArenaTodayStore {
    static let shared = ArenaTodayStore()

    private(set) var entries: [TodayEntry] = []

    func load(_ arena: ArenaSnapshot) async {
        guard let service = FriendsStore.shared.service else { return }
        let ids = Array(arena.players.keys)
        let stats = await (try? (service as? any ArenaExtrasService)?.stats(users: ids)) ?? []
        let published = Dictionary(stats.map { ($0.userID, $0.stats.timezone) }) { first, _ in first }
        var zones: [String: TimeZone] = [:]
        for id in ids {
            zones[id] = LeagueToday.zone(published[id], fallback: arena.zone)
        }
        var boards: [String: [BoardEntry]] = [:]
        for (identifier, players) in LeagueToday.byZone(zones) {
            guard let zone = players.first.flatMap({ zones[$0] }) else { continue }
            let day = LeagueCalendar.interval(.today, now: arena.now, zone: zone)
            guard let board = try? await service.board(league: arena.league.id, from: day.start, to: day.end) else {
                entries = []
                return
            }
            boards[identifier] = board
        }
        entries = LeagueToday.entries(
            names: arena.players.mapValues { $0.id == arena.me ? "You" : $0.name },
            zones: zones,
            boards: boards
        )
    }
}

/// "Today": each player's chapters on their own local day, as a small leaderboard.
struct ArenaTodayCard: View {
    let arena: ArenaSnapshot

    @Environment(\.palette) private var palette
    private var store: ArenaTodayStore {
        .shared
    }

    var body: some View {
        Group {
            if !store.entries.isEmpty {
                LeagueCard(title: "Today", systemImage: "sun.max.fill", trailing: "your local day") {
                    ForEach(store.entries) { entry in
                        row(entry)
                    }
                }
            }
        }
        .task(id: arena.now) { await store.load(arena) }
    }

    private func row(_ entry: TodayEntry) -> some View {
        let player = arena.player(entry.userID)
        return HStack(spacing: 10) {
            Text(entry.medal?.emoji ?? "\(entry.place).")
                .font(.subheadline.weight(.bold).monospacedDigit())
                .frame(width: 26)
            FriendsAvatar(
                name: player?.name ?? entry.name,
                url: player?.avatarURL,
                size: 26,
                color: arena.cardColor(for: entry.userID, palette: palette)
            )
            VStack(alignment: .leading, spacing: 1) {
                Text(entry.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                if entry.zone.identifier != arena.zone.identifier {
                    Text(entry.zone.abbreviation(for: arena.now) ?? entry.zone.identifier)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 4)
            Text("\(entry.score.chapters) ch")
                .font(.system(.subheadline, design: .rounded).weight(.heavy).monospacedDigit())
            Text(ActivityDay.minutes(entry.score.seconds))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(minWidth: 52, alignment: .trailing)
        }
        .accessibilityElement(children: .combine)
    }
}
