import Foundation
import MangaData
import NovelCore
import Observation

/// AniList, MyAnimeList and (for books) Hardcover for novels: search and bind a novel to an entry, change status,
/// progress and score, and
/// send chapters read (forward only, `NovelTrackRules`). The row in `novel_track` is always saved first; a send that
/// fails is reported and the next read or edit sends the current state again, as on Android.
@MainActor
@Observable
final class NovelTrackingManager {
    static let trackers: [TrackerID] = [.aniList, .myAnimeList, .hardcover]

    /// The trackers of a novel's sheet in order: a book lists Hardcover first, any other novel AniList first.
    static func trackers(for kind: NovelKind) -> [TrackerID] {
        NovelTrackRules.trackerOrder(trackers.map(\.rawValue), kind: kind).compactMap(TrackerID.init(rawValue:))
    }

    /// Goes up whenever a row changes, for the sheet and the title page's tile.
    private(set) var revision = 0
    /// The last failed send, shown in the sheet: tracker name and message.
    private(set) var failures: [String: String] = [:]

    @ObservationIgnored let database: AppDatabase
    @ObservationIgnored private weak var tracking: TrackingManager?

    init(database: AppDatabase, tracking: TrackingManager) {
        self.database = database
        self.tracking = tracking
    }

    func isLoggedIn(_ tracker: TrackerID) -> Bool {
        tracking?.isLoggedIn(tracker) ?? false
    }

    func bump() {
        revision += 1
    }

    func failure(novelID: Int64, trackerID: Int) -> String? {
        failures["\(novelID)/\(trackerID)"]
    }

    func tracks(novelID: Int64) async -> [NovelTrackRecord] {
        await (try? database.novelTracks(novelID: novelID)) ?? []
    }

    // MARK: Tracker calls

    func search(_ query: String, on tracker: TrackerID) async throws -> [TrackerMedia] {
        guard let tracking else { throw TrackerError.notLoggedIn }
        switch tracker {
        case .aniList: return try await tracking.aniListCall { try await $0.novelSearch(query) }
        case .myAnimeList: return try await tracking.myAnimeList { try await $0.novelSearch(query) }
        case .hardcover:
            return try await hardcover { try await $0.search(query) }.map { hit in
                TrackerMedia(
                    tracker: .hardcover, id: hit.remoteID, title: hit.title, cover: hit.cover, format: "Book",
                    status: nil, chapters: nil, summary: hit.summary, url: hit.url, year: hit.year
                )
            }
        default: return []
        }
    }

    /// The user's entry for a novel id, nil when it isn't on their list.
    func findEntry(remoteID: Int64, on tracker: TrackerID, total: Int = 0) async throws -> RemoteAnimeEntry? {
        guard let tracking else { throw TrackerError.notLoggedIn }
        switch tracker {
        case .aniList:
            guard let userID = tracking.aniListUserID else { throw TrackerError.notLoggedIn }
            return try await tracking.aniListCall { try await $0.novelEntry(mediaID: remoteID, userID: userID) }
        case .myAnimeList:
            return try await tracking.myAnimeList { try await $0.novelEntry(mediaID: remoteID) }
        case .hardcover:
            return try await hardcover { try await $0.entry(remoteID: remoteID, total: total) }
                .map(Self.remoteEntry)
        default:
            return nil
        }
    }

    /// Adds or updates; returns the row as saved (the list id filled in).
    func save(_ track: NovelTrackRecord) async throws -> NovelTrackRecord {
        guard let tracking else { throw TrackerError.notLoggedIn }
        var track = track
        switch TrackerID(rawValue: track.trackerID) {
        case .aniList:
            track.libraryID = try await tracking.aniListCall { try await $0.saveNovel(track) }.listID
        case .myAnimeList:
            let saved = try await tracking.myAnimeList { try await $0.updateNovel(track) }
            track.status = saved.listStatus.rawValue
            track.lastChapterRead = Double(saved.chaptersRead)
        case .hardcover:
            // Hardcover keeps pages: the chapter total of the novel (as it is now) converts them.
            let chapters = await (try? database.novelChapters(novelID: track.novelID).count) ?? 0
            track.totalChapters = chapters > 0 ? chapters : track.totalChapters
            let input = HardcoverTrack(
                remoteID: track.remoteID, libraryID: track.libraryID, status: track.status,
                progress: track.lastChapterRead, total: track.totalChapters, score: track.score
            )
            track.libraryID = try await hardcover { try await $0.save(input) }.libraryID
        default:
            throw TrackerError.api("This tracker has no novel lists.")
        }
        return track
    }

