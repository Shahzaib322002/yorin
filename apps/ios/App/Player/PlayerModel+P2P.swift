import Foundation
import MediaCore

/// P2P from one episode to the next (docs/MEDIA_PLAN.md, "P2P: next episode, start deadline, retries"): the next
/// episode prefers the provider and kind the last one played on, a P2P start always gets the torrent deadline, and a
/// torrent that gets no peers is started again once, then the add-on's next torrent, before failover leaves it.
extension PlayerModel {
    /// What `stream` is for `SameSourceRule`: its provider, P2P or not, height, and for a torrent its size and release
    /// group. nil without a label.
    func trait(of stream: MediaStream) -> StreamTrait? {
        let candidate = candidate(for: stream)
        guard let provider = StreamProvider.name(candidate.label) else { return nil }
        return StreamTrait(
            provider: provider,
            isP2P: candidate.isP2P,
            resolution: candidate.resolution,
            sizeBytes: candidate.sizeBytes,
            releaseGroup: candidate.releaseGroup
        )
    }

    func candidate(for stream: MediaStream) -> SourceCandidate {
        let torrent = StreamOffers.torrent(for: stream.url)
        let p2p = isP2P(stream)
        return SourceCandidate(
            label: stream.label,
            isP2P: p2p,
            resolution: StreamRanker.qualityHeight(stream.quality ?? torrent?.quality),
            sizeBytes: torrent.flatMap(TorrentSpace.size(of:)),
            releaseGroup: StreamProvider.releaseGroup(torrent?.filename ?? torrent?.name),
            fits: !p2p || !TorrentStreaming.isOffer(stream.url)
                || TorrentStreaming.shared.spaceProblem(offer: stream.url) == nil
        )
    }

    /// Another episode starts: it prefers what this one played on (provider, P2P or not, quality), and this one's
    /// torrent closes now (with its data), so its space is free for the next one.
    func carryP2PToNextEpisode() {
        carriedTrait = lastPlayedTrait ?? carriedTrait
        TorrentStreaming.shared.keepOnly(nil)
    }

    /// `ordered` with the carried provider and kind first (`SameSourceRule`), unless a stream was picked for this
    /// episode.
    func preferringCarriedSource(_ ordered: [RankedStream]) -> [RankedStream] {
        guard let trait = carriedTrait, !picksStream(for: episode) else { return ordered }
        return SameSourceRule.order(ordered, previous: trait) { candidate(for: $0.stream) }
    }

    /// Whether `ranked` may be the first stream Play starts: supported, from the locked source when there is one,
    /// and for a P2P torrent, fitting in free space.
    func canStartFirst(_ ranked: RankedStream) -> Bool {
        guard ranked.supported else { return false }
        if let lock = activeLock, !StreamProvider.matches(ranked.stream.label, provider: lock) {
            return false
        }
        return !TorrentStreaming.isOffer(ranked.stream.url)
            || TorrentStreaming.shared.spaceProblem(offer: ranked.stream.url) == nil
    }

    /// The listed P2P torrent the active stream started from (or is), in this episode's list.
    var activeP2POffer: RankedStream? {
        let url = TorrentStreaming.isOffer(activeOfferURL) ? activeOfferURL : activeStream?.url
        guard let url, TorrentStreaming.isOffer(url) else { return nil }
        return streams.first { $0.stream.url == url }
    }

    /// A P2P torrent failed with `message`: started again once, or the add-on's next torrent (`P2PRetryRule`), with
    /// the notice. False when the add-on is done and failover goes on to other sources as before.
    func continueP2P(after message: String, atMs position: Int64) -> Bool {
        guard let offer = activeP2POffer, let provider = StreamProvider.name(offer.stream.label) else { return false }
        p2pAttempts.didStart(offer.stream.url, provider: provider)
        let candidates = streams.filter { $0.supported && TorrentStreaming.isOffer($0.stream.url) }.map {
            P2PCandidate(
                key: $0.stream.url,
                label: $0.stream.label,
                fits: TorrentStreaming.shared.spaceProblem(offer: $0.stream.url) == nil,
                tried: triedStreams.contains($0.stream.url)
            )
        }
        let step = P2PRetryRule.step(
            failedKey: offer.stream.url,
            provider: provider,
            failure: P2PFailure.classify(message),
            attempts: p2pAttempts,
            candidates: candidates
        )
        playerLog.info("P2P failed (\(message, privacy: .public)): \(String(describing: step), privacy: .public)")
        switch step {
        case .fallBack:
            return false
        case let .retry(key):
            p2pAttempts.retried.insert(key)
            announce(P2PRetryRule.notice(step, provider: provider) ?? "")
            // From scratch: the torrent closes (with its data) before it opens again.
            TorrentStreaming.shared.keepOnly(nil)
            Task { await loadOffer(offer.stream, atMs: position, resumed: false) }
            return true
        case let .next(key):
            guard let next = streams.first(where: { $0.stream.url == key }) else { return false }
            announce(P2PRetryRule.notice(step, provider: provider) ?? "")
            Task { await load(next.stream, atMs: position) }
            return true
        }
    }
}
