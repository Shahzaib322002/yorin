import Foundation
import MangaCore
import MangaData
import MediaCore
import Observation

/// Settings › Library › "Import from trackers": loads every signed-in tracker's lists (AniList and MyAnimeList manga
/// and anime, Trakt and Simkl movies and shows), shows a preview, then adds what's missing to the library: manga from
/// the first source (pinned first) with a good title match, anime as AniList-backed titles, movies and shows as
/// Stremio items, each in its status category and linked to the tracker. Nothing already there is removed or moved.
@MainActor
@Observable
final class TrackerImporter {
    static let shared = TrackerImporter()

    enum Phase: Equatable {
        case idle
        case loading
        case preview
        case importing(done: Int, total: Int)
        case finished
    }

    enum Payload {
        case manga(TrackRecord)
        case anime(RemoteAnimeEntry)
        case tv(TVListImporter.Item)
    }

    struct Item: Identifiable {
        let entry: TrackerImport.Entry
        let payload: Payload

        var id: String {
            entry.id
        }
    }

    struct Outcome: Identifiable, Hashable {
        let title: String
        let kind: TrackerImport.Kind
        let id = UUID()
    }

    /// The trackers that have lists to import.
    static let trackers: [TrackerID] = [.aniList, .myAnimeList, .trakt, .simkl]
    /// At most this many sources are searched for one manga.
    static let sourceLimit = 10

    private(set) var phase: Phase = .idle
    private(set) var items: [Item] = []
    /// The status lists chosen per kind.
    var chosen: [TrackerImport.Kind: Set<TrackerImport.Status>] = [:]
    private(set) var current = ""
    private(set) var added: [Outcome] = []
    private(set) var linked: [Outcome] = []
    private(set) var notFound: [Outcome] = []
    private(set) var alreadyThere = 0
    private(set) var errors: [String] = []
    @ObservationIgnored private var task: Task<Void, Never>?

    var isRunning: Bool {
        if case .importing = phase {
            return true
        }
        return phase == .loading
    }

    var counts: [TrackerImport.Kind: [TrackerImport.Status: Int]] {
        TrackerImport.counts(TrackerImport.deduplicated(items.map(\.entry)))
    }

    /// The entries the current choice imports, one per title.
    var selection: [Item] {
        let byID = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let picked = items.map(\.entry).filter { chosen[$0.kind]?.contains($0.status) == true }
        return TrackerImport.deduplicated(picked).compactMap { byID[$0.id] }
    }

    func reset() {
        task?.cancel()
        phase = .idle
        items = []
        errors = []
    }

    func cancel() {
        task?.cancel()
        task = nil
        phase = items.isEmpty ? .idle : .finished
    }

    // MARK: Loading

    func load(app: AppModel) {
        task?.cancel()
        phase = .loading
        items = []
        errors = []
        task = Task {
            var loaded: [Item] = []
            for tracker in Self.trackers where app.tracking.isLoggedIn(tracker) {
                guard !Task.isCancelled else { return }
                current = tracker.name
                await loaded += lists(tracker, app: app)
            }
            items = loaded
            chosen = Dictionary(uniqueKeysWithValues: TrackerImport.Kind.allCases.map {
                ($0, Set(TrackerImport.Status.allCases.filter { $0 != .dropped }))
            })
            phase = loaded.isEmpty ? .idle : .preview
            if loaded.isEmpty, errors.isEmpty {
                errors.append("Your tracker lists are empty.")
            }
        }
    }

