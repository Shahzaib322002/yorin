import Foundation
import MangaData
import MediaCore

/// The show page for a file in a shared folder: a movie-like title with one episode, the file itself.
extension MediaDetailModel {
    var isShare: Bool {
        ShareHub.current?.isShare(target.sourceID) ?? false
    }

    func loadShare(app: AppModel) async {
        loading = true
        defer { loading = false }
        do {
            guard let share = app.media.shares.share(target.sourceID) else { throw ShareHubError.removed }
            let result = try await ShareEntryStore.store(share: share, target: target, database: app.database)
            media = result.media
            if let id = result.media.id {
                episodes = try await app.database.episodes(mediaID: id)
            }
            if result.added > 0 {
                MediaModeStore.shared.libraryChanged()
            }
            error = nil
        } catch is CancellationError {
            return
        } catch {
            if media == nil || episodes.isEmpty {
                self.error = error.localizedDescription
            }
        }
        await loadInfo(app: app)
    }
}

/// Writes a share file into the media tables.
enum ShareEntryStore {
    @MainActor
    static func store(
        share: ShareRecord,
        target: MediaTarget,
        database: AppDatabase,
        now: Millis = .now
    ) async throws -> MediaUpdateStore.Result {
        let name = ShareListing.lastSegment(target.url)
        let title = target.title.isEmpty ? ShareListing.fileTitle(name) : target.title
        var saved = try await database.networkToLocalMedia(MediaRecord(
            kind: .movie,
            sourceID: target.sourceID,
            url: target.url,
            title: title
        ))
        saved.kind = .movie
        saved.description = saved.description ?? "\(share.name) · \(share.kind.name)\n\(target.url)"
        saved.initialized = true
        saved = try await database.save(saved)
        guard let id = saved.id else { return MediaUpdateStore.Result(media: saved, added: 0) }
        let row = MediaEpisodeRecord(mediaID: id, url: target.url, name: name, episodeNumber: 1, sourceOrder: 0)
        let added = try await database.syncEpisodes([row], mediaID: id, now: now)
        return MediaUpdateStore.Result(media: saved, added: added)
    }
}
