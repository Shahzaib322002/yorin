#if DEBUG
    import MangaCore
    import MangaData
    import UIKit

    /// For UI tests of the long strip (`-uitest-strip-seed`, debug builds only): a local manga of
    /// three chapters of thirty tall pages of varied shapes, opened in the long strip (or paged
    /// with `-uitest-paged`). With `-uitest-slow-pages`, pages take a while to load, as from a
    /// slow source. With `-uitest-huge-pages`, a separate manga of one chapter of very large
    /// webtoon pages (1600 × 20000 and 2400 × 16000 pixel JPEGs, as some sites serve), for
    /// measuring scrolling and decoding.
    @MainActor
    enum ReaderDebugSeed {
        static let argument = "-uitest-strip-seed"
        static let slowArgument = "-uitest-slow-pages"
        /// Opens the manga in the paged (left to right) viewer instead.
        static let pagedArgument = "-uitest-paged"
        /// Opens the first chapter a few pages before its end.
        static let nearEndArgument = "-uitest-strip-near-end"
        /// Sets a sleep timer that fires a few seconds after the reader opens.
        static let sleepArgument = "-uitest-sleep-timer"
        /// Seeds (and opens) the manga of very large pages instead.
        static let hugeArgument = "-uitest-huge-pages"
        static let title = "Strip Test"
        static let hugeTitle = "Strip Test Huge"
        /// Seeds (and opens) a series in the library with one chapter of many manhwa pages
        /// (800 pixels wide, as ExampleManga serves them), for measuring a long chapter.
        static let manyArgument = "-uitest-many-pages"
        static let manyTitle = "Strip Test Many"
        nonisolated static let manyPages = 112
        /// The many pages' heights in pixels at 800 wide, cycled through.
        nonisolated static let manyHeights = [1280, 2000, 1600, 3200, 1100, 2400, 1800, 6400]
        /// The very large pages' sizes in pixels, cycled through: wider than the strip's decode
        /// width on a phone (downsampled) and narrower (decoded as is).
        nonisolated static let hugeSizes = [
            CGSize(width: 1600, height: 20000), CGSize(width: 2400, height: 16000),
            CGSize(width: 1600, height: 12000), CGSize(width: 2400, height: 20000),
        ]
        nonisolated static let hugePages = 8
        nonisolated static let chapters = 3
        nonisolated static let pages = 30
        /// Page heights in pixels for a 400 pixel width, cycled through; the last a very tall
        /// webtoon page.
        nonisolated static let heights = [600, 1400, 900, 2400, 500, 1800, 1100, 3000, 750, 1300, 6000]

        static func runIfRequested(app: AppModel, preferences: AppPreferences) async {
            let arguments = ProcessInfo.processInfo.arguments
            guard arguments.contains(argument) else { return }
            if arguments.contains(slowArgument) {
                ReaderPage.debugLoadDelay = 1000 ... 4000
            }
            let huge = arguments.contains(hugeArgument)
            let many = arguments.contains(manyArgument)
            let title = many ? manyTitle : huge ? hugeTitle : title
            let folder = app.localSource.root.appendingPathComponent(title, isDirectory: true)
            await Task.detached(priority: .userInitiated) {
                writeSeed(many: many, huge: huge, in: folder)
            }.value
            do {
                let manga = try await app.database.networkToLocalManga(
                    SManga(url: title, title: title),
                    source: LocalSource.sourceID
                )
                let update = try await app.localSource.mangaUpdate(
                    manga.sManga,
                    chapters: [],
                    fetchDetails: false,
                    fetchChapters: true
                )
                try await app.database.syncChapters(update.chapters, manga: manga)
                if many, let id = manga.id {
                    // In the library, as a series being read is: library and details follow it.
                    try await app.database.setFavorite(mangaID: id, true)
                }
                guard let mangaID = manga.id,
                      let first = try await app.database.chapters(mangaID: mangaID)
                          .max(by: { $0.sourceOrder < $1.sourceOrder }),
                      let chapterID = first.id else { return }
                if arguments.contains(nearEndArgument) {
                    try await app.database.setProgress(
                        chapterID: chapterID,
                        lastPageRead: pages - 3,
                        pagesLeft: 2,
                        read: false
                    )
                }
                preferences.defaultReadingMode = arguments.contains(pagedArgument) ? .leftToRight : .webtoon
                preferences.showPageNumber = true
                app.continuity.open(.reader(mangaID: mangaID, chapterID: chapterID))
            } catch {
                print("Strip seed failed: \(error)")
            }
        }

        private nonisolated static func writeSeed(many: Bool, huge: Bool, in folder: URL) {
            if many {
                writeManyPages(in: folder)
            } else if huge {
                writeHugePages(in: folder)
            } else {
                writePages(in: folder)
            }
        }

        /// The chapters' page images, made once.
        private nonisolated static func writePages(in folder: URL) {
            let fileManager = FileManager.default
            for chapter in 1 ... chapters {
                let directory = folder.appendingPathComponent(String(format: "Chapter %02d", chapter))
                try? fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
                for page in 0 ..< pages {
                    let file = directory.appendingPathComponent(String(format: "%03d.png", page + 1))
                    guard !fileManager.fileExists(atPath: file.path) else { continue }
                    let height = heights[(page + chapter * 3) % heights.count]
                    try? image(chapter: chapter, page: page + 1, height: height).write(to: file)
                }
            }
        }

        /// The very large pages, made once: banded and labelled like the others, as JPEGs.
        private nonisolated static func writeHugePages(in folder: URL) {
            let fileManager = FileManager.default
            let directory = folder.appendingPathComponent("Chapter 01")
            try? fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
            for page in 0 ..< hugePages {
                let file = directory.appendingPathComponent(String(format: "%03d.jpg", page + 1))
                guard !fileManager.fileExists(atPath: file.path) else { continue }
                let size = hugeSizes[page % hugeSizes.count]
                let format = UIGraphicsImageRendererFormat()
                format.scale = 1
                let renderer = UIGraphicsImageRenderer(size: size, format: format)
                let data = renderer.jpegData(withCompressionQuality: 0.85) { context in
                    let hue = CGFloat(page % 8) / 8
                    UIColor(hue: hue, saturation: 0.35, brightness: 0.95, alpha: 1).setFill()
                    context.fill(CGRect(origin: .zero, size: size))
                    UIColor(white: 0, alpha: 0.12).setFill()
                    for band in stride(from: 0, to: size.height, by: 400) {
                        context.fill(CGRect(x: 0, y: band, width: size.width, height: 200))
                    }
                    let attributes: [NSAttributedString.Key: Any] = [
                        .font: UIFont.boldSystemFont(ofSize: 160),
                        .foregroundColor: UIColor.black,
                    ]
                    for y in stride(from: 80, to: size.height, by: 1000) {
                        let label = "H-\(page + 1) @\(Int(y))" as NSString
                        label.draw(at: CGPoint(x: 80, y: y), withAttributes: attributes)
                    }
                }
                try? data.write(to: file)
            }
        }

        /// The many pages, made once: JPEGs with detail, so they decode like real scans.
        private nonisolated static func writeManyPages(in folder: URL) {
            let fileManager = FileManager.default
            let directory = folder.appendingPathComponent("Chapter 01")
            try? fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
            for page in 0 ..< manyPages {
                let file = directory.appendingPathComponent(String(format: "%03d.jpg", page + 1))
                guard !fileManager.fileExists(atPath: file.path) else { continue }
                let size = CGSize(width: 800, height: manyHeights[page % manyHeights.count])
                let format = UIGraphicsImageRendererFormat()
                format.scale = 1
                let data = UIGraphicsImageRenderer(size: size, format: format).jpegData(
                    withCompressionQuality: 0.85
                ) { context in
                    UIColor(hue: CGFloat(page % 12) / 12, saturation: 0.3, brightness: 0.95, alpha: 1).setFill()
                    context.fill(CGRect(origin: .zero, size: size))
                    var seed = UInt64(page + 1)
                    for _ in 0 ..< Int(size.height) / 8 {
                        seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                        let x = CGFloat(seed >> 40 & 0x3FF) / 1024 * size.width
                        let y = CGFloat(seed >> 20 & 0xFFFFF) / 1_048_576 * size.height
                        UIColor(white: CGFloat(seed & 0xFF) / 255, alpha: 0.5).setFill()
                        context.fill(CGRect(x: x, y: y, width: 60, height: 30))
                    }
                    let attributes: [NSAttributedString.Key: Any] = [
                        .font: UIFont.boldSystemFont(ofSize: 96),
                        .foregroundColor: UIColor.black,
                    ]
                    for y in stride(from: 40, to: size.height, by: 600) {
                        ("M-\(page + 1)" as NSString).draw(at: CGPoint(x: 40, y: y), withAttributes: attributes)
                    }
                }
                try? data.write(to: file)
            }
        }

        private nonisolated static func image(chapter: Int, page: Int, height: Int) -> Data {
            let size = CGSize(width: 400, height: height)
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            return UIGraphicsImageRenderer(size: size, format: format).pngData { context in
                let hue = CGFloat((chapter * 7 + page) % 20) / 20
                UIColor(hue: hue, saturation: 0.35, brightness: 0.95, alpha: 1).setFill()
                context.fill(CGRect(origin: .zero, size: size))
                UIColor(white: 0, alpha: 0.12).setFill()
                for band in stride(from: 0, to: height, by: 200) {
                    context.fill(CGRect(x: 0, y: band, width: 400, height: 100))
                }
                let label = "\(chapter)-\(page)" as NSString
                let attributes: [NSAttributedString.Key: Any] = [
                    .font: UIFont.boldSystemFont(ofSize: 72),
                    .foregroundColor: UIColor.black,
                ]
                for y in stride(from: 40, to: height, by: 500) {
                    label.draw(at: CGPoint(x: 40, y: y), withAttributes: attributes)
                }
            }
        }
    }
#endif
