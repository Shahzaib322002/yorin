import Foundation
@testable import MangaData

/// Synthetic backups for the cross-app golden tests. Everything is made up and deterministic:
/// no real library goes into a fixture.
enum MediaFixtures {
    static let animeSource: Int64 = 7_001_001
    static let tvSource: Int64 = 7_001_002

    /// Golden manga plus two anime, one TV show and one movie, with extras.
    static func small() -> Backup {
        var backup = MangaGolden.backup()
        backup.animeCategories = [
            BackupCategory(name: "Watching", order: 0, id: 1),
            BackupCategory(name: "Plan to watch", order: 1, flags: 4, id: 2),
        ]
        backup.anime = [frieren(), filler(), show(), movie()]
        backup.animeSources = [
            BackupAnimeSource(name: "Synthetic Anime", sourceID: animeSource),
            BackupAnimeSource(name: "Synthetic TV", sourceID: tvSource),
            BackupAnimeSource(name: "Stremio", sourceID: MediaRecord.stremioSourceID),
        ]
        backup.extras = extras()
        return backup
    }

    /// 40 manga and 400 media entries with 24 episodes each, every third watched.
    static func large() -> Backup {
        var backup = small()
        let template = backup.manga[0]
        backup.manga = (0 ..< 40).map { index in
            var manga = template
            manga.url = "/m/\(index)"
            manga.title = "Synthetic Manga \(index)"
            return manga
        }
        backup.anime = (0 ..< 400).map(largeEntry)
        return backup
    }

    static func frieren() -> BackupAnime {
        var entry = BackupAnime(source: animeSource, url: "/anime/1")
        entry.title = "Synthetic Anime One"
        entry.description = "A made-up series."
        entry.genre = ["Adventure", "Fantasy"]
        entry.status = 2
        entry.thumbnailURL = "https://example.org/a1.jpg"
        entry.backgroundURL = "https://example.org/a1-bg.jpg"
        entry.dateAdded = 1_700_000_000_000
        entry.categories = [0]
        entry.id = 1
        entry.year = 2023
        entry.externalIDs = [
            BackupExternalID(provider: "anilist", value: "154587"),
            BackupExternalID(provider: "mal", value: "52991"),
        ]
        var first = BackupEpisode(url: "/anime/1/ep/1", name: "Episode 1")
        first.seen = true
        first.episodeNumber = 1
        first.totalSeconds = 1_440_000
        first.lastSecondSeen = 1_400_000
        first.dateFetch = 1_700_000_100_000
        first.dateUpload = 1_699_000_000_000
        first.previewURL = "https://example.org/a1e1.jpg"
        first.summary = "The first one."
        first.seasonNumber = 1
        var second = BackupEpisode(url: "/anime/1/ep/2", name: "Episode 2")
        second.episodeNumber = 2
        second.sourceOrder = 1
        second.lastSecondSeen = 751_500
        second.totalSeconds = 1_440_000
        second.bookmark = true
        second.seasonNumber = 1
        entry.episodes = [first, second]
        entry.history = [
            BackupHistory(url: "/anime/1/ep/1", lastRead: 1_700_000_300_000, readDuration: 1_500_000),
            BackupHistory(url: "/anime/1/ep/2", lastRead: 1_700_000_400_000, readDuration: 751_500),
        ]
        entry.tracking = [tracking(syncID: BackupFieldPlan.TrackerID.aniList, remote: 154_587)]
        entry.tracking.append(tracking(syncID: BackupFieldPlan.TrackerID.myAnimeList, remote: 52991))
        return entry
    }

    static func filler() -> BackupAnime {
        var entry = BackupAnime(source: animeSource, url: "/anime/2")
        entry.title = "Synthetic Anime Two"
        entry.categories = [0, 1]
        entry.id = 2
        entry.parentID = 1
        entry.seasonNumber = 2
        var episode = BackupEpisode(url: "/anime/2/ep/5", name: "Episode 5 (filler)")
        episode.episodeNumber = 5
        episode.fillermark = true
        entry.episodes = [episode]
        return entry
    }

