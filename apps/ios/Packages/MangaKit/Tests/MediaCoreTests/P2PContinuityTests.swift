import Foundation
import Testing
@testable import MediaCore

/// P2P from one episode to the next: the same provider and kind, the torrent deadline, retry then the add-on's next
/// torrent (docs/MEDIA_PLAN.md, "P2P: next episode, start deadline, retries").
struct P2PContinuityTests {
    private struct Row: Equatable {
        var id: String
        var candidate: SourceCandidate

        static func == (lhs: Row, rhs: Row) -> Bool {
            lhs.id == rhs.id
        }
    }

    private func row(
        _ id: String,
        _ label: String,
        p2p: Bool = false,
        height: Int? = nil,
        size: Int64? = nil,
        group: String? = nil,
        fits: Bool = true
    ) -> Row {
        Row(id: id, candidate: SourceCandidate(
            label: label,
            isP2P: p2p,
            resolution: height,
            sizeBytes: size,
            releaseGroup: group,
            fits: fits
        ))
    }

    private func order(_ rows: [Row], after trait: StreamTrait) -> [String] {
        SameSourceRule.order(rows, previous: trait) { $0.candidate }.map(\.id)
    }

    @Test func providerNames() {
        #expect(StreamProvider.name("Seeder · P2P") == "Seeder")
        #expect(StreamProvider.name("Seeder") == "Seeder")
        #expect(StreamProvider.name("TorBox · Seeder") == "TorBox · Seeder")
        #expect(StreamProvider.name(" ") == nil)
        #expect(StreamProvider.matches("Seeder · P2P", provider: "Seeder"))
        #expect(!StreamProvider.matches("Castle", provider: "Seeder"))
        #expect(!StreamProvider.matches("Seeder", provider: nil))
    }

    @Test func releaseGroups() {
        #expect(StreamProvider.releaseGroup("Show.S01E02.1080p.WEB-DL.x264-NTb.mkv") == "ntb")
        #expect(StreamProvider.releaseGroup("[SubsPlease] Show - 02 (1080p).mkv") == "subsplease")
        #expect(StreamProvider.releaseGroup("Show S01E02 1080p") == nil)
        #expect(StreamProvider.releaseGroup(nil) == nil)
    }

