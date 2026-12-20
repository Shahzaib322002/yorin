// Every protobuf field number the media backup uses, in one place. The Android app (the `mihon`
// fork) pins the same numbers; `docs/media-backup-format.md` is the shared description. Changing a
// number here breaks backups in both directions, so don't.
//
// Numbers below 7700 are Aniyomi's (`app/.../data/backup/models/*.kt` at aniyomiorg/aniyomi
// `main`, read 2026-11-29). 7700 and up are ours; stock Mihon, J2K and Aniyomi skip them.

/// Field numbers of the media part of a `.tachibk`.
public enum BackupFieldPlan {
    /// The top-level `Backup` message.
    public enum Top {
        // Manga, unchanged since before media: 1 manga, 2 categories, 101 sources (100 read only).
        public static let manga = 1
        public static let categories = 2
        public static let brokenSources = 100
        public static let sources = 101

        /// Aniyomi's `isLegacy`, written as `false` whenever any of 501–503 is written. Aniyomi
        /// defaults it to true and treats "true + field 103 present" as its old layout.
        public static let isLegacy = 500
        public static let anime = 501
        public static let animeCategories = 502
        public static let animeSources = 503

        /// Aniyomi's old layout (`LegacyBackup`): read on import, never written.
        public static let legacyAnime = 3
        public static let legacyAnimeCategories = 4
        public static let legacyAnimeSources = 103

        /// Top-level numbers we must never write: the legacy trio, plus Aniyomi's extensions (504)
        /// and custom buttons (506), whose message types we don't produce.
        public static let neverWrite: Set<Int> = [3, 4, 103, 504, 506]

        /// `ShioriExtras`.
        public static let shioriExtras = 7700

        /// Novels (`docs/media-backup-format.md`, "Novels"): `BackupNovel`, novel categories (the
        /// `BackupCategory` message, field 3 = local id) and `BackupNovelSource`.
        public static let novels = 7701
        public static let novelCategories = 7702
        public static let novelSources = 7703
        /// `BackupQueueEntry`: the Binge queue in order, with each series' chapters a day.
        public static let queue = 7704
        /// CloudStream repositories with their installed extensions: Android only (it runs the CloudStream
        /// add-on). Skipped on read and never written here, like Mihon's extension repos (106).
        public static let cloudStreamRepos = 7705
    }

    /// `BackupAnime` (Aniyomi). 501 is "broken, do not use" in Aniyomi and never appears.
    public enum Anime {
        public static let source = 1
        public static let url = 2
        public static let title = 3
        public static let artist = 4
        public static let author = 5
        public static let description = 6
        public static let genre = 7
        public static let status = 8
        public static let thumbnailURL = 9
        public static let dateAdded = 13
        public static let episodes = 16
        /// Category `order` values (repeated int64), like manga.
        public static let categories = 17
        public static let tracking = 18
        public static let favorite = 100
        public static let episodeFlags = 101
        public static let viewerFlags = 103
        public static let history = 104
        public static let updateStrategy = 105
        public static let lastModifiedAt = 106
        public static let favoriteModifiedAt = 107
        public static let version = 109
        public static let memo = 112
        public static let backgroundURL = 500
        public static let parentID = 502
        public static let id = 503
        public static let seasonFlags = 504
        /// Double (fixed64); Aniyomi's default is -1.
        public static let seasonNumber = 505
        public static let seasonSourceOrder = 506
        public static let fetchType = 507

        // Ours.
        public static let kind = 7700
        public static let externalIDs = 7701
        public static let year = 7702
        public static let stremioRef = 7703
    }

    /// `BackupEpisode` (Aniyomi).
    public enum Episode {
        public static let url = 1
        public static let name = 2
        public static let scanlator = 3
        public static let seen = 4
        public static let bookmark = 5
        /// Milliseconds, despite the name (Aniyomi's player stores `position * 1000L`).
        public static let lastSecondSeen = 6
        public static let dateFetch = 7
        public static let dateUpload = 8
        /// Float (fixed32).
        public static let episodeNumber = 9
        public static let sourceOrder = 10
        public static let lastModifiedAt = 11
        public static let version = 12
        public static let memo = 13
        /// Milliseconds, despite the name.
        public static let totalSeconds = 16
        public static let fillermark = 501
        public static let summary = 502
        public static let previewURL = 503

        // Ours: double (fixed64), -1 when unknown.
        public static let seasonNumber = 7700
    }

    /// `BackupAnimeHistory` (same layout as manga's `BackupHistory`).
    public enum History {
        public static let url = 1
        public static let lastRead = 2
        public static let readDuration = 3
    }

    /// `BackupAnimeTracking`. Field 3 (`mediaIdInt`) is read, never written.
    public enum Tracking {
        public static let syncID = 1
        public static let libraryID = 2
        public static let mediaIDInt = 3
        public static let trackingURL = 4
        public static let title = 5
        public static let lastEpisodeSeen = 6
        public static let totalEpisodes = 7
        public static let score = 8
        public static let status = 9
        public static let startedWatchingDate = 10
        public static let finishedWatchingDate = 11
        public static let isPrivate = 12
        public static let mediaID = 100
    }

