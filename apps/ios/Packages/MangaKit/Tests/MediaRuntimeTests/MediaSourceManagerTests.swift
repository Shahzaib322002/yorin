import Foundation
import MangaData
import Testing
import TestSupport
@testable import MediaRuntime

struct MediaRepoFormatTests {
    private let repo = URL(string: "https://repo.media.test/dist/media.json")!

    @Test func readsOurMediaIndex() throws {
        let index = try MediaRepoParser.parse(MediaFixtures.data("scripts/media.json"), repository: repo)
        #expect(index.format == .shiori)
        #expect(index.entries.map(\.scriptID) == ["testmedia"])
        let entry = try #require(index.entries.first)
        #expect(entry.scriptURL.absoluteString == "https://repo.media.test/dist/en.testmedia.js")
        #expect(entry.iconURL?.absoluteString == "https://repo.media.test/dist/icon/en.testmedia.png")
        #expect(entry.sha256 == "67713567b9d9de28f612d3dec704fbb1304d194b39b3e05a85bd11a56c290b67")
        #expect(entry.isVerified && entry.isSupported)
        #expect(entry.versionCode == 1 && entry.version == "1.0" && entry.pkg == "en.testmedia")
        #expect(entry.id == MediaSourceID.generate(repository: repo.absoluteString, scriptID: "testmedia"))
    }

    @Test func readsAZangetsuRepo() throws {
        let manifest = """
        {"name": "Zangetsu Providers", "sources": [
          {"id": "testmedia", "name": "TestMedia", "version": "1.2.2", "lang": "en", "type": "anime",
           "file": "providers/testmedia.js", "logo": "icons/testmedia.png"},
          {"id": "abs", "name": "Abs", "version": "2.0.0", "url": "https://cdn.other.test/abs.js"},
          {"id": "noscript", "name": "Broken"}
        ]}
        """
        let base = try #require(URL(string: "https://z.test/repo/index.json"))
        let index = try MediaRepoParser.parse(Data(manifest.utf8), repository: base)
        #expect(index.format == .zangetsu)
        #expect(index.name == "Zangetsu Providers")
        #expect(index.entries.count == 2)
        #expect(index.entries[0].scriptURL.absoluteString == "https://z.test/repo/providers/testmedia.js")
        #expect(index.entries[0].iconURL?.absoluteString == "https://z.test/repo/icons/testmedia.png")
        #expect(index.entries[1].scriptURL.absoluteString == "https://cdn.other.test/abs.js")
        #expect(!index.entries[0].isVerified)
        #expect(index.entries[0].sha256 == nil)
    }

    @Test func rejectsOtherJSON() {
        let mangaIndex = #"[{"name": "MangaDex", "pkg": "all.mangadex", "file": "all.mangadex.js", "sha256": "00"}]"#
        #expect(throws: MediaRuntimeError.self) { try MediaRepoParser.parse(Data(mangaIndex.utf8), repository: repo) }
        #expect(throws: MediaRuntimeError.self) { try MediaRepoParser.parse(Data(#"{"a": 1}"#.utf8), repository: repo) }
        #expect(throws: MediaRuntimeError.self) { try MediaRepoParser.parse(Data("<html>".utf8), repository: repo) }
        let noHash = #"[{"kind": "media", "id": "x", "file": "x.js"}]"#
        #expect(throws: MediaRuntimeError.self) { try MediaRepoParser.parse(Data(noHash.utf8), repository: repo) }
    }

    @Test func semanticVersions() {
        #expect(SemanticVersion("1.2.10") > SemanticVersion("1.2.9"))
        #expect(SemanticVersion("1.0.0-beta") < SemanticVersion("1.0.0"))
        #expect(SemanticVersion("1.0.0-beta.2") < SemanticVersion("1.0.0-beta.10"))
        #expect(SemanticVersion("v2") > SemanticVersion("1.9.9"))
        #expect(SemanticVersion("1.2") == SemanticVersion("1.2.0"))
    }

