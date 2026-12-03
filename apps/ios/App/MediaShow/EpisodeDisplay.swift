import Foundation

/// An episode row as the Episodes tab shows it: the stored episode with the extras filled in.
struct ShowEpisode: Identifiable, Hashable {
    var episode: PlayerEpisode
    /// The source's title, else ani.zip's or Cinemeta's when the source's only says "Episode N".
    var title: String
    var still: String?
    var durationMs: Int64
    var airDate: Date?
    var rating: Double?

    var id: Int64 {
        episode.id
    }

    init(_ episode: PlayerEpisode, extra: EpisodeExtra?) {
        self.episode = episode
        let own = episode.title.trimmingCharacters(in: .whitespaces)
        let generic = own.isEmpty || EpisodeExtras.isGeneric(own)
        title = generic ? extra?.title ?? own : own
        still = episode.stillURL?.absoluteString ?? extra?.image
        durationMs = episode.durationMs > 0 ? episode.durationMs : Int64(extra?.runtimeMinutes ?? 0) * 60000
        airDate = extra?.airDate
        rating = extra?.rating
    }

    var progress: Double {
        durationMs > 0 && !episode.seen ? min(1, Double(episode.positionMs) / Double(durationMs)) : 0
    }

    /// "E5 · Title", or "E5" when there's no real title.
    var heading: String {
        let label = episode.numberLabel
        return title.isEmpty || EpisodeExtras.isGeneric(title) ? label : "\(label) · \(title)"
    }
}

/// The Episodes tab's display options. Extras are opt-in: air dates start hidden, ratings show when known.
struct EpisodeDisplay: Hashable, Sendable {
    var descending = false
    var grid = false
    var showAirDates = false
    var showRatings = true
    var hideWatched = false
    var hideFiller = false

    /// `d=0;g=0;a=0;r=1;w=0;f=0`, as Android stores it.
    var encoded: String {
        [("d", descending), ("g", grid), ("a", showAirDates), ("r", showRatings), ("w", hideWatched), ("f", hideFiller)]
            .map { "\($0.0)=\($0.1 ? 1 : 0)" }
            .joined(separator: ";")
    }

    /// Unknown or missing keys keep their defaults, so older or newer values still read.
    static func decode(_ raw: String?) -> EpisodeDisplay? {
        guard let raw, !raw.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        var values: [String: Bool] = [:]
        for part in raw.split(separator: ";") {
            let pieces = part.split(separator: "=", maxSplits: 1).map(String.init)
            guard let key = pieces.first, !key.isEmpty else { continue }
            values[key] = pieces.count > 1 && pieces[1] == "1"
        }
        var display = EpisodeDisplay()
        display.descending = values["d"] ?? display.descending
        display.grid = values["g"] ?? display.grid
        display.showAirDates = values["a"] ?? display.showAirDates
        display.showRatings = values["r"] ?? display.showRatings
        display.hideWatched = values["w"] ?? display.hideWatched
        display.hideFiller = values["f"] ?? display.hideFiller
        return display
    }

    /// The rows to show: `query` matches an episode number ("5", "E5", "ep 5") or part of the title; the hide options
    /// drop rows; the order is season then number, flipped when descending.
    func apply(_ rows: [ShowEpisode], query: String) -> [ShowEpisode] {
        let needle = query.trimmingCharacters(in: .whitespaces)
        let number = Self.number(in: needle)
        let filtered = rows.filter { row in
            if hideWatched, row.episode.seen {
                return false
            }
            if hideFiller, row.episode.filler {
                return false
            }
            guard !needle.isEmpty else { return true }
            return (number != nil && row.episode.number == number)
                || row.title.localizedCaseInsensitiveContains(needle)
        }
        let ordered = filtered.sorted { ($0.episode.season ?? 0, $0.episode.number) < (
            $1.episode.season ?? 0,
            $1.episode.number
        ) }
        return descending ? ordered.reversed() : ordered
    }

    private static func number(in needle: String) -> Double? {
        let pattern = "^(?:e|ep|episode)?\\s*\\.?\\s*(\\d+(?:\\.\\d+)?)$"
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
              let match = regex.firstMatch(in: needle, range: NSRange(needle.startIndex..., in: needle)),
              let range = Range(match.range(at: 1), in: needle) else { return nil }
        return Double(needle[range])
    }
}

/// Per-title display options that fall back to the user's default for every title.
struct EpisodeDisplayStore {
    static let defaultKey = "pref_media_episode_display"

    var defaults: UserDefaults = .standard

    static func key(for mediaKey: String) -> String {
        "\(defaultKey)_\(stableHash(mediaKey))"
    }

    func get(_ mediaKey: String) -> EpisodeDisplay {
        EpisodeDisplay.decode(defaults.string(forKey: Self.key(for: mediaKey)))
            ?? EpisodeDisplay.decode(defaults.string(forKey: Self.defaultKey))
            ?? EpisodeDisplay()
    }

    func set(_ mediaKey: String, _ display: EpisodeDisplay) {
        defaults.set(display.encoded, forKey: Self.key(for: mediaKey))
    }

    /// Makes `display` the default and drops this title's own options so it follows the default from now on.
    func setDefault(_ mediaKey: String, _ display: EpisodeDisplay) {
        defaults.set(display.encoded, forKey: Self.defaultKey)
        defaults.removeObject(forKey: Self.key(for: mediaKey))
    }

    func hasOwn(_ mediaKey: String) -> Bool {
        defaults.string(forKey: Self.key(for: mediaKey)) != nil
    }

    /// FNV-1a, so the key is the same on every launch (Swift's `hashValue` is not).
    static func stableHash(_ text: String) -> String {
        let value = text.utf8.reduce(UInt64(14_695_981_039_346_656_037)) { ($0 ^ UInt64($1)) &* 1_099_511_628_211 }
        return String(value, radix: 16)
    }
}
