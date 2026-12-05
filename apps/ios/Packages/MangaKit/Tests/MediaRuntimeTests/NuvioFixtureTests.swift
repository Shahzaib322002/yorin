import CryptoKit
import Foundation
import MediaCore
import Testing
@testable import MediaRuntime

/// The shared Nuvio-format cases (`contracts/fixtures/nuvio/cases.json`) through the real JavaScriptCore host. The
/// transport applies the app's network guard first (no loopback, private addresses or other schemes), then answers
/// `server/routes.json`, as the desktop's test server does.
struct NuvioFixtureTests {
    static let root: URL = {
        var url = URL(fileURLWithPath: #filePath)
        // NuvioFixtureTests.swift, MediaRuntimeTests, Tests, MangaKit, Packages, ios, apps.
        for _ in 0 ..< 7 {
            url.deleteLastPathComponent()
        }
        return url
    }()

    static let fixtures = root.appendingPathComponent("contracts/fixtures/nuvio")

    static func json(_ path: String) throws -> [String: Any] {
        let data = try Data(contentsOf: fixtures.appendingPathComponent(path))
        return try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
    }

    /// Downloads the repository through the transport, as the app does.
    static func install(_ transport: NuvioRouteTransport) async throws -> [String: NuvioProvider] {
        let cases = try json("cases.json")
        let manifestURL = try NuvioManifest.manifestURL(#require(cases["repoLink"] as? String))
        let manifest = try await NuvioManifest.parse(transport.get(manifestURL))
        var providers: [String: NuvioProvider] = [:]
        for entry in manifest.providers {
            guard let url = NuvioManifest.providerURL(manifestURL: manifestURL, filename: entry.filename)
            else { continue }
            let code = try await transport.get(url)
            guard !code.isEmpty else { continue }
            providers[entry.id] = NuvioProvider(
                id: entry.id,
                name: entry.name,
                code: String(decoding: code, as: UTF8.self),
                wantsSeries: entry.wantsSeries
            )
        }
        return providers
    }

    static func request(_ v: [String: Any]) -> NuvioStreamRequest {
        NuvioStreamRequest(
            tmdbID: v["tmdbId"] as? String ?? "",
            mediaType: NuvioMediaType.parse(v["mediaType"] as? String ?? "") ?? .movie,
            season: (v["season"] as? NSNumber)?.intValue,
            episode: (v["episode"] as? NSNumber)?.intValue
        )
    }

    /// A stream as the desktop serialises it, to compare with the expected fields.
    static func fields(_ s: NuvioStream) -> [String: Any] {
        var out: [String: Any] = [
            "url": s.url, "headers": s.headers, "sources": s.sources,
            "subtitles": s.subtitles.map { ["url": $0.url, "lang": $0.lang as Any] },
        ]
        out["name"] = s.name
        out["title"] = s.title
        out["quality"] = s.quality
        out["size"] = s.size
        out["infoHash"] = s.infoHash
        out["fileIdx"] = s.fileIdx
        out["filename"] = s.filename
        out["language"] = s.language
        out["seeders"] = s.seeders
        return out
    }

    @Test func theBundledFilesMatchTheDesktopCopies() throws {
        let crate = Self.root.appendingPathComponent("apps/desktop/crates/yorin-nuvio/src")
        let prelude = try String(contentsOf: crate.appendingPathComponent("prelude.js"), encoding: .utf8)
        #expect(NuvioHost.prelude == prelude)
        let hash = SHA256.hash(data: Data(NuvioHost.cryptoJS.utf8)).map { String(format: "%02x", $0) }.joined()
        #expect(hash == NuvioHost.cryptoJSSHA256)
        #expect(NuvioHost.canInterrupt)
    }

    @Test func everyCasePasses() async throws {
        let transport = NuvioRouteTransport(fixtures: Self.fixtures)
        let providers = try await Self.install(transport)
        let cases = try Self.json("cases.json")
        var limits = NuvioLimits()
        limits.providerTimeout = .milliseconds((cases["providerTimeoutMs"] as? NSNumber)?.intValue ?? 1500)
        for item in cases["cases"] as? [[String: Any]] ?? [] {
            let name = item["name"] as? String ?? "?"
            let provider = try #require(providers[item["provider"] as? String ?? ""], "\(name)")
            let globals = item["globals"] as? [String: Any] ?? [:]
            let started = ContinuousClock.now
            let result = await NuvioHost.run(
                provider,
                request: Self.request(item["request"] as? [String: Any] ?? [:]),
                globals: NuvioRunGlobals(tmdbAPIKey: globals["TMDB_API_KEY"] as? String),
                transport: transport,
                limits: limits
            )
            if let error = item["error"] as? [String: Any] {
                guard case let .failure(failure) = result else {
                    Issue.record("\(name): expected an error, got \(result)")
                    continue
                }
                switch error["kind"] as? String {
                case "timeout":
                    guard case .timeout = failure else {
                        Issue.record("\(name): \(failure)")
                        continue
                    }
                    #expect(ContinuousClock.now - started < limits.providerTimeout + .seconds(1), "\(name): late")
                case "script":
                    guard case let .script(message) = failure else {
                        Issue.record("\(name): \(failure)")
                        continue
                    }
                    #expect(message.contains(error["contains"] as? String ?? "?"), "\(name): \(message)")
                default:
                    Issue.record("unknown error kind in \(name)")
                }
                continue
            }
            guard case let .success(streams) = result else {
                Issue.record("\(name): \(result)")
                continue
            }
            let expected = item["streams"] as? [[String: Any]] ?? []
            #expect(streams.count == expected.count, "\(name): \(streams)")
            for (index, (want, got)) in zip(expected, streams).enumerated() {
                let actual = Self.fields(got)
                for (key, value) in want {
                    let left = value is NSNull ? nil : value
                    let right = actual[key]
                    #expect(Self.same(left, right), "\(name): stream \(index), field \(key): \(right ?? "nil")")
                }
            }
        }
        // Nothing reached the network but example.test hosts (the probes were refused before any request).
        #expect(transport.log.allSatisfy { $0.contains(".example.test/") }, "\(transport.log)")
    }

    @Test func providersRunInParallelAndFailuresStayOnTheirRows() async throws {
        let transport = NuvioRouteTransport(fixtures: Self.fixtures)
        let providers = try await Self.install(transport)
        var limits = NuvioLimits()
        limits.providerTimeout = .milliseconds(1500)
        limits.overallTimeout = .milliseconds(2500)
        let ids = ["example-json", "example-slow", "example-loop", "example-throws", "example-torrent", "example-junk"]
        let list = try ids.map { try (#require(providers[$0]), NuvioRunGlobals(tmdbAPIKey: "fixture-key")) }
        let started = ContinuousClock.now
        let outcomes = await NuvioHost.runAll(list, request: .movie("1001"), transport: transport, limits: limits)
        #expect(ContinuousClock.now - started < .seconds(4))
        #expect(outcomes.map(\.providerID) == ids)
        #expect((try? outcomes[0].result.get().count) == 2)
        #expect((try? outcomes[4].result.get().count) == 2)
        #expect((try? outcomes[5].result.get().count) == 1)
        for index in [1, 2] {
            guard case .failure(.timeout) = outcomes[index].result else {
                Issue.record("\(ids[index]): \(outcomes[index].result)")
                continue
            }
        }
        guard case .failure(.script) = outcomes[3].result else {
            Issue.record("example-throws: \(outcomes[3].result)")
            return
        }
    }

    @Test func badScriptsNeverTakeTheHostDown() async {
        let transport = NuvioRouteTransport(fixtures: Self.fixtures)
        func run(_ code: String) async -> Result<[NuvioStream], NuvioRunError> {
            await NuvioHost.run(
                NuvioProvider(id: "inline", name: "Inline", code: code),
                request: .movie("1"),
                transport: transport
            )
        }
        guard case .failure(.script) = await run("this is not javascript") else {
            Issue.record("syntax error")
            return
        }
        guard case .failure(.script) = await run("module.exports = {};") else {
            Issue.record("no getStreams")
            return
        }
        guard case .failure(.script) = await run("module.exports.getStreams = () => 42;") else {
            Issue.record("non-array")
            return
        }
        let null = await run("module.exports.getStreams = async () => null;")
        #expect((try? null.get())?.isEmpty == true)
        let global = await run("function getStreams() { return [{ url: 'https://cdn.example.test/g.mp4' }]; }")
        #expect((try? global.get())?.first?.url == "https://cdn.example.test/g.mp4")
    }

    private static func same(_ left: Any?, _ right: Any?) -> Bool {
        switch (left, right) {
        case (nil, nil): true
        case let (l as String, r as String): l == r
        case let (l as NSNumber, r as Int): l.intValue == r
        case let (l as [String: Any], r as [String: String]): (l as? [String: String]) == r
        case let (l as [Any], r as [String]): (l as? [String]) == r
        default: false
        }
    }
}

/// The routes of `server/routes.json` behind the app's network guard (`*.example.test` resolves to a public
/// address). Routes match on method and full URL; a missing required header answers 403; anything else 404.
final class NuvioRouteTransport: MediaHTTPTransport, @unchecked Sendable {
    private struct Route {
        let method: String
        let url: String
        let require: [String: String]
        let contentType: String
        let body: Data
    }

    private let routes: [Route]
    private let networkGuard = MediaNetworkGuard { _ in ["93.184.216.34"] }
    private let lock = NSLock()
    private var requests: [String] = []

    var log: [String] {
        lock.withLock { requests }
    }

    init(fixtures: URL) {
        let server = fixtures.appendingPathComponent("server")
        let data = (try? Data(contentsOf: server.appendingPathComponent("routes.json"))) ?? Data()
        let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        routes = (root["routes"] as? [[String: Any]] ?? []).map { route in
            Route(
                method: route["method"] as? String ?? "GET",
                url: route["url"] as? String ?? "",
                require: (route["requireHeaders"] as? [String: String] ?? [:])
                    .reduce(into: [:]) { $0[$1.key.lowercased()] = $1.value },
                contentType: route["contentType"] as? String ?? "text/plain",
                body: (try? Data(contentsOf: server.appendingPathComponent(route["file"] as? String ?? ""))) ?? Data()
            )
        }
    }

    func send(_ request: MediaHTTPRequest) async throws -> MediaHTTPExchange {
        guard let url = URL(string: request.url) else { throw URLError(.badURL) }
        try await networkGuard.check(url)
        lock.withLock { requests.append(request.url) }
        guard let route = routes.first(where: { $0.method == request.method && $0.url == request.url }) else {
            return MediaHTTPExchange(status: 404, url: request.url)
        }
        let headers = request.headers.reduce(into: [String: String]()) { $0[$1.key.lowercased()] = $1.value }
        guard route.require.allSatisfy({ headers[$0.key] == $0.value }) else {
            return MediaHTTPExchange(status: 403, url: request.url)
        }
        return MediaHTTPExchange(
            status: 200,
            url: request.url,
            headers: ["content-type": route.contentType],
            body: route.body
        )
    }

    func get(_ url: String) async throws -> Data {
        let exchange = try await send(MediaHTTPRequest(url: url))
        return exchange.status == 200 ? exchange.body : Data()
    }
}
