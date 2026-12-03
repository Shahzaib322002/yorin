import Foundation
import MangaCore
import MangaData
import Observation
import os

/// Suggestions for the whole app: the list both ways, the badge, sending and answering.
/// Needs a player in the Arena (`FriendsStore`).
@MainActor
@Observable
final class SuggestionsStore {
    static let shared = SuggestionsStore(service: SuggestionsStore.liveService(), friends: .shared)

    private(set) var all: [Suggestion] = []
    private(set) var loaded = false
    private(set) var loading = false
    /// A short message the screens show as a toast.
    var toast: String?
    var errorMessage: String?

    @ObservationIgnored let service: (any SuggestionsService)?
    @ObservationIgnored private let friends: FriendsStore
    @ObservationIgnored private var lastLoad = Date.distantPast
    @ObservationIgnored private var loadedFor: String?
    @ObservationIgnored private let now: () -> Date
    private static let logger = Logger(subsystem: "Tachiyomi", category: "suggestions")

    init(service: (any SuggestionsService)?, friends: FriendsStore, now: @escaping () -> Date = { Date() }) {
        self.service = service
        self.friends = friends
        self.now = now
    }

    /// The Arena's client, or in DEBUG demo mode made-up suggestions.
    static func liveService() -> (any SuggestionsService)? {
        #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-friends-demo") {
                return DemoSuggestionsService()
            }
        #endif
        return FriendsStore.shared.service as? any SuggestionsService
    }

    /// Signed in to the Arena: the only time suggesting makes sense.
    var isAvailable: Bool {
        service != nil && friends.isPlaying
    }

    var me: String? {
        friends.profile?.id
    }

    var forMe: [Suggestion] {
        me.map { SuggestionRules.forMe(all, me: $0) } ?? []
    }

    var sent: [Suggestion] {
        me.map { SuggestionRules.sent(all, me: $0) } ?? []
    }

    var badge: Int {
        me.map { SuggestionRules.badge(all, me: $0) } ?? 0
    }

    /// A player's suggestions that their friends added.
    func accepted(by player: String) -> Int {
        SuggestionRules.accepted(all, by: player)
    }

    /// The other Arena players, for the friend picker.
    var friendsToSuggest: [ArenaPlayer] {
        guard let arena = friends.arena else { return [] }
        return arena.players.values.filter { $0.id != arena.me }.sorted {
            $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }

    func name(of id: String) -> String {
        if id == me {
            return "You"
        }
        return friends.arena?.player(id)?.name ?? "Unknown player"
    }

    // MARK: Loading

    /// Loads both lists (at most once a minute unless forced) and marks pending suggestions to
    /// me as added when the manga is already in the library.
    func load(app: AppModel, force: Bool = false) async {
        guard let service, isAvailable, let me, !loading else { return }
        if loadedFor != me {
            all = []
            loaded = false
        }
        guard force || !loaded || now().timeIntervalSince(lastLoad) > 60 else { return }
        loading = true
        defer { loading = false }
        do {
            var fetched = try await service.suggestions()
            let library = await libraryKeys(for: fetched, me: me, app: app)
            let titles = await libraryTitles(app: app)
            let added = SuggestionRules.alreadyAdded(fetched, me: me, libraryTitles: titles) {
                library.contains(Self.key($0, $1))
            }
            if !added.isEmpty {
                try await service.markSuggestionsAdded(ids: added)
                fetched = SuggestionRules.answering(fetched, ids: Set(added), status: .added, at: now())
            }
            all = fetched
            loaded = true
            loadedFor = me
            lastLoad = now()
            errorMessage = nil
        } catch {
            Self.logger.error("Suggestions load failed: \(error.localizedDescription, privacy: .public)")
            errorMessage = error.localizedDescription
        }
    }

    private static func key(_ source: Int64, _ url: String) -> String {
        "\(source)|\(url)"
    }

    /// Which of the pending suggestions to me are favourites here.
    private func libraryKeys(for suggestions: [Suggestion], me: String, app: AppModel) async -> Set<String> {
        var keys = Set<String>()
        for suggestion in suggestions where suggestion.toUser == me && suggestion.status == .pending {
            guard let source = suggestion.source,
                  let manga = try? await app.database.manga(url: suggestion.mangaURL, source: source),
                  manga.favorite else { continue }
            keys.insert(Self.key(source, suggestion.mangaURL))
        }
        return keys
    }

    /// The library's titles as `SuggestionRules.titleKey`s (a suggestion added from another source).
    private func libraryTitles(app: AppModel) async -> Set<String> {
        let library = await (try? app.database.library()) ?? []
        return Set(library.map { SuggestionRules.titleKey($0.manga.title) })
    }

    // MARK: Sending

    /// Sends the manga to the chosen friends; shows a toast either way.
    func send(_ draft: SuggestionDraft, to friendIDs: [String], note: String) async -> Bool {
        guard let service, let me else { return false }
        var draft = draft
        if let covers = service as? any CoverUploadService, let local = draft.localCoverURL {
            let candidate = CoverCandidate(key: draft.seriesKey, localURL: local, referer: draft.referer)
            let published = await CoverPublisher.shared.publish([candidate], service: covers)
            draft.coverURL = published[draft.seriesKey] ?? draft.coverURL
        }
        let rows = draft.rows(from: me, to: friendIDs, note: note)
        guard !rows.isEmpty else { return false }
        do {
            let saved = try await service.sendSuggestions(rows)
            let ids = Set(saved.map(\.id))
            all = saved + all.filter { !ids.contains($0.id) }
            toast = SuggestionRules.sentMessage(names: rows.map { name(of: $0.toUser) })
            Haptics.play(.success)
            return true
        } catch {
            toast = "Couldn't suggest: \(error.localizedDescription)"
            Haptics.play(.failure)
            return false
        }
    }

    // MARK: Answering

    func answer(_ suggestion: Suggestion, _ status: SuggestionStatus) async {
        guard let service else { return }
        do {
            try await service.answerSuggestion(id: suggestion.id, status: status)
            all = SuggestionRules.answering(all, ids: [suggestion.id], status: status, at: now())
            Haptics.play(status.accepted ? .success : .toggle)
        } catch {
            toast = error.localizedDescription
        }
    }

    func withdraw(_ suggestion: Suggestion) async {
        guard let service else { return }
        do {
            try await service.withdrawSuggestion(id: suggestion.id)
            all.removeAll { $0.id == suggestion.id }
            toast = "Suggestion withdrawn"
        } catch {
            toast = error.localizedDescription
        }
    }

    /// Opens the suggested manga: its details when the source is installed here (source ids are
    /// the same as on Mihon), otherwise a global search for the title.
    func open(_ suggestion: Suggestion, app: AppModel, navigate: NavigateAction) async {
        if let manga = await localManga(suggestion, app: app), let id = manga.id {
            navigate(.manga(id: id))
        } else {
            navigate(.globalSearch(query: suggestion.title))
        }
    }

    /// Adds the manga to the library (default category, as browsing does) and answers "added";
    /// without the source, searches for it instead.
    func addToLibrary(_ suggestion: Suggestion, app: AppModel, navigate: NavigateAction) async {
        guard let manga = await localManga(suggestion, app: app), let id = manga.id else {
            navigate(.globalSearch(query: suggestion.title))
            return
        }
        if !manga.favorite {
            do {
                try await app.database.setFavorite(mangaID: id, true)
            } catch {
                toast = error.localizedDescription
                return
            }
        }
        await answer(suggestion, .added)
        toast = "Added \(suggestion.title) to the library"
    }

    /// The manga in this app's database, inserted the way browsing does; nil without the source.
    private func localManga(_ suggestion: Suggestion, app: AppModel) async -> MangaRecord? {
        guard let source = suggestion.source, source != LocalSource.sourceID, app.catalog(id: source) != nil else {
            return nil
        }
        let manga = SManga(
            url: suggestion.mangaURL,
            title: suggestion.title,
            genre: suggestion.genres.isEmpty ? nil : suggestion.genres.joined(separator: ", "),
            thumbnailURL: suggestion.coverURL
        )
        return try? await app.database.networkToLocalManga(manga, source: source)
    }
}

