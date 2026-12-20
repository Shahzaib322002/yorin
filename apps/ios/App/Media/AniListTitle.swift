import Foundation
import MangaCore
import MangaData
import MediaCore
import MediaRuntime

extension MediaRecord {
    /// Anime opened from AniList's catalog: `md5("anilist/anime/1")`, the same id as on Android.
    static let anilistSourceID = SourceID.generate(name: "anilist", lang: "anime", versionId: 1)
}

/// An anime backed by AniList (url `anime/<id>`, also its path on anilist.co): AniList's metadata, episodes from its
/// episode count or airing schedule (titles and stills from ani.zip), and the streams of every installed anime
/// source that strictly matches the title. The Stremio add-ons on for anime come in through the session's fallback
/// and the source picker, which know the AniList id from the stored entry.
enum AniListTitle {
    static let name = "AniList"
    static let baseURL = "https://anilist.co"

    static func url(_ id: Int64) -> String {
        "anime/\(id)"
    }

    static func episodeURL(_ id: Int, _ number: Int) -> String {
        "anime/\(id)/\(number)"
    }

    static func id(of url: String) -> Int? {
        let parts = url.split(separator: "/")
        guard parts.count >= 2, parts[0] == "anime" else { return nil }
        return Int(parts[1])
    }

    static func episode(of url: String) -> (id: Int, number: Int)? {
        let parts = url.split(separator: "/")
        guard parts.count == 3, parts[0] == "anime", let id = Int(parts[1]), let number = Int(parts[2]) else {
            return nil
        }
        return (id, number)
    }

    static func target(_ media: CatalogMedia, english: Bool) -> MediaTarget {
        MediaTarget(
            sourceID: MediaRecord.anilistSourceID,
            url: url(Int64(media.id)),
            title: displayTitle(media, english: english),
            coverURL: media.cover
        )
    }

    /// The one way any list opens an AniList title: the AniList-backed detail, which finds the title on every
    /// installed source itself. Search, Discover rows, See all, the schedule and recommendations all use this.
    static func route(_ media: CatalogMedia, english: Bool) -> Route {
        .mediaDetail(target(media, english: english))
    }

    /// AniList's English title when the English titles setting is on.
    static func displayTitle(_ media: CatalogMedia, english: Bool) -> String {
        if english, let title = media.english, !title.isEmpty {
            return title
        }
        return media.title
    }

    /// Aired episodes: up to the next one airing, else AniList's count, else ani.zip's; 1 for a released movie.
    static func episodeCount(_ media: CatalogMedia, aniZipCount: Int?) -> Int {
        let count: Int = if media.status == "NOT_YET_RELEASED" {
            0
        } else if let next = media.nextEpisode {
            next - 1
        } else {
            media.episodes ?? aniZipCount ?? 0
        }
        return count == 0 && media.format == "MOVIE" && media.status == "FINISHED" ? 1 : max(0, count)
    }

    /// The detail the page stores, episodes included.
    static func detail(_ media: CatalogMedia, extras: [Int: EpisodeExtra], english: Bool) -> MediaDetail {
        let count = episodeCount(media, aniZipCount: extras.keys.max())
        let episodes: [JSONValue] = (0 ..< count).map { index -> JSONValue in
            let number = index + 1
            var episode: [String: JSONValue] = [
                "url": .string(episodeURL(media.id, number)),
                "number": .number(Double(number)),
            ]
            if let title = extras[number]?.title {
                episode["title"] = .string(title)
            }
            if let image = extras[number]?.image {
                episode["thumbnail"] = .string(image)
            }
            return .object(episode)
        }
        var json: [String: JSONValue] = [
            "id": .string(String(media.id)),
            "url": .string(url(Int64(media.id))),
            "title": .string(displayTitle(media, english: english)),
            "genres": .array(media.genres.map(JSONValue.string)),
            "anilistId": .number(Double(media.id)),
            "episodes": .array(episodes),
        ]
        json["cover"] = media.cover.map(JSONValue.string)
        json["englishTitle"] = media.english.map(JSONValue.string)
        json["type"] = media.format.map { .string($0 == "MOVIE" ? "movie" : $0.lowercased()) }
        json["year"] = (media.year ?? media.seasonYear).map { .string(String($0)) }
        json["description"] = media.description.map(JSONValue.string)
        json["status"] = media.status.map(JSONValue.string)
        json["malId"] = media.idMal.map { .number(Double($0)) }
        json["banner"] = media.banner.map(JSONValue.string)
        return MediaDetail(json: .object(json))
    }

    /// The source's episode for the entry's `number`: the same number, else (a source counting on from the previous
    /// seasons) the `number`th when its list starts past 1.
    static func sourceEpisode(_ episodes: [MediaEpisode], number: Int) -> MediaEpisode? {
        if let same = episodes.first(where: { $0.number == Double(number) }) {
            return same
        }
        let ordered = episodes.filter { $0.number >= 1 && $0.number.rounded() == $0.number }
            .sorted { $0.number < $1.number }
        guard let first = ordered.first, first.number > 1, number >= 1, number <= ordered.count else { return nil }
        return ordered[number - 1]
    }

