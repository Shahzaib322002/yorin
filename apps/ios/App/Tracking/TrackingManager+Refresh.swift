import Foundation
import MangaData

/// Two-way sync's reading half: pulls each linked entry's status, score, progress and dates from
/// its tracker (J2K's `refreshTracking`) when the manga page or tracking sheet opens, and during
/// library updates when that option is on. Then, by the Ask / Always / Never option, marks local
/// chapters read up to a tracker that's further along.
extension TrackingManager {
    /// How long a manga's refresh counts as fresh, so the page and then the sheet don't both ask.
    static let refreshInterval: TimeInterval = 60
    static let dismissedPromptsKey = "tracker_read_prompt_dismissed"

    /// The tracker's copy of an entry, or nil when it isn't on the user's list there.
    func remoteEntry(for track: TrackRecord) async throws -> TrackRecord? {
        switch TrackerID(rawValue: track.syncID) {
        case .aniList:
            guard let userID = aniListUserID else { throw TrackerError.notLoggedIn }
            return try await aniListCall { try await $0.libraryEntry(mediaID: track.mediaID, userID: userID) }
        case .myAnimeList:
            return try await refreshedMyAnimeList(track)
        case .kitsu:
            return try await refreshedKitsu(track)
        case .mangaUpdates:
            return try await mangaUpdates { try await $0.entry(for: track) }
        default:
            return nil
        }
    }

    func makeRefresher(app: AppModel) -> TrackRefresher {
        TrackRefresher(
            limiter: refreshLimiter,
            isAvailable: { [weak self] tracker in self?.isLoggedIn(tracker) ?? false },
            fetch: { [weak self] track in try await self?.remoteEntry(for: track) },
            push: { [weak self] track in _ = try await self?.update(track, app: app) },
            save: { track in _ = try? await app.database.saveTrack(track) }
        )
    }

    /// Pulls the manga's entries from the trackers it's linked to, unless that happened in the
    /// last minute (`force` skips that check). Failures keep the local copy.
    @discardableResult
    func refresh(mangaID: Int64, app: AppModel, force: Bool = false) async -> TrackRefresher.Report? {
        if !force, let last = lastRefreshed[mangaID], Date().timeIntervalSince(last) < Self.refreshInterval {
            return nil
        }
        let tracks = await (try? app.database.tracks(mangaID: mangaID)) ?? []
        let linked = tracks.filter { TrackerID(rawValue: $0.syncID).map(isLoggedIn) ?? false }
        guard !linked.isEmpty else { return nil }
        lastRefreshed[mangaID] = Date()
        let report = await makeRefresher(app: app).refresh(linked)
        if report.changed > 0 {
            trackRevision += 1
        }
        await syncPersonalScores(report.tracks, app: app)
        return report
    }

    /// The library update's part: refreshes every linked entry of these manga, then marks
    /// chapters read where the option is Always (Ask waits for the manga page). Returns how many
    /// chapters were marked.
    @discardableResult
    func refreshLibrary(mangaIDs: [Int64], app: AppModel) async -> Int {
        guard TrackerID.mangaTrackers.contains(where: isLoggedIn) else { return 0 }
        var tracks: [TrackRecord] = []
        for mangaID in mangaIDs {
            guard !Task.isCancelled else { return 0 }
            tracks += await (try? app.database.tracks(mangaID: mangaID)) ?? []
        }
        let linked = tracks.filter { TrackerID(rawValue: $0.syncID).map(isLoggedIn) ?? false }
        guard !linked.isEmpty else { return 0 }
        let report = await makeRefresher(app: app).refresh(linked)
        await syncPersonalScores(report.tracks, app: app)
        let now = Date()
        var marked = 0
        for (mangaID, refreshed) in Dictionary(grouping: report.tracks, by: \.mangaID) {
            lastRefreshed[mangaID] = now
            marked += await applyReadSync(mangaID: mangaID, tracks: refreshed, app: app, interactive: false)
        }
        if report.changed > 0 || marked > 0 {
            trackRevision += 1
        }
        return marked
    }

    // MARK: Marking read from trackers

    /// What the read-sync option says to do for this manga now.
    func readDecision(mangaID: Int64, app: AppModel, interactive: Bool) async -> TrackerReadDecision {
        let chapters = await (try? app.database.chapters(mangaID: mangaID)) ?? []
        let tracks = await (try? app.database.tracks(mangaID: mangaID)) ?? []
        return TrackerReadDecision.decide(
            mode: options.readSyncMode,
            chapters: chapters,
            tracks: tracks,
            dismissedProgress: dismissedReadPrompt(mangaID: mangaID),
            interactive: interactive
        )
    }

    /// Marks chapters read when the decision is to; returns how many.
    private func applyReadSync(mangaID: Int64, tracks: [TrackRecord], app: AppModel, interactive: Bool) async -> Int {
        let chapters = await (try? app.database.chapters(mangaID: mangaID)) ?? []
        let decision = TrackerReadDecision.decide(
            mode: options.readSyncMode,
            chapters: chapters,
            tracks: tracks,
            dismissedProgress: dismissedReadPrompt(mangaID: mangaID),
            interactive: interactive
        )
        guard case let .markRead(_, ids) = decision else { return 0 }
        try? await app.database.setRead(chapterIDs: ids, true)
        return ids.count
    }

    /// The tracker progress the user said no to for this manga, if any.
    func dismissedReadPrompt(mangaID: Int64) -> Double? {
        (defaults.dictionary(forKey: Self.dismissedPromptsKey) as? [String: Double])?[String(mangaID)]
    }

    /// "Not now": don't offer again until a tracker moves past `progress`.
    func dismissReadPrompt(mangaID: Int64, progress: Double) {
        var dismissed = defaults.dictionary(forKey: Self.dismissedPromptsKey) as? [String: Double] ?? [:]
        dismissed[String(mangaID)] = progress
        defaults.set(dismissed, forKey: Self.dismissedPromptsKey)
        trackRevision += 1
    }
}
