import Foundation
import MangaData

/// A manga as the TV's cards show it. The cover needs the source's `Referer`, so every builder takes it.
extension TVItem {
    /// A library entry: the cover, and how many chapters are unread.
    init(_ entry: LibraryManga, referer: String?) {
        let manga = entry.manga
        self.init(
            origin: .manga(manga.id ?? 0),
            title: manga.title,
            poster: manga.thumbnailURL,
            still: nil,
            backdrop: nil,
            overview: manga.description,
            facts: [
                manga.author,
                manga.genre?.split(separator: ",").first.map { String($0).trimmingCharacters(in: .whitespaces) },
            ]
            .compactMap(\.self).filter { !$0.isEmpty }
        )
        caption = entry.unread > 0 ? "\(entry.unread) unread" : (entry.totalChapters > 0 ? "Up to date" : nil)
        posterReferer = referer
    }

    /// A source listing entry, stored in the database so the title page can open it.
    init(manga: MangaRecord, referer: String?) {
        self.init(
            origin: .manga(manga.id ?? 0),
            title: manga.title,
            poster: manga.thumbnailURL,
            still: nil,
            backdrop: nil,
            overview: manga.description,
            facts: [manga.author].compactMap(\.self).filter { !$0.isEmpty }
        )
        caption = manga.favorite ? "In library" : nil
        posterReferer = referer
    }

    /// A Continue reading card: the chapter last read, and how far into it.
    init(_ entry: HistoryEntry, referer: String?) {
        self.init(manga: entry.manga, referer: referer)
        let chapter = entry.chapter
        resumeEpisodeID = chapter.id
        let total = chapter.lastPageRead + chapter.pagesLeft
        if !chapter.read, chapter.lastPageRead > 0, total > 0 {
            progress = min(1, Double(chapter.lastPageRead + 1) / Double(total + 1))
        }
        caption = TVMangaText.chapterLabel(chapter)
    }
}

/// Words the manga screens share.
enum TVMangaText {
    /// "Chapter 12" for a recognised number, else the chapter's own name.
    static func chapterLabel(_ chapter: ChapterRecord) -> String {
        guard chapter.isRecognizedNumber else { return chapter.name }
        return "Chapter \(number(chapter.chapterNumber))"
    }

    static func number(_ value: Double) -> String {
        value == value.rounded() ? String(Int(value)) : String(value)
    }

    /// The chapter row's second line: scanlator and upload date.
    static func chapterDetail(_ chapter: ChapterRecord) -> String {
        var parts: [String] = []
        if let scanlator = chapter.scanlator, !scanlator.isEmpty {
            parts.append(scanlator)
        }
        if chapter.dateUpload > 0 {
            parts.append(Date(timeIntervalSince1970: Double(chapter.dateUpload) / 1000)
                .formatted(date: .abbreviated, time: .omitted))
        }
        return parts.joined(separator: "  ·  ")
    }
}

/// Which chapter "Read" and "Continue" open, as the iOS series page (`MangaDetailsModel.nextToRead` and
/// `hasStarted`): the oldest unread chapter in source order.
enum TVMangaResume {
    /// Chapters oldest first.
    static func ordered(_ chapters: [ChapterRecord]) -> [ChapterRecord] {
        chapters.sorted { $0.sourceOrder > $1.sourceOrder }
    }

    static func next(_ chapters: [ChapterRecord]) -> ChapterRecord? {
        ordered(chapters).first { !$0.read }
    }

    static func hasStarted(_ chapters: [ChapterRecord]) -> Bool {
        chapters.contains { $0.read || $0.lastPageRead > 0 }
    }
}
