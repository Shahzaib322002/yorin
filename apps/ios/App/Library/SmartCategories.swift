import Foundation
import MangaCore
import MangaData
import Observation

/// A category the library fills on its own: every series matching all (or any) of its rules.
/// Series can't be put in one by hand. Stored as JSON in the defaults, which sync carries like
/// other settings; categories in rules are named, not numbered, so they mean the same everywhere.
struct SmartCategory: Codable, Hashable, Identifiable, Sendable {
    var id = UUID()
    var name: String
    /// All rules must match, or any one of them.
    var matchAll = true
    var rules: [SmartRule]
    /// The category's own sort, as a J2K one-letter code; empty follows the library sort.
    var sort = ""
    /// Switched off in Settings › Library › Categories: kept, but not shown in the library.
    var hidden = false

    init(
        id: UUID = UUID(),
        name: String,
        matchAll: Bool = true,
        rules: [SmartRule],
        sort: String = "",
        hidden: Bool = false
    ) {
        self.id = id
        self.name = name
        self.matchAll = matchAll
        self.rules = rules
        self.sort = sort
        self.hidden = hidden
    }

    enum CodingKeys: String, CodingKey {
        case id, name, matchAll, rules, sort, hidden
    }

    /// Older builds don't know `hidden`, so it's only written when on.
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encode(matchAll, forKey: .matchAll)
        try container.encode(rules, forKey: .rules)
        try container.encode(sort, forKey: .sort)
        if hidden {
            try container.encode(hidden, forKey: .hidden)
        }
    }

    /// Lenient, so a newer build's rule kinds or fields don't make the whole list unreadable:
    /// unknown rules are dropped.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        matchAll = try container.decodeIfPresent(Bool.self, forKey: .matchAll) ?? true
        let lossy = try container.decodeIfPresent([LossyRule].self, forKey: .rules) ?? []
        rules = lossy.compactMap(\.rule)
        sort = try container.decodeIfPresent(String.self, forKey: .sort) ?? ""
        hidden = try container.decodeIfPresent(Bool.self, forKey: .hidden) ?? false
    }

    private struct LossyRule: Decodable {
        let rule: SmartRule?

        init(from decoder: Decoder) throws {
            rule = try? SmartRule(from: decoder)
        }
    }

    /// Smart categories show in the library as categories with negative IDs, stable per category
    /// (an FNV-1a hash of its UUID) so collapsed state and the selected tab survive reordering.
    var groupID: Int64 {
        var hash: UInt64 = 0xCBF2_9CE4_8422_2325
        for byte in id.uuidString.utf8 {
            hash = (hash ^ UInt64(byte)) &* 0x0000_0100_0000_01B3
        }
        return -Int64(hash & 0x0000_FFFF_FFFF_FFFF) - 1
    }

    /// The marker smart categories carry in the library's headers and tabs.
    static let marker = "✨"

    var displayName: String {
        "\(Self.marker) \(name)"
    }
}

/// One condition of a smart category. `value` holds the number (count, days, source ID or a raw
/// status) and `text` the genre or category name, depending on the kind.
struct SmartRule: Codable, Hashable, Identifiable, Sendable {
    enum Kind: String, Codable, CaseIterable, Identifiable, Sendable {
        case unreadAtLeast, hasUnread, genreIs, genreIsNot, sourceIs, trackerStatus, sourceStatus
        case updatedWithin, lastReadWithin, lastReadOlderThan, downloaded, inCategory

        var id: String {
            rawValue
        }

        var title: String {
            switch self {
            case .unreadAtLeast: "Unread chapters at least"
            case .hasUnread: "Has unread chapters"
            case .genreIs: "Genre is"
            case .genreIsNot: "Genre isn't"
            case .sourceIs: "Source is"
            case .trackerStatus: "Tracker status is"
            case .sourceStatus: "Publishing status is"
            case .updatedWithin: "Updated within"
            case .lastReadWithin: "Last read within"
            case .lastReadOlderThan: "Last read more than"
            case .downloaded: "Has downloaded chapters"
            case .inCategory: "In category"
            }
        }

