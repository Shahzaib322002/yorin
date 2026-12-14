#if DEBUG
    import AixRuntime
    import Foundation
    import MangaCore
    import MangaData
    import UIKit

    /// Debug-only manga data for screenshots (`-tvSeed`): made-up titles, a made-up source that answers from memory,
    /// and page images drawn on the device. No real source, site, repository or title.
    ///
    /// - `-tvMangaNoSources` starts with no source installed (the first-run pages).
    /// - `-tvSection manga` is the section; `manga-browse`, `manga-source`, `manga-repo` and `manga-title` open those
    ///   pages (`-tvPage manga-add-repo` with `manga-browse` opens the add form). `-tvMangaKind popular|latest|search`
    ///   and `-tvQuery` pick the listing; `-tvTitle <seed title>` the title.
    /// - Reader: `-tvReader` (with `manga-title`) opens the first unread chapter. `-tvMangaMode
    ///   rtl|ltr|vertical|webtoon`, `-tvMangaPageStart n`, `-tvOverlay` and `-tvMangaEnd` set it up.
    enum TVMangaSeed {
        static var active: Bool {
            TVSeed.enabled
        }

        static let sourceID: Int64 = 7001
        static let referer = "https://example.invalid/"

        struct Title {
            var name: String
            var author: String
            var summary: String
            var genres: [String]
            var chapters: Int
            /// Chapters already read, from the oldest.
            var read: Int
            /// Pages in the chapter being read, and where it stopped (0 = not started).
            var stoppedAt = 0
            var webtoon = false
            var status = MangaStatus.ongoing
            var inLibrary = true
        }

        static let titles: [Title] = [
            Title(
                name: "The Lantern Cartographer",
                author: "Mara Ellison",
                summary: "A mapmaker who charts the paths of lost lanterns finds that every route leads back to "
                    + "the harbor town she left behind. Each chapter follows one lantern home.",
                genres: ["Fantasy", "Slice of Life"], chapters: 14, read: 6, stoppedAt: 4
            ),
            Title(
                name: "Salt and Sparrow",
                author: "Joon Park",
                summary: "Two ferry-hands share a quiet route and a louder secret.",
                genres: ["Drama"], chapters: 22, read: 22, status: .completed
            ),
            Title(
                name: "Night Ferry Club",
                author: "Idris Vale",
                summary: "After midnight the last ferry becomes a very small, very strange clubhouse.",
                genres: ["Mystery", "Comedy"], chapters: 9, read: 2
            ),
            Title(
                name: "Paper Moon Courier",
                author: "Noor Haddad",
                summary: "A long strip about a night courier who delivers things nobody ordered. Read it by "
                    + "scrolling.",
                genres: ["Fantasy", "Webtoon"], chapters: 12, read: 3, stoppedAt: 2, webtoon: true
            ),
            Title(
                name: "Ember Pages",
                author: "Tessa Lindqvist",
                summary: "A bookbinder's apprentice learns that some volumes only open for the right reader.",
                genres: ["Adventure", "Fantasy"], chapters: 18, read: 0
            ),
            Title(
                name: "Tidebound",
                author: "Ravi Menon",
                summary: "The sea draws back once a month. A boy with borrowed boots walks out to the lost city.",
                genres: ["Adventure"], chapters: 16, read: 10, stoppedAt: 7
            ),
            Title(
                name: "Glass Orchard",
                author: "Colette Aubry",
                summary: "Not yet in the library: an orchard of glass fruit, and the keeper who cannot taste them.",
                genres: ["Fantasy"], chapters: 8, read: 0, inLibrary: false
            ),
            Title(
                name: "Quiet Hours Archive",
                author: "Ibrahim Sato",
                summary: "An archivist files the hours nobody wanted. Not in the library yet.",
                genres: ["Drama", "Mystery"], chapters: 11, read: 0, inLibrary: false
            ),
        ]

        static func slug(_ name: String) -> String {
            name.lowercased().filter { $0.isLetter || $0.isNumber }
        }

        static func title(_ url: String) -> Title? {
            titles.first { url == "/seed/\(slug($0.name))" }
        }

        static func manga(_ title: Title) -> SManga {
            SManga(
                url: "/seed/\(slug(title.name))",
                title: title.name,
                author: title.author,
                description: title.summary,
                genre: title.genres.joined(separator: ", "),
                status: title.status,
                thumbnailURL: TVSeedArt.url(.poster, title.name),
                initialized: true
            )
        }

        static func chapters(_ title: Title) -> [SChapter] {
            let now = Date().timeIntervalSince1970 * 1000
            return (1 ... title.chapters).reversed().map { number in
                SChapter(
                    url: "/seed/\(slug(title.name))/ch\(number)",
                    name: "Chapter \(number)" +
                        (number % 5 == 0 ? ": The \(["Long Way", "Salt Road", "Open Door"][number % 3])" : ""),
                    dateUpload: Int64(now - Double(title.chapters - number) * 86_400_000 * 6),
                    chapterNumber: Float(number),
                    scanlator: number % 4 == 0 ? "Example Scans" : nil
                )
            }
        }

        static func pageCount(_ title: Title) -> Int {
            title.webtoon ? 6 : 12
        }

        // MARK: Pages

        /// A made-up page, drawn once into Caches: panels on paper, or a tall strip of panels.
        static func pageURL(_ title: Title, chapter: Int, page: Int) -> String {
            let name = "page-\(slug(title.name))-\(chapter)-\(page)-\(title.webtoon ? "t" : "p").jpg"
            let file = TVSeedArt.directory.appendingPathComponent(name)
            if !FileManager.default.fileExists(atPath: file.path) {
                let size = title.webtoon ? CGSize(width: 800, height: 3000) : CGSize(width: 1200, height: 1800)
                let image = draw(title, chapter: chapter, page: page, size: size)
                try? image.jpegData(compressionQuality: 0.8)?.write(to: file)
            }
            return file.absoluteString
        }

        private static func draw(_ title: Title, chapter: Int, page: Int, size: CGSize) -> UIImage {
            let seed = UInt64(abs((title.name + "\(chapter)-\(page)").hashValue % 360))
            let hue = CGFloat(seed) / 360
            return UIGraphicsImageRenderer(size: size).image { context in
                let cg = context.cgContext
                UIColor(white: 0.97, alpha: 1).setFill()
                cg.fill(CGRect(origin: .zero, size: size))
                let margin: CGFloat = 40
                let panels = title.webtoon ? 5 : 4
                let gap: CGFloat = 24
                let heightEach = (size.height - margin * 2 - gap * CGFloat(panels - 1)) / CGFloat(panels)
                for panel in 0 ..< panels {
                    let rect = CGRect(
                        x: margin,
                        y: margin + CGFloat(panel) * (heightEach + gap),
                        width: size.width - margin * 2,
                        height: heightEach
                    )
                    let shade = CGFloat(panel) * 0.07
                    let top = UIColor(
                        hue: (hue + shade).truncatingRemainder(dividingBy: 1),
                        saturation: 0.5,
                        brightness: 0.78,
                        alpha: 1
                    )
                    let bottom = UIColor(
                        hue: (hue + shade + 0.08).truncatingRemainder(dividingBy: 1),
                        saturation: 0.7,
                        brightness: 0.28,
                        alpha: 1
                    )
                    cg.saveGState()
                    cg.addRect(rect)
                    cg.clip()
                    if let gradient = CGGradient(
                        colorsSpace: CGColorSpaceCreateDeviceRGB(),
                        colors: [top.cgColor, bottom.cgColor] as CFArray,
                        locations: [0, 1]
                    ) {
                        cg.drawLinearGradient(
                            gradient,
                            start: CGPoint(x: rect.minX, y: rect.minY),
                            end: CGPoint(x: rect.maxX * 0.6, y: rect.maxY),
                            options: []
                        )
                    }
                    // A moon and a hill in each panel, so the page reads as a page.
                    UIColor.white.withAlphaComponent(0.85).setFill()
                    let radius = min(rect.width, rect.height) * 0.12
                    cg.fillEllipse(in: CGRect(
                        x: rect.minX + rect.width * (panel % 2 == 0 ? 0.68 : 0.22),
                        y: rect.minY + rect.height * 0.2,
                        width: radius * 2,
                        height: radius * 2
                    ))
                    UIColor.black.withAlphaComponent(0.35).setFill()
                    cg.fillEllipse(in: CGRect(
                        x: rect.minX - rect.width * 0.2,
                        y: rect.maxY - rect.height * 0.3,
                        width: rect.width * 1.4,
                        height: rect.height * 0.8
                    ))
                    cg.restoreGState()
                    UIColor.black.setStroke()
                    cg.setLineWidth(6)
                    cg.stroke(rect)
                }
                let style = NSMutableParagraphStyle()
                style.alignment = .center
                let label = "\(title.name)\nChapter \(chapter) · page \(page + 1)"
                (label as NSString).draw(
                    in: CGRect(x: 80, y: size.height / 2 - 70, width: size.width - 160, height: 150),
                    withAttributes: [
                        .font: UIFont.boldSystemFont(ofSize: title.webtoon ? 54 : 64),
                        .foregroundColor: UIColor.white,
                        .paragraphStyle: style,
                        .shadow: {
                            let shadow = NSShadow()
                            shadow.shadowColor = UIColor.black.withAlphaComponent(0.7)
                            shadow.shadowBlurRadius = 12
                            return shadow
                        }(),
                    ]
                )
            }
        }

        // MARK: Source

        static var entries: [TVMangaHub.Entry] {
            guard !CommandLine.arguments.contains("-tvMangaNoSources") else { return [] }
            return [
                TVMangaHub.Entry(
                    id: sourceID, name: "Example Source", lang: "en", source: SeedMangaSource(),
                    baseURL: "https://example.invalid",
                    runtime: "JavaScript", nsfw: false, iconURL: nil
                ),
                TVMangaHub.Entry(
                    id: sourceID + 1, name: "Sample Reader", lang: "all", source: SeedMangaSource(),
                    baseURL: "https://example.invalid", runtime: "Aidoku", nsfw: false, iconURL: nil
                ),
            ]
        }

        static let offers: [TVMangaOffer] = [
            offer("example.one", "Example Source", "v1.4  ·  English", .installed),
            offer("example.two", "Sample Reader", "v2.0  ·  Multi", .update),
            offer("example.three", "Demo Pages", "v1.0  ·  English", .available),
            offer("example.four", "Sketchbook", "v0.9  ·  Spanish", .available),
        ]

        private static func offer(
            _ id: String,
            _ name: String,
            _ detail: String,
            _ state: TVMangaOffer.State
        ) -> TVMangaOffer {
            TVMangaOffer(
                id: id, name: name, detail: detail, nsfw: false, state: state,
                kind: .aidoku(AixSourceList.Entry(
                    id: id, name: name, version: 1, downloadURL: "\(id).aix", languages: ["en"]
                ))
            )
        }

        // MARK: Library

        /// Fills the in-memory library with manga, chapters, progress and history.
        static func populate(_ database: AppDatabase) async {
            let now = Millis.now
            for (position, title) in titles.enumerated() {
                guard let record = try? await database.networkToLocalManga(manga(title), source: sourceID),
                      let id = record.id else { continue }
                _ = try? await database.updateDetails(mangaID: id, from: manga(title))
                if title.webtoon, var stored = try? await database.manga(id: id) {
                    stored.viewerFlags = ReadingMode.webtoon.rawValue
                    _ = try? await database.save(stored)
                }
                guard let fresh = try? await database.manga(id: id) else { continue }
                _ = try? await database.syncChapters(chapters(title), manga: fresh)
                if title.inLibrary {
                    try? await database.setFavorite(mangaID: id, true)
                }
                let stored = await (try? database.chapters(mangaID: id)) ?? []
                let ordered = stored.sorted { $0.sourceOrder > $1.sourceOrder }
                for (index, chapter) in ordered.enumerated() {
                    guard let chapterID = chapter.id else { continue }
                    let age = Millis((titles.count - position) * 3_600_000 + (title.read - index) * 600_000)
                    if index < title.read {
                        try? await database.setProgress(
                            chapterID: chapterID, lastPageRead: pageCount(title) - 1, pagesLeft: 0, read: true
                        )
                        if index == title.read - 1 || title.read == title.chapters {
                            try? await database.recordRead(chapterID: chapterID, at: now - age, timeRead: 600_000)
                        }
                    } else if index == title.read, title.stoppedAt > 0 {
                        try? await database.setProgress(
                            chapterID: chapterID,
                            lastPageRead: title.stoppedAt,
                            pagesLeft: pageCount(title) - 1 - title.stoppedAt,
                            read: false
                        )
                        try? await database.recordRead(chapterID: chapterID, at: now - age, timeRead: 300_000)
                    }
                }
            }
        }
    }

    /// A made-up source: answers from memory, with pages that are files drawn on the device.
    struct SeedMangaSource: Source {
        var id: Int64 {
            TVMangaSeed.sourceID
        }

        var name: String {
            "Example Source"
        }

        var lang: String {
            "en"
        }

        var supportsLatest: Bool {
            true
        }

        private func listing(_ order: [Int], page: Int) -> MangaPage {
            let mangas = order.map { TVMangaSeed.manga(TVMangaSeed.titles[$0]) }
            return MangaPage(mangas: page == 1 ? mangas : [], hasNextPage: false)
        }

        func popular(page: Int) async throws -> MangaPage {
            try await TVSeed.gate()
            if TVSeed.state == "nothing" {
                return MangaPage(mangas: [], hasNextPage: false)
            }
            return listing([0, 3, 5, 4, 2, 1, 6, 7], page: page)
        }

        func latest(page: Int) async throws -> MangaPage {
            try await TVSeed.gate()
            return listing([4, 6, 7, 2, 0, 5], page: page)
        }

        func search(page: Int, query: String, filters _: [Filter]) async throws -> MangaPage {
            try await TVSeed.gate()
            let order = TVMangaSeed.titles.indices.filter {
                TVMangaSeed.titles[$0].name.localizedCaseInsensitiveContains(query)
            }
            return listing(order, page: page)
        }

        func mangaUpdate(
            _ manga: SManga,
            chapters: [SChapter],
            fetchDetails: Bool,
            fetchChapters: Bool
        ) async throws -> MangaUpdate {
            try await TVSeed.gate()
            guard let title = TVMangaSeed.title(manga.url) else { return MangaUpdate(manga: manga, chapters: chapters) }
            return MangaUpdate(
                manga: fetchDetails ? TVMangaSeed.manga(title) : manga,
                chapters: fetchChapters ? TVMangaSeed.chapters(title) : chapters
            )
        }

        func pages(_ chapter: SChapter) async throws -> [Page] {
            try await TVSeed.gate()
            let parts = chapter.url.split(separator: "/")
            guard parts.count == 3, let title = TVMangaSeed.title("/seed/\(parts[1])"),
                  let number = Int(parts[2].dropFirst(2)) else { return [] }
            return (0 ..< TVMangaSeed.pageCount(title)).map { index in
                Page(index: index, url: "", imageURL: TVMangaSeed.pageURL(title, chapter: number, page: index))
            }
        }

        func fetchImage(_ page: Page) async throws -> Data {
            guard let text = page.imageURL, let url = URL(string: text) else {
                throw SourceError.missingImageURL(page: page.index)
            }
            return try Data(contentsOf: url)
        }
    }
#endif
