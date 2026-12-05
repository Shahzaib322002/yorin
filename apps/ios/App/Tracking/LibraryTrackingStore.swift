import Foundation
import MangaData
import MediaCore
import Observation
import os

/// What "Track your library" needs from the rest of the app. The live one is the existing
/// tracker search, bind and update; debug screenshots and tests pass their own.
struct LibraryTrackingService {
    var loggedInTrackers: @MainActor () -> [TrackerID]
    var library: @MainActor () async throws -> [LibraryTrackingSeries]
    var search: @MainActor (String, TrackerID) async throws -> [TrackerMedia]
    /// Links the series to the entry and sends local progress; returns the stored entry.
    var link: @MainActor (TrackerMedia, Int64) async throws -> TrackRecord
    /// Unlinks the series here (the tracker's list is left alone).
    var unlink: @MainActor (Int64, TrackerID) async throws -> Void
}

/// A library series and its tracker entries, as the page lists it.
struct LibraryTrackingSeries: Identifiable, Hashable {
    let id: Int64
    let title: String
    let cover: String?
    /// Its entries by tracker.
    var tracks: [TrackerID: LibraryTrack] = [:]

    /// Alternative titles the source lists in its description.
    var altTitles: [String] = []

    /// Other names for it: the source's alternative titles, then titles of its entries on
    /// other trackers.
    func alternatives(excluding tracker: TrackerID) -> [String] {
        altTitles + tracks.filter { $0.key != tracker }.sorted { $0.key.rawValue < $1.key.rawValue }
            .map(\.value.title).filter { !$0.isEmpty }
    }
}

/// Series the user skipped, per tracker, kept across launches.
struct LibraryTrackingSkips {
    static let key = "library_tracking_skipped"
    let defaults: UserDefaults

    func skipped(_ tracker: TrackerID) -> Set<Int64> {
        let prefix = "\(tracker.rawValue):"
        return Set((defaults.stringArray(forKey: Self.key) ?? []).compactMap { entry in
            entry.hasPrefix(prefix) ? Int64(entry.dropFirst(prefix.count)) : nil
        })
    }

    func set(_ skipped: Bool, mangaID: Int64, tracker: TrackerID) {
        var entries = Set(defaults.stringArray(forKey: Self.key) ?? [])
        let entry = "\(tracker.rawValue):\(mangaID)"
        if skipped {
            entries.insert(entry)
        } else {
            entries.remove(entry)
        }
        defaults.set(entries.sorted(), forKey: Self.key)
    }
}

/// "Track your library": finds each library series on a tracker in the background and links
/// the ones the user confirms. Owned by `AppModel`, so the search queue keeps going while the
/// page is closed; found matches are cached on disk, so it resumes where it left off.
@MainActor
@Observable
final class LibraryTrackingStore {
    enum RowState: Equatable {
        case queued
        case searching
        case matched(LibraryMatch)
        case failed(String)
    }

    private(set) var tracker: TrackerID?
    /// The logged-in trackers the page offers.
    private(set) var trackers: [TrackerID] = []
    private(set) var series: [LibraryTrackingSeries] = []
    private(set) var states: [Int64: RowState] = [:]
    private(set) var skipped: Set<Int64> = []
    /// Series being linked or unlinked right now.
    private(set) var busy: Set<Int64> = []
    private(set) var isSearching = false
    /// "Linking 3 of 12" while bulk confirm runs.
    private(set) var bulkProgress: (done: Int, total: Int)?
    var showSkipped = false
    var error: String?

    @ObservationIgnored var service: LibraryTrackingService?
    @ObservationIgnored let defaults: UserDefaults
    @ObservationIgnored private let cacheURL: URL?
    @ObservationIgnored private var cache: [String: LibraryMatch] = [:]
    @ObservationIgnored private var unsavedResults = 0
    @ObservationIgnored private var searchTask: Task<Void, Never>?
    @ObservationIgnored private var bulkTask: Task<Void, Never>?
    @ObservationIgnored private var matchers: [TrackerID: LibraryMatcher] = [:]
    @ObservationIgnored private let clock: any MatchClock
    private static let logger = Logger(subsystem: "Tachiyomi", category: "tracking")