    /// `BackupCategory` (anime categories at top-level 502 use the same message as manga's).
    public enum Category {
        public static let name = 1
        public static let order = 2
        public static let id = 3
        public static let flags = 100
    }

    /// `BackupAnimeSource` / `BackupSource`.
    public enum Source {
        public static let name = 1
        public static let sourceID = 2
    }

    /// `BackupAnime.7701` entries.
    public enum ExternalID {
        public static let provider = 1
        public static let value = 2
    }

    /// `BackupAnime.7703`.
    public enum StremioRef {
        public static let type = 1
        public static let id = 2
    }

    /// `BackupNovel` (top-level 7701). All ours.
    public enum Novel {
        public static let source = 1
        public static let url = 2
        public static let title = 3
        public static let author = 4
        public static let artist = 5
        public static let description = 6
        public static let genres = 7
        public static let status = 8
        public static let coverURL = 9
        /// 0 web novel, 1 light novel, 2 book; absent = 0.
        public static let kind = 10
        public static let dateAdded = 11
        public static let favorite = 12
        /// Novel category `order` values (repeated int64), like manga.
        public static let categories = 13
        public static let chapters = 14
        /// `BackupNovelHistory`, laid out as `History`.
        public static let history = 15
        public static let tracks = 16
        /// `ExternalID` entries.
        public static let externalIDs = 17
        public static let viewerFlags = 18
        /// `BackupNovelAnnotation` entries (bookmarks with a location, highlights, notes).
        public static let annotations = 19
    }

    /// `BackupNovelAnnotation`: one bookmark or highlight. Restore merges by (chapterURL, locator, kind).
    public enum NovelAnnotation {
        public static let chapterURL = 1
        /// Opaque locator JSON from `shared/novel-reader`.
        public static let locator = 2
        /// 0 bookmark, 1 highlight; others are skipped on restore.
        public static let kind = 3
        /// 0...3; others are skipped on restore.
        public static let color = 4
        public static let text = 5
        public static let note = 6
        public static let createdAt = 7
        public static let updatedAt = 8
    }

    /// `BackupNovelChapter`.
    public enum NovelChapter {
        public static let url = 1
        public static let name = 2
        /// Float (fixed32), -1 when unknown.
        public static let number = 3
        public static let volume = 4
        public static let read = 5
        public static let bookmark = 6
        /// Opaque string from `shared/novel-reader`.
        public static let locator = 7
        /// Double (fixed64), 0...1.
        public static let progress = 8
        public static let dateFetch = 9
        public static let dateUpload = 10
        public static let lastRead = 11
    }

    /// `BackupNovelTrack`, laid out as `Tracking`; field 3 is reserved and never written.
    public enum NovelTrack {
        public static let syncID = 1
        public static let libraryID = 2
        public static let trackingURL = 4
        public static let title = 5
        public static let lastChapterRead = 6
        public static let totalChapters = 7
        public static let score = 8
        public static let status = 9
        public static let startedReadingDate = 10
        public static let finishedReadingDate = 11
        public static let isPrivate = 12
        public static let remoteID = 100
    }

    /// Top-level 7700.
    public enum Extras {
        public static let formatVersion = 1
        public static let appID = 2
        public static let stremioAddons = 3
        public static let mediaSourceRepos = 4
        public static let settings = 5
        /// Repeated `NovelSourceRepo`. Never in `mediaSourceRepos`: older builds would install them as media repos.
        public static let novelRepos = 6
        /// Repeated `MangaSourceRepo`: Yorin JS repos and Aidoku source lists. Never APK repos (Mihon's stay in
        /// top-level 106, written by Android), so Mihon and Aniyomi never see a repo they can't install.
        public static let mangaRepos = 7
    }

    /// `ShioriExtras.mangaRepos` entries. `kind` is the setup format: `yorin-js` or `aidoku`.
    public enum MangaSourceRepo {
        public static let url = 1
        public static let name = 2
        public static let kind = 3
    }

    /// `ShioriExtras.novelRepos` entries (LNReader plugin repos).
    public enum NovelSourceRepo {
        public static let url = 1
        public static let name = 2
    }

    public enum StremioAddon {
        public static let transportURL = 1
        public static let manifestJSON = 2
        public static let position = 3
        public static let enabled = 4
        public static let addedAt = 5
    }

    public enum MediaSourceRepo {
        public static let url = 1
        public static let name = 2
        public static let kind = 3
        public static let signingKey = 4
    }

    /// `Setting`: a key and exactly one value field (a oneof).
    public enum Setting {
        public static let key = 1
        public static let bool = 2
        /// Zigzag (`sint64`).
        public static let int = 3
        public static let double = 4
        public static let string = 5
        public static let strings = 6
    }

    /// Tracker ids in `BackupAnimeTracking.syncId` and `media_track.tracker_id`. 1–3 and 101 are
    /// Aniyomi's; Aniyomi has no Trakt, so Trakt takes 7701 from our range. Hardcover (novels and books
    /// only, `novel_track.tracker_id`) takes 7702.
    public enum TrackerID {
        public static let myAnimeList = 1
        public static let aniList = 2
        public static let kitsu = 3
        public static let simkl = 101
        public static let trakt = 7701
        public static let hardcover = 7702
    }

    /// The `ShioriExtras.formatVersion` this build writes.
    public static let extrasFormatVersion = 1
}
