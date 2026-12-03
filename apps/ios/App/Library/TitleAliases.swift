import Foundation
import MangaData
import Observation

/// "English titles" (Settings › Library): the switch and the cached English titles of library series, for every title
/// label (`display(_:kind:)`). The rules are `TitleAliasRules` (`docs/english-titles.md`); the lookups run in the
/// background while the switch is on: when it's turned on, at launch, on return to the app, and soon after a series
/// joins the library or gets an AniList or MyAnimeList link.
@MainActor
@Observable
final class TitleAliases {
    static let shared = TitleAliases(defaults: .standard)

    static let key = "titles.english"
    /// The switch this one replaces: "English titles in More like this".
    static let legacyKey = "details.moreLikeThisEnglishTitles"

    /// Whether anime and manga show their English titles.
    var englishOn: Bool {
        didSet {
            guard englishOn != oldValue else { return }
            defaults?.set(englishOn, forKey: Self.key)
            if englishOn, let database {
                Task { await refresh(database: database) }
            }
        }
    }

    /// English titles by `kind|title key`.
    private(set) var english: [String: String] = [:]

    @ObservationIgnored private let defaults: UserDefaults?
    @ObservationIgnored private var database: AppDatabase?
    @ObservationIgnored private var refreshing = false
    @ObservationIgnored private var refreshAgain = false
    @ObservationIgnored private var observation: Task<Void, Never>?
    @ObservationIgnored private var debounce: Task<Void, Never>?
    @ObservationIgnored var fetcher = TitleAliasFetcher()

    init(defaults: UserDefaults?) {
        self.defaults = defaults
        if let defaults, defaults.object(forKey: Self.legacyKey) != nil {
            // The old More-like-this switch: on turns the new one on.
            if defaults.bool(forKey: Self.legacyKey) {
                defaults.set(true, forKey: Self.key)
            }
            defaults.removeObject(forKey: Self.legacyKey)
        }
        englishOn = defaults?.bool(forKey: Self.key) ?? false
    }

    // MARK: Display

    private static func id(_ kind: TitleKind, _ key: String) -> String {
        "\(kind.rawValue)|\(key)"
    }

    /// The cached English title of a series, whatever the switch.
    func englishTitle(_ title: String, kind: TitleKind?) -> String? {
        guard let kind else { return nil }
        return english[Self.id(kind, TitleAliasRules.normalise(title))]
    }

    /// The title a label shows. `kind` nil (movies, TV) shows the title as it is.
    func display(_ title: String, kind: TitleKind? = .manga) -> String {
        TitleAliasRules.display(title: title, kind: kind, englishOn: englishOn, english: englishTitle(title, kind: kind))
    }

    /// The series page's second line: the original title while the English one is shown, otherwise the English one.
    func otherName(_ title: String, kind: TitleKind? = .manga) -> String? {
        TitleAliasRules.otherName(title: title, kind: kind, englishOn: englishOn, english: englishTitle(title, kind: kind))
    }

    /// Search: whether the series' title or its English title contains the query.
    func matches(_ title: String, kind: TitleKind? = .manga, query: String) -> Bool {
        if title.localizedCaseInsensitiveContains(query) { return true }
        return englishTitle(title, kind: kind)?.localizedCaseInsensitiveContains(query) ?? false
    }

    /// The kind a media entry's title has an English name for: anime only.
    nonisolated static func kind(_ media: MediaKind) -> TitleKind? {
        media == .anime ? .anime : nil
    }

    // MARK: Loading and refreshing

    /// Loads the cache and keeps it fresh while the switch is on. Called once at launch.
    func start(database: AppDatabase) async {
        self.database = database
        await reload()
        observeLibrary(database)
        await refresh(database: database)
    }

    private func reload() async {
        guard let database, let rows = try? await database.titleAliases() else { return }
        var map: [String: String] = [:]
        for row in rows {
            if let value = row.english { map[Self.id(row.kind, row.titleKey)] = value }
        }
        english = map
    }

    /// A pass over the library: looks up the series that are due. Does nothing while the switch is off.
    func refresh(database: AppDatabase) async {
        guard englishOn else { return }
        guard !refreshing else {
            refreshAgain = true
            return
        }
        refreshing = true
        defer { refreshing = false }
        repeat {
            refreshAgain = false
            guard let subjects = try? await database.titleAliasSubjects() else { return }
            let now = Millis.now
            let rows = (try? await database.allTitleAliases()) ?? []
            let cached = Dictionary(rows.map { (Self.id($0.kind, $0.titleKey), $0) }, uniquingKeysWith: { first, _ in first })
            let due = subjects.filter { subject in
                TitleAliasRules.isDue(cached[Self.id(subject.kind, subject.key)], wanted: subject.wanted, now: now)
            }
            guard !due.isEmpty else { continue }
            let fetcher = fetcher
            let found = await Task.detached(priority: .utility) { await fetcher.fetch(due) }.value
            try? await database.saveTitleAliases(found)
            await reload()
        } while refreshAgain && englishOn
    }

    /// A series joining the library, being renamed or getting a tracker link starts a pass a few seconds later.
    private func observeLibrary(_ database: AppDatabase) {
        observation?.cancel()
        observation = Task { [weak self] in
            var first = true
            do {
                for try await _ in database.observeTitleAliasSubjects() {
                    // The first value is the library as it is at launch, which `start` already handles.
                    if first {
                        first = false
                        continue
                    }
                    self?.scheduleRefresh()
                }
            } catch {}
        }
    }

    private func scheduleRefresh() {
        guard englishOn, let database else { return }
        debounce?.cancel()
        debounce = Task {
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled else { return }
            await refresh(database: database)
        }
    }
}

extension MangaRecord {
    /// The title labels show: the English one when "English titles" is on and one is known.
    @MainActor var displayTitle: String {
        TitleAliases.shared.display(title, kind: .manga)
    }
}

extension MediaRecord {
    /// The title labels show: the English one for anime when "English titles" is on and one is known; movies and TV
    /// as they are.
    @MainActor var displayTitle: String {
        TitleAliases.shared.display(title, kind: TitleAliases.kind(kind))
    }
}
