import AppIntents
import MangaData

/// "How many chapters did I read today": today's count, with the goal when one is set, said or
/// shown without opening the app ("Continue reading" is `ContinueReadingIntent`).
struct ChaptersTodayIntent: AppIntent {
    static let title: LocalizedStringResource = "Chapters Read Today"
    static let description = IntentDescription("Tells you how many chapters you've finished today.")
    static let openAppWhenRun = false

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog & ReturnsValue<Int> {
        guard let model = AppIntentContext.model else {
            return .result(value: 0, dialog: "The library isn't ready yet.")
        }
        await HabitStore.shared.refresh(database: model.database)
        let summary = HabitStore.shared.summary()
        let answer = HabitSummary.spokenAnswer(today: summary.today, goal: summary.goal, streak: summary.goalStreak)
        return .result(value: summary.today, dialog: "\(answer)")
    }
}

/// "Open today": today's finished chapters.
struct OpenTodayIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Today's Reading"
    static let description = IntentDescription("Shows the chapters you've finished today.")
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        DeepLinkCenter.shared.open(.today)
        return .result()
    }
}
