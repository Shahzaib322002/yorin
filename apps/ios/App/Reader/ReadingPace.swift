import Foundation
import MangaData
import Observation

/// A personal reading pace from the reading history: seconds per page as the median over the
/// most recent chapters (a median, so a chapter left open overnight or skipped through barely
/// moves it), with a per-chapter median besides, and a default until there is enough history.
/// The history doesn't record the reading mode, so there is one pace for all of them.
struct ReadingPace: Equatable, Sendable {
    /// Until there is history: a few seconds a page.
    static let defaultSecondsPerPage: Double = 6
    /// How many of the most recent chapters count.
    static let recentChapters = 30
    /// Fewer usable chapters than this and the default is used.
    static let minimumSamples = 3
    /// Rates outside this (seconds a page) are left out: a chapter skipped through, or left open.
    static let plausiblePerPage: ClosedRange<Double> = 0.5 ... 120
    /// Chapter times outside this (seconds) are left out of the per-chapter median.
    static let plausiblePerChapter: ClosedRange<Double> = 20 ... 3 * 3600

    var secondsPerPage: Double
    /// The median time of a finished chapter, when enough are known.
    var secondsPerChapter: Double?
    /// Whether the pace per page comes from the history rather than the default.
    var isPersonal: Bool

    static let fallback = ReadingPace(secondsPerPage: defaultSecondsPerPage, secondsPerChapter: nil, isPersonal: false)

    init(secondsPerPage: Double, secondsPerChapter: Double?, isPersonal: Bool) {
        self.secondsPerPage = secondsPerPage
        self.secondsPerChapter = secondsPerChapter
        self.isPersonal = isPersonal
    }

    /// The pace from history samples, newest first. A sample's pages are those reached (up to its
    /// last page read), so a chapter left halfway counts at the pace it was read.
    init(samples: [ReadingPaceSample]) {
        let recent = samples.prefix(Self.recentChapters)
        let rates = recent.compactMap { sample -> Double? in
            guard sample.lastPageRead >= 1, sample.timeRead > 0 else { return nil }
            let rate = Double(sample.timeRead) / 1000 / Double(sample.lastPageRead + 1)
            return Self.plausiblePerPage.contains(rate) ? rate : nil
        }
        let chapters = recent.filter(\.read).map { Double($0.timeRead) / 1000 }.filter {
            Self.plausiblePerChapter.contains($0)
        }
        let perPage = rates.count >= Self.minimumSamples ? Self.median(rates) : nil
        self.init(
            secondsPerPage: perPage ?? Self.defaultSecondsPerPage,
            secondsPerChapter: chapters.count >= Self.minimumSamples ? Self.median(chapters) : nil,
            isPersonal: perPage != nil
        )
    }

    /// Seconds to read `pages` pages; without a page count, the median chapter's time if known.
    func seconds(pages: Int?) -> Double? {
        guard let pages else { return secondsPerChapter }
        return pages > 0 ? Double(pages) * secondsPerPage : nil
    }

    /// "~6 min", "<1 min", "~1 h 10 min".
    static func label(seconds: Double) -> String {
        let minutes = Int((seconds / 60).rounded())
        if minutes < 1 {
            return "<1 min"
        }
        if minutes < 60 {
            return "~\(minutes) min"
        }
        let hours = minutes / 60
        let rest = minutes % 60
        return rest == 0 ? "~\(hours) h" : "~\(hours) h \(rest) min"
    }

    static func median(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let middle = sorted.count / 2
        return sorted.count.isMultiple(of: 2) ? (sorted[middle - 1] + sorted[middle]) / 2 : sorted[middle]
    }
}

/// The time estimates shown on the manga details' chapter rows: for unread chapters with a page
/// count (downloaded, opened before, or else the series' median), or the time left in one
/// started.
enum ChapterTimeEstimate {
    /// A chapter's page count from its progress, once it has been opened.
    static func knownPages(_ chapter: ChapterRecord) -> Int? {
        guard chapter.lastPageRead > 0 || chapter.pagesLeft > 0 else { return nil }
        return chapter.lastPageRead + 1 + chapter.pagesLeft
    }

    /// The series' page counts by chapter ID: downloaded files first, else progress.
    static func pageCounts(chapters: [ChapterRecord], downloaded: [Int64: Int]) -> [Int64: Int] {
        var counts: [Int64: Int] = [:]
        for chapter in chapters {
            guard let id = chapter.id else { continue }
            if let pages = downloaded[id] ?? knownPages(chapter), pages > 0 {
                counts[id] = pages
            }
        }
        return counts
    }

    static func medianPages(_ counts: some Collection<Int>) -> Int? {
        ReadingPace.median(counts.filter { $0 > 0 }.map(Double.init)).map { Int($0.rounded()) }
    }

    /// The label for each unread chapter that has one, by chapter ID.
    static func labels(
        chapters: [ChapterRecord],
        downloaded: [Int64: Int],
        pace: ReadingPace
    ) -> [Int64: String] {
        let counts = pageCounts(chapters: chapters, downloaded: downloaded)
        let median = medianPages(counts.values)
        var labels: [Int64: String] = [:]
        for chapter in chapters where !chapter.read {
            guard let id = chapter.id else { continue }
            let started = chapter.lastPageRead > 0
            let pages: Int? = started ? chapter.pagesLeft : (counts[id] ?? median)
            guard let pages, pages > 0, let seconds = pace.seconds(pages: pages) else { continue }
            let label = ReadingPace.label(seconds: seconds)
            labels[id] = started ? "\(label) left" : label
        }
        return labels
    }
}

/// The reading pace, and the chapter list's estimates, for the views that show them.
@MainActor
@Observable
final class ReadingPaceStore {
    static let shared = ReadingPaceStore()

    private(set) var pace = ReadingPace.fallback
    /// The chapter rows' estimates, by chapter ID.
    private(set) var chapterLabels: [Int64: String] = [:]

    /// Reads the pace from the history again.
    func refresh(database: AppDatabase) async {
        let samples = await (try? database.readingPaceSamples()) ?? []
        let fresh = ReadingPace(samples: samples)
        if fresh != pace {
            pace = fresh
        }
    }

    /// Replaces a series' chapter estimates.
    func setLabels(_ labels: [Int64: String], chapterIDs: [Int64]) {
        var all = chapterLabels
        for id in chapterIDs {
            all[id] = labels[id]
        }
        if all != chapterLabels {
            chapterLabels = all
        }
    }

    /// "~6 min" for a chapter of `pages` pages, or nil.
    func label(pages: Int?) -> String? {
        pace.seconds(pages: pages).map(ReadingPace.label(seconds:))
    }
}
