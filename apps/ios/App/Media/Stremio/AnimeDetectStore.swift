import Foundation
import MediaCore
import Observation

/// Which Stremio titles are anime (`docs/stremio-anime-detect.md`): `AnimeDetect`'s steps with ani.zip and AniList
/// asked one title at a time, the answers kept on disk by IMDb id (anime 30 days, not anime 1 day, failures never).
@MainActor
@Observable
final class AnimeDetectStore {
    static let shared = AnimeDetectStore()

    private struct Entry: Codable {
        var ids: AnimeDetect.IDs?
        var savedAt: Date
        var days: Int

        var fresh: Bool {
            Date().timeIntervalSince(savedAt) < Double(days) * 86400
        }
    }

    private var entries: [String: Entry]
    @ObservationIgnored private let file: URL?
    @ObservationIgnored private var running: [String: Task<AnimeDetect.Detection, Never>] = [:]
    /// The last lookup queued: the next one waits for it (one detection in flight per app).
    @ObservationIgnored private var tail: Task<Void, Never>?

    init(file: URL? = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
        .appendingPathComponent("anime-detect-v2.json")) {
        self.file = file
        let stored = file.flatMap { try? Data(contentsOf: $0) }
            .flatMap { try? JSONDecoder().decode([String: Entry].self, from: $0) } ?? [:]
        entries = stored.filter(\.value.fresh)
    }

    /// The cached answer, when there is a fresh one.
    func cached(_ imdbID: String?) -> AnimeDetect.Detection? {
        guard let imdbID, let entry = entries[imdbID], entry.fresh else { return nil }
        return entry.ids.map(AnimeDetect.Detection.anime) ?? .notAnime
    }

    /// The card label's question: known to be anime.
    func isAnime(_ imdbID: String?) -> Bool {
        cached(imdbID)?.ids != nil
    }

    func detect(_ title: AnimeDetect.Title) async -> AnimeDetect.Detection {
        if let early = AnimeDetect.beforeLookup(title) {
            return early
        }
        if let cached = cached(title.imdbID) {
            return cached
        }
        if let task = running[title.imdbID] {
            return await task.value
        }
        let previous = tail
        let task = Task { () -> AnimeDetect.Detection in
            await previous?.value
            return await Self.lookup(title)
        }
        running[title.imdbID] = task
        tail = Task { _ = await task.value }
        let detection = await task.value
        running[title.imdbID] = nil
        if let days = detection.cacheDays {
            entries[title.imdbID] = Entry(ids: detection.ids, savedAt: Date(), days: days)
            save()
        }
        return detection
    }

    /// Adding to the library: the detection, waited for at most `AnimeOnAdd.wait` (it goes on in the background
    /// after that, and its answer is cached).
    func planForAdding(_ title: AnimeDetect.Title) async -> AnimeOnAdd.Plan {
        AnimeOnAdd.plan(await AnimeOnAdd.awaitAtMost(AnimeOnAdd.wait) { await self.detect(title) })
    }

    /// A catalog card's title (no country there); only cards with an animation genre are worth a lookup.
    static func title(_ item: StremioMetaPreview) -> AnimeDetect.Title? {
        guard item.id.hasPrefix("tt"), item.type == "series" || item.type == "movie" else { return nil }
        return AnimeDetect.Title(
            imdbID: item.id,
            isMovie: item.type == "movie",
            name: item.name,
            year: AnimeDetect.year(item.releaseInfo),
            genres: item.genres,
            country: nil
        )
    }

    /// Looks up the cards with an animation genre in the background (cached, one at a time).
    func detectCards(_ items: [StremioMetaPreview]) async {
        let worth = items.compactMap(Self.title).filter { title in
            title.genres.contains { ["animation", "anime"].contains($0.lowercased()) } && cached(title.imdbID) == nil
        }
        for title in worth.prefix(20) {
            guard !Task.isCancelled else { return }
            _ = await detect(title)
        }
    }

    private func save() {
        guard let file, let data = try? JSONEncoder().encode(entries) else { return }
        try? data.write(to: file, options: .atomic)
    }

    // MARK: Lookups

    private nonisolated static let timeout: TimeInterval = 10

    private nonisolated static func lookup(_ title: AnimeDetect.Title) async -> AnimeDetect.Detection {
        let aniZip = await aniZip(imdbID: title.imdbID)
        if let decided = AnimeDetect.afterAniZip(title, aniZip) {
            return decided
        }
        let failed = if case .failed = aniZip { true } else { false }
        return await AnimeDetect.afterAniList(title, aniZipFailed: failed, aniList(search: title.name))
    }

    private nonisolated static func aniZip(imdbID: String) async -> AnimeDetect.Answer<[String: Any]> {
        var components = URLComponents(string: "https://api.ani.zip/mappings")
        components?.queryItems = [URLQueryItem(name: "imdb_id", value: imdbID)]
        guard let url = components?.url else { return .failed }
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let status = (response as? HTTPURLResponse)?.statusCode else { return .failed }
        if status == 404 {
            return .notFound
        }
        guard status == 200, let body = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return .failed
        }
        return .found(body)
    }

    private nonisolated static func aniList(search: String) async -> AnimeDetect.Answer<[AnimeDetect.Candidate]> {
        guard let url = URL(string: "https://graphql.anilist.co") else { return .failed }
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let body: [String: Any] = ["query": AnimeDetect.anilistQuery, "variables": ["search": search]]
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let page = (json["data"] as? [String: Any])?["Page"] as? [String: Any],
              let media = page["media"] as? [Any] else { return .failed }
        return .found(media.compactMap { ($0 as? [String: Any]).flatMap(AnimeDetect.candidate) })
    }
}
