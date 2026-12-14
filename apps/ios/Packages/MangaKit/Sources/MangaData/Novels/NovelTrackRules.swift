import Foundation

// swiftlint:disable function_parameter_count

/// What reading a chapter does to a novel's tracker entry. Trackers only ever move forward, as for manga. Status
/// values are the list statuses media tracking uses for every tracker (Reading 1, Completed 2, On hold 3,
/// Dropped 4, Plan to read 5, Rereading 6); ports of Android's `NovelTrackingRules`.
public enum NovelTrackRules {
    public enum Status: Int, CaseIterable, Sendable {
        case reading = 1
        case completed = 2
        case onHold = 3
        case dropped = 4
        case planToRead = 5
        case rereading = 6
    }

    /// Hardcover's tracker id (`novel_track.tracker_id`, books only).
    public static let hardcoverTrackerID = 7702

    /// The trackers of a novel's sheet in order: a book lists Hardcover first, any other novel last (AniList first).
    public static func trackerOrder(_ ids: [Int], kind: NovelKind) -> [Int] {
        let hardcover = ids.filter { $0 == hardcoverTrackerID }
        let rest = ids.filter { $0 != hardcoverTrackerID }
        return kind == .book ? hardcover + rest : rest + hardcover
    }

    /// The chapter number a tracker counts: a whole number of at least 1, else nil (extras are never sent).
    public static func trackerChapter(_ number: Double) -> Int? {
        guard number >= 1, number.isFinite else { return nil }
        return Int(number.rounded(.down))
    }

    /// The highest tracker chapter among the chapters read here.
    public static func localProgress(_ chapters: [NovelChapterRecord]) -> Int {
        chapters.filter(\.read).compactMap { trackerChapter($0.number) }.max() ?? 0
    }

    /// The entry after `chapter` was read, or nil when nothing changes. Completed entries stay as they are.
    ///
    /// - The first chapter moves Plan to read / On hold / Dropped to Reading and sets the start date.
    /// - The last chapter of a novel with a known count sets Completed and the finish date.
    public static func onChapterRead(_ track: NovelTrackRecord, chapter: Int, now: Millis) -> NovelTrackRecord? {
        guard chapter >= 1 else { return nil }
        let status = Status(rawValue: track.status) ?? .reading
        if status == .completed || Double(chapter) <= track.lastChapterRead {
            return nil
        }
        let rereading = status == .rereading
        var next = track
        next.lastChapterRead = Double(chapter)
        next.status = rereading ? track.status : Status.reading.rawValue
        if track.startDate == 0, !rereading {
            next.startDate = now
        }
        let total = track.totalChapters
        if total >= 1, total <= chapter {
            next.status = Status.completed.rawValue
            if !rereading {
                next.finishDate = now
            }
        }
        return next
    }

    /// A status picked in the tracking sheet: Completed fills the count and finish date, Reading the start.
    public static func withStatus(_ track: NovelTrackRecord, _ status: Status, now: Millis) -> NovelTrackRecord {
        var next = track
        next.status = status.rawValue
        switch status {
        case .completed:
            if track.totalChapters > 0 {
                next.lastChapterRead = Double(track.totalChapters)
            }
            next.finishDate = track.finishDate > 0 ? track.finishDate : now
            next.startDate = track.startDate > 0 ? track.startDate : now
        case .reading:
            next.startDate = track.startDate > 0 ? track.startDate : now
        case .rereading:
            next.lastChapterRead = 0
        default:
            break
        }
        return next
    }

    /// A chapter count set by hand in the sheet, with the same status rules as reading.
    public static func withProgress(_ track: NovelTrackRecord, chapter: Int, now: Millis) -> NovelTrackRecord {
        let clamped = max(0, chapter)
        if Double(clamped) > track.lastChapterRead, let next = onChapterRead(track, chapter: clamped, now: now) {
            return next
        }
        var next = track
        next.lastChapterRead = Double(clamped)
        return next
    }

    /// A new track for an entry not on the user's list yet: Reading if chapters are read, else Plan to read.
    public static func fresh(
        novelID: Int64,
        trackerID: Int,
        remoteID: Int64,
        title: String,
        total: Int,
        url: String,
        localProgress: Int,
        now: Millis
    ) -> NovelTrackRecord {
        var base = NovelTrackRecord(novelID: novelID, trackerID: trackerID, remoteID: remoteID, title: title)
        base.totalChapters = total
        base.status = Status.planToRead.rawValue
        base.remoteURL = url
        guard localProgress > 0 else { return base }
        return onChapterRead(base, chapter: localProgress, now: now) ?? base
    }
}

// swiftlint:enable function_parameter_count
