import Foundation

/// Sub or dub for an anime title: which streams match the choice, how a source's episode address carries it, which
/// audio track of a multi-audio stream to start with, and what to tell the viewer when the choice isn't there.
public enum SubDubChoice {
    // MARK: Streams

    /// The stream's kind as the viewer would read it. Sources that don't tag their streams come out as `sub` (the
    /// host's default), so a label that says "dub" wins over `sub` and `unknown`; an explicit `dub` or `raw` stays.
    public static func effectiveKind(_ stream: MediaStream) -> StreamKind {
        switch stream.kind {
        case .dub, .raw:
            return stream.kind
        case .sub, .unknown:
            let text = labelText(stream)
            if !isMultiAudio(stream), containsWord(text, ["dub", "dubbed", "dubs"]) {
                return .dub
            }
            if stream.kind == .unknown, containsWord(text, ["sub", "subbed", "softsub", "hardsub", "subs"]) {
                return .sub
            }
            return stream.kind
        }
    }

    /// Streams that carry both the original and a dubbed audio track ("Dual audio", "Multi-Audio").
    public static func isMultiAudio(_ stream: MediaStream) -> Bool {
        let text = labelText(stream)
        return ["dual audio", "dual-audio", "multi audio", "multi-audio", "dual aud", "multiaudio", "dualaudio"]
            .contains { text.contains($0) }
    }

    /// How well a stream fits `wanted`: 0 matches, 1 carries both audios, 2 can't tell, 3 is the other kind.
    public static func matchRank(_ stream: MediaStream, wanted: StreamKind?) -> Int {
        guard let wanted, wanted == .sub || wanted == .dub else { return 0 }
        let kind = effectiveKind(stream)
        if kind == wanted {
            return 0
        }
        if isMultiAudio(stream) {
            return 1
        }
        return kind == .unknown ? 2 : 3
    }

    /// The sub and dub kinds a list offers (multi-audio streams offer both), in that order.
    public static func offeredKinds(_ streams: [MediaStream]) -> [StreamKind] {
        var sub = false
        var dub = false
        for stream in streams {
            if isMultiAudio(stream) {
                sub = true
                dub = true
                continue
            }
            switch effectiveKind(stream) {
            case .sub: sub = true
            case .dub: dub = true
            default: break
            }
        }
        return (sub ? [StreamKind.sub] : []) + (dub ? [.dub] : [])
    }

    // MARK: Episode addresses

    /// Some sources put the category first in the episode address (`example://sub/123/4`) and
    /// read it from there, not from the call's options. Rewrites that segment to `kind`; other addresses stay.
    public static func episodeURL(_ url: String, kind: StreamKind?) -> String {
        guard let kind, kind == .sub || kind == .dub, let range = url.range(of: "://") else { return url }
        let scheme = url[..<range.lowerBound]
        guard !scheme.isEmpty, !["http", "https", "file"].contains(scheme.lowercased()) else { return url }
        let rest = url[range.upperBound...]
        let segment = rest.prefix { $0 != "/" }
        guard ["sub", "dub"].contains(segment.lowercased()), rest.count > segment.count else { return url }
        return "\(scheme)://\(kind.rawValue)\(rest.dropFirst(segment.count))"
    }

    /// Whether two episode addresses name the same episode, whichever kind they carry.
    public static func sameEpisode(_ lhs: String, _ rhs: String) -> Bool {
        episodeURL(lhs, kind: .sub) == episodeURL(rhs, kind: .sub)
    }

    /// The kind an episode address asks for, nil when it doesn't carry one.
    public static func episodeURLKind(_ url: String) -> StreamKind? {
        guard let range = url.range(of: "://") else { return nil }
        let segment = url[range.upperBound...].prefix { $0 != "/" }.lowercased()
        return segment == "sub" ? .sub : segment == "dub" ? .dub : nil
    }

    // MARK: Fallback notice

