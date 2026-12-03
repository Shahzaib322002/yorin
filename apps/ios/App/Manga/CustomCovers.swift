import Foundation
import MangaData
import Observation
import UIKit

/// J2K's custom covers (`CoverCache.customCoverCacheDir`): a cover the user picked, kept per
/// manga ID apart from the source's, so refreshes leave it alone and "Reset" brings the
/// source's back. Kept in Application Support (iOS may purge Caches; J2K keeps them in its
/// external files folder for the same reason).
///
/// Screens show `MangaRecord.coverURL`, which points at the file with a version that changes
/// whenever the cover does: the image cache is keyed by URL, so a new cover is never served
/// from memory under the old one.
@MainActor
@Observable
final class CustomCovers {
    static let shared = CustomCovers()

    enum Failure: LocalizedError {
        case notAnImage
        case notInLibrary

        var errorDescription: String? {
            switch self {
            case .notAnImage: "That file is not an image."
            case .notInLibrary: "Add the manga to your library to change its cover."
            }
        }
    }

    let directory: URL
    /// Manga with a custom cover, each with a version that changes when the cover is replaced.
    private(set) var versions: [Int64: Int64] = [:]
    /// For folder sync: when each manga's cover was last set or reset, and the name of its synced
    /// copy once there is one.
    @ObservationIgnored private(set) var syncLog: [Int64: CoverSyncEntry] = [:]

    init(directory: URL = CustomCovers.defaultDirectory) {
        self.directory = directory
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        reload()
        syncLog = (try? Data(contentsOf: syncLogFile))
            .flatMap { try? JSONDecoder().decode([Int64: CoverSyncEntry].self, from: $0) } ?? [:]
    }

    nonisolated static var defaultDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("covers/custom", isDirectory: true)
    }

    /// Reads which covers exist from the folder; versions start at the files' modification times.
    func reload() {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey]
        )) ?? []
        versions = Dictionary(files.compactMap { file -> (Int64, Int64)? in
            guard let id = Int64(file.lastPathComponent) else { return nil }
            let date = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            return (id, Int64((date ?? .distantPast).timeIntervalSince1970 * 1000))
        }, uniquingKeysWith: max)
    }

    func file(for mangaID: Int64) -> URL {
        directory.appendingPathComponent(String(mangaID))
    }

    func hasCover(_ mangaID: Int64?) -> Bool {
        mangaID.map { versions[$0] != nil } ?? false
    }

    /// The custom cover's URL for the image loader, or nil when the manga has none.
    func url(for mangaID: Int64?) -> String? {
        guard let mangaID, let version = versions[mangaID] else { return nil }
        return file(for: mangaID).absoluteString + "?v=\(version)"
    }

    /// Whether the manga's cover may be changed: J2K allows it for library and local manga.
    static func canChange(_ manga: MangaRecord) -> Bool {
        manga.favorite || manga.source == LocalSource.sourceID
    }

    /// Saves image bytes (any format UIKit reads) as the manga's cover
    /// (J2K's `setCustomCoverToCache`).
    func set(_ data: Data, mangaID: Int64) throws {
        try write(data, mangaID: mangaID)
        logChange(CoverSyncEntry(changedAt: Self.now, name: nil), mangaID: mangaID)
    }

    private func write(_ data: Data, mangaID: Int64) throws {
        guard UIImage(data: data) != nil else { throw Failure.notAnImage }
        let previous = url(for: mangaID)
        try data.write(to: file(for: mangaID), options: .atomic)
        versions[mangaID] = max(Self.now, (versions[mangaID] ?? 0) + 1)
        forget(previous)
    }

    /// The reader's "Set as cover" (J2K's page long-press menu): the page's image bytes become
    /// the cover of a library or local manga.
    func setCover(_ data: Data, for manga: MangaRecord) throws {
        guard let id = manga.id, Self.canChange(manga) else { throw Failure.notInLibrary }
        try set(data, mangaID: id)
    }

    /// Removes the custom cover, so the source's shows again (J2K's `deleteCustomCover`).
    func reset(mangaID: Int64) {
        remove(mangaID: mangaID)
        logChange(CoverSyncEntry(changedAt: Self.now, name: nil), mangaID: mangaID)
    }

    private func remove(mangaID: Int64) {
        let previous = url(for: mangaID)
        try? FileManager.default.removeItem(at: file(for: mangaID))
        versions[mangaID] = nil
        forget(previous)
    }

    // MARK: Sync

    private static var now: Int64 {
        Int64(Date().timeIntervalSince1970 * 1000)
    }

    private var syncLogFile: URL {
        // Not a number, so `reload` never takes it for a cover.
        directory.appendingPathComponent(".sync.json")
    }

    /// Records a change for sync; the log is small (one entry per manga ever given a cover).
    func logChange(_ entry: CoverSyncEntry, mangaID: Int64) {
        syncLog[mangaID] = entry
        if let data = try? JSONEncoder().encode(syncLog) {
            try? data.write(to: syncLogFile, options: .atomic)
        }
    }

    /// Another device's cover: `data` is the synced copy itself, so its name stays its hash here.
    func applySynced(_ data: Data?, name: String?, changedAt: Int64, mangaID: Int64) throws {
        if let data {
            try write(data, mangaID: mangaID)
        } else {
            remove(mangaID: mangaID)
        }
        logChange(CoverSyncEntry(changedAt: changedAt, name: name), mangaID: mangaID)
    }

    /// Copies a cover to another manga, as J2K's migration does with its custom covers.
    func copy(from source: Int64, to target: Int64) throws {
        guard hasCover(source) else { return }
        try set(Data(contentsOf: file(for: source)), mangaID: target)
    }

    private func forget(_ url: String?) {
        guard let url else { return }
        Task { await ImageLoader.shared.forget(url) }
    }
}

/// When a custom cover last changed (milliseconds) and the name of its copy in the sync folder:
/// nil until it has been published, and for a reset cover.
struct CoverSyncEntry: Codable, Hashable {
    var changedAt: Int64
    var name: String?
}

@MainActor
extension MangaRecord {
    /// The cover to show: the user's custom cover when there is one, else the source's.
    var coverURL: String? {
        CustomCovers.shared.url(for: id) ?? thumbnailURL
    }
}
