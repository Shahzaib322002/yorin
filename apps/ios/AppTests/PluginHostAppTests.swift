import Foundation
import MediaCore
import MediaRuntime
import SourceRuntime
import Testing
@testable import Tachiyomi

/// The plugin host as the app ships it: its scripts come from the app's resource bundle, and a provider runs.
struct PluginHostAppTests {
    /// Answers every request with an empty 404.
    struct NoNetwork: MediaHTTPTransport {
        func send(_ request: MediaHTTPRequest) async throws -> MediaHTTPExchange {
            MediaHTTPExchange(status: 404, url: request.url)
        }
    }

    @Test func theAppShipsThePluginScripts() {
        #expect(NuvioHost.prelude.contains("__nuvio"))
        #expect(NuvioHost.cryptoJS.count > 100_000)
        #expect(SkyStreamPlugin.adapter.contains("__yorinSky"))
    }

    @Test func aProviderRunsInTheApp() async throws {
        let provider = NuvioProvider(
            id: "https://repo.example.test/manifest.json#one",
            name: "One",
            code: """
            module.exports.getStreams = async function (id, type) {
              const $ = cheerio.load('<p><a href="https://cdn.example.test/' + id + '.m3u8">x</a></p>');
              return [{ name: 'One', title: CryptoJS.MD5('a').toString(), url: $('a').attr('href') }];
            };
            """
        )
        let request = NuvioStreamRequest(tmdbID: "550", mediaType: .movie, season: nil, episode: nil)
        let streams = try await NuvioHost.run(provider, request: request, transport: NoNetwork()).get()
        #expect(streams.map(\.url) == ["https://cdn.example.test/550.m3u8"])
        #expect(streams.first?.title == "0cc175b9c0f1b6a831c399e269772661")
    }
}

@MainActor
private final class Counter {
    var value = 0
}

@MainActor
struct StreamLookupTests {
    private func result(_ url: String, name: String) -> StremioStreamResult {
        StremioStreams.map([StremioStream(url: url, name: name)], addonName: name)
    }

