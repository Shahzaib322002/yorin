import Foundation
import MediaCore

/// Qualities, audio, subtitles and skip times for the active stream.
extension PlayerModel {
    func loadTracks(for stream: MediaStream, token: Int) {
        if !stream.skips.isEmpty {
            skips = SkipLogic.sanitize(stream.skips, durationMs: durationMs)
        }
        refreshSubtitleTracks()
        applyDefaultSubtitle()
        guard stream.container == .hls, let url = URL(string: stream.url) else {
            qualities = []
            return
        }
        Task { await loadQualities(url: url, headers: stream.headers, token: token) }
    }

    private func loadQualities(url: URL, headers: [String: String], token: Int) async {
        guard let data = try? await fetch(url, headers), token == loadToken else { return }
        let text = String(bytes: data, encoding: .utf8) ?? ""
        let playlist = HLSMasterParser.parse(text, baseURL: url.absoluteString)
        guard playlist.isMaster, playlist.variants.count > 1 else {
            qualities = []
            return
        }
        qualities = PlayerQuality.options(from: playlist)
        if let preferred = settings.defaultQuality(cellular: isCellular()), let match = closestQuality(to: preferred) {
            quality = match
            engine.setQuality(match)
        }
    }

    func closestQuality(to height: Int) -> PlayerQuality? {
        qualities.filter { !$0.isAuto && $0.height != nil }
            .min { abs(($0.height ?? 0) - height) < abs(($1.height ?? 0) - height) }
    }

    func selectQuality(_ choice: PlayerQuality) {
        quality = choice
        engine.setQuality(choice)
        flash("Quality: \(choice.label)")
    }

    /// Streams of the active kind with their own quality label, for sources that list one stream per quality
    /// instead of an adaptive playlist.
    var qualityStreams: [MediaStream] {
        guard let active = activeStream else { return [] }
        var seen: Set<String> = []
        return streams.map(\.stream).filter { stream in
            guard stream.kind == active.kind, let label = stream.quality, !seen.contains(label) else { return false }
            seen.insert(label)
            return true
        }
    }

    func selectAudio(_ id: Int) {
        engine.selectAudio(id)
        selectedAudioID = engine.selectedAudioID ?? id
    }

    // MARK: Skip times

    /// AniSkip, when the title has a MAL id and the stream brought no skip times of its own.
    func fetchSkipTimesIfNeeded() {
        guard skips.isEmpty, let malID = session.malID, let skipTimes, durationMs > 0 else { return }
        let number = Int(episode.number)
        let duration = durationMs
        let episodeID = episode.id
        Task { [weak self] in
            let segments = await skipTimes(malID, number, duration)
            guard let self, episode.id == episodeID, skips.isEmpty else { return }
            skips = SkipLogic.sanitize(segments, durationMs: duration)
        }
    }

    // MARK: Network

    /// GET with the stream's headers; non-2xx answers throw.
    nonisolated static func download(_ url: URL, headers: [String: String]) async throws -> Data {
        if url.isFileURL {
            return try Data(contentsOf: url)
        }
        var request = URLRequest(url: url, timeoutInterval: 20)
        for (name, value) in headers {
            request.setValue(value, forHTTPHeaderField: name)
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200 ..< 300).contains(http.statusCode) {
            throw URLError(.badServerResponse)
        }
        return data
    }
}