    /// The owner's case: S1·E1 played on a Seeder 1080p torrent; E2 starts with Seeder's P2P, the 1080p one of
    /// the same group first, though web streams rank above torrents otherwise.
    @Test func theNextEpisodeKeepsTheSameSourceAndKind() {
        let previous = StreamTrait(
            provider: "Seeder",
            isP2P: true,
            resolution: 1080,
            sizeBytes: 1_500_000_000,
            releaseGroup: "ntb"
        )
        let rows = [
            row("castle", "Castle", height: 1080),
            row("seeder-web", "Seeder", height: 1080),
            row("p2p-4k", "Seeder · P2P", p2p: true, height: 2160, size: 9_000_000_000),
            row("p2p-720", "Seeder · P2P", p2p: true, height: 720, size: 700_000_000),
            row("p2p-1080-other", "Seeder · P2P", p2p: true, height: 1080, size: 1_400_000_000, group: "x"),
            row("p2p-1080-ntb", "Seeder · P2P", p2p: true, height: 1080, size: 1_600_000_000, group: "ntb"),
            row("other-p2p", "Comet · P2P", p2p: true, height: 1080),
        ]
        #expect(order(rows, after: previous) == [
            "p2p-1080-ntb", "p2p-1080-other", "p2p-720", "p2p-4k", "seeder-web", "castle", "other-p2p",
        ])
        // A web stream before: the provider's web streams first, its torrents after them.
        let web = StreamTrait(provider: "Seeder", isP2P: false, resolution: 1080)
        #expect(order(rows, after: web).prefix(2) == ["seeder-web", "p2p-4k"])
        // A provider with nothing for this episode: the order stays.
        let gone = StreamTrait(provider: "Gone", isP2P: true)
        #expect(order(rows, after: gone) == rows.map(\.id))
    }

    @Test func theNearestSizeBreaksTies() {
        let previous = StreamTrait(provider: "Seeder", isP2P: true, resolution: 1080, sizeBytes: 2_000_000_000)
        let rows = [
            row("far", "Seeder · P2P", p2p: true, height: 1080, size: 5_000_000_000),
            row("unknown", "Seeder · P2P", p2p: true, height: 1080),
            row("near", "Seeder · P2P", p2p: true, height: 1080, size: 2_100_000_000),
        ]
        #expect(order(rows, after: previous) == ["near", "far", "unknown"])
    }

    @Test func aTorrentThatCantFitIsNeverPreferred() {
        let previous = StreamTrait(provider: "Seeder", isP2P: true, resolution: 2160)
        let rows = [
            row("web", "Castle", height: 1080),
            row("big", "Seeder · P2P", p2p: true, height: 2160, size: 18_000_000_000, fits: false),
            row("small", "Seeder · P2P", p2p: true, height: 1080, size: 2_000_000_000),
        ]
        #expect(order(rows, after: previous) == ["small", "web", "big"])
    }

    @Test func aP2PStartAlwaysGetsTheTorrentDeadline() {
        // Play, a pick, the next episode, autoplay, failover and a retry all ask the same rule with the P2P flag.
        #expect(P2PStartRule.deadline(isP2P: true, webSeconds: 20) == 100)
        #expect(P2PStartRule.deadline(isP2P: true, webSeconds: 150) == 150)
        #expect(P2PStartRule.deadline(isP2P: false, webSeconds: 20) == 20)
    }

    @Test func failuresAreClassified() {
        #expect(P2PFailure.classify("No peers found for this torrent") == .noPeers)
        #expect(P2PFailure.classify("The stream took too long to start") == .noPeers)
        #expect(P2PFailure.classify("Not enough free space for this video (18.0 GB, 8.1 GB free).") == .noSpace)
        #expect(P2PFailure.classify("Needs a VPN: connect your VPN, or …") == .blocked)
        #expect(P2PFailure.classify("Torrent streaming is off. Turn it on …") == .blocked)
        #expect(P2PFailure.classify("Torrent streaming needs your OK first.") == .blocked)
        #expect(P2PFailure.classify("This torrent has no video file") == .other)
        #expect(P2PFailure.classify("The stream stalled") == .other)
    }

    /// No peers: the same torrent again, then the next Seeder one, at most 3 Seeder torrents, then other
    /// sources.
    @Test func retryThenTheNextTorrentOfTheSameAddonWithALimit() {
        let candidates = ["a", "b", "c", "d"].map { P2PCandidate(key: $0, label: "Seeder · P2P") }
            + [P2PCandidate(key: "comet", label: "Comet · P2P")]
        var attempts = P2PAttempts()
        attempts.didStart("a", provider: "Seeder")
        func step(_ key: String, _ failure: P2PFailure = .noPeers) -> P2PRetryStep {
            P2PRetryRule.step(
                failedKey: key,
                provider: "Seeder",
                failure: failure,
                attempts: attempts,
                candidates: candidates
            )
        }
        #expect(step("a") == .retry(key: "a"))
        #expect(P2PRetryRule.notice(.retry(key: "a"), provider: "Seeder") == "No peers yet · retrying…")
        attempts.retried.insert("a")
        #expect(step("a") == .next(key: "b"))
        #expect(P2PRetryRule.notice(.next(key: "b"), provider: "Seeder") == "Trying the next Seeder stream…")
        attempts.didStart("b", provider: "Seeder")
        #expect(step("b") == .next(key: "c"), "one retry per episode")
        attempts.didStart("c", provider: "Seeder")
        #expect(step("c") == .fallBack, "3 Seeder torrents tried: other sources")
        #expect(P2PRetryRule.notice(.fallBack, provider: "Seeder") == nil)
    }

    @Test func noSpaceSkipsTheRetryAndTorrentsThatDontFit() {
        let candidates = [
            P2PCandidate(key: "big", label: "Seeder · P2P", fits: false),
            P2PCandidate(key: "huge", label: "Seeder · P2P", fits: false),
            P2PCandidate(key: "small", label: "Seeder · P2P"),
        ]
        var attempts = P2PAttempts()
        attempts.didStart("big", provider: "Seeder")
        let step = P2PRetryRule.step(
            failedKey: "big",
            provider: "Seeder",
            failure: .noSpace,
            attempts: attempts,
            candidates: candidates
        )
        #expect(step == .next(key: "small"))
    }

    @Test func blockedOrExhaustedFallsBack() {
        let candidates = [
            P2PCandidate(key: "a", label: "Seeder · P2P", tried: true),
            P2PCandidate(key: "b", label: "Seeder · P2P", tried: true),
            P2PCandidate(key: "x", label: "Comet · P2P"),
        ]
        var attempts = P2PAttempts()
        attempts.didStart("a", provider: "Seeder")
        #expect(P2PRetryRule.step(
            failedKey: "a",
            provider: "Seeder",
            failure: .blocked,
            attempts: attempts,
            candidates: candidates
        ) == .fallBack)
        attempts.retried.insert("a")
        attempts.didStart("b", provider: "Seeder")
        // Nothing left from Seeder (the other add-on's torrent isn't started on its own).
        #expect(P2PRetryRule.step(
            failedKey: "b",
            provider: "Seeder",
            failure: .other,
            attempts: attempts,
            candidates: candidates
        ) == .fallBack)
    }

    @Test func continueWithLastSourceFindsItsP2PStreams() {
        let torrent = MediaStream(url: "yorin-torrent://a:1", quality: "1080p", label: "Seeder · P2P")
        let other = MediaStream(url: "https://castle/a.m3u8", label: "Castle")
        #expect(PlayPress.resolve([other, torrent], source: "Seeder") == .play([torrent]))
    }
}
