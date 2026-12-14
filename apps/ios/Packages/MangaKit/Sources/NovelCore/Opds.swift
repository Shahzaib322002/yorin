import Foundation

/// OPDS 1.2 (Atom) and 2.0 (JSON) catalogs read into one model. The rules and the recorded feeds are
/// `contracts/fixtures/novels/opds/` (README, "opds/"); desktop `yorin-novel/src/opds.rs` and Android implement the
/// same. No network here: the caller fetches, this reads.
public enum Opds {
    static let acquisitionRel = "http://opds-spec.org/acquisition"
    static let openAccessRel = "http://opds-spec.org/acquisition/open-access"
    static let imageRel = "http://opds-spec.org/image"
    static let thumbnailRel = "http://opds-spec.org/image/thumbnail"
    static let stanzaCover = "x-stanza-cover-image"
    static let stanzaThumbnail = "x-stanza-cover-image-thumbnail"

    public enum Failure: Error, Equatable, LocalizedError {
        case notAFeed
        case invalid(String)

        public var errorDescription: String? {
            switch self {
            case .notAFeed: "This address did not return an OPDS catalog."
            case let .invalid(reason): "The catalog could not be read: \(reason)"
            }
        }
    }

    /// One catalog page, every URL absolute.
    public struct Feed: Equatable, Sendable {
        public var title = ""
        public var navigation: [NavLink] = []
        public var publications: [Publication] = []
        /// OPDS 2 groups (a titled shelf); OPDS 1 has none.
        public var groups: [Group] = []
        public var next: String?
        public var previous: String?
        public var search: Search?
    }

    public struct NavLink: Equatable, Hashable, Sendable {
        public var title: String
        public var href: String
        /// The entry's `summary` or `content` as plain text (OPDS 1 only).
        public var summary: String?
    }

    public struct Group: Equatable, Sendable {
        public var title: String
        /// The group's `self` link ("more").
        public var href: String?
        public var navigation: [NavLink]
        public var publications: [Publication]
    }

    public struct Publication: Equatable, Hashable, Sendable {
        /// The Atom `id`, OPDS 2 `metadata.identifier`, else the `self` link; nil when none.
        public var id: String?
        public var title: String
        public var authors: [String]
        public var summary: String?
        public var language: String?
        public var cover: String?
        public var thumbnail: String?
        public var acquisitions: [Acquisition]

        public init(
            id: String? = nil,
            title: String,
            authors: [String] = [],
            summary: String? = nil,
            language: String? = nil,
            cover: String? = nil,
            thumbnail: String? = nil,
            acquisitions: [Acquisition] = []
        ) {
            self.id = id
            self.title = title
            self.authors = authors
            self.summary = summary
            self.language = language
            self.cover = cover
            self.thumbnail = thumbnail
            self.acquisitions = acquisitions
        }

        /// The library url of the book: its id, else its first download's address.
        public var libraryURL: String? {
            id ?? acquisitions.first?.href
        }
    }

    public struct Acquisition: Equatable, Hashable, Sendable {
        public var href: String
        public var type: String

        public init(href: String, type: String) {
            self.href = href
            self.type = type
        }
    }

    /// Where a catalog can be searched: an OpenSearch description to fetch, a ready template, or both.
    public struct Search: Equatable, Sendable {
        public var description: String?
        public var template: String?
    }

    public enum BookFormat: String, Sendable {
        case epub
        case pdf
    }

    // MARK: URLs

    /// `href` against `base` (RFC 3986). A `{variable}` of a URI template survives. Nil for an empty href or a base
    /// that is not a URL.
    public static func resolve(base: String, href: String) -> String? {
        let ref = href.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !ref.isEmpty else { return nil }
        if hasScheme(ref) {
            return ref
        }
        guard let baseParts = URLParts(base), baseParts.scheme != nil else { return nil }
        let reference = URLParts(ref, allowScheme: false) ?? URLParts.empty
        var result = URLParts.empty
        result.scheme = baseParts.scheme
        if reference.authority != nil {
            result.authority = reference.authority
            result.path = removeDotSegments(reference.path)
            result.query = reference.query
        } else {
            result.authority = baseParts.authority
            if reference.path.isEmpty {
                result.path = baseParts.path
                result.query = reference.query ?? baseParts.query
            } else {
                if reference.path.hasPrefix("/") {
                    result.path = removeDotSegments(reference.path)
                } else {
                    result.path = removeDotSegments(merge(base: baseParts, path: reference.path))
                }
                result.query = reference.query
            }
        }
        result.fragment = reference.fragment
        return result.string
    }