    private func lists(_ tracker: TrackerID, app: AppModel) async -> [Item] {
        var result: [Item] = []
        func attempt(_ what: String, _ load: () async throws -> [Item]) async {
            do {
                result += try await load()
            } catch {
                errors.append("\(tracker.name) \(what): \(error.localizedDescription)")
            }
        }
        switch tracker {
        case .aniList, .myAnimeList:
            await attempt("manga") {
                let manga = if tracker == .aniList {
                    try await app.tracking.aniListCall { api in
                        guard let userID = app.tracking.aniListUserID else { throw TrackerError.notLoggedIn }
                        return try await api.mangaList(userID: userID)
                    }
                } else {
                    try await app.tracking.myAnimeList { try await $0.mangaList() }
                }
                return manga.map { Item(entry: $0.entry, payload: .manga($0.track)) }
            }
            await attempt("anime") {
                try await app.mediaTracking.service.list(tracker).map { remote in
                    Item(entry: TrackerImport.Entry(
                        tracker: tracker.rawValue, kind: .anime, remoteID: remote.remoteID, title: remote.title,
                        altTitles: remote.altTitles, status: Self.status(remote.status), progress: remote.progress,
                        year: remote.year
                    ), payload: .anime(remote))
                }
            }
        default:
            await attempt("list") {
                try await TVListImporter.items(tracker, tv: app.tvTracking).found.map { item in
                    Item(entry: TrackerImport.Entry(
                        tracker: tracker.rawValue, kind: item.kind == .movie ? .movie : .show,
                        remoteID: item.remoteID, title: item.title, status: Self.status(item.status)
                    ), payload: .tv(item))
                }
            }
        }
        return result
    }

    nonisolated static func status(_ status: AnimeStatus) -> TrackerImport.Status {
        switch status {
        case .watching, .rewatching: .current
        case .planToWatch: .planning
        case .completed: .completed
        case .onHold: .paused
        case .dropped: .dropped
        }
    }

    // MARK: Importing

    func start(app: AppModel, preferences: AppPreferences) {
        let selection = selection
        guard !selection.isEmpty else { return }
        task?.cancel()
        added = []
        linked = []
        notFound = []
        alreadyThere = 0
        errors = []
        phase = .importing(done: 0, total: selection.count)
        task = Task { await run(selection, app: app, preferences: preferences) }
    }

    private func run(_ selection: [Item], app: AppModel, preferences: AppPreferences) async {
        let context = await MangaContext.load(app: app, preferences: preferences)
        var pull: [Int64] = []
        for (index, item) in selection.enumerated() {
            guard !Task.isCancelled else { break }
            phase = .importing(done: index, total: selection.count)
            current = item.entry.title
            let outcome = Outcome(title: item.entry.title, kind: item.entry.kind)
            let result: Result
            switch item.payload {
            case let .manga(track):
                result = await importManga(item.entry, track: track, context: context, app: app)
            case let .anime(remote):
                result = await importAnime(item.entry, remote: remote, app: app)
            case let .tv(tvItem):
                (result, pull) = await importTV(item.entry, item: tvItem, app: app, pull: pull)
            }
            switch result {
            case .added: added.append(outcome)
            case .linked: linked.append(outcome)
            case .alreadyThere: alreadyThere += 1
            case .notFound: notFound.append(outcome)
            }
        }
        phase = .finished
        app.tracking.trackRevision += 1
        MediaModeStore.shared.libraryChanged()
        for mediaID in pull {
            await app.mediaTracking.pull(mediaID: mediaID, interactive: false, force: true)
        }
    }

    private enum Result {
        case added, linked, alreadyThere, notFound
    }

    /// The library and sources, read once per run.
    private struct MangaContext {
        var library: [LibraryManga]
        var altTitles: [Int64: [String]]
        /// "tracker-remoteID" → manga id.
        var tracked: [String: Int64]
        var trackers: [Int64: Set<Int>]
        var sources: [Int64]

        @MainActor static func load(app: AppModel, preferences: AppPreferences) async -> MangaContext {
            let library = await (try? app.database.library()) ?? []
            var tracked: [String: Int64] = [:]
            var trackers: [Int64: Set<Int>] = [:]
            for item in library {
                for track in await (try? app.database.tracks(mangaID: item.id)) ?? [] {
                    tracked["\(track.syncID)-\(track.mediaID)"] = item.id
                    trackers[item.id, default: []].insert(track.syncID)
                }
            }
            let sources = GlobalSearchModel.searchableSources(
                app.sources.map(SourceItem.init),
                pinned: preferences.pinnedSources,
                hidden: preferences.hiddenSources,
                languages: preferences.enabledLanguages,
                onlyPinned: preferences.onlySearchPinned
            ).filter { $0.runtime != nil }.map(\.id)
            return MangaContext(
                library: library,
                altTitles: Dictionary(uniqueKeysWithValues: library.map {
                    ($0.id, TitleSimilarity.alternativeTitles(inDescription: $0.manga.description))
                }),
                tracked: tracked,
                trackers: trackers,
                sources: sources
            )
        }
    }

