import Foundation
import SwiftUI

/// A card's rarity (tools/cards/CARD_SPEC.md §2), lowest first.
enum CardGrade: String, Codable, CaseIterable, Comparable, Sendable, Identifiable {
    case common = "C"
    case uncommon = "U"
    case rare = "R"
    case epic = "E"
    case legendary = "L"
    case mythic = "M"
    case secret = "S"

    var id: String {
        rawValue
    }

    /// 0 for C … 6 for S.
    var tier: Int {
        Self.allCases.firstIndex(of: self) ?? 0
    }

    static func < (lhs: CardGrade, rhs: CardGrade) -> Bool {
        lhs.tier < rhs.tier
    }

    /// The rank shown to players (Shiori Cards v1.2): C→E, U→D, R→C, E→B, L→A, M→S, S→SR. Only
    /// the display changes; the stored code, its decoding and the order stay as they are.
    var rank: String {
        switch self {
        case .common: "E"
        case .uncommon: "D"
        case .rare: "C"
        case .epic: "B"
        case .legendary: "A"
        case .mythic: "S"
        case .secret: "SR"
        }
    }

    /// The grade for a display rank ("A" → Legendary), nil for an unknown one.
    init?(rank: String) {
        guard let grade = Self.allCases.first(where: { $0.rank == rank.uppercased() }) else { return nil }
        self = grade
    }

    /// "Rank A".
    var name: String {
        "Rank \(rank)"
    }

    /// "Rank A" (the album filters, labels and the detail's info row).
    var label: String {
        name
    }

    /// The rank's edge colour (Cards v1.2 brief §6); S is meant against obsidian.
    var rankHex: String {
        switch self {
        case .common: "#AAB0B8"
        case .uncommon: "#55B99D"
        case .rare: "#538DCB"
        case .epic: "#A968D8"
        case .legendary: "#D6B774"
        case .mythic: "#CDDCE7"
        case .secret: "#F0E8DE"
        }
    }

    /// Pulls of this grade or better show in the Arena feed.
    var isFeedWorthy: Bool {
        self >= .rare
    }

    /// Confetti on the reveal.
    var celebrates: Bool {
        self >= .legendary
    }
}

/// The 13 themes (§3).
enum CardTheme: String, Codable, CaseIterable, Sendable, Identifiable {
    case action, romance, fantasy, horror, comedy, scifi, sports
    case sliceOfLife = "slice_of_life"
    case drama, mystery
    case martialArts = "martial_arts"
    case isekai, neutral

    var id: String {
        rawValue
    }

    var name: String {
        switch self {
        case .scifi: "Sci-fi"
        case .sliceOfLife: "Slice of life"
        case .martialArts: "Martial arts"
        default: rawValue.capitalized
        }
    }
}

/// POWER · AURA · DRAMA, 0–99 each.
struct CardStats: Codable, Equatable, Hashable, Sendable {
    var power: Int
    var aura: Int
    var drama: Int

    var total: Int {
        power + aura + drama
    }
}

/// The judge's scores (0–10) plus what the server noted while deciding. Cards graded by v3
/// (`pipeline_version` 3) also carry the rank progress (`CardRankProgress`); every field is optional
/// so older cards still open.
struct CardScores: Codable, Equatable, Hashable, Sendable {
    var composition: Double?
    var emotion: Double?
    var action: Double?
    var iconic: Double?
    var story: Double?
    var artQuality: Double?
    var quality: Double?
    var rankScore: Double?
    var nextRankScore: Double?
    var pointsToNextRank: Double?
    var rankProgress: Double?
    /// The stored grade code of the next rank (nil at SR).
    var nextGrade: String?
    /// The limit that kept the card below its score's rank, when one did.
    var rankHeldBy: String?
    var suggestedGrade: String?
    var baseGrade: String?
    var luck: String?
    /// The grey bars in the uploaded art (a crop zoomed out past aspect-fill); nil without.
    var artFill: CardArtFill?

