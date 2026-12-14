import Foundation
import MangaCore
import MangaData
import Observation

// Batch migration (Mihon's `MigrationListScreen`): many library series from one source are searched on the chosen
// target sources in priority order, a few at a time; each gets the first good title match, which the user can
// change or skip, and then every matched series is migrated with the same options.

/// How a search result's title is compared with the series being migrated, after Mihon's `BaseSmartSearchEngine`:
/// normalised Levenshtein similarity on cleaned titles, with 0.4 as the lowest acceptable score.
enum MigrationTitleMatch {
    static let threshold = 0.4

    /// Lowercased, text in brackets dropped, punctuation turned into spaces, spaces collapsed.
    static func clean(_ title: String) -> String {
        let lowered = title.lowercased()
        var depth = 0
        var kept = ""
        for character in lowered {
            if "([{<".contains(character) {
                depth += 1
            } else if ")]}>".contains(character) {
                depth = max(0, depth - 1)
            } else if depth == 0 {
                kept.append(character)
            }
        }
        // A title that is mostly brackets ("[Oneshot] (x)") keeps its text instead.
        let base = kept.trimmingCharacters(in: .whitespaces).count <= 2 ? lowered : kept
        let spaced = String(base.map { $0.isLetter || $0.isNumber ? $0 : " " })
        return spaced.split(separator: " ").joined(separator: " ")
    }

    /// 1 for equal strings, 0 for nothing in common.
    static func similarity(_ lhs: String, _ rhs: String) -> Double {
        let left = Array(lhs)
        let right = Array(rhs)
        let longest = max(left.count, right.count)
        guard longest > 0 else { return 1 }
        return 1 - Double(levenshtein(left, right)) / Double(longest)
    }

    /// The score of a candidate title against the series' title: the better of the raw and cleaned comparisons.
    static func score(_ title: String, candidate: String) -> Double {
        let raw = similarity(title.lowercased(), candidate.lowercased())
        let cleaned = similarity(clean(title), clean(candidate))
        return max(raw, cleaned)
    }

    /// The best-scoring candidate at or above the threshold; ties keep the source's order.
    static func best<T>(for title: String, in candidates: [T], title candidateTitle: (T) -> String) -> T? {
        var best: (item: T, score: Double)?
        for candidate in candidates {
            let value = score(title, candidate: candidateTitle(candidate))
            if value >= threshold, value > (best?.score ?? -1) {
                best = (candidate, value)
            }
        }
        return best?.item
    }

    private static func levenshtein(_ lhs: [Character], _ rhs: [Character]) -> Int {
        if lhs.isEmpty {
            return rhs.count
        }
        if rhs.isEmpty {
            return lhs.count
        }
        var previous = Array(0 ... rhs.count)
        var current = [Int](repeating: 0, count: rhs.count + 1)
        for (row, left) in lhs.enumerated() {
            current[0] = row + 1
            for (column, right) in rhs.enumerated() {
                current[column + 1] = min(
                    previous[column + 1] + 1,
                    current[column] + 1,
                    previous[column] + (left == right ? 0 : 1)
                )
            }
            swap(&previous, &current)
        }
        return previous[rhs.count]
    }
}

/// A match for one series: the target manga (already in the database), its source and, once counted, its chapters.
struct BatchMigrationCandidate: Equatable {
    var manga: MangaRecord
    var sourceID: Int64
    var sourceName: String
    var chapters: ChapterSummary?
}

/// The batch's state, apart from the network: one item per series, what its search found, whether the user skipped
/// it, and how its migration went.
struct BatchMigrationQueue: Equatable {
    enum Search: Equatable {
        case waiting
        case searching
        case found(BatchMigrationCandidate)
        case notFound
    }

    enum Outcome: Equatable {
        case pending
        case migrating
        case migrated
        case failed(String)
    }

    struct Item: Identifiable, Equatable {
        let manga: MangaRecord
        var search: Search = .waiting
        var skipped = false
        var outcome: Outcome = .pending

        var id: Int64 {
            manga.id ?? 0
        }

        var candidate: BatchMigrationCandidate? {
            if case let .found(candidate) = search {
                return candidate
            }
            return nil
        }

        /// Matched, not skipped, and not migrated yet.
        var isReady: Bool {
            candidate != nil && !skipped && outcome != .migrated
        }
    }

    struct Summary: Equatable {
        var migrated = 0
        var skipped = 0
        var failed = 0
    }

    private(set) var items: [Item]

    init(manga: [MangaRecord]) {
        var seen = Set<Int64>()
        items = manga.filter { $0.id.map { seen.insert($0).inserted } ?? false }.map { Item(manga: $0) }
    }

    var total: Int {
        items.count
    }