    /// What to tell the viewer when the stream about to play isn't the kind they chose: "Dub not available for this
    /// episode, playing Sub". nil when it matches, carries both audios, or its kind can't be told.
    public static func fallbackNotice(wanted: StreamKind?, playing stream: MediaStream?) -> String? {
        guard let wanted, wanted == .sub || wanted == .dub, let stream,
              matchRank(stream, wanted: wanted) == 3 else { return nil }
        let playing = effectiveKind(stream)
        return "\(title(wanted)) not available for this episode, playing \(title(playing))"
    }

    public static func title(_ kind: StreamKind) -> String {
        switch kind {
        case .sub: "Sub"
        case .dub: "Dub"
        case .raw: "Raw"
        case .unknown: "Default"
        }
    }

    // MARK: Audio tracks

    /// An audio track of the loaded stream (an HLS rendition, an mpv `aid`, an ExoPlayer group).
    public struct AudioTrack: Sendable, Hashable {
        public var id: Int
        public var language: String?
        public var name: String

        public init(id: Int, language: String?, name: String) {
            self.id = id
            self.language = language
            self.name = name
        }
    }

    /// The audio track that fits the choice, nil to keep what the stream starts with. Dub: the first dub language
    /// that is there (default English), else any track that isn't the original language. Sub: the original
    /// language (Japanese).
    public static func audioTrack(
        _ tracks: [AudioTrack],
        kind: StreamKind?,
        dubLanguages: [String] = ["en"],
        originalLanguage: String = "ja"
    ) -> Int? {
        guard tracks.count > 1, let kind else { return nil }
        switch kind {
        case .dub:
            for lang in dubLanguages + ["en"] where !MediaLanguage.matches(lang, originalLanguage) {
                if let match = tracks.first(where: { isLanguage($0, lang) }) {
                    return match.id
                }
            }
            if let named = tracks.first(where: { containsWord($0.name.lowercased(), ["dub", "dubbed"]) }) {
                return named.id
            }
            let original = tracks.filter { isLanguage($0, originalLanguage) }
            guard !original.isEmpty else { return nil }
            return tracks.first { track in
                !isLanguage(track, originalLanguage) && !(track.language ?? "").isEmpty
            }?.id
        case .sub:
            return tracks.first { isLanguage($0, originalLanguage) }?.id
        default:
            return nil
        }
    }

    /// Whether the tracks hold both the original language and another one: the stream itself can switch.
    public static func tracksOfferBoth(_ tracks: [AudioTrack], originalLanguage: String = "ja") -> Bool {
        let original = tracks.contains { isLanguage($0, originalLanguage) }
        let other = tracks.contains { track in
            !isLanguage(track, originalLanguage) && (track.language.map { !$0.isEmpty && $0 != "und" } ?? false)
        }
        return original && other
    }

    /// The kind an audio track stands for: the original language is sub, anything else known is dub.
    public static func kind(of track: AudioTrack, originalLanguage: String = "ja") -> StreamKind? {
        if isLanguage(track, originalLanguage) {
            return .sub
        }
        guard let lang = track.language, !lang.isEmpty, lang != "und" else { return nil }
        return .dub
    }

    static func isLanguage(_ track: AudioTrack, _ lang: String) -> Bool {
        if MediaLanguage.matches(track.language, lang) {
            return true
        }
        let name = MediaLanguage.displayName(lang).lowercased()
        return track.name.lowercased().contains(name)
    }

    // MARK: Text

    private static func labelText(_ stream: MediaStream) -> String {
        [stream.label, stream.quality].compactMap(\.self).joined(separator: " ").lowercased()
    }

    /// Whole-word match, so "subway" or "dubai" don't count.
    static func containsWord(_ text: String, _ words: [String]) -> Bool {
        let tokens = text.split { !$0.isLetter }.map(String.init)
        return tokens.contains { words.contains($0) }
    }
}
