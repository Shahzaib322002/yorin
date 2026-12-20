#if DEBUG
    import ExtensionRuntime
    import Foundation
    import NovelRuntime

    /// For the simulator and screenshots (debug builds only, no network): `-uitest-sources <scene>` fills the Sources
    /// page with the approved boards' sample data. Scenes: `home` (the page), `add` (the Add sheet with a repo),
    /// `big` (a 412-source repo), `detail` (a source's sheet) and `empty` (first run); `-uitest-sources-tab
    /// <all|manga|anime|moviesTV|novels|books>` picks the kind chip. Open the page with `-uitest-novels
    /// -uitest-novels-route extensions`.
    enum SourcesDebugSample {
        /// `-uitest-sources-open settings|repo`: opens Settings › Sources (`settings`) or its first repository page
        /// (`repo`), on the sample data of `-uitest-sources home`. Needs no other flag.
        static var open: String? {
            let arguments = ProcessInfo.processInfo.arguments
            guard let index = arguments.firstIndex(of: "-uitest-sources-open"),
                  index + 1 < arguments.count else { return nil }
            return arguments[index + 1]
        }

        /// Runs once from the root view: switches to Settings and pushes Settings › Sources.
        @MainActor
        static func openRequested() async {
            // `-uitest-sources-mode manga|anime|moviesTV|novels` switches mode and opens Browse.
            let arguments = ProcessInfo.processInfo.arguments
            if let index = arguments.firstIndex(of: "-uitest-sources-mode"), index + 1 < arguments.count,
               let mode = MediaMode(rawValue: arguments[index + 1]) {
                try? await Task.sleep(for: .milliseconds(1500))
                _ = MediaModeStore.shared.select(mode)
                MediaTabSwitch.request(.browse)
            }
            guard open != nil else { return }
            try? await Task.sleep(for: .milliseconds(1500))
            MediaTabSwitch.request(.settings)
            try? await Task.sleep(for: .milliseconds(600))
            // `settings-anime` opens the page on the Anime section.
            MediaTabSwitch.shared.requestedRoute = .manageSources(open == "settings-anime" ? .anime : .manga)
        }

        static var scene: String? {
            let arguments = ProcessInfo.processInfo.arguments
            guard let index = arguments.firstIndex(of: "-uitest-sources"),
                  index + 1 < arguments.count else { return nil }
            return arguments[index + 1]
        }

        static var tab: ExtensionsTab? {
            let arguments = ProcessInfo.processInfo.arguments
            guard let index = arguments.firstIndex(of: "-uitest-sources-tab"),
                  index + 1 < arguments.count else { return nil }
            return ExtensionsTab(rawValue: arguments[index + 1])
        }

        static var enabled: Bool {
            scene != nil
        }

        private static func health(_ facts: SourceHealthWords.Facts) -> SourceHealthLine {
            SourceHealthWords.line(facts)
        }

        static var installed: [SourceListItem] {
            if scene == "empty" {
                return []
            }
            var items: [SourceListItem] = [
                .init(
                    id: "js:ex", target: .manga(entryID: "js:ex"), name: "Example Scans", detail: "English",
                    badge: "MANGA", iconURL: nil, tabs: [.manga], health: health(.init(
                        status: .healthy,
                        hasUpdate: true
                    )),
                    sourceIDs: [1], repository: "https://example.org/manga/index.min.json", version: "v1.4.2"
                ),
                .init(
                    id: "js:nf", target: .manga(entryID: "js:nf"), name: "Nightfall Comics", detail: "English",
                    badge: "MANGA", iconURL: nil, tabs: [.manga],
                    health: health(.init(status: .needsCloudflare)),
                    sourceIDs: [2], repository: "https://example.org/manga/index.min.json", version: "v1.4.2"
                ),
                .init(
                    id: "media:3", target: .media(3), name: "Example Anime", detail: "English · sub and dub",
                    badge: "ANIME", iconURL: nil, tabs: [.anime], health: health(.init(status: .healthy)),
                    sourceIDs: [3], repository: "https://example.org/media/media.json", version: "v2.0"
                ),
                .init(
                    id: "addon:s", target: .addon(key: "s"), name: "Streams add-on", detail: "Movies & TV · 3 catalogs",
                    badge: "ADD-ON", iconURL: nil, tabs: [.anime, .moviesTV], health: health(.init(status: .healthy))
                ),
                .init(
                    id: "novel:w", target: .novel(sourceID: 5, pluginID: "w"), name: "Web Novel Hub", detail: "English",
                    badge: "NOVEL", iconURL: nil, tabs: [.novels], health: health(.init(status: .degraded)),
                    sourceIDs: [5], repository: "https://example.org/novels/plugins.json", version: "v3.1"
                ),
                .init(
                    id: "book:h", target: .bookServer(6), name: "Home library", detail: "Books · OPDS · signed in",
                    badge: "SERVER", iconURL: nil, tabs: [.books], health: health(.init(status: .healthy))
                ),
                .init(
                    id: "addon:p", target: .addon(key: "p"), name: "Private add-on", detail: "Movies & TV",
                    badge: "ADD-ON", iconURL: nil, tabs: [.anime, .moviesTV], health: health(.init(needsLink: true))
                ),
                .init(
                    id: "jellyfin:l", target: .jellyfin(7), name: "Living room",
                    detail: "Jellyfin · 1,204 movies, 88 shows",
                    badge: "SERVER", iconURL: nil, tabs: [.anime, .moviesTV], health: health(.init(status: .healthy))
                ),
                .init(
                    id: "jellyfin:o", target: .jellyfin(8), name: "Office NAS", detail: "Jellyfin",
                    badge: "SERVER", iconURL: nil, tabs: [.anime, .moviesTV], health: health(.init(unreachable: true))
                ),
            ]
            for index in 0 ..< 14 {
                items.append(.init(
                    id: "js:filler\(index)", target: .manga(entryID: "js:filler\(index)"),
                    name: "Sample Source \(index + 1)", detail: "English", badge: "MANGA", iconURL: nil, tabs: [.manga],
                    health: health(.init(status: .healthy)), sourceIDs: [Int64(100 + index)]
                ))
            }
            return items
        }

        static func entry(_ name: String, lang: String, repository: String, index: Int) -> AvailableItem {
            let url = URL(string: repository) ?? URL(fileURLWithPath: "/")
            let info = ExtensionInfo(
                name: name, pkg: "sample.\(index)", versionCode: 1, versionName: "1.\(index % 9)", lang: lang,
                nsfw: false, api: 1, file: "x.js", sha256: "00", icon: nil, sources: []
            )
            return AvailableItem(
                SourceEntry(origin: .javaScript(info, repository: url)), installed: false, hasUpdate: false
            )
        }

        static var available: [AvailableItem] {
            let repo = "https://example.org/manga/index.json"
            var items = [
                entry("Moonlit Manga", lang: "en", repository: repo, index: 1),
                entry("Kumo Reader", lang: "ja", repository: repo, index: 2),
                entry("Riverside Anime", lang: "en", repository: repo, index: 3),
                entry("Lantern Novels", lang: "en", repository: repo, index: 4),
            ]
            for index in 0 ..< 138 {
                items.append(entry(
                    "Archive \(index + 1)",
                    lang: index % 3 == 0 ? "ja" : "en",
                    repository: repo,
                    index: 10 + index
                ))
            }
            return items
        }

        static var updates: [AvailableItem] {
            available.prefix(3).map { item in
                var item = item
                item.installed = true
                item.hasUpdate = true
                return item
            }
        }

        static var repos: [SourceRepoItem] {
            [
                .init(
                    url: "https://example.org/manga/index.json",
                    name: "Example Repo",
                    kind: .mangaRepo,
                    offered: 100,
                    installed: 9,
                    signed: true
                ),
                .init(
                    url: "https://example.org/media/media.json",
                    name: "Media Repo",
                    kind: .mediaRepo,
                    offered: 20,
                    installed: 4,
                    signed: true
                ),
                .init(
                    url: "https://example.org/novels/plugins.json",
                    name: "Novel Plugins",
                    kind: .novelRepo,
                    offered: 14,
                    installed: 2,
                    signed: nil
                ),
                .init(
                    url: "https://example.org/plugins/repo.json",
                    name: "Example Plugins",
                    kind: .skystreamRepo,
                    offered: 8,
                    installed: 3,
                    signed: nil
                ),
            ]
        }

        /// The Add sheet's repo: 142 sources in English and Japanese, more in other languages.
        static var addItems: [AvailableItem] {
            let repo = "https://example.org/manga/index.min.json"
            let names = [
                ("Moonlit Manga", "en"), ("Kumo Reader", "ja"), ("Paper Lantern", "en"), ("Tidewater Comics", "en"),
                ("Yoru Scans", "ja"), ("Blue Hour", "en"),
            ]
            var items = names.enumerated().map { index, pair in
                var item = entry(pair.0, lang: pair.1, repository: repo, index: index)
                item.popular = index < 3
                return item
            }
            for index in 0 ..< 12 {
                items.append(entry(
                    "Sample \(index + 1)",
                    lang: index % 2 == 0 ? "en" : "ja",
                    repository: repo,
                    index: 20 + index
                ))
            }
            for (index, lang) in ["de", "fr", "es", "it", "ko", "pt", "ru", "tr", "id", "vi", "th", "pl", "ar", "zh"]
                .enumerated() {
                items.append(entry("World \(lang.uppercased())", lang: lang, repository: repo, index: 40 + index))
            }
            return items
        }

        @MainActor static var bigState: SourcePickState {
            let state = SourcePickState()
            state.ticked = Set(bigItems.filter(\.popular).map(\.id))
            return state
        }

        /// The big repo of the board: 412 novel plugins.
        static var bigItems: [AvailableItem] {
            let repo = URL(string: "https://example.org/novels/plugins.json") ?? URL(fileURLWithPath: "/")
            let names = ["Lantern Novels", "Quiet Pages", "Dawn Library", "Fable Archive", "Ink Harbor"]
            let langs = [
                ("en", 134),
                ("ja", 61),
                ("zh", 58),
                ("es", 40),
                ("de", 30),
                ("fr", 28),
                ("ko", 24),
                ("pt", 20),
                ("ru", 17),
            ]
            var items: [AvailableItem] = []
            var number = 0
            for (lang, count) in langs {
                for index in 0 ..< count {
                    let name = index < names.count && lang == "en" ? names[index] : "Plugin \(number + 1)"
                    let entry = NovelRepoEntry(
                        repository: repo, pluginID: "p\(number)", name: name, site: "", lang: lang, version: "1.0",
                        scriptURL: repo, iconURL: nil
                    )
                    var item = AvailableItem(entry, installed: lang == "en" && index > 130, hasUpdate: false)
                    item.popular = lang == "en" && index < 3
                    items.append(item)
                    number += 1
                }
            }
            return items
        }
    }
#endif
