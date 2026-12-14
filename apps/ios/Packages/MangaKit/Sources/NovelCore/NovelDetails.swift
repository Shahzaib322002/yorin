import Foundation

// Details from catalogs for a novel's title page (docs/NOVELS_PLAN.md, "Details from catalogs"): Open Library and
// Google Books for books, AniList (format NOVEL) for light and web novels. Pure logic, pinned by
// `contracts/fixtures/novels/details/`: the auto-match score (integer maths, so every platform gets the same number),
// the stored link, the parsers of the catalogs' answers, the cache rules, how the page fills gaps and which cover a
// card shows. The app makes the requests.

public enum DetailsCatalog: String, Codable, Sendable, CaseIterable {
    case openLibrary = "openlibrary"
    case googleBooks = "googlebooks"
    case aniList = "anilist"

    /// What the page says: "From Open Library".
    public var label: String {
        switch self {
        case .openLibrary: "Open Library"
        case .googleBooks: "Google Books"
        case .aniList: "AniList"
        }
    }

    /// The catalogs searched for an entry: books (a book file or a plugin novel tagged book) use the book catalogs,
    /// everything else AniList's light novels.
    public static func searched(book: Bool) -> [DetailsCatalog] {
        book ? [.openLibrary, .googleBooks] : [.aniList]
    }
}

public struct DetailsSeries: Codable, Hashable, Sendable {
    public var name: String
    public var position: Double?

    public init(name: String, position: Double?) {
        self.name = name
        self.position = position
    }
}

/// What a catalog knows about one work. Search results fill what the search gives; the by-id fetch fills the rest.
public struct NovelCatalogDetails: Codable, Hashable, Sendable {
    public var catalog: DetailsCatalog
    public var id: String
    public var title: String
    /// Other titles of the work (AniList's romaji, english, native); only used to match.
    public var altTitles: [String] = []
    public var authors: [String] = []
    public var year: Int64?
    public var coverUrl: String?
    public var description: String?
    public var genres: [String] = []
    /// 0 to 5, one decimal.
    public var rating: Double?
    public var ratingCount: Int64?
    public var pages: Int64?
    public var publisher: String?
    public var series: DetailsSeries?
    public var isbn: String?
    public var linkUrl: String?

    public init(catalog: DetailsCatalog, id: String, title: String) {
        self.catalog = catalog
        self.id = id
        self.title = title
    }

    private enum Keys: String, CodingKey {
        case catalog, id, title, altTitles, authors, year, coverUrl, description, genres, rating, ratingCount
        case pages, publisher, series, isbn, linkUrl
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: Keys.self)
        try self.init(
            catalog: values.decode(DetailsCatalog.self, forKey: .catalog),
            id: values.decode(String.self, forKey: .id),
            title: values.decode(String.self, forKey: .title)
        )
        altTitles = try values.decodeIfPresent([String].self, forKey: .altTitles) ?? []
        authors = try values.decodeIfPresent([String].self, forKey: .authors) ?? []
        year = try values.decodeIfPresent(Int64.self, forKey: .year)
        coverUrl = try values.decodeIfPresent(String.self, forKey: .coverUrl)
        description = try values.decodeIfPresent(String.self, forKey: .description)
        genres = try values.decodeIfPresent([String].self, forKey: .genres) ?? []
        rating = try values.decodeIfPresent(Double.self, forKey: .rating)
        ratingCount = try values.decodeIfPresent(Int64.self, forKey: .ratingCount)
        pages = try values.decodeIfPresent(Int64.self, forKey: .pages)
        publisher = try values.decodeIfPresent(String.self, forKey: .publisher)
        series = try values.decodeIfPresent(DetailsSeries.self, forKey: .series)
        isbn = try values.decodeIfPresent(String.self, forKey: .isbn)
        linkUrl = try values.decodeIfPresent(String.self, forKey: .linkUrl)
    }

    public func encode(to encoder: Encoder) throws {
        var out = encoder.container(keyedBy: Keys.self)
        try out.encode(catalog, forKey: .catalog)
        try out.encode(id, forKey: .id)
        try out.encode(title, forKey: .title)
        if !altTitles.isEmpty {
            try out.encode(altTitles, forKey: .altTitles)
        }
        try out.encode(authors, forKey: .authors)
        try out.encodeIfPresent(year, forKey: .year)
        try out.encodeIfPresent(coverUrl, forKey: .coverUrl)
        try out.encodeIfPresent(description, forKey: .description)
        try out.encode(genres, forKey: .genres)
        try out.encodeIfPresent(rating, forKey: .rating)
        try out.encodeIfPresent(ratingCount, forKey: .ratingCount)
        try out.encodeIfPresent(pages, forKey: .pages)
        try out.encodeIfPresent(publisher, forKey: .publisher)
        try out.encodeIfPresent(series, forKey: .series)
        try out.encodeIfPresent(isbn, forKey: .isbn)
        try out.encodeIfPresent(linkUrl, forKey: .linkUrl)
    }
}

