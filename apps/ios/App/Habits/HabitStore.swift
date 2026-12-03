import Foundation
import MangaData
import Observation
import SwiftUI

/// Reading habit settings, kept apart from `AppPreferences` as `LibraryInsightsSettings` is:
/// the optional daily goal, the reader's "Chapter 7 today" note and the "Pick up again" row.
/// These sync (see `SyncedSettings`).
@MainActor
@Observable
final class HabitSettings {
    static let shared = HabitSettings()

    enum Keys {
        static let goalEnabled = "habits_daily_goal_enabled"
        static let dailyGoal = "habits_daily_goal"
        static let readerToast = "habits_reader_toast"
        static let pickUpAgain = "habits_pick_up_again"
    }

    static let goalRange = 1 ... 50

    @ObservationIgnored private let defaults: UserDefaults

    /// Off by default.
    var goalEnabled: Bool {
        didSet { defaults.set(goalEnabled, forKey: Keys.goalEnabled) }
    }

    /// Chapters a day.
    var dailyGoal: Int {
        didSet { defaults.set(dailyGoal, forKey: Keys.dailyGoal) }
    }

    /// The reader's note when a chapter is finished; on by default.
    var readerToast: Bool {
        didSet { defaults.set(readerToast, forKey: Keys.readerToast) }
    }

    /// Recents' row of series left a while with new chapters; on by default.
    var pickUpAgain: Bool {
        didSet { defaults.set(pickUpAgain, forKey: Keys.pickUpAgain) }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        goalEnabled = defaults.bool(forKey: Keys.goalEnabled)
        let goal = defaults.integer(forKey: Keys.dailyGoal)
        dailyGoal = Self.goalRange.contains(goal) ? goal : 5
        readerToast = defaults.object(forKey: Keys.readerToast) as? Bool ?? true
        pickUpAgain = defaults.object(forKey: Keys.pickUpAgain) as? Bool ?? true
    }

    /// The daily goal when it's on.
    var activeGoal: Int? {
        goalEnabled ? dailyGoal : nil
    }

    /// Picks up values another device synced into the defaults.
    func reload() {
        let fresh = HabitSettings(defaults: defaults)
        if goalEnabled != fresh.goalEnabled {
            goalEnabled = fresh.goalEnabled
        }
        if dailyGoal != fresh.dailyGoal {
            dailyGoal = fresh.dailyGoal
        }
        if readerToast != fresh.readerToast {
            readerToast = fresh.readerToast
        }
        if pickUpAgain != fresh.pickUpAgain {
            pickUpAgain = fresh.pickUpAgain
        }
    }
}

/// Chapters finished per day, for the "today" pill, the reader's note and Siri. Read from the
/// database again whenever a chapter is finished or a screen showing it appears.
@MainActor
@Observable
final class HabitStore {
    static let shared = HabitStore()

    private(set) var finishTimes: [Millis] = []
    private(set) var loaded = false

    func refresh(database: AppDatabase) async {
        let fresh = await (try? database.finishTimes()) ?? []
        if fresh != finishTimes {
            finishTimes = fresh
        }
        loaded = true
    }

    /// When chapters marked read by hand count as finished: one at a time does; bulk marks (a
    /// whole series, "mark previous as read") bring the record up to date rather than read.
    static func finishTime(markingRead chapters: Int) -> Millis? {
        chapters == 1 ? .now : nil
    }

    /// Today's count and the goal streak, as of `now`.
    func summary(now: Date = .now) -> HabitSummary {
        HabitSummary(finishTimes: finishTimes, now: now, goal: HabitSettings.shared.activeGoal, calendar: .current)
    }
}

/// Settings → General: the daily goal and the reader's note.
struct HabitSettingsSection: View {
    @Bindable private var settings = HabitSettings.shared

    var body: some View {
        Section {
            Toggle(isOn: $settings.goalEnabled) {
                Text("Daily reading goal")
                Text("A ring and a streak on the “today” pill")
            }
            if settings.goalEnabled {
                Stepper(value: $settings.dailyGoal, in: HabitSettings.goalRange) {
                    Text(settings.dailyGoal == 1 ? "1 chapter a day" : "\(settings.dailyGoal) chapters a day")
                        .monospacedDigit()
                }
            }
            Toggle(isOn: $settings.readerToast) {
                Text("Chapter count in the reader")
                Text("“Chapter 7 today” when you finish a chapter")
            }
            Toggle(isOn: $settings.pickUpAgain) {
                Text("Pick up again")
                Text("Series left for a month with new chapters, in Recents")
            }
        } header: {
            Text("Reading habits")
        }
        .themedRows()
    }
}
