import CryptoKit
import Foundation
import MangaCore
import SourceRuntime
import Testing
import TestSupport
@testable import ExtensionRuntime

/// A placeholder repository address; nothing is fetched from it.
private let testRepository = URL(string: "https://example.com/index.json")!

struct ExtensionManagerTests {
    /// The smallest valid extension: one source, built by hand instead of by the SDK.
    static let script = """
    var __extension = { default: {
      api: 1,
      sources: [{}],
      describe: function (i) { return JSON.stringify({
        name: "Tiny", lang: "en", baseUrl: "https://tiny.test", supportsLatest: false, versionId: 1, id: null,
        client: { userAgent: null, headers: {}, rateLimits: [] },
        preferences: [{ type: "toggle", key: "k", title: "K", summary: "", default: true }]
      }); },
      invoke: function (i, method, args, cb) {
        if (method === "getPopularManga") {
          cb(null, JSON.stringify({ mangas: [{ url: "/m/1", title: "One", status: 1, update_strategy: 0,
            initialized: false }], hasNextPage: false }));
        } else { cb("unsupported " + method, null); }
      },
      rateLimitFor: function () { return null; },
      cookiesFor: function () { return "[]"; }
    } };
    """

    func info(sha256: String, api: Int = 1) -> ExtensionInfo {
        ExtensionInfo(
            name: "Tiny", pkg: "en.tiny", versionCode: 1, versionName: "1.1", lang: "en", nsfw: false,
            api: api, file: "en.tiny.js", sha256: sha256,
            sources: [ExtensionSourceInfo(name: "Tiny", lang: "en", id: "0", baseUrl: "https://tiny.test")]
        )
    }

