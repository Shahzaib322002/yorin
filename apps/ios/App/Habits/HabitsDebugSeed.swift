#if DEBUG
    import Foundation
    import MangaCore
    import MangaData

    /// For screenshots and UI tests of the Reading plan (`-uitest-habits-seed <state>`, debug builds only):
    /// three series in the Binge queue with chapters a day, and today's reading to match.
    ///
    /// States: `off` (nothing on), `plan` (queue mode, 6 of 11 today, a streak), `nudge` (as `plan`; opens the
    /// reader on the series that reached its count, with `-uitest-habits-nudge` showing the card), `lock` (the plan is
    /// met and the lock is on with the PIN 1234; opens the reader) and `queue` (as `plan`; opens the queue).
    /// `-uitest-habits-settings` opens Settings › Reading habits (start on Settings with `-starting_tab 4`),
    /// `-uitest-habits-info` opens its ⓘ sheet.
    @MainActor
    enum HabitsDebugSeed {
        static let argument = "-uitest-habits-seed"
        static let settingsArgument = "-uitest-habits-settings"
        static let infoArgument = "-uitest-habits-info"
        static let nudgeArgument = "-uitest-habits-nudge"
        /// A source no extension has, so the seeded series never fetch anything.
        static let sourceID: Int64 = 7_770_002

        private struct Series {
            let title: String
            let count: Int
            let readToday: [String: Int]
        }

        private static let series = [
            Series(title: "Iron Lotus", count: 4, readToday: ["plan": 4, "lock": 4]),
            Series(title: "Moonlit Bakery", count: 4, readToday: ["plan": 2, "lock": 4]),
            Series(title: "Starfall Academy", count: 3, readToday: ["plan": 0, "lock": 3]),
        ]

        static var requestedState: String? {
            let arguments = ProcessInfo.processInfo.arguments
            guard let index = arguments.firstIndex(of: argument), arguments.indices.contains(index + 1) else {
                return nil
            }
            return arguments[index + 1]
        }

        static func runIfRequested(app: AppModel) async {
            guard let state = requestedState else { return }
            let settings = HabitSettings.shared
            Keychain.set(nil, for: ReadingLock.pinKey)
            settings.unlockedUntil = nil
            settings.resetRequestedAt = nil
            guard state != "off" else {
                settings.goalEnabled = false
                settings.readingLock = false
                return
            }
            settings.goalEnabled = true
            settings.goalMode = .queue
            settings.readerToast = true
            settings.readingLock = state == "lock"
            if state == "lock" {
                _ = ReadingLock.shared.setPIN("1234")
            }
            await seedSeries(app: app, readKey: state == "lock" ? "lock" : "plan")
            // A streak of 12 days ending yesterday, and an older run of 30.
            let calendar = Calendar.current
            for offset in Array(1 ... 12) + Array(31 ... 60) {
                if let day = calendar.date(byAdding: .day, value: -offset, to: .now) {
                    settings.addMetDay(ReadingPlan.localDay(at: day, calendar: calendar))
                }
            }
            await HabitStore.shared.refresh(database: app.database)
            await HabitPlan.shared.refresh(app: app)
            await open(state, app: app)
        }

        private static func open(_ state: String, app: AppModel) async {
            switch state {
            case "queue":
                app.continuity.open(.bingeQueue)
            case "nudge", "lock":
                if let manga = try? await app.database.manga(url: "habits-seed/0", source: sourceID),
                   let mangaID = manga.id,
                   let chapters = try? await app.database.chapters(mangaID: mangaID),
                   let chapterID = UpNextLogic.nextChapter(in: chapters)?.id {
                    app.continuity.open(.reader(mangaID: mangaID, chapterID: chapterID))
                }
            default:
                break
            }
        }

        /// The series, their chapters, today's reading and the queue with its counts.
        private static func seedSeries(app: AppModel, readKey: String) async {
            let store = PersonalStore.shared
            do {
                for (index, item) in series.enumerated() {
                    let manga = try await app.database.networkToLocalManga(
                        SManga(url: "habits-seed/\(index)", title: item.title, initialized: true),
                        source: sourceID
                    )
                    guard let mangaID = manga.id else { continue }
                    let chapters = (1 ... 20).reversed().map {
                        SChapter(url: "habits-seed/\(index)/\($0)", name: "Chapter \($0)", chapterNumber: Float($0))
                    }
                    _ = try? await app.database.syncChapters(chapters, manga: manga)
                    try await app.database.setFavorite(mangaID: mangaID, true)
                    let stored = try await app.database.chapters(mangaID: mangaID)
                        .sorted { $0.chapterNumber < $1.chapterNumber }
                    let read = item.readToday[readKey] ?? 0
                    if read > 0 {
                        let ids = Array(stored.compactMap(\.id).prefix(read))
                        try await app.database.setRead(chapterIDs: ids, true, finishedAt: .now)
                    }
                    let key = SeriesKey(source: sourceID, url: "habits-seed/\(index)")
                    if !store.isQueued(key) {
                        store.toggleQueued(key)
                    }
                    store.setDailyCount(item.count, for: key)
                }
            } catch {
                print("Habits seed failed: \(error)")
            }
        }
    }
#endif