    init(
        defaults: UserDefaults = .standard,
        cacheURL: URL? = LibraryTrackingStore.defaultCacheURL,
        clock: any MatchClock = ContinuousMatchClock()
    ) {
        self.defaults = defaults
        self.cacheURL = cacheURL
        self.clock = clock
        if let cacheURL, let data = try? Data(contentsOf: cacheURL) {
            cache = (try? JSONDecoder().decode([String: LibraryMatch].self, from: data)) ?? [:]
        }
    }

    static var defaultCacheURL: URL? {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("library-tracking-matches.json")
    }

    // MARK: Lists

    var trackedSeries: [LibraryTrackingSeries] {
        guard let tracker else { return [] }
        return series.filter { $0.tracks[tracker] != nil }
    }

    /// Series without an entry on the tracker; skipped ones only with "Show skipped".
    var untrackedSeries: [LibraryTrackingSeries] {
        guard let tracker else { return [] }
        return series.filter { $0.tracks[tracker] == nil && (showSkipped || !skipped.contains($0.id)) }
    }

    var skippedCount: Int {
        guard let tracker else { return 0 }
        return series.count(where: { $0.tracks[tracker] == nil && skipped.contains($0.id) })
    }

    /// Strong matches "Confirm all" would link.
    var strongMatches: [(mangaID: Int64, media: TrackerMedia)] {
        let matches = states.compactMapValues { state -> LibraryMatch? in
            if case let .matched(match) = state {
                return match
            }
            return nil
        }
        let candidates = untrackedSeries.map(\.id).filter { !busy.contains($0) }
        return LibraryTrackingRules.strongMatches(matches, candidates: candidates, skipped: skipped)
    }

    // MARK: Loading

    /// Opens the page for a tracker (or the first logged-in one), loads the library and resumes
    /// searching.
    func open(tracker requested: TrackerID?, app: AppModel) async {
        if service == nil {
            service = .live(app)
        }
        guard let service else { return }
        let available = service.loggedInTrackers()
        trackers = available
        let chosen = requested.flatMap { available.contains($0) ? $0 : nil }
            ?? tracker.flatMap { available.contains($0) ? $0 : nil }
            ?? available.first
        await select(chosen)
    }

    /// Switches tracker: stops the current search and starts this one's.
    func select(_ next: TrackerID?) async {
        if next != tracker {
            searchTask?.cancel()
            searchTask = nil
            isSearching = false
            states = [:]
        }
        tracker = next
        guard let next else { return }
        skipped = LibraryTrackingSkips(defaults: defaults).skipped(next)
        await reload()
        startSearching()
    }

    func reload() async {
        guard let service else { return }
        do {
            series = try await service.library()
        } catch {
            self.error = error.localizedDescription
        }
        guard let tracker else { return }
        for item in series where item.tracks[tracker] == nil && states[item.id] == nil {
            states[item.id] = cachedMatch(tracker, item.id).map(RowState.matched) ?? .queued
        }
    }

    // MARK: Searching

    func startSearching() {
        guard searchTask == nil, let tracker, let service else { return }
        let pending = series.filter { item in
            item.tracks[tracker] == nil && states[item.id].map(Self.needsSearch) ?? true
        }
        guard !pending.isEmpty else { return }
        // Skipped series last: the user said they're not interested for now.
        let ordered = pending.filter { !skipped.contains($0.id) } + pending.filter { skipped.contains($0.id) }
        let matcher = matcher(for: tracker, service: service)
        isSearching = true
        searchTask = Task { [weak self] in
            await self?.search(ordered, tracker: tracker, matcher: matcher)
        }
    }

    /// Stops searching; what was found is kept and the rest is searched next time.
    func stopSearching() {
        searchTask?.cancel()
    }

    private static func needsSearch(_ state: RowState) -> Bool {
        switch state {
        case .queued, .failed: true
        case .searching, .matched: false
        }
    }

    private func matcher(for tracker: TrackerID, service: LibraryTrackingService) -> LibraryMatcher {
        if let existing = matchers[tracker] {
            return existing
        }
        let matcher = LibraryMatcher(tracker: tracker, clock: clock) { try await service.search($0, tracker) }
        matchers[tracker] = matcher
        return matcher
    }

