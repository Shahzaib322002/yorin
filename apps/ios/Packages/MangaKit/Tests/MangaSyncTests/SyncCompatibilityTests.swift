import Foundation
import MangaData
import Testing
@testable import MangaSync

/// What a format-1 build decodes: its synthesized `Codable`, which ignores keys it doesn't know.
private struct OldFile: Decodable {
    var format: Int
    var minReader: Int
    var snapshot: OldSnapshot

    enum CodingKeys: String, CodingKey {
        case format = "fv", minReader = "mr", snapshot = "s"
    }
}

private struct OldSnapshot: Decodable {
    var categories: [OldCategory]

    enum CodingKeys: String, CodingKey {
        case categories = "c"
    }
}

private struct OldCategory: Decodable {
    var id: String
    var name: Stamped<String>
    var order: Stamped<Int>
    var flags: Stamped<Int>
    var deleted: Stamped<Bool>

    enum CodingKeys: String, CodingKey {
        case id, name = "n", order = "o", flags = "f", deleted = "x"
    }
}

/// Files written by older and newer builds side by side in one folder.
struct SyncCompatibilityTests {
    @Test func olderBuildsReadNewFiles() throws {
        let file = SyncFile(
            device: SyncDevice(installID: "N", name: "New", brand: "Shiori"),
            writtenAt: 1,
            snapshot: SyncSnapshot(categories: [SyncCategory(id: "c", name: Stamped("A"), sort: Stamped("c", at: 5))]),
            extras: SyncExtras(
                settings: ["theme": Stamped(.string("dark"), at: 3)],
                covers: ["1\n/a": Stamped("abc", at: 4), "1\n/b": Stamped(nil, at: 6)]
            )
        )
        let old = try JSONDecoder().decode(OldFile.self, from: file.encoded())
        #expect(old.minReader <= 1)
        #expect(old.format == SyncFile.formatVersion)
        #expect(old.snapshot.categories.map(\.name.value) == ["A"])
    }

    @Test func newBuildsReadOldFiles() throws {
        let json = """
        {"fv": 1, "mr": 1, "d": {"id": "O", "n": "Old", "b": "Tachiyomi", "m": "", "v": ""}, "at": 1,
         "s": {"c": [{"id": "c", "n": ["A", 2], "o": [0, 0], "f": [0, 0], "x": [false, 0]}], "m": []}}
        """
        let file = try SyncFile.decode(Data(json.utf8))
        #expect(file.extras == nil)
        #expect(file.snapshot.categories.first?.sort == Stamped(""))
    }

    @Test func extrasRoundTripAndSkipWhatTheyCannotRead() throws {
        let extras = SyncExtras(
            settings: [
                "b": Stamped(.bool(true), at: 1), "i": Stamped(.int(2), at: 2), "d": Stamped(.double(2), at: 3),
                "s": Stamped(.string("x"), at: 4), "a": Stamped(.strings(["y"]), at: 5),
            ],
            covers: ["1\n/a": Stamped("abc", at: 4), "1\n/b": Stamped(nil, at: 6)]
        )
        let data = try JSONEncoder().encode(extras)
        #expect(try JSONDecoder().decode(SyncExtras.self, from: data) == extras)
        // A value type from a future build is skipped; the rest still syncs.
        let future = #"{"st": {"k": [{"z": 1}, 9], "ok": [{"i": 1}, 2]}, "cv": {"1\n/a": [7, 1]}, "new": 1}"#
        let decoded = try JSONDecoder().decode(SyncExtras.self, from: Data(future.utf8))
        #expect(decoded.settings == ["ok": Stamped(.int(1), at: 2)])
        #expect(decoded.covers.isEmpty)
    }

    @Test func ledgerTakesOnlyNewerValuesAndReportsWrites() {
        var ledger = SyncSettingsLedger()
        ledger.note(["a": .int(1), "b": .int(1)], now: 100)
        #expect(ledger.entries["a"] == Stamped(.int(1), at: 0))
        ledger.note(["a": .int(2), "b": .int(1)], now: 200)
        #expect(ledger.entries["a"] == Stamped(.int(2), at: 200))
        let writes = ledger.adopt(
            ["a": Stamped(.int(9), at: 150), "b": Stamped(.int(5), at: 300), "c": Stamped(.int(1), at: 1)]
        ) { key, _ in key != "c" }
        #expect(writes == ["b": .int(5)])
        #expect(ledger.entries["a"] == Stamped(.int(2), at: 200))
        #expect(ledger.entries["c"] == nil)
    }
}