    private static func hasScheme(_ text: String) -> Bool {
        guard let colon = text.firstIndex(of: ":"), let first = text.first, first.isASCII, first.isLetter else {
            return false
        }
        return text[..<colon].allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "+-.".contains($0)) }
    }

    private static func merge(base: URLParts, path: String) -> String {
        if base.authority != nil, base.path.isEmpty {
            return "/" + path
        }
        guard let slash = base.path.lastIndex(of: "/") else { return path }
        return String(base.path[...slash]) + path
    }

    private static func removeDotSegments(_ path: String) -> String {
        var output: [Substring] = []
        let segments = path.split(separator: "/", omittingEmptySubsequences: false)
        for (index, segment) in segments.enumerated() {
            let isLast = index == segments.count - 1
            switch segment {
            case ".":
                if isLast {
                    output.append("")
                }
            case "..":
                if output.count > 1 {
                    output.removeLast()
                }
                if isLast {
                    output.append("")
                }
            default:
                output.append(segment)
            }
        }
        let joined = output.joined(separator: "/")
        return path.hasPrefix("/") && !joined.hasPrefix("/") ? "/" + joined : joined
    }

    private struct URLParts {
        var scheme: String?
        var authority: String?
        var path = ""
        var query: String?
        var fragment: String?

        static let empty = URLParts(scheme: nil, authority: nil, path: "", query: nil, fragment: nil)

        private init(scheme: String?, authority: String?, path: String, query: String?, fragment: String?) {
            self.scheme = scheme
            self.authority = authority
            self.path = path
            self.query = query
            self.fragment = fragment
        }

        init?(_ text: String, allowScheme: Bool = true) {
            var rest = Substring(text)
            if allowScheme, let colon = rest.firstIndex(of: ":"), rest[..<colon].allSatisfy({
                $0.isASCII && ($0.isLetter || $0.isNumber || "+-.".contains($0))
            }) {
                scheme = String(rest[..<colon]).lowercased()
                rest = rest[rest.index(after: colon)...]
            }
            if let hash = rest.firstIndex(of: "#") {
                fragment = String(rest[rest.index(after: hash)...])
                rest = rest[..<hash]
            }
            if rest.hasPrefix("//") {
                rest = rest.dropFirst(2)
                let end = rest.firstIndex { "/?".contains($0) } ?? rest.endIndex
                authority = String(rest[..<end])
                rest = rest[end...]
            }
            if let question = rest.firstIndex(of: "?") {
                query = String(rest[rest.index(after: question)...])
                rest = rest[..<question]
            }
            path = String(rest)
        }

        var string: String {
            var out = ""
            if let scheme {
                out += scheme + ":"
            }
            if let authority {
                out += "//" + authority
                if path.isEmpty {
                    out += "/"
                }
            }
            out += path
            if let query {
                out += "?" + query
            }
            if let fragment {
                out += "#" + fragment
            }
            return out
        }
    }

    /// Whether two addresses share scheme, host and port: the only place a server's credentials may go.
    public static func sameOrigin(_ first: String, _ second: String) -> Bool {
        func origin(_ text: String) -> String? {
            guard let url = URL(string: text), let scheme = url.scheme?.lowercased(), let host = url.host?.lowercased()
            else { return nil }
            let port = url.port ?? (scheme == "https" ? 443 : scheme == "http" ? 80 : 0)
            return "\(scheme)://\(host):\(port)"
        }
        guard let one = origin(first), let two = origin(second) else { return false }
        return one == two
    }

    /// The percent-encoding of one URL component: everything but `A-Z a-z 0-9 - . _ ~`.
    public static func encodeComponent(_ text: String) -> String {
        var out = ""
        for byte in text.utf8 {
            if (byte >= 0x30 && byte <= 0x39) || (byte >= 0x41 && byte <= 0x5A) || (byte >= 0x61 && byte <= 0x7A)
                || byte == 0x2D || byte == 0x2E || byte == 0x5F || byte == 0x7E {
                out.append(Character(UnicodeScalar(byte)))
            } else {
                out += String(format: "%%%02X", byte)
            }
        }
        return out
    }

    private static func templateValue(_ name: String, terms: String, page: Int) -> String? {
        switch name {
        case "searchTerms", "query": encodeComponent(terms)
        case "startPage", "page": String(max(1, page))
        case "startIndex": "1"
        default: nil
        }
    }

    /// Fills an OpenSearch (`{searchTerms}`, `{startPage?}`) or RFC 6570 (`{?query,page}`, `{&query}`) template.
    /// Known variables are `searchTerms` / `query` (percent-encoded) and `startPage` / `page`; `startIndex` is 1; any
    /// other variable is empty (and left out of a `{?…}` list).
    public static func expandTemplate(_ template: String, terms: String, page: Int = 1) -> String {
        var out = ""
        var rest = Substring(template)
        while let open = rest.firstIndex(of: "{") {
            out += rest[..<open]
            guard let close = rest[open...].firstIndex(of: "}") else {
                out += rest[open...]
                return out
            }
            let body = String(rest[rest.index(after: open) ..< close])
            rest = rest[rest.index(after: close)...]
            if let op = body.first, op == "?" || op == "&" {
                let pairs: [String] = body.dropFirst().split(separator: ",").compactMap { name in
                    var name = name.trimmingCharacters(in: .whitespaces)
                    while name.hasSuffix("*") {
                        name.removeLast()
                    }
                    return templateValue(name, terms: terms, page: page).map { "\(name)=\($0)" }
                }
                if !pairs.isEmpty {
                    out.append(op)
                    out += pairs.joined(separator: "&")
                }
            } else {
                var name = body
                while name.hasSuffix("?") {
                    name.removeLast()
                }
                if let value = templateValue(name.trimmingCharacters(in: .whitespaces), terms: terms, page: page) {
                    out += value
                }
            }
        }
        out += rest
        return out
    }

    /// `Basic base64(user:password)` (UTF-8); nil when both are empty. Send it only to the server's own origin.
    public static func basicAuthHeader(user: String, password: String) -> String? {
        guard !user.isEmpty || !password.isEmpty else { return nil }
        return "Basic " + Data("\(user):\(password)".utf8).base64EncodedString()
    }

    // MARK: Choosing a download

    /// The file to download: an EPUB first (`epub3.images`, then `epub.images`, then a plain one, then `noimages`), a
    /// PDF when there is no EPUB. Other types (kepub, mobi, azw3) are not read.
    public static func pickAcquisition(_ list: [Acquisition]) -> (acquisition: Acquisition, format: BookFormat)? {
        struct Candidate {
            var rank: Int
            var item: Acquisition
            var format: BookFormat
        }
        var best: Candidate?
        for item in list {
            let kind = item.type.split(separator: ";").first.map {
                $0.trimmingCharacters(in: .whitespaces).lowercased()
            } ?? ""
            let rank: Int
            let format: BookFormat
            switch kind {
            case "application/epub+zip":
                format = .epub
                if item.href.contains("epub3.images") {
                    rank = 0
                } else if item.href.contains("epub.images") {
                    rank = 1
                } else if item.href.contains("noimages") {
                    rank = 3
                } else {
                    rank = 2
                }
            case "application/pdf":
                format = .pdf
                rank = 5
            default:
                continue
            }
            if rank < best?.rank ?? .max {
                best = Candidate(rank: rank, item: item, format: format)
            }
        }
        return best.map { ($0.item, $0.format) }
    }

    // MARK: Reading a catalog

    /// Reads an OPDS 1 (Atom) or OPDS 2 (JSON) page fetched from `base`.
    public static func parseFeed(_ body: Data, base: String) throws -> Feed {
        guard let baseURL = URL(string: base), baseURL.scheme != nil else {
            throw Failure.invalid("not a URL: \(base)")
        }
        let decoded = String(bytes: body, encoding: .utf8) ?? String(bytes: body, encoding: .isoLatin1) ?? ""
        let text = decoded.drop { $0 == "\u{FEFF}" }.drop { $0.isWhitespace }
        switch text.first {
        case "{":
            guard let value = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] else {
                throw Failure.invalid("the JSON is not an object")
            }
            return parseJSON(value, base: base)
        case "<":
            return try parseAtom(String(text), base: base)
        default:
            throw Failure.notAFeed
        }
    }

    /// The Atom search template of an OpenSearch description fetched from `base`: the `Url` of type
    /// `application/atom+xml` (OPDS catalog first), else `application/opds+json`.
    public static func parseOpenSearch(_ body: Data, base: String) throws -> String {
        let root = try XMLTree.parse(String(bytes: body, encoding: .utf8) ?? "")
        guard root.name == "OpenSearchDescription" else { throw Failure.notAFeed }
        let urls: [(type: String, template: String)] = root.children("Url").compactMap {
            guard let type = $0.attr("type"), let template = $0.attr("template") else { return nil }
            return (type, template)
        }
        func pick(_ wanted: String) -> String? {
            let matches = urls.filter { $0.type.lowercased().hasPrefix(wanted) }
            return (matches.first { $0.type.contains("opds-catalog") } ?? matches.first)?.template
        }
        guard let template = pick("application/atom+xml") ?? pick("application/opds+json"),
              let resolved = resolve(base: base, href: template)
        else { throw Failure.invalid("the description has no catalog search") }
        return resolved
    }

    static func relHas(_ rel: String, _ wanted: String) -> Bool {
        rel.split(whereSeparator: \.isWhitespace).contains { $0 == wanted }
    }

    static func isAcquisitionRel(_ rel: String) -> Bool {
        relHas(rel, acquisitionRel) || relHas(rel, openAccessRel)
    }

    static func mediaIs(_ type: String, _ prefix: String) -> Bool {
        type.trimmingCharacters(in: .whitespaces).lowercased().hasPrefix(prefix)
    }

    struct SearchParts {
        var description: String?
        var template: String?

        mutating func offer(href: String, type: String, base: String) {
            guard let url = resolve(base: base, href: href) else { return }
            if mediaIs(type, "application/opensearchdescription+xml") {
                description = description ?? url
            } else if url.contains("{") {
                template = template ?? url
            }
        }

        var result: Search? {
            description != nil || template != nil ? Search(description: description, template: template) : nil
        }
    }

    static func nonEmpty(_ text: String?) -> String? {
        guard let text, !text.isEmpty else { return nil }
        return text
    }
}

