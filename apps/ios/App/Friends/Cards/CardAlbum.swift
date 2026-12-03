import Foundation

/// The album's filters (CARD_SPEC §11); empty sets mean "all".
struct CardAlbumFilter: Equatable {
    var grades: Set<CardGrade> = []
    var themes: Set<CardTheme> = []
    /// A series key (or the title, for cards without one).
    var series: String?
    var owner: String?

    var isActive: Bool {
        !grades.isEmpty || !themes.isEmpty || series != nil || owner != nil
    }

    func matches(_ card: ShioriCard) -> Bool {
        (grades.isEmpty || grades.contains(card.grade))
            && (themes.isEmpty || themes.contains(card.theme))
            && (series == nil || CardAlbum.seriesID(card) == series)
            && (owner == nil || card.owner == owner)
    }
}

enum CardAlbumSort: String, CaseIterable, Identifiable {
    case newest, oldest, grade, series, owner

    var id: String {
        rawValue
    }

    var title: String {
        switch self {
        case .newest: "Newest"
        case .oldest: "Oldest"
        case .grade: "Rank"
        case .series: "Series"
        case .owner: "Owner"
        }
    }

    /// The sorts offered for a scope (by owner only for everyone's cards).
    static func offered(_ scope: CardCollectionScope) -> [CardAlbumSort] {
        scope == .everyone ? allCases : allCases.filter { $0 != .owner }
    }
}

/// Whose cards the collection shows (§13, §16): mine or every Arena player's, remembered per device.
enum CardCollectionScope: String, CaseIterable, Identifiable {
    case mine, everyone

    static let key = "cards_collection_scope"

    var id: String {
        rawValue
    }

    var title: String {
        switch self {
        case .mine: "Mine"
        case .everyone: "Everyone"
        }
    }

    /// The hub's heading over the grid.
    var heading: String {
        switch self {
        case .mine: "My collection"
        case .everyone: "Everyone's cards"
        }
    }

    /// The scope's cards from the whole Arena album.
    func cards(_ album: [ShioriCard], me: String?) -> [ShioriCard] {
        self == .mine ? album.filter { $0.owner == me } : album
    }
}

enum CardAlbum {
    /// The cards that pass `filter`, in `sort` order. Serials are Arena-wide, so newest = highest
    /// serial. Grade: rarest first; series: A–Z; owner: by `ownerName` A–Z; ties: newest first.
    static func apply(
        _ cards: [ShioriCard],
        filter: CardAlbumFilter,
        sort: CardAlbumSort,
        ownerName: (String) -> String = { $0 }
    ) -> [ShioriCard] {
        let names = sort == .owner ? Dictionary(cards.map { ($0.owner, ownerName($0.owner)) }) { first, _ in first } :
            [:]
        return cards.filter(filter.matches).sorted { lhs, rhs in
            switch sort {
            case .oldest:
                return lhs.serial < rhs.serial
            case .grade where lhs.grade != rhs.grade:
                return lhs.grade > rhs.grade
            case .series:
                let order = lhs.seriesTitle.localizedCaseInsensitiveCompare(rhs.seriesTitle)
                if order != .orderedSame {
                    return order == .orderedAscending
                }
            case .owner:
                let order = (names[lhs.owner] ?? "").localizedCaseInsensitiveCompare(names[rhs.owner] ?? "")
                if order != .orderedSame {
                    return order == .orderedAscending
                }
            default:
                break
            }
            return lhs.serial > rhs.serial
        }
    }