    private func importManga(
        _ entry: TrackerImport.Entry, track: TrackRecord, context: MangaContext, app: AppModel
    ) async -> Result {
        if context.tracked["\(track.syncID)-\(track.mediaID)"] != nil {
            return .alreadyThere
        }
        if let existing = context.library.first(where: {
            TrackerImport.matchesLibraryTitle(entry, title: $0.manga.title, altTitles: context.altTitles[$0.id] ?? [])
        }) {
            guard context.trackers[existing.id]?.contains(track.syncID) != true else { return .alreadyThere }
            return await link(track, mangaID: existing.id, progress: entry.progress, app: app) ? .linked : .notFound
        }
        guard let (sourceID, manga) = await findManga(entry, sources: context.sources, app: app) else {
            return .notFound
        }
        do {
            var record = try await app.database.networkToLocalManga(manga, source: sourceID)
            guard let mangaID = record.id else { return .notFound }
            if record.favorite {
                if (try? await app.database.tracks(mangaID: mangaID))?.contains(where: { $0.syncID == track.syncID })
                    == true {
                    return .alreadyThere
                }
                return await link(track, mangaID: mangaID, progress: entry.progress, app: app) ? .linked : .notFound
            }
            let category = try await mangaCategory(entry.status.category(for: .manga), app: app)
            try await app.database.setFavorite(mangaID: mangaID, true, categories: [category])
            var saved = track
            saved.mangaID = mangaID
            _ = try await app.database.saveTrack(saved)
            if let source = app.catalog(id: sourceID),
               let update = try? await source.mangaUpdate(
                   record.sManga, chapters: [], fetchDetails: !record.initialized, fetchChapters: true
               ) {
                if !record.initialized, let details = try? await app.database.updateDetails(
                    mangaID: mangaID, from: update.manga
                ) {
                    record = details
                }
                if !update.chapters.isEmpty {
                    _ = try? await app.database.syncChapters(update.chapters, manga: record)
                }
            }
            await markProgress(mangaID: mangaID, progress: entry.progress, app: app)
            return .added
        } catch {
            return .notFound
        }
    }

    /// Links a library series to its tracker entry and marks read what the tracker has read.
    private func link(_ track: TrackRecord, mangaID: Int64, progress: Int, app: AppModel) async -> Bool {
        var saved = track
        saved.mangaID = mangaID
        guard (try? await app.database.saveTrack(saved)) != nil else { return false }
        await markProgress(mangaID: mangaID, progress: progress, app: app)
        return true
    }

    private func markProgress(mangaID: Int64, progress: Int, app: AppModel) async {
        let chapters = await (try? app.database.chapters(mangaID: mangaID)) ?? []
        let ids = TrackerImport.chaptersToMarkRead(
            chapters.compactMap { chapter in chapter.id.map { ($0, chapter.chapterNumber, chapter.read) } },
            progress: progress
        )
        if !ids.isEmpty {
            try? await app.database.setRead(chapterIDs: ids, true)
        }
    }

    /// The first source, in order, whose search has a good match: its best result.
    private func findManga(
        _ entry: TrackerImport.Entry, sources: [Int64], app: AppModel
    ) async -> (Int64, SManga)? {
        for (index, sourceID) in sources.prefix(Self.sourceLimit).enumerated() {
            guard !Task.isCancelled, let source = app.catalog(id: sourceID) else { continue }
            guard let page = try? await source.search(page: 1, query: entry.title, filters: []) else { continue }
            let mangas = Array(page.mangas.prefix(20))
            let candidates = mangas.enumerated().map { offset, manga in
                TrackerImport.Candidate(
                    sourceIndex: index, title: manga.title,
                    altTitles: TitleSimilarity.alternativeTitles(inDescription: manga.description),
                    key: String(offset)
                )
            }
            if let best = TrackerImport.bestMatch(for: entry, among: candidates), let offset = Int(best.key) {
                return (sourceID, mangas[offset])
            }
        }
        return nil
    }

