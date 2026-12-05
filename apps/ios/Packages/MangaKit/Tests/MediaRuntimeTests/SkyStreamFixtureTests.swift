import CryptoKit
import Foundation
import MediaCore
import SourceRuntime
import Testing
@testable import MediaRuntime

/// The shared SkyStream-format cases (`contracts/fixtures/skystream/cases.json`): repositories read into the Yorin
/// form (CloudStream refused), `.sky` files opened, and plugins run behind the adapter through the real JavaScriptCore
/// host, against `server/routes.json` behind the app's network guard (`NuvioRouteTransport`).
struct SkyStreamFixtureTests {
    static let fixtures = NuvioFixtureTests.root.appendingPathComponent("contracts/fixtures/skystream")

    static func json(_ path: String) throws -> [String: Any] {
        let data = try Data(contentsOf: fixtures.appendingPathComponent(path))
        return try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
    }

    /// The app's fetch: the guarded transport, HTTP 200 only, at most 1 MB.
    static func fetcher(_ transport: NuvioRouteTransport) -> SkyStream.Fetch {
        { url in
            let exchange = try await transport.send(MediaHTTPRequest(url: url))
            guard exchange.status == 200 else {
                throw SkyStreamPlugin.Failure(message: "HTTP \(exchange.status) from \(url)")
            }
            guard exchange.body.count <= NuvioManifest.maxManifestBytes else {
                throw SkyStreamPlugin.Failure(message: "too large")
            }
            return exchange.body
        }
    }

    /// Every provider of the first repository, installed the way the app does it.
    static func install(_ transport: NuvioRouteTransport) async throws -> [String: NuvioProvider] {
        let cases = try json("cases.json")
        let first = try #require((cases["repositories"] as? [[String: Any]])?.first)
        let repo = try await SkyStream.loadRepository(#require(first["link"] as? String), fetch: fetcher(transport))
        var providers: [String: NuvioProvider] = [:]
        for entry in repo.manifest.providers {
            let exchange = try await transport.send(MediaHTTPRequest(url: entry.filename))
            #expect(exchange.status == 200, "\(entry.filename)")
            let script = try SkyStreamPlugin.pluginJS(exchange.body)
            providers[entry.id] = NuvioProvider(id: entry.id, entry: entry, script: script)
        }
        return providers
    }

    @Test func theAdapterMatchesTheDesktopCopy() throws {
        let desktop = NuvioFixtureTests.root.appendingPathComponent("apps/desktop/crates/yorin-nuvio/src/skystream.js")
        let bundled = try #require(SkyStreamPlugin.adapterURL)
        let left = try Data(contentsOf: bundled)
        let right = try Data(contentsOf: desktop)
        #expect(SHA256.hash(data: left) == SHA256.hash(data: right))
        #expect(left == right)
        #expect(Data(SkyStreamPlugin.adapter.utf8) == right)
    }

    @Test func composedCodeWrapsThePlugin() {
        let code = SkyStreamPlugin.compose(manifestJSON: #"{"name":"P"}"#, pluginJS: "function search() {}")
        #expect(code.hasPrefix(SkyStreamPlugin.adapter))
        #expect(code.contains(
            "\n;(function (manifest) {\nfunction search() {}\n;module.exports = __yorinSky.provider(manifest, function"
        ))
        #expect(code.hasSuffix("\n})({\"name\":\"P\"});\n"))
    }