        /// What a new rule of this kind starts with.
        var defaultValue: Int64 {
            switch self {
            case .unreadAtLeast: 10
            case .trackerStatus: Int64(TrackStatusBadge.reading.rawValue)
            case .sourceStatus: 1
            case .updatedWithin: 7
            case .lastReadWithin: 14
            case .lastReadOlderThan: 30
            default: 0
            }
        }

        var takesDays: Bool {
            [.updatedWithin, .lastReadWithin, .lastReadOlderThan].contains(self)
        }
    }

    /// For editing lists only; not stored, and not part of equality.
    var id = UUID()
    var kind: Kind
    var value: Int64 = 0
    var text = ""

    static func == (lhs: SmartRule, rhs: SmartRule) -> Bool {
        lhs.kind == rhs.kind && lhs.value == rhs.value && lhs.text == rhs.text
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(kind)
        hasher.combine(value)
        hasher.combine(text)
    }

    init(_ kind: Kind, value: Int64? = nil, text: String = "") {
        self.kind = kind
        self.value = value ?? kind.defaultValue
        self.text = text
    }

    enum CodingKeys: String, CodingKey {
        case kind, value, text
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        kind = try container.decode(Kind.self, forKey: .kind)
        value = try container.decodeIfPresent(Int64.self, forKey: .value) ?? 0
        text = try container.decodeIfPresent(String.self, forKey: .text) ?? ""
    }

    /// Publishing statuses a source reports (`MangaStatus`), for the picker.
    static let sourceStatuses: [(Int64, String)] = [
        (1, "Ongoing"), (2, "Completed"), (4, "Publishing finished"), (6, "On hiatus"), (5, "Cancelled"),
        (3, "Licensed"), (0, "Unknown"),
    ]
}

/// What rules are checked against besides the series: the library context and category names.
struct SmartRuleContext {
    var library: LibraryLogic.Context
    var categoryNames: [Int64: String] = [:]
}

enum SmartCategoryLogic {
    static let day: Millis = 86_400_000

    static func matches(_ item: LibraryManga, _ category: SmartCategory, _ context: SmartRuleContext) -> Bool {
        guard !category.rules.isEmpty else { return false }
        return category.matchAll
            ? category.rules.allSatisfy { matches(item, $0, context) }
            : category.rules.contains { matches(item, $0, context) }
    }

    static func matches(_ item: LibraryManga, _ rule: SmartRule, _ context: SmartRuleContext) -> Bool {
        switch rule.kind {
        case .unreadAtLeast:
            return item.unread >= Int(rule.value)
        case .hasUnread:
            return item.unread > 0
        case .genreIs:
            return hasGenre(item, rule.text)
        case .genreIsNot:
            return !hasGenre(item, rule.text)
        case .sourceIs:
            return item.manga.source == rule.value
        case .trackerStatus:
            let statuses = (context.library.tracks[item.id] ?? []).compactMap {
                TrackStatusBadge.from(syncID: $0.syncID, status: $0.status)
            }
            return statuses.contains { Int64($0.rawValue) == rule.value }
        case .sourceStatus:
            return Int64(item.manga.status) == rule.value
        case .updatedWithin, .lastReadWithin, .lastReadOlderThan:
            return matchesDays(item, rule, now: context.library.now)
        case .downloaded:
            return item.manga.source == LocalSource.sourceID || context.library.downloadedIDs.contains(item.id)
        case .inCategory:
            let wanted = normalized(rule.text)
            return item.categoryIDs.contains { context.categoryNames[$0].map(normalized) == wanted }
        }
    }

    /// The rules counting days: since the latest chapter (its upload, or when it was found) or the last read.
    private static func matchesDays(_ item: LibraryManga, _ rule: SmartRule, now: Millis) -> Bool {
        let span = rule.value * day
        switch rule.kind {
        case .updatedWithin:
            let latest = max(item.manga.lastUpdate, item.latestFetch)
            return latest > 0 && now - latest <= span
        case .lastReadWithin:
            return item.lastRead > 0 && now - item.lastRead <= span
        case .lastReadOlderThan:
            return item.lastRead > 0 && now - item.lastRead > span
        default:
            return false
        }
    }

