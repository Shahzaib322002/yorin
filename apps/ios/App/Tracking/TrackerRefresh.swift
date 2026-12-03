import Foundation
import MangaData
import os

/// What happens when a tracker is further along than the chapters read here.
enum TrackerReadSyncMode: String, CaseIterable, Identifiable {
    /// The manga page and tracking sheet offer it; library updates leave it for them.
    case ask
    /// Marked read right away, during library updates too.
    case always
    /// Left alone.
    case never

    var id: String {
        rawValue
    }

    var title: String {
        switch self {
        case .ask: "Ask"
        case .always: "Always"
        case .never: "Never"
        }
    }
}

/// How a tracker's copy of an entry and the local copy combine on refresh, as J2K's
/// `refreshTracking` with one difference: local progress the tracker hasn't seen yet (a sync
/// that failed offline) is kept and sent, rather than overwritten.
enum TrackMerge {
    struct Result: Equatable {
        /// What to store locally.
        var merged: TrackRecord
        /// What to send to the tracker because local progress is further along, or nil when the
        /// tracker is up to date. Nothing else is ever sent back by a refresh.
        var push: TrackRecord?

        /// Whether storing `merged` changes anything.
        func changes(_ local: TrackRecord) -> Bool {
            merged != local
        }
    }

    /// The tracker wins for status, score, dates and the chapter count; progress is the further
    /// of the two. Local-only fields (row and manga IDs) and anything the tracker left empty
    /// (title, link, list ID, a date or chapter count it doesn't know) keep the local value.
    nonisolated static func merge(local: TrackRecord, remote: TrackRecord) -> Result {
        var merged = remote
        merged.id = local.id
        merged.mangaID = local.mangaID
        merged.syncID = local.syncID
        if merged.title.isEmpty {
            merged.title = local.title
        }
        if merged.trackingURL.isEmpty {
            merged.trackingURL = local.trackingURL
        }
        if merged.libraryID == nil {
            merged.libraryID = local.libraryID
        }
        if merged.totalChapters <= 0 {
            merged.totalChapters = local.totalChapters
        }
        if merged.startDate == 0 {
            merged.startDate = local.startDate
        }
        if merged.finishDate == 0 {
            merged.finishDate = local.finishDate
        }
        guard local.lastChapterRead > remote.lastChapterRead,
              let push = TrackingManager.progressed(merged, chapter: local.lastChapterRead) else {
            return Result(merged: merged, push: nil)
        }
        return Result(merged: push, push: push)
    }
}

/// Whether to mark local chapters read because a tracker is further along.
enum TrackerReadDecision: Equatable {
    case nothing
    /// Mark these chapters read now.
    case markRead(progress: Double, chapterIDs: [Int64])
    /// Offer it on the manga page or tracking sheet.
    case ask(progress: Double, count: Int)

    /// `interactive` is false during library updates, where Ask means "leave it for the manga
    /// page" rather than a prompt. `dismissedProgress` is the progress the user last said no to;
    /// they're asked again only once a tracker moves past it.
    nonisolated static func decide(
        mode: TrackerReadSyncMode,
        chapters: [ChapterRecord],
        tracks: [TrackRecord],
        dismissedProgress: Double?,
        interactive: Bool
    ) -> TrackerReadDecision {
        guard mode != .never,
              let behind = TrackingOptions.readBehind(chapters: chapters, tracks: tracks) else { return .nothing }
        switch mode {
        case .always:
            return .markRead(progress: behind.progress, chapterIDs: behind.chapterIDs)
        case .ask:
            guard interactive, behind.progress > (dismissedProgress ?? 0) else { return .nothing }
            return .ask(progress: behind.progress, count: behind.chapterIDs.count)
        case .never:
            return .nothing
        }
    }

    /// The tracker with the furthest progress, to name in the prompt.
    nonisolated static func leader(_ tracks: [TrackRecord]) -> TrackerID? {
        tracks.max { $0.lastChapterRead < $1.lastChapterRead }.flatMap { TrackerID(rawValue: $0.syncID) }
    }
}

/// Caps how many requests run at once per tracker and spaces out their starts, so refreshing a
/// whole library stays inside AniList's 90 a minute and doesn't hammer the others.
actor TrackerRequestLimiter {
    let maxConcurrent: Int
    let spacing: Duration
    private var running: [Int: Int] = [:]
    private var waiting: [Int: [CheckedContinuation<Void, Never>]] = [:]
    private var nextStart: [Int: ContinuousClock.Instant] = [:]

    init(maxConcurrent: Int = 2, spacing: Duration = .milliseconds(700)) {
        self.maxConcurrent = max(maxConcurrent, 1)
        self.spacing = spacing
    }

    /// Waits for a free slot for `key` (a tracker ID), then for its turn to start.
    func acquire(_ key: Int) async {
        if running[key, default: 0] < maxConcurrent {
            running[key, default: 0] += 1
        } else {
            // `release` hands its slot straight to the first waiter.
            await withCheckedContinuation { waiting[key, default: []].append($0) }
        }
        guard spacing > .zero else { return }
        let now = ContinuousClock.now
        let start = max(now, nextStart[key] ?? now)
        nextStart[key] = start + spacing
        if start > now {
            try? await Task.sleep(until: start, clock: .continuous)
        }
    }

    func release(_ key: Int) {
        if var queue = waiting[key], !queue.isEmpty {
            let next = queue.removeFirst()
            waiting[key] = queue
            next.resume()
        } else {
            running[key] = max(running[key, default: 1] - 1, 0)
        }
    }
}

