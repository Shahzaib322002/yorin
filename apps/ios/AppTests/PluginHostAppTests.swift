import Foundation
import MediaCore
import MediaRuntime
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
            StreamProviderJob(id: "fast", name: "Fast") { self.result("https://a.test/1.m3u8", name: "Fast") },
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
            return self.result("https://a.test/\(calls.value).m3u8", name: "One")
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
                if calls.value == 2 { throw URLError(.timedOut) }
                return self.result("https://a.test/x.m3u8", name: "X")
            },
        ])
        await failing.finished()
        #expect(failing.failures.count == 1)
        failing.retry("x")
        await failing.finished()
        #expect(failing.result.streams.count == 1)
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
