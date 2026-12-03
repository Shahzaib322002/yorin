import Foundation
import MediaCore

/// What the player remembers per title: the subtitle language (or that subtitles were turned off) and the audio
/// rendition, so the next episode starts the same way.
struct TitleTrackChoice: Codable, Equatable {
    var subtitleLang: String?
    var subtitleLabel: String?
    var subtitleOff = false
    var audioLang: String?
    var audioName: String?
    /// Sub or dub for the title: the show page, the source sheet and the player read and write this one value.
    var kind: StreamKind?
}

/// Per-title track memory in UserDefaults, keyed by the media row id (or the title for sessions without one).
@MainActor
final class TitleTrackMemory {
    static let shared = TitleTrackMemory(defaults: .standard)

    private static let key = "player_title_tracks"
    private let defaults: UserDefaults
    private var choices: [String: TitleTrackChoice]

    init(defaults: UserDefaults) {
        self.defaults = defaults
        choices = defaults.data(forKey: Self.key)
            .flatMap { try? JSONDecoder().decode([String: TitleTrackChoice].self, from: $0) } ?? [:]
    }

    static func key(mediaID: Int64?, title: String) -> String {
        mediaID.map { "media-\($0)" } ?? "title-\(title.lowercased())"
    }

    func choice(for key: String) -> TitleTrackChoice? {
        choices[key]
    }

    /// The title's Sub / Dub choice, nil when it was never picked.
    func kind(for key: String) -> StreamKind? {
        choices[key]?.kind
    }

    /// Sets the title's Sub / Dub choice. A remembered audio track goes with a change, so the next episode doesn't
    /// switch back to the old language.
    func setKind(_ kind: StreamKind, for key: String) {
        guard choices[key]?.kind != kind else { return }
        update(key) { choice in
            choice.kind = kind
            choice.audioName = nil
            choice.audioLang = nil
        }
    }

    func update(_ key: String, _ change: (inout TitleTrackChoice) -> Void) {
        var choice = choices[key] ?? TitleTrackChoice()
        change(&choice)
        choices[key] = choice
        if let data = try? JSONEncoder().encode(choices) {
            defaults.set(data, forKey: Self.key)
        }
    }
}

/// Which subtitle track a stream starts with.
enum SubtitlePick: Equatable {
    case track(SubtitleRef)
    /// The user turned subtitles off for this title.
    case off
    /// Nothing fits (or a dub, which starts without subtitles).
    case none
}

/// Subtitle and audio selection: per-title memory first, then the ordered preferred languages.
enum SubtitleSelection {
    /// URL scheme for subtitle renditions inside an HLS stream (`embedded:2` is the third legible option).
    static let embeddedScheme = "embedded:"

    static func embeddedRef(index: Int, name: String, lang: String?) -> SubtitleRef {
        SubtitleRef(url: "\(embeddedScheme)\(index)", label: name, lang: lang, format: "embedded")
    }

    static func embeddedIndex(_ ref: SubtitleRef) -> Int? {
        guard ref.url.hasPrefix(embeddedScheme) else { return nil }
        return Int(ref.url.dropFirst(embeddedScheme.count))
    }

    /// Whether a track is in `lang`, by its code or, for sites that only label tracks, by its name.
    static func matches(_ ref: SubtitleRef, lang: String) -> Bool {
        if MediaLanguage.matches(ref.lang, lang) {
            return true
        }
        let name = MediaLanguage.displayName(lang).lowercased()
        return ref.lang == nil && ref.label.lowercased().hasPrefix(name)
    }

    /// The best track in `lang`: the one the source marks as default, else the first.
    static func best(in tracks: [SubtitleRef], lang: String) -> SubtitleRef? {
        let inLanguage = tracks.filter { matches($0, lang: lang) }
        return inLanguage.first { $0.isDefault == true } ?? inLanguage.first
    }

    /// The track to start with, and whether OpenSubtitles should be asked because the wanted language is missing.
    static func pick(
        tracks: [SubtitleRef],
        kind: StreamKind,
        memory: TitleTrackChoice?,
        preferred: [String]
    ) -> (pick: SubtitlePick, wantsOnline: Bool) {
        if memory?.subtitleOff == true {
            return (.off, false)
        }
        if let lang = memory?.subtitleLang {
            let sameLabel = tracks.first { $0.label == memory?.subtitleLabel && matches($0, lang: lang) }
            if let match = sameLabel ?? best(in: tracks, lang: lang) {
                return (.track(match), false)
            }
            return (.none, true)
        }
        // Dubs start without subtitles unless the title says otherwise.
        if kind == .dub {
            return (.none, false)
        }
        for lang in preferred {
            if let match = best(in: tracks, lang: lang) {
                return (.track(match), false)
            }
        }
        let fallback = tracks.first { $0.isDefault == true } ?? tracks.first
        return (fallback.map(SubtitlePick.track) ?? .none, !preferred.isEmpty)
    }

