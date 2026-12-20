import Foundation
import MangaData
import MediaCore

/// Writes Stremio items into the media tables, as the tracker import does: `series/tt…` and `movie/tt…` Stremio
/// items (episodes from Cinemeta's video list when progress is imported), `kitsu:` ids as AniList-backed anime
/// through ani.zip's Kitsu mapping, add-ons through the Stremio hub's install path. One bad item never stops the run.
@MainActor
final class StremioImportWorker {
    private let app: AppModel
    private let options: StremioImportRules.Options
    /// Anime whose Kitsu id maps to nothing Yorin can use.
    private(set) var unmapped: [String] = []

    init(app: AppModel, options: StremioImportRules.Options) {
        self.app = app
        self.options = options
    }

    func apply(_ fetched: StremioFetchedItem, into output: inout StremioImporter.Result) async {
        guard let entry = fetched.item.entry else { return }
        // History-only titles (Continue watching) are not in the library: only their progress comes over.
        var inLibrary = false
        if case .library = fetched.item {
            inLibrary = true
        }
        if entry.kind == .anime {
            await applyAnime(entry, inLibrary: inLibrary, into: &output)
        } else {
            await applyTitle(entry, inLibrary: inLibrary, into: &output)
        }
    }

    // MARK: Movies and shows

    private func applyTitle(
        _ entry: StremioImportRules.Entry,
        inLibrary isLibrary: Bool,
        into output: inout StremioImporter.Result
    ) async {
        guard let url = entry.stremioUrl else { return }
        let database = app.database
        let sourceID = MediaRecord.stremioSourceID
        var existing = await (try? database.media(sourceID: sourceID, url: url))
        if existing == nil, let imdb = entry.imdbId {
            existing = await (try? database.media(provider: "imdb", externalID: imdb))?.first
        }
        let wantsProgress = options.progress
            && (entry.watched == true || entry.watchedField != nil || entry.resume != nil)
        let meta = wantsProgress ? await app.media.stremio.meta(type: entry.stremioType, id: entry.imdbId ?? "") : nil
        let videos = meta.map { StremioImportWorker.videos($0) } ?? []
        let watchedIDs = entry.watchedField.flatMap { StremioImportRules.decodeWatched($0, videos: videos) } ?? []
        let local = await localState(existing)
        let imported = StremioImportRules.Imported(
            inLibrary: isLibrary,
            watched: entry.watched,
            watchedVideoIds: Set(watchedIDs),
            resume: entry.resume,
            lastWatched: entry.lastWatched,
            mtime: entry.mtime
        )
        let merge = StremioImportRules.merge(local: local, imported: imported, lastImportMtime: nil, options: options)
        guard merge.action == .added || merge.action == .updated, let target = merge.result else {
            if merge.action == .alreadyThere {
                output.alreadyThere += 1
            }
            return
        }
        do {
            let record = try await ensureRecord(entry, existing: existing, meta: meta)
            guard let mediaID = record.id else { return }
            if target.inLibrary, !record.favorite {
                try await database.setMediaFavorite(mediaID: mediaID, true)
            }
            let counts = try await applyProgress(
                target, to: mediaID, local: local, entry: entry, stremioType: entry.stremioType
            )
            output.episodesWatched += counts.watched
            output.resumePoints += counts.resumed
            if merge.action == .added {
                output.added += isLibrary ? 1 : 0
            } else {
                output.alreadyThere += 1
            }
        } catch {
            // One bad item never stops the import.
        }
    }

