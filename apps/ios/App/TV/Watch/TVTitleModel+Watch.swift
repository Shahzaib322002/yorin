import Foundation
import MangaData
import MediaCore
import MediaRuntime

/// The title page's actions: the title stored for playback, Watch from and Choose another match, Where to watch,
/// the library, Move to Anime and the trailer.
extension TVTitleModel {
    private static func rememberedKey(_ anilistID: Int) -> String {
        "tv_watch_source_\(anilistID)"
    }

    var anilistID: Int? {
        if case let .anilist(id) = item.origin {
            return id
        }
        return anilistExternalID
    }

    var isAnime: Bool {
        item.mode == .anime || playable?.isAnime == true
    }

    // MARK: Prepare

    /// The title with library rows to write progress to; stores a catalog title the first time.
    func prepare(app: TVModel) async throws -> TVPlayable {
        if let playable {
            return playable
        }
        let made: TVPlayable
        if let mediaID {
            made = try await TVPlayback.playable(mediaID: mediaID, app: app)
        } else {
            switch item.origin {
            case let .stremio(type, id):
                guard let meta else { throw TVPlaybackError.noEpisodes }
                busy = "Getting episodes…"
                defer { busy = nil }
                made = try await TVPlayback.store(meta: meta, type: type, id: id, app: app)
            case let .anilist(id):
                made = try await prepareAnime(id: id, app: app)
            case let .library(id):
                made = try await TVPlayback.playable(mediaID: id, app: app)
            case .manga, .mangaSources, .mangaSource, .mangaRepo:
                throw TVPlaybackError.noEpisodes
            }
        }
        adopt(made)
        return made
    }

    private func adopt(_ made: TVPlayable) {
        playable = made
        mediaID = made.media.id
        inLibrary = made.media.favorite
        isMovie = made.isMovie
        let stored = Self.seasons(from: made.records)
        if !stored.isEmpty {
            seasons = stored
            if !stored.contains(where: { $0.number == selectedSeason }) {
                selectedSeason = resumeEpisode?.season ?? stored[0].number
            }
        }
    }

    private func prepareAnime(id: Int, app: TVModel) async throws -> TVPlayable {
        busy = "Finding episodes…"
        defer { busy = nil }
        await app.media.start()
        let sources = app.media.playable(anime: true)
        let remembered = UserDefaults.standard.object(forKey: Self.rememberedKey(id)) as? Int64
        let chosen = watchSourceID ?? remembered.flatMap { saved in sources.first { $0.id == saved }?.id } ?? sources
            .first?.id
        guard let sourceID = chosen else { throw TVPlaybackError.notInstalled("A video source") }
        watchSourceID = sourceID
        let catalog = try await anilistMedia(id: id)
        self.catalog = catalog
        let entry = try await TVPlayback.match(catalog: catalog, sourceID: sourceID, app: app)
        matchNote = "Matched on \(app.media.source(id: sourceID)?.name ?? "the source"): \(entry.title)"
        return try await TVPlayback.store(entry: entry, catalog: catalog, sourceID: sourceID, app: app)
    }

    private func anilistMedia(id: Int) async throws -> CatalogMedia {
        if let catalog {
            return catalog
        }
        #if DEBUG
            if TVSeed.enabled, let index = TVSeed.animeTitles.firstIndex(where: { TVSeed.animeID($0.name) == id }) {
                return TVSeed.catalogMedia(index)
            }
        #endif
        guard let media = try await AniListCatalogClient.shared.media(id: id) else {
            throw TVPlaybackError.noMatch("AniList")
        }
        return media
    }

    // MARK: Watch from

    /// The installed anime sources Watch from lists.
    func watchSources(app: TVModel) -> [TVMedia.Source] {
        app.media.sources.filter { $0.serves(anime: true) && !$0.disabled }
    }

