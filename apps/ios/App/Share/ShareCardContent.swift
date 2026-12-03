import MangaCore
import MangaData
import SwiftUI

/// What a share card shows about a manga, gathered from the details page.
struct ShareCardContent {
    struct Score: Equatable {
        let tracker: String
        let value: String
    }

    var title: String
    var author: String?
    var status: MangaStatus
    var chapterCount: Int
    var latestChapter: String?
    var genres: [String]
    var sourceName: String
    var language: String?
    var description: String?
    var score: Score?
    var cover: UIImage?
    var url: URL?

    init(
        manga: MangaRecord,
        chapters: [ChapterRecord],
        sourceName: String,
        language: String?,
        score: Score? = nil,
        cover: UIImage? = nil,
        url: URL? = nil
    ) {
        title = manga.title
        author = [manga.author, manga.artist].compactMap { $0?.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty }
        status = MangaStatus(rawValue: manga.status) ?? .unknown
        chapterCount = chapters.count
        latestChapter = Self.latest(chapters)?.name
        genres = Self.genres(manga.sManga.genres)
        self.sourceName = sourceName
        // "Other" (the local source) says nothing on a card.
        self.language = language.flatMap { $0.isEmpty || $0 == "other" ? nil : Self.languageName($0) }
        description = manga.description.map(Self.cleaned).flatMap { $0.isEmpty ? nil : $0 }
        self.score = score
        self.cover = cover
        self.url = url
    }

    /// The text that goes with the image: the title and its link.
    var linkText: String {
        [title, url?.absoluteString].compactMap(\.self).joined(separator: "\n")
    }

    // MARK: Rules

    /// The newest chapter in the source's order (J2K's source order 0 is the newest).
    static func latest(_ chapters: [ChapterRecord]) -> ChapterRecord? {
        chapters.min { $0.sourceOrder < $1.sourceOrder }
    }

    /// Genres trimmed, without empty entries or repeats (case-insensitive), in their order.
    static func genres(_ genres: [String]) -> [String] {
        var seen: Set<String> = []
        return genres.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
    }

    /// Whitespace and blank lines collapsed, so a description sits as one paragraph.
    static func cleaned(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// At most `limit` characters, cut at a word with an ellipsis.
    static func excerpt(_ text: String, limit: Int) -> String {
        let text = cleaned(text)
        guard text.count > limit else { return text }
        let cut = text.prefix(limit)
        let word = cut.lastIndex(of: " ").map { cut[..<$0] } ?? cut
        return word.trimmingCharacters(in: .punctuationCharacters.union(.whitespaces)) + "…"
    }

    static func languageName(_ code: String) -> String {
        SourceSections.languageName(code)
    }

    /// The first tracker entry with a score, as the tracker shows it ("8", "85", "★★★★").
    @MainActor
    static func score(tracks: [TrackRecord], tracking: TrackingManager) -> Score? {
        for track in tracks where track.score > 0 {
            guard let tracker = TrackerID(rawValue: track.syncID) else { continue }
            let choices = tracking.scoreChoices(for: tracker)
            let index = tracking.scoreIndex(track.score, tracker: tracker)
            guard choices.indices.contains(index), index > 0 else { continue }
            return Score(tracker: tracker.name, value: choices[index])
        }
        return nil
    }
}

extension MangaStatus {
    /// As the details page shows it.
    var title: String {
        switch self {
        case .ongoing: "Ongoing"
        case .completed: "Completed"
        case .licensed: "Licensed"
        case .publishingFinished: "Publishing finished"
        case .cancelled: "Cancelled"
        case .onHiatus: "On hiatus"
        case .unknown: "Unknown status"
        }
    }

    var systemImage: String {
        switch self {
        case .ongoing: "clock"
        case .completed, .publishingFinished: "checkmark.circle"
        case .licensed: "dollarsign.circle"
        case .cancelled: "xmark.circle"
        case .onHiatus: "pause.circle"
        case .unknown: "questionmark.circle"
        }
    }
}

/// The card's look.
enum ShareCardStyle: String, CaseIterable, Identifiable {
    case poster, minimal, glass

    var id: String {
        rawValue
    }

    var title: String {
        switch self {
        case .poster: "Poster"
        case .minimal: "Minimal"
        case .glass: "Dark glass"
        }
    }
}

/// The card's shape: a feed post (4:5) or a story (9:16), both 1080 pixels wide.
enum ShareCardFormat: String, CaseIterable, Identifiable {
    case post, story

    var id: String {
        rawValue
    }

    var title: String {
        switch self {
        case .post: "Post 4:5"
        case .story: "Story 9:16"
        }
    }

    /// The card is laid out on a 360 point wide canvas and rendered at 3×.
    static let renderScale: CGFloat = 3

    var canvas: CGSize {
        switch self {
        case .post: CGSize(width: 360, height: 450)
        case .story: CGSize(width: 360, height: 640)
        }
    }

    var pixelSize: CGSize {
        CGSize(width: canvas.width * Self.renderScale, height: canvas.height * Self.renderScale)
    }

    /// How many genre chips fit.
    var maxGenres: Int {
        switch self {
        case .post: 5
        case .story: 8
        }
    }

    /// How long a description fits.
    var descriptionLimit: Int {
        switch self {
        case .post: 150
        case .story: 280
        }
    }
}
