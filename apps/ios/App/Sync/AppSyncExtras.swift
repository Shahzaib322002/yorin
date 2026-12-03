import CryptoKit
import Foundation
import MangaData
import MangaSync
import UIKit

/// What syncs besides the database (`SyncExtrasStore`): the settings in `SyncedSettings`, and
/// custom covers as small JPEGs in `Shiori Sync/covers/`, named by their SHA-256.
///
/// Settings changes are noted as they happen (`SyncController` watches the defaults), so each
/// carries the time it was made; the ledger is kept in the defaults next to them.
@MainActor
final class AppSyncExtras: SyncExtrasStore {
    static let ledgerKey = "sync_settings_ledger"
    /// The longest side of a synced cover, in pixels.
    nonisolated static let coverSize: CGFloat = 600

    let database: AppDatabase
    let defaults: UserDefaults
    let covers: CustomCovers
    /// Called after synced settings were written, so objects holding copies reload.
    let settingsChanged: @MainActor () -> Void

    init(
        database: AppDatabase,
        defaults: UserDefaults,
        covers: CustomCovers,
        settingsChanged: @escaping @MainActor () -> Void
    ) {
        self.database = database
        self.defaults = defaults
        self.covers = covers
        self.settingsChanged = settingsChanged
    }

    // MARK: Settings ledger

    static func ledger(in defaults: UserDefaults) -> SyncSettingsLedger {
        defaults.data(forKey: ledgerKey).flatMap { try? JSONDecoder().decode(SyncSettingsLedger.self, from: $0) }
            ?? SyncSettingsLedger()
    }

    static func save(_ ledger: SyncSettingsLedger, in defaults: UserDefaults) {
        defaults.set(try? JSONEncoder().encode(ledger), forKey: ledgerKey)
    }

    /// Stamps settings that changed since last time with `now`.
    @discardableResult
    static func noteSettings(in defaults: UserDefaults, now: Date = Date()) -> SyncSettingsLedger {
        var ledger = ledger(in: defaults)
        if ledger.note(SyncedSettings.values(in: defaults), now: Millis(now.timeIntervalSince1970 * 1000)) {
            save(ledger, in: defaults)
        }
        return ledger
    }

    // MARK: SyncExtrasStore

    nonisolated func localExtras(folder: SyncFolder) async throws -> SyncExtras {
        try await isolatedLocalExtras(folder: folder)
    }

    nonisolated func apply(
        _ merged: SyncExtras,
        folder: SyncFolder
    ) async throws -> (changed: Int, extras: SyncExtras) {
        try await isolatedApply(merged, folder: folder)
    }

    private func isolatedLocalExtras(folder: SyncFolder) async throws -> SyncExtras {
        let ledger = Self.noteSettings(in: defaults)
        return try await SyncExtras(settings: ledger.entries, covers: localCovers(folder: folder))
    }

    private func isolatedApply(
        _ merged: SyncExtras,
        folder: SyncFolder
    ) async throws -> (changed: Int, extras: SyncExtras) {
        var ledger = Self.noteSettings(in: defaults)
        let writes = ledger.adopt(merged.settings, accepts: SyncedSettings.accepts)
        // The ledger first, so the defaults watcher sees nothing new when the values land.
        Self.save(ledger, in: defaults)
        SyncedSettings.write(writes, to: defaults)
        if !writes.isEmpty {
            settingsChanged()
        }
        var changed = writes.count
        let local = try await localCovers(folder: folder)
        for (key, stamped) in merged.covers.sorted(by: { $0.key < $1.key }) {
            let mine = local[key]
            if let mine, mine == stamped || mine.merged(with: stamped) == mine {
                continue
            }
            if try await applyCover(stamped, key: key, mine: mine, folder: folder) {
                changed += 1
            }
        }
        return try await (changed, isolatedLocalExtras(folder: folder))
    }

    // MARK: Covers

    /// Every manga with a custom cover, or whose cover was reset, by manga key. Covers not yet
    /// in the folder are written there first.
    private func localCovers(folder: SyncFolder) async throws -> [String: Stamped<String?>] {
        var result: [String: Stamped<String?>] = [:]
        let ids = Set(covers.versions.keys).union(covers.syncLog.keys)
        for id in ids.sorted() {
            guard let manga = try await database.manga(id: id) else { continue }
            let key = SyncExtras.coverKey(source: manga.source, url: manga.url)
            let entry = covers.syncLog[id]
            let changedAt = entry?.changedAt ?? covers.versions[id] ?? 0
            guard covers.hasCover(id) else {
                if entry != nil {
                    result[key] = Stamped(nil, at: changedAt)
                }
                continue
            }
            if let name = entry?.name, folder.hasCover(name: name) {
                result[key] = Stamped(name, at: changedAt)
                continue
            }
            let file = covers.file(for: id)
            guard let jpeg = await Task.detached(priority: .utility, operation: { Self.syncCopy(of: file) }).value
            else { continue }
            let name = entry?.name ?? Self.name(of: jpeg)
            try folder.writeCover(jpeg, name: name)
            if entry?.name == nil {
                covers.logChange(CoverSyncEntry(changedAt: changedAt, name: name), mangaID: id)
            }
            result[key] = Stamped(name, at: changedAt)
        }
        return result
    }

    /// Takes another device's cover (or reset) for one manga. False when there is nothing to do
    /// yet: the manga is not here, or the cover is still downloading.
    private func applyCover(
        _ stamped: Stamped<String?>,
        key: String,
        mine: Stamped<String?>?,
        folder: SyncFolder
    ) async throws -> Bool {
        guard let mangaKey = SyncExtras.mangaKey(key),
              let id = try await database.manga(url: mangaKey.url, source: mangaKey.source)?.id else { return false }
        if let mine, mine.value == stamped.value {
            // The same cover, changed later elsewhere: only the time moves on.
            covers.logChange(CoverSyncEntry(changedAt: stamped.updatedAt, name: stamped.value), mangaID: id)
            return false
        }
        guard let name = stamped.value else {
            try covers.applySynced(nil, name: nil, changedAt: stamped.updatedAt, mangaID: id)
            return mine != nil
        }
        guard let data = folder.readCover(name: name) else { return false }
        do {
            try covers.applySynced(data, name: name, changedAt: stamped.updatedAt, mangaID: id)
        } catch {
            // Not an image: leave this device's cover as it is.
            return false
        }
        return true
    }

    /// A small JPEG of a cover file, for the sync folder.
    nonisolated static func syncCopy(of file: URL) -> Data? {
        guard let image = UIImage(contentsOfFile: file.path) else { return nil }
        let scale = min(1, coverSize / max(image.size.width, image.size.height, 1))
        let size = CGSize(width: (image.size.width * scale).rounded(), height: (image.size.height * scale).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let resized = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
        return resized.jpegData(compressionQuality: 0.8)
    }

    nonisolated static func name(of data: Data) -> String {
        SHA256.hash(data: data).prefix(16).map { String(format: "%02x", $0) }.joined()
    }
}
