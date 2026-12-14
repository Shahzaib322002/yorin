import Foundation
import MangaCore
import MangaData
import Testing
@testable import Tachiyomi

private func record(_ id: Int64, _ title: String, source: Int64 = 1) -> MangaRecord {
    var manga = MangaRecord(source: source, manga: SManga(url: "/\(id)", title: title))
    manga.id = id
    return manga
}

struct MigrationTitleMatchTests {
    @Test func cleansBracketsPunctuationAndCase() {
        #expect(MigrationTitleMatch.clean("Solo Leveling (Official) [HQ]") == "solo leveling")
        #expect(MigrationTitleMatch.clean("Kaguya-sama: Love Is War!") == "kaguya sama love is war")
        // Only brackets: the text inside is kept rather than nothing.
        #expect(MigrationTitleMatch.clean("[Oneshot]") == "oneshot")
    }

    @Test func similarityIsOneForEqualAndLowForUnrelated() {
        #expect(MigrationTitleMatch.similarity("berserk", "berserk") == 1)
        #expect(MigrationTitleMatch.similarity("berserk", "one piece") < MigrationTitleMatch.threshold)
        #expect(MigrationTitleMatch.similarity("", "") == 1)
    }

    @Test func picksTheClosestTitleAboveTheThreshold() {
        let candidates = ["One Punch-Man", "One Piece (Colored)", "Onepiece Party"]
        #expect(MigrationTitleMatch.best(for: "One Piece", in: candidates, title: \.self) == "One Piece (Colored)")
    }

    @Test func refusesWhenNothingIsCloseEnough() {
        #expect(MigrationTitleMatch.best(for: "Berserk", in: ["Vagabond", "Kingdom"], title: \.self) == nil)
        #expect(MigrationTitleMatch.best(for: "Berserk", in: [String](), title: \.self) == nil)
    }
}

struct BatchMigrationQueueTests {
    @Test func countsSearchesMatchesAndReadyItems() {
        var queue = BatchMigrationQueue(manga: [record(1, "A"), record(2, "B"), record(3, "C"), record(1, "A")])
        #expect(queue.total == 3)
        #expect(queue.isSearching)
        let first = queue.startNextSearch()
        #expect(first?.id == 1)
        #expect(queue.item(1)?.search == .searching)
        queue.setResult(1, BatchMigrationCandidate(manga: record(11, "A", source: 2), sourceID: 2, sourceName: "S"))
        _ = queue.startNextSearch()
        queue.setResult(2, nil)
        #expect(queue.searched == 2)
        #expect(queue.found == 1)
        #expect(queue.ready.map(\.id) == [1])
        queue.stopSearching()
        #expect(!queue.isSearching)
        #expect(queue.item(3)?.search == .notFound)
    }

    @Test func skippingAndChoosingByHand() {
        var queue = BatchMigrationQueue(manga: [record(1, "A"), record(2, "B")])
        let match = BatchMigrationCandidate(manga: record(11, "A", source: 2), sourceID: 2, sourceName: "S")
        queue.setResult(1, match)
        queue.setSkipped(1, true)
        #expect(queue.ready.isEmpty)
        queue.choose(1, match)
        #expect(queue.ready.map(\.id) == [1], "picking a match by hand includes the series again")
        queue.setChapters(1, ChapterSummary(count: 5, latest: 5))
        #expect(queue.item(1)?.candidate?.chapters?.count == 5)
    }

    @Test func summaryAndRetry() {
        var queue = BatchMigrationQueue(manga: [record(1, "A"), record(2, "B"), record(3, "C")])
        let match = BatchMigrationCandidate(manga: record(11, "A", source: 2), sourceID: 2, sourceName: "S")
        queue.setResult(1, match)
        queue.setResult(2, match)
        queue.setResult(3, nil)
        queue.setOutcome(1, .migrated)
        queue.setOutcome(2, .failed("offline"))
        #expect(queue.summary == .init(migrated: 1, skipped: 1, failed: 1))
        #expect(queue.failedIDs == [2])
        #expect(queue.ready.map(\.id) == [2], "a failure stays ready; migrated ones don't")
        queue.retryFailed()
        #expect(queue.item(2)?.outcome == .pending)
        queue.setOutcome(2, .migrating)
        queue.resetInterrupted()
        #expect(queue.item(2)?.outcome == .pending)
    }
}

