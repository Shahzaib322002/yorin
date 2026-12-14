import Foundation
import MangaData
import Testing
@testable import NovelRuntime

struct NovelRepoAndStoreTests {
    private let repository = URL(string: "https://plugins.example/owner/index/plugins.json")!

    private var indexJSON: Data {
        Data("""
        [
          {"id": "novelsexample", "name": "Example", "site": "https://novels.example", "lang": "English",
           "version": "1.2.0", "url": "https://plugins.example/dist/example.js", "iconUrl": "icons/example.png"},
          {"id": "second", "name": "Second", "site": "https://second.example", "lang": "English",
           "version": 3, "url": "dist/second.js"},
          {"id": "novelsexample", "name": "Duplicate", "version": "9", "url": "x.js"},
          {"name": "No id", "url": "x.js"}
        ]
        """.utf8)
    }

    @Test func parsesPluginsJSON() throws {
        let index = try NovelRepoParser.parse(indexJSON, repository: repository)
        #expect(index.entries.map(\.pluginID) == ["novelsexample", "second"])
        let first = index.entries[0]
        #expect(first.id == 3_635_821_895_227_388_696)
        #expect(first.iconURL?.absoluteString == "https://plugins.example/owner/index/icons/example.png")
        #expect(index.entries[1].scriptURL.absoluteString == "https://plugins.example/owner/index/dist/second.js")
        #expect(index.entries[1].version == "3")
        #expect(throws: NovelRuntimeError.self) { try NovelRepoParser.parse(Data("{}".utf8), repository: repository) }
        #expect(throws: NovelRuntimeError.self) {
            try NovelRepoParser.parse(Data(#"[{"name": "x"}]"#.utf8), repository: repository)
        }
    }

    @Test func versionsCompareLikeSemver() {
        #expect(NovelVersion("1.10.0") > NovelVersion("1.9.9"))
        #expect(NovelVersion("v2.0") == NovelVersion("2.0.0"))
        #expect(NovelVersion("2.0.0-beta") < NovelVersion("2.0.0"))
        #expect(NovelRepoEntry(
            repository: repository, pluginID: "a", name: "A", site: "", lang: "", version: "1.0.1",
            scriptURL: repository, iconURL: nil
        ).isNewer(than: "1.0.0"))
    }

    @Test func installRehashUpdate() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("novel-store-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = NovelPluginStore(directory: directory)
        let entry = try NovelRepoParser.parse(indexJSON, repository: repository).entries[0]

        let record = try store.install(entry, script: Data("exports.default = {}".utf8))
        #expect(record.id == 3_635_821_895_227_388_696)
        #expect(FileManager.default
            .fileExists(atPath: directory.appendingPathComponent("\(record.id)/plugin.json").path))
        #expect(store.scan().valid.map(\.pluginID) == ["novelsexample"])
        #expect(try store.script(for: record) == "exports.default = {}")

        // An index with a newer version offers an update; the same version does not.
        let newer = NovelRepoEntry(
            repository: repository, pluginID: "novelsexample", name: "Example", site: "", lang: "", version: "1.3.0",
            scriptURL: repository, iconURL: nil
        )
        let index = NovelRepoIndex(repository: repository, name: "r", entries: [newer, entry])
        #expect(NovelPluginStore.updates(installed: store.installed(), indexes: [index])
            .map(\.available.version) == ["1.3.0"])
        #expect(NovelPluginStore.updates(installed: store.installed(), indexes: [
            NovelRepoIndex(repository: repository, name: "r", entries: [entry]),
        ]).isEmpty)

        // A changed file is reported and not returned.
        try Data("exports.default = {evil: 1}".utf8)
            .write(to: directory.appendingPathComponent("\(record.id)/plugin.js"))
        let scan = store.scan()
        #expect(scan.valid.isEmpty)
        #expect(scan.corrupt.map(\.pluginID) == ["novelsexample"])
        #expect(throws: NovelRuntimeError.integrity(pluginID: "novelsexample")) { try store.script(for: record) }

        try store.remove(record)
        #expect(store.scan().corrupt.isEmpty)
    }

    @Test func managerSavesReposAndInstallsFromTheTransport() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("novel-mgr-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let script = try pluginSource("plugin.js")
        let index = Data("""
        [{"id": "example-novels", "name": "Example Novels", "site": "https://novels.example", "lang": "English",
          "version": "1.0.0", "url": "plugin.js"}]
        """.utf8)
        let transport = MapTransport([
            "https://plugins.example/index/plugins.json": index,
            "https://plugins.example/index/plugin.js": Data(script.utf8),
        ])
        let database = try AppDatabase.inMemory()
        let manager = NovelSourceManager(
            database: database,
            store: NovelPluginStore(directory: directory),
            transport: transport,
            storage: InMemoryNovelPluginStorage()
        )
        let url = try #require(URL(string: "https://plugins.example/index/plugins.json"))
        let fetched = try await manager.addRepository(url)
        #expect(try await manager.repositories().map(\.url) == [url.absoluteString])
        #expect(try await manager.repositories().first?.kind == "lnreader")

        let record = try await manager.install(#require(fetched.entries.first))
        #expect(await manager.installed().valid.map(\.pluginID) == ["example-novels"])
        let plugin = try await manager.plugin(sourceID: record.id)
        #expect(plugin.description.name == "Example Novels")
        await #expect(throws: NovelRuntimeError.notInstalled(1)) { try await manager.plugin(sourceID: 1) }

        try await manager.uninstall(record)
        #expect(await manager.installed().valid.isEmpty)
        try await manager.removeRepository(url)
        #expect(try await manager.repositories().isEmpty)
    }

    /// The repository answers a browser check first, then the index once the user passed it (cookies set).
    @Test func repositoryBehindACheckIsAddedAndPassable() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("novel-chk-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let address = "https://plugins.example.org/index/plugins.json"
        let transport = CheckTransport(address: address, index: indexJSON)
        let manager = try NovelSourceManager(
            database: AppDatabase.inMemory(),
            store: NovelPluginStore(directory: directory),
            transport: transport,
            storage: InMemoryNovelPluginStorage()
        )
        let url = try #require(URL(string: address))
        do {
            try await manager.addRepository(url)
            Issue.record("the check should have thrown")
        } catch let NovelRuntimeError.challenge(_, reported) {
            #expect(reported == address)
        }
        #expect(try await manager.repositories().map(\.url) == [address])
        transport.passCheck()
        let index = try await manager.fetchIndex(url)
        #expect(index.entries.count == 2)
    }
}

private final class CheckTransport: NovelHTTPTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var passed = false
    let address: String
    let index: Data

    init(address: String, index: Data) {
        self.address = address
        self.index = index
    }

    func passCheck() {
        lock.withLock { passed = true }
    }

    func send(_ request: NovelHTTPRequest) async throws -> NovelHTTPResponse {
        if lock.withLock({ passed }) {
            return NovelHTTPResponse(status: 200, url: request.url, body: index)
        }
        return NovelHTTPResponse(
            status: 403,
            url: request.url,
            headers: ["content-type": "text/html"],
            body: Data("<title>Just a moment...</title>".utf8)
        )
    }
}

private struct MapTransport: NovelHTTPTransport {
    let files: [String: Data]

    init(_ files: [String: Data]) {
        self.files = files
    }

    func send(_ request: NovelHTTPRequest) async throws -> NovelHTTPResponse {
        guard let body = files[request.url] else { return NovelHTTPResponse(status: 404, url: request.url) }
        return NovelHTTPResponse(status: 200, url: request.url, body: body)
    }
}
