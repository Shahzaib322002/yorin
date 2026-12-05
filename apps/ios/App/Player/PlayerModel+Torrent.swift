import Foundation
import MediaCore

/// Torrents in the player: which streams failover may start on its own, the failover notice that stays readable,
/// and the loading line while a torrent opens ("Getting torrent info…", "Finding peers (3)…", "Buffering 4% of
/// 1.9 GB").
extension PlayerModel {
    /// How long a failover notice stays at least.
    static let noticeSeconds: TimeInterval = 4
    /// How often the opening torrent's status is read.
    static let torrentPollSeconds: Double = 1

    /// The stream failover moves on to: the first supported one not tried yet, skipping P2P torrents that can't fit on
    /// the device and, once P2P gave up this episode (its add-on's torrents done, `continueP2P`), every other P2P
    /// torrent.
    var nextCandidate: RankedStream? {
        streams.first { canFailOver(to: $0) }
    }

    func canFailOver(to ranked: RankedStream) -> Bool {
        guard ranked.supported, !triedStreams.contains(ranked.stream.url) else { return false }
        // Continue with last source: nothing from another source until something played.
        if let locked = activeLock, !StreamProvider.matches(ranked.stream.label, provider: locked) { return false }
        guard TorrentStreaming.isOffer(ranked.stream.url) else { return true }
        return !p2pFailed && TorrentStreaming.shared.spaceProblem(offer: ranked.stream.url) == nil
    }

    /// Whether `stream` is a P2P torrent (listed, or started and open).
    func isP2P(_ stream: MediaStream?) -> Bool {
        guard let url = stream?.url else { return false }
        return TorrentStreaming.isOffer(url) || TorrentStreaming.shared.isTorrent(url)
    }

    /// A failover notice ("P2P failed: Not enough free space… · trying X…"): it stays at least `noticeSeconds` and
    /// until the next stream starts, and plain flashes don't cover it meanwhile.
    func announce(_ message: String) {
        heldNotice = nil
        flash(message)
        heldNotice = now()
        toastTask?.cancel()
        guard autoTimers else { return }
        toastTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.noticeSeconds))
            guard !Task.isCancelled else { return }
            self?.releaseNoticeIfDue()
        }
    }

    /// The notice goes once it has shown long enough and the next stream started (or the dead end says why).
    func releaseNoticeIfDue() {
        guard let shown = heldNotice, now().timeIntervalSince(shown) >= Self.noticeSeconds,
              streamStarted || isDeadEnd else { return }
        heldNotice = nil
        toast = nil
    }

    /// The dead end shows the reason itself: the notice goes at once.
    func dropNotice() {
        guard heldNotice != nil else { return }
        heldNotice = nil
        toastTask?.cancel()
        toast = nil
    }

    // MARK: Opening a torrent

    /// Reads the active torrent's status every second until it plays: the loading line shows it, and a torrent the
    /// engine gave up on ("Not enough free space…", "No peers found…") fails at once with that reason instead of
    /// waiting for the player's timeout.
    func watchTorrentStatus() {
        torrentStatusTask?.cancel()
        torrentStatus = nil
        guard isTorrentActive, let url = activeStream?.url else { return }
        let token = loadToken
        torrentStatusTask = Task { [weak self] in
            while !Task.isCancelled {
                let status = await TorrentStreaming.shared.status(url: url)
                guard let self, !Task.isCancelled, token == loadToken else { return }
                torrentStatus = status
                if status?.phase == .failed, !streamStarted {
                    streamFailed(status?.error ?? "The torrent failed")
                    return
                }
                if streamStarted {
                    return
                }
                try? await Task.sleep(for: .seconds(Self.torrentPollSeconds))
            }
        }
    }

    /// Under the spinner while a torrent opens; nil otherwise.
    var torrentLoadingLine: String? {
        guard !streamStarted, !isDeadEnd, phase == .loading || phase == .resolving,
              let active = activeStream else { return nil }
        if TorrentStreaming.isOffer(active.url) {
            return TorrentStreamStatus.gettingInfo
        }
        guard isTorrentActive else { return nil }
        return TorrentStreamStatus.loadingLine(torrentStatus)
    }
}

extension TorrentStreamStatus {
    static let gettingInfo = "Getting torrent info…"

    /// What a torrent that hasn't started playing is doing: "Getting torrent info…" (resolving the magnet), "Finding
    /// peers (2)…", "Buffering 4% of 1.9 GB · 12 peers", or why it failed.
    static func loadingLine(_ status: TorrentStreamStatus?) -> String {
        guard let status else { return gettingInfo }
        if status.vpnLost {
            return "VPN lost: paused"
        }
        let size = ByteCountFormatter.string(fromByteCount: status.length, countStyle: .file)
        switch status.phase {
        case .failed:
            return status.error ?? "The torrent failed"
        case .paused:
            return "Paused"
        case .findingPeers:
            return status.length > 0 ? "Finding peers (\(status.peers))… · \(size)" : gettingInfo
        case .streaming, .complete:
            let percent = status.length > 0 ? Int((Double(status.have) / Double(status.length) * 100).rounded(.down))
                : 0
            let peers = "\(status.peers) \(status.peers == 1 ? "peer" : "peers")"
            return "Buffering \(percent)% of \(size) · \(peers)"
        }
    }
}
