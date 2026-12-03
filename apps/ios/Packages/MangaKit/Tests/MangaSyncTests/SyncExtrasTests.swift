import Foundation
import MangaCore
import MangaData
import Testing
@testable import MangaSync

/// A cover in `MemoryExtrasStore`: its name and bytes (nil when reset), and when it changed.
struct MemoryCover {
    var name: String?
    var data: Data?
    var at: Millis
}

/// A device's settings and covers kept in memory, following the same rules as the app's store:
/// settings through the ledger, covers as files in the sync folder named by content.
actor MemoryExtrasStore: SyncExtrasStore {
    private(set) var settings: [String: SyncSettingValue] = [:]
    private var ledger = SyncSettingsLedger()
    private var clock: Millis = 0
    /// Covers by manga key: the cover's name and bytes (nil when reset), and when it changed.
    private(set) var covers: [String: MemoryCover] = [:]

    func at(_ time: Millis) {
        clock = time
    }

    func set(_ key: String, _ value: SyncSettingValue) {
        settings[key] = value
        ledger.note(settings, now: clock)
    }

    func setCover(_ bytes: String, for key: String) {
        covers[key] = MemoryCover(name: Self.name(of: Data(bytes.utf8)), data: Data(bytes.utf8), at: clock)
    }

    func resetCover(for key: String) {
        covers[key] = MemoryCover(name: nil, data: nil, at: clock)
    }

    func cover(_ key: String) -> String? {
        covers[key]?.data.flatMap { String(bytes: $0, encoding: .utf8) }
    }

    static func name(of data: Data) -> String {
        String(
            data.reduce(into: UInt64(1_469_598_103_934_665_603)) { $0 = ($0 ^ UInt64($1)) &* 1_099_511_628_211 },
            radix: 16
        )
    }

    func localExtras(folder: SyncFolder) throws -> SyncExtras {
        ledger.note(settings, now: clock)
        var extras = SyncExtras(settings: ledger.entries)
        for (key, cover) in covers {
            if let name = cover.name, let data = cover.data {
                try folder.writeCover(data, name: name)
            }
            extras.covers[key] = Stamped(cover.name, at: cover.at)
        }
        return extras
    }

    func apply(_ merged: SyncExtras, folder: SyncFolder) throws -> (changed: Int, extras: SyncExtras) {
        let writes = ledger.adopt(merged.settings) { key, _ in !key.hasPrefix("unknown") }
        settings.merge(writes) { _, new in new }
        var changed = writes.count
        for (key, stamped) in merged.covers {
            let local = covers[key]
            if local?.name == stamped.value {
                if let local, local.at < stamped.updatedAt {
                    covers[key]?.at = stamped.updatedAt
                }
                continue
            }
            if let local, Stamped(local.name, at: local.at).merged(with: stamped).value == local.name {
                continue
            }
            if let name = stamped.value {
                // Not arrived yet: keep the old cover; a later sync takes the new one.
                guard let data = folder.readCover(name: name) else { continue }
                covers[key] = MemoryCover(name: name, data: data, at: stamped.updatedAt)
            } else {
                covers[key] = MemoryCover(name: nil, data: nil, at: stamped.updatedAt)
            }
            changed += 1
        }
        return try (changed, localExtras(folder: folder))
    }
}

struct SyncExtrasTests {
    let folder: SyncFolder
    let devices: [(engine: SyncEngine, store: MemoryExtrasStore)]

    init() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("extras-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        folder = SyncFolder(root: root)
        devices = try ["AAA", "BBB", "CCC"].map { id in
            let store = MemoryExtrasStore()
            let engine = try SyncEngine(
                database: .inMemory(),
                folder: SyncFolder(root: root),
                device: SyncDevice(installID: id, name: id, brand: "Shiori"),
                extras: store
            )
            return (engine, store)
        }
    }

    /// Every device syncs, twice round, as devices coming and going would.
    private func syncAll(_ count: Int = 3) async throws {
        for _ in 0 ..< 2 {
            for device in devices.prefix(count) {
                _ = try await device.engine.run()
            }
        }
    }

    @Test func settingsConvergeBetweenTwoDevices() async throws {
        let (phone, tablet) = (devices[0].store, devices[1].store)
        await phone.at(1000)
        await phone.set("theme", .string("midnight"))
        await phone.set("grid", .double(1.5))
        await tablet.at(2000)
        await tablet.set("theme", .string("strawberry"))
        await tablet.set("sort", .int(3))

        try await syncAll(2)
        for store in [phone, tablet] {
            let settings = await store.settings
            #expect(settings == ["theme": .string("strawberry"), "grid": .double(1.5), "sort": .int(3)])
        }
        // A later change on the phone wins back.
        await phone.at(3000)
        await phone.set("theme", .string("lavender"))
        try await syncAll(2)
        #expect(await tablet.settings["theme"] == .string("lavender"))
    }

    @Test func settingsConvergeAcrossThreeDevices() async throws {
        let stores = devices.map(\.store)
        for (index, store) in stores.enumerated() {
            await store.at(Millis(1000 * (index + 1)))
            await store.set("mode", .int(index))
            await store.set("only\(index)", .bool(true))
        }
        await stores[0].at(5000)
        await stores[0].set("languages", .strings(["en", "ja"]))
        try await syncAll()
        let expected: [String: SyncSettingValue] = [
            "mode": .int(2), "only0": .bool(true), "only1": .bool(true), "only2": .bool(true),
            "languages": .strings(["en", "ja"]),
        ]
        for store in stores {
            #expect(await store.settings == expected)
        }
        // Nothing left to take in: another round changes nothing anywhere.
        for device in devices {
            let result = try await device.engine.run()
            #expect(result.extrasChanged == 0)
        }
    }