    static func show() -> BackupAnime {
        var entry = BackupAnime(source: tvSource, url: "/tv/77")
        entry.title = "Synthetic Show"
        entry.kind = MediaKind.tv.rawValue
        entry.id = 3
        entry.externalIDs = [BackupExternalID(provider: "imdb", value: "tt0000077")]
        var episode = BackupEpisode(url: "/tv/77/s2e3", name: "S2E3")
        episode.episodeNumber = 3
        episode.seasonNumber = 2
        episode.lastSecondSeen = 61000
        episode.totalSeconds = 2_700_000
        entry.episodes = [episode]
        entry.tracking = [tracking(syncID: BackupFieldPlan.TrackerID.trakt, remote: 77)]
        return entry
    }

    static func movie() -> BackupAnime {
        var entry = BackupAnime(source: MediaRecord.stremioSourceID, url: "movie/tt0000099")
        entry.title = "Synthetic Movie"
        entry.kind = MediaKind.movie.rawValue
        entry.id = 4
        entry.year = 1999
        entry.stremioRef = BackupStremioRef(type: "movie", id: "tt0000099")
        var episode = BackupEpisode(url: "movie/tt0000099", name: "Synthetic Movie")
        episode.seen = true
        episode.totalSeconds = 8_160_000
        entry.episodes = [episode]
        entry.tracking = [tracking(syncID: BackupFieldPlan.TrackerID.simkl, remote: 99)]
        return entry
    }

    static func tracking(syncID: Int, remote: Int64) -> BackupAnimeTracking {
        var track = BackupAnimeTracking(syncID: syncID)
        track.mediaID = remote
        track.title = "Tracked \(remote)"
        track.lastEpisodeSeen = 1
        track.totalEpisodes = 28
        track.score = 8
        track.status = 1
        track.startedWatchingDate = 1_700_000_000_000
        track.trackingURL = "https://example.org/track/\(remote)"
        return track
    }

    static func extras() -> ShioriExtras {
        ShioriExtras(
            stremioAddons: [
                BackupStremioAddon(
                    transportURL: "https://v3-cinemeta.strem.io",
                    manifestJSON: #"{"id":"com.linvo.cinemeta","version":"3.0.0"}"#,
                    position: 0,
                    addedAt: 1_700_000_000_000
                ),
                BackupStremioAddon(transportURL: "https://example.org/addon", position: 1, enabled: false),
            ],
            mediaSourceRepos: [
                BackupMediaSourceRepo(url: "https://example.org/media.json", name: "Example", signingKey: "abc123"),
                BackupMediaSourceRepo(url: "https://example.org/zangetsu.json", kind: "zangetsu"),
            ],
            settings: [
                BackupSetting(key: "watching.autoplay", value: .bool(false)),
                BackupSetting(key: "watching.watched_percent", value: .int(85)),
                BackupSetting(key: "watching.seek_offset", value: .int(-10)),
                BackupSetting(key: "watching.subtitle_scale", value: .double(1.25)),
                BackupSetting(key: "watching.audio_lang", value: .string("ja")),
                BackupSetting(key: "watching.sub_langs", value: .strings(["en", "de"])),
            ]
        )
    }

    static func largeEntry(_ index: Int) -> BackupAnime {
        var entry = BackupAnime(source: index.isMultiple(of: 4) ? tvSource : animeSource, url: "/large/\(index)")
        entry.title = "Synthetic Large \(index)"
        entry.kind = index.isMultiple(of: 4) ? MediaKind.tv.rawValue : MediaKind.anime.rawValue
        entry.dateAdded = 1_700_000_000_000 + Int64(index)
        entry.categories = [index % 2]
        entry.id = Int64(100 + index)
        entry.episodes = (0 ..< 24).map { number in
            var episode = BackupEpisode(url: "/large/\(index)/\(number)", name: "Episode \(number + 1)")
            episode.episodeNumber = Float(number + 1)
            episode.sourceOrder = Int64(number)
            episode.seen = number.isMultiple(of: 3)
            episode.lastSecondSeen = episode.seen ? 0 : Int64(number * 1000)
            episode.totalSeconds = 1_440_000
            return episode
        }
        entry.history = [BackupHistory(url: "/large/\(index)/0", lastRead: 1_700_000_000_000 + Int64(index))]
        if index.isMultiple(of: 5) {
            entry.tracking = [tracking(syncID: BackupFieldPlan.TrackerID.aniList, remote: Int64(index))]
        }
        return entry
    }
}
