import Foundation

// MARK: - Atom

extension Opds {
    private struct AtomLink {
        var rel: String
        var href: String
        var type: String
    }

    private static func atomLinks(_ element: XMLTree, base: String) -> [AtomLink] {
        element.children("link").compactMap { link in
            guard let href = link.attr("href"), let resolved = resolve(base: base, href: href) else { return nil }
            return AtomLink(rel: link.attr("rel") ?? "", href: resolved, type: link.attr("type") ?? "")
        }
    }

    static func parseAtom(_ text: String, base: String) throws -> Feed {
        let trimmed = text.lowercased()
        if trimmed.hasPrefix("<!doctype html") || trimmed.hasPrefix("<html") {
            throw Failure.notAFeed
        }
        let root = try XMLTree.parse(text)
        guard root.name == "feed" else { throw Failure.notAFeed }
        var feed = Feed(title: root.first("title")?.text ?? "")
        var search = SearchParts()
        for link in atomLinks(root, base: base) {
            if relHas(link.rel, "next") {
                feed.next = feed.next ?? link.href
            } else if relHas(link.rel, "previous") || relHas(link.rel, "prev") {
                feed.previous = feed.previous ?? link.href
            } else if relHas(link.rel, "search") {
                search.offer(href: link.href, type: link.type, base: base)
            }
        }
        feed.search = search.result

        for entry in root.children("entry") {
            addEntry(entry, to: &feed, base: base)
        }
        return feed
    }

    private static let skippedRels: Set = [
        "self", "alternate", "start", "up", "next", "previous", "prev", "first", "last", "search",
    ]

    /// An entry with a download is a publication; one with a link to another catalog page is navigation; the rest
    /// (a web page, a purchase) is dropped.
    private static func addEntry(_ entry: XMLTree, to feed: inout Feed, base: String) {
        let links = atomLinks(entry, base: base)
        let title = entry.first("title")?.text ?? ""
        let summary = nonEmpty(entry.first("summary")?.text) ?? nonEmpty(entry.first("content")?.text)
        let acquisitions = links.filter { isAcquisitionRel($0.rel) }
            .map { Acquisition(href: $0.href, type: $0.type) }
        if !acquisitions.isEmpty {
            func image(_ names: [String]) -> String? {
                links.first { link in names.contains { relHas(link.rel, $0) } }?.href
            }
            feed.publications.append(Publication(
                id: nonEmpty(entry.first("id")?.text),
                title: title.isEmpty ? "Untitled" : title,
                authors: entry.children("author").compactMap { nonEmpty($0.first("name")?.text) },
                summary: summary,
                language: nonEmpty(entry.first("language")?.text),
                cover: image([imageRel, stanzaCover]),
                thumbnail: image([thumbnailRel, stanzaThumbnail]),
                acquisitions: acquisitions
            ))
            return
        }
        let target = links.first { link in
            mediaIs(link.type, "application/atom+xml")
                && !link.rel.split(whereSeparator: \.isWhitespace).contains { skippedRels.contains(String($0)) }
                && !relHas(link.rel, imageRel) && !relHas(link.rel, thumbnailRel)
        }
        if let target {
            feed.navigation.append(NavLink(title: title, href: target.href, summary: summary))
        }
    }
}