    @Test func settingsFromBeforeSyncLoseToRealChanges() async throws {
        let (phone, tablet) = (devices[0].store, devices[1].store)
        // Both had values before sync tracked them (time 0)...
        await phone.set("layout", .int(1))
        await tablet.set("layout", .int(2))
        try await syncAll(2)
        let first = await phone.settings["layout"]
        #expect(await tablet.settings["layout"] == first)
        // ...and a real change beats whichever won the tie.
        await tablet.at(10)
        await tablet.set("layout", .int(7))
        try await syncAll(2)
        #expect(await phone.settings["layout"] == .int(7))
    }

    @Test func coversConvergeAcrossThreeDevices() async throws {
        let stores = devices.map(\.store)
        await stores[0].at(1000)
        await stores[0].setCover("cover A", for: "1\n/a")
        await stores[1].at(2000)
        await stores[1].setCover("cover B", for: "1\n/a")
        await stores[2].at(1500)
        await stores[2].setCover("cover C", for: "1\n/c")
        try await syncAll()
        for store in stores {
            #expect(await store.cover("1\n/a") == "cover B")
            #expect(await store.cover("1\n/c") == "cover C")
        }
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.coversDirectory.path)
        #expect(names.count == 3)

        // A reset is a change too, and sticks.
        await stores[2].at(3000)
        await stores[2].resetCover(for: "1\n/a")
        try await syncAll()
        for store in stores {
            #expect(await store.cover("1\n/a") == nil)
        }
    }

    @Test func aCoverNotDownloadedYetIsTakenLater() async throws {
        let (phone, tablet) = (devices[0].store, devices[1].store)
        await phone.at(1000)
        await phone.setCover("new", for: "1\n/a")
        _ = try await devices[0].engine.run()
        let file = try #require(FileManager.default.contentsOfDirectory(
            at: folder.coversDirectory,
            includingPropertiesForKeys: nil
        ).first)
        let moved = file.deletingLastPathComponent().appendingPathComponent("held")
        try FileManager.default.moveItem(at: file, to: moved)

        _ = try await devices[1].engine.run()
        #expect(await tablet.cover("1\n/a") == nil)
        // The tablet does not claim the cover it has not got, so the next sync takes it.
        let published = try SyncFile.decode(Data(contentsOf: folder.fileURL(installID: "BBB")))
        #expect(published.extras?.covers["1\n/a"] == nil)

        try FileManager.default.moveItem(at: moved, to: file)
        let result = try await devices[1].engine.run()
        #expect(result.extrasChanged == 1)
        #expect(await tablet.cover("1\n/a") == "new")
    }

    @Test func categoriesConvergeAcrossThreeDevices() async throws {
        let databases = devices.map(\.engine.database)
        try await databases[0].writer.write { try $0.execute(sql: "UPDATE sync_flags SET clock = 1000") }
        let manga = try await databases[0].networkToLocalManga(SManga(url: "/m", title: "M"), source: 3)
        let mangaID = try #require(manga.id)
        let reading = try await databases[0].createCategory(named: "Reading")
        let later = try await databases[0].createCategory(named: "Later")
        try await databases[0].setFavorite(mangaID: mangaID, true, categories: [#require(reading.id)])
        try await syncAll()

        // Each device changes something different about the categories.
        try await databases[1].writer.write { try $0.execute(sql: "UPDATE sync_flags SET clock = 2000") }
        let tabletReading = try #require(try await databases[1].categories().first { $0.name == "Reading" })
        try await databases[1].renameCategory(id: #require(tabletReading.id), to: "Current")
        try await databases[1].setCategorySort(id: #require(tabletReading.id), code: "c")
        try await databases[2].writer.write { try $0.execute(sql: "UPDATE sync_flags SET clock = 2500") }
        let laptopCategories = try await databases[2].categories()
        let laptopLater = try #require(laptopCategories.first { $0.name == "Later" })
        let laptopManga = try #require(try await databases[2].manga(url: "/m", source: 3)?.id)
        try await databases[2].setCategories(
            mangaIDs: [laptopManga],
            categoryIDs: laptopCategories.compactMap(\.id)
        )
        try await databases[2].reorderCategories([#require(laptopLater.id)] + laptopCategories
            .compactMap(\.id).filter { $0 != laptopLater.id })
        try await databases[0].writer.write { try $0.execute(sql: "UPDATE sync_flags SET clock = 3000") }
        try await databases[0].deleteCategory(id: #require(later.id))
        try await syncAll()

        var shapes: [[String]] = []
        for database in databases {
            let categories = try await database.categories()
            let id = try #require(try await database.manga(url: "/m", source: 3)?.id)
            let members = try await database.categoryIDs(mangaID: id)
            shapes.append(categories.map { "\($0.name):\($0.mangaOrder):\(members.contains($0.id ?? -1))" })
        }
        #expect(shapes[0] == ["Current:c:true"])
        #expect(shapes.allSatisfy { $0 == shapes[0] })
        let snapshots = try await databases.asyncMap { try await $0.syncSnapshot() }
        #expect(snapshots.allSatisfy { $0.categories == snapshots[0].categories })
    }
}

extension Array {
    func asyncMap<T>(_ transform: (Element) async throws -> T) async rethrows -> [T] {
        var result: [T] = []
        for element in self {
            try await result.append(transform(element))
        }
        return result
    }
}