    @Test func repositoriesReadAsTheCasesSay() async throws {
        let transport = NuvioRouteTransport(fixtures: Self.fixtures)
        for repo in try Self.json("cases.json")["repositories"] as? [[String: Any]] ?? [] {
            let link = try #require(repo["link"] as? String)
            let result: Result<SkyStream.Repository, Error>
            do {
                result = try await .success(SkyStream.loadRepository(link, fetch: Self.fetcher(transport)))
            } catch {
                result = .failure(error)
            }
            if let error = repo["error"] as? String {
                guard case let .failure(failure) = result else {
                    Issue.record("\(link): expected \(error)")
                    continue
                }
                let want: NuvioManifestError = error == "cloudstream" ? .cloudStream : .noMediaPlugins
                #expect(failure as? NuvioManifestError == want, "\(link): \(failure)")
                continue
            }
            let r: SkyStream.Repository
            switch result {
            case let .success(value): r = value
            case let .failure(failure):
                Issue.record("\(link): \(failure)")
                continue
            }
            #expect(r.url == repo["url"] as? String)
            let want = repo["expect"] as? [String: Any] ?? [:]
            #expect(r.manifest.name == want["name"] as? String, "\(link)")
            #expect(r.manifest.format == want["format"] as? String, "\(link)")
            if let description = want["description"] as? String {
                #expect(r.manifest.description == description, "\(link)")
            }
            #expect(r.manifest.providers.map(\.id) == want["providerIds"] as? [String], "\(link)")
            let form = try #require(JSONSerialization.jsonObject(with: Data(r.text.utf8)) as? [String: Any])
            let scrapers = form["scrapers"] as? [[String: Any]] ?? []
            for (id, expected) in want["providers"] as? [String: [String: Any]] ?? [:] {
                let scraper = try #require(scrapers.first { $0["id"] as? String == id }, "\(id) missing")
                Self.expectSubset(id, expected, scraper)
                // The parsed entry agrees with the stored form.
                let entry = try #require(r.manifest.providers.first { $0.id == id })
                let injected = try entry.skystreamJSON.map {
                    try JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] ?? [:]
                }
                #expect((injected as NSDictionary?) == (scraper["skystream"] as? NSDictionary), "\(id)")
                let types = scraper["supportedTypes"] as? [String] ?? []
                #expect(entry.supports(.movie) == types.contains("movie"), "\(id)")
                #expect(entry.supports(.tv) == types.contains("tv"), "\(id)")
            }
        }
    }

    @Test func skyFilesHoldThePluginSources() throws {
        let dir = Self.fixtures.appendingPathComponent("repo")
        let folders = try FileManager.default.contentsOfDirectory(
            at: dir.appendingPathComponent("plugins"),
            includingPropertiesForKeys: nil
        ).filter(\.hasDirectoryPath)
        #expect(!folders.isEmpty)
        for folder in folders {
            let manifestData = try Data(contentsOf: folder.appendingPathComponent("plugin.json"))
            let manifest = try #require(JSONSerialization.jsonObject(with: manifestData) as? [String: Any])
            let package = try #require(manifest["packageName"] as? String)
            let sky = try Data(contentsOf: dir.appendingPathComponent("dist/\(package).sky"))
            let script = try String(contentsOf: folder.appendingPathComponent("plugin.js"), encoding: .utf8)
            #expect(try SkyStreamPlugin.pluginJS(sky) == script, "\(package): run pack.py")
            let archive = try ZipArchive(data: sky)
            #expect(try archive.contents(of: "plugin.json") == manifestData, "\(package)")
        }
        #expect(throws: SkyStreamPlugin.Failure(message: "The .sky file is not a ZIP archive")) {
            try SkyStreamPlugin.pluginJS(Data("not a zip".utf8))
        }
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
            let title = try (item["title"] as? [String: Any]).map {
                try JSONDecoder().decode(SkyStreamTitle.self, from: JSONSerialization.data(withJSONObject: $0))
            }
            let started = ContinuousClock.now
            let result = await NuvioHost.run(
                provider,
                request: NuvioFixtureTests.request(item["request"] as? [String: Any] ?? [:]),
                globals: NuvioRunGlobals(title: title),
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
                Self.expectSubset("\(name): stream \(index)", want, Self.fields(got))
            }
        }
        #expect(transport.log.allSatisfy { $0.contains(".example.test/") }, "\(transport.log)")
    }

    /// A stream as the desktop serialises it (missing values left out).
    static func fields(_ s: NuvioStream) -> [String: Any] {
        var out: [String: Any] = ["url": s.url, "headers": s.headers, "sources": s.sources]
        out["subtitles"] = s.subtitles.map { sub -> [String: Any] in
            var row: [String: Any] = ["url": sub.url]
            row["lang"] = sub.lang
            row["label"] = sub.label
            return row
        }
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

    /// Only the expected fields are compared; an expected `null` must be missing. `skystream` objects are compared
    /// as subsets too.
    static func expectSubset(_ context: String, _ expected: [String: Any], _ actual: [String: Any]) {
        for (key, want) in expected {
            let got = actual[key]
            if key == "skystream", let nested = want as? [String: Any] {
                expectSubset("\(context).\(key)", nested, got as? [String: Any] ?? [:])
                continue
            }
            if want is NSNull {
                #expect(got == nil || got is NSNull, "\(context), field \(key): \(got ?? "nil")")
                continue
            }
            guard let got else {
                Issue.record("\(context), field \(key) missing")
                continue
            }
            #expect(NSArray(object: want).isEqual(NSArray(object: got)), "\(context), field \(key): \(got)")
        }
    }
}