/// Counts searches running at once.
@MainActor
private final class Probe {
    var running = 0
    var peak = 0
    var queries: [String] = []
    var migrated: [Int64] = []
}

@MainActor
struct BatchMigrationModelTests {
    private let sources = [
        SourceItem(id: 2, name: "First", lang: "en", supportsLatest: true),
        SourceItem(id: 3, name: "Second", lang: "en", supportsLatest: true),
    ]

    private func services(
        _ probe: Probe,
        results: @escaping (Int64, String) -> [String],
        failMigration: Set<Int64> = []
    ) -> BatchMigrationModel.Services {
        BatchMigrationModel.Services(
            search: { source, query in
                probe.running += 1
                probe.peak = max(probe.peak, probe.running)
                probe.queries.append("\(source.id):\(query)")
                try? await Task.sleep(for: .milliseconds(5))
                probe.running -= 1
                return results(source.id, query).map { SManga(url: "/\($0)", title: $0) }
            },
            resolve: { manga, sourceID in
                var resolved = MangaRecord(source: sourceID, manga: manga)
                resolved.id = Int64(abs(manga.title.hashValue % 100_000)) + 1000
                return resolved
            },
            chapters: { _ in ChapterSummary(count: 3, latest: 3) },
            migrate: { old, _ in
                if failMigration.contains(old.id ?? 0) {
                    throw BatchMigrationError.sourceMissing
                }
                probe.migrated.append(old.id ?? 0)
            }
        )
    }

    @Test func searchesSourcesInPriorityOrderAndTakesTheFirstGoodMatch() async {
        let probe = Probe()
        let model = BatchMigrationModel(
            manga: [record(1, "Berserk"), record(2, "Vagabond"), record(3, "Unknown Title")],
            sources: sources,
            services: services(probe) { source, query in
                switch (source, query) {
                case (2, "Berserk"): ["Berserk"]
                case (2, "Vagabond"): ["Kingdom"]
                case (3, "Vagabond"): ["Vagabond (Official)"]
                default: []
                }
            }
        )
        await model.startSearching(concurrency: 2)
        let queue = model.queue
        #expect(queue.item(1)?.candidate?.sourceID == 2)
        #expect(queue.item(2)?.candidate?.sourceID == 3, "falls through to the next source")
        #expect(queue.item(2)?.candidate?.manga.title == "Vagabond (Official)")
        #expect(queue.item(3)?.search == .notFound)
        #expect(queue.item(1)?.candidate?.chapters?.count == 3)
        // Berserk matched on the first source, so the second was never asked.
        #expect(!probe.queries.contains("3:Berserk"))
        #expect(probe.peak <= 2)
    }

    @Test func limitsConcurrentSearches() async {
        let probe = Probe()
        let manga = (1 ... 12).map { record(Int64($0), "Series \($0)") }
        let model = BatchMigrationModel(manga: manga, sources: sources, services: services(probe) { _, _ in [] })
        await model.startSearching(concurrency: 3)
        #expect(probe.peak <= 3)
        #expect(probe.peak >= 2)
        #expect(model.queue.searched == 12)
    }

    @Test func migratesReadyItemsAndReportsFailures() async {
        let probe = Probe()
        let model = BatchMigrationModel(
            manga: [record(1, "Berserk"), record(2, "Monster"), record(3, "Pluto")],
            sources: sources,
            services: services(probe, results: { _, query in [query] }, failMigration: [2])
        )
        await model.startSearching()
        model.setSkipped(3, true)
        await model.migrateAll()
        #expect(model.phase == .finished)
        #expect(probe.migrated == [1])
        #expect(model.queue.summary == .init(migrated: 1, skipped: 1, failed: 1))
        model.retryFailed()
        #expect(model.phase == .matching)
        #expect(model.queue.ready.map(\.id) == [2])
    }
}
