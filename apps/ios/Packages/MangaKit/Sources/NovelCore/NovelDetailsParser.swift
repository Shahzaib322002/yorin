import Foundation

// MARK: - Requests

public enum NovelDetailsRequests {
    static let openLibraryFields = "key,title,subtitle,author_name,first_publish_year,cover_i,isbn,ratings_average,"
        + "ratings_count,number_of_pages_median,publisher,subject"

    public static func openLibrarySearch(title: String, author: String?, limit: Int) -> String {
        var url = "https://openlibrary.org/search.json?title=\(Opds.encodeComponent(trimmed(BookCatalogs.mainTitle(title))))"
        if let first = author.map(NovelDetailsMatch.splitAuthors)?.first {
            url += "&author=\(Opds.encodeComponent(trimmed(first)))"
        }
        return "\(url)&limit=\(limit)&fields=\(openLibraryFields)"
    }

    /// One work by id (the search with `key:`; the description comes from `openLibraryWork`).
    public static func openLibraryByID(_ id: String) -> String {
        "https://openlibrary.org/search.json?q=key%3A%2Fworks%2F\(Opds.encodeComponent(trimmed(id)))&limit=1"
            + "&fields=\(openLibraryFields)"
    }

    public static func openLibraryWork(_ id: String) -> String {
        "https://openlibrary.org/works/\(Opds.encodeComponent(trimmed(id))).json"
    }

    public static func googleBooksSearch(title: String, author: String?, limit: Int) -> String {
        var query = "intitle:\"\(BookCatalogs.mainTitle(title))\""
        if let first = author.map(NovelDetailsMatch.splitAuthors)?.first {
            query += " inauthor:\"\(first)\""
        }
        return "https://www.googleapis.com/books/v1/volumes?q=\(Opds.encodeComponent(trimmed(query)))"
            + "&maxResults=\(limit)&printType=books"
    }

    public static func googleBooksVolume(_ id: String) -> String {
        "https://www.googleapis.com/books/v1/volumes/\(Opds.encodeComponent(trimmed(id)))"
    }

    static let aniListFields = "id title { userPreferred romaji english native } coverImage { large extraLarge } "
        + "description(asHtml: false) genres averageScore volumes chapters startDate { year } siteUrl "
        + "staff(perPage: 4, sort: RELEVANCE) { edges { role node { name { full } } } }"

    /// Variables: `{"search": "<title>"}`. Public, no token; adult titles left out like Discover.
    public static let aniListSearch = "query ($search: String) { Page(page: 1, perPage: 10) { media(type: MANGA, "
        + "format: NOVEL, search: $search, isAdult: false) { \(aniListFields) } } }"

    /// Variables: `{"id": <number>}`.
    public static let aniListMedia = "query ($id: Int) { Media(id: $id, type: MANGA) { \(aniListFields) } }"