    @Test func answersArriveOneByOneAndASlowProviderTimesOut() async {
        StreamLookup.forgetAnswers()
        let lookup = StreamLookup(key: "t1", jobs: [
            StreamProviderJob(id: "fast", name: "Fast") { result("https://a.test/1.m3u8", name: "Fast") },
            StreamProviderJob(id: "slow", name: "Slow") {
                try await Task.sleep(for: .seconds(30))
                return StremioStreamResult()
            },
            StreamProviderJob(id: "broken", name: "Broken") { throw URLError(.badServerResponse) },
        ], timeout: .milliseconds(300))
        #expect(lookup.pending == ["Fast", "Slow", "Broken"])
        await lookup.firstPlayable(grace: .zero)
        #expect(lookup.result.streams.map(\.url) == ["https://a.test/1.m3u8"])
        await lookup.finished()
        #expect(lookup.rows.map(\.state) == [
            .answered(result("https://a.test/1.m3u8", name: "Fast")),
            .timedOut,
            .failed(URLError(.badServerResponse).localizedDescription),
        ])
        #expect(lookup.pendingLine == nil)
    }

    @Test func rememberedAnswersAreInstantAndRetryAsksAgain() async {
        StreamLookup.forgetAnswers()
        let calls = Counter()
        let job = StreamProviderJob(id: "one", name: "One") {
            calls.value += 1
            return result("https://a.test/\(calls.value).m3u8", name: "One")
        }
        let first = StreamLookup(key: "t2", jobs: [job])
        await first.finished()
        let second = StreamLookup(key: "t2", jobs: [job])
        second.start()
        #expect(second.isFinished)
        #expect(calls.value == 1)
        let failing = StreamLookup(key: "t3", jobs: [
            StreamProviderJob(id: "x", name: "X") {
                calls.value += 1
                if calls.value == 2 {
                    throw URLError(.timedOut)
                }
                return result("https://a.test/x.m3u8", name: "X")
            },
        ])
        await failing.finished()
        #expect(failing.failures.count == 1)
        failing.retry("x")
        await failing.finished()
        #expect(failing.result.streams.count == 1)
    }

    @Test func aJobCanCarryItsOwnLongerTimeout() async {
        StreamLookup.forgetAnswers()
        let lookup = StreamLookup(key: "t4", jobs: [
            StreamProviderJob(id: "plain", name: "Plain") {
                try await Task.sleep(for: .milliseconds(600))
                return result("https://a.test/p.m3u8", name: "Plain")
            },
            StreamProviderJob(id: "engine", name: "Engine", timeout: .seconds(5)) {
                try await Task.sleep(for: .milliseconds(600))
                return result("https://a.test/e.m3u8", name: "Engine")
            },
        ], timeout: .milliseconds(200))
        await lookup.finished()
        #expect(lookup.rows.map(\.state) == [
            .timedOut,
            .answered(result("https://a.test/e.m3u8", name: "Engine")),
        ])
    }

    @Test func aPartialAnswerIsNotRemembered() async {
        StreamLookup.forgetAnswers()
        let calls = Counter()
        let job = StreamProviderJob(id: "engine", name: "Engine") {
            calls.value += 1
            var answer = result("https://a.test/\(calls.value).m3u8", name: "Engine")
            answer.isPartial = calls.value == 1
            return answer
        }
        let first = StreamLookup(key: "t5", jobs: [job])
        await first.finished()
        #expect(first.hasPartialAnswer)
        #expect(first.result.streams.count == 1)
        let second = StreamLookup(key: "t5", jobs: [job])
        await second.finished()
        #expect(calls.value == 2)
        #expect(!second.hasPartialAnswer)
        let third = StreamLookup(key: "t5", jobs: [job])
        third.start()
        #expect(third.isFinished)
        #expect(calls.value == 2)
    }

    @Test func aProviderWithNothingToAskWithIsLeftOutNotFailed() async {
        StreamLookup.forgetAnswers()
        let lookup = StreamLookup(key: "t6", jobs: [
            StreamProviderJob(id: "ok", name: "Ok") { result("https://a.test/o.m3u8", name: "Ok") },
            StreamProviderJob(id: "plugin", name: "Plugin", isPlugin: true) {
                throw StreamProviderSkipped(reason: "This title has no TMDB or IMDb id")
            },
        ])
        await lookup.finished()
        #expect(lookup.rows.map(\.id) == ["ok"])
        #expect(lookup.failures.isEmpty)
        #expect(lookup.result.streams.count == 1)
    }

    @Test func theOriginLaneIsFirstWhileSearchingAndWhenDone() async {
        StreamLookup.forgetAnswers()
        let lookup = StreamLookup(key: "t7", jobs: [
            StreamProviderJob(id: "a", name: "A") { result("https://a.test/a.m3u8", name: "A") },
            StreamProviderJob(id: "b", name: "B") { result("https://a.test/b.m3u8", name: "B") },
            StreamProviderJob(id: "origin", name: "Origin") {
                try await Task.sleep(for: .milliseconds(300))
                return result("https://a.test/o.m3u8", name: "Origin")
            },
        ])
        lookup.originID = "origin"
        lookup.start()
        #expect(lookup.orderedRows.map(\.id) == ["origin", "a", "b"])
        await lookup.firstPlayable(grace: .zero)
        #expect(lookup.orderedRows.first?.state == .searching)
        await lookup.finished()
        #expect(lookup.orderedRows.map(\.id) == ["origin", "a", "b"])
        // Best match keeps the provider order.
        #expect(lookup.result.streams.first?.url == "https://a.test/a.m3u8")
        let groups = ["A", "B", "Origin"].map { StremioAddonGroup(name: $0, picks: []) }
        #expect(StreamLookup.pinned(groups, id: "Origin", key: \.name).map(\.name) == ["Origin", "A", "B"])
        #expect(StreamLookup.pinned(groups, id: nil, key: \.name).map(\.name) == ["A", "B", "Origin"])
        #expect(StreamLookup.pinned(groups, id: "Gone", key: \.name).map(\.name) == ["A", "B", "Origin"])
    }
}

@MainActor
struct EngineStartWaitTests {
    /// An engine that refuses connections until `readyAfter` polls have passed.
    @MainActor private final class FakeEngine {
        var polls = 0
        var state: YorinServerNoAnswer.Engine = .starting
        let readyAfter: Int
        init(readyAfter: Int) {
            self.readyAfter = readyAfter
        }

