import Foundation
import Testing
@testable import MangaData
@testable import YorinAccount

/// `contracts/fixtures/sync/setup-keys.json`, `setup-merge-cases.json` and `setup-plan-cases.json`.
enum SetupFixtures {
    static func load(_ name: String) throws -> CloudJSON {
        let data = try Data(contentsOf: SyncFixtures.root.appendingPathComponent(name))
        return try JSONDecoder().decode(CloudJSON.self, from: data)
    }

    static func array(_ file: String, _ field: String) throws -> [CloudJSON] {
        try #require(load(file)[field]?.array)
    }

    /// The key an item object of `setup-keys.json` describes, with its raw (unnormalised) parts.
    static func key(_ item: CloudJSON) throws -> SetupKey {
        let text = { (field: String) in item[field]?.string ?? "" }
        switch text("kind") {
        case "repo": return .repo(format: text("format"), url: text("url"))
        case "ext": return .ext(format: text("format"), pkg: text("pkg"))
        case "media": return .media(repoURL: text("repo_url"), id: text("id"))
        case "plugin": return .plugin(format: text("format"), id: text("id"))
        case "nuvio": return .nuvio(repoURL: text("repo_url"), id: text("id"))
        case "addon": return .addon(format: text("format"), url: text("url"))
        case "server": return .server(server: text("server"), url: text("url"), user: text("user"))
        case "source": return .source(id: text("source_id"))
        case "langs": return .langs
        default: throw SetupFixtureError.unknownKind
        }
    }

    static func row(_ json: CloudJSON, withTime: Bool = true) -> SetupRow? {
        guard let object = json.object else { return nil }
        if withTime {
            return SetupRow(json: object)
        }
        return SetupRow(
            key: object["setup_key"]?.string ?? "",
            kind: object["kind"]?.string,
            data: object["data"]?.object ?? [:],
            deleted: object["deleted"]?.bool ?? false
        )
    }
}

enum SetupFixtureError: Error { case unknownKind }

struct SetupKeyFixtureTests {
    @Test func normalize() throws {
        let cases = try SetupFixtures.array("setup-keys.json", "normalize")
        #expect(cases.count >= 20)
        for entry in cases {
            let input = entry["input"]?.string ?? ""
            #expect(SetupURL.normalize(input) == entry["expect"]?.string, "\(entry["name"]?.string ?? "")")
        }
    }

    @Test func keysWriteAndParse() throws {
        let cases = try SetupFixtures.array("setup-keys.json", "keys")
        #expect(cases.count >= 29)
        for entry in cases {
            let name = entry["name"]?.string ?? ""
            let item = try SetupFixtures.key(#require(entry["item"]))
            let key = try #require(entry["key"]?.string)
            #expect(item.string == key, "\(name): write")
            let expected = try SetupFixtures.key(#require(entry["parsed"]))
            #expect(SetupKey.parse(key) == .key(expected), "\(name): parse")
            // Parsing the key and writing it again gives the key.
            #expect(expected.string == key, "\(name): round trip")
        }
    }

    @Test func invalidKeys() throws {
        let cases = try SetupFixtures.array("setup-keys.json", "invalid")
        #expect(cases.count >= 18)
        for entry in cases {
            #expect(SetupKey.parse(entry["key"]?.string ?? "") == .invalid, "\(entry["name"]?.string ?? "")")
        }
    }

    @Test func unknownKinds() throws {
        let cases = try SetupFixtures.array("setup-keys.json", "unknown")
        #expect(!cases.isEmpty)
        for entry in cases {
            let kind = entry["kind"]?.string ?? ""
            #expect(
                SetupKey.parse(entry["key"]?.string ?? "") == .unknown(kind: kind),
                "\(entry["name"]?.string ?? "")"
            )
        }
    }
}

struct SetupMergeFixtureTests {
    @Test func mergeCases() throws {
        let cases = try SetupFixtures.array("setup-merge-cases.json", "cases")
        #expect(cases.count >= 20)
        for entry in cases {
            let name = entry["name"]?.string ?? ""
            let local = entry["local"]?.object.flatMap { SetupRow(json: $0) }
            let incoming = try #require(entry["incoming"]?.object.flatMap { SetupRow(json: $0) })
            let firstSync = entry["first_sync"]?.bool ?? false
            let outcome = SetupMerge.resolve(local: local, incoming: incoming, firstSync: firstSync)
            let expectIncoming = entry["expect"]?.string == "incoming"
            #expect((outcome == .takeIncoming) == expectIncoming, "\(name)")
            #expect((outcome == .keepAndRestamp) == (entry["restamp"]?.bool ?? false), "\(name): restamp")
            if !firstSync {
                #expect(SetupMerge.incomingWins(local: local, incoming: incoming) == expectIncoming, "\(name): rule")
            }
        }
    }
}

struct SetupPlanFixtureTests {
    @Test func planCases() throws {
        let cases = try SetupFixtures.array("setup-plan-cases.json", "cases")
        #expect(cases.count >= 14)
        for entry in cases {
            let name = entry["name"]?.string ?? ""
            let platform = SetupPlatform(
                os: SetupPlatform.OS(rawValue: entry["platform"]?["os"]?.string ?? "") ?? .ios,
                installer: entry["platform"]?["installer"]?.string
            )
            let local = SetupLocal(
                installed: Set((entry["local"]?["installed"]?.array ?? []).compactMap(\.string)),
                sources: Set((entry["local"]?["sources"]?.array ?? []).compactMap(\.string))
            )
            let rows = (entry["rows"]?.array ?? []).compactMap { SetupFixtures.row($0, withTime: false) }
            let result = SetupPlan.plan(rows: rows, local: local, platform: platform)
            let expect = entry["expect"]
            func keys(_ field: String) -> [String] {
                (expect?[field]?.array ?? []).compactMap(\.string)
            }
            func entries(_ field: String) -> [SetupPlanEntry] {
                (expect?[field]?.array ?? []).map {
                    SetupPlanEntry(key: $0["key"]?.string ?? "", reason: $0["reason"]?.string ?? "")
                }
            }
            #expect(result.install == keys("install"), "\(name): install")
            #expect(result.update == keys("update"), "\(name): update")
            #expect(result.remove == keys("remove"), "\(name): remove")
            #expect(result.later == keys("later"), "\(name): later")
            #expect(result.needsUser == entries("needsUser"), "\(name): needsUser")
            #expect(result.unavailable == entries("unavailable"), "\(name): unavailable")
            #expect(result.failed == entries("failed"), "\(name): failed")
        }
    }
}
