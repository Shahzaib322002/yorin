import Foundation
import NovelCore
import Testing
@testable import NovelRuntime

struct NovelPluginSettingsTests {
    @Test func replaysTheSettingsPlugin() async throws {
        let expected = try NovelFixtures.json("plugins/example/expected-settings.json")
        let cases = try #require(expected["cases"] as? [[String: Any]])
        #expect(!cases.isEmpty)
        for item in cases {
            let name = item["name"] as? String ?? ""
            let storage = InMemoryNovelPluginStorage()
            let seed = item["storage"] as? [String: String] ?? [:]
            for (key, json) in seed {
                storage.set(key, json: json, plugin: "example-settings")
            }
            let plugin = try NovelPlugin(
                source: pluginSource(#require(expected["plugin"] as? String)),
                pluginID: "example-settings",
                transport: FixtureTransport(),
                storage: storage
            )
            let describe = try #require(expected["describe"] as? [String: Any])
            let actual = try JSONSerialization.jsonObject(with: JSONEncoder().encode(plugin.description))
            #expect(actual as? NSDictionary == describe as NSDictionary, "\(name)")
            let reply = try await plugin.invokeRaw(
                item["method"] as? String ?? "",
                argumentsJSON: jsonText(item["args"] ?? [])
            )
            #expect(try (jsonObject(reply) as AnyObject).isEqual(item["expected"]), "\(name): \(reply)")
        }
    }

    @Test func definitionsFromDescribe() throws {
        let json = """
        {"a":{"value":"x","label":"A","type":"Text"},
         "b":{"value":true,"label":"B","type":"Switch"},
         "c":{"value":"one","label":"C","type":"Select",
              "options":[{"label":"One","value":"one"},{"label":"Two","value":"two"}]},
         "d":{"value":["x"],"label":"D","type":"CheckboxGroup","options":[{"label":"X","value":"x"}]},
         "e":{"value":"z","type":"Mystery"}}
        """
        let described = try JSONDecoder().decode(NovelJSON.self, from: Data(json.utf8))
        let definitions = NovelPluginSettings.definitions(from: described)
        #expect(definitions.map(\.key) == ["a", "b", "c", "d", "e"])
        #expect(definitions.map(\.kind) == [.text, .toggle, .select, .checkboxGroup, .text])
        #expect(definitions[2].options.map(\.value) == ["one", "two"])
        #expect(definitions[4].label == "e")
        #expect(NovelPluginSettings.definitions(from: .object([:])).isEmpty)
    }

    @Test func savedValuesRoundTripAndReset() async throws {
        let storage = InMemoryNovelPluginStorage()
        let plugin = try NovelPlugin(
            source: pluginSource("plugin-settings.js"),
            pluginID: "example-settings",
            transport: FixtureTransport(),
            storage: storage
        )
        let definitions = NovelPluginSettings.definitions(from: plugin.description.pluginSettings)
        #expect(definitions.map(\.key) == ["baseUrl", "searchPath", "showDrafts"])
        let store = NovelPluginSettingsStore(pluginID: "example-settings", storage: storage)
        #expect(store.value(for: definitions[0]) == .string("https://novels.example"))

        store.save(.string("https://mirror.example"), for: "baseUrl")
        let raw = try #require(storage.get("baseUrl", plugin: "example-settings"))
        let envelope = try JSONDecoder().decode(NovelJSON.self, from: Data(raw.utf8))
        #expect(envelope["value"] == .string("https://mirror.example"))
        #expect(envelope["created"]?.string?.hasSuffix("Z") == true)
        #expect(store.value(for: definitions[0]) == .string("https://mirror.example"))
        let reply = try await plugin.popularNovels(page: 1)
        #expect(reply.first?.name.contains("https://mirror.example") == true)

        store.reset(definitions)
        #expect(store.saved("baseUrl") == nil)
        #expect(store.value(for: definitions[0]) == .string("https://novels.example"))
    }

    @Test func storageIsPerPluginID() {
        let storage = InMemoryNovelPluginStorage()
        let first = NovelPluginSettingsStore(pluginID: "one", storage: storage)
        let second = NovelPluginSettingsStore(pluginID: "two", storage: storage)
        first.save(.bool(true), for: "flag")
        #expect(first.saved("flag") == .bool(true))
        #expect(second.saved("flag") == nil)
        second.save(.bool(false), for: "flag")
        #expect(first.saved("flag") == .bool(true))
        #expect(second.saved("flag") == .bool(false))
    }

    @Test func userDefaultsStorageIsPerPluginID() {
        let suite = "novel.test.\(UUID().uuidString)"
        let storage = UserDefaultsNovelPluginStorage(suiteName: suite)
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        storage.set("key", json: "1", plugin: "one")
        storage.set("key", json: "2", plugin: "two")
        #expect(storage.get("key", plugin: "one") == "1")
        #expect(storage.get("key", plugin: "two") == "2")
        storage.clear(plugin: "one")
        #expect(storage.get("key", plugin: "one") == nil)
        #expect(storage.get("key", plugin: "two") == "2")
    }
}
