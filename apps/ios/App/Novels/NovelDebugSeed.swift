#if DEBUG
    import Foundation
    import MangaData
    import NovelCore

    /// For the simulator and screenshots (debug builds only, no network):
    /// - `-uitest-novels` turns Novels on and switches to it; `-uitest-novels-epub <path>` imports that EPUB first;
    /// - `-uitest-novels-browse` selects the Browse tab, `-uitest-novels-book` opens a book's sheet there and
    ///   `-uitest-novels-findcopy` its Find a copy (network);
    /// - `-uitest-novels-gutenberg` opens Project Gutenberg's list, `-uitest-novels-gutenberg-add <number>` adds that
    ///   book (network);
    /// - `-uitest-novels-detail` opens the imported book's page, `-uitest-novels-reader` its reader (chapter number
    ///   from `-uitest-novels-chapter <n>`, default 1);
    /// - `-uitest-novels-downloadread` opens a plugin novel with no chapters that offers book files (its page shows
    ///   "Download & read");
    /// - `-uitest-novels-settings <path>` installs a plugin script and opens its source (`-settings-open`: the sheet);
    /// - `-uitest-novels-theme paper|sepia|night|black`, `-uitest-novels-layout paged|scroll` and
    ///   `-uitest-novels-follow` (follow the system appearance) set the reader's settings; in the reader
    ///   `-uitest-novels-sheet <text|page|colours|content|reading|profiles>` opens the settings sheet and
    ///   `-uitest-novels-readaloud` starts read aloud;
    /// - `-uitest-novels-seed` adds a long-titled web novel with 120 chapters (`longweb`), a MOBI book (`other`), a
    /// book
    ///   whose file is gone (`missing`) and, with `-uitest-novels-pdf <path>`, a PDF (`pdf`); `-uitest-novels-open
    /// <key>`
    ///   opens one of them (`-uitest-novels-open-reader` its first chapter);
    /// - `-uitest-novels-tab library|recents|browse|search` selects a tab and `-uitest-novels-route
    /// sources|extensions|extensions-manga|extensions-anime|gutenberg`
    ///   pushes a page.
    @MainActor
    enum NovelDebugSeed {
        // swiftlint:disable:next cyclomatic_complexity function_body_length
        static func runIfRequested(app: AppModel) async {
            let arguments = ProcessInfo.processInfo.arguments
            guard arguments.contains("-uitest-novels") else { return }
            NSLog("NOVSEED start")
            let modes = MediaModeStore.shared
            modes.novelsEnabled = true
            modes.select(.novels)
            var settings = NovelReaderSettingsStore.global()
            if let theme = value("-uitest-novels-theme", arguments), NovelReaderSettings.themes.contains(theme) {
                settings.theme = theme
            }
            if let layout = value("-uitest-novels-layout", arguments), NovelReaderSettings.modes.contains(layout) {
                settings.mode = layout
            }
            settings.followSystem = arguments.contains("-uitest-novels-follow")
            NovelReaderSettingsStore.save(settings, novelID: 0, perTitle: false)

            var novelID: Int64?
            if let path = value("-uitest-novels-epub", arguments) {
                NSLog("NOVSEED importing \(path) exists=\(FileManager.default.fileExists(atPath: path))")
                do {
                    let imported = try await NovelImporter.importBook(
                        at: URL(fileURLWithPath: path),
                        database: app.database,
                        books: app.novels.books
                    )
                    novelID = imported.novelID
                    modes.libraryChanged()
                } catch {
                    NSLog("NOVSEED import failed \(error)")
                }
            }
            NSLog("NOVSEED epub done \(String(describing: novelID))")
            if arguments.contains("-uitest-novels-seed") {
                let seeded = await seedLibrary(app: app, pdf: value("-uitest-novels-pdf", arguments))
                NSLog("NOVSEED seeded \(seeded)")
                modes.libraryChanged()
                if let key = value("-uitest-novels-open", arguments) {
                    novelID = seeded[key]
                    try? await Task.sleep(for: .milliseconds(800))
                    if let id = novelID {
                        MediaTabSwitch.shared.requestedRoute = .novel(id: id)
                    }
                    if arguments.contains("-uitest-novels-open-reader"), let id = novelID {
                        try? await Task.sleep(for: .milliseconds(800))
                        if let chapter = await (try? app.database.novelChapters(novelID: id))?.first,
                           let cid = chapter.id {
                            MediaTabSwitch.shared.requestedRoute = .novelReader(novelID: id, chapterID: cid)
                        }
                    }
                    novelID = nil
                }
            }
            if let tab = value("-uitest-novels-tab", arguments) {
                let tabs: [String: RootView.Tab] = [
                    "library": .library, "recents": .recents, "browse": .browse, "search": .search,
                ]
                try? await Task.sleep(for: .milliseconds(800))
                if let target = tabs[tab] {
                    MediaTabSwitch.request(target)
                }
            }
            if let route = value("-uitest-novels-route", arguments) {
                try? await Task.sleep(for: .milliseconds(1200))
                switch route {
                case "sources": MediaTabSwitch.shared.requestedRoute = .novelSources
                case "extensions": MediaTabSwitch.shared.requestedRoute = .extensions(.all)
                case "extensions-manga": MediaTabSwitch.shared.requestedRoute = .extensions(.manga)
                case "extensions-anime": MediaTabSwitch.shared.requestedRoute = .extensions(.anime)
                default: MediaTabSwitch.shared.requestedRoute = .gutenberg
                }
            }
            if arguments.contains("-uitest-novels-browse") || arguments.contains("-uitest-novels-book")
                || arguments.contains("-uitest-novels-findcopy") || arguments.contains("-uitest-novels-addserver") {
                try? await Task.sleep(for: .milliseconds(800))
                MediaTabSwitch.request(.browse)
            }
            if arguments.contains("-uitest-novels-gutenberg") {
                try? await Task.sleep(for: .milliseconds(800))
                MediaTabSwitch.shared.requestedRoute = .gutenberg
            }
            // Adds that Project Gutenberg book as the sheet's button would (real network, one book).
            if let number = value("-uitest-novels-gutenberg-add", arguments).flatMap(Int.init) {
                let entry = BookEntry(gutenberg: Gutenberg.Entry(number: number, title: "Book \(number)"))
                let model = BookPublicationModel(entry: entry, context: .gutenberg)
                await model.load(app: app)
                await model.add(app: app)
                novelID = model.novelID
            }
            if arguments.contains("-uitest-novels-bookfiles-open") || arguments
                .contains("-uitest-novels-downloadread") {
                novelID = await seedBookFilesNovel(app: app)
            }
            // `-uitest-novels-settings <plugin-settings.js>` installs that plugin and opens its source;
            // with `-uitest-novels-settings-open` the Settings sheet opens too.
            if let path = value("-uitest-novels-settings", arguments),
               let script = FileManager.default.contents(atPath: path),
               let id = await app.novels.installDebugPlugin(
                   script: script,
                   pluginID: "example-settings",
                   name: "Example Settings"
               ) {
                _ = await app.novels.settingDefinitions(sourceID: id)
                try? await Task.sleep(for: .milliseconds(800))
                MediaTabSwitch.shared.requestedRoute = .novelSource(id: id)
            }
            guard let novelID else { return }
            if arguments.contains("-uitest-novels-detail") || arguments.contains("-uitest-novels-reader")
                || arguments.contains("-uitest-novels-bookfiles-open") || arguments
                .contains("-uitest-novels-downloadread") {
                try? await Task.sleep(for: .milliseconds(800))
                MediaTabSwitch.shared.requestedRoute = .novel(id: novelID)
            }
            if arguments.contains("-uitest-novels-reader") {
                try? await Task.sleep(for: .milliseconds(800))
                let chapters = await (try? app.database.novelChapters(novelID: novelID)) ?? []
                let number = value("-uitest-novels-chapter", arguments).flatMap(Int.init) ?? 1
                if let chapter = chapters.indices.contains(number - 1) ? chapters[number - 1] : chapters.first,
                   let id = chapter.id {
                    MediaTabSwitch.shared.requestedRoute = .novelReader(novelID: novelID, chapterID: id)
                }
            }
        }

        /// A plugin novel with no network, for the "Download book" sheet (see `NovelBookFilesModel.debugPreview`).
        private static func seedBookFilesNovel(app: AppModel) async -> Int64? {
            var record = NovelRecord(
                sourceID: NovelIDs.lnreaderSourceID(pluginID: "example-bookfiles"),
                url: "novel/short-tale",
                title: "A Short Tale"
            )
            record.author = "Ada Example"
            guard let stored = try? await app.database.networkToLocalNovel(record),
                  let id = stored.id else { return nil }
            try? await app.database.setNovelFavorite(novelID: id, true)
            MediaModeStore.shared.libraryChanged()
            return id
        }

        /// Library rows for screenshots: no network, files written in place.
        private static func seedLibrary(app: AppModel, pdf: String?) async -> [String: Int64] {
            var ids: [String: Int64] = [:]
            func add(_ key: String, _ record: NovelRecord) async -> Int64? {
                guard let stored = try? await app.database.networkToLocalNovel(record), let id = stored.id else {
                    return nil
                }
                try? await app.database.setNovelFavorite(novelID: id, true)
                ids[key] = id
                return id
            }
            var web = NovelRecord(
                sourceID: NovelIDs.lnreaderSourceID(pluginID: "example-seed"),
                url: "novel/long",
                title: "The Unreasonably Long and Winding Chronicle of the Lantern Keeper's Apprentice and the Seven Silent Bells"
            )
            web.author = "Ada Example"
            web.description = String(
                repeating: "A long summary sentence that keeps going to test wrapping. ",
                count: 12
            )
            web.genre = "Fantasy, Adventure, Slice of life, Mystery, Historical"
            web.status = 1
            web.initialized = true
            if let id = await add("longweb", web) {
                let rows = (1 ... 120).map { number in
                    NovelChapterRecord(
                        novelID: id,
                        url: "chapter/\(number)",
                        name: number == 3
                            ? "Chapter 3: A chapter title that is much too long to fit on one line of a phone"
                            : "Chapter \(number)",
                        number: Double(number)
                    )
                }
                _ = try? await app.database.syncNovelChapters(rows, novelID: id)
                if let list = try? await app.database.novelChapters(novelID: id) {
                    try? await app.database.setNovelChaptersRead(chapterIDs: list.prefix(5).compactMap(\.id), true)
                }
            }
            let folder = NovelFiles.books
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            var other = NovelRecord(
                kind: .book,
                sourceID: NovelIDs.localSourceID,
                url: "sha256:seedmobi",
                title: "A Mobi Book"
            )
            other.author = "Ben Example"
            other.filePath = "books/seedmobi.mobi"
            other.fileSHA256 = "seedmobi"
            other.initialized = true
            try? Data("MOBI".utf8).write(to: folder.appendingPathComponent("seedmobi.mobi"))
            _ = await add("other", other)
            var missing = NovelRecord(
                kind: .book,
                sourceID: NovelIDs.localSourceID,
                url: "sha256:seedgone",
                title: "Book with a missing file"
            )
            missing.filePath = "books/seedgone.epub"
            missing.fileSHA256 = "seedgone"
            missing.initialized = true
            _ = await add("missing", missing)
            if let pdf, let imported = try? await NovelImporter.importBook(
                at: URL(fileURLWithPath: pdf), database: app.database, books: app.novels.books
            ) {
                ids["pdf"] = imported.novelID
            }
            return ids
        }

        private static func value(_ name: String, _ arguments: [String]) -> String? {
            arguments.firstIndex(of: name).flatMap { arguments.indices.contains($0 + 1) ? arguments[$0 + 1] : nil }
        }
    }
#endif