    /// The stored title: filled from the meta when there is one, else a bare Stremio item like the tracker import's.
    private func ensureRecord(
        _ entry: StremioImportRules.Entry, existing: MediaRecord?, meta: StremioMeta?
    ) async throws -> MediaRecord {
        let database = app.database
        let kind: MediaKind = entry.stremioType == "movie" ? .movie : .tv
        let url = entry.stremioUrl ?? ""
        if let meta {
            return try await StremioEntryStore.store(
                meta,
                target: MediaTarget(
                    sourceID: MediaRecord.stremioSourceID, url: url, title: entry.title, coverURL: entry.poster,
                    kind: kind
                ),
                database: database
            ).media
        }
        if let existing {
            return existing
        }
        var fresh = MediaRecord(kind: kind, sourceID: MediaRecord.stremioSourceID, url: url, title: entry.title)
        fresh.thumbnailURL = entry.poster
        fresh.year = entry.year
        fresh.initialized = false
        let record = try await database.networkToLocalMedia(fresh)
        if let imdb = entry.imdbId, let id = record.id {
            try? await database.setExternalIDs(mediaID: id, ["imdb": imdb])
        }
        return record
    }

    private func applyProgress(
        _ target: StremioImportRules.Local, to mediaID: Int64, local: StremioImportRules.Local?,
        entry: StremioImportRules.Entry, stremioType: String
    ) async throws -> (watched: Int, resumed: Int) {
        let database = app.database
        let episodes = try await database.episodes(mediaID: mediaID)
        func episodeID(_ videoID: String) -> Int64? {
            let url = StremioRef(type: stremioType, id: videoID).url
            return episodes.first { $0.url == url }?.id
        }
        var newlySeen: [Int64] = []
        for videoID in target.watchedVideoIds.subtracting(local?.watchedVideoIds ?? []) {
            if let id = episodeID(videoID) {
                newlySeen.append(id)
            }
        }
        if target.watched, local?.watched != true, stremioType == "movie", let first = episodes.first?.id {
            newlySeen.append(first)
        }
        if !newlySeen.isEmpty {
            try await database.setSeen(episodeIDs: newlySeen, true)
        }
        var resumed = 0
        if let resume = target.resume, resume != local?.resume, let id = episodeID(resume.videoId),
           !newlySeen.contains(id), episodes.first(where: { $0.id == id })?.seen != true {
            try await database.saveProgress(
                episodeID: id,
                MediaProgress(
                    positionMs: resume.positionMs,
                    durationMs: resume.durationMs ?? 0,
                    watchedMs: 0,
                    markSeen: false
                ),
                at: resume.lastWatched ?? .now
            )
            resumed = 1
        }
        return (newlySeen.count, resumed)
    }

    /// The title as Yorin has it, for the merge rules.
    private func localState(_ record: MediaRecord?) async -> StremioImportRules.Local? {
        guard let record, let mediaID = record.id else { return nil }
        let database = app.database
        let categories = await (try? database.mediaCategoryIDs(mediaID: mediaID)) ?? []
        let episodes = await (try? database.episodes(mediaID: mediaID)) ?? []
        let isMovie = record.kind == .movie
        var seen: Set<String> = []
        for episode in episodes where episode.seen {
            if let ref = StremioRef.parse(episode.url) {
                seen.insert(ref.id)
            }
        }
        let started = episodes.filter { !$0.seen && $0.positionMs > 0 }
        let stamps = await (try? database.lastSeen(episodeIDs: started.compactMap(\.id))) ?? [:]
        let latest = started.max { (stamps[$0.id ?? 0] ?? 0) < (stamps[$1.id ?? 0] ?? 0) }
        return StremioImportRules.Local(
            inLibrary: record.favorite,
            categories: categories.map(String.init),
            watched: isMovie && !seen.isEmpty,
            watchedVideoIds: isMovie ? [] : seen,
            resume: latest.flatMap { episode in
                StremioRef.parse(episode.url).map {
                    StremioImportRules.LocalResume(
                        videoId: $0.id, positionMs: episode.positionMs,
                        durationMs: episode.durationMs > 0 ? episode.durationMs : nil,
                        lastWatched: episode.id.flatMap { stamps[$0] }
                    )
                }
            }
        )
    }

    /// A Cinemeta video list as the watched bitfield's rules read it.
    nonisolated static func videos(_ meta: StremioMeta) -> [StremioImportRules.Video] {
        meta.videos.map {
            StremioImportRules.Video(
                id: $0.id, season: $0.season, episode: $0.episode,
                released: $0.releasedMs.map { Self.iso($0) }
            )
        }
    }

