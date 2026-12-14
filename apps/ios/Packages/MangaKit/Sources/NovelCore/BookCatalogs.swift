import Foundation

/// One book, merged over the catalogues that know it. Ids stay nil where a catalogue does not list it.
public struct CatalogBook: Equatable, Hashable, Sendable, Identifiable {
    public var title: String
    public var authors: [String]
    public var year: Int?
    public var coverURL: String?
    public var description: String?
    /// ISBN-13 where known, else ISBN-10.
    public var isbn: String?
    /// The Open Library work id (`OL27482W`).
    public var openLibrary: String?
    public var google: String?
    public var anilist: String?
    /// A light novel (AniList's format NOVEL): the library tags it as one.
    public var lightNovel: Bool

    public init(
        title: String,
        authors: [String] = [],
        year: Int? = nil,
        coverURL: String? = nil,
        description: String? = nil,
        isbn: String? = nil,
        openLibrary: String? = nil,
        google: String? = nil,
        anilist: String? = nil,
        lightNovel: Bool = false
    ) {
        self.title = title
        self.authors = authors
        self.year = year
        self.coverURL = coverURL
        self.description = description
        self.isbn = isbn
        self.openLibrary = openLibrary
        self.google = google
        self.anilist = anilist
        self.lightNovel = lightNovel
    }

    /// A catalogue id with the title: a title alone repeats across editions.
    public var id: String {
        title + (openLibrary ?? anilist ?? google ?? isbn ?? "")
    }

    /// The `novel_external_id` pairs this book gives (Google's id is not stored).
    public var externalIDs: [String: String] {
        var out: [String: String] = [:]
        if let openLibrary {
            out["openlibrary"] = openLibrary
        }
        if let isbn {
            out["isbn"] = isbn
        }
        if let anilist {
            out["anilist"] = anilist
        }
        return out
    }
}

/// Book search and metadata: Open Library, Google Books and AniList light novels merged into one `CatalogBook`, and the
/// rule for "Find a copy". Ported from desktop's `yorin_novel::books` and Android's `BookCatalogs`, tested on the same
/// samples.
///
/// - Open Library: `search.json`, `trending/daily.json`, covers by cover id (no key; checked 2026-12-07).
/// - Google Books: documented to work without a key, but its shared keyless quota answered HTTP 429 when checked
///   (2026-12-07), so it is only a second source: a failure leaves Open Library's answer alone.
public enum BookCatalogs {
    /// Generic, nothing about the user.
    public static let userAgent = "Yorin (https://yorin.app)"

    private static let openLibrarySearch = "https://openlibrary.org/search.json"
    private static let openLibraryTrending = "https://openlibrary.org/trending/daily.json"
    private static let openLibraryCovers = "https://covers.openlibrary.org"
    private static let googleBooks = "https://www.googleapis.com/books/v1/volumes"

    public static func openLibrarySearchURL(_ query: String, limit: Int) -> String {
        let text = Opds.encodeComponent(query.trimmingCharacters(in: .whitespacesAndNewlines))
        return "\(openLibrarySearch)?q=\(text)&limit=\(limit)"
            + "&fields=key,title,subtitle,author_name,first_publish_year,cover_i,isbn"
    }

    public static func openLibraryTrendingURL(limit: Int) -> String {
        "\(openLibraryTrending)?limit=\(limit)"
    }

    /// A cover by its Open Library cover id (`M` is about 180 px wide).
    public static func openLibraryCover(id: Int64) -> String {
        "\(openLibraryCovers)/b/id/\(id)-M.jpg"
    }

    public static func googleBooksURL(_ query: String, limit: Int) -> String {
        let text = Opds.encodeComponent(query.trimmingCharacters(in: .whitespacesAndNewlines))
        return "\(googleBooks)?q=\(text)&maxResults=\(limit)&printType=books"
            + "&fields=items(id,volumeInfo(title,subtitle,authors,publishedDate,description,"
            + "industryIdentifiers,imageLinks))"
    }

    // MARK: Parsing