    /// Series whose search has finished.
    var searched: Int {
        items.count { $0.search != .waiting && $0.search != .searching }
    }

    var found: Int {
        items.count { $0.candidate != nil }
    }

    var isSearching: Bool {
        items.contains { $0.search == .waiting || $0.search == .searching }
    }

    /// What "Migrate all" works through.
    var ready: [Item] {
        items.filter(\.isReady)
    }

    var isMigrating: Bool {
        items.contains { $0.outcome == .migrating }
    }

    /// Once a run is over: what went over, what was left out (skipped or no match), what failed.
    var summary: Summary {
        var summary = Summary()
        for item in items {
            switch item.outcome {
            case .migrated: summary.migrated += 1
            case .failed: summary.failed += 1
            case .pending, .migrating: summary.skipped += 1
            }
        }
        return summary
    }

    var failedIDs: [Int64] {
        items.filter {
            if case .failed = $0.outcome {
                true
            } else {
                false
            }
        }.map(\.id)
    }

    func item(_ id: Int64) -> Item? {
        items.first { $0.id == id }
    }

    /// The next series waiting for its search, marked as searching.
    mutating func startNextSearch() -> Item? {
        guard let index = items.firstIndex(where: { $0.search == .waiting }) else { return nil }
        items[index].search = .searching
        return items[index]
    }

    mutating func setResult(_ id: Int64, _ candidate: BatchMigrationCandidate?) {
        update(id) { $0.search = candidate.map(Search.found) ?? .notFound }
    }

    /// A match the user picked by hand; it un-skips the series.
    mutating func choose(_ id: Int64, _ candidate: BatchMigrationCandidate) {
        update(id) {
            $0.search = .found(candidate)
            $0.skipped = false
            if case .failed = $0.outcome {
                $0.outcome = .pending
            }
        }
    }

    mutating func setChapters(_ id: Int64, _ chapters: ChapterSummary?) {
        update(id) { item in
            guard case var .found(candidate) = item.search else { return }
            candidate.chapters = chapters
            item.search = .found(candidate)
        }
    }

    mutating func setSkipped(_ id: Int64, _ skipped: Bool) {
        update(id) { $0.skipped = skipped }
    }

    /// Searches still waiting go back to "no match" (Cancel during the search).
    mutating func stopSearching() {
        for index in items.indices where items[index].search == .waiting || items[index].search == .searching {
            items[index].search = .notFound
        }
    }

    mutating func setOutcome(_ id: Int64, _ outcome: Outcome) {
        update(id) { $0.outcome = outcome }
    }

    /// Migrations interrupted by Cancel go back to pending.
    mutating func resetInterrupted() {
        for index in items.indices where items[index].outcome == .migrating {
            items[index].outcome = .pending
        }
    }

    /// Failed series become pending again, ready for another "Migrate all".
    mutating func retryFailed() {
        for index in items.indices {
            if case .failed = items[index].outcome {
                items[index].outcome = .pending
            }
        }
    }

    private mutating func update(_ id: Int64, _ change: (inout Item) -> Void) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        change(&items[index])
    }
}

/// Runs a batch: the searches (a few series at a time, each going through the target sources in order and taking the
/// first good title match) and then the migrations. The network and the database come in as closures, so the flow is
/// tested without either.
@MainActor
@Observable
final class BatchMigrationModel {
    struct Services {
        /// A source's first page of results for a query.
        var search: @MainActor (SourceItem, String) async throws -> [SManga]
        /// A chosen result as a database manga (only the match is stored, not every result).
        var resolve: @MainActor (SManga, Int64) async throws -> MangaRecord
        /// A match's chapters, for the row; nil when they can't be counted.
        var chapters: @MainActor (MangaRecord) async -> ChapterSummary?
        /// Migrates one series onto its match.
        var migrate: @MainActor (MangaRecord, MangaRecord) async throws -> Void
        /// Starts work that should keep running in the background for a while; returns its end.
        var backgroundActivity: @MainActor (String) -> () -> Void = { _ in {} }
    }

    enum Phase: Equatable {
        case matching
        case migrating
        case finished
    }

    /// Series searched at once.
    static let searchConcurrency = 3
    /// Series migrated at once (each fetches the match's details and chapters).
    static let migrateConcurrency = 2

    private(set) var queue: BatchMigrationQueue
    private(set) var phase: Phase = .matching
    /// Migrations finished in the current run, for the progress bar.
    private(set) var migratedInRun = 0
    private(set) var runTotal = 0
    private(set) var cancelled = false
    let sources: [SourceItem]

    @ObservationIgnored private let services: Services
    @ObservationIgnored private var searchTask: Task<Void, Never>?
    @ObservationIgnored private var migrateTask: Task<Void, Never>?