    /// "TestMedia · HD-1".
    static func streamLabel(_ source: String, _ label: String?) -> String {
        guard let label, !label.isEmpty, label.caseInsensitiveCompare(source) != .orderedSame else { return source }
        return "\(source) · \(label)"
    }

    /// "Watching from: Stremio add-ons" on this title: its streams come from the add-ons only.
    static func addonsOnly(anilistID: Int) -> Bool {
        UserDefaults.standard.bool(forKey: addonsOnlyKey(url(Int64(anilistID))))
    }

    static func addonsOnlyKey(_ url: String) -> String {
        "media.addonsOnly.\(url)"
    }
}

/// The streams of an AniList-backed title: every anime source that strictly matches it (searched once per title per
/// launch), the source's episode with the same number, each stream labelled with its source.
@MainActor
enum AniListStreams {
    private static var matches: [Int: [CatalogMatch]] = [:]
    private static var episodes: [String: [MediaEpisode]] = [:]

    static func loader(app: AppModel) -> MediaPlaybackBuilder.StreamLoader {
        { url, category in await streams(app: app, episodeURL: url, category: category) }
    }

    static func sourceMatches(app: AppModel, anilistID id: Int) async -> [CatalogMatch] {
        if let cached = matches[id] {
            return cached
        }
        guard let media = try? await AniListCatalogClient.shared.media(id: id) else { return [] }
        let found = await CatalogMatcher(app: app).matchAll(media)
        matches[id] = found
        return found
    }

    static func streams(app: AppModel, episodeURL: String, category: String?) async -> [MediaStream] {
        guard let episode = AniListTitle.episode(of: episodeURL), !AniListTitle.addonsOnly(anilistID: episode.id)
        else { return [] }
        var all: [MediaStream] = []
        for match in await sourceMatches(app: app, anilistID: episode.id) {
            let list = await (try? sourceStreams(app: app, match: match, number: episode.number, category: category))
                ?? []
            all += list.filter { stream in !all.contains { $0.url == stream.url } }
        }
        return all
    }

    /// The match's episode `number` on its source (its episode list cached per launch).
    static func sourceEpisode(app: AppModel, match: CatalogMatch, number: Int) async throws -> MediaEpisode? {
        guard let host = await app.media.host(for: match.sourceID) else { return nil }
        let key = "\(match.sourceID)|\(match.url)"
        let list: [MediaEpisode]
        if let cached = episodes[key] {
            list = cached
        } else {
            list = try await MediaUpdateStore.fetch(host: host, url: match.url).1
            episodes[key] = list
        }
        return AniListTitle.sourceEpisode(list, number: number)
    }

    private static func sourceStreams(
        app: AppModel,
        match: CatalogMatch,
        number: Int,
        category: String?
    ) async throws -> [MediaStream] {
        guard let host = await app.media.host(for: match.sourceID),
              let episode = try await sourceEpisode(app: app, match: match, number: number) else { return [] }
        let streams = try await MediaPlaybackBuilder.loader(host: host, sourceID: match.sourceID)(episode.url, category)
        return streams.map { stream in
            var labelled = stream
            labelled.label = AniListTitle.streamLabel(match.sourceName, stream.label)
            return labelled
        }
    }
}

extension MediaDetailModel {
    var isAniList: Bool {
        target.sourceID == MediaRecord.anilistSourceID
    }

    /// An AniList-backed page: AniList's entry and ani.zip's episode titles, stored like a source's detail.
    func loadAniList(app: AppModel) async {
        guard let id = AniListTitle.id(of: target.url) else {
            error = "This title's link is broken."
            return
        }
        loading = true
        defer { loading = false }
        baseURL = AniListTitle.baseURL
        do {
            guard let entry = try await AniListCatalogClient.shared.media(id: id) else {
                if media == nil {
                    error = "AniList doesn't have this title."
                }
                return
            }
            let zip = await AniZipClient.shared.mappings(for: [MediaExternalProvider.anilist: String(id)])
            let fresh = AniListTitle.detail(entry, extras: zip?.extras ?? [:], english: TitleAliases.shared.englishOn)
            detail = fresh
            try await storeAniList(fresh, banner: entry.banner, database: app.database)
            error = nil
        } catch is CancellationError {
            return
        } catch {
            if media == nil || episodes.isEmpty {
                self.error = error.localizedDescription
            }
        }
        await loadInfo(app: app)
    }

    private func storeAniList(_ fresh: MediaDetail, banner: String?, database: AppDatabase) async throws {
        let result = try await MediaUpdateStore.store(
            fresh,
            episodes: fresh.episodes,
            target: target,
            database: database
        )
        var saved = result.media
        if saved.backgroundURL == nil, let banner {
            saved.backgroundURL = banner
            saved = try await database.save(saved)
        }
        media = saved
        restoreKind()
        if let id = saved.id {
            episodes = try await database.episodes(mediaID: id)
        }
        if result.added > 0 {
            MediaModeStore.shared.libraryChanged()
        }
    }
}
