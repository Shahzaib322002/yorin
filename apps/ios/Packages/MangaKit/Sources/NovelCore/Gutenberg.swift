import Foundation

/// Project Gutenberg as a built-in source (`md5("novel/gutenberg")`, library url = the ebook number). The site's OPDS 2
/// feed is for testing and on request only (`gutenberg.org/ebooks/offline_catalogs.html`, checked 2026-12-07), so this
/// reads the public OPDS 1 catalog at `/ebooks/search.opds/`, as desktop `yorin-novel/src/gutenberg.rs` does. Robot
/// policy: requests go one at a time, two seconds apart (`GentleRequestPacer`).
///
/// A list page (popular, search) has one navigation entry per book (`/ebooks/<n>.opds`, its author as the summary); a
/// book's own page has the acquisition links.
public enum Gutenberg {
    public static let host = "www.gutenberg.org"
    public static let catalog = "https://www.gutenberg.org/ebooks/search.opds/"
    /// The pause between two requests to the site.
    public static let gap: Duration = .seconds(2)

    public static var popularURL: String {
        "\(catalog)?sort_order=downloads"
    }

    public static func searchURL(_ query: String) -> String {
        "\(catalog)?query=\(Opds.encodeComponent(query.trimmingCharacters(in: .whitespacesAndNewlines)))"
    }

    public static func detailURL(number: Int) -> String {
        "https://\(host)/ebooks/\(number).opds"
    }

    /// A book's cover (its own file under `/cache/epub/`).
    public static func coverURL(number: Int) -> String {
        "https://\(host)/cache/epub/\(number)/pg\(number).cover.medium.jpg"
    }

    public static func thumbnailURL(number: Int) -> String {
        "https://\(host)/cache/epub/\(number)/pg\(number).cover.small.jpg"
    }

    /// Whether `url` is a page of the site (the only place a cursor may point to).
    public static func isSiteURL(_ url: String) -> Bool {
        guard let parsed = URL(string: url) else { return false }
        return parsed.scheme == "https" && parsed.host == host
    }

    /// The ebook number in `https://www.gutenberg.org/ebooks/345`, `/ebooks/345.opds`, `/ebooks/345.epub3.images` or
    /// an id like `urn:gutenberg:345:2`. Subject, author and search pages have none.
    public static func ebookNumber(_ text: String) -> Int? {
        if text.hasPrefix("urn:gutenberg:") {
            return text.dropFirst("urn:gutenberg:".count).split(separator: ":").first.flatMap { Int($0) }
        }
        let path: String = if let url = URL(string: text), url.scheme != nil {
            url.path
        } else {
            String(text.prefix { $0 != "?" && $0 != "#" })
        }
        guard path.hasPrefix("/ebooks/") else { return nil }
        let rest = path.dropFirst("/ebooks/".count)
        let digits = rest.prefix { $0.isASCII && $0.isNumber }
        let tail = rest.dropFirst(digits.count)
        guard !digits.isEmpty, tail.isEmpty || tail.hasPrefix(".") else { return nil }
        return Int(digits)
    }

    /// A book in a list page.
    public struct Entry: Equatable, Hashable, Sendable {
        public var number: Int
        public var title: String
        public var author: String?

        public init(number: Int, title: String, author: String? = nil) {
            self.number = number
            self.title = title
            self.author = author
        }
    }

    /// The books of a list page, in order (its navigation entries that point at one book).
    public static func entries(_ feed: Opds.Feed) -> [Entry] {
        feed.navigation.compactMap { link in
            guard URL(string: link.href)?.host == host, let number = ebookNumber(link.href) else { return nil }
            let author = link.summary.map(displayName).flatMap { $0.isEmpty ? nil : $0 }
            return Entry(number: number, title: link.title, author: author)
        }
    }

    /// "Stoker, Bram" as "Bram Stoker" (one comma only; anything else as it is).
    public static func displayName(_ name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = trimmed.split(separator: ",", omittingEmptySubsequences: false)
        guard parts.count == 2 else { return trimmed }
        let first = parts[1].trimmingCharacters(in: .whitespaces)
        guard !first.isEmpty else { return trimmed }
        return "\(first) \(parts[0].trimmingCharacters(in: .whitespaces))"
    }

    /// The blurb of a book page: the text after "Summary:" up to the next field. The page's `content` is the whole
    /// catalog record, flattened; nil when it has no summary.
    public static func summary(of content: String) -> String? {
        guard let range = content.range(of: "Summary:") else { return nil }
        let after = content[range.upperBound...]
        let end = ["Reading Level:", "Author:", "EBook No.:", "Credits:"]
            .compactMap { after.range(of: $0)?.lowerBound }
            .min() ?? after.endIndex
        let text = after[..<end].trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }
}

/// Runs requests one at a time with `gap` between the end of one and the start of the next.
public actor GentleRequestPacer {
    private let gap: Duration
    private var lastEnd: ContinuousClock.Instant?
    private var busy = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    public init(gap: Duration = Gutenberg.gap) {
        self.gap = gap
    }

    public func run<T: Sendable>(_ request: @Sendable () async throws -> T) async throws -> T {
        await acquire()
        defer { release() }
        if let lastEnd {
            let ready = lastEnd.advanced(by: gap)
            if ContinuousClock.now < ready {
                try await Task.sleep(until: ready, clock: .continuous)
            }
        }
        do {
            let value = try await request()
            lastEnd = .now
            return value
        } catch {
            lastEnd = .now
            throw error
        }
    }

    private func acquire() async {
        if busy {
            await withCheckedContinuation { waiters.append($0) }
        } else {
            busy = true
        }
    }

    private func release() {
        if waiters.isEmpty {
            busy = false
        } else {
            waiters.removeFirst().resume()
        }
    }
}
