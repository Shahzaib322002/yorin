import Foundation
import MangaData
import Testing
@testable import Tachiyomi

/// Sync frequency, the reading position hint from another device, rolling downloads and the
/// new synced settings.
struct SyncScheduleTests {
    let now = Date(timeIntervalSince1970: 1_000_000)

    // MARK: Frequency

    @Test func theOldSwitchCarriesOver() {
        #expect(SyncFrequency.stored(nil, legacyAutomatic: nil) == .automatic)
        #expect(SyncFrequency.stored(nil, legacyAutomatic: true) == .automatic)
        #expect(SyncFrequency.stored(nil, legacyAutomatic: false) == .manual)
        #expect(SyncFrequency.stored("daily", legacyAutomatic: false) == .daily)
        #expect(SyncFrequency.stored("bogus", legacyAutomatic: false) == .manual)
    }

    @Test func automaticSyncsOnEveryTrigger() {
        for trigger in [SyncTrigger.foreground, .background, .backgroundRefresh, .chapterFinished, .readingPosition] {
            #expect(SyncSchedule.shouldSync(frequency: .automatic, trigger: trigger, lastSync: now, now: now))
            #expect(!SyncSchedule.shouldSync(frequency: .manual, trigger: trigger, lastSync: nil, now: now))
        }
    }

    @Test func dailySyncsOncePerDayOnAppAndBackgroundTriggersOnly() {
        let recent = now.addingTimeInterval(-3600)
        let old = now.addingTimeInterval(-25 * 3600)
        #expect(!SyncSchedule.shouldSync(frequency: .daily, trigger: .foreground, lastSync: recent, now: now))
        #expect(SyncSchedule.shouldSync(frequency: .daily, trigger: .foreground, lastSync: old, now: now))
        #expect(SyncSchedule.shouldSync(frequency: .daily, trigger: .background, lastSync: old, now: now))
        #expect(SyncSchedule.shouldSync(frequency: .daily, trigger: .backgroundRefresh, lastSync: nil, now: now))
        #expect(!SyncSchedule.shouldSync(frequency: .daily, trigger: .chapterFinished, lastSync: old, now: now))
        #expect(!SyncSchedule.shouldSync(frequency: .daily, trigger: .readingPosition, lastSync: old, now: now))
    }

    @Test func nextDailySyncIsADayAfterTheLast() {
        let last = now.addingTimeInterval(-3600)
        #expect(SyncSchedule.nextAutomaticSync(frequency: .daily, lastSync: last, now: now)
            == last.addingTimeInterval(24 * 3600))
        #expect(SyncSchedule.nextAutomaticSync(frequency: .daily, lastSync: now.addingTimeInterval(-90000), now: now)
            == nil)
        #expect(SyncSchedule.nextAutomaticSync(frequency: .daily, lastSync: nil, now: now) == nil)
        #expect(SyncSchedule.nextAutomaticSync(frequency: .automatic, lastSync: last, now: now) == nil)
    }

    // MARK: Position from another device

    func position(page: Int = 22, read: Bool = false, device: SyncPositionDevice?) -> ReadingPositionInfo {
        ReadingPositionInfo(
            chapterID: 7,
            chapterName: "Chapter 12",
            page: page,
            read: read,
            updatedAt: Millis(now.timeIntervalSince1970 * 1000) - 5 * 60000,
            device: device
        )
    }

    @Test func offersAnotherDevicesUnfinishedPosition() throws {
        let phone = SyncPositionDevice(id: "P", name: "iPhone")
        let hint = try #require(ReadingPositionSync.hint(for: position(device: phone), installID: "T"))
        #expect(hint.page == 23)
        #expect(hint.chapterID == 7)
        #expect(hint.text(now: now) == "Continue from page 23 · iPhone · 5 min ago")
    }

    @Test func noHintForThisDeviceUnknownDevicesOrFinishedChapters() {
        let phone = SyncPositionDevice(id: "P", name: "iPhone")
        #expect(ReadingPositionSync.hint(for: position(device: phone), installID: "P") == nil)
        #expect(ReadingPositionSync.hint(for: position(device: nil), installID: "T") == nil)
        #expect(ReadingPositionSync.hint(for: position(read: true, device: phone), installID: "T") == nil)
        #expect(ReadingPositionSync.hint(for: position(page: 0, device: phone), installID: "T") == nil)
        #expect(ReadingPositionSync.hint(for: nil, installID: "T") == nil)
    }

    @Test func relativeTimes() {
        let ms = Millis(now.timeIntervalSince1970 * 1000)
        #expect(ContinueHint.ago(ms - 20000, now: now) == "just now")
        #expect(ContinueHint.ago(ms - 3 * 3_600_000, now: now) == "3 h ago")
        #expect(ContinueHint.ago(ms - 86_400_000, now: now) == "yesterday")
        #expect(ContinueHint.ago(ms - 3 * 86_400_000, now: now) == "3 days ago")
    }

    // MARK: Rolling downloads

    @Test func rollingDownloadsMapToTheTwoSettings() {
        #expect(RollingDownloads.current(downloadAhead: 0, removeAfterReadSlots: 0) == nil)
        #expect(RollingDownloads.current(downloadAhead: 2, removeAfterReadSlots: -1) == nil)
        let rolling = RollingDownloads.current(downloadAhead: 3, removeAfterReadSlots: 1)
        #expect(rolling == RollingDownloads(ahead: 3, behind: 2))
        #expect(rolling?.downloadAhead == 3)
        #expect(rolling?.removeAfterReadSlots == 1)
        #expect(rolling?.summary == "Keep 3 ahead · delete 2 behind")
    }

    @Test func turningRollingOnKeepsWhatIsAlreadySet() {
        #expect(RollingDownloads.enabling(downloadAhead: 0, removeAfterReadSlots: -1) == .standard)
        #expect(RollingDownloads.enabling(downloadAhead: 3, removeAfterReadSlots: -1)
            == RollingDownloads(ahead: 3, behind: RollingDownloads.standard.behind))
        #expect(RollingDownloads.enabling(downloadAhead: 0, removeAfterReadSlots: 4)
            == RollingDownloads(ahead: RollingDownloads.standard.ahead, behind: 5))
        // Round trip through the stored settings.
        for ahead in RollingDownloads.aheadRange {
            for behind in RollingDownloads.behindRange {
                let rolling = RollingDownloads(ahead: ahead, behind: behind)
                #expect(RollingDownloads.current(
                    downloadAhead: rolling.downloadAhead,
                    removeAfterReadSlots: rolling.removeAfterReadSlots
                ) == rolling)
            }
        }
    }

    // MARK: Synced settings

    @Test @MainActor func libraryExtrasSync() {
        typealias Keys = LibraryInsightsSettings.Keys
        #expect(SyncedSettings.accepts(Keys.stalledEnabled, .bool(false)))
        #expect(SyncedSettings.accepts(Keys.statusBadges, .bool(false)))
        #expect(SyncedSettings.accepts(Keys.stalledFilter, .bool(true)))
        #expect(SyncedSettings.accepts(Keys.stalledDays, .int(60)))
        #expect(!SyncedSettings.accepts(Keys.stalledDays, .string("60")))
        // The sync frequency belongs to each device.
        #expect(SyncedSettings.kinds[SyncController.Keys.frequency] == nil)
    }
}
