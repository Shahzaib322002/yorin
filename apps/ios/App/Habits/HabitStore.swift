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
        /// The Reading plan (`docs/reading-plan.md`): how the goal is counted, the lock and the days met.
        static let goalMode = "habits_goal_mode"
        static let readingLock = "habits_reading_lock"
        static let metDays = "habits_met_days"
        /// Device-only: never synced, never backed up.
        static let unlockedUntil = "habits_lock_unlocked_until"
        static let resetRequestedAt = "habits_lock_reset_requested_at"
    }

    /// `habits_goal_mode`: any other stored value reads as `number`.
    enum GoalMode: String {
        case number, queue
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

    /// How the goal is counted: a number of chapters, or the plan from the Binge queue.
    var goalMode: GoalMode {
        didSet { defaults.set(goalMode.rawValue, forKey: Keys.goalMode) }
    }

    /// "Stop reading when today's goal is met"; off by default. Works only with the goal on.
    var readingLock: Bool {
        didSet { defaults.set(readingLock, forKey: Keys.readingLock) }
    }

    /// Local dates (`YYYY-MM-DD`) on which the goal was met; only grows, sorted.
    private(set) var metDays: [String]

    /// Device-only: the lock is open for the rest of the day until this instant.
    var unlockedUntil: Int64? {
        didSet { Self.store(unlockedUntil, Keys.unlockedUntil, in: defaults) }
    }

    /// Device-only: when "Forgot PIN" was asked, for the 24-hour wait.
    var resetRequestedAt: Int64? {
        didSet { Self.store(resetRequestedAt, Keys.resetRequestedAt, in: defaults) }
    }

    private static func store(_ value: Int64?, _ key: String, in defaults: UserDefaults) {
        if let value {
            defaults.set(value, forKey: key)
        } else {
            defaults.removeObject(forKey: key)
        }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        goalMode = defaults.string(forKey: Keys.goalMode).flatMap(GoalMode.init) ?? .number
        readingLock = defaults.bool(forKey: Keys.readingLock)
        metDays = defaults.stringArray(forKey: Keys.metDays) ?? []
        unlockedUntil = (defaults.object(forKey: Keys.unlockedUntil) as? NSNumber)?.int64Value
        resetRequestedAt = (defaults.object(forKey: Keys.resetRequestedAt) as? NSNumber)?.int64Value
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

    /// The goal is the Binge queue's plan.
    var queueMode: Bool {
        goalEnabled && goalMode == .queue
    }

    /// The lock is on and has a goal to wait for.
    var lockActive: Bool {
        goalEnabled && readingLock
    }

    /// Nothing of the reading plan is in use: its settings row says "Off".
    var allOff: Bool {
        !goalEnabled && !readingLock
    }

    /// Notes that the goal was met on `day`; true when that was new.
    @discardableResult
    func addMetDay(_ day: String) -> Bool {
        guard !metDays.contains(day) else { return false }
        metDays = (metDays + [day]).sorted()
        defaults.set(metDays, forKey: Keys.metDays)
        return true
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
        if goalMode != fresh.goalMode {
            goalMode = fresh.goalMode
        }
        if readingLock != fresh.readingLock {
            readingLock = fresh.readingLock
        }
        if metDays != fresh.metDays {
            metDays = fresh.metDays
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

/// Settings → General: "Pick up again". The goal, streak and lock live in Settings → Reading habits.
struct HabitSettingsSection: View {
    @Bindable private var settings = HabitSettings.shared

    var body: some View {
        Section {
            Toggle(isOn: $settings.pickUpAgain) {
                Text("Pick up again")
                Text("Series left for a month with new chapters, in Recents")
            }
        }
        .themedRows()
    }
}