    enum CodingKeys: String, CodingKey {
        case composition, emotion, action, iconic, story, quality, luck
        case artFill = "art_fill"
        case artQuality = "art_quality"
        case rankScore = "rank_score"
        case nextRankScore = "next_rank_score"
        case pointsToNextRank = "points_to_next_rank"
        case rankProgress = "rank_progress"
        case nextGrade = "next_grade"
        case rankHeldBy = "rank_held_by"
        case suggestedGrade = "suggested_grade"
        case baseGrade = "base_grade"
    }
}

/// One row of `cards` (backend/README.md v7).
struct ShioriCard: Codable, Equatable, Hashable, Sendable, Identifiable {
    var id: String
    var owner: String
    var serial: Int
    /// The raw grade code; `grade` reads it.
    var gradeCode: String
    var themeCode: String
    var effects: [String]
    var cardName: String
    var flavor: String
    var stats: CardStats
    var accentHex: String?
    var scores: CardScores?
    var seriesKey: String?
    var seriesTitle: String
    var sourceName: String?
    var chapterName: String?
    var chapterNumber: Double?
    var genres: [String]?
    var artPath: String
    var createdAt: Date
    var season: Int
    var favorite: Bool
    /// The AI-made frame (CARD_SPEC §12): none (C, U), pending, ready or failed.
    var frameStatusCode: String?
    /// The object in `card-frames` once ready.
    var framePath: String?
    /// When the frame became ready (server clock; 009_card_renders.sql).
    var frameReadyAt: Date?
    /// The owner's rendered card in `card-renders` ("<owner>/<card id>.png"), for Discord.
    var renderPath: String?
    /// When the render was last uploaded (server clock).
    var renderUpdatedAt: Date?
    /// What the ready frame image is: "border" (a frame around the art) or "edit" (the whole
    /// card, name lettering included). Missing or unknown reads as border.
    var frameStyleCode: String?
    /// An animated card edit (L/M/S): its GIF in `card-frames`, else nil.
    var frameAnimPath: String?

    enum CodingKeys: String, CodingKey {
        case id, owner, serial, effects, flavor, stats, scores, genres, season, favorite
        case frameStatusCode = "frame_status"
        case framePath = "frame_path"
        case frameReadyAt = "frame_ready_at"
        case renderPath = "render_path"
        case renderUpdatedAt = "render_updated_at"
        case frameStyleCode = "frame_style"
        case frameAnimPath = "frame_anim"
        case gradeCode = "grade"
        case themeCode = "theme"
        case cardName = "card_name"
        case accentHex = "accent_hex"
        case seriesKey = "series_key"
        case seriesTitle = "series_title"
        case sourceName = "source_name"
        case chapterName = "chapter_name"
        case chapterNumber = "chapter_number"
        case artPath = "art_path"
        case createdAt = "created_at"
    }

    var grade: CardGrade {
        CardGrade(rawValue: gradeCode) ?? .common
    }

    var theme: CardTheme {
        CardTheme(rawValue: themeCode) ?? .neutral
    }

    var frameStatus: CardFrameStatus {
        frameStatusCode.flatMap(CardFrameStatus.init(rawValue:)) ?? .none
    }

    /// The custom frame to draw instead of the pack's.
    var customFramePath: String? {
        frameStatus == .ready ? framePath : nil
    }

    var frameStyle: CardFrameStyle {
        frameStyleCode.flatMap(CardFrameStyle.init(rawValue:)) ?? .border
    }

    /// Whether the card shows as an AI card edit: the ready frame image (or GIF) is the whole card.
    var isCardEdit: Bool {
        frameStyle == .edit && frameImagePath != nil
    }

    /// What still renders draw as the frame: `frame_path` (a PNG, or for an animated card the GIF,
    /// whose frame 0 is decoded), else an edit's `frame_anim`.
    var frameImagePath: String? {
        customFramePath ?? frameAnimationPath
    }