    /// The languages to look for online, the remembered one first.
    static func onlineLanguages(memory: TitleTrackChoice?, preferred: [String]) -> [String] {
        var result: [String] = []
        for lang in [memory?.subtitleLang].compactMap(\.self) + preferred
            where !result.contains(where: { MediaLanguage.matches($0, lang) }) {
            result.append(lang)
        }
        return result
    }

    /// The first online result in a wanted language, in the order of `languages`.
    static func bestOnline(_ results: [SubtitleRef], languages: [String]) -> SubtitleRef? {
        for lang in languages {
            if let match = results.first(where: { matches($0, lang: lang) }) {
                return match
            }
        }
        return nil
    }

    /// The audio rendition to switch to, nil to keep the stream's default: the remembered language, else for a dub
    /// preference the first rendition in a preferred subtitle language (the language the viewer reads is the one
    /// they want to hear).
    static func pickAudio(
        _ options: [PlayerAudioOption],
        memory: TitleTrackChoice?,
        preference: AudioPreference,
        preferred: [String]
    ) -> Int? {
        guard options.count > 1 else { return nil }
        if let name = memory?.audioName, let match = options.first(where: { $0.name == name }) {
            return match.id
        }
        if let lang = memory?.audioLang,
           let match = options.first(where: { MediaLanguage.matches($0.language, lang) }) {
            return match.id
        }
        guard preference == .dub else { return nil }
        for lang in preferred {
            if let match = options.first(where: { MediaLanguage.matches($0.language, lang) }) {
                return match.id
            }
        }
        return nil
    }
}

/// Turns `AVPlayerItemLegibleOutput` deliveries (the lines on screen from a time on) into cues, so embedded HLS
/// subtitles go through the same `CueIndex`, delay and style as downloaded ones. A delivery ends the open cue and
/// starts the next; an empty one just ends it.
struct LegibleCueCollector {
    /// How long an open cue shows before its end is known.
    static let provisionalMs: Int64 = 6000
    /// Gaps longer than this mean a seek, not a cue's length.
    static let maxCueMs: Int64 = 20000

    private(set) var finished: [Int64: SubtitleCue] = [:]
    private var open: (startMs: Int64, text: String)?

    mutating func receive(lines: [String], atMs time: Int64) {
        if let open, time > open.startMs, time - open.startMs <= Self.maxCueMs {
            finished[open.startMs] = SubtitleCue(startMs: open.startMs, endMs: time, text: open.text)
        }
        open = nil
        let text = lines.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
        if !text.isEmpty {
            open = (time, text)
        }
    }

    /// Finished cues plus the open one with a provisional end.
    var cues: [SubtitleCue] {
        var all = Array(finished.values)
        if let open, finished[open.startMs] == nil {
            all.append(SubtitleCue(startMs: open.startMs, endMs: open.startMs + Self.provisionalMs, text: open.text))
        }
        return all.sorted { $0.startMs < $1.startMs }
    }

    mutating func reset() {
        finished = [:]
        open = nil
    }
}

/// Two-tap sync: "Voice heard" when a line is spoken and "Subtitle seen" when its subtitle shows, in either order.
/// Each pair is a point for `SubtitleSync`; one pair fixes the delay, two pairs far enough apart fix the speed too.
struct SubtitleSyncSession {
    enum Mark {
        case voice, subtitle
    }

    /// Pairs closer than this only refine the delay.
    static let minimumSpanMs: Int64 = 60000

    private(set) var voiceMs: Int64?
    private(set) var subtitleMs: Int64?
    private(set) var pairs: [(cueMs: Int64, tapMs: Int64)] = []

    var waitingFor: Mark? {
        switch (voiceMs, subtitleMs) {
        case (nil, nil): nil
        case (nil, _): .voice
        default: .subtitle
        }
    }

    /// Records a tap at the playback position; returns the new delay and skew once a pair is complete.
    mutating func mark(
        _ mark: Mark,
        atMs position: Int64,
        delayMs: Int64,
        skew: Double
    ) -> (delayMs: Int64, skew: Double)? {
        switch mark {
        case .voice: voiceMs = position
        case .subtitle: subtitleMs = position
        }
        guard let voice = voiceMs, let shown = subtitleMs else { return nil }
        voiceMs = nil
        subtitleMs = nil
        // Where the line sits in the file: shown = cue × skew + delay.
        let cue = Int64((Double(shown - delayMs) / (skew > 0 ? skew : 1)).rounded())
        pairs.append((cue, voice))
        guard let first = pairs.first, let last = pairs.last, abs(last.cueMs - first.cueMs) >= Self.minimumSpanMs
        else {
            return SubtitleSync.solve(cueAMs: cue, tapAMs: voice, cueBMs: cue, tapBMs: voice)
        }
        return SubtitleSync.solve(cueAMs: first.cueMs, tapAMs: first.tapMs, cueBMs: last.cueMs, tapBMs: last.tapMs)
    }

    mutating func reset() {
        voiceMs = nil
        subtitleMs = nil
        pairs = []
    }
}
