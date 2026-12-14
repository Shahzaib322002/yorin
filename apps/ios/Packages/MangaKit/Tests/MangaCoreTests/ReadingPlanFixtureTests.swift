import Foundation
import Testing
@testable import MangaCore

/// The `readingPlan` group of `contracts/fixtures/logic-cases.json`.
struct ReadingPlanFixtureTests {
    struct QueueCase: Decodable { var series: String; var dailyCount: Int?; var left: Int }
    struct FinishCase: Decodable { var series: String; var chapter: String }
    struct RowCase: Decodable, Equatable { var series: String; var done: Int; var target: Int }
    struct ProgressExpect: Decodable {
        var rows: [RowCase]; var skipped: [String]; var done: Int; var target: Int; var met: Bool
    }

    struct ProgressCase: Decodable {
        var name: String; var queue: [QueueCase]; var finishedToday: [FinishCase]; var expect: ProgressExpect
    }

    struct StreakExpect: Decodable { var current: Int; var longest: Int }
    struct StreakCase: Decodable {
        var name: String; var now: Int64; var timeZone: String; var metDays: [String]; var expect: StreakExpect
    }

    struct DayCase: Decodable { var at: Int64; var timeZone: String; var expect: String }
    struct LockCase: Decodable {
        var name: String; var now: Int64; var lockOn: Bool; var goalMet: Bool
        var unlockedUntil: Int64?; var inChapter: Bool; var expect: String
    }

    struct UnlockCase: Decodable { var name: String; var now: Int64; var timeZone: String; var expect: Int64 }
    struct ResetExpect: Decodable { var readyAt: Int64; var ready: Bool; var remainingMs: Int64 }
    struct ResetCase: Decodable { var name: String; var requestedAt: Int64; var now: Int64; var expect: ResetExpect }
    struct Pair<T: Decodable, E: Decodable>: Decodable {
        var input: T; var expect: E
        init(from decoder: Decoder) throws {
            var container = try decoder.unkeyedContainer()
            input = try container.decode(T.self)
            expect = try container.decode(E.self)
        }
    }

    struct Group: Decodable {
        var planProgress: [ProgressCase]; var streak: [StreakCase]; var localDay: [DayCase]; var lockState: [LockCase]
        var unlockUntil: [UnlockCase]; var pinReset: [ResetCase]
        var pinValid: [Pair<String, Bool>]; var dailyCount: [Pair<Int?, Int?>]
    }

    struct File: Decodable { var readingPlan: Group }

    static func group() throws -> Group {
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0 ..< 7 {
            url.deleteLastPathComponent()
        }
        let data = try Data(contentsOf: url.appendingPathComponent("contracts/fixtures/logic-cases.json"))
        return try JSONDecoder().decode(File.self, from: data).readingPlan
    }

    @Test func planProgress() throws {
        for item in try Self.group().planProgress {
            let out = ReadingPlan.planProgress(
                queue: item.queue.map { .init(series: $0.series, dailyCount: $0.dailyCount, left: $0.left) },
                finishedToday: item.finishedToday.map { .init(series: $0.series, chapter: $0.chapter) }
            )
            #expect(
                out.rows.map { RowCase(series: $0.series, done: $0.done, target: $0.target) } == item.expect.rows,
                "\(item.name)"
            )
            #expect(out.skipped == item.expect.skipped, "\(item.name)")
            #expect(
                out.done == item.expect.done && out.target == item.expect.target && out.met == item.expect.met,
                "\(item.name)"
            )
        }
    }

    @Test func streak() throws {
        for item in try Self.group().streak {
            let out = ReadingPlan.streak(now: item.now, timeZone: item.timeZone, metDays: item.metDays)
            #expect(out.current == item.expect.current && out.longest == item.expect.longest, "\(item.name)")
        }
    }

    @Test func localDay() throws {
        for item in try Self.group().localDay {
            #expect(ReadingPlan.localDay(at: item.at, timeZone: item.timeZone) == item.expect, "\(item.at)")
        }
    }

    @Test func lockState() throws {
        for item in try Self.group().lockState {
            let out = ReadingPlan.lockState(
                now: item.now,
                lockOn: item.lockOn,
                goalMet: item.goalMet,
                unlockedUntil: item.unlockedUntil,
                inChapter: item.inChapter
            )
            #expect(out.rawValue == item.expect, "\(item.name)")
        }
    }

    @Test func unlockUntil() throws {
        for item in try Self.group().unlockUntil {
            #expect(ReadingPlan.unlockUntil(now: item.now, timeZone: item.timeZone) == item.expect, "\(item.name)")
        }
    }

    @Test func pinReset() throws {
        for item in try Self.group().pinReset {
            let out = ReadingPlan.pinReset(requestedAt: item.requestedAt, now: item.now)
            #expect(
                out.readyAt == item.expect.readyAt && out.ready == item.expect.ready
                    && out.remainingMs == item.expect.remainingMs,
                "\(item.name)"
            )
        }
    }

    @Test func pinValidAndCount() throws {
        let group = try Self.group()
        for item in group.pinValid {
            #expect(ReadingPlan.pinValid(item.input) == item.expect, "\(item.input)")
        }
        for item in group.dailyCount {
            #expect(
                ReadingPlan.dailyCount(item.input) == item.expect,
                "\(String(describing: item.input))"
            )
        }
        #expect(group.planProgress.count >= 16)
    }
}