    private static func trimmed(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// MARK: - Parsers

public enum NovelDetailsParser {
    private static func text(_ value: Any?) -> String? {
        (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
    }

    private static func strings(_ value: Any?) -> [String] {
        (value as? [Any] ?? []).compactMap(text)
    }

    private static func number(_ value: Any?) -> NSNumber? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        return number
    }

    private static func integer(_ value: Any?) -> Int64? {
        number(value).map(\.int64Value)
    }

    private static func double(_ value: Any?) -> Double? {
        number(value).map(\.doubleValue)
    }

    private static func oneDecimal(_ value: Double) -> Double {
        (value * 10).rounded() / 10
    }

    /// Dedupes in order (ASCII case-insensitive) and keeps at most 8.
    private static func genres(_ list: [String]) -> [String] {
        var out: [String] = []
        for genre in list where !out.contains(where: { asciiLower($0) == asciiLower(genre) }) {
            out.append(genre)
        }
        return Array(out.prefix(8))
    }

    private static func asciiLower(_ text: String) -> String {
        String(String.UnicodeScalarView(text.unicodeScalars.map { scalar in
            (65 ... 90).contains(scalar.value) ? Unicode.Scalar(scalar.value + 32)! : scalar
        }))
    }

    private static func https(_ url: String) -> String {
        url.hasPrefix("http://") ? "https://" + url.dropFirst("http://".count) : url
    }

    private static func titled(_ title: String, _ subtitle: String?) -> String {
        let main = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if let sub = subtitle?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty,
           !title.lowercased().contains(sub.lowercased()) {
            return "\(main): \(sub)"
        }
        return main
    }

    // MARK: Text

    private static let blankScalars = CharacterSet.whitespacesAndNewlines

    private static func trimEnd(_ line: String) -> String {
        var scalars = Substring(line).unicodeScalars
        while let last = scalars.last, blankScalars.contains(last) {
            scalars.removeLast()
        }
        return String(scalars)
    }

    /// Plain text from a catalog's description: `<br>` and `</p>` become line breaks, other tags go, entities decode,
    /// blank runs shrink to one blank line.
    public static func cleanText(_ raw: String) -> String {
        let normalised = raw.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        let chars = Array(normalised.unicodeScalars)
        var out = String.UnicodeScalarView()
        var index = 0
        while index < chars.count {
            let char = chars[index]
            let next = index + 1 < chars.count ? chars[index + 1] : nil
            let tagStart = char == "<" && next.map { isASCIILetter($0) || $0 == "/" || $0 == "!" } == true
            if tagStart, let end = chars[index...].firstIndex(of: ">") {
                let tag = String(String.UnicodeScalarView(chars[(index + 1) ..< end])).lowercased()
                let closing = tag.hasPrefix("/")
                let name = String(tag.drop { $0 == "/" }.prefix { $0.isASCII && ($0.isLetter || $0.isNumber) })
                if name == "br" {
                    out.append("\n")
                } else if closing, ["p", "div", "h1", "h2", "h3", "blockquote"].contains(name) {
                    out.append(contentsOf: "\n\n".unicodeScalars)
                } else if closing, name == "li" {
                    out.append("\n")
                }
                index = end + 1
            } else {
                out.append(char)
                index += 1
            }
        }
        let decoded = String(out)
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&amp;", with: "&")
        var cleaned: [String] = []
        for line in decoded.split(separator: "\n", omittingEmptySubsequences: false).map({ trimEnd(String($0)) }) {
            if line.isEmpty, cleaned.last?.isEmpty ?? true {
                continue
            }
            cleaned.append(line)
        }
        return cleaned.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func isASCIILetter(_ scalar: Unicode.Scalar) -> Bool {
        (65 ... 90).contains(scalar.value) || (97 ... 122).contains(scalar.value)
    }

    // MARK: Series

    /// `Name (Series #2)`, `(Series, Book 2)`, `(Series Vol. 2)`: the series and the position, from a trailing
    /// bracket.
    public static func seriesFromTitle(_ title: String) -> DetailsSeries? {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasSuffix(")") else { return nil }
        let withoutClose = trimmed.dropLast()
        guard let open = withoutClose.lastIndex(of: "(") else { return nil }
        let inner = String(withoutClose[withoutClose.index(after: open)...])
        let name: Substring
        let number: Substring
        if let hash = inner.firstIndex(of: "#") {
            name = inner[..<hash]
            number = inner[inner.index(after: hash)...]
        } else {
            let list = inner.split(whereSeparator: \.isWhitespace)
            guard list.count >= 3,
                  ["vol", "volume", "book", "part", "bk", "no"].contains(
                      list[list.count - 2].lowercased().trimmingSuffix(".")
                  ),
                  let at = inner.range(of: String(list[list.count - 2]), options: .backwards) else { return nil }
            name = inner[..<at.lowerBound]
            number = list[list.count - 1]
        }
        var cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        while let last = cleanName.last, ",;:".contains(last) {
            cleanName.removeLast()
        }
        cleanName = cleanName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let position = Double(number.trimmingCharacters(in: .whitespacesAndNewlines)),
              !cleanName.isEmpty else { return nil }
        return DetailsSeries(name: cleanName, position: position)
    }

    /// A subtitle that is only a series position ("Wayfarers, Book 2").
    private static func subtitleSeries(_ subtitle: String) -> DetailsSeries? {
        seriesFromTitle("(\(subtitle.trimmingCharacters(in: .whitespacesAndNewlines)))")
    }

    // MARK: Open Library

    private static func openLibraryDoc(_ any: Any) -> NovelCatalogDetails? {
        guard let doc = any as? [String: Any], let key = doc["key"] as? String, key.hasPrefix("/works/"),
              key.count > "/works/".count, let title = text(doc["title"]) else { return nil }
        let id = String(key.dropFirst("/works/".count))
        var out = NovelCatalogDetails(
            catalog: .openLibrary,
            id: id,
            title: titled(title, doc["subtitle"] as? String)
        )
        out.authors = strings(doc["author_name"])
        out.year = integer(doc["first_publish_year"])
        out.coverUrl = integer(doc["cover_i"])
            .flatMap { $0 > 0 ? "https://covers.openlibrary.org/b/id/\($0)-L.jpg" : nil }
        out.genres = genres(strings(doc["subject"]))
        out.rating = double(doc["ratings_average"]).flatMap { $0 > 0 ? oneDecimal($0) : nil }
        out.ratingCount = integer(doc["ratings_count"]).flatMap { $0 > 0 ? $0 : nil }
        out.pages = integer(doc["number_of_pages_median"]).flatMap { $0 > 0 ? $0 : nil }
        out.publisher = strings(doc["publisher"]).first
        out.isbn = BookCatalogs.bestISBN(strings(doc["isbn"]))
        out.series = seriesFromTitle(out.title)
        out.linkUrl = "https://openlibrary.org/works/\(id)"
        return out
    }

    /// Open Library's `search.json`: one candidate per work.
    public static func openLibrary(_ json: Any?) -> [NovelCatalogDetails] {
        ((json as? [String: Any])?["docs"] as? [Any] ?? []).compactMap(openLibraryDoc)
    }

    /// The description of `/works/<id>.json` (a string, or `{"value": ...}`).
    public static func openLibraryWork(_ json: Any?) -> String? {
        let root = json as? [String: Any]
        let raw = text(root?["description"]) ?? text((root?["description"] as? [String: Any])?["value"])
        return raw.map(cleanText)?.nilIfEmpty
    }

    // MARK: Google Books

    private static func googleVolume(_ any: Any) -> NovelCatalogDetails? {
        guard let item = any as? [String: Any], let info = item["volumeInfo"] as? [String: Any],
              let id = text(item["id"]), let title = text(info["title"]) else { return nil }
        var out = NovelCatalogDetails(
            catalog: .googleBooks,
            id: id,
            title: titled(title, info["subtitle"] as? String)
        )
        out.authors = strings(info["authors"])
        out.year = (info["publishedDate"] as? String).flatMap { Int64($0.prefix(4)) }
        let images = info["imageLinks"] as? [String: Any]
        out.coverUrl = ["extraLarge", "large", "medium", "thumbnail", "smallThumbnail"]
            .lazy.compactMap { text(images?[$0]) }.first
            .map { https($0).replacingOccurrences(of: "&edge=curl", with: "") }
        out.description = text(info["description"]).map(cleanText)?.nilIfEmpty
        out.genres = genres(strings(info["categories"]).flatMap { category in
            category.split(separator: "/", omittingEmptySubsequences: false)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        }.filter { !$0.isEmpty })
        out.rating = double(info["averageRating"]).flatMap { $0 > 0 ? oneDecimal($0) : nil }
        out.ratingCount = integer(info["ratingsCount"]).flatMap { $0 > 0 ? $0 : nil }
        out.pages = integer(info["pageCount"]).flatMap { $0 > 0 ? $0 : nil }
        out.publisher = text(info["publisher"])
        let ids = (info["industryIdentifiers"] as? [Any] ?? []).compactMap { entry -> String? in
            guard let object = entry as? [String: Any], let type = object["type"] as? String,
                  type == "ISBN_13" || type == "ISBN_10" else { return nil }
            return text(object["identifier"])
        }
        out.isbn = BookCatalogs.bestISBN(ids)
        out.series = seriesFromTitle(title) ?? (info["subtitle"] as? String).flatMap(subtitleSeries)
        out.linkUrl = text(info["infoLink"]).map(https) ?? "https://books.google.com/books?id=\(id)"
        return out
    }

    /// Google Books `volumes?q=`: one candidate per item.
    public static func googleBooks(_ json: Any?) -> [NovelCatalogDetails] {
        ((json as? [String: Any])?["items"] as? [Any] ?? []).compactMap(googleVolume)
    }

    /// Google Books `volumes/<id>`.
    public static func googleVolumeDetails(_ json: Any?) -> NovelCatalogDetails? {
        json.flatMap(googleVolume)
    }

    // MARK: AniList

    private static func aniListMedia(_ any: Any?) -> NovelCatalogDetails? {
        guard let media = any as? [String: Any], let id = integer(media["id"]), id > 0 else { return nil }
        let titles = media["title"] as? [String: Any]
        var names = ["userPreferred", "english", "romaji", "native"].compactMap { text(titles?[$0]) }
        guard !names.isEmpty else { return nil }
        let title = names.removeFirst()
        names.removeAll { $0 == title }
        var alt: [String] = []
        for name in names where alt.last != name {
            alt.append(name)
        }
        var out = NovelCatalogDetails(catalog: .aniList, id: String(id), title: title)
        out.altTitles = alt
        let edges = (media["staff"] as? [String: Any])?["edges"] as? [Any] ?? []
        out.authors = edges.compactMap { edge -> String? in
            guard let edge = edge as? [String: Any],
                  let name = text(((edge["node"] as? [String: Any])?["name"] as? [String: Any])?["full"]),
                  ((edge["role"] as? String) ?? "").lowercased().contains("story") else { return nil }
            return name
        }
        out.year = integer((media["startDate"] as? [String: Any])?["year"])
        let cover = media["coverImage"] as? [String: Any]
        out.coverUrl = text(cover?["extraLarge"]) ?? text(cover?["large"])
        out.description = text(media["description"]).map(cleanText)?.nilIfEmpty
        out.genres = genres(strings(media["genres"]))
        out.rating = double(media["averageScore"]).flatMap { $0 > 0 ? oneDecimal($0 / 20) : nil }
        out.linkUrl = text(media["siteUrl"]) ?? "https://anilist.co/manga/\(id)"
        return out
    }

    /// AniList `data.Page.media`.
    public static func aniList(_ json: Any?) -> [NovelCatalogDetails] {
        let page = ((json as? [String: Any])?["data"] as? [String: Any])?["Page"] as? [String: Any]
        return (page?["media"] as? [Any] ?? []).compactMap(aniListMedia)
    }

    /// AniList `data.Media`.
    public static func aniListSingle(_ json: Any?) -> NovelCatalogDetails? {
        aniListMedia(((json as? [String: Any])?["data"] as? [String: Any])?["Media"])
    }
}

private extension String {
    var nilIfEmpty: String? {
        isEmpty ? nil : self
    }

    func trimmingSuffix(_ suffix: Character) -> String {
        var copy = self
        while copy.last == suffix {
            copy.removeLast()
        }
        return copy
    }
}
