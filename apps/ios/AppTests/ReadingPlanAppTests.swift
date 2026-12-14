import Foundation
import MangaCore
import MangaData
import Testing
@testable import Tachiyomi

/// The Reading plan's app side: chapters a day beside the queue, the synced habit keys, the lock's device-only state.
@MainActor
struct ReadingPlanAppTests {
    private func defaults() -> UserDefaults {
        let suite = "reading-plan-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite) ?? .standard
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    private let alpha = SeriesKey(source: 1001, url: "/series/alpha")
    private let beta = SeriesKey(source: 1001, url: "/series/beta")

    @Test func countsLiveBesideTheQueueAndLeaveWithTheSeries() {
        let defaults = defaults()
        let store = PersonalStore(defaults: defaults)
        store.toggleQueued(alpha)
        store.toggleQueued(beta)
        store.setDailyCount(4, for: alpha)
        store.setDailyCount(99, for: beta)
        #expect(store.dailyCount(alpha) == 4)
        #expect(store.dailyCount(beta) == 20)
        // The queue is still a plain array of series keys, so an older app keeps it.
        let queue: [SeriesKey]? = PersonalStore.decode(defaults.string(forKey: PersonalStore.Keys.queue))
        #expect(queue == [alpha, beta])
        let json = defaults.string(forKey: PersonalStore.Keys.dailyCounts)
        #expect(json == #"{"1001\n\/series\/alpha":4,"1001\n\/series\/beta":20}"#)
        store.setDailyCount(nil, for: beta)
        #expect(store.dailyCount(beta) == nil)
        store.removeFromQueue(alpha)
        #expect(store.dailyCounts.isEmpty)
        // A count for a series that isn't queued is not kept.
        store.setDailyCount(3, for: alpha)
        #expect(store.dailyCount(alpha) == nil)
    }

    @Test func restoredQueueIsAUnion() {
        let store = PersonalStore(defaults: defaults())
        store.toggleQueued(alpha)
        store.setDailyCount(2, for: alpha)
        store.mergeBackupQueue([
            BackupQueueEntry(source: 1001, url: "/series/beta", dailyCount: 5),
            BackupQueueEntry(source: 1001, url: "/series/alpha", dailyCount: 9),
        ])
        #expect(store.queue == [alpha, beta])
        #expect(store.dailyCount(alpha) == 2)
        #expect(store.dailyCount(beta) == 5)
        #expect(store.backupQueue().map(\.dailyCount) == [2, 5])
    }

    @Test func habitKeysSyncAndOnlyTheDeviceOnesStayHome() {
        for key in [HabitSettings.Keys.goalMode, PersonalStore.Keys.dailyCounts] {
            #expect(SyncedSettings.kinds[key] == .string)
        }
        #expect(SyncedSettings.kinds[HabitSettings.Keys.readingLock] == .bool)
        #expect(SyncedSettings.kinds[HabitSettings.Keys.metDays] == .strings)
        #expect(SyncedSettings.kinds[HabitSettings.Keys.unlockedUntil] == nil)
        #expect(SyncedSettings.kinds[HabitSettings.Keys.resetRequestedAt] == nil)
    }

    @Test func metDaysAreAUnionWhenSyncedIn() {
        let defaults = defaults()
        defaults.set(["2026-12-01", "2026-12-03"], forKey: HabitSettings.Keys.metDays)
        SyncedSettings.write([HabitSettings.Keys.metDays: .strings(["2026-12-02", "2026-12-03"])], to: defaults)
        #expect(defaults.stringArray(forKey: HabitSettings.Keys.metDays) == ["2026-12-01", "2026-12-02", "2026-12-03"])
    }

    @Test func settingsReadTheContractDefaults() {
        let defaults = defaults()
        let settings = HabitSettings(defaults: defaults)
        #expect(!settings.goalEnabled && !settings.readingLock && settings.allOff)
        #expect(settings.goalMode == .number && settings.metDays.isEmpty)
        defaults.set("anything else", forKey: HabitSettings.Keys.goalMode)
        #expect(HabitSettings(defaults: defaults).goalMode == .number)
        settings.goalEnabled = true
        settings.goalMode = .queue
        #expect(settings.queueMode)
        settings.readingLock = true
        #expect(settings.lockActive)
        settings.goalEnabled = false
        #expect(!settings.lockActive && !settings.queueMode)
        #expect(settings.addMetDay("2026-12-09") && !settings.addMetDay("2026-12-09"))
        #expect(HabitSettings(defaults: defaults).metDays == ["2026-12-09"])
    }

    @Test func lockStateFollowsTheContractWithTheDeviceUnlock() {
        let defaults = defaults()
        let settings = HabitSettings(defaults: defaults)
        let plan = HabitPlan(settings: settings)
        let lock = ReadingLock(settings: settings, plan: plan)
        // Off by default: never locked.
        #expect(lock.state() == .open)
        settings.goalEnabled = true
        settings.readingLock = true
        // The plan was never worked out for today, so the goal is not known to be met.
        #expect(lock.state() == .open)
        settings.unlockedUntil = 5
        #expect(HabitSettings(defaults: defaults).unlockedUntil == 5)
        settings.unlockedUntil = nil
        #expect(defaults.object(forKey: HabitSettings.Keys.unlockedUntil) == nil)
    }

    @Test func pinResetWaitsTwentyFourHours() {
        let settings = HabitSettings(defaults: defaults())
        let lock = ReadingLock(settings: settings, plan: HabitPlan(settings: settings))
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        #expect(lock.reset(now: now) == nil)
        lock.requestReset(now: now)
        #expect(lock.reset(now: now)?.ready == false)
        #expect(lock.reset(now: now.addingTimeInterval(86399))?.ready == false)
        #expect(lock.reset(now: now.addingTimeInterval(86400))?.ready == true)
        #expect(ReadingLock.countdown(86_400_000) == "24 h 0 min")
        lock.cancelReset()
        #expect(lock.reset(now: now) == nil)
    }
}
