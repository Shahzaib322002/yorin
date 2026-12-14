#if DEBUG
    import Foundation
    import MediaCore

    /// Debug-only streams: the bundled player fixtures (a 12 s clip as MP4 and HLS with WebVTT) for `-tvPlayFixture`
    /// and the seeded library, and made-up providers for the stream picker states (`-tvPicker`).
    enum TVFixtures {
        static var folder: URL? {
            Bundle.main.url(forResource: "PlayerFixtures", withExtension: nil)
        }

        static func streams() -> [MediaStream] {
            guard let folder else { return [] }
            let vtt = folder.appendingPathComponent("clip.vtt").absoluteString
            let subtitles = [
                SubtitleRef(url: vtt, label: "English", lang: "en"),
                SubtitleRef(url: vtt, label: "English (SDH)", lang: "en"),
            ]
            return [
                MediaStream(
                    url: folder.appendingPathComponent("clip.mp4").absoluteString,
                    quality: "90p",
                    label: "Fixture MP4",
                    kind: .sub,
                    subtitles: subtitles
                ),
                MediaStream(
                    url: folder.appendingPathComponent("master.m3u8").absoluteString,
                    quality: "90p",
                    label: "Fixture HLS",
                    kind: .sub,
                    subtitles: subtitles
                ),
            ]
        }

        static func jobs() -> [StreamProviderJob] {
            [StreamProviderJob(id: "fixture", name: "Fixtures") {
                StremioStreamResult(playable: streams().map { StremioPlayable(
                    stream: $0,
                    detail: "Bundled clip",
                    detailLine: "Bundled clip · 12 s"
                ) })
            }]
        }

        /// `-tvPlayFixture`: a three-episode show of the fixtures, starting on episode 1 (a 12 s MP4 with WebVTT),
        /// so the whole player path, the next-episode card and the subtitle menu can be checked.
        static func session() -> PlaybackSession? {
            guard let folder else { return nil }
            let episodes = [
                PlayerEpisode(id: 1, number: 1, title: "Local MP4", season: 1),
                PlayerEpisode(id: 2, number: 2, title: "Proxied HLS", season: 1),
                PlayerEpisode(id: 3, number: 3, title: "Third", season: 1),
            ]
            let all = streams()
            let start: Int64 = ProcessInfo.processInfo.arguments.contains("-tvPlayHLS") ? 2 : 1
            var session = PlaybackSession(
                mediaID: nil,
                title: "Player fixtures",
                episodes: episodes,
                startEpisodeID: start,
                resolve: { episode in
                    episode.id == 2 ? all.reversed() : all
                }
            )
            // `-tvPlayAt <ms>`: starts there (near the end, for the next-episode card).
            if let text = TVSeed.value("-tvPlayAt"), let ms = Int64(text) {
                session.startPositionMs = ms
            }
            session.synopsis = folder.lastPathComponent
            return session
        }

        // MARK: Picker states

        /// `-tvPicker loading|partial|full|none`: several made-up providers, one late and one failing.
        @MainActor
        static func pickerLookup(_ state: String) -> StreamLookup {
            func result(_ name: String, _ lines: [(String, String)]) -> StremioStreamResult {
                StremioStreamResult(playable: lines.map { quality, detail in
                    StremioPlayable(
                        stream: MediaStream(
                            url: "https://example.invalid/\(name)/\(quality)",
                            quality: quality,
                            label: name,
                            kind: .sub
                        ),
                        detail: detail,
                        detailLine: detail
                    )
                })
            }
            let sleep: @Sendable (Double) async throws -> Void = { try await Task.sleep(for: .seconds($0)) }
            let jobs: [StreamProviderJob] = switch state {
            case "none":
                [
                    StreamProviderJob(id: "a", name: "Cinemaline") { StremioStreamResult() },
                    StreamProviderJob(id: "b", name: "Harbor Mirror") { StremioStreamResult() },
                ]
            case "loading":
                ["Cinemaline", "Harbor Mirror", "Lantern Stream", "Old Relay"].map { name in
                    StreamProviderJob(id: name, name: name) { try await sleep(3600); return StremioStreamResult() }
                }
            default:
                [
                    StreamProviderJob(id: "a", name: "Cinemaline") {
                        result(
                            "Cinemaline",
                            [
                                ("2160p", "Lantern Harbor S01E05 · 14.2 GB"),
                                ("1080p", "Lantern Harbor S01E05 · 3.1 GB"),
                                ("1080p", "Lantern Harbor S01E05 WEB-DL · 2.4 GB"),
                                ("720p", "Lantern Harbor S01E05 · 1.2 GB"),
                                ("480p", "Lantern Harbor S01E05 · 600 MB"),
                            ]
                        )
                    },
                    StreamProviderJob(id: "b", name: "Harbor Mirror") {
                        try await sleep(state == "full" ? 0.3 : 1.5)
                        return result(
                            "Harbor Mirror",
                            [("1080p", "HLS · English subs"), ("720p", "HLS · English subs")]
                        )
                    },
                    StreamProviderJob(id: "c", name: "Lantern Stream") {
                        try await sleep(state == "full" ? 0.6 : 3600)
                        return result("Lantern Stream", [("1080p", "MP4 · Dub"), ("720p", "MP4 · Dub")])
                    },
                    StreamProviderJob(id: "e", name: "Slow Mirror") {
                        try await sleep(3600); return StremioStreamResult()
                    },
                    StreamProviderJob(id: "d", name: "Old Relay") {
                        try await sleep(state == "full" ? 0.9 : 3600)
                        throw TVNeedsPhone()
                    },
                ]
            }
            return StreamLookup(
                key: "tv-picker-\(state)-\(UUID())",
                jobs: jobs,
                timeout: .seconds(state == "full" ? 5 : 3600)
            )
        }
    }
#endif
