import Foundation
import NovelCore
import Testing
@testable import NovelRuntime

struct NovelPluginFixtureTests {
    @Test(arguments: [("plugin.js", "expected.json"), ("plugin-paged.js", "expected-paged.json")])
    func replaysTheExamplePlugin(_ pluginFile: String, _ expectedFile: String) async throws {
        let expected = try NovelFixtures.json("plugins/example/\(expectedFile)")
        let transport = try FixtureTransport()
        let plugin = try NovelPlugin(
            source: pluginSource(pluginFile),
            pluginID: "example",
            transport: transport,
            storage: InMemoryNovelPluginStorage()
        )

        let describe = try #require(expected["describe"] as? [String: Any])
        let actual = try JSONSerialization.jsonObject(with: JSONEncoder().encode(plugin.description))
        #expect(actual as? NSDictionary == describe as NSDictionary)

        let calls = try #require(expected["calls"] as? [[String: Any]])
        #expect(!calls.isEmpty)
        for call in calls {
            let name = call["name"] as? String ?? ""
            let reply = try await plugin.invokeRaw(
                call["method"] as? String ?? "",
                argumentsJSON: jsonText(call["args"] ?? [])
            )
            let got = try jsonObject(reply)
            let want = try #require(call["expected"])
            #expect((got as AnyObject).isEqual(want), "\(name): \(reply)")
        }
    }

    @Test func replaysTheBookFilesPlugin() async throws {
        let expected = try NovelFixtures.json("plugins/example/expected-bookfiles.json")
        let transport = try FixtureTransport()
        let plugin = try NovelPlugin(
            source: pluginSource(#require(expected["plugin"] as? String)),
            pluginID: "example",
            transport: transport,
            storage: InMemoryNovelPluginStorage()
        )
        let describe = try #require(expected["describe"] as? [String: Any])
        let actual = try JSONSerialization.jsonObject(with: JSONEncoder().encode(plugin.description))
        #expect(actual as? NSDictionary == describe as NSDictionary)
        #expect(plugin.description.bookFiles)

        for call in try #require(expected["calls"] as? [[String: Any]]) {
            let name = call["name"] as? String ?? ""
            let reply = try await plugin.invokeRaw(
                call["method"] as? String ?? "",
                argumentsJSON: jsonText(call["args"] ?? [])
            )
            #expect(try (jsonObject(reply) as AnyObject).isEqual(call["expected"]), "\(name): \(reply)")
        }
        let typed = try await plugin.bookFiles(path: "novel/short-tale")
        #expect(typed.count == 10)
        #expect(typed[0].format == "epub")
        // A file with no (known) hint is kept; the sheet shows the url's extension.
        #expect(typed[4].formatLabel == "MOBI" && typed[5].format == nil && typed[5].formatLabel == "EPUB")
        #expect(typed[8].formatLabel == "CBZ")
        #expect(typed[0].size == 48213)
        #expect(typed[0].headers?["x-token"] == "t-123")
        #expect(typed[1].displayName == "short-tale.pdf")
        #expect(typed[3].displayName == "short-tale-print.pdf")
        #expect(try await plugin.bookFiles(path: "novel/no-files").isEmpty)

        // A plugin without getBookFiles: no `bookFiles` in describe() and a plugin error.
        let without = try #require(expected["withoutBookFiles"] as? [String: Any])
        let plain = try NovelPlugin(
            source: pluginSource(#require(without["plugin"] as? String)),
            pluginID: "example",
            transport: transport,
            storage: InMemoryNovelPluginStorage()
        )
        #expect(!plain.description.bookFiles)
        let reply = try await plain.invokeRaw(
            without["method"] as? String ?? "",
            argumentsJSON: jsonText(without["args"] ?? [])
        )
        #expect(try (jsonObject(reply) as AnyObject).isEqual(without["expected"]), "\(reply)")
        await #expect(throws: NovelRuntimeError.plugin("This source has no book files.")) {
            try await plain.bookFiles(path: "novel/short-tale")
        }
    }