    private nonisolated static func iso(_ millis: Int64) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: Date(timeIntervalSince1970: Double(millis) / 1000))
    }

    // MARK: Anime

    private func applyAnime(
        _ entry: StremioImportRules.Entry,
        inLibrary: Bool,
        into output: inout StremioImporter.Result
    ) async {
        guard options.library, inLibrary, let kitsu = entry.kitsuId else { return }
        let database = app.database
        let found = await findAnime(kitsu: kitsu)
        var local: StremioImportRules.Local?
        if let mediaID = found.mediaID, let record = await (try? database.media(id: mediaID)) {
            local = StremioImportRules.Local(
                inLibrary: record.favorite, categories: [], watched: false, watchedVideoIds: [], resume: nil
            )
        }
        let imported = StremioImportRules.Imported(
            inLibrary: true, watched: nil, watchedVideoIds: [], resume: nil, lastWatched: nil, mtime: entry.mtime
        )
        let merge = StremioImportRules.merge(local: local, imported: imported, lastImportMtime: nil, options: options)
        switch merge.action {
        case .alreadyThere, .updated:
            output.alreadyThere += 1
            if let mediaID = found.mediaID, local?.inLibrary == false {
                try? await database.setMediaFavorite(mediaID: mediaID, true)
            }
        case .added:
            if let anilist = found.anilist, await (try? createAnime(entry, kitsu: kitsu, anilist: anilist)) != nil {
                output.added += 1
            } else {
                unmapped.append(entry.title)
            }
        default:
            break
        }
    }

    /// The anime already in the library for a Kitsu id (directly, or through its AniList id from ani.zip's mapping),
    /// and the AniList id when there is one.
    private func findAnime(kitsu: Int64) async -> (mediaID: Int64?, anilist: Int64?) {
        let database = app.database
        if let id = await (try? database.media(provider: "kitsu", externalID: String(kitsu)))?.first?.id {
            return (id, nil)
        }
        let mapped = await AniZipClient.shared.mappings(for: ["kitsu": String(kitsu)])?.ids["anilist"]
        guard let anilist = mapped.flatMap({ Int64($0) }) else { return (nil, nil) }
        let existing = await (try? database.media(provider: "anilist", externalID: String(anilist)))?.first?.id
        return (existing, anilist)
    }

    /// An AniList-backed anime, as the tracker import makes them, in the library with no category.
    private func createAnime(_ entry: StremioImportRules.Entry, kitsu: Int64, anilist: Int64) async throws {
        let database = app.database
        var record = MediaRecord(
            kind: .anime, sourceID: MediaRecord.anilistSourceID, url: AniListTitle.url(anilist), title: entry.title
        )
        record.thumbnailURL = entry.poster
        record.year = entry.year
        record.initialized = false
        let stored = try await database.networkToLocalMedia(record)
        guard let id = stored.id else { throw StremioAccountError.api("No id") }
        try await database.setExternalIDs(mediaID: id, ["anilist": String(anilist), "kitsu": String(kitsu)])
        if !stored.favorite {
            try await database.setMediaFavorite(mediaID: id, true)
        }
    }

    // MARK: Add-ons

    /// Installs the plan's add-ons like pasted manifest links (configured URLs go to the secret store); returns how
    /// many went in.
    func install(_ plan: StremioImportRules.AddonPlan, from collection: StremioRawJSON) async -> Int {
        let list = (collection.value as? [String: Any])?["addons"] as? [[String: Any]] ?? []
        var added = 0
        for addon in plan.add {
            guard let raw = list.first(where: { $0["transportUrl"] as? String == addon.url })?["manifest"],
                  JSONSerialization.isValidJSONObject(raw),
                  let data = try? JSONSerialization.data(withJSONObject: raw),
                  let manifest = StremioManifest.parse(data) else { continue }
            do {
                try await app.media.stremio.install(StremioAddonPreview(url: addon.url, manifest: manifest))
                added += 1
            } catch {
                continue
            }
        }
        return added
    }
}
