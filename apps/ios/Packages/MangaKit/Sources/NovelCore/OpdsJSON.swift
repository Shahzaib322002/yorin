import Foundation

// MARK: - JSON

extension Opds {
    private static func string(_ value: Any?) -> String? {
        guard let text = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
            return nil
        }
        return text
    }

    private static func rels(_ link: [String: Any]) -> [String] {
        if let text = link["rel"] as? String {
            return text.split(whereSeparator: \.isWhitespace).map(String.init)
        }
        if let list = link["rel"] as? [Any] {
            return list.compactMap { $0 as? String }
        }
        return []
    }

    private static func href(_ link: [String: Any], base: String) -> String? {
        (link["href"] as? String).flatMap { resolve(base: base, href: $0) }
    }

    private static func navigation(_ list: Any?, base: String) -> [NavLink] {
        (list as? [[String: Any]] ?? []).compactMap { item in
            guard let target = href(item, base: base) else { return nil }
            return NavLink(title: string(item["title"]) ?? "", href: target, summary: nil)
        }
    }

    private static func authors(_ value: Any?) -> [String] {
        func one(_ item: Any) -> String? {
            if item is String {
                return string(item)
            }
            return (item as? [String: Any]).flatMap { string($0["name"]) }
        }
        if let list = value as? [Any] {
            return list.compactMap(one)
        }
        return value.flatMap(one).map { [$0] } ?? []
    }

    private static func publication(_ item: [String: Any], base: String) -> Publication? {
        guard let meta = item["metadata"] as? [String: Any] else { return nil }
        let links = item["links"] as? [[String: Any]] ?? []
        let acquisitions: [Acquisition] = links.filter { rels($0).contains(where: isAcquisitionRel) }
            .compactMap { link in
                href(link, base: base).map { Acquisition(href: $0, type: link["type"] as? String ?? "") }
            }
        guard !acquisitions.isEmpty else { return nil }
        func byRel(_ wanted: String) -> String? {
            links.first { rels($0).contains(wanted) }.flatMap { href($0, base: base) }
        }
        // The widest image is the cover and the narrowest the thumbnail (one image is only the cover).
        let images: [(width: Int, href: String)] = (item["images"] as? [[String: Any]] ?? []).compactMap {
            guard let target = href($0, base: base) else { return nil }
            return (($0["width"] as? NSNumber)?.intValue ?? 0, target)
        }
        var cover: String?
        var thumbnail: String?
        if !images.isEmpty {
            var widest = 0
            var narrowest = 0
            for (index, image) in images.enumerated() {
                if image.width > images[widest].width {
                    widest = index
                }
                if image.width < images[narrowest].width {
                    narrowest = index
                }
            }
            cover = images[widest].href
            if widest != narrowest, images[widest].width != images[narrowest].width {
                thumbnail = images[narrowest].href
            }
        }
        let language: String? = if let list = meta["language"] as? [Any] {
            list.lazy.compactMap { string($0) }.first
        } else {
            string(meta["language"])
        }
        return Publication(
            id: string(meta["identifier"]) ?? byRel("self"),
            title: string(meta["title"]) ?? "Untitled",
            authors: authors(meta["author"]),
            summary: string(meta["description"]),
            language: language,
            cover: cover ?? byRel(imageRel),
            thumbnail: thumbnail ?? byRel(thumbnailRel),
            acquisitions: acquisitions
        )
    }

    private static func publications(_ list: Any?, base: String) -> [Publication] {
        (list as? [[String: Any]] ?? []).compactMap { publication($0, base: base) }
    }

    static func parseJSON(_ value: [String: Any], base: String) -> Feed {
        var feed = Feed(
            title: string((value["metadata"] as? [String: Any])?["title"]) ?? "",
            navigation: navigation(value["navigation"], base: base),
            publications: publications(value["publications"], base: base)
        )
        var search = SearchParts()
        for link in value["links"] as? [[String: Any]] ?? [] {
            guard let raw = link["href"] as? String else { continue }
            let type = link["type"] as? String ?? ""
            for rel in rels(link) {
                switch rel {
                case "next": feed.next = feed.next ?? href(link, base: base)
                case "previous", "prev": feed.previous = feed.previous ?? href(link, base: base)
                case "search": search.offer(href: raw, type: type, base: base)
                default: break
                }
            }
        }
        feed.search = search.result
        for group in value["groups"] as? [[String: Any]] ?? [] {
            let links = group["links"] as? [[String: Any]] ?? []
            feed.groups.append(Group(
                title: string((group["metadata"] as? [String: Any])?["title"]) ?? "",
                href: links.first { rels($0).contains("self") }.flatMap { href($0, base: base) },
                navigation: navigation(group["navigation"], base: base),
                publications: publications(group["publications"], base: base)
            ))
        }
        return feed
    }
}
