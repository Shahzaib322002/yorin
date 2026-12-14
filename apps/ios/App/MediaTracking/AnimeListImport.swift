import Foundation
import MangaData
import MediaCore
import MediaRuntime
import Observation

/// Matching an imported tracker entry to a source's search results. Pure, for tests.
enum AnimeImportLogic {
    struct Candidate: Hashable {
        let sourceID: Int64
        let item: MediaItem
    }

    /// Below this, an entry is listed as unmatched rather than guessed.
    static let threshold = 85

    /// Results that could be the entry, best first: title score at least `threshold` (the entry's titles against
    /// each item's title and English title) and, when both years are known, a start year within one. Earlier
    /// sources win ties. The MyAnimeList id check comes after, from the source's detail.
    static func ranked(for entry: RemoteAnimeEntry, among candidates: [Candidate]) -> [(Candidate, Int)] {
        let scored = candidates.compactMap { candidate -> (Candidate, Int)? in
            if let year = entry.year, let itemYear = candidate.item.year.flatMap({ Int($0.prefix(4)) }),
               abs(year - itemYear) > 1 {
                return nil
            }
            let score = TitleSimilarity.score(
                title: entry.title,
                alternatives: entry.altTitles,
                remoteTitle: candidate.item.title,
                remoteAlternatives: [candidate.item.englishTitle].compactMap(\.self)
            )
            return score >= threshold ? (candidate, score) : nil
        }
        // Swift's sort is stable, so earlier sources keep winning ties.
        return scored.sorted { $0.1 > $1.1 }
    }

    /// Whether the source's MyAnimeList id agrees with the entry's; unknown on either side passes.
    static func malAgrees(entry: RemoteAnimeEntry, sourceMalID: Int?) -> Bool {
        guard let sourceMalID, let malID = entry.malID else { return true }
        return Int64(sourceMalID) == malID
    }

    /// The external ids an entry carries.
    static func externalIDs(_ entry: RemoteAnimeEntry) -> [String: String] {
        var ids: [String: String] = [:]
        switch entry.tracker {
        case .aniList:
            ids["anilist"] = String(entry.remoteID)
            if let mal = entry.malID {
                ids["mal"] = String(mal)
            }
        case .myAnimeList:
            ids["mal"] = String(entry.remoteID)
        default:
            break
        }
        return ids
    }
}

/// What the import needs from the app; the live one searches the installed anime sources and writes the media
/// tables.
struct AnimeImportService {
    var list: @MainActor (TrackerID) async throws -> [RemoteAnimeEntry]
    /// A media entry already carrying one of the entry's ids.
    var existing: @MainActor (RemoteAnimeEntry) async -> Int64?
    var sources: @MainActor () async -> [Int64]
    var search: @MainActor (Int64, String) async throws -> [MediaItem]
    /// The source detail's MyAnimeList id for a result, nil when it gives none.
    var malID: @MainActor (Int64, String) async -> Int?
    /// Creates the media entry for a match; returns its id.
    var create: @MainActor (RemoteAnimeEntry, AnimeImportLogic.Candidate) async throws -> Int64
    /// Puts the entry in its library category and saves its tracker row.
    var link: @MainActor (RemoteAnimeEntry, Int64) async throws -> Void
}

/// "Track your library" → Anime: imports an AniList or MyAnimeList anime list into the media library's
/// Watching / Plan to watch / Completed / On hold / Dropped, matching each entry to an installed source by title.
@MainActor
@Observable
final class AnimeListImporter {
    enum Phase: Equatable {
        case idle
        case loading
        case importing(done: Int, total: Int)
        case finished
    }

    private(set) var phase: Phase = .idle
    private(set) var added: [String] = []
    private(set) var alreadyThere = 0
    /// Dropped entries, which aren't imported.
    private(set) var skippedDropped = 0
    private(set) var unmatched: [RemoteAnimeEntry] = []
    var error: String?
    @ObservationIgnored private var task: Task<Void, Never>?

    var isRunning: Bool {
        if case .importing = phase {
            return true
        }
        return phase == .loading
    }

    func start(_ tracker: TrackerID, service: AnimeImportService) {
        task?.cancel()
        task = Task { await run(tracker, service: service) }
    }

    func cancel() {
        task?.cancel()
        task = nil
        phase = .finished
    }

    func run(_ tracker: TrackerID, service: AnimeImportService) async {
        phase = .loading
        added = []
        unmatched = []
        alreadyThere = 0
        skippedDropped = 0
        error = nil
        let entries: [RemoteAnimeEntry]
        do {
            entries = try await service.list(tracker)
        } catch {
            self.error = error.localizedDescription
            phase = .idle
            return
        }
        let sources = await service.sources()
        for (index, entry) in entries.enumerated() {
            guard !Task.isCancelled else { break }
            phase = .importing(done: index, total: entries.count)
            guard entry.status != .dropped else {
                skippedDropped += 1
                continue
            }
            do {
                if let mediaID = await service.existing(entry) {
                    try await service.link(entry, mediaID)
                    alreadyThere += 1
                    continue
                }
                var candidates: [AnimeImportLogic.Candidate] = []
                for sourceID in sources {
                    let items = await (try? service.search(sourceID, entry.title)) ?? []
                    candidates += items.prefix(10).map { AnimeImportLogic.Candidate(sourceID: sourceID, item: $0) }
                }
                guard let match = await verifiedMatch(entry, candidates: candidates, service: service) else {
                    unmatched.append(entry)
                    continue
                }
                let mediaID = try await service.create(entry, match)
                try await service.link(entry, mediaID)
                added.append(entry.title)
            } catch {
                unmatched.append(entry)
            }
        }
        phase = .finished
        MediaModeStore.shared.libraryChanged()
    }

    /// The best of the top three results whose MyAnimeList id agrees with the entry's (when both are known).
    private func verifiedMatch(
        _ entry: RemoteAnimeEntry,
        candidates: [AnimeImportLogic.Candidate],
        service: AnimeImportService
    ) async -> AnimeImportLogic.Candidate? {
        for (candidate, _) in AnimeImportLogic.ranked(for: entry, among: candidates).prefix(3) {
            let sourceMalID = entry.malID == nil ? nil : await service.malID(candidate.sourceID, candidate.item.url)
            if AnimeImportLogic.malAgrees(entry: entry, sourceMalID: sourceMalID) {
                return candidate
            }
        }
        return nil
    }
}
