import Foundation
import Testing
@testable import MediaCore

struct SubDubChoiceTests {
    private func stream(_ label: String?, kind: StreamKind = .unknown, url: String? = nil) -> MediaStream {
        MediaStream(url: url ?? "https://s.example/\(label ?? "x").m3u8", label: label, kind: kind)
    }

    // MARK: Kinds

    @Test func readsDubFromLabelsWhenTheSourceDidNotTag() {
        #expect(SubDubChoice.effectiveKind(stream("English Dub", kind: .sub)) == .dub)
        #expect(SubDubChoice.effectiveKind(stream("Server 2 [DUB]")) == .dub)
        #expect(SubDubChoice.effectiveKind(stream("HD-1 Sub")) == .sub)
        #expect(SubDubChoice.effectiveKind(stream("HD-1", kind: .sub)) == .sub)
        #expect(SubDubChoice.effectiveKind(stream("Dubai mirror")) == .unknown)
        #expect(SubDubChoice.effectiveKind(stream("Subway cam", kind: .unknown)) == .unknown)
        // An explicit dub or raw tag stays.
        #expect(SubDubChoice.effectiveKind(stream("Sub", kind: .dub)) == .dub)
        #expect(SubDubChoice.effectiveKind(stream("Dub", kind: .raw)) == .raw)
    }

    @Test func multiAudioStreamsOfferBoth() {
        let dual = stream("1080p Dual Audio", kind: .sub)
        #expect(SubDubChoice.isMultiAudio(dual))
        #expect(SubDubChoice.effectiveKind(stream("Dual-Audio Dub")) == .unknown)
        #expect(SubDubChoice.matchRank(dual, wanted: .dub) == 1)
        #expect(SubDubChoice.offeredKinds([dual]) == [.sub, .dub])
        #expect(SubDubChoice.offeredKinds([stream("A", kind: .sub), stream("B Dub")]) == [.sub, .dub])
        #expect(SubDubChoice.offeredKinds([stream("A", kind: .sub)]) == [.sub])
    }

    @Test func ranksMatchThenBothThenUnknownThenOther() {
        #expect(SubDubChoice.matchRank(stream("x", kind: .dub), wanted: .dub) == 0)
        #expect(SubDubChoice.matchRank(stream("x"), wanted: .dub) == 2)
        #expect(SubDubChoice.matchRank(stream("x", kind: .sub), wanted: .dub) == 3)
        #expect(SubDubChoice.matchRank(stream("x", kind: .sub), wanted: nil) == 0)
    }

    @Test func rankerPutsTheChosenKindBeforeARememberedServer() {
        let streams = [
            stream("HD-1", kind: .sub, url: "https://s.example/1.m3u8"),
            stream("HD-2 Dub", kind: .sub, url: "https://s.example/2.m3u8"),
        ]
        let prefs = StreamPreferences(kind: .dub, rememberedLabel: "HD-1", supportsMKV: false)
        let ranked = StreamRanker.rank(streams, preferences: prefs)
        #expect(ranked.first?.stream.label == "HD-2 Dub")
    }

    // MARK: Episode addresses

    @Test func rewritesTheCategoryInEpisodeAddresses() {
        #expect(SubDubChoice.episodeURL("testmedia://sub/9227/1", kind: .dub) == "testmedia://dub/9227/1")
        #expect(SubDubChoice.episodeURL("othermedia://dub/a%2Cb/11/3", kind: .sub) == "othermedia://sub/a%2Cb/11/3")
        #expect(SubDubChoice.episodeURL("testmedia://sub/9227/1", kind: nil) == "testmedia://sub/9227/1")
        #expect(SubDubChoice.episodeURL("testmedia://sub/9227/1", kind: .raw) == "testmedia://sub/9227/1")
        // Web addresses and addresses without the segment stay.
        #expect(SubDubChoice.episodeURL("https://sub/x", kind: .dub) == "https://sub/x")
        #expect(SubDubChoice.episodeURL("site://watch/12", kind: .dub) == "site://watch/12")
        #expect(SubDubChoice.episodeURL("site://sub", kind: .dub) == "site://sub")
        #expect(SubDubChoice.episodeURLKind("testmedia://dub/1/2") == .dub)
        #expect(SubDubChoice.episodeURLKind("https://example.com/sub") == nil)
        #expect(SubDubChoice.sameEpisode("testmedia://dub/9227/1", "testmedia://sub/9227/1"))
        #expect(!SubDubChoice.sameEpisode("testmedia://dub/9227/1", "testmedia://sub/9227/2"))
    }

    // MARK: Notice

