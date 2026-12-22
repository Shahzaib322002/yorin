import Foundation
import Testing
@testable import MediaCore

struct UnifiedSearchSourcesTests {
    private struct Boom: Error {}

    @Test func progressShowsArrivedResultsAndFinishesWhenAllAnswered() {
        var progress = SourceSearchProgress<Int, String>(order: [1, 2, 3])
        #expect(!progress.isDone)
        progress.record(.results(["b"]), for: 2)
        #expect(progress.items == ["b"])
        #expect(!progress.isDone)
        progress.record(.timedOut, for: 3)
        progress.record(.failed("x"), for: 1)
        #expect(progress.isDone)
        #expect(progress.items == ["b"])
        #expect(progress.skipped == [1, 3])
    }

    @Test func emptyProgressIsDone() {
        #expect(SourceSearchProgress<Int, String>(order: []).isDone)
    }

    @Test func slowSourceTimesOutWithoutBlockingOthers() async {
        var seen: [Int: String] = [:]
        let began = Date()
        await UnifiedSearch.runSources(
            [1, 2, 3],
            timeout: .milliseconds(300),
            perform: { (id: Int) async throws -> [String] in
                switch id {
                case 1: return ["fast"]
                case 2: throw Boom()
                // Ignores cancellation, like a stuck engine call.
                default: await withCheckedContinuation { (_: CheckedContinuation<Void, Never>) in }; return []
                }
            },
            onOutcome: { id, outcome in
                switch outcome {
                case let .results(items): seen[id] = "ok \(items)"
                case .failed: seen[id] = "failed"
                case .timedOut: seen[id] = "timeout"
                }
            }
        )
        #expect(seen[1] == "ok [\"fast\"]")
        #expect(seen[2] == "failed")
        #expect(seen[3] == "timeout")
        #expect(Date().timeIntervalSince(began) < 5)
    }
}

struct CatalogSectionTests {
    @Test func animeOnlyExtensionFilesUnderAnime() {
        #expect(UnifiedSearch.section(forCatalogType: "series", extensionTypes: ["Anime", "OVA"]) == .anime)
        #expect(UnifiedSearch.section(forCatalogType: "movie", extensionTypes: ["AnimeMovie"]) == .anime)
    }

    @Test func mixedOrUnknownExtensionFollowsTheCatalogType() {
        #expect(UnifiedSearch.section(forCatalogType: "movie", extensionTypes: ["Movie", "Anime"]) == .movies)
        #expect(UnifiedSearch.section(forCatalogType: "series", extensionTypes: ["TvSeries"]) == .shows)
        #expect(UnifiedSearch.section(forCatalogType: "series", extensionTypes: nil) == .shows)
        #expect(UnifiedSearch.section(forCatalogType: "series", extensionTypes: []) == .shows)
        #expect(UnifiedSearch.section(forCatalogType: "other", extensionTypes: ["Anime"]) == nil)
    }

    @Test func neverReturningCatalogDoesNotBlockTheOthers() async {
        var arrived: [Int] = []
        let began = Date()
        await UnifiedSearch.runSources(
            [0, 1, 2],
            timeout: .milliseconds(300),
            perform: { (index: Int) async throws -> [Int] in
                if index == 1 {
                    await withCheckedContinuation { (_: CheckedContinuation<Void, Never>) in }
                }
                if index == 2 {
                    try await Task.sleep(for: .milliseconds(50))
                }
                return [index]
            },
            onOutcome: { index, outcome in
                if case .results = outcome {
                    arrived.append(index)
                }
            }
        )
        // The fast ones are reported first, in arrival order; the stuck one is skipped at the timeout.
        #expect(arrived == [0, 2])
        #expect(Date().timeIntervalSince(began) < 5)
    }
}
