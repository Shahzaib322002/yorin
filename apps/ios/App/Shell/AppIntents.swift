import AppIntents
import MangaData

/// What Siri and Shortcuts act on: the app's model, set at launch. Intents run in the app's own
/// process (no extension, which a free Apple ID could not spare an App ID for).
@MainActor
enum AppIntentContext {
    static var model: AppModel?
    static var preferences: AppPreferences?
}

/// "Continue reading": the reader on the most recent unfinished chapter.
struct ContinueReadingIntent: AppIntent {
    static let title: LocalizedStringResource = "Continue Reading"
    static let description = IntentDescription("Opens the reader on the chapter you were last reading.")
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let model = AppIntentContext.model else { return .result(dialog: "The library isn't ready yet.") }
        guard let target = await ContinueReading.target(database: model.database) else {
            return .result(dialog: "There's nothing to continue. Start a series first.")
        }
        DeepLinkCenter.shared.open(.reader(mangaID: target.mangaID, chapterID: target.chapterID))
        return .result(dialog: "Opening \(target.title).")
    }
}

/// "Open my latest recap": the reading recaps.
struct OpenRecapIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Latest Recap"
    static let description = IntentDescription("Opens your weekly and monthly reading recaps.")
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        DeepLinkCenter.shared.open(.recaps)
        return .result()
    }
}

/// "What's new in my library": the last update's chapters still unread, said aloud, and Updates.
struct WhatsNewIntent: AppIntent {
    static let title: LocalizedStringResource = "What's New in My Library"
    static let description = IntentDescription("Tells you which new chapters from the last library update are unread.")
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let model = AppIntentContext.model else { return .result(dialog: "The library isn't ready yet.") }
        let unread = await UpdateNotifier.lastUpdateUnread(database: model.database)
        DeepLinkCenter.shared.open(.updates)
        return .result(dialog: "\(UpdateNotificationText.whatsNew(unread))")
    }
}

/// "Update library": checks the library for new chapters and shows Updates.
struct UpdateLibraryIntent: AppIntent {
    static let title: LocalizedStringResource = "Update Library"
    static let description = IntentDescription("Checks your library for new chapters.")
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let model = AppIntentContext.model, let preferences = AppIntentContext.preferences else {
            return .result(dialog: "The library isn't ready yet.")
        }
        if model.updater.isRunning {
            return .result(dialog: "Your library is already updating.")
        }
        await model.start()
        model.updater.start(app: model, preferences: preferences)
        DeepLinkCenter.shared.open(.updates)
        return .result(dialog: "Checking your library for new chapters.")
    }
}

struct ReaderShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: ContinueReadingIntent(),
            phrases: [
                "Continue reading in \(.applicationName)",
                "Resume my manga in \(.applicationName)",
            ],
            shortTitle: "Continue Reading",
            systemImageName: "book"
        )
        AppShortcut(
            intent: ChaptersTodayIntent(),
            phrases: [
                "How many chapters did I read today in \(.applicationName)",
                "My \(.applicationName) reading today",
            ],
            shortTitle: "Chapters Today",
            systemImageName: "book.pages"
        )
        AppShortcut(
            intent: OpenTodayIntent(),
            phrases: [
                "Open today in \(.applicationName)",
                "Show today's reading in \(.applicationName)",
            ],
            shortTitle: "Today's Reading",
            systemImageName: "calendar"
        )
        AppShortcut(
            intent: OpenRecapIntent(),
            phrases: [
                "Open my latest recap in \(.applicationName)",
                "Show my \(.applicationName) recap",
            ],
            shortTitle: "Latest Recap",
            systemImageName: "sparkles"
        )
        AppShortcut(
            intent: WhatsNewIntent(),
            phrases: [
                "What's new in my \(.applicationName) library",
                "What's new in \(.applicationName)",
            ],
            shortTitle: "What's New",
            systemImageName: "bell.badge"
        )
        AppShortcut(
            intent: UpdateLibraryIntent(),
            phrases: [
                "Update my \(.applicationName) library",
                "Check \(.applicationName) for new chapters",
            ],
            shortTitle: "Update Library",
            systemImageName: "arrow.clockwise"
        )
    }
}

/// The chapter "Continue reading" opens.
enum ContinueReading {
    struct Target: Equatable {
        var mangaID: Int64
        var chapterID: Int64
        var title: String
    }

    /// The most recently read manga with something left: its unfinished chapter, or the next
    /// unread one after a finished chapter.
    static func target(database: AppDatabase) async -> Target? {
        let history = await (try? database.recentHistory(limit: 30)) ?? []
        for entry in history {
            guard let mangaID = entry.manga.id else { continue }
            if !entry.chapter.read, let chapterID = entry.chapter.id {
                return Target(mangaID: mangaID, chapterID: chapterID, title: entry.manga.title)
            }
            let stored = await (try? database.chapters(mangaID: mangaID)) ?? []
            let chapters = ScanlatorFilter.visible(stored, manga: entry.manga, keeping: entry.chapter.id)
            if let next = RecentsLogic.nextChapter(after: entry.chapter, in: chapters), let chapterID = next.id {
                return Target(mangaID: mangaID, chapterID: chapterID, title: entry.manga.title)
            }
        }
        return nil
    }
}