#if DEBUG
    /// Made-up suggestions for `-friends-demo`.
    actor DemoSuggestionsService: SuggestionsService {
        private var rows: [Suggestion]

        init() {
            let now = Date()
            rows = [
                Suggestion(
                    id: "s1", fromUser: "milo", toUser: "me", sourceID: "2499283573021220255",
                    sourceName: "MangaDex", mangaURL: "/manga/vagabond", title: "Vagabond",
                    genres: ["Action", "Historical"], note: "Best art you'll ever see",
                    createdAt: now.addingTimeInterval(-7200)
                ),
                Suggestion(
                    id: "s2", fromUser: "me", toUser: "milo", sourceID: "2499283573021220255",
                    sourceName: "MangaDex", mangaURL: "/manga/frieren", title: "Frieren",
                    genres: ["Fantasy"], status: .added, createdAt: now.addingTimeInterval(-86400 * 3),
                    respondedAt: now.addingTimeInterval(-86400)
                ),
                Suggestion(
                    id: "s3", fromUser: "milo", toUser: "me", sourceID: "1", mangaURL: "/manga/berserk",
                    title: "Berserk", status: .dismissed, createdAt: now.addingTimeInterval(-86400 * 5),
                    respondedAt: now.addingTimeInterval(-86400 * 4)
                ),
            ]
        }

        func suggestions() -> [Suggestion] {
            rows
        }

        func sendSuggestions(_ upload: [SuggestionUpload]) -> [Suggestion] {
            let made = upload.map { row in
                Suggestion(
                    id: UUID().uuidString, fromUser: row.fromUser, toUser: row.toUser, sourceID: row.sourceID,
                    sourceName: row.sourceName, mangaURL: row.mangaURL, title: row.title, coverURL: row.coverURL,
                    genres: row.genres, note: row.note, createdAt: Date()
                )
            }
            rows.insert(contentsOf: made, at: 0)
            return made
        }

        func answerSuggestion(id: String, status: SuggestionStatus) {
            rows = SuggestionRules.answering(rows, ids: [id], status: status, at: Date())
        }

        func markSuggestionsAdded(ids: [String]) {
            rows = SuggestionRules.answering(rows, ids: Set(ids), status: .added, at: Date())
        }

        func withdrawSuggestion(id: String) {
            rows.removeAll { $0.id == id }
        }
    }
#endif
