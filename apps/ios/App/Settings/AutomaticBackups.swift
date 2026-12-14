import Foundation
import MangaData
import Observation
import os

/// J2K's automatic backups (`BackupCreatorJob`): every few hours, into a folder, keeping the newest
/// few. The folder is one the user picks (iCloud Drive, so backups sync and restore anywhere) or,
/// by default, the app's Documents folder, which shows in the Files app.
@MainActor
@Observable
final class AutomaticBackups {
    private static let logger = Logger(subsystem: "Tachiyomi", category: "backup")
    @ObservationIgnored private let defaults: UserDefaults

    /// J2K's choices: off, every 6 or 12 hours, daily, weekly.
    nonisolated static let intervals = [0, 6, 12, 24, 168]
    /// J2K's maximum backups choices.
    nonisolated static let slotRange = 1 ... 5

    /// Hours between automatic backups; 0 turns them off. J2K default 12.
    var interval: Int {
        didSet { defaults.set(interval, forKey: Keys.interval) }
    }

    /// How many backups to keep. J2K default 2.
    var slots: Int {
        didSet { defaults.set(slots, forKey: Keys.slots) }
    }

    private(set) var lastBackup: Date?
    private(set) var lastError: String?
    /// When the last automatic backup failed.
    private(set) var lastErrorDate: Date?
    @ObservationIgnored private var isBackingUp = false
    private(set) var folderName: String

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        interval = defaults.object(forKey: Keys.interval) as? Int ?? 12
        slots = defaults.object(forKey: Keys.slots) as? Int ?? 2
        lastBackup = (defaults.object(forKey: Keys.last) as? Double).map(Date.init(timeIntervalSince1970:))
        folderName = "On this iPhone"
        folderName = (try? resolveFolder())?.lastPathComponent ?? "On this iPhone"
    }

    /// The interval as stored, for scheduling background work without an instance.
    nonisolated static func storedInterval(_ defaults: UserDefaults = .standard) -> Int {
        defaults.object(forKey: Keys.interval) as? Int ?? 12
    }

    /// When the next automatic backup is due, or nil when they are off.
    var nextBackup: Date? {
        guard interval > 0 else { return nil }
        return (lastBackup ?? Date()).addingTimeInterval(Double(interval) * 3600)
    }

    var usesPickedFolder: Bool {
        defaults.data(forKey: Keys.folder) != nil
    }

    enum Keys {
        static let interval = "backup_interval"
        static let slots = "backup_slots"
        static let last = "last_auto_backup_timestamp"
        static let folder = "backup_folder_bookmark"
    }

    // MARK: Folder

    /// `Documents/Backups`, visible in Files → On My iPhone → Tachiyomi.
    static var localFolder: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Backups")
    }

    /// Remembers a folder the user picked (for example in iCloud Drive).
    func setFolder(_ url: URL?) {
        guard let url else {
            defaults.removeObject(forKey: Keys.folder)
            folderName = "On this iPhone"
            return
        }
        let access = url.startAccessingSecurityScopedResource()
        defer {
            if access {
                url.stopAccessingSecurityScopedResource()
            }
        }
        if let bookmark = try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) {
            defaults.set(bookmark, forKey: Keys.folder)
            folderName = url.lastPathComponent
        }
    }

    /// The picked folder (re-resolved from its bookmark), or nil for the local folder.
    private func resolveFolder() throws -> URL? {
        guard let bookmark = defaults.data(forKey: Keys.folder) else { return nil }
        var stale = false
        let url = try URL(resolvingBookmarkData: bookmark, options: [], relativeTo: nil, bookmarkDataIsStale: &stale)
        if stale {
            setFolder(url)
        }
        return url
    }

    /// Runs `body` with the backup folder open for reading and writing.
    private func withFolder<T>(_ body: (URL) throws -> T) throws -> T {
        if let picked = try resolveFolder() {
            let access = picked.startAccessingSecurityScopedResource()
            defer {
                if access {
                    picked.stopAccessingSecurityScopedResource()
                }
            }
            return try body(picked)
        }
        let local = Self.localFolder
        try FileManager.default.createDirectory(at: local, withIntermediateDirectories: true)
        return try body(local)
    }

    // MARK: Backups

    /// Backups in the folder, newest first.
    func backups() -> [URL] {
        (try? withFolder { folder in
            let files = try FileManager.default.contentsOfDirectory(
                at: folder,
                includingPropertiesForKeys: [.contentModificationDateKey]
            )
            return files.filter { Self.isBackup($0) }.sorted { $0.lastPathComponent > $1.lastPathComponent }
        }) ?? []
    }

    /// Reads a file: inside the backup folder through the folder's access, otherwise through the
    /// file's own (a file picked in the system picker).
    func read(_ url: URL) throws -> Data {
        if let data = try? withFolder({ _ in try Data(contentsOf: url) }) {
            return data
        }
        let access = url.startAccessingSecurityScopedResource()
        defer {
            if access {
                url.stopAccessingSecurityScopedResource()
            }
        }
        return try Data(contentsOf: url)
    }

    static func isBackup(_ url: URL) -> Bool {
        url.pathExtension == "tachibk" || url.lastPathComponent.hasSuffix(".proto.gz")
    }

    /// Writes a backup now and prunes old ones beyond `slots`. Returns the file written.
    @discardableResult
    func backUpNow(app: AppModel) async throws -> URL {
        let names = Dictionary(app.sources.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        // Streamed to a temporary file first (the library is never held whole), then moved in.
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent(Backup.fileName())
        try await app.database.writeBackup(
            to: temporary, sourceNames: names, media: NovelBackupPreferences.options(app: app)
        )
        defer { try? FileManager.default.removeItem(at: temporary) }
        let written = try withFolder { folder in
            let file = folder.appendingPathComponent(Backup.fileName())
            if FileManager.default.fileExists(atPath: file.path) {
                try FileManager.default.removeItem(at: file)
            }
            try FileManager.default.copyItem(at: temporary, to: file)
            let existing = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            for old in Self.toPrune(existing, keep: max(slots, 1)) {
                try? FileManager.default.removeItem(at: old)
            }
            return file
        }
        lastBackup = Date()
        lastError = nil
        defaults.set(lastBackup?.timeIntervalSince1970, forKey: Keys.last)
        return written
    }

    /// Backs up if automatic backups are on and the interval has passed. Called on launch, when
    /// the app comes back or goes to the background, and from background refresh.
    func backUpIfDue(app: AppModel, now: Date = Date()) async {
        guard !isBackingUp, Self.isDue(interval: interval, last: lastBackup, now: now) else { return }
        isBackingUp = true
        defer { isBackingUp = false }
        do {
            try await backUpNow(app: app)
        } catch {
            lastError = error.localizedDescription
            lastErrorDate = Date()
            Self.logger.error("Automatic backup failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    nonisolated static func isDue(interval: Int, last: Date?, now: Date = Date()) -> Bool {
        guard interval > 0 else { return false }
        guard let last else { return true }
        return now.timeIntervalSince(last) >= Double(interval) * 3600
    }

    /// Our backups beyond the newest `keep`, by name (names sort by date). Other files are left alone.
    nonisolated static func toPrune(_ files: [URL], keep: Int) -> [URL] {
        let ours = files.filter { $0.lastPathComponent.hasPrefix("tachiyomi_") && $0.pathExtension == "tachibk" }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
        return Array(ours.dropFirst(keep))
    }
}
