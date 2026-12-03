import Foundation
import MangaData
import MediaCore

/// The anime library's "Group anime seasons" (docs/anime-seasons.md, section 5): one card per franchise, the season
/// watched last, "Continue S2 · E5". Off by default; off changes nothing.
enum AnimeSeasonGrouping {
    static let key = "anime.seasons.groupLibrary"
    static let fillLimit = 30
    static let fillPause: Duration = .seconds(2)

    struct Membership: Hashable {
        /// The franchise's key (its smallest main-season AniList id).
        let franchise: Int64
        /// The season's chip label, "S2".
        let label: String
    }

    static var isOn: Bool {
        UserDefaults.standard.bool(forKey: key)
    }

    /// Collapses the members of each franchise into the one watched last (else added last); the others drop out.
    /// The card shows the franchise's summed new-episode count and its season badge.
    static func group(_ items: [MediaLibraryItem], memberships: [Int64: Membership]) -> [MediaLibraryItem] {
        var byFranchise: [Int64: [MediaLibraryItem]] = [:]
        for item in items {
            if let membership = memberships[item.id] {
                byFranchise[membership.franchise, default: []].append(item)
            }
        }
        var cards: [Int64: MediaLibraryItem] = [:]
        for (franchise, members) in byFranchise {
            guard let lead = members.max(by: { lhs, rhs in
                (lhs.lastSeen, lhs.dateAdded, lhs.id) < (rhs.lastSeen, rhs.dateAdded, rhs.id)
            }) else { continue }
            var card = lead
            card.newEpisodes = members.reduce(0) { $0 + $1.newEpisodes }
            card.groupedIDs = members.map(\.id).sorted()
            if let label = memberships[lead.id]?.label {
                card.seasonBadge = badge(label: label, seen: lead.seen, total: lead.total)
            }
            cards[franchise] = card
        }
        var placed = Set<Int64>()
        return items.compactMap { item in
            guard let membership = memberships[item.id] else { return item }
            guard placed.insert(membership.franchise).inserted else { return nil }
            return cards[membership.franchise]
        }
    }

    /// "Continue S2 · E5", "S2 · Watched", "Start S2".
    static func badge(label: String, seen: Int, total: Int) -> String {
        if total > 0, seen >= total {
            return "\(label) · Watched"
        }
        if seen == 0 {
            return "Start \(label)"
        }
        return "Continue \(label) · E\(seen + 1)"
    }

    /// Which franchise and season each library entry is, from the season cache.
    @MainActor
    static func memberships(anilistIDs: [Int64: String]) -> [Int64: Membership] {
        var result: [Int64: Membership] = [:]
        for (mediaID, value) in anilistIDs {
            guard let id = Int64(value), let list = AnimeSeasonsStore.cached(id), let key = list.key,
                  let season = list.season(id) else { continue }
            result[mediaID] = Membership(franchise: key, label: season.label)
        }
        return result
    }

    @MainActor private static var filling = false
    /// What this app run may still ask AniList for.
    @MainActor private static var budget = fillLimit

    /// Looks up (slowly, at most `fillLimit` per app run) the franchises of library entries not cached yet; true when
    /// anything new was cached.
    @MainActor
    static func fill(anilistIDs: [Int64: String]) async -> Bool {
        guard !filling else { return false }
        filling = true
        defer { filling = false }
        let missing = Set(anilistIDs.values.compactMap(Int64.init)).filter { AnimeSeasonsStore.cached($0) == nil }
        var added = false
        for id in missing.sorted() {
            guard budget > 0 else { break }
            guard AnimeSeasonsStore.cached(id) == nil else { continue }
            budget -= 1
            if await AnimeSeasonsStore.seasons(anilistID: id) != nil {
                added = true
            }
            try? await Task.sleep(for: fillPause)
            if Task.isCancelled {
                break
            }
        }
        return added
    }
}