    @Test func sourceIDsAreStableAndPerRepository() {
        let first = MediaSourceID.generate(repository: "https://a.test/media.json", scriptID: "testmedia")
        #expect(first == MediaSourceID.generate(repository: "https://a.test/media.json", scriptID: "testmedia"))
        #expect(first != MediaSourceID.generate(repository: "https://b.test/media.json", scriptID: "testmedia"))
        #expect(first > 0)
    }

    @Test func cacheBustingAddsAToken() throws {
        let url = try MediaSourceManager.cacheBusting(
            #require(URL(string: "https://a.test/media.json?x=1")),
            token: "abc"
        )
        #expect(url.absoluteString == "https://a.test/media.json?x=1&v=abc")
    }
}

/// Manager tests: the repository is served by StubURLProtocol, sources run on the fixture transport.
struct MediaSourceManagerTests {
    private let repoHost = "repo.media.test"
    private var repo: URL {
        URL(string: "https://\(repoHost)/dist/media.json")!
    }

    private struct Context {
        let manager: MediaSourceManager
        let directory: URL
        let defaults: UserDefaults
        let secrets: InMemorySecretStore
        let database: AppDatabase
    }

    private func makeContext(directory: URL? = nil, database: AppDatabase? = nil) throws -> Context {
        StubURLProtocol.register(host: repoHost) { request in
            let path = request.url?.path ?? ""
            guard let data = try? MediaFixtures.data("scripts/\(path.split(separator: "/").last ?? "")") else {
                return .init(status: 404)
            }
            return .init(body: data)
        }
        let directory = directory ?? FileManager.default.temporaryDirectory
            .appendingPathComponent("media-manager-\(UUID().uuidString)", isDirectory: true)
        let defaults = try #require(UserDefaults(suiteName: "media-tests-\(UUID().uuidString)"))
        let secrets = InMemorySecretStore()
        let database = try database ?? AppDatabase.inMemory()
        let manager = try MediaSourceManager(
            directory: directory,
            store: database,
            settings: MediaSettingsStore(defaults: defaults, secrets: secrets),
            session: StubURLProtocol.session(),
            transport: FixtureTransport(site: "testmedia")
        )
        return Context(manager: manager, directory: directory, defaults: defaults, secrets: secrets, database: database)
    }

    @Test func addRepositoryInstallAndRun() async throws {
        let context = try makeContext()
        let index = try await context.manager.addRepository(repo)
        #expect(index.format == .shiori)
        let stored = try await context.database.mediaSourceRepos()
        #expect(stored.map(\.kind) == ["shiori"])
        let catalog = try await context.manager.catalog()
        #expect(catalog.available.count == 1 && catalog.failures.isEmpty)
        let entry = try #require(catalog.available.first { $0.entry.scriptID == "testmedia" }?.entry)
        let installed = try await context.manager.install(entry)
        #expect(installed.isVerified)
        #expect(installed.description.info.name == "Test Media")
        let folder = context.directory.appendingPathComponent(String(entry.id))
        #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent("source.js").path))
        let host = try #require(await context.manager.host(for: entry.id))
        #expect(try await host.search(query: "test show").first?.title == "Test Show 1")
        #expect(await context.manager.installedSources().count == 1)
        // A newer versionCode is an update.
        var newer = entry
        newer.versionCode = 2
        #expect(MediaSourceManager.Available(entry: newer, installed: entry).hasUpdate)
        #expect(try await context.manager.catalog().updates.isEmpty)
    }

