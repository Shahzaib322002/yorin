import Foundation
import MediaCore
import Testing
@testable import MediaRuntime

/// One `media` case of a tests.json, run against a script.
struct MediaCaseRun: CustomTestStringConvertible, Sendable {
    let site: String
    let script: String
    let scriptID: String
    let name: String
    var rewrite: [String: String] = [:]

    var testDescription: String {
        "\(script): \(name)"
    }

    static func all(site: String, script: String, scriptID: String, rewrite: [String: String] = [:]) -> [MediaCaseRun] {
        let cases = (try? MediaFixtures.tests(site)["media"]?.array) ?? []
        return cases.compactMap { $0["name"]?.string }.map {
            MediaCaseRun(site: site, script: script, scriptID: scriptID, name: $0, rewrite: rewrite)
        }
    }
}

/// The synthetic test source's media cases (`Fixtures/testmedia`, against `*.media.example.test`, no real site),
/// through JavaScriptCore with the bundled prelude: once as an SDK bundle, once as a Zangetsu-format script.
struct MediaFixtureCaseTests {
    static let builtCases = MediaCaseRun.all(site: "testmedia", script: "en.testmedia.js", scriptID: "testmedia")

    /// The same source as plain Zangetsu globals, still requesting the site's old domain.
    static let zangetsuCases = MediaCaseRun.all(
        site: "testmedia",
        script: "zangetsu-testmedia.js",
        scriptID: "testmedia",
        rewrite: ["https://old.media.example.test": "https://media.example.test"]
    )

    @Test(arguments: builtCases)
    func builtScriptCase(_ run: MediaCaseRun) async throws {
        try await Self.run(run)
    }

    @Test(arguments: zangetsuCases)
    func zangetsuScriptCase(_ run: MediaCaseRun) async throws {
        try await Self.run(run)
    }

    @Test func casesWereFound() {
        #expect(Self.builtCases.count == 6)
        #expect(Self.zangetsuCases.count == 6)
    }

    static func run(_ run: MediaCaseRun) async throws {
        let testCase = try MediaFixtures.mediaCase(run.site, run.name)
        let transport = try FixtureTransport(site: run.site, rewrite: run.rewrite)
        let host = try await MediaSourceHost(
            script: MediaFixtures.text("scripts/\(run.script)"),
            scriptID: run.scriptID,
            settings: testCase["settings"]?.object ?? [:],
            transport: transport
        )
        let call = try #require(testCase["call"]?.string)
        let expect = testCase["expect"]?.object ?? [:]
        let arguments = MediaExpectations.arguments(call, testCase["args"]?.array ?? [])
        do {
            let result = try await host.invoke(call, arguments)
            #expect(expect["error"] == nil, "expected an error, got a result")
            let failures = MediaExpectations.check(call: call, result: result, expect: expect)
            #expect(failures.isEmpty, "\(failures); unmatched: \(transport.unmatched)")
        } catch let error as SourceError {
            let pattern = try #require(expect["error"]?.string, "\(call) failed: \(error.message)")
            #expect(error.message.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil)
        }
        #expect(transport.segments.isEmpty)
    }
}

/// The typed Swift API over the same fixtures: what the UI calls.
struct MediaSourceHostAPITests {
    private func testMedia(script: String = "en.testmedia.js") throws -> (MediaSourceHost, FixtureTransport) {
        let transport = try FixtureTransport(
            site: "testmedia",
            rewrite: ["https://old.media.example.test": "https://media.example.test"]
        )
        let host = try MediaSourceHost(
            script: MediaFixtures.text("scripts/\(script)"),
            scriptID: "testmedia",
            transport: transport
        )
        return (host, transport)
    }

    @Test func describesTheSource() throws {
        let (host, _) = try testMedia()
        #expect(host.description.format == "sdk")
        #expect(host.description.info.name == "Test Media")
        #expect(host.description.methods.contains("getVideoSources"))
        #expect(host.description.settings.contains { $0.key == "baseUrl" })
        let (zangetsu, _) = try testMedia(script: "zangetsu-testmedia.js")
        #expect(zangetsu.description.format == "zangetsu")
    }

    @Test func searchDetailEpisodes() async throws {
        let (host, transport) = try testMedia()
        let items = try await host.search(query: "test show")
        #expect(items.map(\.title) == ["Test Show 1", "Test Show 2"])
        let detail = try await host.getDetail(url: "test-show-1")
        #expect(detail.malId == 12345)
        #expect(detail.episodes.count == 3)
        #expect(detail.episodes.first?.url == "testmedia://sub/101/1")
        let episodes = try await host.getEpisodes(url: "test-show-1")
        #expect(episodes.map(\.number) == [1, 2, 3])
        // Requests leave with the source's id and a bounded timeout.
        #expect(transport.requests.allSatisfy { $0.sourceId == "testmedia" })
        #expect(transport.requests.allSatisfy { $0.timeoutMs > 0 && $0.timeoutMs <= 60000 })
    }

    @Test func videoSourcesMapToMediaStreams() async throws {
        let (host, _) = try testMedia()
        let streams = try await host.getVideoSources(episodeUrl: "testmedia://sub/101/1")
        #expect(streams.map(\.quality) == ["auto", "1080p", "720p", "720p"])
        let first = try #require(streams.first)
        #expect(first.container == .hls)
        #expect(first.kind == .sub)
        #expect(first.headers["Referer"] == "https://media.example.test/")
        #expect(first.subtitles.contains { $0.lang == "en" && $0.format == "vtt" })
        // The last one's name went through the native AES bridge (NIST SP 800-38A F.2.1).
        #expect(streams.last?.container == .mp4)
        #expect(streams.last?.url.contains("6bc1bee22e409f96e93d7e117393172a") == true)
    }

    @Test func aBadEpisodeIsASourceError() async throws {
        let (host, _) = try testMedia()
        await #expect {
            _ = try await host.getVideoSources(episodeUrl: "testmedia://sub/abc/1")
        } throws: { error in
            guard let error = error as? SourceError else { return false }
            return error.method == "getVideoSources" && error.message.contains("no episode id")
        }
    }
}
