import Foundation
import GRDB
import MangaData
import Testing
@testable import Tachiyomi

/// Release cadence inference, the upcoming calendar and Surprise me's picks.
struct ReleaseRhythmTests {
    static let day: Millis = 86_400_000
    let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        return calendar
    }()

    /// 2025-11-04, a Tuesday, at noon UTC.
    let tuesday: Millis = 1_762_257_600_000
    /// Weekday numbers in Calendar's scheme.
    let tuesdayNumber = 3

    func dates(every interval: Millis, count: Int, last: Millis) -> [Millis] {
        (0 ..< count).map { last - Millis($0) * interval }
    }

    @Test func weeklyOnAWeekday() {
        // Ten Tuesdays, at varied hours, plus a second chapter on one of them.
        var releases = dates(every: 7 * Self.day, count: 10, last: tuesday).enumerated().map { index, date in
            date + Millis(index % 3) * 3_600_000
        }
        releases.append(tuesday - 7 * Self.day + 600_000)
        let rhythm = ReleaseRhythmLogic.infer(dates: releases, now: tuesday + Self.day, calendar: calendar)
        guard case let .weekly(weekday, confidence) = rhythm else {
            Issue.record("Expected weekly, got \(rhythm)")
            return
        }
        #expect(weekday == tuesdayNumber)
        #expect(confidence > 0.9)
        #expect(rhythm.summary == "Usually updates on Tuesdays")
    }

    @Test func weeklyWithAMissedWeekStaysWeekly() {
        var releases = dates(every: 7 * Self.day, count: 8, last: tuesday)
        releases.remove(at: 3)
        let rhythm = ReleaseRhythmLogic.infer(dates: releases, now: tuesday, calendar: calendar)
        guard case .weekly(tuesdayNumber, _) = rhythm else {
            Issue.record("Expected weekly on Tuesday, got \(rhythm)")
            return
        }
    }

    @Test func biweekly() {
        let rhythm = ReleaseRhythmLogic.infer(
            dates: dates(every: 14 * Self.day, count: 8, last: tuesday),
            now: tuesday + 3 * Self.day,
            calendar: calendar
        )
        #expect(rhythm == .everyNDays(14, confidence: 1))
        #expect(rhythm.summary == "Usually updates every 2 weeks")
    }

    @Test func everyFewDays() {
        let rhythm = ReleaseRhythmLogic.infer(
            dates: dates(every: 3 * Self.day, count: 10, last: tuesday),
            now: tuesday,
            calendar: calendar
        )
        #expect(rhythm == .everyNDays(3, confidence: 1))
    }

    @Test func irregular() {
        let gaps: [Millis] = [2, 15, 4, 30, 9, 1, 21, 6]
        var releases = [tuesday]
        for gap in gaps {
            releases.append(releases[releases.count - 1] - gap * Self.day)
        }
        let rhythm = ReleaseRhythmLogic.infer(dates: releases, now: tuesday, calendar: calendar)
        guard case let .irregular(average) = rhythm else {
            Issue.record("Expected irregular, got \(rhythm)")
            return
        }
        #expect(abs(average - 11) < 0.01)
        #expect(rhythm.summary == "Updates irregularly, about every 11 days")
    }

    @Test func hiatusAfterThreeTimesTheUsualGap() {
        let releases = dates(every: 7 * Self.day, count: 8, last: tuesday)
        // 20 days since: late, not yet a hiatus.
        #expect(ReleaseRhythmLogic.infer(dates: releases, now: tuesday + 20 * Self.day, calendar: calendar)
            == .weekly(weekday: tuesdayNumber, confidence: 1))
        let rhythm = ReleaseRhythmLogic.infer(dates: releases, now: tuesday + 30 * Self.day, calendar: calendar)
        #expect(rhythm == .hiatus(usualDays: 7, sinceDays: 30))
        #expect(rhythm.summary == "Likely on hiatus: no new chapter in 30 days")
    }

    @Test func tooLittleData() {
        // Three release days, however many chapters, tell nothing.
        let releases = [tuesday, tuesday + 1000, tuesday - 7 * Self.day, tuesday - 14 * Self.day]
        #expect(ReleaseRhythmLogic.infer(dates: releases, now: tuesday, calendar: calendar) == .unknown)
        #expect(ReleaseRhythmLogic.infer(dates: [], now: tuesday, calendar: calendar) == .unknown)
        #expect(ReleaseRhythm.unknown.summary == nil)
    }

    @Test func uploadDateFallsBackToFetchDate() throws {
        let chapters = try [
            chapter(1, upload: 5000, fetch: 9000), chapter(2, upload: 0, fetch: 7000), chapter(3, upload: 0, fetch: 0),
        ]
        #expect(ReleaseRhythmLogic.releaseDates(chapters) == [5000, 7000])
    }

    func chapter(_ id: Int64, upload: Millis, fetch: Millis) throws -> ChapterRecord {
        try ChapterRecord(row: [
            "_id": id, "manga_id": 1, "url": "/c/\(id)", "name": "Ch \(id)", "read": false, "bookmark": false,
            "last_page_read": 0, "pages_left": 0, "chapter_number": Double(id), "source_order": 0,
            "date_fetch": fetch, "date_upload": upload, "memo": "{}",
        ])
    }

    // MARK: Upcoming

    @Test func weeklySeriesIsExpectedOnItsWeekday() {
        let rhythm = ReleaseRhythm.weekly(weekday: tuesdayNumber, confidence: 0.9)
        // Thursday after a Tuesday release: next Tuesday is five days out.
        let expected = ReleaseRhythmLogic.expected(
            mangaID: 1, rhythm: rhythm, lastRelease: tuesday, now: tuesday + 2 * Self.day, calendar: calendar
        )
        #expect(expected.count == 1)
        #expect(expected.first.map { calendar.component(.weekday, from: $0.day) } == tuesdayNumber)
        #expect(expected.first?.confidence == 0.9)
        // Released today already: not expected again today.
        let sameDay = ReleaseRhythmLogic.expected(
            mangaID: 1, rhythm: rhythm, lastRelease: tuesday, now: tuesday + 1000, calendar: calendar
        )
        #expect(sameDay.isEmpty)
    }

    @Test func intervalSeriesStaysOnSchedule() {
        let today = calendar.startOfDay(for: ReleaseRhythmLogic.date(tuesday))
        // Every 3 days, last out 4 days ago: one release missed, next due in 2 days.
        let expected = ReleaseRhythmLogic.expected(
            mangaID: 1,
            rhythm: .everyNDays(3, confidence: 1),
            lastRelease: tuesday - 4 * Self.day,
            now: tuesday,
            calendar: calendar
        )
        let offsets = expected.map { Int($0.day.timeIntervalSince(today) / 86400) }
        #expect(offsets == [2, 5])
        let none = ReleaseRhythmLogic.expected(
            mangaID: 1, rhythm: .hiatus(usualDays: 7, sinceDays: 40), lastRelease: 0, now: tuesday, calendar: calendar
        )
        #expect(none.isEmpty)
    }

    // MARK: Surprise me

    func libraryItem(_ id: Int64, unread: Int, read: Int = 0, lastRead: Millis = 0) throws -> LibraryManga {
        try LibraryManga(row: [
            "_id": id, "source": 2, "url": "/m/\(id)", "title": "Manga \(id)", "status": 1, "favorite": true,
            "initialized": true, "viewer": 0, "hideTitle": false, "chapter_flags": 0, "date_added": 0,
            "last_update": 0, "update_strategy": 0, "memo": "{}", "unread": unread, "read_count": read,
            "bookmarks": 0, "total": unread + read, "last_read": lastRead, "latest_fetch": 0, "category_ids": "",
        ])
    }

    @Test func surpriseCandidates() throws {
        let now = tuesday
        let items = try [
            libraryItem(1, unread: 5, read: 3, lastRead: now - Self.day),
            libraryItem(2, unread: 5),
            libraryItem(3, unread: 5, read: 2, lastRead: now - 90 * Self.day),
            libraryItem(4, unread: 0),
            libraryItem(5, unread: 8, read: 1, lastRead: now - Self.day),
            libraryItem(6, unread: 8),
        ]
        // AniList numbering: 5 plan to read, 4 dropped.
        let tracks: [Int64: [LibraryTrack]] = [
            5: [LibraryTrack(syncID: 2, status: 5, title: "")],
            6: [LibraryTrack(syncID: 2, status: 4, title: "")],
        ]
        let candidates = SurpriseLogic.candidates(items, tracks: tracks, stalledDays: 30, now: now)
        #expect(candidates.map(\.id) == [2, 3, 5])
        #expect(candidates.map(\.reason) == [.notStarted, .stalled(days: 90), .planToRead])
        #expect(candidates[1].reason.title == "You stopped reading 3 months ago")
    }

    @Test func surprisePicksFavourMoreChaptersAndSkipSeenOnes() throws {
        let candidates = try [
            SurpriseLogic.Candidate(item: libraryItem(1, unread: 1), reason: .notStarted),
            SurpriseLogic.Candidate(item: libraryItem(2, unread: 150), reason: .notStarted),
        ]
        var generator = SeededGenerator(seed: 42)
        var counts: [Int64: Int] = [:]
        for _ in 0 ..< 2000 {
            if let pick = SurpriseLogic.pick(candidates, using: &generator) {
                counts[pick.id, default: 0] += 1
            }
        }
        #expect(counts[2, default: 0] > counts[1, default: 0] * 4)
        #expect(counts[1, default: 0] > 0)
        #expect(SurpriseLogic.pick(candidates, excluding: [2], using: &generator)?.id == 1)
        // Everything seen: start over rather than show nothing.
        #expect(SurpriseLogic.pick(candidates, excluding: [1, 2], using: &generator) != nil)
        #expect(SurpriseLogic.pick([], using: &generator) == nil)
    }
}

/// A deterministic generator (SplitMix64) for repeatable random picks.
struct SeededGenerator: RandomNumberGenerator {
    var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var value = state
        value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        return value ^ (value >> 31)
    }
}
