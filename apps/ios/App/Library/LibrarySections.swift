import Foundation
import MangaData
import Observation

/// The optional rows at the top of the library, in the order the user picked.
enum LibrarySection: String, CaseIterable, Identifiable {
    /// The social features' card (the Reading Arena; `SocialFeatures.libraryLeagueCard()`), in
    /// the Friends builds only. The raw value stays "league" so saved section orders keep it.
    case league
    case summary
    case continueReading
    case upNext
    /// The binge queue: series lined up by hand.
    case queue
    /// Smart shelves (`SmartShelf`).
    case caughtUp
    case newChapters
    case untouched
    case almostFinished

    /// The sections this build offers, in their default order: `.league` only with social
    /// features. Add a new case here too.
    static var allCases: [LibrarySection] {
        let all: [LibrarySection] = [
            .league, .summary, .continueReading, .upNext, .queue,
            .caughtUp, .newChapters, .untouched, .almostFinished,
        ]
        return Social.isEnabled ? all : all.filter { $0 != .league }
    }

    /// A stored name, if this build offers that section.
    static func offered(_ name: some StringProtocol) -> LibrarySection? {
        LibrarySection(rawValue: String(name)).flatMap { allCases.contains($0) ? $0 : nil }
    }

    var id: Self {
        self
    }

    var title: String {
        switch self {
        case .league: Social.features?.leagueSection.title ?? ""
        case .summary: "Summary"
        case .continueReading: "Continue reading"
        case .upNext: "Up next"
        case .queue: "Binge queue"
        case .caughtUp: "Caught up"
        case .newChapters: "New chapters waiting"
        case .untouched: "Untouched 30+ days"
        case .almostFinished: "Almost finished"
        }
    }

    /// The smart shelf this section shows, if it is one.
    var shelf: SmartShelf? {
        SmartShelf.allCases.first { $0.section == self }
    }

    /// One line on what the section shows, for the settings page.
    var explanation: String {
        switch self {
        case .league: Social.features?.leagueSection.explanation ?? ""
        case .summary: "How many series you have and how many chapters are left to read."
        case .continueReading: "Series you have started and not finished, most recently read first."
        case .upNext: "New chapters of series you read lately, ready to open at the next chapter."
        case .queue: "Series you lined up to read next, in your order."
        case .caughtUp: "Series where you have read every chapter."
        case .newChapters: "Series you started that got chapters since you last read them."
        case .untouched: "Series with chapters left that you haven't opened in a month."
        case .almostFinished: "Series you have read at least 80% of."
        }
    }

    var systemImage: String {
        switch self {
        case .league: Social.features?.leagueSection.systemImage ?? "person.2"
        case .summary: "text.alignleft"
        case .continueReading: "book.pages"
        case .upNext: "sparkles"
        case .queue: "text.line.first.and.arrowtriangle.forward"
        case .caughtUp: "checkmark.circle"
        case .newChapters: "bell.badge"
        case .untouched: "moon.zzz"
        case .almostFinished: "flag.checkered"
        }
    }

    /// The league (Friends builds), summary, continue reading and the queue (empty until used)
    /// start on; up next and the shelves off, so a new library stays calm. The Arena card hides
    /// itself until you join the Arena.
    var enabledByDefault: Bool {
        [.league, .summary, .continueReading, .queue].contains(self)
    }
}

/// Which library sections are shown and in what order. Kept apart from `AppPreferences` and
/// stored in user defaults as a comma-separated order and a set of enabled sections.
@MainActor
@Observable
final class LibrarySectionsStore {
    static let shared = LibrarySectionsStore()

    static let orderKey = "library_sections_order"
    static let enabledKey = "library_sections_enabled"
    static let upNextDaysKey = "library_up_next_days"
    /// The continue reading toggle that came before this store; read once to carry it over.
    static let legacyContinueReadingKey = "library_continue_reading"
    static let dayChoices = [3, 7, 14, 30]

