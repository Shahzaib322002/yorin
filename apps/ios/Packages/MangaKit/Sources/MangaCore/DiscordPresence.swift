import Foundation

/// Discord Rich Presence rules (`docs/discord-presence.md`): a Swift port of `crates/yorin-presence`.
/// `discordActivity(event:settings:now:)` is pure: it decides what, if anything, the profile shows. The fixture group
/// `discordPresence` in `contracts/fixtures/logic-cases.json` is what every platform passes.
///
/// Never in an activity: the source, add-on, server or file name. Only AniList and TMDB cover URLs leave the device.
/// A title without such a cover gets AniList's, looked up by the sink (never here) and passed in as `resolvedCover`.
public enum DiscordPresence {
    /// The Discord application id (public).
    public static let applicationID = "1577687117272711278"
    /// Discord rejects text over 128 characters.
    public static let maxText = 128
    /// Art asset keys of the application.
    public static let assetIcon = "yorin"
    public static let assetLogo = "logo"
    public static let assetPaused = "paused"
    /// Branding: tooltips and the button every activity carries.
    public static let brand = "Yorin"
    public static let iconText = "Yorin · yorin.app"
    public static let website = "https://yorin.app"

    public enum Kind: String, Decodable, Sendable { case episode, movie, manga, novel }
    public enum Playback: String, Decodable, Sendable { case playing, paused }

    /// One moment of playback or reading, as the Continue on hooks see it.
    public struct Event: Decodable, Equatable, Sendable {
        public var kind: Kind = .episode
        public var title = ""
        public var playback: Playback = .playing
        /// Episodes: season and episode number (either may be missing). Manga and novels: `episode` is the chapter.
        public var season: Double?
        public var episode: Double?
        public var unitTitle: String?
        public var year: Int?
        public var positionMs: Int64 = 0
        public var durationMs: Int64 = 0
        /// Manga: 1-based page and page count. Novels: `percent` 0-100.
        public var page: Int?
        public var pageCount: Int?
        public var percent: Int?
        /// When the reader opened (ms since the epoch).
        public var openedAtMs: Int64?
        /// The cover URL the title has; used only when AniList or TMDB serves it.
        public var cover: String?
        /// The AniList cover the sink resolved; used only when `cover` is not an AniList / TMDB URL.
        public var resolvedCover: String?
        public var anilistId: Int64?
        /// AniList `isAdult`, or an NSFW source.
        public var adult = false
        public var incognito = false
        /// Anything from Friends (either build).
        public var friends = false