    private static func strings(_ value: Any?) -> [String] {
        (value as? [Any] ?? []).compactMap { ($0 as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    private static func integer(_ value: Any?) -> Int64? {
        if let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() {
            return number.int64Value
        }
        return nil
    }

    /// An ISBN-13 from a list, else the first ISBN-10 (digits and a trailing X).
    static func bestISBN(_ list: [String]) -> String? {
        let clean = list.map { $0.replacingOccurrences(of: "-", with: "") }
        return clean.first { $0.count == 13 && $0.allSatisfy(\.isASCIIDigit) }
            ?? clean.first { $0.count == 10 && $0.prefix(9).allSatisfy(\.isASCIIDigit) }
    }

    private static func workID(_ key: String) -> String? {
        key.hasPrefix("/works/") && key.count > "/works/".count ? String(key.dropFirst("/works/".count)) : nil
    }

    /// "Title: Subtitle" unless the subtitle is already in the title.
    private static func titled(_ title: String, _ subtitle: String?) -> String {
        let sub = subtitle?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        let main = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if let sub, !title.lowercased().contains(sub.lowercased()) {
            return "\(main): \(sub)"
        }
        return main
    }

    /// The books in an Open Library answer: `docs` of `search.json`, or `works` of the trending lists.
    public static func parseOpenLibrary(_ json: Any?) -> [CatalogBook] {
        let root = json as? [String: Any] ?? [:]
        let list = (root["docs"] as? [Any]) ?? (root["works"] as? [Any]) ?? []
        return list.compactMap { element in
            guard let doc = element as? [String: Any],
                  let title = (doc["title"] as? String)?.nilIfBlank else { return nil }
            return CatalogBook(
                title: titled(title, doc["subtitle"] as? String),
                authors: strings(doc["author_name"]),
                year: integer(doc["first_publish_year"]).map(Int.init),
                coverURL: integer(doc["cover_i"]).flatMap { $0 > 0 ? openLibraryCover(id: $0) : nil },
                isbn: bestISBN(strings(doc["isbn"])),
                openLibrary: (doc["key"] as? String).flatMap(workID)
            )
        }
    }

    /// A Google Books thumbnail over https (the API answers `http://`).
    private static func https(_ url: String) -> String {
        url.hasPrefix("http://") ? "https://" + url.dropFirst("http://".count) : url
    }

    /// An answer without `items` (a quota error) is an empty list.
    public static func parseGoogleBooks(_ json: Any?) -> [CatalogBook] {
        let items = (json as? [String: Any])?["items"] as? [Any] ?? []
        return items.compactMap { element in
            guard let item = element as? [String: Any],
                  let info = item["volumeInfo"] as? [String: Any],
                  let title = (info["title"] as? String)?.nilIfBlank else { return nil }
            let ids = (info["industryIdentifiers"] as? [Any] ?? []).compactMap { entry -> String? in
                guard let object = entry as? [String: Any], let type = object["type"] as? String,
                      type == "ISBN_13" || type == "ISBN_10" else { return nil }
                return object["identifier"] as? String
            }
            let images = info["imageLinks"] as? [String: Any]
            return CatalogBook(
                title: titled(title, info["subtitle"] as? String),
                authors: strings(info["authors"]),
                year: (info["publishedDate"] as? String).flatMap { Int($0.prefix(4)) },
                coverURL: ((images?["thumbnail"] as? String) ?? (images?["smallThumbnail"] as? String)).map(https),
                description: (info["description"] as? String)?
                    .trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty,
                isbn: bestISBN(ids),
                google: item["id"] as? String
            )
        }
    }

    // MARK: Merging

    /// NFKC, lowercase, words of letters and digits only, single spaces.
    static func normalise(_ text: String) -> String {
        var words: [String] = []
        var current = ""
        for scalar in text.precomposedStringWithCompatibilityMapping.lowercased().unicodeScalars {
            switch scalar.properties.generalCategory {
            case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter,
                 .decimalNumber, .letterNumber, .otherNumber:
                current.unicodeScalars.append(scalar)
            default:
                if !current.isEmpty {
                    words.append(current)
                    current = ""
                }
            }
        }
        if !current.isEmpty {
            words.append(current)
        }
        return words.joined(separator: " ")
    }

    /// The title without its subtitle ("Title: Subtitle", "Title (series)").
    public static func mainTitle(_ title: String) -> String {
        let cut = title.firstIndex { $0 == ":" || $0 == "(" } ?? title.endIndex
        return title[..<cut].trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func lastWord(_ name: String) -> String {
        name.split(separator: " ", omittingEmptySubsequences: false).last.map(String.init) ?? name
    }

    /// The key two catalogue entries of one book share: the main title and first author's surname.
    private static func key(_ book: CatalogBook) -> String {
        let surname = book.authors.first.map { normalise(lastWord($0)) } ?? ""
        return "\(normalise(mainTitle(book.title)))|\(surname)"
    }

    /// Merges lists of results, each in relevance order: lists interleave (every catalogue's best match first), a book
    /// two catalogues share becomes one (the first copy leads, gaps in it are filled from the others), and `limit`
    /// caps the result.
    public static func merge(_ lists: [[CatalogBook]], limit: Int) -> [CatalogBook] {
        var out: [CatalogBook] = []
        let longest = lists.map(\.count).max() ?? 0
        for index in 0 ..< longest {
            for list in lists where index < list.count {
                let book = list[index]
                let bookKey = key(book)
                if let at = out.firstIndex(where: { other in
                    key(other) == bookKey || (other.isbn != nil && other.isbn == book.isbn)
                }) {
                    out[at] = fill(out[at], from: book)
                } else {
                    out.append(book)
                }
            }
        }
        return Array(out.prefix(limit))
    }

    private static func fill(_ into: CatalogBook, from: CatalogBook) -> CatalogBook {
        var out = into
        if out.authors.isEmpty {
            out.authors = from.authors
        }
        out.year = out.year ?? from.year
        out.coverURL = out.coverURL ?? from.coverURL
        out.description = out.description ?? from.description
        out.isbn = out.isbn ?? from.isbn
        out.openLibrary = out.openLibrary ?? from.openLibrary
        out.google = out.google ?? from.google
        out.anilist = out.anilist ?? from.anilist
        out.lightNovel = out.lightNovel || from.lightNovel
        return out
    }

    // MARK: Find a copy

    /// What to type in a source's search box for `book`: the title without its subtitle, plus the first author's
    /// surname for catalogues that search authors too (`withAuthor`).
    public static func copyQuery(_ book: CatalogBook, withAuthor: Bool) -> String {
        let title = mainTitle(book.title)
        guard withAuthor, let author = book.authors.first else { return title }
        return "\(title) \(lastWord(author))"
    }

    private static func words(_ text: String) -> [String] {
        normalise(text).split(separator: " ").map(String.init)
    }

    /// Surnames of "Last, First" and "First Last" names alike (Gutenberg lists "Tolkien, J. R. R.").
    private static func surnames(_ authors: [String]) -> [String] {
        authors.flatMap { author -> [String] in
            let name = author.contains(",")
                ? String(author.prefix { $0 != "," })
                : lastWord(author)
            return words(name)
        }.filter { $0.count > 1 }
    }

    /// Whether a source's result (`title`, and `authors` where the source gives them) is the book looked for: the
    /// same title (after dropping a subtitle and the `a`/`an`/`the` lead), or one containing the other when the
    /// shorter has at least two words; and, when both sides name authors, a surname in common.
    public static func isCopy(_ book: CatalogBook, title: String, authors: [String]) -> Bool {
        func strip(_ text: String) -> [String] {
            let list = words(mainTitle(text))
            return list.count > 1 && ["the", "a", "an"].contains(list[0]) ? Array(list.dropFirst()) : list
        }
        let want = strip(book.title)
        let got = strip(title)
        guard !want.isEmpty, !got.isEmpty else { return false }
        let (short, long) = want.count <= got.count ? (want, got) : (got, want)
        let inside = short.count >= 2 && long.count >= short.count
            && (0 ... long.count - short.count).contains { Array(long[$0 ..< $0 + short.count]) == short }
        guard want == got || inside else { return false }
        let wanted = surnames(book.authors)
        let found = surnames(authors)
        return wanted.isEmpty || found.isEmpty || wanted.contains { found.contains($0) }
    }
}

/// AniList's light novels (the MANGA type, format NOVEL) as book metadata: search and Discover's trending row. The
/// request goes through the app's AniList client; this holds the documents and reads the answer.
public enum AniListLightNovels {
    private static let fields = "id title { userPreferred romaji english } coverImage { large } "
        + "description(asHtml: false) startDate { year } format"

    public static let search = "query ($search: String, $perPage: Int) { Page(perPage: $perPage) "
        + "{ media(search: $search, type: MANGA, format: NOVEL, isAdult: false) { \(fields) } } }"

    public static let trending = "query ($sort: [MediaSort], $perPage: Int) { Page(page: 1, perPage: $perPage) "
        + "{ media(type: MANGA, sort: $sort, isAdult: false, format: NOVEL) { \(fields) } } }"

    /// The books in the `data` of an answer; AniList gives no authors.
    public static func parse(data: Any?) -> [CatalogBook] {
        let page = (data as? [String: Any])?["Page"] as? [String: Any]
        return (page?["media"] as? [Any] ?? []).compactMap { element in
            guard let media = element as? [String: Any],
                  let id = (media["id"] as? NSNumber)?.int64Value, id > 0 else { return nil }
            let titles = media["title"] as? [String: Any]
            guard let title = ["userPreferred", "english", "romaji"]
                .lazy.compactMap({ (titles?[$0] as? String)?.nilIfBlank }).first else { return nil }
            let description = (media["description"] as? String)?
                .replacingOccurrences(of: "<[^>]*>", with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
            return CatalogBook(
                title: title,
                year: ((media["startDate"] as? [String: Any])?["year"] as? NSNumber)?.intValue,
                coverURL: (media["coverImage"] as? [String: Any])?["large"] as? String,
                description: description,
                anilist: String(id),
                lightNovel: true
            )
        }
    }
}

private extension Character {
    var isASCIIDigit: Bool {
        isASCII && isNumber
    }
}

private extension String {
    var nilIfEmpty: String? {
        isEmpty ? nil : self
    }

    var nilIfBlank: String? {
        trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : self
    }
}