    private(set) var order: [LibrarySection]
    private(set) var enabled: Set<LibrarySection>
    /// How recently a series must have been read for its new chapters to show in up next.
    var upNextDays: Int {
        didSet { defaults.set(upNextDays, forKey: Self.upNextDaysKey) }
    }

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        order = Self.parseOrder(defaults.string(forKey: Self.orderKey))
        if let stored = defaults.string(forKey: Self.enabledKey) {
            enabled = Set(stored.split(separator: ",").compactMap { LibrarySection.offered($0) })
        } else {
            var initial = Set(LibrarySection.allCases.filter(\.enabledByDefault))
            if defaults.object(forKey: Self.legacyContinueReadingKey) != nil,
               !defaults.bool(forKey: Self.legacyContinueReadingKey) {
                initial.remove(.continueReading)
            }
            enabled = initial
        }
        let days = defaults.integer(forKey: Self.upNextDaysKey)
        upNextDays = days > 0 ? days : 14
    }

    /// The enabled sections, in order.
    var visible: [LibrarySection] {
        order.filter(enabled.contains)
    }

    func isOn(_ section: LibrarySection) -> Bool {
        enabled.contains(section)
    }

    func set(_ section: LibrarySection, on: Bool) {
        if on {
            enabled.insert(section)
        } else {
            enabled.remove(section)
        }
        defaults.set(
            LibrarySection.allCases.filter(enabled.contains).map(\.rawValue).joined(separator: ","),
            forKey: Self.enabledKey
        )
    }

    func move(fromOffsets source: IndexSet, toOffset destination: Int) {
        order.move(fromOffsets: source, toOffset: destination)
        saveOrder()
    }

    func resetToDefaults() {
        order = LibrarySection.allCases
        saveOrder()
        for section in LibrarySection.allCases {
            set(section, on: section.enabledByDefault)
        }
        upNextDays = 14
    }

    private func saveOrder() {
        defaults.set(order.map(\.rawValue).joined(separator: ","), forKey: Self.orderKey)
    }

    /// The stored order, dropping unknown names and adding sections added since: the league
    /// at the top, where it belongs, others at the end.
    static func parseOrder(_ stored: String?) -> [LibrarySection] {
        var order: [LibrarySection] = []
        for name in (stored ?? "").split(separator: ",") {
            if let section = LibrarySection.offered(name), !order.contains(section) {
                order.append(section)
            }
        }
        let missing = LibrarySection.allCases.filter { !order.contains($0) }
        return missing.filter { $0 == .league } + order + missing.filter { $0 != .league }
    }
}

/// A series in the up next row: the chapter to open and how many chapters arrived since it
/// was last read.
struct UpNextEntry: Identifiable, Equatable {
    let item: LibraryManga
    let next: ChapterRecord
    /// The unread chapters fetched after the last read.
    let newChapters: [ChapterRecord]

    var id: Int64 {
        item.id
    }

    var newCount: Int {
        newChapters.count
    }

    /// When the newest of the new chapters was fetched.
    var newestFetch: Millis {
        newChapters.map(\.dateFetch).max() ?? 0
    }
}

/// Picks the up next row: series read in the last few days that have unread chapters fetched
/// after the last read.
enum UpNextLogic {
    /// Series that might qualify, before their chapters are looked at: read recently, with
    /// unread chapters and a fetch after the last read.
    static func candidates(_ items: [LibraryManga], now: Millis, days: Int) -> [LibraryManga] {
        let cutoff = now - Millis(days) * 86_400_000
        return items
            .filter { $0.lastRead > 0 && $0.lastRead >= cutoff && $0.unread > 0 && $0.latestFetch > $0.lastRead }
    }

    /// The row, newest arrivals first. `chapters` holds each candidate's chapters.
    static func entries(
        _ items: [LibraryManga],
        chapters: [Int64: [ChapterRecord]],
        now: Millis,
        days: Int,
        limit: Int = 12
    ) -> [UpNextEntry] {
        let entries = candidates(items, now: now, days: days).compactMap { item -> UpNextEntry? in
            let list = ScanlatorFilter.visible(chapters[item.id] ?? [], manga: item.manga)
            let fresh = list.filter { !$0.read && $0.dateFetch > item.lastRead }
            guard !fresh.isEmpty, let next = nextChapter(in: list) else { return nil }
            return UpNextEntry(item: item, next: next, newChapters: fresh)
        }
        return Array(entries.sorted {
            $0.newestFetch != $1.newestFetch ? $0.newestFetch > $1.newestFetch : $0.item.lastRead > $1.item.lastRead
        }.prefix(limit))
    }

    /// The first unread chapter after the furthest one read, in reading order (source order 0 is
    /// the newest), or the first unread one when nothing after it is left.
    static func nextChapter(in chapters: [ChapterRecord]) -> ChapterRecord? {
        let reading = chapters.sorted { $0.sourceOrder > $1.sourceOrder }
        if let furthest = reading.lastIndex(where: \.read),
           let next = reading[(furthest + 1)...].first(where: { !$0.read }) {
            return next
        }
        return reading.first { !$0.read }
    }
}
