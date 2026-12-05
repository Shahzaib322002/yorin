import Foundation
import MangaData
import MediaCore

/// The detail page for a file in `Documents/local/videos`: a movie-like title with one episode, the file itself.
extension MediaDetailModel {
    var isLocalVideo: Bool {
        target.sourceID == LocalVideos.sourceID
    }

    func loadLocalVideo(app: AppModel) async {
        loading = true
        defer { loading = false }
        do {
            let result = try await LocalVideoEntryStore.store(target: target, database: app.database)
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

/// Writes a local video file into the media tables.
enum LocalVideoEntryStore {
    @MainActor
    static func store(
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
        saved.description = saved.description ?? "Local files\n\(target.url)"
        saved.initialized = true
        saved = try await database.save(saved)
        guard let id = saved.id else { return MediaUpdateStore.Result(media: saved, added: 0) }
        let row = MediaEpisodeRecord(mediaID: id, url: target.url, name: name, episodeNumber: 1, sourceOrder: 0)
        let added = try await database.syncEpisodes([row], mediaID: id, now: now)
        return MediaUpdateStore.Result(media: saved, added: added)
    }
}
