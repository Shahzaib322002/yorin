#if DEBUG
    import Foundation

    /// Screenshots of Discover (debug builds only, with `-uitest-media`):
    /// - `-uitest-discover` opens Browse › Discover; `-uitest-schedule` the Schedule, `-uitest-discover-grid` This
    ///   season's grid, `-uitest-catalog-info <AniList id>` an info page (Frieren by default);
    /// - `-uitest-search <query>` opens the Search tab with the query in the field.
    @MainActor
    enum DiscoverDebugSeed {
        static var searchQuery: String? {
            value(after: "-uitest-search")
        }

        static func run() async {
            let arguments = ProcessInfo.processInfo.arguments
            let wantsDiscover = [
                "-uitest-discover",
                "-uitest-schedule",
                "-uitest-discover-grid",
                "-uitest-catalog-info",
            ]
            .contains { arguments.contains($0) }
            if searchQuery != nil {
                MediaTabSwitch.request(.search)
            }
            guard wantsDiscover else { return }
            DiscoverPreferences.shared.browseSegment = 0
            MediaTabSwitch.request(.browse)
            try? await Task.sleep(for: .milliseconds(700))
            if arguments.contains("-uitest-schedule") {
                MediaTabSwitch.shared.requestedRoute = .schedule
            } else if arguments.contains("-uitest-discover-grid") {
                let (season, year) = AniListQueries.season(of: Date())
                MediaTabSwitch.shared.requestedRoute = .discoverGrid(
                    title: "This season",
                    query: CatalogQuery(sort: .popularity, season: season, year: year)
                )
            } else if arguments.contains("-uitest-catalog-info") {
                let id = value(after: "-uitest-catalog-info").flatMap(Int.init) ?? MediaDebugSeed.frierenAniList
                if let media = try? await AniListCatalogClient.shared.media(id: id) {
                    MediaTabSwitch.shared.requestedRoute = .catalogInfo(media)
                }
            }
        }

        private static func value(after flag: String) -> String? {
            let arguments = ProcessInfo.processInfo.arguments
            guard let index = arguments.firstIndex(of: flag), index + 1 < arguments.count,
                  !arguments[index + 1].hasPrefix("-") else { return nil }
            return arguments[index + 1]
        }
    }
#endif