// MARK: - The stored link

/// The link of a novel to a catalog entry, kept in `novel_external_id` under provider `details`
/// (`<catalog>:<id>:<auto|manual>`, or `none:manual`). No schema change.
public enum NovelDetailsLink {
    public static let provider = "details"

    public struct Link: Hashable, Sendable {
        public var catalog: DetailsCatalog
        public var id: String
        public var manual: Bool

        public init(catalog: DetailsCatalog, id: String, manual: Bool) {
            self.catalog = catalog
            self.id = id
            self.manual = manual
        }
    }

    public enum State: Hashable, Sendable {
        /// No row: nothing was ever matched; the page may auto-match.
        case unset
        /// `none:manual`: the user unlinked; never auto-match again.
        case unlinked
        case linked(Link)
    }

    /// Split on the first two `:`. A value that does not parse counts as no row.
    public static func parse(_ value: String?) -> State {
        guard let value else { return .unset }
        if value == "none:manual" {
            return .unlinked
        }
        let parts = value.split(separator: ":", maxSplits: 2, omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 3, let catalog = DetailsCatalog(rawValue: parts[0]),
              parts[2] == "auto" || parts[2] == "manual", !parts[1].isEmpty else { return .unset }
        return .linked(Link(catalog: catalog, id: parts[1], manual: parts[2] == "manual"))
    }

    public static func format(_ state: State) -> String {
        switch state {
        case .unset, .unlinked: "none:manual"
        case let .linked(link): "\(link.catalog.rawValue):\(link.id):\(link.manual ? "manual" : "auto")"
        }
    }

    /// What an auto-match may write: only where there is no row. A manual choice (or an unlink) is never overridden.
    public static func afterAuto(_ state: State, found: Link) -> State? {
        guard state == .unset else { return nil }
        return .linked(Link(catalog: found.catalog, id: found.id, manual: false))
    }

    /// A manual choice always wins.
    public static func afterManual(_ chosen: Link) -> State {
        .linked(Link(catalog: chosen.catalog, id: chosen.id, manual: true))
    }

    public static var afterUnlink: State {
        .unlinked
    }
}

// MARK: - Matching

/// What the page knows about the entry.
public struct NovelDetailsQuery: Hashable, Sendable {
    public var title: String
    /// The entry's author field as saved ("A & B", "Last, First").
    public var author: String?
    public var year: Int64?

    public init(title: String, author: String? = nil, year: Int64? = nil) {
        self.title = title
        self.author = author
        self.year = year
    }
}

public enum NovelDetailsMatch {
    /// A candidate is accepted when its score (0 to 100) reaches this.
    public static let threshold = 80

    private static let markers = [
        "summary", "study guide", "analysis", "workbook", "companion", "omnibus", "box set", "boxed set", "boxset",
        "collection", "trivia", "cliffsnotes", "sparknotes", "critical essays",
    ]

