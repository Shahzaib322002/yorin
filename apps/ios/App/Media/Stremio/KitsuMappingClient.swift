import Foundation
import MediaCore

/// Kitsu's mappings API (AniList/MAL id → Kitsu id) for anime add-on streams (`docs/stremio-anime.md`). Answers are
/// cached on disk for 30 days ("no mapping" for a day); after a 429 or 5xx Kitsu is left alone for 10 minutes, and
/// one lookup per id runs at a time.
actor KitsuMappingClient {
    static let shared = KitsuMappingClient()

    private let directory: URL?
    private let session: URLSession
    private var pausedUntil = Date.distantPast
    private var running: [String: Task<AnimeStremio.KitsuEntry?, Never>] = [:]

    init(directory: URL? = KitsuMappingClient.defaultDirectory, session: URLSession = TrackerHTTP.session) {
        self.directory = directory
        self.session = session
    }

    static var defaultDirectory: URL? {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("kitsu-mappings", isDirectory: true)
    }

    /// The Kitsu entry for an AniList id, else a MAL id; nil when neither maps.
    func entry(anilist: Int64?, mal: Int64?) async -> AnimeStremio.KitsuEntry? {
        if let anilist, let entry = await entry(site: .anilist, id: anilist) {
            return entry
        }
        if let mal {
            return await entry(site: .mal, id: mal)
        }
        return nil
    }

    private func entry(site: AnimeStremio.Site, id: Int64) async -> AnimeStremio.KitsuEntry? {
        let key = "\(site == .anilist ? "anilist" : "mal")-\(id)"
        if let task = running[key] {
            return await task.value
        }
        let task = Task { await self.lookUp(site: site, id: id, key: key) }
        running[key] = task
        let value = await task.value
        running[key] = nil
        return value
    }

    private func lookUp(site: AnimeStremio.Site, id: Int64, key: String, now: Date = Date()) async
        -> AnimeStremio.KitsuEntry? {
        let file = directory?.appendingPathComponent("\(key).json")
        var stale: Data?
        if let file, let data = try? Data(contentsOf: file),
           let attributes = try? FileManager.default.attributesOfItem(atPath: file.path),
           let modified = attributes[.modificationDate] as? Date {
            let entry = AnimeStremio.parseKitsuMapping(data)
            let maxAge = entry == nil ? AnimeStremio.missMaxAge : AnimeStremio.mappingMaxAge
            if now.timeIntervalSince(modified) < maxAge {
                return entry
            }
            stale = data
        }
        guard now >= pausedUntil, let url = URL(string: AnimeStremio.kitsuMappingURL(site: site, id: id)) else {
            return stale.flatMap(AnimeStremio.parseKitsuMapping)
        }
        var request = URLRequest(url: url, timeoutInterval: 10)
        request.setValue(AnimeStremio.kitsuAccept, forHTTPHeaderField: "Accept")
        guard let (data, response) = try? await session.data(for: request),
              let status = (response as? HTTPURLResponse)?.statusCode else {
            return stale.flatMap(AnimeStremio.parseKitsuMapping)
        }
        if status == 429 || status >= 500 {
            pausedUntil = now.addingTimeInterval(AnimeStremio.kitsuPause)
        }
        guard status == 200 else { return stale.flatMap(AnimeStremio.parseKitsuMapping) }
        if let file, let directory {
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try? data.write(to: file, options: .atomic)
        }
        return AnimeStremio.parseKitsuMapping(data)
    }
}
