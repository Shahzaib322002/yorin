import Foundation
import SourceRuntime
import Testing
@testable import Tachiyomi

@MainActor
struct YorinServerEngineMigrationTests {
    private func record(_ url: String, addons: [String: String] = [:]) -> YorinServerRecord {
        YorinServerRecord(
            serverID: YorinServerRules.serverID(url), remoteID: nil, name: "This iPhone", url: url, addedAt: 1,
            version: nil, state: "unreachable", engines: [], cloudStreamExtensions: 8, addons: addons
        )
    }

    @Test func devRecordMovesWithAddons() {
        let oldID = YorinServerRules.serverID("http://127.0.0.1:46104")
        let addons = (0 ..< 9).reduce(into: [String: String]()) {
            $0["\(YorinServerRules.addonKeyScheme)\(oldID)/A\($1)"] = "row\($1)"
        }
        let current = "http://127.0.0.1:46106"
        let result = YorinServerHub.migrated([record("http://127.0.0.1:46104", addons: addons)], current: current)
        #expect(result.servers.count == 1)
        let moved = result.servers[0]
        #expect(moved.url == current)
        #expect(moved.serverID == YorinServerRules.serverID(current))
        #expect(moved.addons.count == 9)
        #expect(moved.addons.keys.allSatisfy { $0.hasPrefix("\(YorinServerRules.addonKeyScheme)\(moved.serverID)/") })
        #expect(moved.isOnThisIPhone)
        #expect(result.moves.count == 1)
    }

    @Test func currentAndLanRecordsAreUntouched() {
        let current = "http://127.0.0.1:46106"
        let list = [record(current), record("http://192.168.1.20:4610")]
        let result = YorinServerHub.migrated(list, current: current)
        #expect(result.servers == list)
        #expect(result.moves.isEmpty)
    }

    @Test func secondRunChangesNothing() {
        let current = "http://127.0.0.1:46105"
        let first = YorinServerHub.migrated([record("http://127.0.0.1:46104")], current: current)
        let second = YorinServerHub.migrated(first.servers, current: current)
        #expect(second.servers == first.servers)
        #expect(second.moves.isEmpty)
    }

    @Test func movedRecordMergesIntoExistingCurrentOne() {
        let current = "http://127.0.0.1:46105"
        let result = YorinServerHub.migrated(
            [record("http://127.0.0.1:46104"), record(current)], current: current
        )
        #expect(result.servers.count == 1)
    }
}
