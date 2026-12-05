import Foundation

/// The calmer stream picker (`docs/stream-picker.md`; desktop and Android follow the same rules): filter chips, a
/// "Best match" row, and provider groups collapsed to their best few streams. Built over provider groups that grow as
/// providers answer, so every function takes what is loaded now.
public enum StreamPicker {
    /// Streams a collapsed group shows.
    public static let previewCount = 3
    /// A group with more streams than this gets a search field.
    public static let searchThreshold = 30

    public enum Quality: String, CaseIterable, Sendable, Hashable {
        case uhd = "4K"
        case fullHD = "1080p"
        case hd = "720p"
        case other = "Other"
    }

    public enum Kind: String, CaseIterable, Sendable, Hashable {
        case web = "Web"
        case debrid = "Debrid"
        case p2p = "P2P"
    }

    public enum Version: String, CaseIterable, Sendable, Hashable {
        case sub = "Sub"
        case dub = "Dub"
    }

    /// What the chips filter on, for one stream.
    public struct Facts: Hashable, Sendable {
        public var quality: Quality
        public var kind: Kind
        /// Display names ("Japanese").
        public var languages: [String]
        /// Sub, Dub, both (dual audio) or neither (not anime, raw, or can't tell).
        public var versions: Set<Version>
        /// What the group search looks in, lowercased.
        public var text: String

        public init(quality: Quality, kind: Kind, languages: [String] = [], versions: Set<Version> = [], text: String) {
            self.quality = quality
            self.kind = kind
            self.languages = languages
            self.versions = versions
            self.text = text.lowercased()
        }
    }

    /// The chips switched on. Empty facet = everything.
    public struct Selection: Hashable, Sendable {
        public var qualities: Set<Quality> = []
        public var languages: Set<String> = []
        public var kinds: Set<Kind> = []
        public var versions: Set<Version> = []

        public init() {}

        public var isEmpty: Bool {
            qualities.isEmpty && languages.isEmpty && kinds.isEmpty && versions.isEmpty
        }

        /// Chips in one facet are OR, facets are AND.
        public func allows(_ facts: Facts) -> Bool {
            (qualities.isEmpty || qualities.contains(facts.quality))
                && (languages.isEmpty || !languages.isDisjoint(with: facts.languages))
                && (kinds.isEmpty || kinds.contains(facts.kind))
                && (versions.isEmpty || !versions.isDisjoint(with: facts.versions))
        }
    }

    /// The chip values present, each facet only when it has two values or more.
    public struct Facets: Hashable, Sendable {
        public var qualities: [Quality] = []
        public var languages: [String] = []
        public var kinds: [Kind] = []
        public var versions: [Version] = []

        public var isEmpty: Bool {
            qualities.isEmpty && languages.isEmpty && kinds.isEmpty && versions.isEmpty
        }
    }

    // MARK: Facts

    /// 4K (2160p, 4K, UHD), 1080p, 720p, or Other (everything else, unknown included).
    public static func quality(_ label: String?) -> Quality {
        if let lower = label?.lowercased(), lower.contains("uhd") {
            return .uhd
        }
        switch StreamRanker.qualityHeight(label) ?? 0 {
        case 2160...: return .uhd
        case 1080 ..< 2160: return .fullHD
        case 720 ..< 1080: return .hd
        default: return .other
        }
    }

    private static let debridTags = ["rd", "ad", "pm", "dl", "tb", "ed", "oc", "pkp"]

    /// Whether an add-on's text says the link comes through a debrid service ("[RD+]", "TB ⚡", "Debrid").
    public static func isDebrid(_ text: String) -> Bool {
        let lower = text.lowercased()
        if lower.contains("debrid") || lower.contains("torbox") || lower.contains("⚡") {
            return true
        }
        return debridTags.contains { tag in
            lower.contains("[\(tag)+]") || lower.contains("[\(tag)]") || lower.contains("\(tag)+ ")
                || lower.hasSuffix("\(tag)+")
        }
    }

    /// Sub, Dub, both or neither, from the stream's kind and text (`SubDubChoice`).
    public static func versions(_ stream: MediaStream) -> Set<Version> {
        if SubDubChoice.isMultiAudio(stream) {
            return [.sub, .dub]
        }
        switch SubDubChoice.effectiveKind(stream) {
        case .sub: return [.sub]
        case .dub: return [.dub]
        case .raw, .unknown: return []
        }
    }

    /// A web or debrid stream's facts; `text` is everything the row shows.
    public static func facts(_ stream: MediaStream, text: [String?], anime: Bool) -> Facts {
        let all = ([stream.label, stream.quality] + text).compactMap(\.self).joined(separator: " ")
        return Facts(
            quality: quality(stream.quality),
            kind: isDebrid(all) ? .debrid : .web,
            languages: stream.audioLang.map { [MediaLanguage.displayName($0)] } ?? [],
            versions: anime ? versions(stream) : [],
            text: all
        )
    }