    private func mangaCategory(_ name: String, app: AppModel) async throws -> Int64 {
        if let id = try await app.database.categories().first(where: { $0.name == name })?.id {
            return id
        }
        guard let id = try await app.database.createCategory(named: name).id else {
            throw TrackerError.api("Couldn't create the \(name) category.")
        }
        return id
    }

    private func importAnime(_ entry: TrackerImport.Entry, remote: RemoteAnimeEntry, app: AppModel) async -> Result {
        let database = app.database
        let service = AnimeImportService.live(app: app)
        if let mediaID = await service.existing(remote) {
            return await linkAnime(remote, mediaID: mediaID, app: app)
        }
        var anilistID: Int64? = remote.tracker == .aniList ? remote.remoteID : nil
        if anilistID == nil {
            let mal = Int(remote.malID ?? remote.remoteID)
            let found = await (try? AniListCatalogClient.shared.search(remote.title, adult: true)) ?? []
            anilistID = found.first(where: { $0.idMal == mal }).map { Int64($0.id) }
        }
        guard let anilistID else { return .notFound }
        do {
            var record = MediaRecord(
                kind: .anime, sourceID: MediaRecord.anilistSourceID, url: AniListTitle.url(anilistID),
                title: remote.title
            )
            record.thumbnailURL = remote.cover
            record.initialized = false
            let stored = try await database.networkToLocalMedia(record)
            guard let mediaID = stored.id else { return .notFound }
            var ids = AnimeImportLogic.externalIDs(remote)
            ids["anilist"] = String(anilistID)
            try await database.setExternalIDs(mediaID: mediaID, ids)
            if stored.favorite {
                return await linkAnime(remote, mediaID: mediaID, app: app)
            }
            let category = try await AnimeImportService.categoryID(for: remote.status.libraryCategory, database: database)
            try await database.setMediaFavorite(mediaID: mediaID, true, categories: [category])
            try await saveAnimeTrack(remote, mediaID: mediaID, app: app)
            return .added
        } catch {
            return .notFound
        }
    }

    /// Links an anime already in the library, leaving its category alone.
    private func linkAnime(_ remote: RemoteAnimeEntry, mediaID: Int64, app: AppModel) async -> Result {
        let tracks = await (try? app.database.mediaTracks(mediaID: mediaID)) ?? []
        guard !tracks.contains(where: { $0.trackerID == remote.tracker.rawValue }) else { return .alreadyThere }
        if await (try? app.database.media(id: mediaID))?.favorite != true {
            let category = try? await AnimeImportService.categoryID(
                for: remote.status.libraryCategory, database: app.database
            )
            try? await app.database.setMediaFavorite(mediaID: mediaID, true, categories: category.map { [$0] } ?? [])
        }
        return (try? await saveAnimeTrack(remote, mediaID: mediaID, app: app)) != nil ? .linked : .notFound
    }

    private func saveAnimeTrack(_ remote: RemoteAnimeEntry, mediaID: Int64, app: AppModel) async throws {
        _ = try await app.database.saveMediaTrack(remote.record(mediaID: mediaID))
        app.mediaTracking.store.update(mediaID: mediaID, trackerID: remote.tracker.rawValue) {
            $0.remoteUpdatedAt = remote.updatedAt
            $0.lastSyncedAt = .now
            $0.airing = remote.airing
        }
        app.mediaTracking.bump()
    }

    private func importTV(
        _ entry: TrackerImport.Entry, item: TVListImporter.Item, app: AppModel, pull: [Int64]
    ) async -> (Result, [Int64]) {
        var wasTracked = false
        if let prior = await (try? app.database.media(provider: "imdb", externalID: item.imdbID))?.first(where: {
            $0.favorite
        }), let id = prior.id {
            wasTracked = await ((try? app.database.mediaTracks(mediaID: id)) ?? [])
                .contains { $0.trackerID == item.tracker.rawValue }
        }
        guard let result = await TVListImporter.add(item, app: app) else { return (.notFound, pull) }
        if result.existed {
            return (wasTracked ? .alreadyThere : .linked, wasTracked ? pull : pull + [result.mediaID])
        }
        if let category = try? await AnimeImportService.categoryID(
            for: item.status.libraryCategory, database: app.database
        ) {
            try? await app.database.setMediaCategories(mediaID: result.mediaID, [category])
        }
        return (.added, pull + [result.mediaID])
    }
}