    private static func normalized(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespaces).lowercased()
    }

    static func genres(_ item: LibraryManga) -> [String] {
        (item.manga.genre ?? "").split(separator: ",").map { normalized(String($0)) }.filter { !$0.isEmpty }
    }

    private static func hasGenre(_ item: LibraryManga, _ genre: String) -> Bool {
        let wanted = normalized(genre)
        return !wanted.isEmpty && genres(item).contains(wanted)
    }

    /// The stored groups without Default when the setting is on and the smart groups show every title in it.
    static func droppingCoveredDefault(
        _ groups: [LibraryLogic.Group],
        smart: [LibraryLogic.Group],
        enabled: Bool
    ) -> [LibraryLogic.Group] {
        guard let index = groups.firstIndex(where: { $0.id == CategoryRecord.defaultID }) else { return groups }
        let hides = DefaultCategoryCoverage.hidesDefault(
            enabled: enabled,
            defaultItems: groups[index].items.map(\.id),
            smartGroups: smart.map { $0.items.map(\.id) }
        )
        guard hides else { return groups }
        var groups = groups
        groups.remove(at: index)
        return groups
    }

    /// The library groups for smart categories, after the stored ones, in the user's order.
    static func groups(
        _ items: [LibraryManga],
        smart: [SmartCategory],
        context: SmartRuleContext
    ) -> [LibraryLogic.Group] {
        smart.enumerated().map { index, category in
            var record = CategoryRecord(name: category.displayName, order: 10000 + index, mangaOrder: category.sort)
            record.id = category.groupID
            return LibraryLogic.Group(category: record, items: items.filter { matches($0, category, context) })
        }
    }

    /// One line describing the rules, for lists.
    static func summary(_ category: SmartCategory, sourceNames: [Int64: String] = [:]) -> String {
        guard !category.rules.isEmpty else { return "No rules yet" }
        let parts = category.rules.map { describe($0, sourceNames: sourceNames) }
        return parts.joined(separator: category.matchAll ? " and " : " or ")
    }

    static func describe(_ rule: SmartRule, sourceNames: [Int64: String] = [:]) -> String {
        switch rule.kind {
        case .unreadAtLeast: "\(rule.value)+ unread"
        case .hasUnread: "has unread"
        case .genreIs: "genre is \(rule.text.isEmpty ? "…" : rule.text)"
        case .genreIsNot: "genre isn't \(rule.text.isEmpty ? "…" : rule.text)"
        case .sourceIs: "from \(sourceNames[rule.value] ?? "a source")"
        case .trackerStatus:
            "\(TrackStatusBadge(rawValue: Int(rule.value))?.title.lowercased() ?? "any") on a tracker"
        case .sourceStatus:
            (SmartRule.sourceStatuses.first { $0.0 == rule.value }?.1 ?? "Unknown").lowercased()
        case .updatedWithin, .lastReadWithin, .lastReadOlderThan: describeDays(rule)
        case .downloaded: "downloaded"
        case .inCategory: "in \(rule.text.isEmpty ? "a category" : rule.text)"
        }
    }

    private static func describeDays(_ rule: SmartRule) -> String {
        let days = rule.value == 1 ? "day" : "\(rule.value) days"
        return switch rule.kind {
        case .updatedWithin: "updated in the last \(days)"
        case .lastReadWithin: "read in the last \(days)"
        default: "not read for \(days)"
        }
    }

    /// Starting points offered when creating one.
    static func presets(stalledDays: Int = 30) -> [SmartCategory] {
        [
            SmartCategory(name: "Binge-ready", rules: [SmartRule(.unreadAtLeast, value: 10)]),
            SmartCategory(
                name: "Finished on tracker",
                rules: [SmartRule(.trackerStatus, value: Int64(TrackStatusBadge.completed.rawValue))]
            ),
            SmartCategory(name: "Updated this week", rules: [SmartRule(.updatedWithin, value: 7)]),
            SmartCategory(
                name: "Stalled",
                rules: [SmartRule(.hasUnread), SmartRule(.lastReadOlderThan, value: Int64(stalledDays))]
            ),
        ]
    }

    static let presetDescriptions = [
        "Binge-ready": "10 or more unread chapters",
        "Finished on tracker": "Marked completed on a tracker",
        "Updated this week": "A chapter came out in the last 7 days",
        "Stalled": "Unread chapters, not read for a month",
    ]
}

