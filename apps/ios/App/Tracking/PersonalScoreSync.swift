import Foundation
import MangaData
import SwiftUI

/// A tracker's score scale, as its entries store `TrackRecord.score`: MyAnimeList 0–10 whole
/// numbers, Kitsu 0–10 in halves (sent as ratingTwenty), MangaUpdates 1.0–10.0, AniList the
/// raw 0–100 snapped to the user's score format. 0 is "no score" everywhere.
enum TrackerScoreScale: Equatable, Sendable {
    case myAnimeList
    case kitsu
    case mangaUpdates
    case aniList(AniListScoreFormat)

    /// Nil for trackers without score support here.
    init?(_ tracker: TrackerID, aniListFormat: AniListScoreFormat) {
        switch tracker {
        case .myAnimeList, .trakt, .simkl: self = .myAnimeList
        case .kitsu: self = .kitsu
        case .mangaUpdates: self = .mangaUpdates
        case .aniList: self = .aniList(aniListFormat)
        default: return nil
        }
    }

    /// A personal 1–10 score in the tracker's stored units; no score is 0.
    func trackerScore(_ personal: Int?) -> Double {
        guard let personal else { return 0 }
        let clamped = min(max(personal, 1), 10)
        switch self {
        case .myAnimeList, .kitsu, .mangaUpdates:
            return Double(clamped)
        case let .aniList(format):
            // The nearest score the format can show, never "no score" (POINT_3 has nothing near 10).
            let target = Double(clamped * 10)
            let choices = (1 ..< format.choices.count).map(format.score(forIndex:))
            return choices.min { abs($0 - target) < abs($1 - target) } ?? target
        }
    }

    /// A stored tracker score as a personal 1–10 score, or nil when the tracker has none.
    func personalScore(_ trackerScore: Double) -> Int? {
        guard trackerScore > 0 else { return nil }
        let tenths = switch self {
        case .myAnimeList, .kitsu, .mangaUpdates: trackerScore
        case .aniList: trackerScore / 10
        }
        return min(max(Int(tenths.rounded()), 1), 10)
    }

    /// Whether the tracker already holds the personal score, as close as its scale allows.
    func matches(personal: Int?, trackerScore: Double) -> Bool {
        abs(self.trackerScore(personal) - trackerScore) < ScoreSyncLogic.tolerance
    }
}

/// What the score sync last knew: when the personal score last changed, and each tracker's
/// score when the two were last in step (pushed, pulled or seen equal).
struct ScoreSyncLedger: Codable, Equatable, Sendable {
    struct Seen: Codable, Equatable, Sendable {
        var score: Double
        var at: Millis
    }

    /// Keyed by series key.
    var localChanged: [String: Millis] = [:]
    /// Keyed by `seenKey`.
    var seen: [String: Seen] = [:]

    static func seenKey(_ series: SeriesKey, tracker: Int) -> String {
        "\(series.rawValue)\n\(tracker)"
    }
}

/// What to do with one tracker entry's score during the two-way sync.
enum ScoreSyncDecision: Equatable {
    /// Same score on both sides.
    case inSync
    /// Leave both as they are (no known change on either side).
    case keep
    /// Take the tracker's score as the personal score.
    case takeTracker(Int)
    /// The personal score changed since the last sync and the tracker hasn't got it: send it.
    case pushLocal
}

/// The conflict rule. Pure, for tests.
enum ScoreSyncLogic {
    static let tolerance = 0.001

    /// With no personal score, the tracker's is taken. A tracker score that changed since the
    /// last sync wins unless the personal score also changed since then; the tracker gives no
    /// time for its change, only that it came after the last sync, so a personal change made
    /// after that sync counts as the newer one and is sent instead. A tracker that dropped its
    /// score never clears the personal one. Personal scores from before the sync existed (no
    /// change time, nothing seen) are left alone rather than sent unasked.
    static func decide(
        personal: Int?,
        localChangedAt: Millis?,
        trackerScore: Double,
        seen: ScoreSyncLedger.Seen?,
        scale: TrackerScoreScale
    ) -> ScoreSyncDecision {
        if scale.matches(personal: personal, trackerScore: trackerScore) {
            return .inSync
        }
        let remote = scale.personalScore(trackerScore)
        guard personal != nil else { return remote.map(ScoreSyncDecision.takeTracker) ?? .inSync }
        let trackerChanged = seen.map { abs($0.score - trackerScore) >= tolerance } ?? false
        let localChangedSinceSync = localChangedAt.map { changed in seen.map { changed > $0.at } ?? true } ?? false
        if trackerChanged, !localChangedSinceSync, let remote {
            return .takeTracker(remote)
        }
        return localChangedSinceSync ? .pushLocal : .keep
    }
}

/// The switch and the ledger, in the defaults (this device's view; ratings sync on their own).
@MainActor
final class ScoreSyncStore {
    static let shared = ScoreSyncStore()

    enum Keys {
        static let enabled = "tracker_sync_personal_score"
        static let ledger = "tracker_personal_score_ledger"
    }

    private let defaults: UserDefaults
    private(set) var ledger: ScoreSyncLedger

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        ledger = PersonalStore.decode(defaults.string(forKey: Keys.ledger)) ?? ScoreSyncLedger()
    }

    /// "Sync my score with trackers"; on unless turned off. Only acts with a tracker logged in.
    var enabled: Bool {
        defaults.object(forKey: Keys.enabled) as? Bool ?? true
    }

    func localChanged(_ series: SeriesKey) -> Millis? {
        ledger.localChanged[series.rawValue]
    }

    func seen(_ series: SeriesKey, tracker: Int) -> ScoreSyncLedger.Seen? {
        ledger.seen[ScoreSyncLedger.seenKey(series, tracker: tracker)]
    }

    func markLocalChange(_ series: SeriesKey, at time: Millis) {
        ledger.localChanged[series.rawValue] = time
        save()
    }

    func markSeen(_ series: SeriesKey, tracker: Int, score: Double, at time: Millis) {
        ledger.seen[ScoreSyncLedger.seenKey(series, tracker: tracker)] = .init(score: score, at: time)
        save()
    }

    private func save() {
        defaults.set(PersonalStore.encode(ledger), forKey: Keys.ledger)
    }
}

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
