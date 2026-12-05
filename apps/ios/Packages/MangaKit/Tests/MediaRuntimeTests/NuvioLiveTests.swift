import Foundation
import MediaCore
import Testing
@testable import MediaRuntime

/// Real plugin repositories over the network, through the app's transport and host: the providers must load (the
/// prelude, crypto-js and the provider all evaluate) and answer. Off by default; run with
/// `YORIN_NETWORK_TESTS=1 swift test --filter NuvioLiveTests`.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["YORIN_NETWORK_TESTS"] == "1"))
struct NuvioLiveTests {
    static let manifest = "https://raw.githubusercontent.com/yoruix/nuvio-providers/refs/heads/main/manifest.json"

    static func install(_ link: String, only: Set<String>) async throws -> [NuvioProvider] {
        let transport = URLSessionMediaTransport()
        let manifestURL = try NuvioManifest.manifestURL(link)
        let manifest = try await NuvioManifest.parse(transport.send(MediaHTTPRequest(url: manifestURL)).body)
        var providers: [NuvioProvider] = []
        for entry in manifest.providers where only.contains(entry.id) {
            guard let url = NuvioManifest.providerURL(manifestURL: manifestURL, filename: entry.filename) else { continue }
            let code = try await transport.send(MediaHTTPRequest(url: url)).body
            // The app's key: `<manifest URL>#<id>`.
            providers.append(NuvioProvider(
                id: "\(manifestURL)#\(entry.id)",
                entry: entry,
                script: String(decoding: code, as: UTF8.self)
            ))
        }
        return providers
    }

    @Test func theOwnersNuvioProvidersLoadAndAnswer() async throws {
        let providers = try await Self.install(Self.manifest, only: ["vixsrc", "showbox", "vidlink", "4khdhub"])
        #expect(providers.count == 4)
        // Fight Club (550).
        let request = NuvioStreamRequest(tmdbID: "550", mediaType: .movie, season: nil, episode: nil)
        let outcomes = await NuvioHost.runAll(
            providers.map { ($0, NuvioRunGlobals()) },
            request: request,
            transport: URLSessionMediaTransport()
        )
        var answered = 0
        for outcome in outcomes {
            switch outcome.result {
            case let .success(streams):
                print("[live] \(outcome.providerID): \(streams.count) streams")
                answered += 1
            case let .failure(error):
                print("[live] \(outcome.providerID): \(error.localizedDescription)")
                // Whatever a site does, the host itself must load: never a load error.
                if case .load = error { Issue.record("\(outcome.providerID): \(error.localizedDescription)") }
            }
        }
        #expect(answered > 0)
    }

    /// A GitHub repository page and a bundle (`mega_repo.json`) both resolve to SkyStream repositories, and their
    /// plugins load behind the adapter and answer a search.
    @Test func theOwnersSkyStreamLinksResolveAndRun() async throws {
        let transport = URLSessionMediaTransport()
        let fetch: SkyStream.Fetch = { url in
            let exchange = try await transport.send(MediaHTTPRequest(url: url))
            guard (200 ..< 300).contains(exchange.status) else { throw URLError(.fileDoesNotExist) }
            return exchange.body
        }
        let page = try await SkyStream.loadRepositories("https://github.com/arranoust/MiraiExt-SkyStream", fetch: fetch)
        let mirai = try #require(try page.first?.result.get())
        print("[live] page → \(mirai.url): \(mirai.manifest.providers.count) plugins")
        #expect(!mirai.manifest.providers.isEmpty)
        let bundle = try await SkyStream.loadRepositories(
            "https://raw.githubusercontent.com/akashdh11/sky-universe/refs/heads/main/mega_repo.json",
            fetch: fetch
        )
        for (link, result) in bundle {
            print("[live] bundle → \(link): " + ((try? result.get()).map { "\($0.manifest.providers.count) plugins" }
                ?? "failed"))
        }
        #expect(bundle.count >= 2)
        #expect(bundle.contains { (try? $0.result.get()) != nil })

        var providers: [(NuvioProvider, NuvioRunGlobals)] = []
        let title = SkyStreamTitle(title: "Frieren", originalTitle: nil, year: 2023, tmdbId: "209867", imdbId: nil)
        for entry in mirai.manifest.providers.prefix(3) {
            guard let url = NuvioManifest.providerURL(manifestURL: mirai.url, filename: entry.filename) else { continue }
            let sky = try await fetch(url)
            providers.append((
                NuvioProvider(id: "\(mirai.url)#\(entry.id)", entry: entry, script: try SkyStreamPlugin.pluginJS(sky)),
                NuvioRunGlobals(title: title)
            ))
        }
        let outcomes = await NuvioHost.runAll(
            providers,
            request: NuvioStreamRequest(tmdbID: "209867", mediaType: .tv, season: 1, episode: 1),
            transport: transport
        )
        for outcome in outcomes {
            switch outcome.result {
            case let .success(streams): print("[live] \(outcome.providerID): \(streams.count) streams")
            case let .failure(error):
                print("[live] \(outcome.providerID): \(error.localizedDescription)")
                if case .load = error { Issue.record("\(outcome.providerID): \(error.localizedDescription)") }
            }
        }
        #expect(!outcomes.isEmpty)
    }
}