    /// An add-on row's facts: web streams by their text, TorBox- and Real-Debrid-cached torrents as Debrid,
    /// torrents as P2P.
    public static func facts(_ pick: StremioPick, anime: Bool) -> Facts {
        switch pick {
        case let .web(item):
            return facts(item.stream, text: [item.detail, item.filename], anime: anime)
        case let .torbox(torrent):
            return facts(torrent, kind: .debrid, anime: anime)
        case let .realDebrid(torrent):
            return facts(torrent, kind: .debrid, anime: anime)
        case let .torrent(torrent):
            return facts(torrent, kind: .p2p, anime: anime)
        }
    }

    private static func facts(_ torrent: StremioTorrent, kind: Kind, anime: Bool) -> Facts {
        let text = [torrent.addonName, torrent.quality, torrent.name, torrent.detail, torrent.filename]
            .compactMap(\.self).joined(separator: " ")
        return Facts(
            quality: quality(torrent.quality),
            kind: kind,
            versions: anime ? versions(MediaStream(url: "", label: text, kind: .sub)) : [],
            text: text
        )
    }

    // MARK: Lists

    /// The chip values among `facts`: qualities and kinds in their fixed order, languages by how many streams name
    /// them (then by name), Sub before Dub.
    public static func facets(_ facts: [Facts]) -> Facets {
        let qualities = Quality.allCases.filter { quality in facts.contains { $0.quality == quality } }
        let kinds = Kind.allCases.filter { kind in facts.contains { $0.kind == kind } }
        let versions = Version.allCases.filter { version in facts.contains { $0.versions.contains(version) } }
        var counts: [String: Int] = [:]
        for fact in facts {
            for language in Set(fact.languages) {
                counts[language, default: 0] += 1
            }
        }
        let languages = counts.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.map(\.key)
        return Facets(
            qualities: qualities.count > 1 ? qualities : [],
            languages: languages.count > 1 ? languages : [],
            kinds: kinds.count > 1 ? kinds : [],
            versions: versions.count > 1 ? versions : []
        )
    }

    /// The provider a stream label names: "Source · Server" → "Source", an add-on's name as is.
    public static func provider(_ label: String?) -> String {
        let trimmed = label?.trimmingCharacters(in: .whitespaces) ?? ""
        guard !trimmed.isEmpty else { return "Streams" }
        return trimmed.components(separatedBy: " · ").first ?? trimmed
    }

    /// Items grouped by `key`, groups in the order their first item comes, items keeping their order.
    public static func groups<Item>(_ items: [Item], key: (Item) -> String) -> [(name: String, items: [Item])] {
        var names: [String] = []
        var members: [String: [Item]] = [:]
        for item in items {
            let name = key(item)
            if members[name] == nil {
                names.append(name)
            }
            members[name, default: []].append(item)
        }
        return names.map { (name: $0, items: members[$0] ?? []) }
    }

    /// The first of Play's order that the chips allow: the "Best match" row.
    public static func bestMatch<Item>(_ playOrder: [Item], facts: (Item) -> Facts, selection: Selection) -> Item? {
        playOrder.first { selection.allows(facts($0)) }
    }

    /// What a group draws: its rows, how many pass the filters, and whether "Show all" / the search field show.
    public struct Visible<Item> {
        public var rows: [Item]
        /// Streams passing the filters (the "Show all N").
        public var matching: Int
        /// The group has streams, but none pass the filters.
        public var filteredOut: Bool
        /// "Show all N" (collapsed) or "Show fewer" (expanded) is offered.
        public var canExpand: Bool
        public var searchable: Bool
    }

    /// The rows of a group (streams in Play's order): the best `previewCount` when collapsed, every one when
    /// expanded, narrowed by `query` (every word must appear) when the group is searchable and expanded.
    public static func visible<Item>(
        _ items: [Item],
        facts: (Item) -> Facts,
        selection: Selection,
        expanded: Bool,
        query: String = ""
    ) -> Visible<Item> {
        let searchable = items.count > searchThreshold
        let allowed = selection.isEmpty ? items : items.filter { selection.allows(facts($0)) }
        let words = query.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        let searched = searchable && expanded && !words.isEmpty
            ? allowed.filter { item in
                let text = facts(item).text
                return words.allSatisfy { text.contains($0) }
            }
            : allowed
        return Visible(
            rows: expanded ? searched : Array(searched.prefix(previewCount)),
            matching: allowed.count,
            filteredOut: !items.isEmpty && allowed.isEmpty,
            canExpand: allowed.count > previewCount,
            searchable: searchable
        )
    }
}