    private func search(_ pending: [LibraryTrackingSeries], tracker: TrackerID, matcher: LibraryMatcher) async {
        defer {
            if self.tracker == tracker {
                isSearching = false
                searchTask = nil
            }
            saveCache()
        }
        for item in pending {
            guard !Task.isCancelled, self.tracker == tracker else { break }
            // Linked meanwhile (from the manga page or a bulk confirm).
            guard series.first(where: { $0.id == item.id })?.tracks[tracker] == nil else { continue }
            states[item.id] = .searching
            let request = LibraryMatchItem(
                mangaID: item.id,
                title: item.title,
                alternatives: item.alternatives(excluding: tracker)
            )
            do {
                let match = try await matcher.match(request)
                guard self.tracker == tracker else { return }
                found(match, mangaID: item.id, tracker: tracker)
            } catch {
                if self.tracker != tracker || failed(item.id, error: error) {
                    return
                }
            }
        }
    }

    private func found(_ match: LibraryMatch, mangaID: Int64, tracker: TrackerID) {
        states[mangaID] = .matched(match)
        cache[cacheKey(tracker, mangaID)] = match
        unsavedResults += 1
        if unsavedResults >= 10 {
            saveCache()
        }
    }

    /// Records a failed search; true when the run should stop (cancelled, or logged out).
    private func failed(_ mangaID: Int64, error: Error) -> Bool {
        if error is CancellationError || Task.isCancelled {
            states[mangaID] = .queued
            return true
        }
        states[mangaID] = .failed(error.localizedDescription)
        switch error {
        case TrackerError.loginExpired:
            self.error = error.localizedDescription
            return true
        case TrackerError.notLoggedIn:
            return true
        default:
            return false
        }
    }

    /// Searches the tracker by hand, for the "Other results" sheet; ranked against the series.
    func manualSearch(_ query: String, for item: LibraryTrackingSeries) async throws -> LibraryMatch {
        guard let tracker, let service else { return LibraryMatch(results: []) }
        let matcher = matcher(for: tracker, service: service)
        let results = try await matcher.paced { try await service.search(query, tracker) }
        let alternatives = Array(item.alternatives(excluding: tracker).prefix(LibraryMatchItem.alternativeLimit))
        return LibraryMatch.rank(results, title: item.title, alternatives: alternatives)
    }

    func match(for mangaID: Int64) -> LibraryMatch? {
        if case let .matched(match) = states[mangaID] {
            return match
        }
        guard let tracker else { return nil }
        return cachedMatch(tracker, mangaID)
    }

    // MARK: Actions

    func setSkipped(_ isSkipped: Bool, mangaID: Int64) {
        guard let tracker else { return }
        LibraryTrackingSkips(defaults: defaults).set(isSkipped, mangaID: mangaID, tracker: tracker)
        if isSkipped {
            skipped.insert(mangaID)
        } else {
            skipped.remove(mangaID)
        }
    }

    /// Links the series to the entry, as adding tracking by hand does, and sends local progress.
    /// A series that was linked to another entry is unlinked here first.
    func confirm(_ media: TrackerMedia, mangaID: Int64) async {
        guard let tracker, let service, !busy.contains(mangaID) else { return }
        busy.insert(mangaID)
        defer { busy.remove(mangaID) }
        do {
            if series.first(where: { $0.id == mangaID })?.tracks[tracker] != nil {
                try await service.unlink(mangaID, tracker)
            }
            let matcher = matcher(for: tracker, service: service)
            let track = try await matcher
                .paced(slots: RequestPacer.bindSlots) { try await service.link(media, mangaID) }
            linked(track, mangaID: mangaID, tracker: tracker)
        } catch {
            Self.logger.notice("Linking a series to \(tracker.name, privacy: .public) failed")
            self.error = error.localizedDescription
        }
    }