    init(manga: [MangaRecord], sources: [SourceItem], services: Services) {
        queue = BatchMigrationQueue(manga: manga)
        self.sources = sources
        self.services = services
    }

    // MARK: Searching

    /// Searches every waiting series, `concurrency` at a time. Returns when all have been searched or it is cancelled.
    func startSearching(concurrency: Int = searchConcurrency) async {
        if let searchTask {
            await searchTask.value
            return
        }
        let task = Task { await self.runSearches(concurrency: concurrency) }
        searchTask = task
        await task.value
        searchTask = nil
    }

    private func runSearches(concurrency: Int) async {
        await withTaskGroup(of: Void.self) { group in
            for _ in 0 ..< max(1, concurrency) {
                guard let next = queue.startNextSearch() else { break }
                group.addTask { await self.search(next) }
            }
            while await group.next() != nil {
                guard !Task.isCancelled, let next = queue.startNextSearch() else { continue }
                group.addTask { await self.search(next) }
            }
        }
    }

    func stopSearching() {
        searchTask?.cancel()
        queue.stopSearching()
    }

    private func search(_ item: BatchMigrationQueue.Item) async {
        let candidate = await findMatch(for: item.manga)
        guard !Task.isCancelled else { return }
        queue.setResult(item.id, candidate)
        if let candidate {
            let chapters = await services.chapters(candidate.manga)
            queue.setChapters(item.id, chapters)
        }
    }

    /// The first source, in priority order, with a result whose title matches well enough.
    func findMatch(for manga: MangaRecord) async -> BatchMigrationCandidate? {
        for source in sources where source.id != manga.source {
            guard !Task.isCancelled else { return nil }
            guard let results = try? await services.search(source, manga.title) else { continue }
            if let best = MigrationTitleMatch.best(for: manga.title, in: results, title: \.title),
               let record = try? await services.resolve(best, source.id) {
                return BatchMigrationCandidate(manga: record, sourceID: source.id, sourceName: source.name)
            }
        }
        return nil
    }

    // MARK: Changing matches

    /// A match picked by hand ("Search manually" or "Change match").
    func choose(_ id: Int64, manga: MangaRecord, source: SourceItem?) async {
        let candidate = BatchMigrationCandidate(
            manga: manga,
            sourceID: manga.source,
            sourceName: source?.name ?? ""
        )
        queue.choose(id, candidate)
        await queue.setChapters(id, services.chapters(manga))
    }

    func setSkipped(_ id: Int64, _ skipped: Bool) {
        queue.setSkipped(id, skipped)
    }

    // MARK: Migrating

    /// Migrates every ready series, `concurrency` at a time, then shows the summary. Cancel stops after the
    /// migrations already running.
    func migrateAll(concurrency: Int = migrateConcurrency) async {
        if let migrateTask {
            await migrateTask.value
            return
        }
        let ready = queue.ready.map(\.id)
        guard !ready.isEmpty else {
            phase = .finished
            return
        }
        phase = .migrating
        cancelled = false
        migratedInRun = 0
        runTotal = ready.count
        let end = services.backgroundActivity("Migrating \(ready.count) series")
        let task = Task { await self.runMigrations(ready, concurrency: concurrency) }
        migrateTask = task
        await task.value
        migrateTask = nil
        queue.resetInterrupted()
        end()
        phase = .finished
    }

    private func runMigrations(_ ids: [Int64], concurrency: Int) async {
        await withTaskGroup(of: Void.self) { group in
            var pending = ids.makeIterator()
            for _ in 0 ..< max(1, concurrency) {
                guard let next = pending.next() else { break }
                group.addTask { await self.migrate(next) }
            }
            while await group.next() != nil {
                guard !Task.isCancelled, let next = pending.next() else { continue }
                group.addTask { await self.migrate(next) }
            }
        }
    }

    private func migrate(_ id: Int64) async {
        guard !Task.isCancelled, let item = queue.item(id), let candidate = item.candidate, item.isReady else { return }
        queue.setOutcome(id, .migrating)
        do {
            try await services.migrate(item.manga, candidate.manga)
            queue.setOutcome(id, .migrated)
        } catch is CancellationError {
            queue.setOutcome(id, .pending)
        } catch {
            queue.setOutcome(id, .failed(error.localizedDescription))
        }
        migratedInRun += 1
    }

    func cancelMigration() {
        cancelled = true
        migrateTask?.cancel()
    }

    /// Back to the list with the failures pending again, to fix their matches or run "Migrate all" again.
    func retryFailed() {
        queue.retryFailed()
        phase = .matching
    }

    /// Back to the list after the summary.
    func backToList() {
        phase = .matching
    }
}