/// The user's smart categories, in order.
@MainActor
@Observable
final class SmartCategoryStore {
    static let shared = SmartCategoryStore()
    nonisolated static let key = "library_smart_categories"
    /// A display preference of this device only: not in the synced settings.
    nonisolated static let hideCoveredDefaultKey = "library_hide_covered_default"

    @ObservationIgnored private let defaults: UserDefaults

    private(set) var categories: [SmartCategory]

    /// "Hide Default when smart categories cover it" (`DefaultCategoryCoverage`).
    var hideCoveredDefault: Bool {
        didSet { defaults.set(hideCoveredDefault, forKey: Self.hideCoveredDefaultKey) }
    }

    /// Stored categories (Default included) switched off under "Show in library": a display preference of
    /// this device only, like `hideCoveredDefault`. Nothing changes category.
    nonisolated static let hiddenCategoriesKey = "library_hidden_categories"
    private(set) var hiddenCategoryIDs: Set<Int64>

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        categories = Self.decode(defaults.string(forKey: Self.key))
        hideCoveredDefault = defaults.bool(forKey: Self.hideCoveredDefaultKey)
        hiddenCategoryIDs = Set((defaults.array(forKey: Self.hiddenCategoriesKey) as? [Int64]) ?? [])
    }

    func setCategoryHidden(_ hidden: Bool, id: Int64) {
        if hidden {
            hiddenCategoryIDs.insert(id)
        } else {
            hiddenCategoryIDs.remove(id)
        }
        defaults.set(hiddenCategoryIDs.sorted(), forKey: Self.hiddenCategoriesKey)
    }

    nonisolated static func decode(_ json: String?) -> [SmartCategory] {
        guard let data = json?.data(using: .utf8) else { return [] }
        return (try? JSONDecoder().decode([SmartCategory].self, from: data)) ?? []
    }

    nonisolated static func encode(_ categories: [SmartCategory]) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return (try? encoder.encode(categories)).flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
    }

    func category(groupID: Int64) -> SmartCategory? {
        guard groupID < 0 else { return nil }
        return categories.first { $0.groupID == groupID }
    }

    /// Adds `category`, or replaces the one with its ID.
    func save(_ category: SmartCategory) {
        var updated = categories
        if let index = updated.firstIndex(where: { $0.id == category.id }) {
            updated[index] = category
        } else {
            updated.append(category)
        }
        store(updated)
    }

    func delete(id: UUID) {
        store(categories.filter { $0.id != id })
    }

    func move(from source: IndexSet, to destination: Int) {
        var updated = categories
        updated.move(fromOffsets: source, toOffset: destination)
        store(updated)
    }

    /// The ones the library shows, in order.
    var visible: [SmartCategory] {
        categories.filter { !$0.hidden }
    }

    func setHidden(_ hidden: Bool, id: UUID) {
        guard var category = categories.first(where: { $0.id == id }), category.hidden != hidden else { return }
        category.hidden = hidden
        save(category)
    }

    func setSort(_ code: String, groupID: Int64) {
        guard var category = category(groupID: groupID) else { return }
        category.sort = code
        save(category)
    }

    private func store(_ updated: [SmartCategory]) {
        categories = updated
        defaults.set(Self.encode(updated), forKey: Self.key)
    }

    /// Picks up categories another device synced into the defaults.
    func reload() {
        let fresh = Self.decode(defaults.string(forKey: Self.key))
        if fresh != categories {
            categories = fresh
        }
    }
}
