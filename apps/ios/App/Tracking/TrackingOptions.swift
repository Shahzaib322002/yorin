import Foundation
import MangaData
import Observation

/// The Tracking page's switches. J2K's keys where J2K has the option, so they match Android.
@MainActor
@Observable
final class TrackingOptions {
    enum Keys {
        /// J2K's `Keys.autoUpdateTrack`.
        static let autoUpdateTrack = "pref_auto_update_manga_sync_key"
        /// J2K's `Keys.trackMarkedAsRead`.
        static let trackMarkedAsRead = "track_marked_as_read"
        /// Aidoku's "sync history from trackers" as an on/off switch; read once to carry an
        /// older choice over to `readSyncMode`.
        static let syncReadFromTrackers = "tracker_sync_read_chapters"
        /// Ask, always or never mark chapters read when a tracker is further along.
        static let readSyncMode = "tracker_read_sync_mode"
        /// Tachiyomi's `auto_update_trackers`: refresh linked entries during library updates.
        static let refreshOnLibraryUpdate = "auto_update_trackers"
    }

    @ObservationIgnored private let defaults: UserDefaults

    /// Send progress to trackers when a chapter is finished in the reader. Default on, as J2K.
    var autoUpdateTrack: Bool {
        didSet { defaults.set(autoUpdateTrack, forKey: Keys.autoUpdateTrack) }
    }

    /// Send progress when chapters are marked read outside the reader. Default off, as J2K.
    var trackMarkedAsRead: Bool {
        didSet { defaults.set(trackMarkedAsRead, forKey: Keys.trackMarkedAsRead) }
    }

    /// What happens when a tracker is further along than the chapters read here. Default Ask:
    /// the manga page and tracking sheet offer it, never a prompt during a library update.
    var readSyncMode: TrackerReadSyncMode {
        didSet { defaults.set(readSyncMode.rawValue, forKey: Keys.readSyncMode) }
    }

    /// Pull each linked entry's status, score, progress and dates during library updates, so
    /// changes made on the tracker's website show here. Default off, as Tachiyomi.
    var refreshOnLibraryUpdate: Bool {
        didSet { defaults.set(refreshOnLibraryUpdate, forKey: Keys.refreshOnLibraryUpdate) }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        autoUpdateTrack = defaults.object(forKey: Keys.autoUpdateTrack) as? Bool ?? true
        trackMarkedAsRead = defaults.object(forKey: Keys.trackMarkedAsRead) as? Bool ?? false
        readSyncMode = defaults.string(forKey: Keys.readSyncMode).flatMap(TrackerReadSyncMode.init(rawValue:))
            // The old switch: on meant always; off meant the sheet offered it, which is Ask.
            ?? ((defaults.object(forKey: Keys.syncReadFromTrackers) as? Bool) == true ? .always : .ask)
        refreshOnLibraryUpdate = defaults.object(forKey: Keys.refreshOnLibraryUpdate) as? Bool ?? false
    }

    // MARK: Decisions (pure, for tests)

    /// The highest chapter number among chapters just marked read, per manga: what J2K's
    /// `updateTrackChapterMarkedAsRead` sends. Chapters without a number are skipped.
    nonisolated static func highestMarkedRead(_ chapters: [ChapterRecord]) -> [Int64: Double] {
        var highest: [Int64: Double] = [:]
        for chapter in chapters where chapter.chapterNumber > 0 {
            highest[chapter.mangaID] = max(highest[chapter.mangaID] ?? 0, chapter.chapterNumber)
        }
        return highest
    }

    /// When trackers are further along than the local chapters: the furthest tracker progress,
    /// and the unread chapters up to it. Nil when there's nothing to mark.
    nonisolated static func readBehind(
        chapters: [ChapterRecord],
        tracks: [TrackRecord]
    ) -> (progress: Double, chapterIDs: [Int64])? {
        let progress = tracks.map(\.lastChapterRead).max() ?? 0
        guard progress > 0 else { return nil }
        let ids = chapters
            .filter { !$0.read && $0.chapterNumber > 0 && $0.chapterNumber <= progress }
            .compactMap(\.id)
        return ids.isEmpty ? nil : (progress, ids)
    }
}

extension TrackingManager {
    /// J2K's `updateTrackChapterMarkedAsRead`: after chapters are marked read outside the reader,
    /// sends the highest one to the manga's trackers, after a short wait so several taps in a
    /// row become one update. A later, lower mark doesn't replace a pending higher one.
    func chaptersMarkedRead(_ chapters: [ChapterRecord], app: AppModel, delay: Duration = .seconds(3)) {
        guard options.trackMarkedAsRead, TrackerID.mangaTrackers.contains(where: isLoggedIn) else { return }
        for (mangaID, chapter) in TrackingOptions.highestMarkedRead(chapters) {
            if let pending = pendingMarkedRead[mangaID], pending.chapter >= chapter {
                continue
            }
            pendingMarkedRead[mangaID]?.task.cancel()
            let task = Task { [weak self] in
                try? await Task.sleep(for: delay)
                guard !Task.isCancelled, let self else { return }
                await pushProgress(mangaID: mangaID, chapterNumber: chapter, app: app)
                pendingMarkedRead[mangaID] = nil
            }
            pendingMarkedRead[mangaID] = (task, chapter)
        }
    }

    /// Marks the manga's unread chapters up to the trackers' progress as read; returns how many.
    @discardableResult
    func syncReadFromTrackers(mangaID: Int64, app: AppModel) async -> Int {
        let chapters = await (try? app.database.chapters(mangaID: mangaID)) ?? []
        let tracks = await (try? app.database.tracks(mangaID: mangaID)) ?? []
        guard let behind = TrackingOptions.readBehind(chapters: chapters, tracks: tracks) else { return 0 }
        try? await app.database.setRead(chapterIDs: behind.chapterIDs, true)
        trackRevision += 1
        return behind.chapterIDs.count
    }
}