    @Test func resolvePluginReplaysToTheExpectedResults() async throws {
        let expected = try NovelFixtures.json("plugins/example/expected-resolve.json")
        let file = try #require(expected["plugin"] as? String)
        let httpFile = try #require(expected["http"] as? String)
        func load() throws -> NovelPlugin {
            try NovelPlugin(
                source: pluginSource(file),
                pluginID: "example-resolve",
                transport: FixtureTransport(file: httpFile),
                storage: InMemoryNovelPluginStorage()
            )
        }
        func run(_ plugin: NovelPlugin, _ step: [String: Any]) async throws -> (String, Any) {
            let reply = try await plugin.invokeRaw(
                step["method"] as? String ?? "",
                argumentsJSON: jsonText(step["args"] ?? [])
            )
            return try (reply, jsonObject(reply))
        }
        let describe = try #require(expected["describe"] as? [String: Any])
        let first = try load()
        let actual = try JSONSerialization.jsonObject(with: JSONEncoder().encode(first.description))
        #expect(actual as? NSDictionary == describe as NSDictionary)
        #expect(first.description.resolveBookFile)

        for call in try #require(expected["calls"] as? [[String: Any]]) {
            let (reply, got) = try await run(load(), call)
            #expect((got as AnyObject).isEqual(call["expected"]), "\(call["name"] as? String ?? ""): \(reply)")
        }
        for sequence in try #require(expected["sequences"] as? [[String: Any]]) {
            let plugin = try load()
            for step in try #require(sequence["steps"] as? [[String: Any]]) {
                let (reply, got) = try await run(plugin, step)
                #expect((got as AnyObject).isEqual(step["expected"]), "\(sequence["name"] as? String ?? ""): \(reply)")
            }
        }

        // Typed: the candidate goes in, the resolved entry comes out; a plugin without the method has an error.
        let candidate = NovelBookFile(url: "https://example.test/book/123", format: "epub")
        let resolved = try await load().resolveBookFile(candidate, novelPath: "novel/short-tale")
        #expect(resolved.url == "https://example.test/get?id=123&token=q7Lm2x")
        let without = try #require(expected["withoutResolve"] as? [String: Any])
        let plain = try NovelPlugin(
            source: pluginSource(#require(without["plugin"] as? String)),
            pluginID: "example",
            transport: FixtureTransport(),
            storage: InMemoryNovelPluginStorage()
        )
        #expect(!plain.description.resolveBookFile)
        let (reply, got) = try await run(plain, without)
        #expect((got as AnyObject).isEqual(without["expected"]), "\(reply)")
        await #expect(throws: NovelRuntimeError.plugin("This source does not resolve book files.")) {
            try await plain.resolveBookFile(NovelBookFile(url: "https://novels.example/a.pdf"), novelPath: "x")
        }
    }

    @Test func waitingPluginReplaysWithProgressToTheExpectedResults() async throws {
        let expected = try NovelFixtures.json("plugins/example/expected-waiting.json")
        let file = try #require(expected["plugin"] as? String)
        let httpFile = try #require(expected["http"] as? String)
        func load() throws -> (NovelPlugin, FixtureTransport) {
            let transport = try FixtureTransport(file: httpFile)
            let plugin = try NovelPlugin(
                source: pluginSource(file),
                pluginID: "example-waiting",
                transport: transport,
                storage: InMemoryNovelPluginStorage()
            )
            return (plugin, transport)
        }
        func run(_ plugin: NovelPlugin, _ step: [String: Any], _ events: ProgressLog?) async throws -> (String, Any) {
            let reply = try await plugin.invokeRaw(
                step["method"] as? String ?? "",
                argumentsJSON: jsonText(step["args"] ?? []),
                progress: events.map { log in { @Sendable update in log.add(update) } }
            )
            return try (reply, jsonObject(reply))
        }
        let describe = try #require(expected["describe"] as? [String: Any])
        let actual = try JSONSerialization.jsonObject(with: JSONEncoder().encode(load().0.description))
        #expect(actual as? NSDictionary == describe as NSDictionary)

        for call in try #require(expected["calls"] as? [[String: Any]]) {
            let name = call["name"] as? String ?? ""
            // With the hook: the results, the updates in order, the plugin's own requests (never the stale address).
            let (plugin, transport) = try load()
            let events = ProgressLog()
            let (reply, got) = try await run(plugin, call, events)
            #expect((got as AnyObject).isEqual(call["expected"]), "\(name): \(reply)")
            #expect(
                events.dictionaries as NSArray == (call["events"] as? NSArray ?? []),
                "\(name): \(events.dictionaries)"
            )
            let wanted = (call["requests"] as? [String] ?? []).map { "GET \($0)" }
            #expect(transport.requests == wanted, "\(name)")
            // Without a listener: the same result.
            let (quiet, _) = try load()
            let (plainReply, plain) = try await run(quiet, call, nil)
            #expect((plain as AnyObject).isEqual(call["expected"]), "\(name) without progress: \(plainReply)")
        }
        for sequence in try #require(expected["sequences"] as? [[String: Any]]) {
            let (plugin, _) = try load()
            for step in try #require(sequence["steps"] as? [[String: Any]]) {
                let (reply, got) = try await run(plugin, step, ProgressLog())
                #expect((got as AnyObject).isEqual(step["expected"]), "\(sequence["name"] as? String ?? ""): \(reply)")
            }
        }
    }

    @Test func cancellingAResolveStopsItsTimersAndItsProgress() async throws {
        let expected = try NovelFixtures.json("plugins/example/expected-waiting.json")
        let cancel = try #require(expected["cancel"] as? [String: Any])
        let transport = try FixtureTransport(file: #require(expected["http"] as? String))
        let plugin = try NovelPlugin(
            source: pluginSource(#require(expected["plugin"] as? String)),
            pluginID: "example-waiting",
            transport: transport,
            storage: InMemoryNovelPluginStorage()
        )
        let events = ProgressLog()
        let arguments = try jsonText(cancel["args"] ?? [])
        let task = Task {
            try await plugin.invokeRaw("resolveBookFile", argumentsJSON: arguments) { events.add($0) }
        }
        let after = cancel["afterEvents"] as? Int ?? 1
        for _ in 0 ..< 200 where events.count < after {
            try await Task.sleep(for: .milliseconds(25))
        }
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        // The countdown would report more within 3 s and fetch the page again: nothing of that happens.
        try await Task.sleep(for: .milliseconds(2500))
        #expect(events.dictionaries as NSArray == (cancel["events"] as? NSArray ?? []))
        #expect(transport.requests == (cancel["requests"] as? [String] ?? []).map { "GET \($0)" })
    }

    @Test func typedResults() async throws {
        let plugin = try NovelPlugin(
            source: pluginSource("plugin.js"),
            pluginID: "example",
            transport: FixtureTransport(),
            storage: InMemoryNovelPluginStorage()
        )
        let popular = try await plugin.popularNovels(page: 1)
        #expect(popular.map(\.name) == ["The Silver Moon", "A Short Tale", "Iron Garden"])
        #expect(popular.first?.cover == "https://novels.example/covers/silver-moon.jpg")
        #expect(try await plugin.popularNovels(page: 1, showLatest: true).count == 2)

        let filtered = try await plugin.popularNovels(page: 1, filters: [
            "genre": NovelFilterValue(type: "Picker", value: .string("fantasy")),
            "completedOnly": NovelFilterValue(type: "Switch", value: .bool(true)),
            "tags": NovelFilterValue(type: "XCheckbox", value: .object(["include": .array([.string("magic")])])),
        ])
        #expect(!filtered.isEmpty)

        let search = try await plugin.searchNovels("moon", page: 1)
        #expect(search.first?.path == "novel/silver-moon")

        let novel = try await plugin.parseNovel(path: "novel/short-tale")
        #expect(novel.name == "A Short Tale")
        #expect(novel.author == "Ada Example")
        #expect(novel.status == "Completed")
        #expect(novel.chapters?.count == 3)
        #expect(novel.chapters?.last?.releaseTime == nil)
        #expect(novel.chapters?.first?.chapterNumber == 1)

        let html = try await plugin.parseChapter(path: "chapter/short-tale/1")
        #expect(html == "<p>The lamp was lit at dusk.</p><p>Nobody asked who lit it.</p>")
        #expect(try await plugin
            .resolveURL(path: "chapter/short-tale/1") == "https://novels.example/chapter/short-tale/1")
        #expect(try await plugin.filterSuggestions(filterKey: "author", query: "ad").map(\.value)
            == ["Ada Example", "Adrian Sample"])
        #expect(plugin.sourceID == NovelIDs.lnreaderSourceID(pluginID: "example-novels"))
    }

    @Test func errorKindsAreTyped() async throws {
        let plugin = try NovelPlugin(
            source: pluginSource("plugin.js"),
            pluginID: "example",
            transport: FixtureTransport(),
            storage: InMemoryNovelPluginStorage()
        )
        await #expect(throws: NovelRuntimeError.http("Could not reach https://novels.example/novel/gone (404)")) {
            try await plugin.parseNovel(path: "novel/gone")
        }
        await #expect(throws: NovelRuntimeError
            .challenge(
                "Blocked by a browser check at https://novels.example/novel/blocked",
                url: "https://novels.example/novel/blocked"
            )) {
            try await plugin.parseNovel(path: "novel/blocked")
        }
        // Cloudflare's refusal page is no check: the runtime says blocked, and a plain 403 stays http.
        await #expect(throws: NovelRuntimeError
            .blocked("The site refused the request.", url: "https://novels.example/novel/refused")) {
            try await plugin.parseNovel(path: "novel/refused")
        }
        await #expect(throws: NovelRuntimeError.http("Could not reach https://novels.example/novel/forbidden (403)")) {
            try await plugin.parseNovel(path: "novel/forbidden")
        }
    }

    @Test func pagedPluginSplitsChapterPages() async throws {
        let plugin = try NovelPlugin(
            source: pluginSource("plugin-paged.js"),
            pluginID: "example-paged",
            transport: FixtureTransport(),
            storage: InMemoryNovelPluginStorage()
        )
        #expect(plugin.description.hasPages)
        let novel = try await plugin.parseNovel(path: "novel/silver-moon")
        #expect(novel.totalPages == 3)
        #expect(novel.chapters?.count == 2)
        let page = try await plugin.parsePage(path: "novel/silver-moon", page: "3")
        #expect(page.chapters.map(\.name) == ["Chapter 5"])
    }

    @Test func missingModuleAtLoad() throws {
        #expect(throws: NovelRuntimeError.missingModule("needs @libs/protoFetch")) {
            try NovelPlugin(
                source: pluginSource("plugin-missing-module.js"),
                pluginID: "needs-module",
                transport: FixtureTransport(),
                storage: InMemoryNovelPluginStorage()
            )
        }
    }

    @Test func missingModuleWhenCalled() async throws {
        let plugin = try NovelPlugin(
            source: pluginSource("plugin-lazy-missing-module.js"),
            pluginID: "lazy",
            transport: FixtureTransport(),
            storage: InMemoryNovelPluginStorage()
        )
        await #expect(throws: NovelRuntimeError.missingModule("needs @libs/webviewFetch")) {
            try await plugin.parseChapter(path: "chapter/x/1")
        }
    }

    @Test func aCallThatNeverAnswersTimesOut() async throws {
        let plugin = try NovelPlugin(
            source: pluginSource("plugin.js"),
            pluginID: "example",
            transport: HangingTransport(),
            storage: InMemoryNovelPluginStorage(),
            timeout: .milliseconds(200)
        )
        await #expect(throws: NovelRuntimeError.self) {
            try await plugin.parseChapter(path: "chapter/short-tale/1")
        }
    }
}

private struct HangingTransport: NovelHTTPTransport {
    func send(_: NovelHTTPRequest) async throws -> NovelHTTPResponse {
        try await Task.sleep(for: .seconds(30))
        return NovelHTTPResponse(status: 200, url: "")
    }
}

/// The `reportProgress` updates a call delivered, in order.
final class ProgressLog: @unchecked Sendable {
    private let lock = NSLock()
    private var updates: [NovelResolveProgress] = []

    func add(_ update: NovelResolveProgress) {
        lock.withLock { updates.append(update) }
    }

    var count: Int {
        lock.withLock { updates.count }
    }

    var dictionaries: [[String: Any]] {
        lock.withLock {
            updates.map { update in
                var object: [String: Any] = ["phase": update.phase]
                if let message = update.message {
                    object["message"] = message
                }
                if let seconds = update.remainingSeconds {
                    object["remainingSeconds"] = seconds
                }
                return object
            }
        }
    }
}