    func makeManager() -> (ExtensionManager, URL) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let defaults = UserDefaults(suiteName: "tests.\(UUID().uuidString)")!
        return (ExtensionManager(directory: directory, environment: SourceEnvironment(defaults: defaults)), directory)
    }

    var digest: String {
        SHA256.hash(data: Data(Self.script.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    @Test func installsLoadsAndCallsAScript() async throws {
        let (manager, _) = makeManager()
        let installed = try await manager.install(
            script: Data(Self.script.utf8),
            info: info(sha256: digest),
            repository: testRepository
        )
        let source = try #require(installed.sources.first)
        #expect(source.id == SourceID.generate(name: "Tiny", lang: "en"))
        #expect(source.preferenceDefinitions == [.toggle(key: "k", title: "K", defaultValue: true)])
        let page = try await source.popular(page: 1)
        #expect(page.mangas.map(\.title) == ["One"])
        #expect(page.mangas.first?.status == .ongoing)
    }

    @Test func scriptErrorsSurfaceAsSwiftErrors() async throws {
        let (manager, _) = makeManager()
        let source = try #require(
            try await manager.install(
                script: Data(Self.script.utf8),
                info: info(sha256: digest),
                repository: testRepository
            ).sources.first
        )
        await #expect(throws: ExtensionError.script("unsupported getPageList")) {
            try await source.pages(SChapter(url: "/c/1", name: "1"))
        }
    }

    @Test func refusesAScriptThatDoesNotMatchTheIndex() async throws {
        let (manager, directory) = makeManager()
        await #expect(throws: ExtensionError.self) {
            try await manager.install(
                script: Data(Self.script.utf8),
                info: info(sha256: String(repeating: "0", count: 64)),
                repository: testRepository
            )
        }
        #expect(!FileManager.default.fileExists(atPath: directory.appendingPathComponent("en.tiny").path))
    }

    @Test func refusesANewerHostAPI() async throws {
        let (manager, _) = makeManager()
        await #expect(throws: ExtensionError.unsupportedAPI(required: 99, available: extensionHostAPILevel)) {
            try await manager.install(info(sha256: digest, api: 99), from: testRepository)
        }
    }

    @Test func reloadsFromDiskAndUninstalls() async throws {
        let (manager, directory) = makeManager()
        try await manager.install(
            script: Data(Self.script.utf8),
            info: info(sha256: digest),
            repository: testRepository
        )

        let defaults = try #require(UserDefaults(suiteName: "tests.\(UUID().uuidString)"))
        let reopened = ExtensionManager(directory: directory, environment: SourceEnvironment(defaults: defaults))
        await reopened.loadInstalled()
        #expect(await reopened.installedExtensions().map(\.info.pkg) == ["en.tiny"])
        #expect(await reopened.sources().count == 1)

        try await reopened.uninstall(pkg: "en.tiny")
        #expect(await reopened.installedExtensions().isEmpty)
        #expect(!FileManager.default.fileExists(atPath: directory.appendingPathComponent("en.tiny").path))
    }

    @Test func updatesAreNewerVersionCodesOnly() async throws {
        let (manager, _) = makeManager()
        try await manager.install(
            script: Data(Self.script.utf8),
            info: info(sha256: digest),
            repository: testRepository
        )
        let newer = ExtensionInfo(
            name: "Tiny", pkg: "en.tiny", versionCode: 2, versionName: "1.2", lang: "en", nsfw: false,
            api: 1, file: "en.tiny.js", sha256: digest, sources: []
        )
        #expect(await manager.updates(in: [info(sha256: digest), newer]).map(\.versionCode) == [2])
    }

    @Test func cacheBustingAddsAVersionQuery() throws {
        let index = try #require(URL(string: "https://example.test/repo/index.json"))
        #expect(ExtensionManager.cacheBusting(index, token: "12")
            .absoluteString == "https://example.test/repo/index.json?v=12")
        let withQuery = try #require(URL(string: "https://example.test/a.js?x=1"))
        #expect(ExtensionManager.cacheBusting(withQuery, token: "ab")
            .absoluteString == "https://example.test/a.js?x=1&v=ab")
    }

    @Test func decodesTheIconAndStaysCompatibleWithIndexesWithout() throws {
        let json = """
        [
          {"name": "Tiny", "pkg": "en.tiny", "versionCode": 1, "versionName": "1.1", "lang": "en",
           "nsfw": false, "api": 1, "file": "en.tiny.js", "sha256": "ab", "icon": "icon/en.tiny.png",
           "sources": []},
          {"name": "Old", "pkg": "en.old", "versionCode": 1, "versionName": "1.1", "lang": "en",
           "nsfw": false, "api": 1, "file": "en.old.js", "sha256": "cd", "sources": []}
        ]
        """
        let index = try JSONDecoder().decode([ExtensionInfo].self, from: Data(json.utf8))
        #expect(index.map(\.icon) == ["icon/en.tiny.png", nil])
        let repository = try #require(URL(string: "https://example.test/repo/index.json"))
        #expect(index[0].iconURL(in: repository)?.absoluteString == "https://example.test/repo/icon/en.tiny.png")
        #expect(index[1].iconURL(in: repository) == nil)
    }

    @Test func savesTheIconOnInstallAndUsesItAfterReloading() async throws {
        let (manager, directory) = makeManager()
        let withIcon = ExtensionInfo(
            name: "Tiny", pkg: "en.tiny", versionCode: 1, versionName: "1.1", lang: "en", nsfw: false,
            api: 1, file: "en.tiny.js", sha256: digest, icon: "icon/en.tiny.png", sources: []
        )
        let icon = Data([0x89, 0x50, 0x4E, 0x47])
        let installed = try await manager.install(
            script: Data(Self.script.utf8),
            info: withIcon,
            repository: testRepository,
            icon: icon
        )
        let saved = directory.appendingPathComponent("en.tiny/icon.png")
        #expect(installed.iconURL == saved)
        #expect(installed.sources.first?.iconURL == saved)
        #expect(try Data(contentsOf: saved) == icon)

        let defaults = try #require(UserDefaults(suiteName: "tests.\(UUID().uuidString)"))
        let reopened = ExtensionManager(directory: directory, environment: SourceEnvironment(defaults: defaults))
        await reopened.loadInstalled()
        #expect(await reopened.installedExtensions().first?.iconURL == saved)
    }

    @Test func fallsBackToTheRepositoryIconWhenNoneWasSaved() async throws {
        let (manager, _) = makeManager()
        let plain = try await manager.install(
            script: Data(Self.script.utf8),
            info: info(sha256: digest),
            repository: testRepository
        )
        #expect(plain.iconURL == nil)
        let remote = ExtensionInfo(
            name: "Tiny", pkg: "en.tiny", versionCode: 1, versionName: "1.1", lang: "en", nsfw: false,
            api: 1, file: "en.tiny.js", sha256: digest, icon: "icon/en.tiny.png", sources: []
        )
        let installed = try await manager.install(
            script: Data(Self.script.utf8),
            info: remote,
            repository: testRepository
        )
        #expect(installed.iconURL?.lastPathComponent == "en.tiny.png")
        #expect(installed.iconURL?.scheme == "https")
    }

    @Test func refreshIconsSavesMissingIconsWithoutAnUpdate() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let defaults = try #require(UserDefaults(suiteName: "tests.\(UUID().uuidString)"))
        let manager = ExtensionManager(
            directory: directory,
            environment: SourceEnvironment(defaults: defaults),
            session: StubURLProtocol.session()
        )
        let repository = try #require(URL(string: "https://icons-refresh.test/repo/index.json"))
        // Installed from an index without icons, so nothing was saved.
        try await manager.install(script: Data(Self.script.utf8), info: info(sha256: digest), repository: repository)
        let png = Data([0x89, 0x50, 0x4E, 0x47])
        StubURLProtocol.register(host: "icons-refresh.test") { request in
            request.url?.path == "/repo/icon/en.tiny.png" ? .init(body: png) : .init(status: 404)
        }
        let index = ExtensionInfo(
            name: "Tiny", pkg: "en.tiny", versionCode: 1, versionName: "1.1", lang: "en", nsfw: false,
            api: 1, file: "en.tiny.js", sha256: digest, icon: "icon/en.tiny.png", sources: []
        )

        #expect(await manager.refreshIcons(index: [index], repository: repository))
        let saved = directory.appendingPathComponent("en.tiny/icon.png")
        let installed = try #require(await manager.installedExtensions().first)
        #expect(installed.iconURL == saved)
        #expect(installed.sources.first?.iconURL == saved)
        #expect(try Data(contentsOf: saved) == png)
        // Already saved: nothing to do.
        #expect(await manager.refreshIcons(index: [index], repository: repository) == false)
    }

    @Test func refreshIconsUsesTheConventionalPathWhenTheIndexHasNoIcon() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let defaults = try #require(UserDefaults(suiteName: "tests.\(UUID().uuidString)"))
        let manager = ExtensionManager(
            directory: directory,
            environment: SourceEnvironment(defaults: defaults),
            session: StubURLProtocol.session()
        )
        let repository = try #require(URL(string: "https://icons-conventional.test/index.json"))
        try await manager.install(script: Data(Self.script.utf8), info: info(sha256: digest), repository: repository)
        StubURLProtocol.register(host: "icons-conventional.test") { request in
            request.url?.path == "/icon/en.tiny.png" ? .init(body: Data([1, 2, 3])) : .init(status: 404)
        }
        #expect(await manager.refreshIcons(index: [info(sha256: digest)], repository: repository))
    }

    @Test func refreshIconsLeavesExtensionsAloneWhenTheIconIsMissing() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let defaults = try #require(UserDefaults(suiteName: "tests.\(UUID().uuidString)"))
        let manager = ExtensionManager(
            directory: directory,
            environment: SourceEnvironment(defaults: defaults),
            session: StubURLProtocol.session()
        )
        let repository = try #require(URL(string: "https://icons-missing.test/index.json"))
        try await manager.install(script: Data(Self.script.utf8), info: info(sha256: digest), repository: repository)
        StubURLProtocol.register(host: "icons-missing.test") { _ in .init(status: 404) }
        #expect(await manager.refreshIcons(index: [info(sha256: digest)], repository: repository) == false)
        #expect(!FileManager.default.fileExists(atPath: directory.appendingPathComponent("en.tiny/icon.png").path))
    }

    @Test func aChallengeTheScriptRethrowsComesBackAsAChallenge() async throws {
        let script = """
        var __extension = { default: {
          api: 1,
          sources: [{}],
          describe: function (i) { return JSON.stringify({
            name: "Guarded", lang: "en", baseUrl: "https://cf-script.test", supportsLatest: false, versionId: 1,
            id: null, client: { userAgent: null, headers: {}, rateLimits: [] }, preferences: []
          }); },
          invoke: function (i, method, args, cb) {
            __host.http(JSON.stringify({ source: 0, url: "https://cf-script.test/popular", method: "GET",
              headers: {}, cookies: [], ensureSuccess: true, responseType: "text" }),
              function (error, result) { cb("Error: " + error, null); });
          },
          rateLimitFor: function () { return null; },
          cookiesFor: function () { return "[]"; }
        } };
        """
        StubURLProtocol.register(host: "cf-script.test") { _ in
            .init(status: 403, headers: ["Server": "cloudflare"], body: Data("Just a moment".utf8))
        }
        let defaults = try #require(UserDefaults(suiteName: "tests.\(UUID().uuidString)"))
        let manager = ExtensionManager(
            directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString),
            environment: SourceEnvironment(session: StubURLProtocol.session(), defaults: defaults)
        )
        let data = Data(script.utf8)
        let sha = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        let installed = try await manager.install(
            script: data,
            info: info(sha256: sha),
            repository: testRepository
        )
        let source = try #require(installed.sources.first)
        let url = try #require(URL(string: "https://cf-script.test/popular"))
        await #expect(throws: HTTPError.challenge(url: url)) {
            try await source.popular(page: 1)
        }
    }
}
