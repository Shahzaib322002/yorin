import Foundation
import MangaCore
import MangaData
import MangaSync
import Testing
import UIKit
@testable import Tachiyomi

/// Settings and custom covers through the app's sync store, between two installs sharing a folder.
@MainActor
struct SyncExtrasAppTests {
    @MainActor
    private struct Install {
        let app = AppModel.preview()
        let defaults: UserDefaults
        let covers: CustomCovers

        init() throws {
            defaults = try #require(UserDefaults(suiteName: "tests.\(UUID().uuidString)"))
            covers = CustomCovers(directory: FileManager.default.temporaryDirectory
                .appendingPathComponent(UUID().uuidString, isDirectory: true))
        }

        func store(_ changed: @escaping @MainActor () -> Void = {}) -> AppSyncExtras {
            AppSyncExtras(database: app.database, defaults: defaults, covers: covers, settingsChanged: changed)
        }

        func addManga(_ url: String) async throws -> Int64 {
            let manga = try await app.database.networkToLocalManga(SManga(url: url, title: url), source: 5)
            let id = try #require(manga.id)
            try await app.database.setFavorite(mangaID: id, true)
            return id
        }
    }

    private let folder: SyncFolder

    init() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("sync-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        folder = SyncFolder(root: root)
    }

    private func image(_ color: UIColor, size: CGSize = CGSize(width: 1200, height: 1800)) -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).pngData { context in
            color.setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
    }

    /// One install publishes, the other takes it in.
    private func exchange(from source: Install, to target: Install, changed: @escaping @MainActor () -> Void = {})
        async throws -> Int {
        let published = try await source.store().localExtras(folder: folder)
        let mine = try await target.store().localExtras(folder: folder)
        let merged = SyncExtras.merge([mine, published])
        return try await target.store(changed).apply(merged, folder: folder).changed
    }

    @Test func onlyCrossDeviceSettingsAreTaken() throws {
        let defaults = try #require(UserDefaults(suiteName: "tests.\(UUID().uuidString)"))
        defaults.set(2, forKey: AppPreferences.Keys.libraryLayout)
        defaults.set(true, forKey: AppPreferences.Keys.amoledDark)
        defaults.set(["en"], forKey: AppPreferences.Keys.enabledLanguages)
        defaults.set(1.4, forKey: AppPreferences.Keys.gridSize)
        defaults.set(true, forKey: AppPreferences.Keys.useBiometrics)
        defaults.set(40, forKey: "custom_brightness_value")
        let values = SyncedSettings.values(in: defaults)
        #expect(values[AppPreferences.Keys.libraryLayout] == .int(2))
        #expect(values[AppPreferences.Keys.amoledDark] == .bool(true))
        #expect(values[AppPreferences.Keys.enabledLanguages] == .strings(["en"]))
        // Screen size, security and brightness stay on the device.
        #expect(values[AppPreferences.Keys.gridSize] == nil)
        #expect(values[AppPreferences.Keys.useBiometrics] == nil)
        #expect(values["custom_brightness_value"] == nil)
        #expect(!SyncedSettings.accepts(AppPreferences.Keys.libraryLayout, .string("2")))
        #expect(!SyncedSettings.accepts("backup_folder_bookmark", .string("x")))
    }

    @Test func settingsReachTheOtherInstallAndItsPreferencesReload() async throws {
        let phone = try Install()
        let tablet = try Install()
        let tabletPreferences = AppPreferences(defaults: tablet.defaults)
        AppSyncExtras.noteSettings(in: tablet.defaults, now: Date(timeIntervalSince1970: 1))
        AppSyncExtras.noteSettings(in: phone.defaults, now: Date(timeIntervalSince1970: 1))
        phone.defaults.set(AppTheme.allCases.last?.rawValue, forKey: AppPreferences.Keys.darkTheme)
        phone.defaults.set(LibrarySort.unread.rawValue, forKey: AppPreferences.Keys.librarySort)
        AppSyncExtras.noteSettings(in: phone.defaults, now: Date(timeIntervalSince1970: 100))

        var reloads = 0
        let changed = try await exchange(from: phone, to: tablet) {
            reloads += 1
            tabletPreferences.reloadSyncedSettings()
        }
        #expect(changed == 2)
        #expect(reloads == 1)
        #expect(tabletPreferences.librarySort == .unread)
        #expect(tabletPreferences.darkTheme == AppTheme.allCases.last)
        // Taken in, not changed here: the tablet's ledger keeps the phone's time, so it does not
        // publish the values as its own newer change.
        let ledger = AppSyncExtras.ledger(in: tablet.defaults)
        #expect(ledger.entries[AppPreferences.Keys.librarySort]?.updatedAt == 100_000)
        #expect(try await exchange(from: phone, to: tablet) == 0)
    }

    @Test func customCoversTravelAsSmallCopiesAndResetsFollow() async throws {
        let phone = try Install()
        let tablet = try Install()
        let phoneID = try await phone.addManga("/a")
        let tabletID = try await tablet.addManga("/a")
        try phone.covers.set(image(.red), mangaID: phoneID)

        #expect(try await exchange(from: phone, to: tablet) == 1)
        #expect(tablet.covers.hasCover(tabletID))
        let copy = try #require(UIImage(contentsOfFile: tablet.covers.file(for: tabletID).path))
        #expect(max(copy.size.width, copy.size.height) <= AppSyncExtras.coverSize)
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.coversDirectory.path)
        #expect(names.count == 1 && names[0].hasSuffix(".jpg"))
        // Both publish the same name and time for it, so neither keeps taking the other's.
        let phoneCovers = try await phone.store().localExtras(folder: folder).covers
        let tabletCovers = try await tablet.store().localExtras(folder: folder).covers
        #expect(phoneCovers == tabletCovers)
        #expect(try await exchange(from: tablet, to: phone) == 0)

        // A newer reset on the tablet removes the phone's cover.
        try await Task.sleep(for: .milliseconds(5))
        tablet.covers.reset(mangaID: tabletID)
        #expect(try await exchange(from: tablet, to: phone) == 1)
        #expect(!phone.covers.hasCover(phoneID))
    }

    @Test func aCoverForAMangaNotHereWaits() async throws {
        let phone = try Install()
        let tablet = try Install()
        let phoneID = try await phone.addManga("/only-on-phone")
        try phone.covers.set(image(.blue, size: CGSize(width: 300, height: 450)), mangaID: phoneID)
        #expect(try await exchange(from: phone, to: tablet) == 0)
        #expect(try await tablet.store().localExtras(folder: folder).covers.isEmpty)
    }
}
