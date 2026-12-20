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

        /// `-uitest-player-seasons <count>`: a show with that many seasons of four episodes plus Specials, playing
        /// S2·E3 (more than six seasons shows the season menu), for the grouped episodes panel.
        static var seasonCount: Int {
            UserDefaults.standard.integer(forKey: "uitest-player-seasons")
        }

        /// `-uitest-player-start <id>`: start there instead (101 = S1·E1, 901 = the first special).
        static var seasonStart: Int64 {
            let id = UserDefaults.standard.integer(forKey: "uitest-player-start")
            return id > 0 ? Int64(id) : 203
        }

        static func seasonEpisodes(count: Int) -> [PlayerEpisode] {
            let regular = (1 ... count).flatMap { season in
                (1 ... 4).map { number in
                    var episode = PlayerEpisode(
                        id: Int64(100 * season + number),
                        number: Double(number),
                        title: "Chapter \(season)-\(number)",
                        season: season,
                        durationMs: 24 * 60000
                    )
                    episode.seen = season == 1 || (season == 2 && number < 3)
                    if season == 2, number == 3 {
                        episode.positionMs = 9 * 60000
                    }
                    return episode
                }
            }
            let specials = (1 ... 2).map {
                PlayerEpisode(id: Int64(900 + $0), number: Double($0), title: "Special \($0)", isSpecial: true)
            }
            return specials + regular
        }

        static func session() -> PlaybackSession? {
            guard let fixtures else { return nil }
            if seasonCount > 0 {
                return PlaybackSession(
                    mediaID: nil,
                    title: "Season fixtures",
                    episodes: seasonEpisodes(count: seasonCount),
                    startEpisodeID: seasonStart,
                    resolve: { episode in streams(for: episode, fixtures: fixtures) }
                )
            }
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

        /// `-uitest-player-fullscreen <seconds>`: press full screen that long after opening.
        static var fullScreenDelay: Double? {
            let value = UserDefaults.standard.double(forKey: "uitest-player-fullscreen")
            return value > 0 ? value : nil
        }

        /// `-uitest-player-exit-fullscreen <seconds>`: after full screen, the back button's way out that much later.
        static var exitFullScreenDelay: Double? {
            let value = UserDefaults.standard.double(forKey: "uitest-player-exit-fullscreen")
            return value > 0 ? value : nil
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
        @State private var session: PresentedPlayback?

        func body(content: Content) -> some View {
            // `item:` hands the cover the session it opens for (`isPresented:` could show the cover before the
            // session reached it: a blank white screen).
            content
                .fullScreenCover(item: $session) { presented in
                    PlayerView(session: presented.session)
                }
                .task {
                    if ProcessInfo.processInfo.arguments.contains("-uitest-settings-watching") {
                        try? await Task.sleep(for: .milliseconds(1200))
                        MediaTabSwitch.request(.settings)
                        try? await Task.sleep(for: .milliseconds(300))
                        MediaTabSwitch.shared.requestedRoute = .watchingSettings
                    }
                    if ProcessInfo.processInfo.arguments.contains("-uitest-discord") {
                        try? await Task.sleep(for: .milliseconds(1200))
                        MediaTabSwitch.request(.settings)
                        try? await Task.sleep(for: .milliseconds(300))
                        MediaTabSwitch.shared.requestedRoute = .discordSettings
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
                    self.session = PresentedPlayback(session: session)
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
