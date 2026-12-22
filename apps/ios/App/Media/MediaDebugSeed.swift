#if DEBUG
    import CryptoKit
    import Foundation
    import MangaData
    import MediaRuntime

    /// For the simulator and screenshots (debug builds only, no network):
    /// - `-uitest-media` turns the feature on, switches to Anime, installs a bundled demo source whose streams are the
    ///   player fixtures, and seeds a small library with progress and history;
    /// - `-uitest-media-detail` also opens the first demo title, `-uitest-media-source` the demo source;
    /// - `-uitest-media-updates` opens Recents › Updates; the seeded library is two episodes behind the demo source
    ///   for Frieren and one for Dandadan, so the launch refresh finds new episodes, and Frieren's AniList id gets a
    ///   fixed next airing time instead of asking AniList;
    /// - `-uitest-media-seasons` opens the demo's Jujutsu Kaisen, whose 2nd season the demo numbers on from 25 (the
    ///   anime season row; its AniList data is fetched live);
    /// - `-uitest-media-saga` opens the demo's two-part "Demo Saga" (numbers restart, so it opens as two seasons);
    /// - `-uitest-whatsnew` shows the latest What's new.
    @MainActor
    enum MediaDebugSeed {
        static let argument = "-uitest-media"
        static let detailArgument = "-uitest-media-detail"
        static let whatsNewArgument = "-uitest-whatsnew"
        static let playArgument = "-uitest-media-play"
        static let updatesArgument = "-uitest-media-updates"
        static let seasonsArgument = "-uitest-media-seasons"
        static let sagaArgument = "-uitest-media-saga"
        /// Frieren on AniList, for the Upcoming row.
        static let frierenAniList = 154_587

        static var opensUpdates: Bool {
            ProcessInfo.processInfo.arguments.contains(updatesArgument)
        }

        /// `-uitest-media-play`: the detail page presses Play once it has loaded.
        static var autoPlay: Bool {
            ProcessInfo.processInfo.arguments.contains(playArgument)
        }

        static let repository = URL(string: "https://demo.shiori.invalid/media.json")!

        static func runIfRequested(app: AppModel) async {
            let arguments = ProcessInfo.processInfo.arguments
            await MediaDownloadDebug.runIfRequested()
            await TVDebugSeed.runIfRequested(app: app)
            await NovelDebugSeed.runIfRequested(app: app)
            if arguments.contains(whatsNewArgument) {
                try? await Task.sleep(for: .milliseconds(800))
                WhatsNew.shared.present()
            }
            let opensSeasons = arguments.contains(seasonsArgument)
            let opensSaga = arguments.contains(sagaArgument)
            guard arguments.contains(argument) || arguments.contains(detailArgument) || autoPlay || opensUpdates
                || opensSeasons || opensSaga
            else { return }
            let modes = MediaModeStore.shared
            modes.featureEnabled = true
            modes.select(.anime)
            await app.media.start()
            guard let sourceID = await installDemoSource(app: app) else { return }
            await seedLibrary(app: app, sourceID: sourceID)
            MediaUpcomingStore.shared.debugSchedule = [
                frierenAniList: .init(episode: 13, airingAt: Date().addingTimeInterval(2 * 86400 + 4 * 3600 + 600)),
            ]
            // A foreground refresh can run while the seed is still installing; the launch refresh after it must not
            // be skipped as "not due".
            UserDefaults.standard.removeObject(forKey: MediaUpdateService.lastRunKey)
            modes.libraryChanged()
            // `-uitest-media-mode moviesTV`: the Movies & TV library instead (Display sheet screenshots).
            if let index = arguments.firstIndex(of: "-uitest-media-mode"), index + 1 < arguments.count {
                MediaMode(rawValue: arguments[index + 1]).map { modes.select($0) }
            }
            if opensUpdates {
                MediaTabSwitch.request(.recents)
            }
            await DiscoverDebugSeed.run()
            if arguments.contains("-uitest-media-source") {
                try? await Task.sleep(for: .milliseconds(500))
                MediaTabSwitch.shared.requestedRoute = .mediaSource(id: sourceID)
            }
            if opensSeasons {
                try? await Task.sleep(for: .milliseconds(500))
                MediaTabSwitch.shared.requestedRoute = .mediaDetail(MediaTarget(
                    sourceID: sourceID,
                    url: "/watch/jjk",
                    title: "Jujutsu Kaisen"
                ))
            }
            if opensSaga {
                try? await Task.sleep(for: .milliseconds(500))
                MediaTabSwitch.shared.requestedRoute = .mediaDetail(MediaTarget(
                    sourceID: sourceID,
                    url: "/watch/saga",
                    title: "Demo Saga"
                ))
            }
            if arguments.contains(detailArgument) || autoPlay {
                try? await Task.sleep(for: .milliseconds(500))
                MediaTabSwitch.shared.requestedRoute = .mediaDetail(MediaTarget(
                    sourceID: sourceID,
                    url: "/watch/frieren",
                    title: "Frieren: Beyond Journey's End"
                ))
            }
        }

        private static func installDemoSource(app: AppModel) async -> Int64? {
            guard let fixtures = PlayerDebugLauncher.fixtures else { return nil }
            let base = fixtures.absoluteString.hasSuffix("/") ? fixtures.absoluteString : fixtures.absoluteString + "/"
            let script = demoScript.replacingOccurrences(of: "__FIXTURES__", with: base)
            let data = Data(script.utf8)
            let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            let index = """
            [{"kind": "media", "id": "demo", "name": "Shiori Demo", "lang": "en", "type": "anime", "pkg": "en.demo",
              "versionName": "1.0.0", "versionCode": 1, "file": "demo.js", "sha256": "\(digest)", "hasSettings": true}]
            """
            guard let entry = try? MediaRepoParser.parse(Data(index.utf8), repository: repository).entries.first else {
                return nil
            }
            do {
                try await app.media.manager.install(script: data, entry: entry)
                await app.media.refresh()
                return entry.id
            } catch {
                return nil
            }
        }

        private static func seedLibrary(app: AppModel, sourceID: Int64) async {
            let database = app.database
            let titles = [
                DemoTitle(
                    url: "/watch/frieren",
                    name: "Frieren: Beyond Journey's End",
                    episodes: 10,
                    seen: 4,
                    at: 420_000
                ),
                DemoTitle(url: "/watch/apothecary", name: "The Apothecary Diaries", episodes: 24, seen: 9),
                DemoTitle(url: "/watch/dandadan", name: "Dandadan", episodes: 11, seen: 0),
                DemoTitle(url: "/watch/mushishi", name: "Mushishi", episodes: 26, seen: 26),
                DemoTitle(
                    url: "/watch/orb",
                    name: "Orb: On the Movements of the Earth",
                    episodes: 25,
                    seen: 2,
                    at: 900_000
                ),
            ]
            guard await (try? database.media(sourceID: sourceID, url: titles[0].url)) == nil else { return }
            for (index, title) in titles.enumerated() {
                await seed(title, hoursAgo: index * 26, sourceID: sourceID, database: database)
            }
        }

        private static func seed(_ title: DemoTitle, hoursAgo: Int, sourceID: Int64, database: AppDatabase) async {
            do {
                var record = MediaRecord(kind: .anime, sourceID: sourceID, url: title.url, title: title.name)
                record.description = "A demo title from the bundled Shiori Demo source."
                record.genre = "Adventure, Drama, Fantasy"
                guard let id = try await database.networkToLocalMedia(record).id else { return }
                let episodes = (1 ... title.episodes).map { number in
                    MediaEpisodeRecord(
                        mediaID: id,
                        url: "\(title.url)/\(number)",
                        name: "Episode \(number)",
                        episodeNumber: Double(number),
                        sourceOrder: number - 1
                    )
                }
                _ = try? await database.syncEpisodes(episodes, mediaID: id)
                let stored = await (try? database.episodes(mediaID: id)) ?? []
                let now = Millis.now - Millis(hoursAgo) * 3_600_000
                for episode in stored.prefix(title.seen) {
                    guard let episodeID = episode.id else { continue }
                    let progress = MediaProgress(
                        positionMs: 1_400_000,
                        durationMs: 1_440_000,
                        watchedMs: 60000,
                        markSeen: true
                    )
                    try? await database.saveProgress(episodeID: episodeID, progress, at: now - 60000)
                }
                if title.at > 0, let next = stored.dropFirst(title.seen).first?.id {
                    let progress = MediaProgress(positionMs: title.at, durationMs: 1_440_000, watchedMs: 60000)
                    try? await database.saveProgress(episodeID: next, progress, at: now)
                }
                try await database.setMediaFavorite(mediaID: id, true)
                if title.url == "/watch/frieren" {
                    try await database.setExternalIDs(mediaID: id, [MediaExternalProvider.anilist: "\(frierenAniList)"])
                }
            } catch {
                return
            }
        }

        private struct DemoTitle {
            let url: String
            let name: String
            let episodes: Int
            let seen: Int
            /// Position in the next episode, for Continue watching.
            var at: Int64 = 0
        }

        /// A tiny media source with fixed data; every episode plays the player fixtures.
        private static let demoScript = #"""
        var TITLES = [
          { id: "frieren", title: "Frieren: Beyond Journey's End", eps: 12, year: "2023" },
          { id: "apothecary", title: "The Apothecary Diaries", eps: 24, year: "2023" },
          { id: "dandadan", title: "Dandadan", eps: 12, year: "2024" },
          { id: "mushishi", title: "Mushishi", eps: 26, year: "2005" },
          { id: "orb", title: "Orb: On the Movements of the Earth", eps: 25, year: "2024" },
          { id: "lazarus", title: "Lazarus", eps: 13, year: "2025" }
        ];
        var SEASONS = [
          { id: "jjk", title: "Jujutsu Kaisen", eps: 24, year: "2020", anilist: 113415, mal: 40748 },
          { id: "jjk2", title: "Jujutsu Kaisen 2nd Season", eps: 23, year: "2023", anilist: 145064, mal: 51009,
            first: 25 }
        ];
        var SAGA = [{ id: "saga", title: "Demo Saga", eps: 8, year: "2022", parts: 2 }];
        var ALL = TITLES.concat(SEASONS).concat(SAGA);
        function item(t) { return { id: t.id, title: t.title, url: "/watch/" + t.id, type: "TV", year: t.year,
          genres: ["Adventure", "Drama", "Fantasy"], subCount: t.eps, dubCount: Math.max(1, t.eps - 4) }; }
        function find(url) { var id = String(url).split("/")[2];
          return ALL.filter(function (t) { return t.id === id; })[0] || TITLES[0]; }
        function getInfo() { return { name: "Shiori Demo", lang: "en", baseUrl: "https://demo.shiori.invalid",
          type: "anime", version: "1.0.0" }; }
        function getSettings() { return [
          { key: "quality", label: "Preferred quality", type: "enum", default: "auto",
            options: [{ value: "auto", label: "Auto" }, { value: "90p", label: "90p" }] },
          { key: "skipFiller", label: "Hide filler", type: "bool", default: false },
          { key: "token", label: "API key", type: "secret", default: "" }
        ]; }
        async function getHome() { return [
          { title: "Trending", id: "trending", items: TITLES.map(item) },
          { title: "New episodes", items: TITLES.slice(2).map(item) }
        ]; }
        async function getHomePage(rowId, page) { return page > 1 ? [] : TITLES.map(item); }
        async function search(query) { var q = String(query).toLowerCase();
          return ALL.filter(function (t) { return t.title.toLowerCase().indexOf(q) >= 0; }).map(item); }
        async function getDetail(url) { var t = find(url); var eps = [];
          for (var i = 1; i <= t.eps; i++) { var n = t.parts ? (i - 1) % (t.eps / t.parts) + 1 : (t.first || 1) + i - 1; eps.push({ id: t.id + n, number: n,
            title: i === 1 && !t.anilist ? "The Journey's End" : "Episode " + n, url: "/watch/" + t.id + "/" + (t.parts ? i : n),
            filler: i === 7 && !t.anilist }); }
          var d = item(t);
          d.description = "A demo title from the bundled Shiori Demo source. Every episode plays the player's "
            + "test clip, so the whole flow works offline.";
          d.status = "Finished"; d.studios = ["Demo Studio"]; d.episodes = eps; d.malId = t.mal || 52991;
          if (t.anilist) { d.anilistId = t.anilist; }
          return d; }
        async function getEpisodes(url) { return (await getDetail(url)).episodes; }
        async function getVideoSources(url) { return [
          { url: "__FIXTURES__clip.mp4", quality: "90p", container: "mp4", kind: "sub", label: "Demo server",
            subtitles: [{ url: "__FIXTURES__clip.vtt", lang: "en", label: "English", default: true }],
            skips: [{ type: "intro", start: 1, end: 4 }] },
          { url: "__FIXTURES__master.m3u8", container: "hls", kind: "sub", label: "Demo HLS",
            headers: { Referer: "https://demo.shiori.invalid/" } },
          { url: "__FIXTURES__clip.mp4", quality: "90p", container: "mp4", kind: "dub", label: "Demo dub" }
        ]; }
        """#
    }
#endif
