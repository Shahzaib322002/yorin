import Foundation
import MangaData
import SwiftUI

extension TrackingManager {
    func scoreScale(_ tracker: TrackerID) -> TrackerScoreScale? {
        TrackerScoreScale(tracker, aniListFormat: aniListScoreFormat)
    }

    /// Outgoing: the user set or cleared the personal score on the series page. Sends it to
    /// every logged-in tracker the series is linked to, in each one's scale.
    func personalScoreChanged(_ manga: MangaRecord, app: AppModel, store: ScoreSyncStore = .shared) async {
        let key = SeriesKey(manga)
        store.markLocalChange(key, at: Millis.now)
        guard store.enabled, let mangaID = manga.id, TrackerID.mangaTrackers.contains(where: isLoggedIn) else { return }
        let tracks = await (try? app.database.tracks(mangaID: mangaID)) ?? []
        await pushPersonalScore(PersonalStore.shared.rating(key).score, series: key, tracks: tracks, app: app)
    }

    /// Incoming: after a refresh pulled these entries, applies the conflict rule per series.
    /// Called from the two-way sync with the refreshed entries, which hold the trackers' scores.
    func syncPersonalScores(_ tracks: [TrackRecord], app: AppModel, store: ScoreSyncStore = .shared) async {
        guard store.enabled else { return }
        for (mangaID, linked) in Dictionary(grouping: tracks, by: \.mangaID) {
            guard !Task.isCancelled else { return }
            guard let manga = try? await app.database.manga(id: mangaID) else { continue }
            await syncPersonalScore(SeriesKey(manga), tracks: linked, app: app, store: store)
        }
    }

    private func syncPersonalScore(
        _ key: SeriesKey,
        tracks: [TrackRecord],
        app: AppModel,
        store: ScoreSyncStore
    ) async {
        let personalStore = PersonalStore.shared
        let now = Millis.now
        var toPush: [TrackRecord] = []
        var took: Int?
        for track in tracks {
            guard let tracker = TrackerID(rawValue: track.syncID), isLoggedIn(tracker),
                  let scale = scoreScale(tracker) else { continue }
            let decision = ScoreSyncLogic.decide(
                personal: personalStore.rating(key).score,
                localChangedAt: store.localChanged(key),
                trackerScore: track.score,
                seen: store.seen(key, tracker: track.syncID),
                scale: scale
            )
            switch decision {
            case .inSync, .keep:
                store.markSeen(key, tracker: track.syncID, score: track.score, at: now)
            case let .takeTracker(score):
                var rating = personalStore.rating(key)
                rating.score = score
                personalStore.setRating(rating, for: key)
                store.markLocalChange(key, at: now)
                store.markSeen(key, tracker: track.syncID, score: track.score, at: now)
                took = track.syncID
            case .pushLocal:
                toPush.append(track)
            }
        }
        // A score taken from one tracker goes on to the others, so they all agree.
        if let took {
            toPush = tracks.filter { $0.syncID != took }
        }
        if !toPush.isEmpty {
            await pushPersonalScore(personalStore.rating(key).score, series: key, tracks: toPush, app: app)
        }
    }

    /// Sends `score` to each entry's tracker unless it already has it, through the normal
    /// entry update. A failure leaves the ledger as it was, so the next sync sends it again.
    private func pushPersonalScore(_ score: Int?, series: SeriesKey, tracks: [TrackRecord], app: AppModel) async {
        let store = ScoreSyncStore.shared
        var changed = false
        for track in tracks {
            guard let tracker = TrackerID(rawValue: track.syncID), isLoggedIn(tracker),
                  let scale = scoreScale(tracker) else { continue }
            let target = scale.trackerScore(score)
            if abs(track.score - target) < ScoreSyncLogic.tolerance {
                store.markSeen(series, tracker: track.syncID, score: target, at: Millis.now)
                continue
            }
            var updated = track
            updated.score = target
            do {
                _ = try await update(updated, app: app)
                store.markSeen(series, tracker: track.syncID, score: target, at: Millis.now)
                changed = true
            } catch {
                // Kept for the next sync; errors can echo request details, so nothing is logged.
                continue
            }
        }
        if changed {
            trackRevision += 1
        }
    }
}

/// The Tracking page's "Sync my score with trackers" switch.
struct ScoreSyncToggle: View {
    @AppStorage(ScoreSyncStore.Keys.enabled) private var enabled = true

    var body: some View {
        Toggle("Sync my score with trackers", isOn: $enabled)
            .accessibilityIdentifier("sync-personal-score")
    }
}
