import Foundation

/// One source a repository offers, as `groupAvailable` reads it.
public struct AvailableSource: Sendable, Equatable {
    public var id: String
    public var name: String
    /// A language code (`en`, `ja`, `pt-BR`), or `all`/`multi` for a source that serves every language.
    public var lang: String
    /// Marked popular by the repository, so it is listed first and pre-ticked.
    public var popular: Bool
    /// False when this device cannot run it (a newer host API, or a format it does not read).
    public var runnable: Bool
    public var installed: Bool
    /// When the repository last updated it, in seconds since 1970; 0 when unknown.
    public var updated: Int

    public init(
        id: String,
        name: String,
        lang: String,
        popular: Bool = false,
        runnable: Bool = true,
        installed: Bool = false,
        updated: Int = 0
    ) {
        self.id = id
        self.name = name
        self.lang = lang
        self.popular = popular
        self.runnable = runnable
        self.installed = installed
        self.updated = updated
    }
}

/// How a repository's sources are ordered inside a language.
public enum SourceOrder: String, Sendable, CaseIterable {
    /// Popular first, then A to Z.
    case popular
    case az
    /// Most recently updated first, then A to Z.
    case newest
}

/// One language of a repository's sources.
public struct SourceSection: Sendable, Equatable {
    public var lang: String
    /// The user's language: open on the page; the others start folded.
    public var open: Bool
    public var count: Int
    /// Every source ID of the section, in order.
    public var ids: [String]
    /// Rows shown before "Show N more": `previewRows` for an open section, 0 for a folded one.
    public var visible: Int
    /// `count - visible` for an open section ("Show N more"); the whole count for a folded one.
    public var more: Int
    /// Pre-ticked: the popular sources of an open section.
    public var ticked: [String]
}

public struct SourceGroups: Sendable, Equatable {
    public var sections: [SourceSection]
    /// Sources left out because this device cannot run them.
    public var leftOut: Int
    /// Sources in the sections.
    public var total: Int
}

public enum SourceGrouping {
    /// Rows an open language shows before "Show N more".
    public static let previewRows = 5

    /// `groupAvailable`: the sources a repository (or all of them) offers that are not installed, by language.
    /// - The user's languages come first, in their order, and are open; the others follow by size (largest first,
    ///   then code) and start folded.
    /// - Sources this device cannot run are left out and counted; installed ones are skipped.
    /// - Inside a language: popular first (`order == .popular`), most recent first (`.newest`), then by name
    /// (lowercased, by code unit).
    /// - Languages compare without case; `multi`, `all` and an empty code are all `all`.
    public static func groupAvailable(
        _ sources: [AvailableSource],
        languages: [String],
        order: SourceOrder = .popular
    ) -> SourceGroups {
        var leftOut = 0
        var byLanguage: [String: [AvailableSource]] = [:]
        var spelling: [String: String] = [:]
        for source in sources where !source.installed {
            guard source.runnable else {
                leftOut += 1
                continue
            }
            let key = key(source.lang)
            byLanguage[key, default: []].append(source)
            spelling[key] = spelling[key] ?? (key == "all" ? "all" : source.lang)
        }
        var mine: [String] = []
        for language in languages where !mine.contains(key(language)) {
            mine.append(key(language))
        }
        for language in languages {
            spelling[key(language)] = key(language) == "all" ? "all" : language
        }
        let open = mine.filter { byLanguage[$0] != nil }
        let rest = byLanguage.keys.filter { !mine.contains($0) }.sorted {
            let (lhs, rhs) = (byLanguage[$0]?.count ?? 0, byLanguage[$1]?.count ?? 0)
            return lhs != rhs ? lhs > rhs : $0 < $1
        }
        var sections: [SourceSection] = []
        for code in open + rest {
            let sorted = (byLanguage[code] ?? []).sorted { precedes($0, $1, order: order) }
            let isOpen = open.contains(code)
            let visible = isOpen ? min(previewRows, sorted.count) : 0
            sections.append(SourceSection(
                lang: spelling[code] ?? code,
                open: isOpen,
                count: sorted.count,
                ids: sorted.map(\.id),
                visible: visible,
                more: sorted.count - visible,
                ticked: isOpen ? sorted.filter(\.popular).map(\.id) : []
            ))
        }
        return SourceGroups(sections: sections, leftOut: leftOut, total: sections.reduce(0) { $0 + $1.count })
    }

    private static func key(_ language: String) -> String {
        let code = language.trimmingCharacters(in: .whitespaces).lowercased()
        return code.isEmpty || code == "multi" ? "all" : code
    }

    private static func precedes(_ lhs: AvailableSource, _ rhs: AvailableSource, order: SourceOrder) -> Bool {
        switch order {
        case .popular where lhs.popular != rhs.popular: return lhs.popular
        case .newest where lhs.updated != rhs.updated: return lhs.updated > rhs.updated
        default: break
        }
        // Plain lowercase comparison, so every platform sorts the same.
        let (left, right) = (lhs.name.lowercased(), rhs.name.lowercased())
        return left != right ? left < right : lhs.id < rhs.id
    }
}
