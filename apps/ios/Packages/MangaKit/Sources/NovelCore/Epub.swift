import Foundation
import SourceRuntime
import SwiftSoup

/// A parsed EPUB: metadata, spine, table of contents, chapter list, cover and resource lookup. The rules and the
/// expected output are `contracts/fixtures/novels/epub/*.expected.json` (documented in that folder's README); every
/// href here is a zip path (resolved against the file that holds it, `..` folded, percent-decoded).
public struct EpubBook: Sendable {
    public struct Metadata: Sendable, Hashable {
        /// The `title-type` main `dc:title`, else the first.
        public var title: String?
        /// The first `dc:creator` whose role is `aut` or that has no role.
        public var author: String?
        public var language: String?
        /// The `dc:identifier` the package's `unique-identifier` names.
        public var identifier: String?
    }

    public struct SpineItem: Sendable, Hashable {
        public var idref: String
        public var href: String
        public var linear: Bool
    }

    public struct TOCEntry: Sendable, Hashable {
        public var title: String
        /// A zip path, with its `#fragment` when it had one; empty for a heading without a link.
        public var href: String
        /// Starts at 1.
        public var level: Int
        public var children: [TOCEntry]
    }

    /// What the apps show and store as `novel_chapter` rows.
    public struct Chapter: Sendable, Hashable {
        /// 1-based position among the linear spine items.
        public var number: Int
        public var name: String
        /// The spine item's zip path, also the chapter's url.
        public var href: String
        public var volume: String?
    }

    public enum TOCSource: String, Sendable { case nav, ncx, none }

    public enum Failure: Error, LocalizedError, Equatable {
        case notAnEpub
        case missing(String)
        case invalid(String)

        public var errorDescription: String? {
            switch self {
            case .notAnEpub: "The file is not an EPUB."
            case let .missing(path): "The EPUB has no \(path)."
            case let .invalid(detail): "The EPUB is damaged: \(detail)"
            }
        }
    }

    public let metadata: Metadata
    public let packagePath: String
    public let packageVersion: String
    public let tocSource: TOCSource
    public let spine: [SpineItem]
    public let toc: [TOCEntry]
    public let chapters: [Chapter]
    /// The cover image's zip path.
    public let coverHref: String?
    /// `sha256:<hex>` of the whole file.
    public let fileURL: String

    private let archive: ZipArchive

    public init(data: Data) throws {
        let archive: ZipArchive
        do {
            archive = try ZipArchive(data: data)
        } catch {
            throw Failure.notAnEpub
        }
        self.archive = archive
        fileURL = NovelIDs.localBookURL(fileData: data)

        // container.xml names the package document.
        guard let container = try archive.contents(of: "META-INF/container.xml") else {
            throw Failure.missing("META-INF/container.xml")
        }
        let containerDoc = try Self.xml(container)
        let rootfile = Self.descendants(containerDoc, "rootfile")
            .first { $0.hasAttr("full-path") && !$0.attrValue("full-path").isEmpty }
        guard let rootfile else { throw Failure.invalid("container.xml names no package") }
        let packagePath = Self.fold(Self.percentDecode(rootfile.attrValue("full-path")))
        guard let opfData = try archive.contents(of: packagePath) else { throw Failure.missing(packagePath) }
        self.packagePath = packagePath
        let opf = try Self.xml(opfData)

        guard let package = Self.descendants(opf, "package").first else { throw Failure.invalid("no package element") }
        packageVersion = package.attrValue("version")
        metadata = Self.readMetadata(opf, package: package)

        let manifest = Self.readManifest(package, packagePath: packagePath)
        let spineElement = Self.descendants(package, "spine").first
        spine = Self.descendants(spineElement, "itemref").compactMap { ref in
            guard let item = manifest[ref.attrValue("idref")] else { return nil }
            return SpineItem(idref: item.id, href: item.href, linear: ref.attrValue("linear").lowercased() != "no")
        }
        coverHref = Self.coverHref(package, manifest: manifest)
        (toc, tocSource) = try Self.readTOC(archive, manifest: manifest, ncxID: spineElement?.attrValue("toc") ?? "")

        chapters = Self.buildChapters(spine: spine, toc: toc, archive: archive)
    }

    public init(fileURL url: URL) throws {
        try self.init(data: Data(contentsOf: url, options: .mappedIfSafe))
    }

    // MARK: Resources