    func unlink(mangaID: Int64) async {
        guard let tracker, let service, !busy.contains(mangaID) else { return }
        busy.insert(mangaID)
        defer { busy.remove(mangaID) }
        do {
            try await service.unlink(mangaID, tracker)
            if let index = series.firstIndex(where: { $0.id == mangaID }) {
                series[index].tracks[tracker] = nil
            }
            states[mangaID] = cachedMatch(tracker, mangaID).map(RowState.matched) ?? .queued
            startSearching()
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// Links every strong match, one after another at the tracker's pace.
    func confirmAllStrong() {
        guard bulkTask == nil else { return }
        let matches = strongMatches
        guard !matches.isEmpty else { return }
        bulkProgress = (0, matches.count)
        bulkTask = Task { [weak self] in
            for (index, item) in matches.enumerated() {
                guard !Task.isCancelled, let self else { break }
                await confirm(item.media, mangaID: item.mangaID)
                bulkProgress = (index + 1, matches.count)
            }
            self?.bulkProgress = nil
            self?.bulkTask = nil
        }
    }

    func cancelBulk() {
        bulkTask?.cancel()
    }

    private func linked(_ track: TrackRecord, mangaID: Int64, tracker: TrackerID) {
        if let index = series.firstIndex(where: { $0.id == mangaID }) {
            series[index].tracks[tracker] = LibraryTrack(syncID: track.syncID, status: track.status, title: track.title)
        }
        states[mangaID] = nil
        skipped.remove(mangaID)
        LibraryTrackingSkips(defaults: defaults).set(false, mangaID: mangaID, tracker: tracker)
    }

    // MARK: Cache

    /// Keyed by title too, so a restored backup's new IDs never pick up another series' results.
    private func cacheKey(_ tracker: TrackerID, _ mangaID: Int64) -> String {
        let title = series.first { $0.id == mangaID }?.title ?? ""
        return "\(tracker.rawValue):\(mangaID):\(title)"
    }

    /// A cached match, scored again: the series' other names or the scoring may have changed
    /// since it was found.
    private func cachedMatch(_ tracker: TrackerID, _ mangaID: Int64) -> LibraryMatch? {
        guard let cached = cache[cacheKey(tracker, mangaID)],
              let item = series.first(where: { $0.id == mangaID }) else { return nil }
        let alternatives = Array(item.alternatives(excluding: tracker).prefix(LibraryMatchItem.alternativeLimit))
        return LibraryMatch.rank(cached.results.map(\.media), title: item.title, alternatives: alternatives)
    }

    /// Forgets every found match, here and on disk.
    func clearCache() {
        cache = [:]
        states = [:]
        saveCache()
    }

    private func saveCache() {
        unsavedResults = 0
        guard let cacheURL, let data = try? JSONEncoder().encode(cache) else { return }
        try? data.write(to: cacheURL, options: .atomic)
    }
}

extension LibraryTrackingService {
    /// The real trackers: the same search and bind as adding tracking by hand, then local
    /// progress is sent when it's ahead (never lowering the tracker's).
    static func live(_ app: AppModel) -> LibraryTrackingService {
        LibraryTrackingService(
            loggedInTrackers: { app.tracking.loggedInLibraryTrackers },
            library: {
                let library = try await app.database.library()
                let tracks = try await app.database.libraryTracks()
                return library.map { item in
                    var entries: [TrackerID: LibraryTrack] = [:]
                    for track in tracks[item.id] ?? [] {
                        if let tracker = TrackerID(rawValue: track.syncID) {
                            entries[tracker] = track
                        }
                    }
                    return LibraryTrackingSeries(
                        id: item.id,
                        title: item.manga.title,
                        cover: item.manga.thumbnailURL,
                        tracks: entries,
                        altTitles: TitleSimilarity.alternativeTitles(inDescription: item.manga.description)
                    )
                }
            },
            search: { query, tracker in try await app.tracking.search(query, on: tracker) },
            link: { media, mangaID in
                let track = try await app.tracking.bind(media, mangaID: mangaID, app: app)
                let chapters = try await app.database.chapters(mangaID: mangaID)
                let progress = LibraryTrackingRules.localProgress(chapters)
                defer { app.tracking.trackRevision += 1 }
                guard let updated = LibraryTrackingRules.progressAfterLinking(track, localProgress: progress) else {
                    return track
                }
                return try await app.tracking.update(updated, app: app)
            },
            unlink: { mangaID, tracker in
                let tracks = try await app.database.tracks(mangaID: mangaID)
                if let track = tracks.first(where: { $0.syncID == tracker.rawValue }) {
                    try await app.tracking.remove(track, fromTracker: false, app: app)
                    app.tracking.trackRevision += 1
                }
            }
        )
    }
}
