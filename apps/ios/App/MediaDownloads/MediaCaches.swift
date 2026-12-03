import Foundation

/// The media caches and their limits: images (covers, banners, stills, the shared `URLCache` of `ImageLoader`),
/// show info (AniList and ani.zip answers) and Stremio (catalogs, meta, streams). The answer caches are trimmed to
/// their limits at every start, oldest files first; the image cache keeps its own limit (read at launch).
/// Downloads are never part of any cache.
enum MediaCaches {
    enum Kind: CaseIterable {
        case images, info, stremio

        var folders: [String] {
            switch self {
            case .images: ["covers"]
            case .info: ["anizip", "anilist-catalog"]
            case .stremio: ["stremio"]
            }
        }
    }

    static var cachesRoot: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
    }

    static func folders(_ kind: Kind, root: URL = cachesRoot) -> [URL] {
        kind.folders.map { root.appendingPathComponent($0, isDirectory: true) }
    }

    static func size(_ kind: Kind, root: URL = cachesRoot) -> Int64 {
        folders(kind, root: root).reduce(0) { $0 + MediaDownloadCenter.size(of: $1) }
    }

    static func totalSize(root: URL = cachesRoot) -> Int64 {
        Kind.allCases.reduce(0) { $0 + size($1, root: root) }
    }

    /// Deletes the oldest files under `folders` until they fit in `limit` bytes. Returns the bytes removed.
    @discardableResult
    static func trim(_ folders: [URL], to limit: Int64) -> Int64 {
        var files: [CachedFile] = []
        let keys: [URLResourceKey] = [
            .contentModificationDateKey,
            .totalFileAllocatedSizeKey,
            .fileSizeKey,
            .isRegularFileKey,
        ]
        for folder in folders {
            guard let enumerator = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: keys)
            else { continue }
            for case let url as URL in enumerator {
                guard let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true
                else { continue }
                let size = Int64(values.totalFileAllocatedSize ?? values.fileSize ?? 0)
                files.append(CachedFile(url: url, size: size, date: values.contentModificationDate ?? .distantPast))
            }
        }
        var total = files.reduce(0) { $0 + $1.size }
        var removed: Int64 = 0
        for file in files.sorted(by: { $0.date < $1.date }) where total > limit {
            if (try? FileManager.default.removeItem(at: file.url)) != nil {
                total -= file.size
                removed += file.size
            }
        }
        return removed
    }

    /// The answer caches down to their limits, off the main thread.
    static func trimAtLaunch(defaults: UserDefaults = .standard) {
        let info = Int64(stored(defaults, MediaDownloadSettings.Keys.infoCache, fallback: 50)) << 20
        let stremio = Int64(stored(defaults, MediaDownloadSettings.Keys.stremioCache, fallback: 25)) << 20
        Task.detached(priority: .background) {
            trim(folders(.info), to: info)
            trim(folders(.stremio), to: stremio)
        }
    }

    /// Clear media cache: empties all three (downloads are kept).
    static func clearAll() async {
        await ImageLoader.shared.clear()
        await Task.detached {
            for kind in [Kind.info, .stremio] {
                for folder in folders(kind) {
                    let contents = (try? FileManager.default.contentsOfDirectory(
                        at: folder,
                        includingPropertiesForKeys: nil
                    )) ?? []
                    for file in contents {
                        try? FileManager.default.removeItem(at: file)
                    }
                }
            }
        }.value
    }

    private static func stored(_ defaults: UserDefaults, _ key: String, fallback: Int) -> Int {
        let value = defaults.integer(forKey: key)
        return value > 0 ? value : fallback
    }
}

private struct CachedFile {
    var url: URL
    var size: Int64
    var date: Date
}