    /// The bytes of the file at the zip path `href` (a `#fragment` is ignored), or nil when the book has none.
    public func resource(at href: String) -> Data? {
        let path = href.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).first
            .map(String.init) ?? href
        return try? archive.contents(of: path)
    }

    public func coverData() -> Data? {
        coverHref.flatMap { resource(at: $0) }
    }

    // MARK: Manifest and cover

    private struct ManifestItem {
        var id: String
        var href: String
        var mediaType: String
        var properties: Set<String>
    }

    private static func readManifest(_ package: Element, packagePath: String) -> [String: ManifestItem] {
        var manifest: [String: ManifestItem] = [:]
        for item in descendants(package, "item") where item.parent()?.tagName().localName == "manifest" {
            let id = item.attrValue("id")
            guard !id.isEmpty, item.hasAttr("href") else { continue }
            manifest[id] = ManifestItem(
                id: id,
                href: resolve(item.attrValue("href"), against: packagePath, keepFragment: false),
                mediaType: item.attrValue("media-type"),
                properties: Set(item.attrValue("properties").split(whereSeparator: \.isWhitespace).map(String.init))
            )
        }
        return manifest
    }

    /// EPUB 3 `cover-image`, else EPUB 2 `<meta name="cover">`.
    private static func coverHref(_ package: Element, manifest: [String: ManifestItem]) -> String? {
        let items = manifest.values.sorted { $0.id < $1.id }
        if let image = items.first(where: { $0.properties.contains("cover-image") }) {
            return image.href
        }
        let meta = descendants(package, "meta").first { $0.attrValue("name") == "cover" }
        return meta.flatMap { manifest[$0.attrValue("content")]?.href }
    }

    /// The EPUB 3 nav, else the NCX.
    private static func readTOC(
        _ archive: ZipArchive,
        manifest: [String: ManifestItem],
        ncxID: String
    ) throws -> ([TOCEntry], TOCSource) {
        let items = manifest.values.sorted { $0.id < $1.id }
        if let nav = items.first(where: { $0.properties.contains("nav") }),
           let data = try archive.contents(of: nav.href),
           let parsed = parseNav(data, path: nav.href) {
            return (parsed, .nav)
        }
        let ncx = manifest[ncxID] ?? items.first { $0.mediaType == "application/x-dtbncx+xml" }
        if let ncx, let data = try archive.contents(of: ncx.href), let parsed = try? parseNCX(data, path: ncx.href) {
            return (parsed, .ncx)
        }
        return ([], .none)
    }

    // MARK: Package

    private static func readMetadata(_ opf: Document, package: Element) -> Metadata {
        let metadata = descendants(package, "metadata").first
        // EPUB 3 refinements: `<meta refines="#id" property="…">value</meta>`.
        var refinements: [String: [String: String]] = [:]
        for meta in descendants(metadata, "meta") where meta.attrValue("refines").hasPrefix("#") {
            let id = String(meta.attrValue("refines").dropFirst())
            let property = meta.attrValue("property")
            if refinements[id]?[property] == nil {
                refinements[id, default: [:]][property] = trimmed(meta)
            }
        }
        let titles = descendants(metadata, "title").filter { $0.tagName().hasPrefix("dc:") || $0.tagName() == "title" }
        let main = titles.first { refinements[$0.attrValue("id")]?["title-type"] == "main" } ?? titles.first
        let creators = descendants(metadata, "creator")
        let author = creators.first { creator in
            let role = (refinements[creator.attrValue("id")]?["role"] ?? attribute(creator, "role")).lowercased()
            return role.isEmpty || role == "aut"
        }
        let identifiers = descendants(metadata, "identifier")
        let uniqueID = package.attrValue("unique-identifier")
        let identifier = identifiers.first { !uniqueID.isEmpty && $0.attrValue("id") == uniqueID } ?? identifiers.first
        return Metadata(
            title: main.map(trimmed).flatMap { $0.isEmpty ? nil : $0 },
            author: author.map(trimmed).flatMap { $0.isEmpty ? nil : $0 },
            language: descendants(metadata, "language").first.map(trimmed).flatMap { $0.isEmpty ? nil : $0 },
            identifier: identifier.map(trimmed).flatMap { $0.isEmpty ? nil : $0 }
        )
    }

    // MARK: Table of contents

    private static func parseNav(_ data: Data, path: String) -> [TOCEntry]? {
        guard let html = String(data: data, encoding: .utf8),
              let document = try? SwiftSoup.parse(html),
              let navs = try? document.select("nav")
        else { return nil }
        let toc = navs.array().first { nav in
            ((try? nav.attr("epub:type")) ?? "").split(whereSeparator: \.isWhitespace).contains("toc")
        }
        guard let toc, let list = toc.children().array().first(where: { $0.tagName() == "ol" }) else { return nil }
        return navList(list, path: path, level: 1)
    }

    private static func navList(_ list: Element, path: String, level: Int) -> [TOCEntry] {
        list.children().array().filter { $0.tagName() == "li" }.map { item in
            let label = item.children().array().first { ["a", "span"].contains($0.tagName()) }
            let href = label.flatMap { $0.tagName() == "a" ? try? $0.attr("href") : nil } ?? ""
            let nested = item.children().array().first { $0.tagName() == "ol" }
            return TOCEntry(
                title: label.map { (try? $0.text()) ?? "" } ?? "",
                href: href.isEmpty ? "" : resolve(href, against: path, keepFragment: true),
                level: level,
                children: nested.map { navList($0, path: path, level: level + 1) } ?? []
            )
        }
    }

    private static func parseNCX(_ data: Data, path: String) throws -> [TOCEntry] {
        let document = try xml(data)
        guard let navMap = descendants(document, "navMap").first else { return [] }
        return ncxPoints(navMap, path: path, level: 1)
    }

    private static func ncxPoints(_ parent: Element, path: String, level: Int) -> [TOCEntry] {
        parent.children().array().filter { $0.tagName().localName == "navPoint" }.map { point in
            let label = point.children().array().first { $0.tagName().localName == "navLabel" }
            let title = label.flatMap { descendants($0, "text").first }.map(trimmed) ?? ""
            let src = point.children().array().first { $0.tagName().localName == "content" }?.attrValue("src") ?? ""
            return TOCEntry(
                title: title,
                href: src.isEmpty ? "" : resolve(src, against: path, keepFragment: true),
                level: level,
                children: ncxPoints(point, path: path, level: level + 1)
            )
        }
    }

    // MARK: Chapters

    private static func buildChapters(spine: [SpineItem], toc: [TOCEntry], archive: ZipArchive) -> [Chapter] {
        // Depth first, the first entry for each file.
        var names: [String: (title: String, volume: String?)] = [:]
        func walk(_ entries: [TOCEntry], parent: TOCEntry?) {
            for entry in entries {
                let file = fileOnly(entry.href)
                if !file.isEmpty, names[file] == nil {
                    let volume: String? = if entry.level > 1 {
                        parent?.title
                    } else {
                        entry.children.isEmpty ? nil : entry.title
                    }
                    names[file] = (entry.title, volume)
                }
                walk(entry.children, parent: entry.level == 1 ? entry : parent)
            }
        }
        walk(toc, parent: nil)

        return spine.filter(\.linear).enumerated().map { index, item in
            let known = names[item.href]
            let name = known?.title.nilIfEmpty
                ?? htmlTitle(of: item.href, in: archive)
                ?? ((item.href as NSString).lastPathComponent as NSString).deletingPathExtension
            return Chapter(number: index + 1, name: name, href: item.href, volume: known?.volume)
        }
    }

    private static func htmlTitle(of path: String, in archive: ZipArchive) -> String? {
        guard let data = try? archive.contents(of: path), let html = String(data: data, encoding: .utf8),
              let title = try? SwiftSoup.parse(html).title()
        else { return nil }
        return title.nilIfEmpty
    }

    // MARK: Paths and XML

    private static func xml(_ data: Data) throws -> Document {
        guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
            throw Failure.invalid("not text")
        }
        do {
            return try SwiftSoup.parse(text, "", Parser.xmlParser())
        } catch {
            throw Failure.invalid("XML does not parse")
        }
    }

    /// All descendants of `root` whose tag has the local name `name` (`dc:title` matches `title`).
    private static func descendants(_ root: Element?, _ name: String) -> [Element] {
        guard let root, let all = try? root.getAllElements() else { return [] }
        return all.array().filter { $0 !== root && $0.tagName().localName == name }
    }

    /// An attribute by local name (`opf:role` matches `role`).
    private static func attribute(_ element: Element, _ name: String) -> String {
        for attribute in element.getAttributes()?.asList() ?? [] where attribute.getKey().localName == name {
            return attribute.getValue()
        }
        return ""
    }

    private static func trimmed(_ element: Element) -> String {
        ((try? element.text()) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Resolves `href` against the zip path of the file holding it: percent-decoded, `..` folded.
    static func resolve(_ href: String, against base: String, keepFragment: Bool) -> String {
        var path = href
        var fragment = ""
        if let hash = href.firstIndex(of: "#") {
            path = String(href[..<hash])
            fragment = String(href[hash...])
        }
        path = percentDecode(path)
        if path.hasPrefix("/") {
            path.removeFirst()
        } else {
            let directory = base.split(separator: "/", omittingEmptySubsequences: false).dropLast()
                .joined(separator: "/")
            path = directory.isEmpty ? path : directory + "/" + path
        }
        return fold(path) + (keepFragment ? fragment : "")
    }

    static func fold(_ path: String) -> String {
        var parts: [Substring] = []
        for part in path.split(separator: "/", omittingEmptySubsequences: true) {
            if part == "." {
                continue
            } else if part == ".." {
                _ = parts.popLast()
            } else {
                parts.append(part)
            }
        }
        return parts.joined(separator: "/")
    }

    static func percentDecode(_ text: String) -> String {
        text.removingPercentEncoding ?? text
    }

    static func fileOnly(_ href: String) -> String {
        href.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? href
    }
}

private extension String {
    var localName: String {
        split(separator: ":").last.map(String.init) ?? self
    }

    var nilIfEmpty: String? {
        isEmpty ? nil : self
    }
}

private extension Element {
    func attrValue(_ key: String) -> String {
        (try? attr(key)) ?? ""
    }
}