    /// Splits an author field into names: `;`, `&`, ` and `, ` / `. A comma stays ("Last, First").
    public static func splitAuthors(_ author: String) -> [String] {
        author
            .replacingOccurrences(of: " and ", with: ";")
            .replacingOccurrences(of: " & ", with: ";")
            .replacingOccurrences(of: "&", with: ";")
            .replacingOccurrences(of: " / ", with: ";")
            .split(separator: ";", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    /// Whether two titles read the same once normalised (NFKC, lowercase, letters and digits only).
    public static func sameTitle(_ lhs: String, _ rhs: String) -> Bool {
        BookCatalogs.normalise(lhs) == BookCatalogs.normalise(rhs)
    }

    private static func words(_ text: String) -> [String] {
        BookCatalogs.normalise(text).split(separator: " ").map(String.init)
    }

    private static func isVolumeWord(_ word: String) -> Bool {
        ["vol", "volume", "book", "part", "bk", "no"].contains(word)
    }

    /// The words of a title that matter (main title, no leading article, no volume marker) and its volume number.
    static func titleWords(_ title: String) -> (words: [String], volume: UInt32?) {
        var list = words(BookCatalogs.mainTitle(title))
        var volume: UInt32?
        let count = list.count
        if count >= 3, isVolumeWord(list[count - 2]) {
            if let value = UInt32(list[count - 1]) {
                volume = value
                list.removeLast(2)
            }
        } else if count >= 2, let value = UInt32(list[count - 1]), value <= 99 {
            volume = value
            list.removeLast()
        }
        if list.count > 1, ["the", "a", "an"].contains(list[0]) {
            list.removeFirst()
        }
        return (list, volume)
    }

    /// 0 to 100: how much two titles are the same work.
    static func titlePoints(_ query: String, _ candidate: String) -> Int {
        let (wanted, wantedVolume) = titleWords(query)
        let (found, foundVolume) = titleWords(candidate)
        if wanted.isEmpty || found.isEmpty {
            return 0
        }
        if let wantedVolume, let foundVolume, wantedVolume != foundVolume {
            return 0
        }
        let (short, long) = wanted.count <= found.count ? (wanted, found) : (found, wanted)
        let base: Int
        if wanted == found {
            base = 100
        } else if (0 ... long.count - short.count).contains(where: { Array(long[$0 ..< $0 + short.count]) == short }) {
            base = 95 * short.count / long.count
        } else {
            let shared = wanted.filter { found.contains($0) }.count
            let union = wanted.count + found.count - shared
            base = 60 * shared / union
        }
        return (wantedVolume == nil) != (foundVolume == nil) ? base * 90 / 100 : base
    }

    /// Surnames of "Last, First" and "First Last" names alike; words of one letter dropped (by bytes, as desktop).
    static func surnames(_ authors: [String]) -> [String] {
        authors.flatMap { author -> [String] in
            let name: String = if let comma = author.firstIndex(of: ",") {
                String(author[..<comma])
            } else {
                author.split(separator: " ", omittingEmptySubsequences: false).last.map(String.init) ?? author
            }
            return words(name)
        }.filter { $0.utf8.count > 1 }
    }

    /// The score of one candidate, 0 to 100: `(60 title + 30 author + 10 year) / 100`, minus 50 for a candidate whose
    /// title carries a marker such as "study guide" or "omnibus" that the entry's title does not.
    public static func score(_ query: NovelDetailsQuery, _ candidate: NovelCatalogDetails) -> Int {
        let title = ([candidate.title] + candidate.altTitles).map { titlePoints(query.title, $0) }.max() ?? 0
        let wanted = query.author.map(splitAuthors) ?? []
        let (ours, theirs) = (surnames(wanted), surnames(candidate.authors))
        let author = if ours.isEmpty || theirs.isEmpty {
            50
        } else if ours.contains(where: { theirs.contains($0) }) {
            100
        } else {
            0
        }
        let year = if let x = query.year, let y = candidate.year, abs(x - y) <= 1 {
            100
        } else {
            50
        }
        var points = (60 * title + 30 * author + 10 * year) / 100
        let queryText = BookCatalogs.normalise(query.title)
        let candidateText = BookCatalogs.normalise(candidate.title)
        if markers.contains(where: { candidateText.contains($0) && !queryText.contains($0) }) {
            points = max(0, points - 50)
        }
        return points
    }

    /// The best candidate at or above the threshold (the first of equal scores), with its score.
    public static func best(
        _ query: NovelDetailsQuery,
        in candidates: [NovelCatalogDetails]
    ) -> (details: NovelCatalogDetails, score: Int)? {
        var best: (NovelCatalogDetails, Int)?
        for candidate in candidates {
            let points = score(query, candidate)
            if points >= threshold, best == nil || points > best!.1 {
                best = (candidate, points)
            }
        }
        return best.map { (details: $0.0, score: $0.1) }
    }
}