    /// Season sections (§13), newest season first (oldest first for the Oldest sort); inside each,
    /// the cards keep `sorted`'s order. Title: "Season 2 · 2026", the year of the section's newest
    /// card in the Arena's zone.
    static func sections(_ sorted: [ShioriCard], zone: TimeZone, oldestFirst: Bool = false) -> [CardAlbumSection] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let seasons = Dictionary(grouping: sorted, by: \.season)
        return seasons.keys.sorted(by: oldestFirst ? (<) : (>)).compactMap { season in
            guard let cards = seasons[season], let newest = cards.map(\.createdAt).max() else { return nil }
            let year = calendar.component(.year, from: newest)
            return CardAlbumSection(season: season, title: "Season \(season) · \(year)", cards: cards)
        }
    }

    /// The collection as the grid shows it and the pager walks it: a scope's cards
    /// (`CardCollectionScope.cards`), filtered, sorted and in season sections.
    static func collection(
        _ cards: [ShioriCard],
        filter: CardAlbumFilter,
        sort: CardAlbumSort,
        zone: TimeZone,
        ownerName: (String) -> String = { $0 }
    ) -> [CardAlbumSection] {
        let sorted = apply(cards, filter: filter, sort: sort, ownerName: ownerName)
        return sections(sorted, zone: zone, oldestFirst: sort == .oldest)
    }

    static func seriesID(_ card: ShioriCard) -> String {
        card.seriesKey ?? card.seriesTitle
    }

    /// The series in `cards` for the filter menu: (id, title), by title.
    static func series(in cards: [ShioriCard]) -> [(id: String, title: String)] {
        var seen: [String: String] = [:]
        for card in cards {
            seen[seriesID(card)] = seen[seriesID(card)] ?? card.seriesTitle
        }
        return seen.map { ($0.key, $0.value) }
            .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }

    /// How many cards of each grade, every grade listed (rarest last).
    static func counts(_ cards: [ShioriCard]) -> [(grade: CardGrade, count: Int)] {
        CardGrade.allCases.map { grade in (grade, cards.count { $0.grade == grade }) }
    }

    /// The showcase: the rarest grade, a favourite before others, then the oldest pull.
    static func rarest(_ cards: [ShioriCard]) -> ShioriCard? {
        cards.min { lhs, rhs in
            if lhs.grade != rhs.grade {
                return lhs.grade > rhs.grade
            }
            if lhs.favorite != rhs.favorite {
                return lhs.favorite
            }
            return lhs.serial < rhs.serial
        }
    }

    /// The Arena day ("yyyy-MM-dd") of `date` in `zone`, as `card_pulls.day` stores it.
    static func day(_ date: Date, zone: TimeZone) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// "Riku pulled ✦ Epic · The Crimson Swordsman".
    static func feedText(name: String, card: ShioriCard) -> String {
        "\(name) pulled \(card.grade.label) · \(card.cardName)"
    }

    /// Feed entries for R+ pulls merged with reads, newest first.
    static func merged(reads: [FeedRow], pulls: [ShioriCard], limit: Int) -> [CardFeedItem] {
        let items = reads.map(CardFeedItem.read) + pulls.filter(\.grade.isFeedWorthy).map(CardFeedItem.pull)
        return Array(items.sorted { $0.date > $1.date }.prefix(limit))
    }
}

/// One season's cards in the album.
struct CardAlbumSection: Identifiable, Equatable {
    var season: Int
    var title: String
    var cards: [ShioriCard]

    var id: Int {
        season
    }
}

/// The album grid's geometry: as many columns of 104–160 pt cells as fit (12 pt apart), every
/// cell the same width and its card exactly 5:7 of it, from the width alone.
struct CardAlbumGrid: Equatable {
    static let minCell: CGFloat = 104
    static let maxCell: CGFloat = 160
    static let spacing: CGFloat = 12
    static let rowSpacing: CGFloat = 16
    /// The page's side margins.
    static let margin: CGFloat = 16
    /// Laid out at a phone's width until the real one is measured.
    static let fallbackWidth: CGFloat = 343

    let columns: Int
    let cellWidth: CGFloat

    init(width: CGFloat) {
        let width = width > 0 ? width : Self.fallbackWidth
        columns = max(1, Int((width + Self.spacing) / (Self.minCell + Self.spacing)))
        let fill = (width - Self.spacing * CGFloat(columns - 1)) / CGFloat(columns)
        cellWidth = max(1, min(fill, Self.maxCell).rounded(.down))
    }

    /// The card's height in a cell.
    var cardHeight: CGFloat {
        cellWidth * 7 / 5
    }

    /// `cards` in rows of `columns`, each row named by its first card (stable while the order is).
    func rows(_ cards: [ShioriCard]) -> [CardAlbumRow] {
        stride(from: 0, to: cards.count, by: columns).map { start in
            let slice = Array(cards[start ..< min(start + columns, cards.count)])
            return CardAlbumRow(id: slice[0].id, cards: slice)
        }
    }
}

/// One row of the album grid.
struct CardAlbumRow: Identifiable, Equatable {
    let id: String
    let cards: [ShioriCard]
}

/// One line of the Arena feed: a read or a card pull.
enum CardFeedItem: Equatable {
    case read(FeedRow)
    case pull(ShioriCard)

    var date: Date {
        switch self {
        case let .read(row): row.readAt
        case let .pull(card): card.createdAt
        }
    }
}
