#if DEBUG
    import Foundation
    import MangaData
    import MediaCore

    /// Debug-only launch arguments for screenshots (`simctl` cannot press remote buttons), compiled out of Release:
    ///
    /// - `-tvSeed` fills the TV with made-up titles and pictures: an in-memory library with progress, and discover rows
    ///   instead of AniList and Cinemeta. No real titles, release names or artwork.
    /// - `-tvSection home|search|library|anime|movies|sources|settings|title` opens that section (`title` pushes the
    ///   first library title's page; `-tvTitle <seed title>` picks another; `-tvTitleCatalog` opens a catalog title).
    /// - `-tvState loading|error|nothing|empty` leaves the rows loading, fails them, returns no rows, or starts with
    ///   no library.
    /// - `-tvEmptyLibrary` starts with no library (with `-tvState loading|error` it shows the first-run page).
    /// - `-tvPage <name>` opens a sub-screen (see `page`). `-tvTrackersSeed` shows Simkl as signed in.
    /// - `-tvSection manga`, and its pages `manga-browse | manga-source | manga-repo | manga-title` (with `-tvPage
    ///   manga-add-repo` on `manga-browse`; `-tvReader` on `manga-title` opens the reader): see `TVMangaSeed`.
    /// - `-tvQuery <text>` fills the search field. `-tvExpandRail` opens the side menu.
    enum TVSeed {
        static let arguments = ProcessInfo.processInfo.arguments

        static var enabled: Bool {
            arguments.contains("-tvSeed")
        }

        static func value(_ flag: String) -> String? {
            guard let index = arguments.firstIndex(of: flag), index + 1 < arguments.count,
                  !arguments[index + 1].hasPrefix("-") else { return nil }
            return arguments[index + 1]
        }

        /// `-tvPage <name>` opens a sub-screen of the section: `trackers`, `trakt-login`, `simkl-login` (Settings);
        /// `add-addon`, `add-repo`, `repo`, `add-server` (Sources); `servers`, `server` (Settings / Sources); and so
        /// on as the screens come. The screen reads it once when it appears.
        static var page: String? {
            value("-tvPage")
        }

        static var state: String? {
            value("-tvState")
        }

        /// Applies `-tvState`: waits forever, throws, or lets the call through.
        static func gate() async throws {
            switch state {
            case "loading":
                try await Task.sleep(for: .seconds(3600))
            case "error":
                throw URLError(.notConnectedToInternet)
            default:
                break
            }
        }

        // MARK: Catalog

        struct Title {
            var name: String
            var year: Int
            var score: Int
            var episodes: Int
            var genres: [String]
            var format = "TV"
            var summary: String
        }

        static let animeTitles: [Title] = [
            Title(
                name: "Moonlit Harbor",
                year: 2024,
                score: 84,
                episodes: 12,
                genres: ["Drama", "Slice of Life"],
                summary: "A ferry mechanic returns to the island she left as a child and finds the harbor lights "
                    + "still lit every night by someone nobody remembers hiring."
            ),
            Title(
                name: "Paper Lantern Detectives",
                year: 2023,
                score: 81,
                episodes: 24,
                genres: ["Mystery", "Comedy"],
                summary: "Two rival lantern makers solve the strange cases of a festival town, one cracked "
                    + "riddle and one burnt-out wick at a time."
            ),
            Title(
                name: "Clockwork Orchard",
                year: 2024,
                score: 88,
                episodes: 13,
                genres: ["Fantasy", "Adventure"],
                summary: "When the apple trees of a clockwork valley begin to tick out of time, a young "
                    + "keeper sets out to find the garden's first gardener."
            ),
            Title(
                name: "Starlight Courier",
                year: 2022,
                score: 79,
                episodes: 1,
                genres: ["Sci-Fi", "Drama"],
                format: "Movie",
                summary: "A night-shift courier on a quiet orbital line carries one last parcel across the "
                    + "dark and learns what it was always meant to deliver."
            ),
            Title(
                name: "The Quiet Archivist",
                year: 2025,
                score: 86,
                episodes: 12,
                genres: ["Drama", "Mystery"],
                summary: "In a city that forgets itself every winter, one archivist keeps the only copy of "
                    + "last year, and someone wants it gone."
            ),
            Title(
                name: "Ember and Ash Academy",
                year: 2023,
                score: 76,
                episodes: 25,
                genres: ["Action", "Fantasy"],
                summary: "A school for fire-keepers admits its first student without a spark, and the "
                    + "furnaces begin to ask why."
            ),
            Title(
                name: "Tidewalker",
                year: 2024,
                score: 83,
                episodes: 12,
                genres: ["Adventure", "Fantasy"],
                summary: "Once a month the sea draws back for a single night. A boy with borrowed boots "
                    + "walks out to the lost city and has until dawn."
            ),
            Title(
                name: "Neon Tea House",
                year: 2025,
                score: 80,
                episodes: 12,
                genres: ["Comedy", "Slice of Life"],
                summary: "A tea house that opens only after midnight serves a stranger customer each night "
                    + "and a very patient cat."
            ),
            Title(
                name: "Glass Garden",
                year: 2024,
                score: 85,
                episodes: 13,
                genres: ["Romance", "Drama"],
                summary: "Two botanists in a greenhouse at the edge of winter learn that some things "
                    + "only grow when left alone."
            ),
            Title(
                name: "Iron Kite Chronicles",
                year: 2022,
                score: 87,
                episodes: 26,
                genres: ["Action", "Adventure"],
                summary: "A kite-maker's daughter inherits a war machine that flies on wind alone and the "
                    + "sky-pirates who want it back."
            ),
            Title(
                name: "Winter Signal",
                year: 2025,
                score: 82,
                episodes: 12,
                genres: ["Sci-Fi", "Thriller"],
                summary: "A radio operator at a polar station hears her own voice on a frequency that "
                    + "doesn't exist yet."
            ),
            Title(
                name: "Salt Road Ramen",
                year: 2024,
                score: 78,
                episodes: 12,
                genres: ["Comedy"],
                summary: "A travelling ramen cart crosses the salt flats, feeding bandits, ghosts and one "
                    + "very serious food critic."
            ),
        ]

        static let movieTitles: [(Title, type: String)] = [
            (Title(
                name: "The Last Cartographer",
                year: 2024,
                score: 78,
                episodes: 1,
                genres: ["Adventure", "Drama"],
                format: "Movie",
                summary: "The final mapmaker of a drowned coast is hired to chart a country that "
                    + "no longer exists, and takes the job."
            ), "movie"),
            (Title(
                name: "Midnight Express Lane",
                year: 2023,
                score: 72,
                episodes: 1,
                genres: ["Thriller"],
                format: "Movie",
                summary: "A toll-booth clerk, a missing van and one very long night on the empty "
                    + "interstate."
            ), "movie"),
            (Title(
                name: "A Hundred Small Fires",
                year: 2024,
                score: 84,
                episodes: 12,
                genres: ["Drama"],
                summary: "Told across one summer, a family restaurant tries to survive the town that "
                    + "built it and the one that wants to buy it."
            ), "series"),
            (Title(
                name: "Harbor Lights",
                year: 2022,
                score: 81,
                episodes: 8,
                genres: ["Crime", "Drama"],
                summary: "A harbor pilot and a customs inspector share a secret, a lighthouse and "
                    + "less and less trust."
            ), "series"),
            (
                Title(
                    name: "The Orchard Keeper",
                    year: 2021,
                    score: 70,
                    episodes: 1,
                    genres: ["Drama"],
                    format: "Movie",
                    summary: "An old man, a failing orchard and the grandson who comes to help for a week."
                ),
                "movie"
            ),
            (Title(
                name: "Echoes of Paper",
                year: 2025,
                score: 76,
                episodes: 1,
                genres: ["Mystery"],
                format: "Movie",
                summary: "A translator finds her own handwriting in a letter written a century before "
                    + "she was born."
            ), "movie"),
            (
                Title(
                    name: "Velvet Horizon",
                    year: 2023,
                    score: 79,
                    episodes: 10,
                    genres: ["Sci-Fi"],
                    summary: "The crew of a slow ship sings to keep their course. Then someone sings back."
                ),
                "series"
            ),
            (Title(
                name: "Northern Static",
                year: 2025,
                score: 80,
                episodes: 8,
                genres: ["Thriller", "Mystery"],
                summary: "A small-town radio host starts taking calls from the night shift of a "
                    + "station that burned down."
            ), "series"),
            (Title(
                name: "The Glass Meridian",
                year: 2022,
                score: 74,
                episodes: 1,
                genres: ["Adventure"],
                format: "Movie",
                summary: "A glassblower follows a crack in the world's oldest window across three "
                    + "continents."
            ), "movie"),
            (Title(
                name: "Saltwater Kings",
                year: 2021,
                score: 83,
                episodes: 9,
                genres: ["Drama"],
                summary: "Three brothers inherit a failing fishing fleet and an old feud."
            ), "series"),
            (
                Title(
                    name: "Quiet Machines",
                    year: 2024,
                    score: 69,
                    episodes: 1,
                    genres: ["Sci-Fi"],
                    format: "Movie",
                    summary: "A repair robot finds out what the house did while the family was away."
                ),
                "movie"
            ),
            (Title(
                name: "Lanterns Over Tolla",
                year: 2023,
                score: 85,
                episodes: 10,
                genres: ["Fantasy", "Drama"],
                summary: "In the mountain city of Tolla the dead are sent home on paper lanterns. "
                    + "This year one lantern comes back."
            ), "series"),
        ]

        static func animeID(_ title: String) -> Int {
            9_000_001 + (animeTitles.firstIndex { $0.name == title } ?? 0)
        }

        static func imdbID(_ title: String) -> String {
            "tt90000\(String(format: "%02d", (movieTitles.firstIndex { $0.0.name == title } ?? 0) + 1))"
        }

        static func catalogMedia(_ index: Int) -> CatalogMedia {
            let title = animeTitles[index]
            var media = CatalogMedia(id: animeID(title.name))
            media.romaji = title.name
            media.english = title.name
            media.format = title.format == "Movie" ? "MOVIE" : "TV"
            media.episodes = title.episodes
            media.seasonYear = title.year
            media.year = title.year
            media.averageScore = title.score
            media.genres = title.genres
            media.cover = TVSeedArt.url(.poster, title.name)
            media.banner = TVSeedArt.url(.backdrop, title.name)
            media.description = title.summary
            media.status = "FINISHED"
            return media
        }

        static func anime(_ row: TVAnimeRow) async throws -> [CatalogMedia] {
            try await gate()
            if state == "nothing" {
                return []
            }
            let order: [Int] = switch row {
            case .trending: [2, 4, 0, 8, 9, 6, 10, 1, 5, 7, 3, 11]
            case .season: [7, 10, 4, 2, 0, 8, 11, 6, 1, 9, 3, 5]
            case .popular: [9, 2, 1, 8, 0, 4, 6, 5, 10, 7, 11, 3]
            case .topRated: [2, 9, 4, 8, 0, 6, 10, 3, 7, 1, 11, 5]
            }
            return order.map(catalogMedia)
        }

        static func preview(_ index: Int) -> StremioMetaPreview {
            let (title, type) = movieTitles[index]
            return StremioMetaPreview(
                id: imdbID(title.name),
                type: type,
                name: title.name,
                poster: TVSeedArt.url(.poster, title.name),
                background: TVSeedArt.url(.backdrop, title.name),
                description: title.summary,
                releaseInfo: String(title.year),
                imdbRating: Double(title.score) / 10,
                genres: title.genres
            )
        }

        static func previews(_ row: TvFixedRow?) async throws -> [StremioMetaPreview] {
            try await gate()
            if state == "nothing" {
                return []
            }
            let movies = movieTitles.indices.filter { movieTitles[$0].type == "movie" }
            let series = movieTitles.indices.filter { movieTitles[$0].type == "series" }
            let order: [Int] = switch row {
            case .popularMovies: movies + Array(series.prefix(2))
            case .popularSeries: series + Array(movies.prefix(1))
            case .topMovies: Array(movies.reversed()) + Array(series.prefix(2))
            case .topSeries: Array(series.reversed())
            case .newMovies: movies.shuffled(seed: 3)
            default: series.shuffled(seed: 5)
            }
            return order.map(preview)
        }

        static func searchAnime(_ text: String) async throws -> [CatalogMedia] {
            try await gate()
            return animeTitles.indices.filter { animeTitles[$0].name.localizedCaseInsensitiveContains(text) }
                .map(catalogMedia)
        }

        static func searchMovies(_ text: String) async -> [StremioMetaPreview] {
            movieTitles.indices.filter { movieTitles[$0].0.name.localizedCaseInsensitiveContains(text) }
                .map(preview)
        }

        // MARK: Details

        static let episodeNames = [
            "Arrival", "The Lantern Maker", "Salt and Thread", "A Borrowed Name", "Night Ferry", "The Long Way Round",
            "Small Hours", "What the Tide Left", "Paper Boats", "The Locked Room", "Open Water", "Hollow Bells",
            "Quiet Hands", "First Frost", "The Second Door", "Low Season", "A Letter Unsent", "The Far Shore",
            "Ashes and Glass", "Homecoming", "Slack Water", "The Last Lamp", "Morning Bell", "Epilogue",
        ]

        static func meta(type: String, id: String) -> StremioMeta? {
            guard let entry = movieTitles.first(where: { imdbID($0.0.name) == id }) else { return nil }
            let title = entry.0
            var videos: [StremioVideo] = []
            if type != "movie" {
                let seasons = title.episodes > 8 ? 2 : 1
                let perSeason = title.episodes / seasons
                for season in 1 ... seasons {
                    for number in 1 ... perSeason {
                        videos.append(StremioVideo(
                            id: "\(id):\(season):\(number)",
                            title: episodeNames[(number + season * 3) % episodeNames.count],
                            season: season,
                            episode: number,
                            thumbnail: TVSeedArt.url(.still, title.name, variant: season * 100 + number),
                            overview: "A quiet episode with a loud ending."
                        ))
                    }
                }
            }
            return StremioMeta(
                id: id,
                type: type,
                name: title.name,
                poster: TVSeedArt.url(.poster, title.name),
                background: TVSeedArt.url(.backdrop, title.name),
                description: title.summary + " " + title.summary,
                releaseInfo: String(title.year),
                runtime: type == "movie" ? "1 h 52 min" : "46 min",
                imdbRating: Double(title.score) / 10,
                genres: title.genres,
                cast: [
                    "Mara Ellison",
                    "Joon Park",
                    "Idris Vale",
                    "Noor Haddad",
                    "Tessa Lindqvist",
                    "Ravi Menon",
                    "Colette Aubry",
                    "Ibrahim Sato",
                ],
                imdbID: id,
                videos: videos
            )
        }

        static func show(id: Int, title: String) -> AniListShow? {
            guard let entry = animeTitles.first(where: { animeID($0.name) == id }) else { return nil }
            var show = AniListShow(id: Int64(id), title: entry.name)
            show.description = entry.summary + " " + entry.summary
            show.banner = TVSeedArt.url(.backdrop, entry.name)
            show.cover = TVSeedArt.url(.poster, entry.name)
            show.episodes = entry.episodes
            show.durationMinutes = 24
            show.studios = ["Lanternworks"]
            show.averageScore = entry.score
            let names = [
                "Hana Okabe",
                "Ren Takeda",
                "Mio Sasaki",
                "Kaito Mori",
                "Yui Hirano",
                "Sora Nakagawa",
                "Aoi Fujimoto",
                "Daichi Arai",
            ]
            let roles = ["Ayumi", "Captain Rook", "Nagi", "Old Tamsin", "Pip", "The Archivist", "Mizu", "Haru"]
            show.characters = zip(names, roles).enumerated().map { index, pair in
                ShowCharacter(
                    person: ShowPerson(id: Int64(index + 1), name: pair.1, image: nil),
                    role: index < 3 ? "MAIN" : "SUPPORTING",
                    voiceActor: ShowPerson(id: Int64(100 + index), name: pair.0, image: nil)
                )
            }
            return show
        }

        // MARK: Library

        /// Fills the in-memory library: anime and shows with progress, so Continue watching and the grid have content.
        static func populate(_ database: AppDatabase) async {
            guard state != "empty", state != "nothing", !arguments.contains("-tvEmptyLibrary") else { return }
            await TVMangaSeed.populate(database)
            let now = Millis.now
            let minute: Millis = 60000
            struct Entry {
                var title: String
                var kind: MediaKind
                var seen: Int
                var partial: Double
                var season2: Bool = false
                var ageMinutes: Int
                var complete: Bool = false
            }
            let entries: [Entry] = [
                Entry(title: "Moonlit Harbor", kind: .anime, seen: 5, partial: 0.42, ageMinutes: 12),
                Entry(title: "A Hundred Small Fires", kind: .tv, seen: 7, partial: 0.3, season2: true, ageMinutes: 90),
                Entry(title: "Paper Lantern Detectives", kind: .anime, seen: 10, partial: 0.71, ageMinutes: 300),
                Entry(title: "The Last Cartographer", kind: .movie, seen: 0, partial: 0.62, ageMinutes: 800),
                Entry(title: "Tidewalker", kind: .anime, seen: 2, partial: 0.55, ageMinutes: 1500),
                Entry(title: "Harbor Lights", kind: .tv, seen: 3, partial: 0.2, ageMinutes: 2800),
                Entry(title: "Clockwork Orchard", kind: .anime, seen: 13, partial: 0, ageMinutes: 5000, complete: true),
                Entry(title: "Glass Garden", kind: .anime, seen: 0, partial: 0, ageMinutes: 0),
                Entry(title: "Midnight Express Lane", kind: .movie, seen: 0, partial: 0, ageMinutes: 0),
                Entry(title: "Echoes of Paper", kind: .movie, seen: 1, partial: 0, ageMinutes: 9000, complete: true),
                Entry(title: "Winter Signal", kind: .anime, seen: 0, partial: 0, ageMinutes: 0),
                Entry(title: "Lanterns Over Tolla", kind: .tv, seen: 0, partial: 0, ageMinutes: 0),
            ]
            for entry in entries {
                let isAnime = entry.kind == .anime
                var record = MediaRecord(
                    kind: entry.kind,
                    sourceID: 4242,
                    url: "/seed/\(entry.title)",
                    title: entry.title
                )
                let anime = animeTitles.first { $0.name == entry.title }
                let movie = movieTitles.first { $0.0.name == entry.title }
                let info = anime ?? movie?.0
                record.thumbnailURL = TVSeedArt.url(.poster, entry.title)
                record.backgroundURL = TVSeedArt.url(.backdrop, entry.title)
                record.description = info?.summary
                record.year = info?.year
                record.genre = info?.genres.joined(separator: ", ")
                record.dateAdded = now - Millis(entry.ageMinutes + 1) * minute * 7
                guard let stored = try? await database.networkToLocalMedia(record), let id = stored.id else { continue }
                try? await database.setMediaFavorite(mediaID: id, true)
                if isAnime {
                    try? await database.setExternalIDs(mediaID: id, ["anilist": String(animeID(entry.title))])
                } else {
                    try? await database.setExternalIDs(mediaID: id, ["imdb": imdbID(entry.title)])
                }
                let total = entry.kind == .movie ? 1 : (info?.episodes ?? 12)
                let seasons = entry.season2 ? 2 : 1
                var list: [MediaEpisodeRecord] = []
                for index in 0 ..< total {
                    let perSeason = total / seasons
                    let season = entry.season2 ? (index / perSeason) + 1 : 1
                    let number = entry.season2 ? (index % perSeason) + 1 : index + 1
                    var episode = MediaEpisodeRecord(
                        mediaID: id,
                        url: "/seed/\(entry.title)/\(index)",
                        name: entry.kind == .movie ? entry.title : episodeNames[(index + 2) % episodeNames.count],
                        episodeNumber: Double(number),
                        sourceOrder: index
                    )
                    episode.seasonNumber = entry.kind == .tv || entry.season2 ? Double(season) : -1
                    episode.previewURL = entry.kind == .movie ? nil : TVSeedArt.url(
                        .still,
                        entry.title,
                        variant: season * 100 + number
                    )
                    list.append(episode)
                }
                _ = try? await database.syncEpisodes(list, mediaID: id)
                let stored2 = await (try? database.episodes(mediaID: id)) ?? []
                let duration: Int64 = entry.kind == .movie ? 6_700_000 : 1_440_000
                for (index, episode) in stored2.enumerated() {
                    guard let episodeID = episode.id else { continue }
                    if index < entry.seen || (entry.complete && index < total) {
                        try? await database.saveProgress(
                            episodeID: episodeID,
                            MediaProgress(positionMs: 0, durationMs: duration, watchedMs: duration, markSeen: true),
                            at: now - Millis(entry.ageMinutes + (entry.seen - index)) * minute
                        )
                    } else if index == entry.seen, entry.partial > 0 {
                        try? await database.saveProgress(
                            episodeID: episodeID,
                            MediaProgress(
                                positionMs: Int64(Double(duration) * entry.partial),
                                durationMs: duration,
                                watchedMs: Int64(Double(duration) * entry.partial)
                            ),
                            at: now - Millis(entry.ageMinutes) * minute
                        )
                    }
                }
            }
        }
    }

    private extension Array {
        /// A stable shuffle for the seeded rows.
        func shuffled(seed: Int) -> [Element] {
            var copy = self
            var state = UInt64(seed)
            for index in stride(from: copy.count - 1, to: 0, by: -1) {
                state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                copy.swapAt(index, Int(state >> 33) % (index + 1))
            }
            return copy
        }
    }

    extension TVRootView {
        /// Opens what the debug arguments ask for.
        func applyDebugLaunch() {
            guard TVSeed.enabled else { return }
            if CommandLine.arguments.contains("-tvExpandRail") {
                Task {
                    try? await Task.sleep(for: .seconds(6))
                    settled = true
                    focus = .rail(section)
                }
            }
            if !CommandLine.arguments.contains("-tvExpandRail") {
                // The simulator starts with focus on the menu; move it into the page so the menu collapses.
                Task {
                    try? await Task.sleep(for: .seconds(6))
                    settled = true
                    if section == .search {
                        focus = .item("search.scope.all")
                    } else if case .rail = focus, let first = memory.firstItem {
                        focus = .item(first)
                    }
                }
            }
            if let name = TVSeed.value("-tvSection") {
                if let target = Self.debugSections[name] {
                    section = target
                } else if name.hasPrefix("manga-") {
                    section = .manga
                    openMangaPage(name)
                } else if name == "title" {
                    openDebugTitle()
                }
            }
        }

        private static let debugSections: [String: TVSection] = [
            "home": .home, "search": .search, "library": .library, "anime": .anime, "movies": .moviesTV,
            "manga": .manga, "sources": .sources, "settings": .settings,
        ]

        /// `-tvSection title`: pushes a library title's page, or a catalog title's with `-tvTitleCatalog`.
        private func openDebugTitle() {
            let title = TVSeed.value("-tvTitle") ?? "Moonlit Harbor"
            if CommandLine.arguments.contains("-tvTitleCatalog") {
                if let index = TVSeed.animeTitles.firstIndex(where: { $0.name == title }) {
                    path = [TVItem(TVSeed.catalogMedia(index))]
                } else if let index = TVSeed.movieTitles.firstIndex(where: { $0.0.name == title }) {
                    path = [TVItem(TVSeed.preview(index))]
                }
                return
            }
            Task {
                // The in-memory library is still being filled when the first frame appears.
                while !model.ready {
                    try? await Task.sleep(for: .milliseconds(200))
                }
                let library = await (try? model.database.mediaLibrary()) ?? []
                if let entry = library.first(where: { $0.media.title.localizedCaseInsensitiveContains(title) })
                    ?? library.first {
                    path = [TVItem(entry)]
                }
            }
        }
    }

    extension TVRootView {
        /// Pushes a manga page of the Browse flow, or a seeded title, for screenshots.
        func openMangaPage(_ name: String) {
            switch name {
            case "manga-browse":
                path = [TVItem.mangaRoute(.mangaSources)]
            case "manga-source":
                path = [
                    TVItem.mangaRoute(.mangaSources),
                    TVItem.mangaRoute(.mangaSource(TVMangaSeed.sourceID), title: "Example Source"),
                ]
            case "manga-repo":
                path = [
                    TVItem.mangaRoute(.mangaSources),
                    TVItem.mangaRoute(.mangaRepo("https://example.invalid/index.json"), title: "example.invalid"),
                ]
            default:
                let title = TVSeed.value("-tvTitle") ?? "The Lantern Cartographer"
                Task {
                    while !model.ready {
                        try? await Task.sleep(for: .milliseconds(200))
                    }
                    let record = await (try? model.database.manga(
                        url: "/seed/\(TVMangaSeed.slug(title))",
                        source: TVMangaSeed.sourceID
                    ))
                    if let id = record?.id {
                        path = [TVItem.mangaRoute(.manga(id), title: title)]
                    }
                }
            }
        }
    }
#else
    extension TVRootView {
        func applyDebugLaunch() {}
    }
#endif