    func list(on tracker: TrackerID) async throws -> [RemoteAnimeEntry] {
        guard let tracking else { throw TrackerError.notLoggedIn }
        switch tracker {
        case .aniList:
            guard let userID = tracking.aniListUserID else { throw TrackerError.notLoggedIn }
            return try await tracking.aniListCall { try await $0.novelList(userID: userID) }
        case .myAnimeList:
            return try await tracking.myAnimeList { try await $0.novelList() }
        case .hardcover:
            return try await hardcover { try await $0.list() }.map(Self.remoteEntry)
        default:
            throw TrackerError.api("Importing a list works with AniList, MyAnimeList and Hardcover.")
        }
    }

    private func remoteRemove(_ track: NovelTrackRecord) async throws {
        guard let tracking else { throw TrackerError.notLoggedIn }
        switch TrackerID(rawValue: track.trackerID) {
        case .aniList:
            if let listID = track.libraryID {
                try await tracking.aniListCall { try await $0.remove(listID: listID) }
            }
        case .myAnimeList:
            try await tracking.myAnimeList { try await $0.removeNovel(mediaID: track.remoteID) }
        case .hardcover:
            let input = HardcoverTrack(
                remoteID: track.remoteID, libraryID: track.libraryID, status: track.status,
                progress: track.lastChapterRead, total: track.totalChapters, score: track.score
            )
            try await hardcover { try await $0.delete(input) }
        default:
            break
        }
    }

    /// One Hardcover call: a rejected token logs out and marks the login expired, as the other trackers do.
    private func hardcover<Result>(_ call: (HardcoverAPI) async throws -> Result) async throws -> Result {
        guard let tracking, tracking.hardcover.isLoggedIn else { throw TrackerError.notLoggedIn }
        do {
            return try await call(tracking.hardcover.api)
        } catch HardcoverError.unauthorized {
            tracking.expireLogin(.hardcover)
            throw TrackerError.loginExpired(.hardcover)
        } catch HardcoverError.rateLimited {
            throw TrackerError.rateLimited(.hardcover, retryAfter: nil)
        }
    }

    /// A Hardcover shelf row as the entry the other trackers give.
    static func remoteEntry(_ entry: HardcoverEntry) -> RemoteAnimeEntry {
        RemoteAnimeEntry(
            tracker: .hardcover, remoteID: entry.remoteID, animeID: entry.remoteID, libraryID: entry.libraryID,
            title: entry.title, progress: entry.progress, totalEpisodes: entry.total,
            status: AnimeStatus(rawValue: entry.status) ?? .watching, score: entry.score,
            startDate: entry.startDate, finishDate: 0, updatedAt: entry.updatedAt, url: entry.url, cover: entry.cover
        )
    }

    // MARK: Binding