    /// The animated card edit's GIF in `card-frames` (a "card-frames/" prefix dropped), when the
    /// card is a ready edit: `frame_anim`, else a `frame_path` that is a GIF (L/M/S store one object
    /// for both). Otherwise the still shows.
    var frameAnimationPath: String? {
        guard frameStyle == .edit, frameStatus == .ready else { return nil }
        let gif = framePath.flatMap { $0.lowercased().hasSuffix(".gif") ? $0 : nil }
        guard let path = frameAnimPath.flatMap({ $0.isEmpty ? nil : $0 }) ?? gif else { return nil }
        let prefix = CardBucket.frames + "/"
        return path.hasPrefix(prefix) ? String(path.dropFirst(prefix.count)) : path
    }

    /// "No. 0042" (CardSpec.cardNumber).
    var serialText: String {
        CardSpec.cardNumber(serial)
    }

    /// "S1·2026": the Arena season and the pull's year in the Arena's zone.
    func seasonText(zone: TimeZone) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return "S\(season)·\(calendar.component(.year, from: createdAt))"
    }

    /// "Ch. 41" from the number, else the chapter's name.
    var chapterText: String {
        if let number = chapterNumber, number >= 0 {
            let text = number.truncatingRemainder(dividingBy: 1) == 0 ? "\(Int(number))" : "\(number)"
            return "Ch. \(text)"
        }
        return chapterName ?? ""
    }

    /// The info plate's first line: "Series title · Ch. 41".
    var seriesLine: String {
        let chapter = chapterText
        return chapter.isEmpty ? seriesTitle : "\(seriesTitle) · \(chapter)"
    }
}

/// The custom frame's progress (CARD_SPEC §12).
enum CardFrameStatus: String, Codable, Sendable {
    case none, pending, ready, failed

    /// Whether the app keeps polling the card.
    var isWaiting: Bool {
        self == .pending
    }

    /// The statuses a card may move to from this one; the server never goes back.
    func canMove(to next: CardFrameStatus) -> Bool {
        switch self {
        case .pending: next == .ready || next == .failed || next == .pending
        case .none, .ready, .failed: next == self
        }
    }

    /// The status a fresh pull of `grade` starts with.
    static func initial(for grade: CardGrade) -> CardFrameStatus {
        grade >= .rare ? .pending : .none
    }
}

/// What a ready custom frame image holds (CARD_SPEC §12): a border around the art (the app
/// still draws the name, series line and footer) or a full card edit (R/E/L/M/S: the AI drew the
/// whole card: scene, frame, gem, name and flavor; the app draws nothing over it). L/M/S edits
/// may also come animated (`frame_anim`).
enum CardFrameStyle: String, Codable, Sendable {
    case border, edit
}

/// What the reader knows about the series when a card is made.
struct CardSeriesContext: Equatable, Sendable {
    var seriesTitle: String
    var sourceName: String
    var chapterName: String
    var chapterNumber: Double?
    var genres: [String]
    var seriesKey: String
}

/// The body of `POST /functions/v1/pull-card`.
struct CardPullRequest: Encodable, Equatable, Sendable {
    var artPath: String
    var seriesTitle: String
    var sourceName: String
    var chapterName: String
    var chapterNumber: Double?
    var genres: [String]
    var seriesKey: String
    /// The player's own name for the card; nil lets the server's AI name it.
    var cardName: String?
    /// The grey bars in the uploaded art; sent only when there are any.
    var artFill: CardArtFill?

    init(artPath: String, context: CardSeriesContext, cardName: String? = nil, artFill: CardArtFill? = nil) {
        self.artPath = artPath
        self.cardName = CardRules.normalizedName(cardName)
        self.artFill = artFill
        seriesTitle = context.seriesTitle
        sourceName = context.sourceName
        chapterName = context.chapterName
        chapterNumber = context.chapterNumber
        genres = context.genres
        seriesKey = context.seriesKey
    }

    enum CodingKeys: String, CodingKey {
        case genres
        case artPath = "art_path"
        case seriesTitle = "series_title"
        case sourceName = "source_name"
        case chapterName = "chapter_name"
        case chapterNumber = "chapter_number"
        case seriesKey = "series_key"
        case cardName = "card_name"
        case artFill = "art_fill"
    }

