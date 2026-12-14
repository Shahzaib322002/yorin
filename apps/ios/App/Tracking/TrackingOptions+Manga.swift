import Foundation
import MangaData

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
