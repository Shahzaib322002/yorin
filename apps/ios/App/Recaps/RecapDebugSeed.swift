#if DEBUG
    import MangaCore
    import MangaData
    import UIKit

    /// For screenshots and UI tests of the recaps (`-uitest-recap-seed`, debug builds only):
    /// seven series with generated covers and ten weeks of reading history, ending with a big,
    /// late-night last week. `-uitest-recap-open list|week|thisweek|month|lastmonth` then opens
    /// the recaps list or that recap from Recents (start on Recents with `-starting_tab 1`).
    @MainActor
    enum RecapDebugSeed {
        static let argument = "-uitest-recap-seed"
        static let openArgument = "-uitest-recap-open"
        static let openNotification = Notification.Name("RecapDebugSeed.open")
        /// A source no extension has, so the seeded series never fetch anything.
        static let sourceID: Int64 = 7_770_001
        /// The route the seed asked for, taken by Recents once it shows.
        static var pendingRoute: RecapRoute?

        private struct Series {
            let title: String
            let genre: String
            let status: MangaStatus
            let chapters: Int
            let hue: CGFloat
        }

        private static let series = [
            Series(
                title: "Iron Lotus",
                genre: "Action, Martial Arts, Fantasy",
                status: .ongoing,
                chapters: 140,
                hue: 0.02
            ),
            Series(
                title: "Moonlit Bakery",
                genre: "Slice of Life, Comedy, Romance",
                status: .ongoing,
                chapters: 60,
                hue: 0.12
            ),
            Series(
                title: "Starfall Academy",
                genre: "Fantasy, School Life, Comedy",
                status: .ongoing,
                chapters: 80,
                hue: 0.62
            ),
            Series(title: "The Quiet Lighthouse", genre: "Drama, Mystery", status: .completed, chapters: 24, hue: 0.52),
            Series(title: "Paper Cranes", genre: "Romance, Drama", status: .completed, chapters: 12, hue: 0.92),
            Series(title: "Neon Ronin", genre: "Sci-Fi, Action", status: .ongoing, chapters: 40, hue: 0.78),
            Series(
                title: "Garden of Echoes",
                genre: "Mystery, Supernatural",
                status: .ongoing,
                chapters: 30,
                hue: 0.33
            ),
        ]

        /// One reading sitting: `count` chapters of a series from a day and time in a week.
        private struct Sitting {
            let weeksBack: Int
            let day: Int
            let hour: Int
            let series: Int
            let count: Int
        }

        private struct LastWeekNight {
            let series: Int
            let count: Int
            let hour: Int
        }

        static func runIfRequested(app: AppModel) async {
            let arguments = ProcessInfo.processInfo.arguments
            guard arguments.contains(argument) else { return }
            do {
                try await seed(app.database)
            } catch {
                print("Recap seed failed: \(error)")
            }
            guard let index = arguments.firstIndex(of: openArgument), arguments.indices.contains(index + 1) else {
                NotificationCenter.default.post(name: openNotification, object: nil)
                return
            }
            let calendar = RecapPeriod.calendar()
            let week = RecapPeriod(.week, containing: .now, calendar: calendar)
            let month = RecapPeriod(.month, containing: .now, calendar: calendar)
            pendingRoute = switch arguments[index + 1] {
            case "week": week?.previous(calendar: calendar).map(RecapRoute.period)
            case "thisweek": week.map(RecapRoute.period)
            case "month": month.map(RecapRoute.period)
            case "lastmonth": month?.previous(calendar: calendar).map(RecapRoute.period)
            default: .list
            }
            NotificationCenter.default.post(name: openNotification, object: nil)
        }

        private static func seed(_ database: AppDatabase) async throws {
            let calendar = RecapPeriod.calendar()
            guard let thisWeek = RecapPeriod(.week, containing: .now, calendar: calendar) else { return }
            let chapterIDs = try await insertSeries(database)
            var next = [Int](repeating: 0, count: series.count)
            var read: [Int64] = []
            let now = Date.now
            for sitting in sittings() {
                guard let weekStart = calendar.date(
                          byAdding: .weekOfYear,
                          value: -sitting.weeksBack,
                          to: thisWeek.start
                      ),
                      let day = calendar.date(byAdding: .day, value: sitting.day, to: weekStart),
                      var time = calendar.date(bySettingHour: sitting.hour, minute: 5, second: 0, of: day)
                else { continue }
                for _ in 0 ..< sitting.count {
                    let ids = chapterIDs[sitting.series]
                    guard next[sitting.series] < ids.count, time < now else { break }
                    let id = ids[next[sitting.series]]
                    next[sitting.series] += 1
                    let minutes = 7 + (Int(id) * 7) % 9
                    time = time.addingTimeInterval(Double(minutes) * 60)
                    try await database.recordRead(
                        chapterID: id,
                        at: Millis(time.timeIntervalSince1970 * 1000),
                        timeRead: Millis(minutes * 60000)
                    )
                    read.append(id)
                }
            }
            try await database.setRead(chapterIDs: read, true)
        }

        /// The series and their chapters; each series' chapter IDs, first chapter first.
        private static func insertSeries(_ database: AppDatabase) async throws -> [[Int64]] {
            var chapterIDs: [[Int64]] = []
            for (index, item) in series.enumerated() {
                let cover = try coverFile(item, index: index)
                let manga = try await database.networkToLocalManga(
                    SManga(
                        url: "recap-seed/\(index)",
                        title: item.title,
                        genre: item.genre,
                        status: item.status,
                        thumbnailURL: cover.absoluteString,
                        initialized: true
                    ),
                    source: sourceID
                )
                guard let mangaID = manga.id else { continue }
                let chapters = (1 ... item.chapters).reversed().map {
                    SChapter(url: "recap-seed/\(index)/\($0)", name: "Chapter \($0)", chapterNumber: Float($0))
                }
                _ = try? await database.syncChapters(chapters, manga: manga)
                let stored = try await database.chapters(mangaID: mangaID)
                    .sorted { $0.chapterNumber < $1.chapterNumber }
                chapterIDs.append(stored.compactMap(\.id))
            }
            return chapterIDs
        }

        /// Ten weeks of reading: steady evenings, one big week nine weeks back, a quiet stretch,
        /// then a late-night binge last week (every day, two series started and one finished,
        /// another caught up) and a few chapters this week so far.
        private static func sittings() -> [Sitting] {
            var sittings: [Sitting] = []
            for weeksBack in stride(from: 10, through: 2, by: -1) {
                for (offset, day) in [1, 3, 5].enumerated() {
                    sittings.append(Sitting(
                        weeksBack: weeksBack,
                        day: day,
                        hour: 20 + offset,
                        series: (weeksBack + offset) % 3,
                        count: 2 + (weeksBack + day) % 2
                    ))
                }
                if weeksBack <= 6 {
                    sittings.append(Sitting(weeksBack: weeksBack, day: 6, hour: 15, series: 3, count: 4))
                }
                if weeksBack == 2 {
                    sittings.append(Sitting(weeksBack: weeksBack, day: 4, hour: 22, series: 6, count: 3))
                }
            }
            // The big week, nine weeks back.
            for day in 0 ..< 7 {
                sittings.append(Sitting(weeksBack: 9, day: day, hour: 19, series: 0, count: 5))
            }
            // Last week: every night, mostly after midnight.
            let lastWeek = [(4, 4, 0), (4, 4, 1), (4, 4, 0), (3, 4, 23), (5, 3, 1), (5, 3, 2), (0, 5, 0)].map {
                LastWeekNight(series: $0.0, count: $0.1, hour: $0.2)
            }
            for (day, night) in lastWeek.enumerated() {
                sittings.append(Sitting(
                    weeksBack: 1,
                    day: day,
                    hour: night.hour,
                    series: night.series,
                    count: night.count
                ))
                sittings.append(Sitting(weeksBack: 1, day: day, hour: 21, series: 1, count: 1))
            }
            for day in 0 ..< 7 {
                sittings.append(Sitting(weeksBack: 0, day: day, hour: 8, series: 2, count: 2))
            }
            return sittings
        }

        /// A plain generated cover with the title on it, saved once in Caches.
        private static func coverFile(_ series: Series, index: Int) throws -> URL {
            let folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("RecapSeed", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let file = folder.appendingPathComponent("cover-\(index).png")
            guard !FileManager.default.fileExists(atPath: file.path) else { return file }
            let size = CGSize(width: 300, height: 450)
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            let data = UIGraphicsImageRenderer(size: size, format: format).pngData { context in
                let colors = [
                    UIColor(hue: series.hue, saturation: 0.55, brightness: 0.85, alpha: 1).cgColor,
                    UIColor(hue: series.hue, saturation: 0.8, brightness: 0.35, alpha: 1).cgColor,
                ] as CFArray
                if let gradient = CGGradient(colorsSpace: nil, colors: colors, locations: [0, 1]) {
                    context.cgContext.drawLinearGradient(
                        gradient,
                        start: .zero,
                        end: CGPoint(x: size.width, y: size.height),
                        options: []
                    )
                }
                UIColor(white: 1, alpha: 0.15).setFill()
                context.cgContext.fillEllipse(in: CGRect(x: 120, y: 40, width: 240, height: 240))
                let style = NSMutableParagraphStyle()
                style.alignment = .left
                (series.title as NSString).draw(
                    in: CGRect(x: 24, y: 300, width: 252, height: 130),
                    withAttributes: [
                        .font: UIFont.systemFont(ofSize: 34, weight: .heavy),
                        .foregroundColor: UIColor.white,
                        .paragraphStyle: style,
                    ]
                )
            }
            try data.write(to: file)
            return file
        }
    }
#endif