        func ask() async throws -> String {
            if polls >= readyAfter {
                return "ready"
            }
            throw URLError(.cannotConnectToHost)
        }

        func report() -> YorinServerNoAnswer.Engine {
            polls += 1
            return state
        }
    }

    @Test func aStartingEngineIsWaitedForAndAskedAgain() async throws {
        let engine = FakeEngine(readyAfter: 3)
        let answer = try await EngineStartWait.run(
            engine: { engine.report() },
            poll: .milliseconds(5),
            operation: engine.ask
        )
        #expect(answer == "ready")
        #expect(engine.polls == 3)
    }

    @Test func aStoppedOrOffEngineFailsAtOnce() async {
        for state in [YorinServerNoAnswer.Engine.off, .engineFailed("x"), .runtimeFailed("y")] {
            let engine = FakeEngine(readyAfter: 3)
            engine.state = state
            await #expect(throws: URLError.self) {
                try await EngineStartWait.run(
                    engine: { engine.report() },
                    poll: .milliseconds(5),
                    operation: engine.ask
                )
            }
            #expect(engine.polls == 1)
        }
    }

    @Test func aRunningRuntimeThatStaysSilentGivesUpAfterAFewTries() async {
        let engine = FakeEngine(readyAfter: 100)
        engine.state = .running
        await #expect(throws: URLError.self) {
            try await EngineStartWait.run(engine: { engine.report() }, poll: .milliseconds(1), operation: { try await engine.ask() })
        }
        #expect(engine.polls == EngineStartWait.runningRetries + 1)
    }

    @Test func otherErrorsAreNotRetried() async {
        var calls = 0
        await #expect(throws: URLError.self) {
            try await EngineStartWait.run(engine: { .starting }, poll: .milliseconds(1)) {
                calls += 1
                throw URLError(.badServerResponse)
            }
        }
        #expect(calls == 1)
    }

    @Test func theLaneTimeoutStopsTheWaitWhileItShowsAsSearching() async {
        StreamLookup.forgetAnswers()
        let engine = FakeEngine(readyAfter: 1000)
        let lookup = StreamLookup(key: "t8", jobs: [
            StreamProviderJob(id: "e", name: "E", timeout: .milliseconds(150)) {
                try await EngineStartWait.run(
                    engine: { engine.report() },
                    poll: .milliseconds(10),
                    operation: engine.ask
                )
                return StremioStreamResult()
            },
        ])
        lookup.start()
        try? await Task.sleep(for: .milliseconds(60))
        #expect(lookup.rows.first?.state == .searching)
        await lookup.finished()
        #expect(lookup.rows.first?.state == .timedOut)
    }
}

/// The owner's real repository through the app's own plugin store and host (network). Off by default; run with
/// `TEST_RUNNER_YORIN_NETWORK_TESTS=1 xcodebuild test … -only-testing:TachiyomiTests/PluginLiveAppTests`.
@MainActor
@Suite(.enabled(if: ProcessInfo.processInfo.environment["YORIN_NETWORK_TESTS"] == "1"))
struct PluginLiveAppTests {
    @Test func theOwnersNuvioRepositoryAnswersInTheApp() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let plugins = NuvioPlugins(directory: directory)
        let preview = try await plugins.preview(
            "https://raw.githubusercontent.com/yoruix/nuvio-providers/refs/heads/main/manifest.json"
        )
        await plugins.add(url: preview.url, manifest: preview.manifest, text: preview.text)
        let request = NuvioStreamRequest(tmdbID: "550", mediaType: .movie, season: nil, episode: nil)
        var streams = 0
        for answer in await plugins.answers(request) {
            switch answer.result {
            case let .success(list):
                streams += list.count
                print("[live-app] \(answer.name): \(list.count) streams")
            case let .failure(error):
                print("[live-app] \(answer.name): \(error.localizedDescription)")
                if case .load = error {
                    Issue.record("\(answer.name): \(error.localizedDescription)")
                }
            }
        }
        #expect(streams > 0)
    }
}
