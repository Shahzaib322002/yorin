#if DEBUG
    import MangaCore
    import MangaData
    import SwiftUI
    import UIKit

    /// For screenshots of "Track your library" (`-uitest-libtrack-seed`, debug builds only): a
    /// small library with generated covers, one series already on AniList and one skipped, and
    /// fake AniList and MyAnimeList logins whose searches answer from a table (no network).
    /// The page then opens from the Library tab.
    @MainActor
    enum LibraryTrackingDebugSeed {
        static let argument = "-uitest-libtrack-seed"
        static let openNotification = Notification.Name("LibraryTrackingDebugSeed.open")
        /// A source no extension has, so the seeded series never fetch anything.
        static let sourceID: Int64 = 7_770_002

        private struct Entry {
            let title: String
            let year: Int
            let format: String
            let status: String
            let chapters: Int?
            var altTitles: [String] = []
        }

        private static let library: [(title: String, hue: CGFloat)] = [
            ("Solo Leveling", 0.6), ("Kaguya-sama wa Kokurasetai", 0.95), ("The Beginning After The End", 0.08),
            ("Shingeki no Kyojin", 0.02), ("Yofukashi no Uta", 0.7), ("Oshi no Ko", 0.85),
            ("Frieren", 0.45), ("Monster", 0.15), ("Spy x Family", 0.33), ("Berserk of Gluttony", 0.0),
        ]

        private static let results: [String: [Entry]] = [
            "Solo Leveling": [
                Entry(
                    title: "Solo Leveling",
                    year: 2018,
                    format: "Manhwa",
                    status: "Finished",
                    chapters: 201,
                    altTitles: ["Na Honjaman Level Up"]
                ),
                Entry(
                    title: "Solo Leveling: Ragnarok",
                    year: 2024,
                    format: "Manhwa",
                    status: "Releasing",
                    chapters: nil
                ),
            ],
            "Kaguya-sama wa Kokurasetai": [
                Entry(
                    title: "Kaguya-sama: Love Is War",
                    year: 2015,
                    format: "Manga",
                    status: "Finished",
                    chapters: 281,
                    altTitles: ["Kaguya-sama wa Kokurasetai: Tensai-tachi no Renai Zunousen"]
                ),
            ],
            "The Beginning After The End": [
                Entry(
                    title: "Beginning After the End",
                    year: 2018,
                    format: "Manhwa",
                    status: "Releasing",
                    chapters: nil
                ),
            ],
            "Shingeki no Kyojin": [
                Entry(
                    title: "Attack on Titan",
                    year: 2009,
                    format: "Manga",
                    status: "Finished",
                    chapters: 141,
                    altTitles: ["Shingeki no Kyojin"]
                ),
            ],
            "Yofukashi no Uta": [
                Entry(
                    title: "Call of the Night",
                    year: 2019,
                    format: "Manga",
                    status: "Finished",
                    chapters: 202,
                    altTitles: ["Yofukashi no Uta"]
                ),
            ],
            "Oshi no Ko": [
                Entry(title: "[Oshi no Ko]", year: 2020, format: "Manga", status: "Finished", chapters: 166),
            ],
            "Frieren": [
                Entry(title: "Sousou no Frieren", year: 2020, format: "Manga", status: "Releasing", chapters: nil),
            ],
            "Monster": [
                Entry(
                    title: "Monster Musume no Iru Nichijou",
                    year: 2012,
                    format: "Manga",
                    status: "Releasing",
                    chapters: nil
                ),
                Entry(title: "Monster", year: 1994, format: "Manga", status: "Finished", chapters: 162),
            ],
        ]

        static func runIfRequested(app: AppModel) async {
            guard ProcessInfo.processInfo.arguments.contains(argument) else { return }
            do {
                try await seed(app)
            } catch {
                print("Library tracking seed failed: \(error)")
            }
            NotificationCenter.default.post(name: openNotification, object: nil)
        }

        private static func seed(_ app: AppModel) async throws {
            var ids: [String: Int64] = [:]
            for (index, item) in library.enumerated() {
                let cover = try coverFile(item.title, hue: item.hue, name: "series-\(index)")
                let manga = try await app.database.networkToLocalManga(
                    SManga(
                        url: "libtrack-seed/\(index)",
                        title: item.title,
                        thumbnailURL: cover.absoluteString,
                        initialized: true
                    ),
                    source: sourceID
                )
                guard let id = manga.id else { continue }
                try await app.database.setFavorite(mangaID: id, true)
                ids[item.title] = id
            }
            if let spy = ids["Spy x Family"] {
                try await app.database.saveTrack(TrackRecord(
                    mangaID: spy, syncID: TrackerID.aniList.rawValue, mediaID: 108_556, title: "SPY×FAMILY",
                    lastChapterRead: 80, totalChapters: 0, status: AniListStatus.reading.rawValue,
                    trackingURL: "https://anilist.co/manga/108556"
                ))
            }
            if let skipped = ids["Berserk of Gluttony"] {
                LibraryTrackingSkips(defaults: .standard).set(true, mangaID: skipped, tracker: .aniList)
            }
            var service = LibraryTrackingService.live(app)
            service.loggedInTrackers = { [.aniList, .myAnimeList] }
            service.search = { query, tracker in try fakeSearch(query, tracker: tracker) }
            service.link = { media, mangaID in
                try await app.database.saveTrack(TrackRecord(
                    mangaID: mangaID, syncID: media.tracker.rawValue, mediaID: media.id, title: media.title,
                    totalChapters: media.chapters ?? 0, status: media.tracker.readingStatus, trackingURL: media.url
                ))
            }
            app.libraryTracking.service = service
            // Covers of earlier runs point into the app's previous container.
            app.libraryTracking.clearCache()
        }

        private static func fakeSearch(_ query: String, tracker: TrackerID) throws -> [TrackerMedia] {
            let entries = results[query] ?? []
            return try entries.enumerated().map { index, entry in
                let id = Int64(entry.title.unicodeScalars.reduce(7) { ($0 &* 31 &+ Int($1.value)) % 1_000_003 })
                let cover = try coverFile(entry.title, hue: CGFloat(id % 100) / 100, name: "media-\(query)-\(index)")
                return TrackerMedia(
                    tracker: tracker, id: id, title: entry.title, cover: cover.absoluteString, format: entry.format,
                    status: entry.status, chapters: entry.chapters, summary: nil,
                    url: "https://anilist.co/manga/\(id)", year: entry.year, altTitles: entry.altTitles
                )
            }
        }

        /// A plain generated cover with the title on it, saved once in Caches.
        private static func coverFile(_ title: String, hue: CGFloat, name: String) throws -> URL {
            let folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("LibraryTrackingSeed", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let safe = name.filter { $0.isLetter || $0.isNumber || $0 == "-" }
            let file = folder.appendingPathComponent("\(safe).png")
            guard !FileManager.default.fileExists(atPath: file.path) else { return file }
            let size = CGSize(width: 200, height: 300)
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            let data = UIGraphicsImageRenderer(size: size, format: format).pngData { context in
                let colors = [
                    UIColor(hue: hue, saturation: 0.55, brightness: 0.85, alpha: 1).cgColor,
                    UIColor(hue: hue, saturation: 0.8, brightness: 0.35, alpha: 1).cgColor,
                ] as CFArray
                if let gradient = CGGradient(colorsSpace: nil, colors: colors, locations: [0, 1]) {
                    context.cgContext.drawLinearGradient(
                        gradient, start: .zero, end: CGPoint(x: size.width, y: size.height), options: []
                    )
                }
                (title as NSString).draw(
                    in: CGRect(x: 14, y: 170, width: 172, height: 120),
                    withAttributes: [
                        .font: UIFont.systemFont(ofSize: 24, weight: .heavy),
                        .foregroundColor: UIColor.white,
                    ]
                )
            }
            try data.write(to: file)
            return file
        }
    }

    /// Opens "Track your library" once the seed is in (the Library tab listens).
    private struct LibraryTrackingDebugOpen: ViewModifier {
        @Environment(\.navigate) private var navigate

        func body(content: Content) -> some View {
            content
                .onReceive(NotificationCenter.default.publisher(for: LibraryTrackingDebugSeed.openNotification)) { _ in
                    navigate(.trackLibrary(.aniList))
                }
        }
    }

    extension View {
        func libraryTrackingDebugOpen() -> some View {
            modifier(LibraryTrackingDebugOpen())
        }
    }
#endif
