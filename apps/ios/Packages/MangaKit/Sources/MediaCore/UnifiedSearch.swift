import Foundation

/// Search › All: results split by type like Stremio. "In your library" first, then Movies, TV shows, Anime and Manga,
/// each a row with "See all". The views collect hits from every place (library, add-on catalogs, AniList, manga
/// sources); this groups, de-duplicates and orders them.
public enum UnifiedSearch {
    public enum Section: String, CaseIterable, Sendable, Identifiable {
        case library
        case movies
        case shows
        case anime
        case manga
        /// Books and light novels of the catalogues (Open Library, Google Books, AniList), when Novels is on.
        case books

        public var id: String {
            rawValue
        }

        public var title: String {
            switch self {
            case .library: "In your library"
            case .movies: "Movies"
            case .shows: "TV shows"
            case .anime: "Anime"
            case .manga: "Manga"
            case .books: "Books"
            }
        }
    }

    /// The section an add-on catalog item of `type` belongs to (Stremio's `movie`, `series`, `anime`, `tv` …).
    public static func section(forCatalogType type: String) -> Section? {
        switch type.lowercased() {
        case "movie", "movies", "film": .movies
        case "series", "show", "tv", "tvshow", "channel": .shows
        case "anime": .anime
        default: nil
        }
    }

    /// A row of results of one section; `items` are all of them, `preview` what the row shows before "See all".
    public struct Row<Item>: Identifiable {
        public let section: Section
        public let items: [Item]
        public let previewLimit: Int

        public var id: String {
            section.rawValue
        }

        public var preview: ArraySlice<Item> {
            items.prefix(previewLimit)
        }

        /// "See all" shows when the row hides some.
        public var hasMore: Bool {
            items.count > previewLimit
        }
    }

    /// The sections in display order, empty ones dropped. Items repeat across catalogs: within a section the first of
    /// each `key` stays; catalog sections drop what "In your library" already shows.
    public static func group<Item>(
        _ hits: [Section: [Item]],
        key: (Item) -> String,
        previewLimit: Int = 12
    ) -> [Row<Item>] {
        let libraryKeys = Set((hits[.library] ?? []).map { normalizedKey(key($0)) })
        return Section.allCases.compactMap { section in
            var seen = Set<String>()
            let items = (hits[section] ?? []).filter { item in
                let k = normalizedKey(key(item))
                guard seen.insert(k).inserted else { return false }
                return section == .library || !libraryKeys.contains(k)
            }
            return items.isEmpty ? nil : Row(section: section, items: items, previewLimit: previewLimit)
        }
    }

    /// One place in the results: a section's row once it has results, else its loading placeholder.
    public enum Slot<Item>: Identifiable {
        case row(Row<Item>)
        case loading(Section)

        public var section: Section {
            switch self {
            case let .row(row): row.section
            case let .loading(section): section
            }
        }

        /// The section: each appears once, so a lazy stack never sees two children with one ID (the placeholder
        /// and the row used to share "movies", which left the placeholder on screen and the rows jumping).
        public var id: String {
            section.rawValue
        }
    }

    /// The results in section order: each section's row, or its placeholder while it is still loading. A section
    /// with neither is left out.
    public static func slots<Item>(rows: [Row<Item>], loading: Set<Section>) -> [Slot<Item>] {
        let bySection = Dictionary(rows.map { ($0.section, $0) }) { first, _ in first }
        return Section.allCases.compactMap { section in
            if let row = bySection[section] {
                return .row(row)
            }
            return loading.contains(section) ? .loading(section) : nil
        }
    }

    /// A search started from inside a section shows only that section's types: the sections not in `sections` are
    /// dropped and "In your library" keeps only the titles whose own type (`librarySection`) is one of them.
    public static func scoped<Item>(
        _ hits: [Section: [Item]],
        to sections: Set<Section>,
        librarySection: (Item) -> Section?
    ) -> [Section: [Item]] {
        var kept = hits.filter { sections.contains($0.key) }
        if let library = kept[.library] {
            kept[.library] = library.filter { item in librarySection(item).map(sections.contains) ?? false }
        }
        return kept
    }

    /// Lowercased, accents and punctuation dropped, spaces collapsed: "Spirited Away!" and "spirited away" match.
    public static func normalizedKey(_ text: String) -> String {
        let folded = text.folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: nil)
        let kept = folded.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? Character($0) : " " }
        return String(kept).split(separator: " ").joined(separator: " ")
    }

    /// Whether a library title matches the query: every word of the query appears in the title (any order).
    public static func libraryMatches(title: String, query: String) -> Bool {
        let words = normalizedKey(query).split(separator: " ")
        guard !words.isEmpty else { return false }
        let haystack = normalizedKey(title)
        return words.allSatisfy { haystack.contains($0) }
    }
}
