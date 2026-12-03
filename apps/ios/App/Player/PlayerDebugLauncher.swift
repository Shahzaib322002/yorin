#if DEBUG
    import Foundation
    import MediaCore
    import SwiftUI

    /// For simulator and UI tests (`-uitest-player`, debug builds only): opens the player on the bundled fixtures.
    /// E1 is a local MP4 with a WebVTT track and an opening skip segment; E2 starts with a dead mirror (failover),
    /// then the HLS fixture with a Referer header, which goes through the loopback proxy, plus an MP4 "dub".
    /// `-uitest-player-hls` starts on E2 (whose HLS fixture also carries an in-stream WebVTT rendition). E3 adds
    /// an MKV stream for the "Open in VLC" path. `-uitest-player-sheet <name>` opens a panel once playing (e.g.
    /// `subtitleStyle`), and `-uitest-settings-watching` opens Settings → Watching.
    enum PlayerDebugLauncher {
        static let argument = "-uitest-player"
        static let hlsArgument = "-uitest-player-hls"

        static var isRequested: Bool {
            ProcessInfo.processInfo.arguments.contains(argument)
        }

        static var fixtures: URL? {
            Bundle.main.url(forResource: "PlayerFixtures", withExtension: nil)
        }

        static func session() -> PlaybackSession? {
            guard let fixtures else { return nil }
            let episodes = [
                PlayerEpisode(id: 1, number: 1, title: "Local MP4", season: 1),
                PlayerEpisode(id: 2, number: 2, title: "Proxied HLS", season: 1),
                PlayerEpisode(id: 3, number: 3, title: "Filler", season: 1, filler: true),
            ]
            let start: Int64 = ProcessInfo.processInfo.arguments.contains(hlsArgument) ? 2 : 1
            var session = PlaybackSession(
                mediaID: nil,
                title: "Player fixtures",
                episodes: episodes,
                startEpisodeID: start,
                resolve: { episode in streams(for: episode, fixtures: fixtures) }
            )
            session.synopsis = "Bundled test clips for the player: a local MP4 with a WebVTT track and an opening "
                + "segment, a proxied HLS stream with an in-stream subtitle rendition, and a filler episode."
            return session
        }

        /// The panel `-uitest-player-sheet` asks for.
        static var requestedSheet: PlayerSheet? {
            UserDefaults.standard.string(forKey: "uitest-player-sheet").flatMap(PlayerSheet.init(rawValue:))
        }

        static func streams(for episode: PlayerEpisode, fixtures: URL) -> [MediaStream] {
            let vtt = fixtures.appendingPathComponent("clip.vtt").absoluteString
            let subtitles = [SubtitleRef(url: vtt, label: "English", lang: "en")]
            let mp4 = fixtures.appendingPathComponent("clip.mp4").absoluteString
            let hls = fixtures.appendingPathComponent("master.m3u8").absoluteString
            switch episode.id {
            case 2:
                return [
                    MediaStream(url: "http://127.0.0.1:9/dead/master.m3u8", label: "Dead mirror", kind: .sub),
                    MediaStream(
                        url: hls,
                        label: "Fixture HLS",
                        headers: ["Referer": "https://fixture.invalid/", "Origin": "https://fixture.invalid"],
                        kind: .sub,
                        subtitles: subtitles
                    ),
                    MediaStream(url: mp4, quality: "90p", label: "Fixture MP4", kind: .dub),
                ]
            case 3:
                return [
                    MediaStream(url: mp4, quality: "90p", label: "Local MP4", kind: .sub, subtitles: subtitles),
                    MediaStream(url: "https://fixture.invalid/episode3.mkv", label: "MKV mirror", container: .mkv),
                ]
            default:
                return [
                    MediaStream(
                        url: mp4,
                        quality: "90p",
                        label: "Local MP4",
                        kind: .sub,
                        subtitles: subtitles,
                        skips: [SkipSegment(type: .op, startMs: 1000, endMs: 4000)]
                    ),
                ]
            }
        }
    }

    private struct PlayerDebugLaunch: ViewModifier {
        @State private var presented = false
        @State private var session: PlaybackSession?

        func body(content: Content) -> some View {
            content
                .fullScreenCover(isPresented: $presented) {
                    if let session {
                        PlayerView(session: session)
                    }
                }
                .task {
                    if ProcessInfo.processInfo.arguments.contains("-uitest-settings-watching") {
                        try? await Task.sleep(for: .milliseconds(1200))
                        MediaTabSwitch.request(.settings)
                        try? await Task.sleep(for: .milliseconds(300))
                        MediaTabSwitch.shared.requestedRoute = .watchingSettings
                    }
                    if ProcessInfo.processInfo.arguments.contains("-uitest-about") {
                        try? await Task.sleep(for: .milliseconds(1200))
                        MediaTabSwitch.request(.settings)
                        try? await Task.sleep(for: .milliseconds(300))
                        MediaTabSwitch.shared.requestedRoute = .about
                    }
                    // Presenting from the first frame is dropped while the window is still being set up (and loses
                    // to any other sheet), so the cover goes up once the scene is on screen.
                    guard PlayerDebugLauncher.isRequested, let session = PlayerDebugLauncher.session() else { return }
                    try? await Task.sleep(for: .milliseconds(600))
                    self.session = session
                    presented = true
                }
        }
    }

    extension View {
        /// Opens the player on the fixtures with `-uitest-player`.
        func playerDebugLauncher() -> some View {
            modifier(PlayerDebugLaunch())
        }
    }
#endif
