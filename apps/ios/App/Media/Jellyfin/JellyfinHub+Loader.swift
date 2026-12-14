import Foundation
import MediaCore

@MainActor
extension JellyfinHub {
    // MARK: Playback

    /// Streams for one item (an episode or a movie): one per version, with the auth header. Remembers the play
    /// session so the reports can name it.
    nonisolated static func loader(client: JellyfinClient, reporter: JellyfinReporter?) -> MediaPlaybackBuilder
        .StreamLoader {
        { url, _ in
            let info = try await client.playbackInfo(url)
            await reporter?.remember(item: url, info: info)
            return info.streams.map { $0.mediaStream(headers: client.headers) }
        }
    }
}