    /// `chapter_number` is sent as null rather than left out; `card_name` and `art_fill` only
    /// when set.
    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(artPath, forKey: .artPath)
        try container.encode(seriesTitle, forKey: .seriesTitle)
        try container.encode(sourceName, forKey: .sourceName)
        try container.encode(chapterName, forKey: .chapterName)
        try container.encode(chapterNumber, forKey: .chapterNumber)
        try container.encode(genres, forKey: .genres)
        try container.encode(seriesKey, forKey: .seriesKey)
        try container.encodeIfPresent(CardRules.normalizedName(cardName), forKey: .cardName)
        if let artFill, !artFill.isEmpty {
            try container.encode(artFill, forKey: .artFill)
        }
    }
}

/// The function's 200 answer.
struct CardPullResponse: Decodable, Sendable {
    var valid: Bool
    var reason: String?
    var card: ShioriCard?
    var pullsToday: Int?
    var dailyLimit: Int?
    /// "background" (the server makes the frame), "client" (call frame-card once) or "none".
    var frameJob: String?

    enum CodingKeys: String, CodingKey {
        case valid, reason, card
        case pullsToday = "pulls_today"
        case dailyLimit = "daily_limit"
        case frameJob = "frame_job"
    }
}

enum CardPullResult: Equatable, Sendable {
    /// `startFrame`: the app has to call frame-card once.
    case card(ShioriCard, pullsToday: Int, startFrame: Bool)
    /// Not a panel; not counted.
    case invalid(reason: String, pullsToday: Int)
}

enum CardPullError: LocalizedError, Equatable {
    case dailyLimit(used: Int, limit: Int)
    case judgeUnavailable(String)
    case other(String)

    var errorDescription: String? {
        switch self {
        case let .dailyLimit(used, limit): "Come back tomorrow (\(used)/\(limit) today)"
        case let .judgeUnavailable(message): message
        case let .other(message): message
        }
    }
}

enum CardRules {
    static let dailyLimit = 10
    /// The upload's largest size: the art window's.
    static let artPixels = CGSize(width: 1428, height: 2028)
    static let jpegQuality: CGFloat = 0.85
    static let nameLimit = 28
    static let flavorLimit = 110

    /// A typed card name: trimmed and cut to `nameLimit`; nil when nothing is left.
    static func normalizedName(_ name: String?) -> String? {
        let trimmed = (name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return String(trimmed.prefix(nameLimit)).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// What the name field keeps while typing: one line, at most `nameLimit` characters.
    static func limitedNameInput(_ text: String) -> String {
        String(text.replacingOccurrences(of: "\n", with: " ").prefix(nameLimit))
    }
}

extension Color {
    /// "#RRGGBB" (or "#RRGGBBAA"), nil when malformed.
    init?(cardHex: String?) {
        guard let rgba = CardColor.rgba(cardHex) else { return nil }
        self.init(.sRGB, red: rgba[0], green: rgba[1], blue: rgba[2], opacity: rgba[3])
    }
}

enum CardColor {
    /// Red, green, blue and alpha, 0…1.
    static func rgba(_ hex: String?) -> [Double]? {
        guard var text = hex?.trimmingCharacters(in: .whitespaces), text.hasPrefix("#") else { return nil }
        text.removeFirst()
        guard text.count == 6 || text.count == 8, let value = UInt64(text, radix: 16) else { return nil }
        let full = text.count == 6 ? (value << 8) | 0xFF : value
        return [24, 16, 8, 0].map { Double((full >> $0) & 0xFF) / 255 }
    }

    static func cgColor(_ hex: String?, fallback: String = "#FFFFFF") -> CGColor {
        let rgba = rgba(hex) ?? rgba(fallback) ?? [1, 1, 1, 1]
        return CGColor(srgbRed: rgba[0], green: rgba[1], blue: rgba[2], alpha: rgba[3])
    }
}