    @Test func shaMismatchIsRejected() async throws {
        let context = try makeContext()
        let entry = try #require(try MediaRepoParser.parse(MediaFixtures.data("scripts/media.json"), repository: repo)
            .entries.first { $0.scriptID == "testmedia" })
        let wrong = try MediaFixtures.data("scripts/zangetsu-testmedia.js")
        await #expect(throws: MediaRuntimeError.self) { try await context.manager.install(script: wrong, entry: entry) }
        #expect(await context.manager.installedSources().isEmpty)
    }

    @Test func zangetsuIsTrustedOnFirstUse() async throws {
        let context = try makeContext()
        let base = try #require(URL(string: "https://z.test/index.json"))
        let manifest = #"{"sources": [{"id": "testmedia", "name": "Test Media", "version": "1.2.2", "file": "testmedia.js"}]}"#
        var entry = try #require(try MediaRepoParser.parse(Data(manifest.utf8), repository: base).entries.first)
        let original = try MediaFixtures.data("scripts/zangetsu-testmedia.js")
        let installed = try await context.manager.install(script: original, entry: entry)
        #expect(!installed.isVerified)
        #expect(installed.description.format == "zangetsu")
        let changed = Data(testSource("async function search() { return []; }\n\(noopMethods)").utf8)
        await #expect(throws: MediaRuntimeError.self) {
            try await context.manager.install(script: changed, entry: entry)
        }
        entry.version = "1.2.3"
        let updated = try await context.manager.install(script: changed, entry: entry)
        #expect(updated.entry.version == "1.2.3")
    }

    @Test func reloadsFromDiskAndFlagsTampering() async throws {
        let context = try makeContext()
        let entry = try #require(try MediaRepoParser.parse(MediaFixtures.data("scripts/media.json"), repository: repo)
            .entries.first { $0.scriptID == "testmedia" })
        try await context.manager.install(script: MediaFixtures.data("scripts/en.testmedia.js"), entry: entry)
        let again = try makeContext(directory: context.directory, database: context.database)
        await again.manager.loadInstalled()
        #expect(await again.manager.installedSources().map(\.id) == [entry.id])
        try Data("tampered".utf8).write(
            to: context.directory.appendingPathComponent(String(entry.id)).appendingPathComponent("source.js")
        )
        await again.manager.loadInstalled()
        #expect(await again.manager.installedSources().isEmpty)
        #expect(await again.manager.brokenSources().map(\.id) == [entry.id])
        try await again.manager.uninstall(entry.id)
        #expect(await again.manager.brokenSources().isEmpty)
        #expect(!FileManager.default
            .fileExists(atPath: context.directory.appendingPathComponent(String(entry.id)).path))
    }

    @Test func settingsPersistWithSecretsInTheSecretStore() async throws {
        let context = try makeContext()
        let script = testSource("""
        function getSettings() { return [{ key: "baseUrl", label: "Site", type: "text", default: "" },
          { key: "token", label: "Token", type: "secret", default: "" }]; }
        async function search() {
          var s = __settings[__SOURCE_ID] || {};
          return [{ id: "1", title: s.baseUrl + "|" + s.token, url: "u" }];
        }
        \(noopMethods)
        """)
        let entry = try MediaRepoEntry(
            repository: #require(URL(string: "https://z.test/index.json")), format: .zangetsu, scriptID: "settings",
            name: "Settings", lang: "en", types: ["anime"], pkg: nil, version: "1.0.0", versionCode: nil,
            scriptURL: #require(URL(string: "https://z.test/settings.js")), sha256: nil, iconURL: nil, nsfw: false,
            mediaApi: 1, baseUrl: nil, hasSettings: true
        )
        try await context.manager.install(script: Data(script.utf8), entry: entry)
        try await context.manager.setSetting("https://mirror.test", key: "baseUrl", for: entry.id)
        try await context.manager.setSetting("s3cret", key: "token", for: entry.id)
        let host = try #require(await context.manager.host(for: entry.id))
        #expect(try await host.search(query: "").first?.title == "https://mirror.test|s3cret")
        let plain = context.defaults.string(forKey: "media.settings.\(entry.id)") ?? ""
        #expect(plain.contains("mirror.test") && !plain.contains("s3cret"))
        #expect(context.secrets.secret(for: "\(entry.id).token") == "s3cret")
        // A fresh load reads the secret back.
        await context.manager.loadInstalled()
        let reloaded = try #require(await context.manager.host(for: entry.id))
        #expect(try await reloaded.search(query: "").first?.title == "https://mirror.test|s3cret")
        try await context.manager.uninstall(entry.id)
        #expect(context.secrets.secret(for: "\(entry.id).token") == nil)
        #expect(context.defaults.string(forKey: "media.settings.\(entry.id)") == nil)
    }

    @Test func noRepositoryIsBuiltIn() async throws {
        let context = try makeContext()
        await context.manager.loadInstalled()
        #expect(try await context.manager.repositories().isEmpty)
    }
}