    /// Binds the novel to a tracker entry: takes the user's list entry if there is one (and sends chapters read here
    /// that it doesn't have), otherwise adds it as Reading at the chapters read here, or Plan to read.
    @discardableResult
    func bind(_ media: TrackerMedia, novelID: Int64) async throws -> NovelTrackRecord {
        let now = Millis.now
        let chapters = await (try? database.novelChapters(novelID: novelID)) ?? []
        let local = NovelTrackRules.localProgress(chapters)
        // Hardcover's chapter total is the novel's own count (it converts pages through it).
        let total = media.tracker == .hardcover ? chapters.count : media.chapters ?? 0
        var track: NovelTrackRecord
        if let existing = try await findEntry(remoteID: media.id, on: media.tracker, total: total) {
            track = Self.record(existing, novelID: novelID, tracker: media.tracker)
            if local > Int(track.lastChapterRead),
               let ahead = NovelTrackRules.onChapterRead(track, chapter: local, now: now) {
                track = ahead
                try await database.saveNovelTrack(track)
                track = await (try? save(track)) ?? track
            }
        } else {
            track = NovelTrackRules.fresh(
                novelID: novelID, trackerID: media.tracker.rawValue, remoteID: media.id, title: media.title,
                total: total, url: media.url, localProgress: local, now: now
            )
            track = try await save(track)
        }
        try await database.saveNovelTrack(track)
        let provider = switch media.tracker {
        case .aniList: "anilist"
        case .hardcover: "hardcover"
        default: "mal"
        }
        var ids = [provider: String(media.id)]
        if let malID = media.malID {
            ids["mal"] = String(malID)
        }
        let known = await (try? database.novelExternalIDs(novelID: novelID)) ?? [:]
        try? await database.setNovelExternalIDs(novelID: novelID, known.merging(ids) { mine, _ in mine })
        failures["\(novelID)/\(track.trackerID)"] = nil
        bump()
        return track
    }

    func remove(_ track: NovelTrackRecord, fromTracker: Bool) async throws {
        if fromTracker {
            try await remoteRemove(track)
        }
        try await database.deleteNovelTrack(novelID: track.novelID, trackerID: track.trackerID)
        failures["\(track.novelID)/\(track.trackerID)"] = nil
        bump()
    }

    // MARK: Editing and sending

    /// A change from the sheet: saved here, then sent.
    func update(_ track: NovelTrackRecord) async {
        _ = try? await database.saveNovelTrack(track)
        bump()
        await push(track)
    }

    /// Sends one row; a failure is kept for the sheet.
    @discardableResult
    func push(_ track: NovelTrackRecord) async -> Bool {
        guard let tracker = TrackerID(rawValue: track.trackerID), isLoggedIn(tracker) else { return false }
        let key = "\(track.novelID)/\(track.trackerID)"
        do {
            let saved = try await save(track)
            if saved.libraryID != track.libraryID {
                _ = try? await database.saveNovelTrack(saved)
            }
            failures[key] = nil
            bump()
            return true
        } catch {
            failures[key] = error.localizedDescription
            bump()
            return false
        }
    }

    /// A chapter was read: every tracker the novel is bound to and that is logged in moves forward when this chapter
    /// is further than the tracker's.
    func chapterRead(novelID: Int64, number: Double) async {
        guard tracking?.options.autoUpdateTrack ?? true,
              let chapter = NovelTrackRules.trackerChapter(number) else { return }
        for track in await tracks(novelID: novelID) {
            guard let tracker = TrackerID(rawValue: track.trackerID), isLoggedIn(tracker),
                  let next = NovelTrackRules.onChapterRead(track, chapter: chapter, now: .now) else { continue }
            _ = try? await database.saveNovelTrack(next)
            await push(next)
        }
    }

    /// The furthest of several chapters marked read at once.
    func chaptersRead(novelID: Int64, numbers: [Double]) async {
        guard tracking?.options.trackMarkedAsRead ?? false, let furthest = numbers.max() else { return }
        await chapterRead(novelID: novelID, number: furthest)
    }

    // MARK: Rows

    /// The local row for a tracker's entry.
    static func record(_ entry: RemoteAnimeEntry, novelID: Int64, tracker: TrackerID) -> NovelTrackRecord {
        var track = NovelTrackRecord(
            novelID: novelID, trackerID: tracker.rawValue, remoteID: entry.remoteID, title: entry.title
        )
        track.libraryID = entry.libraryID
        track.lastChapterRead = Double(entry.progress)
        track.totalChapters = entry.totalEpisodes
        track.status = entry.status.rawValue
        track.score = max(0, entry.score)
        track.remoteURL = entry.url
        track.startDate = max(0, entry.startDate)
        track.finishDate = max(0, entry.finishDate)
        track.isPrivate = entry.isPrivate
        return track
    }
}
