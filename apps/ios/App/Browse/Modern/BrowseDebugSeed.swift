#if DEBUG
    import CryptoKit
    import ExtensionRuntime
    import MangaCore
    import MangaData
    import UIKit

    /// Screenshots of Browse with manga (debug builds only): `-uitest-browse` installs three small sources serving
    /// Pepper&Carrot by David Revoy (CC BY 4.0, peppercarrot.com) in English, French and Spanish, pins the English
    /// one, reads one episode halfway for Continue reading, and opens Browse in Manga.
    /// - `-uitest-browse-style modern|traditional`, `-uitest-browse-cards …`, `-uitest-browse-size …` and
    ///   `-uitest-browse-hint` (BrowseStyleStore.applyDebugArguments) set the look;
    /// - `-uitest-browse-customize` opens Customize Browse.
    @MainActor
    enum BrowseDebugSeed {
        static let argument = "-uitest-browse"

        static var opensCustomize: Bool {
            ProcessInfo.processInfo.arguments.contains("-uitest-browse-customize")
        }

        private static let languages: [(code: String, color: UIColor)] = [
            ("en", UIColor(red: 0.95, green: 0.45, blue: 0.13, alpha: 1)),
            ("fr", UIColor(red: 0.25, green: 0.42, blue: 0.85, alpha: 1)),
            ("es", UIColor(red: 0.80, green: 0.20, blue: 0.35, alpha: 1)),
        ]

        static func runIfRequested(app: AppModel, preferences: AppPreferences) async {
            let arguments = ProcessInfo.processInfo.arguments
            BrowseStyleStore.applyDebugArguments()
            guard arguments.contains(argument) else { return }
            MediaModeStore.shared.select(.manga)
            var ids: [String: Int64] = [:]
            for language in languages {
                if let id = await install(language.code, color: language.color, app: app) {
                    ids[language.code] = id
                }
            }
            await app.refreshSources()
            preferences.enabledLanguages.formUnion(["en", "fr", "es"])
            if let english = ids["en"] {
                preferences.pinnedSources.insert(String(english))
                await seedHistory(sourceID: english, app: app)
            }
            if let french = ids["fr"] {
                preferences.lastUsedSource = french
            }
            MediaTabSwitch.request(.browse)
        }

        private static func install(_ lang: String, color: UIColor, app: AppModel) async -> Int64? {
            let script = Data(Self.script.replacingOccurrences(of: "__LANG__", with: lang).utf8)
            let digest = SHA256.hash(data: script).map { String(format: "%02x", $0) }.joined()
            let source = ExtensionSourceInfo(
                name: "Pepper&Carrot",
                lang: lang,
                id: "0",
                baseUrl: "https://www.peppercarrot.com"
            )
            let info = ExtensionInfo(
                name: "Pepper&Carrot", pkg: "\(lang).peppercarrot", versionCode: 1, versionName: "1.0", lang: lang,
                nsfw: false, api: 1, file: "\(lang).peppercarrot.js", sha256: digest, sources: [source]
            )
            do {
                let installed = try await app.extensions.install(
                    script: script,
                    info: info,
                    repository: URL(string: "https://demo.yorin.invalid/index.json")!,
                    icon: icon(lang.uppercased(), color: color)
                )
                return installed.sources.first?.id
            } catch {
                return nil
            }
        }

        /// A rounded square in the language's colour with a carrot and the language code.
        private static func icon(_ label: String, color: UIColor) -> Data? {
            let size = CGSize(width: 128, height: 128)
            let image = UIGraphicsImageRenderer(size: size).image { _ in
                let top = color.withAlphaComponent(1)
                let gradient = CGGradient(
                    colorsSpace: CGColorSpaceCreateDeviceRGB(),
                    colors: [top.cgColor, top.withAlphaComponent(0.7).cgColor] as CFArray,
                    locations: [0, 1]
                )
                let context = UIGraphicsGetCurrentContext()
                if let gradient {
                    context?.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 128, y: 128), options: [])
                }
                let carrot = "🥕" as NSString
                carrot.draw(at: CGPoint(x: 30, y: 14), withAttributes: [.font: UIFont.systemFont(ofSize: 62)])
                let text = label as NSString
                let attributes: [NSAttributedString.Key: Any] = [
                    .font: UIFont.systemFont(ofSize: 30, weight: .heavy),
                    .foregroundColor: UIColor.white,
                ]
                let width = text.size(withAttributes: attributes).width
                text.draw(at: CGPoint(x: (128 - width) / 2, y: 82), withAttributes: attributes)
            }
            return image.pngData()
        }

        /// "The Potion Contest" read up to page 4 of 10, so Continue reading has a title.
        private static func seedHistory(sourceID: Int64, app: AppModel) async {
            guard let source = app.catalog(id: sourceID),
                  let page = try? await source.popular(page: 1) else { return }
            for (index, sManga) in page.mangas.prefix(2).enumerated() {
                do {
                    let manga = try await app.database.networkToLocalManga(sManga, source: sourceID)
                    let chapter = SChapter(
                        url: sManga.url,
                        name: sManga.author ?? "Episode",
                        dateUpload: 0,
                        chapterNumber: 1,
                        scanlator: nil
                    )
                    _ = try await app.database.syncChapters([chapter], manga: manga)
                    guard let mangaID = manga.id,
                          let stored = try await app.database.chapters(mangaID: mangaID).first,
                          let chapterID = stored.id else { continue }
                    _ = try await app.database.setProgress(
                        chapterID: chapterID,
                        lastPageRead: 3 + index,
                        pagesLeft: 5,
                        read: false
                    )
                    try await app.database.recordRead(chapterID: chapterID, at: Millis.now - Millis(index) * 3_600_000)
                    if index == 0 {
                        try await app.database.setFavorite(mangaID: mangaID, true)
                    }
                } catch {
                    continue
                }
            }
        }

        /// One source per language; each episode is a title with one chapter of its pages.
        private static let script = #"""
        var EPISODES = [["ep01_Potion-of-Flight",4],["ep02_Rainbow-potions",6],["ep03_The-secret-ingredients",8],
          ["ep04_Stroke-of-genius",8],["ep05_Special-holiday-episode",5],["ep06_The-Potion-Contest",10],
          ["ep07_The-Wish",6],["ep08_Pepper-s-Birthday-Party",7],["ep09_The-Remedy",8],["ep10_Summer-Special",6],
          ["ep11_The-Witches-of-Chaosah",7],["ep12_Autumn-Clearout",8],["ep13_The-Pyjama-Party",7],
          ["ep14_The-Dragon-s-Tooth",7],["ep15_The-Crystal-Ball",9],["ep16_The-Sage-of-the-Mountain",7],
          ["ep17_A-Fresh-Start",8],["ep18_The-Encounter",8],["ep19_Pollution",8],["ep20_The-Picnic",7],
          ["ep21_The-Magic-Contest",8],["ep22_The-Voting-System",11],["ep23_Take-a-Chance",8],
          ["ep24_The-Unity-Tree",8],["ep25_There-are-no-Shortcuts",10],["ep26_Books-Are-Great",7],
          ["ep27_Coriander-s-Invention",7],["ep28_The-Festivities",10],["ep29_Destroyer-of-Worlds",9],
          ["ep30_Need-a-Hug",7],["ep31_The-Fight",8],["ep32_The-Battlefield",8],["ep33_Spell-of-War",9],
          ["ep34_The-Knighting-of-Shichimi",11],["ep35_The-Reflection",13],["ep36_The-Surprise-Attack",16],
          ["ep37_The-Tears-of-the-Phoenix",9],["ep38_The-Healer",9],["ep39_The-Tavern",12]];
        var LANG = "__LANG__";
        var BASE = "https://www.peppercarrot.com/0_sources/";
        var POPULAR = [5, 10, 20, 27, 0, 13, 33, 7, 36, 14, 1, 24, 30, 2, 18, 25, 38, 11, 3, 22];
        function two(n) { return n < 10 ? "0" + n : "" + n; }
        function title(name) { var t = name.split("_").slice(1).join(" ").replace(/-s-/g, "'s ").replace(/-/g, " ");
          return t.charAt(0).toUpperCase() + t.slice(1); }
        function image(i, p) { return BASE + EPISODES[i][0] + "/low-res/" + LANG +
          "_Pepper-and-Carrot_by-David-Revoy_E" +
          two(i + 1) + "P" + two(p) + ".jpg"; }
        function manga(i) { return { url: "/" + i, title: title(EPISODES[i][0]), author: "Episode " + (i + 1),
          artist: "David Revoy", description: "Pepper&Carrot by David Revoy, CC BY 4.0 (peppercarrot.com).",
          genre: "Fantasy, Comedy", status: 2, thumbnail_url: image(i, 1), update_strategy: 0, initialized: true }; }
        function index(url) { return parseInt(String(url).replace("/", ""), 10) || 0; }
        function page(list, n) { return { mangas: list.slice((n - 1) * 20, n * 20).map(manga),
          hasNextPage: list.length > n * 20 }; }
        var __extension = { default: {
          api: 1,
          sources: [{}],
          describe: function (i) { return JSON.stringify({ name: "Pepper&Carrot", lang: LANG,
            baseUrl: "https://www.peppercarrot.com", supportsLatest: true, versionId: 1, id: null,
            client: { userAgent: null, headers: {}, rateLimits: [] }, preferences: [] }); },
          invoke: function (i, method, raw, cb) {
            var args = typeof raw === "string" ? JSON.parse(raw) : raw;
            var all = EPISODES.map(function (e, k) { return k; });
            if (method === "getPopularManga") {
              var rest = all.filter(function (k) { return POPULAR.indexOf(k) < 0; });
              cb(null, JSON.stringify(page(POPULAR.concat(rest), args[0])));
            } else if (method === "getLatestUpdates") {
              cb(null, JSON.stringify(page(all.slice().reverse(), args[0])));
            } else if (method === "getSearchManga") {
              var q = String(args[1]).toLowerCase();
              var found = all.filter(function (k) { return title(EPISODES[k][0]).toLowerCase().indexOf(q) >= 0; });
              cb(null, JSON.stringify(page(found, args[0])));
            } else if (method === "getMangaUpdate") {
              var k = index(args[0].url);
              cb(null, JSON.stringify({ manga: manga(k), chapters: [{ url: "/" + k, name: "Episode " + (k + 1),
                date_upload: 0, chapter_number: k + 1, scanlator: null }] }));
            } else if (method === "getPageList") {
              var e = index(args[0].url), pages = [];
              for (var p = 1; p <= EPISODES[e][1]; p++) {
                pages.push({ index: p - 1, url: "", imageUrl: image(e, p) });
              }
              cb(null, JSON.stringify(pages));
            } else if (method === "getImageUrl") {
              cb(null, JSON.stringify(args[0].imageUrl));
            } else if (method === "getFilterList") {
              cb(null, "[]");
            } else { cb("unsupported " + method, null); }
          },
          rateLimitFor: function () { return null; },
          cookiesFor: function () { return "[]"; }
        } };
        """#
    }
#endif
