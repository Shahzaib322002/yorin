import Foundation

/// Where the TV keeps things. tvOS may purge everything except about 500 KB of `UserDefaults`, so the library
/// (a cache of the cloud copy) and caches sit in Caches, settings stay in `UserDefaults` and tokens in the Keychain.
enum TVStorage {
    static let hadLibraryKey = "tv_had_library"
    static let noticeDismissedKey = "tv_purge_notice_dismissed"
    static let setupDoneKey = "tv_setup_done"
    static let installIDKey = "tv_install_id"

    static func databaseURL() throws -> URL {
        let folder = try FileManager.default
            .url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("Yorin", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent("tachiyomi.sqlite")
    }
}