/// Pulls tracker entries and merges them into the local ones. The network, the tracker calls
/// and the database are passed in, so tests run it against fakes.
@MainActor
final class TrackRefresher {
    typealias Fetch = @MainActor (TrackRecord) async throws -> TrackRecord?
    typealias Push = @MainActor (TrackRecord) async throws -> Void
    typealias Save = @MainActor (TrackRecord) async -> Void

    struct Report: Equatable {
        /// Every entry as stored after the refresh, changed or not.
        var tracks: [TrackRecord] = []
        /// Entries whose local copy changed.
        var changed = 0
        /// Trackers sent local progress they were behind on.
        var pushed: [TrackerID] = []
        /// Trackers whose login was rejected during the refresh.
        var expired: Set<TrackerID> = []
        /// Trackers that failed for another reason.
        var failed: Set<TrackerID> = []
    }

    /// After this many failures in a row a tracker is skipped for the rest of the run, so a
    /// tracker that's down doesn't cost a timeout per manga.
    static let failureLimit = 3
    private static let logger = Logger(subsystem: "Tachiyomi", category: "tracking")

    private let limiter: TrackerRequestLimiter
    private let isAvailable: @MainActor (TrackerID) -> Bool
    private let fetch: Fetch
    private let push: Push
    private let save: Save
    private var failuresInARow: [TrackerID: Int] = [:]

    init(
        limiter: TrackerRequestLimiter,
        isAvailable: @escaping @MainActor (TrackerID) -> Bool,
        fetch: @escaping Fetch,
        push: @escaping Push,
        save: @escaping Save
    ) {
        self.limiter = limiter
        self.isAvailable = isAvailable
        self.fetch = fetch
        self.push = push
        self.save = save
    }

    private enum Outcome {
        case unchanged(TrackRecord)
        case updated(TrackRecord, pushed: Bool)
        case expired(TrackRecord, TrackerID)
        case failed(TrackRecord, TrackerID)
    }

    /// Refreshes the entries, at most the limiter's count at a time per tracker.
    func refresh(_ tracks: [TrackRecord]) async -> Report {
        // One task per entry, all on the main actor (as the library updater's per-source tasks);
        // the limiter decides how many talk to each tracker at once.
        let tasks = tracks.map { track in Task { await self.refreshOne(track) } }
        var outcomes: [Outcome] = []
        await withTaskCancellationHandler {
            for task in tasks {
                await outcomes.append(task.value)
            }
        } onCancel: {
            for task in tasks {
                task.cancel()
            }
        }
        var report = Report()
        for outcome in outcomes {
            switch outcome {
            case let .unchanged(track):
                report.tracks.append(track)
            case let .updated(track, pushed):
                report.tracks.append(track)
                report.changed += 1
                if pushed, let tracker = TrackerID(rawValue: track.syncID) {
                    report.pushed.append(tracker)
                }
            case let .expired(track, tracker):
                report.tracks.append(track)
                report.expired.insert(tracker)
            case let .failed(track, tracker):
                report.tracks.append(track)
                report.failed.insert(tracker)
            }
        }
        return report
    }

    private func refreshOne(_ local: TrackRecord) async -> Outcome {
        guard let tracker = TrackerID(rawValue: local.syncID), tracker.isAvailable else { return .unchanged(local) }
        await limiter.acquire(tracker.rawValue)
        let outcome = await refreshAcquired(local, tracker: tracker)
        await limiter.release(tracker.rawValue)
        return outcome
    }

    private func refreshAcquired(_ local: TrackRecord, tracker: TrackerID) async -> Outcome {
        // Checked after waiting for the slot: an earlier request may have found the login expired.
        guard !Task.isCancelled, isAvailable(tracker),
              failuresInARow[tracker, default: 0] < Self.failureLimit else { return .unchanged(local) }
        do {
            guard let remote = try await fetch(local) else {
                // Not on the tracker's list any more: keep the local copy, send nothing.
                return .unchanged(local)
            }
            failuresInARow[tracker] = 0
            let result = TrackMerge.merge(local: local, remote: remote)
            guard result.changes(local) else { return .unchanged(local) }
            await save(result.merged)
            if let pushed = result.push {
                do {
                    try await push(pushed)
                } catch {
                    // Kept locally with its progress, so the next refresh tries again.
                    return classify(error, track: result.merged, tracker: tracker)
                        ?? .updated(result.merged, pushed: false)
                }
            }
            return .updated(result.merged, pushed: result.push != nil)
        } catch {
            return classify(error, track: local, tracker: tracker) ?? .unchanged(local)
        }
    }

    /// Sorts a failure; nil when it isn't one worth reporting (cancelled, or logged out meanwhile).
    private func classify(_ error: Error, track: TrackRecord, tracker: TrackerID) -> Outcome? {
        switch error {
        case TrackerError.loginExpired:
            failuresInARow[tracker] = Self.failureLimit
            return .expired(track, tracker)
        case TrackerError.notLoggedIn, is CancellationError:
            return nil
        default:
            failuresInARow[tracker, default: 0] += 1
            // The tracker's name only: messages can echo request details.
            Self.logger.notice("Refreshing a \(tracker.name, privacy: .public) entry failed")
            return .failed(track, tracker)
        }
    }
}