    /// Switches the anime to another source: matched again (or from the remembered mapping), its episodes stored.
    func watchFrom(_ sourceID: Int64, app: TVModel) async {
        guard let anilist = anilistID else {
            notice = "Switching source needs the AniList entry of this title."
            return
        }
        watchSourceID = sourceID
        UserDefaults.standard.set(sourceID, forKey: Self.rememberedKey(anilist))
        playable = nil
        mediaID = nil
        seasons = []
        do {
            _ = try await prepare(app: app)
        } catch {
            notice = TVPlayerModel.text(error)
        }
    }

    /// "Choose another": the source's own search, for the viewer to pick the right entry.
    func searchEntries(_ query: String, app: TVModel) async throws -> [MediaItem] {
        guard let sourceID = watchSourceID, let host = await app.media.host(for: sourceID) else { return [] }
        let catalog = catalog
        return try await TVPlayback.recording(sourceID, app: app) {
            try await TVPlayback.search(host: host, query: query, catalog: catalog)
        }
    }

    func chooseEntry(_ entry: MediaItem, app: TVModel) async {
        guard let sourceID = watchSourceID, let catalog else { return }
        await TVPlayback.choose(catalog: catalog, sourceID: sourceID, url: entry.url, app: app)
        playable = nil
        mediaID = nil
        seasons = []
        busy = "Getting episodes…"
        defer { busy = nil }
        do {
            let made = try await TVPlayback.store(entry: entry, catalog: catalog, sourceID: sourceID, app: app)
            matchNote = "Matched on \(app.media.source(id: sourceID)?.name ?? "the source"): \(entry.title)"
            adopt(made)
        } catch {
            notice = TVPlayerModel.text(error)
        }
    }

    // MARK: Streams

    /// The live stream lookup Where to watch shows for an episode (Play shares it).
    func lookup(for episodeID: Int64?, app: TVModel) async throws -> (StreamLookup, TVPlayable, MediaEpisodeRecord) {
        let playable = try await prepare(app: app)
        guard let record = playable.record(id: episodeID) ?? playable.records.first else {
            throw TVPlaybackError.noEpisodes
        }
        #if DEBUG
            if let state = TVSeed.value("-tvPicker") {
                return (TVFixtures.pickerLookup(state), playable, record)
            }
        #endif
        let lookup = await StreamLookup.shared(key: TVPlayback.lookupKey(playable, episodeURL: record.url)) {
            await TVPlayback.jobs(playable, episodeURL: record.url, category: nil, app: app)
        }
        return (lookup, playable, record)
    }

    func session(
        episodeID: Int64?,
        startOver: Bool = false,
        picked: [MediaStream]? = nil,
        app: TVModel
    ) async throws -> PlaybackSession {
        let playable = try await prepare(app: app)
        return try TVPlayback.session(playable, startID: episodeID, startOver: startOver, picked: picked, app: app)
    }

    // MARK: Library, anime, trailer

    func toggleLibrary(app: TVModel) async {
        do {
            let playable = try await prepare(app: app)
            guard let id = playable.media.id else { return }
            let next = !inLibrary
            try await app.database.setMediaFavorite(mediaID: id, next)
            inLibrary = next
            await app.refreshCounts()
            await app.account.sync(model: app, reason: "library")
        } catch {
            notice = TVPlayerModel.text(error)
        }
    }

    /// "Move to Anime" on a library title saved as TV or a movie that looks like anime.
    var offersMoveToAnime: Bool {
        guard let record = playable?.media ?? nil, record.kind != .anime else { return false }
        return record.genres.contains { $0.localizedCaseInsensitiveContains("anim") }
    }

    func moveToAnime(app: TVModel) async {
        guard var record = playable?.media else { return }
        record.kind = .anime
        if let saved = try? await app.database.save(record) {
            playable?.media = saved
            item.mode = .anime
            await app.refreshCounts()
            await app.account.sync(model: app, reason: "library")
        }
    }
}