    @Test func noticeOnlyWhenTheOtherKindPlays() {
        #expect(SubDubChoice.fallbackNotice(wanted: .dub, playing: stream("HD-1", kind: .sub))
            == "Dub not available for this episode, playing Sub")
        #expect(SubDubChoice.fallbackNotice(wanted: .sub, playing: stream("HD-1", kind: .dub))
            == "Sub not available for this episode, playing Dub")
        #expect(SubDubChoice.fallbackNotice(wanted: .dub, playing: stream("HD-1", kind: .dub)) == nil)
        #expect(SubDubChoice.fallbackNotice(wanted: .dub, playing: stream("Dual Audio", kind: .sub)) == nil)
        #expect(SubDubChoice.fallbackNotice(wanted: .dub, playing: stream("Server")) == nil)
        #expect(SubDubChoice.fallbackNotice(wanted: nil, playing: stream("HD-1", kind: .sub)) == nil)
    }

    // MARK: Audio tracks

    private let tracks = [
        SubDubChoice.AudioTrack(id: 0, language: "jpn", name: "Japanese"),
        SubDubChoice.AudioTrack(id: 1, language: "eng", name: "English"),
        SubDubChoice.AudioTrack(id: 2, language: "spa", name: "Español"),
    ]

    @Test func dubPicksThePreferredDubLanguage() {
        #expect(SubDubChoice.audioTrack(tracks, kind: .dub) == 1)
        #expect(SubDubChoice.audioTrack(tracks, kind: .dub, dubLanguages: ["es"]) == 2)
        #expect(SubDubChoice.audioTrack(tracks, kind: .dub, dubLanguages: ["fr"]) == 1)
        // No English: any track that isn't the original.
        let noEnglish = [tracks[0], tracks[2]]
        #expect(SubDubChoice.audioTrack(noEnglish, kind: .dub) == 2)
        // Named by the site only.
        let named = [
            SubDubChoice.AudioTrack(id: 5, language: nil, name: "Original"),
            SubDubChoice.AudioTrack(id: 6, language: nil, name: "English Dub"),
        ]
        #expect(SubDubChoice.audioTrack(named, kind: .dub) == 6)
    }

    @Test func subPicksTheOriginalAudio() {
        #expect(SubDubChoice.audioTrack(tracks, kind: .sub) == 0)
        let reversed = [tracks[1], tracks[0]]
        #expect(SubDubChoice.audioTrack(reversed, kind: .sub) == 0)
        #expect(SubDubChoice.audioTrack([tracks[1]], kind: .sub) == nil)
        #expect(SubDubChoice.audioTrack(tracks, kind: nil) == nil)
    }

    @Test func tracksOfferBothOnlyWithTheOriginalAndAnother() {
        #expect(SubDubChoice.tracksOfferBoth(tracks))
        #expect(!SubDubChoice.tracksOfferBoth([tracks[1], tracks[2]]))
        let unknown = SubDubChoice.AudioTrack(id: 9, language: "und", name: "Track 2")
        #expect(!SubDubChoice.tracksOfferBoth([tracks[0], unknown]))
        #expect(SubDubChoice.kind(of: tracks[0]) == .sub)
        #expect(SubDubChoice.kind(of: tracks[1]) == .dub)
    }
}

struct PlayButtonLogicTests {
    @Test func pausedNeverSpins() {
        for opening in [true, false] {
            for buffering in [true, false] {
                #expect(!PlayButtonLogic.showsSpinner(
                    playRequested: false,
                    opening: opening,
                    buffering: buffering,
                    finished: false
                ))
            }
        }
    }

    @Test func spinsOnlyWhileWaitingForRequestedPlayback() {
        #expect(PlayButtonLogic.showsSpinner(playRequested: true, opening: true, buffering: false, finished: false))
        #expect(PlayButtonLogic.showsSpinner(playRequested: true, opening: false, buffering: true, finished: false))
        #expect(!PlayButtonLogic.showsSpinner(playRequested: true, opening: false, buffering: false, finished: false))
        #expect(!PlayButtonLogic.showsSpinner(playRequested: true, opening: true, buffering: true, finished: true))
    }

    @Test func mpvBufferingIgnoresPausedSeeksAndCache() {
        // A seek or a cache refill under a pause is not a wait.
        #expect(!PlayButtonLogic.mpvBuffering(
            loaded: true, paused: true, pausedForCache: true, seeking: true, restarted: false
        ))
        #expect(PlayButtonLogic.mpvBuffering(
            loaded: true, paused: false, pausedForCache: true, seeking: false, restarted: true
        ))
        #expect(PlayButtonLogic.mpvBuffering(
            loaded: true, paused: false, pausedForCache: false, seeking: true, restarted: false
        ))
        #expect(!PlayButtonLogic.mpvBuffering(
            loaded: true, paused: false, pausedForCache: false, seeking: true, restarted: true
        ))
        #expect(!PlayButtonLogic.mpvBuffering(
            loaded: false, paused: false, pausedForCache: true, seeking: false, restarted: false
        ))
    }
}