// MARK: - Fixture comparison

public extension Opds.Feed {
    /// The model as the fixtures' `expected.json` write it (`null` where a value is missing).
    var jsonObject: [String: Any] {
        func nullable(_ value: String?) -> Any {
            value ?? NSNull()
        }
        func link(_ item: Opds.NavLink) -> [String: Any] {
            ["title": item.title, "href": item.href, "summary": nullable(item.summary)]
        }
        func publication(_ item: Opds.Publication) -> [String: Any] {
            [
                "id": nullable(item.id), "title": item.title, "authors": item.authors,
                "summary": nullable(item.summary), "language": nullable(item.language),
                "cover": nullable(item.cover), "thumbnail": nullable(item.thumbnail),
                "acquisitions": item.acquisitions.map { ["href": $0.href, "type": $0.type] },
            ]
        }
        return [
            "title": title,
            "navigation": navigation.map(link),
            "publications": publications.map(publication),
            "groups": groups.map { group in
                [
                    "title": group.title, "href": nullable(group.href),
                    "navigation": group.navigation.map(link), "publications": group.publications.map(publication),
                ] as [String: Any]
            },
            "next": nullable(next),
            "previous": nullable(previous),
            "search": search.map { ["description": nullable($0.description), "template": nullable($0.template)] }
                ?? NSNull(),
        ]
    }
}
