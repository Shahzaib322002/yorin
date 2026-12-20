#if DEBUG
    import MangaCore
    import MangaData
    import SourceRuntime

    extension AppModel {
        /// Simulator reviews of a Mihon extension on this iPhone as a normal source (docs/ios-on-device-extensions.md):
        /// `sources` Settings › Sources › Manga, `manga` its Browse list, `search` a search, `global` the global
        /// search, `detail` its first title, `reader`
        /// that title's first chapter.
        func openLocalExtensionDemo(_ arguments: [String]) async {
            guard let id = localExtensions.sourceIDs.sorted().first, let source = source(id: id) else { return }
            DiscoverPreferences.shared.onboarded = true
            DiscoverPreferences.shared.chipCoachShown = true
            MediaModeStore.shared.featureEnabled = true
            MediaModeStore.shared.select(.manga)
            if arguments.contains("sources") {
                MediaTabSwitch.request(.settings)
                try? await Task.sleep(for: .milliseconds(800))
                MediaTabSwitch.shared.requestedRoute = .mangaSources
                return
            }
            MediaTabSwitch.request(.browse)
            try? await Task.sleep(for: .milliseconds(800))
            if arguments.contains("manga") {
                MediaTabSwitch.shared.requestedRoute = .source(id: id, listing: .popular)
            } else if arguments.contains("search") {
                MediaTabSwitch.shared.requestedRoute = .source(id: id, listing: .search("Example"))
            } else if arguments.contains("global") {
                MediaTabSwitch.shared.requestedRoute = .globalSearch(query: "Example")
            } else if arguments.contains("detail") || arguments.contains("reader") {
                guard let first = try? await source.popular(page: 1).mangas.first,
                      let record = try? await database.networkToLocalManga(first, source: id),
                      let mangaID = record.id,
                      let update = try? await source.mangaUpdate(
                          first,
                          chapters: [],
                          fetchDetails: true,
                          fetchChapters: true
                      )
                else { return }
                _ = try? await database.syncChapters(update.chapters, manga: record)
                if arguments.contains("reader"),
                   let chapter = try? await database.chapters(mangaID: mangaID).last, let chapterID = chapter.id {
                    MediaTabSwitch.shared.requestedRoute = .reader(mangaID: mangaID, chapterID: chapterID)
                } else {
                    MediaTabSwitch.shared.requestedRoute = .manga(id: mangaID)
                }
            }
        }
    }
#endif