        public init(kind: Kind = .episode, title: String = "") {
            self.kind = kind
            self.title = title
        }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: Keys.self)
            kind = try c.decodeIfPresent(Kind.self, forKey: .kind) ?? .episode
            title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
            playback = try c.decodeIfPresent(Playback.self, forKey: .playback) ?? .playing
            season = try c.decodeIfPresent(Double.self, forKey: .season)
            episode = try c.decodeIfPresent(Double.self, forKey: .episode)
            unitTitle = try c.decodeIfPresent(String.self, forKey: .unitTitle)
            year = try c.decodeIfPresent(Int.self, forKey: .year)
            positionMs = try c.decodeIfPresent(Int64.self, forKey: .positionMs) ?? 0
            durationMs = try c.decodeIfPresent(Int64.self, forKey: .durationMs) ?? 0
            page = try c.decodeIfPresent(Int.self, forKey: .page)
            pageCount = try c.decodeIfPresent(Int.self, forKey: .pageCount)
            percent = try c.decodeIfPresent(Int.self, forKey: .percent)
            openedAtMs = try c.decodeIfPresent(Int64.self, forKey: .openedAtMs)
            cover = try c.decodeIfPresent(String.self, forKey: .cover)
            resolvedCover = try c.decodeIfPresent(String.self, forKey: .resolvedCover)
            anilistId = try c.decodeIfPresent(Int64.self, forKey: .anilistId)
            adult = try c.decodeIfPresent(Bool.self, forKey: .adult) ?? false
            incognito = try c.decodeIfPresent(Bool.self, forKey: .incognito) ?? false
            friends = try c.decodeIfPresent(Bool.self, forKey: .friends) ?? false
        }

        private enum Keys: String, CodingKey {
            case kind, title, playback, season, episode, unitTitle, year, positionMs, durationMs, page, pageCount
            case percent, openedAtMs, cover, resolvedCover, anilistId, adult, incognito, friends
        }
    }

    public struct Settings: Decodable, Equatable, Sendable {
        public var enabled = false
        public var showTitles = true
        public var showCovers = true
        public var anilistButton = true
        public var hideAdult = true
        public var shareVideo = true
        public var shareManga = true
        public var shareBooks = true

        /// The plan's defaults, except `enabled`: off until the user turns it on.
        public init() {}

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: Keys.self)
            enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
            showTitles = try c.decodeIfPresent(Bool.self, forKey: .showTitles) ?? true
            showCovers = try c.decodeIfPresent(Bool.self, forKey: .showCovers) ?? true
            anilistButton = try c.decodeIfPresent(Bool.self, forKey: .anilistButton) ?? true
            hideAdult = try c.decodeIfPresent(Bool.self, forKey: .hideAdult) ?? true
            shareVideo = try c.decodeIfPresent(Bool.self, forKey: .shareVideo) ?? true
            shareManga = try c.decodeIfPresent(Bool.self, forKey: .shareManga) ?? true
            shareBooks = try c.decodeIfPresent(Bool.self, forKey: .shareBooks) ?? true
        }

        private enum Keys: String, CodingKey {
            case enabled, showTitles, showCovers, anilistButton, hideAdult, shareVideo, shareManga, shareBooks
        }
    }

    public enum ActivityType: String, Equatable, Sendable { case playing, watching }

    public struct Button: Decodable, Equatable, Sendable {
        public var label: String
        public var url: String
    }

    /// `startMs` / `endMs` are milliseconds since the epoch; Discord takes seconds (the sink divides).
    public struct Activity: Equatable, Sendable {
        public var type: ActivityType
        public var details: String
        public var state: String?
        public var startMs: Int64?
        public var endMs: Int64?
        /// An `https` cover URL (AniList / TMDB) or the asset key `logo`.
        public var largeImage: String
        /// Tooltip of the large image: "<title> · Yorin" (just "Yorin" while titles are hidden).
        public var largeText: String
        public var smallImage: String
        public var smallText: String
        public var buttons: [Button]
    }

    /// Hosts whose covers are public and carry no source: AniList and TMDB.
    public static func publicCover(_ url: String) -> Bool {
        guard url.hasPrefix("https://") else { return false }
        let rest = url.dropFirst("https://".count)
        let host = rest.prefix { !"/?#".contains($0) }
        return !host.contains("@") && !host.contains(":")
            && ["s4.anilist.co", "img.anili.st", "image.tmdb.org"].contains(String(host))
    }

    /// What the profile shows for `event`, or nil for nothing (and the sink clears it). `now` is the wall clock in ms.
    public static func activity(_ event: Event, _ settings: Settings, now: Int64) -> Activity? {
        guard settings.enabled, !event.incognito, !event.friends else { return nil }
        if settings.hideAdult, event.adult {
            return nil
        }
        let allowed = switch event.kind {
        case .episode, .movie: settings.shareVideo
        case .manga: settings.shareManga
        case .novel: settings.shareBooks
        }
        guard allowed else { return nil }
        let reading = event.kind == .manga || event.kind == .novel
        let paused = event.playback == .paused
        let title = event.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let titled = settings.showTitles && !title.isEmpty

        var details: String
        var state: String?
        if titled {
            state = switch event.kind {
            case .episode: episodeLine(event)
            case .movie: event.year.map(String.init)
            case .manga, .novel: chapterLine(event)
            }
            details = reading ? "Reading \(title)" : title
        } else {
            details = switch event.kind {
            case .episode: "Watching anime"
            case .movie: "Watching a movie"
            case .manga: "Reading manga"
            case .novel: "Reading a book"
            }
        }
        if paused, !reading {
            state = state.map { "Paused · \($0)" } ?? "Paused"
        }

        var start: Int64?
        var end: Int64?
        if reading {
            start = event.openedAtMs
        } else if !paused {
            let duration = max(event.durationMs, 0)
            let position = duration > 0 ? min(max(event.positionMs, 0), duration) : max(event.positionMs, 0)
            start = now - position
            end = duration > 0 ? now - position + duration : nil
        }

        let cover = [event.cover, event.resolvedCover].compactMap(\.self)
            .first { titled && settings.showCovers && publicCover($0) }
        var buttons = [Button(label: "Get Yorin", url: website)]
        if let id = event.anilistId, id > 0, titled, settings.anilistButton {
            buttons.append(Button(
                label: "View on AniList",
                url: "https://anilist.co/\(event.kind == .manga ? "manga" : "anime")/\(id)"
            ))
        }
        // The tooltip keeps its " · Yorin" tail: cut the title, not the brand.
        let largeText = titled
            ? "\(trim(title, to: maxText - " · ".unicodeScalars.count - brand.unicodeScalars.count)) · \(brand)"
            : brand
        let smallPaused = paused && !reading
        return Activity(
            type: reading ? .playing : .watching,
            details: trim(details),
            state: state.map { trim($0) },
            startMs: start,
            endMs: end,
            largeImage: cover ?? assetLogo,
            largeText: largeText,
            smallImage: smallPaused ? assetPaused : assetIcon,
            smallText: smallPaused ? "Paused" : iconText,
            buttons: buttons
        )
    }

    /// Whether a comma-separated genre list marks a title as 18+ (the local stand-in for AniList's `isAdult`, which
    /// the sink adds once it has looked the title up).
    public static func looksAdult(genres: String?) -> Bool {
        guard let genres else { return false }
        let adult: Set = ["hentai", "adult", "erotica", "smut", "18+", "pornographic", "mature (18+)"]
        return genres.split(separator: ",")
            .contains { adult.contains($0.trimmingCharacters(in: .whitespaces).lowercased()) }
    }

    // MARK: Text

    static func trim(_ text: String, to max: Int = maxText) -> String {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let scalars = Array(text.unicodeScalars)
        guard scalars.count > max else { return text }
        var out = String(String.UnicodeScalarView(scalars.prefix(max - 1)))
        out = out.trimmingCharacters(in: .whitespacesAndNewlines)
        return out + "…"
    }

    private static func number(_ n: Double) -> String {
        n.rounded(.towardZero) == n ? String(Int64(n)) : "\(n)"
    }

    private static func episodeLine(_ e: Event) -> String? {
        var parts: [String] = []
        if let s = e.season, s >= 0 {
            parts.append("S\(number(s))")
        }
        if let n = e.episode, n >= 0 {
            parts.append("E\(number(n))")
        }
        let head = parts.joined(separator: " · ")
        let name = e.unitTitle?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty
        switch (head.isEmpty, name) {
        case (true, nil): return nil
        case let (true, name?): return name
        case (false, nil): return head
        case let (false, name?): return "\(head): \(name)"
        }
    }

    private static func chapterLine(_ e: Event) -> String? {
        let name = e.unitTitle?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty
        let chapter: String? = if let n = e.episode, n >= 0 {
            "Chapter \(number(n))"
        } else {
            name
        }
        let tail: String? = if e.kind == .manga {
            switch (e.page.flatMap { $0 > 0 ? $0 : nil }, e.pageCount.flatMap { $0 > 0 ? $0 : nil }) {
            case let (p?, c?): "page \(p)/\(c)"
            case let (p?, nil): "page \(p)"
            default: nil
            }
        } else {
            e.percent.map { "\(min(max($0, 0), 100))%" }
        }
        switch (chapter, tail) {
        case let (c?, t?): return "\(c) · \(t)"
        case let (c?, nil): return c
        case let (nil, t?): return t
        default: return nil
        }
    }
}

private extension String {
    var nonEmpty: String? {
        isEmpty ? nil : self
    }
}
