import ExtensionRuntime
import Foundation
import MangaCore
import SourceRuntime
import Testing
@testable import Tachiyomi

struct SourceHealthTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func record(_ outcomes: [(hoursAgo: Double, error: SourceErrorKind?)]) -> SourceHealthRecord {
        var record = SourceHealthRecord()
        for outcome in outcomes {
            record.append(SourceOutcome(
                date: now.addingTimeInterval(-outcome.hoursAgo * 3600),
                operation: .libraryUpdate,
                error: outcome.error
            ))
        }
        return record
    }

    @Test func noOutcomesIsUnknown() {
        #expect(SourceHealthLogic.status(of: nil, now: now) == .unknown)
        #expect(SourceHealthLogic.status(of: SourceHealthRecord(), now: now) == .unknown)
    }

    @Test func successesAreHealthy() {
        #expect(SourceHealthLogic.status(of: record([(3, nil), (2, nil), (1, nil)]), now: now) == .healthy)
    }

    @Test func oneFailureIsDegraded() {
        #expect(SourceHealthLogic.status(of: record([(2, nil), (1, .network)]), now: now) == .degraded)
    }

    @Test func frequentFailuresAreDegradedEvenAfterASuccess() {
        let mixed = record([(6, nil), (5, .timeout), (4, nil), (3, .http(500)), (2, nil), (1, nil)])
        #expect(SourceHealthLogic.status(of: mixed, now: now) == .degraded)
        let rare = record([(9, .timeout)] + (1 ... 8).reversed().map { (Double($0), nil) })
        #expect(SourceHealthLogic.status(of: rare, now: now) == .healthy)
    }

    @Test func failuresInARowAreFailing() {
        #expect(SourceHealthLogic.status(of: record([(3, nil), (2, .http(503)), (1, .parse)]), now: now) == .failing)
    }

    @Test func failingForAWeekIsDead() {
        let old = record([(24 * 9, nil), (24 * 8, .http(404)), (1, .http(404))])
        #expect(SourceHealthLogic.status(of: old, now: now) == .dead)
        let recent = record([(24 * 6, .http(404)), (1, .http(404))])
        #expect(SourceHealthLogic.status(of: recent, now: now) == .failing)
    }

    @Test func cloudflareCheckComesFirst() {
        #expect(SourceHealthLogic.status(of: record([(2, nil), (1, .cloudflare)]), now: now) == .needsCloudflare)
        let longFailing = record([(24 * 10, .network), (1, .cloudflare)])
        #expect(SourceHealthLogic.status(of: longFailing, now: now) == .needsCloudflare)
    }

    @Test func successClearsTheFailingStreak() {
        var failing = record([(24 * 10, .network), (24 * 9, .network)])
        #expect(failing.failingSince == now.addingTimeInterval(-24 * 10 * 3600))
        failing.append(SourceOutcome(date: now, operation: .healthCheck))
        #expect(failing.failingSince == nil)
        #expect(failing.lastSuccess == now)
        #expect(SourceHealthLogic.status(of: failing, now: now) == .degraded)
    }

    @Test func recordKeepsTheNewestOutcomes() {
        let long = record((1 ... 30).reversed().map { (Double($0), nil) })
        #expect(long.outcomes.count == SourceHealthRecord.keptOutcomes)
        #expect(long.outcomes.last?.date == now.addingTimeInterval(-3600))
    }

    @Test func errorsAreClassified() throws {
        let url = try #require(URL(string: "https://example.test/api"))
        #expect(SourceErrorKind.classify(HTTPError.challenge(url: url)) == .cloudflare)
        #expect(SourceErrorKind.classify(BrowserTransportError.challenge(url: url)) == .cloudflare)
        #expect(SourceErrorKind.classify(HTTPError.status(503, url: url)) == .http(503))
        #expect(SourceErrorKind.classify(URLError(.notConnectedToInternet)) == .network)
        #expect(SourceErrorKind.classify(URLError(.timedOut)) == .timeout)
        #expect(SourceErrorKind.classify(SourceHealthTimeout()) == .timeout)
        #expect(SourceErrorKind.classify(SourceError.parsing("no list")) == .parse)
        #expect(SourceErrorKind.classify(JavaScriptError.exception("x is undefined")) == .parse)
        #expect(SourceErrorKind.classify(ExtensionError.script("boom")) == .parse)
        #expect(SourceErrorKind.classify(ExtensionError.script("site is showing a Cloudflare check")) == .cloudflare)
        #expect(SourceErrorKind.classify(CancellationError()) == nil)
        #expect(SourceErrorKind.classify(URLError(.cancelled)) == nil)
    }

    @Test func alertsOnlyWhenASourceNewlyNeedsAttention() {
        #expect(SourceHealthLogic.shouldAlert(from: .healthy, to: .failing))
        #expect(SourceHealthLogic.shouldAlert(from: .degraded, to: .needsCloudflare))
        #expect(SourceHealthLogic.shouldAlert(from: .unknown, to: .dead))
        #expect(SourceHealthLogic.shouldAlert(from: .failing, to: .dead))
        #expect(SourceHealthLogic.shouldAlert(from: .failing, to: .needsCloudflare))
        #expect(!SourceHealthLogic.shouldAlert(from: .failing, to: .failing))
        #expect(!SourceHealthLogic.shouldAlert(from: .dead, to: .failing))
        #expect(!SourceHealthLogic.shouldAlert(from: .healthy, to: .degraded))
        #expect(!SourceHealthLogic.shouldAlert(from: .failing, to: .healthy))
    }

    @Test func alertText() {
        let text = SourceHealthLogic.alertText(sourceName: "MangaX", status: .failing, series: 12)
        #expect(text.title == "MangaX is failing")
        #expect(text.body == "12 series affected. Tap to check.")
        #expect(SourceHealthLogic.alertText(sourceName: "MangaX", status: .needsCloudflare, series: 1).body
            == "1 series affected. Tap to check.")
    }

    @Test func checksRunAtMostOnceADay() {
        #expect(SourceHealthSchedule.isDue(enabled: true, lastRun: nil, now: now))
        #expect(!SourceHealthSchedule.isDue(enabled: false, lastRun: nil, now: now))
        #expect(!SourceHealthSchedule.isDue(enabled: true, lastRun: now.addingTimeInterval(-3600), now: now))
        #expect(!SourceHealthSchedule.isDue(enabled: true, lastRun: now.addingTimeInterval(-20 * 3600), now: now))
        // A background task woken a few minutes early still counts.
        #expect(SourceHealthSchedule.isDue(enabled: true, lastRun: now.addingTimeInterval(-23.9 * 3600), now: now))
        #expect(SourceHealthSchedule.isDue(enabled: true, lastRun: now.addingTimeInterval(-30 * 3600), now: now))
    }

    @Test func checkedSeriesTakeTurns() {
        let ids: [Int64] = [30, 10, 20]
        let picks = (0 ..< 4).compactMap { SourceHealthSchedule.series(ids, turn: $0, id: { $0 }) }
        #expect(picks == [10, 20, 30, 10])
        #expect(SourceHealthSchedule.series([Int64](), turn: 0, id: { $0 }) == nil)
    }

    @Test func refreshIntervalIncludesHealthChecks() {
        #expect(LibraryUpdater.refreshInterval(updateHours: 0, backupHours: 0, healthHours: 24) == 24)
        #expect(LibraryUpdater.refreshInterval(updateHours: 12, backupHours: 0, healthHours: 24) == 12)
    }

    @MainActor
    @Test func monitorRecordsOutcomesButNotCancellations() {
        let monitor = SourceHealthMonitor(defaults: nil)
        monitor.record(7, .browse, error: HTTPError.status(500, url: URL(fileURLWithPath: "/")))
        monitor.record(7, .details, error: CancellationError())
        monitor.record(LocalSource.sourceID, .browse, error: URLError(.timedOut))
        #expect(monitor.records[7]?.outcomes.count == 1)
        #expect(monitor.records[LocalSource.sourceID] == nil)
        #expect(monitor.status(7) == .degraded)
    }

    @Test func appLinksRoundTrip() {
        let links: [AppLink] = [.sourceHealth, .updates, .recaps, .manga(4), .reader(mangaID: 4, chapterID: 9)]
        for link in links {
            #expect(AppLink(rawValue: link.rawValue) == link)
        }
        #expect(AppLink(rawValue: "reader/1") == nil)
        #expect(AppLink.sourceHealth.destination.tab == .browse)
        #expect(AppLink.reader(mangaID: 4, chapterID: 9).destination.path
            == [.manga(id: 4), .reader(mangaID: 4, chapterID: 9)])
    }

    @Test func dotFollowsStatus() {
        #expect(SourceHealthStatus.unknown.dot == nil)
        #expect(SourceHealthStatus.healthy.dot == .green)
        #expect(SourceHealthStatus.degraded.dot == .amber)
        #expect(SourceHealthStatus.needsCloudflare.dot == .amber)
        #expect(SourceHealthStatus.failing.dot == .red)
        #expect(SourceHealthStatus.dead.dot == .red)
    }

    @Test func dotFromRecordedOutcomes() {
        let failing = record([(3, nil), (2, .http(503)), (1, .network)])
        #expect(SourceHealthLogic.status(of: failing, now: now).dot == .red)
        let challenged = record([(2, nil), (1, .cloudflare)])
        #expect(SourceHealthLogic.status(of: challenged, now: now).dot == .amber)
        let recovered = record([(3, .network), (2, .network), (1, nil)])
        #expect(SourceHealthLogic.status(of: recovered, now: now).dot != .red)
    }

    @Test func recordKeepsARollingWindowAndTheLastSuccess() {
        var record = SourceHealthRecord()
        let start = now.addingTimeInterval(-100 * 3600)
        record.append(SourceOutcome(date: start, operation: .pages))
        for hour in 1 ... 30 {
            record.append(SourceOutcome(
                date: start.addingTimeInterval(Double(hour) * 3600),
                operation: .libraryUpdate,
                error: .timeout
            ))
        }
        #expect(record.outcomes.count == SourceHealthRecord.keptOutcomes)
        #expect(record.lastSuccess == start)
        #expect(record.failingSince == start.addingTimeInterval(3600))
    }
}
