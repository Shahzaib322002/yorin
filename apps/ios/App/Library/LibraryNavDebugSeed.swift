#if DEBUG
    import MangaCore
    import MangaData
    import SwiftUI

    /// For screenshots of the library's category layouts (`-uitest-libnav-seed`, debug builds only): a library of
    /// generated covers in four categories, a few series being read, and the layout from `-uitest-libnav-layout
    /// sections|tabs|titleOnly`. `-uitest-libnav-scrolled` starts the library scrolled to the bottom.
    @MainActor
    enum LibraryNavDebugSeed {
        static let argument = "-uitest-libnav-seed"
        /// A source no extension has, so the seeded series never fetch anything.
        static let sourceID: Int64 = 7_770_003

        static var scrolled: Bool {
            ProcessInfo.processInfo.arguments.contains("-uitest-libnav-scrolled")
        }

        static func runIfRequested(app: AppModel, preferences: AppPreferences) async {
            let arguments = ProcessInfo.processInfo.arguments
            guard arguments.contains(argument) else { return }
            if let index = arguments.firstIndex(of: "-uitest-libnav-layout"), index + 1 < arguments.count,
               let layout = LibraryCategoryLayout(rawValue: arguments[index + 1]) {
                preferences.categoryLayout = layout
            }
            do {
                try await seed(app)
            } catch {
                print("Library layout seed failed: \(error)")
            }
        }

        private static func seed(_ app: AppModel) async throws {
            guard try await app.database.categories().filter({ $0.id != CategoryRecord.defaultID }).isEmpty else {
                return
            }
            let shelves: [(name: String, titles: [String])] = [
                ("Reading", (1 ... 14).map { "Reading \($0)" }),
                ("Plan to read", (1 ... 9).map { "Planned \($0)" }),
                ("Completed", (1 ... 6).map { "Done \($0)" }),
                ("Webtoons", (1 ... 5).map { "Webtoon \($0)" }),
            ]
            var index = 0
            for shelf in shelves {
                let category = try await app.database.createCategory(named: shelf.name)
                for title in shelf.titles {
                    index += 1
                    let cover = try LibraryTrackingDebugSeed.coverFile(
                        title, hue: CGFloat(index % 12) / 12, name: "libnav-\(index)"
                    )
                    let manga = try await app.database.networkToLocalManga(
                        SManga(url: "libnav-seed/\(index)", title: title, thumbnailURL: cover.absoluteString,
                               initialized: true),
                        source: sourceID
                    )
                    guard let id = manga.id else { continue }
                    // A few series being read, for Continue reading.
                    if shelf.name == "Reading", index <= 5 {
                        _ = try await app.database.syncChapters(
                            (1 ... 3).map { SChapter(url: "libnav-seed/\(index)/\($0)", name: "Chapter \($0)") },
                            manga: manga
                        )
                        let chapters = try await app.database.chapters(mangaID: id)
                        if let first = chapters.max(by: { $0.sourceOrder < $1.sourceOrder }), let chapterID = first.id {
                            try await app.database.setRead(chapterIDs: [chapterID], true)
                            try await app.database.recordRead(chapterID: chapterID, at: .now - Millis(index) * 60000)
                        }
                    }
                    // After the chapters (syncing writes the manga row back), and categories after favoriting,
                    // which clears them.
                    try await app.database.setFavorite(mangaID: id, true)
                    if let categoryID = category.id {
                        try await app.database.setCategories(mangaIDs: [id], categoryIDs: [categoryID])
                    }
                }
            }
            // No loose series, so Default stays away and the first page is the long Reading shelf.
        }
    }
#endif
