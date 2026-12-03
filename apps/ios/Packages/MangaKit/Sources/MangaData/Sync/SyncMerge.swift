import Foundation

/// The merge of several devices' snapshots: per field, the latest change wins (ties broken the
/// same way everywhere), so the result does not depend on the order the snapshots come in and
/// merging a result again changes nothing.
public struct SyncMergeResult: Hashable, Sendable {
    public var snapshot: SyncSnapshot
    /// Categories made separately on two devices under the same name are one category: each
    /// maps to the one with the smallest ID.
    public var categoryAliases: [String: String]
}

public enum SyncMerge {
    public static func merge(_ snapshots: [SyncSnapshot]) -> SyncMergeResult {
        let (categories, aliases) = mergeCategories(snapshots.flatMap(\.categories))
        var manga: [SyncMangaKey: SyncManga] = [:]
        for entry in snapshots.flatMap(\.manga) {
            manga[entry.key] = manga[entry.key].map { merge($0, entry) } ?? normalized(entry)
        }
        let merged = manga.values
            .map { entry in
                var entry = entry
                let ids = Set(entry.categories.value.map { aliases[$0] ?? $0 })
                entry.categories.value = ids.sorted()
                return entry
            }
            .sorted { $0.key < $1.key }
        return SyncMergeResult(snapshot: SyncSnapshot(categories: categories, manga: merged), categoryAliases: aliases)
    }

    // MARK: Categories

    static func mergeCategories(_ all: [SyncCategory]) -> ([SyncCategory], [String: String]) {
        var byID: [String: SyncCategory] = [:]
        for category in all {
            guard let existing = byID[category.id] else {
                byID[category.id] = category
                continue
            }
            byID[category.id] = SyncCategory(
                id: category.id,
                name: existing.name.merged(with: category.name),
                order: existing.order.merged(with: category.order),
                flags: existing.flags.merged(with: category.flags),
                sort: existing.sort.merged(with: category.sort),
                deleted: existing.deleted.merged(with: category.deleted)
            )
        }
        var aliases: [String: String] = [:]
        let live = byID.values.filter { !$0.deleted.value }
        let byName = Dictionary(grouping: live) { $0.name.value.trimmingCharacters(in: .whitespaces).lowercased() }
        for group in byName.values where group.count > 1 {
            let ids = group.map(\.id).sorted()
            for id in ids.dropFirst() {
                aliases[id] = ids[0]
                byID[id] = nil
            }
        }
        return (byID.values.sorted { $0.id < $1.id }, aliases)
    }

    // MARK: Manga

    static func merge(_ lhs: SyncManga, _ rhs: SyncManga) -> SyncManga {
        // Details for showing a manga not yet on this device: from whichever side last changed
        // its library state (the larger title on a tie, so the choice is the same everywhere).
        let details = rhs.library.updatedAt > lhs.library.updatedAt
            || (rhs.library.updatedAt == lhs.library.updatedAt && rhs.title > lhs.title) ? rhs : lhs
        var result = details
        result.library = lhs.library.merged(with: rhs.library)
        result.viewerFlags = lhs.viewerFlags.merged(with: rhs.viewerFlags)
        result.chapterFlags = lhs.chapterFlags.merged(with: rhs.chapterFlags)
        result.excludedScanlators = lhs.excludedScanlators.merged(with: rhs.excludedScanlators)
        result.categories = lhs.categories.merged(with: rhs.categories)
        result.customInfo = lhs.customInfo.merged(with: rhs.customInfo)
        result.tracks = mergeTracks(lhs.tracks + rhs.tracks)
        result.chapters = mergeChapters(lhs.chapters + rhs.chapters)
        return result
    }

    /// A single snapshot's entry in the same shape a merge produces (sorted, deduplicated).
    static func normalized(_ entry: SyncManga) -> SyncManga {
        var entry = entry
        entry.tracks = mergeTracks(entry.tracks)
        entry.chapters = mergeChapters(entry.chapters)
        return entry
    }

    static func mergeTracks(_ all: [SyncTrack]) -> [SyncTrack] {
        var bySync: [Int: SyncTrack] = [:]
        for track in all {
            guard let existing = bySync[track.syncID] else {
                bySync[track.syncID] = track
                continue
            }
            bySync[track.syncID] = SyncTrack(
                syncID: track.syncID,
                link: existing.link.merged(with: track.link),
                status: existing.status.merged(with: track.status),
                score: existing.score.merged(with: track.score),
                progress: existing.progress.merged(with: track.progress),
                deleted: existing.deleted.merged(with: track.deleted)
            )
        }
        return bySync.values.sorted { $0.syncID < $1.syncID }
    }

    static func mergeChapters(_ all: [SyncChapter]) -> [SyncChapter] {
        var byURL: [String: SyncChapter] = [:]
        for chapter in all {
            guard var existing = byURL[chapter.url] else {
                byURL[chapter.url] = chapter
                continue
            }
            existing.info = existing.info ?? chapter.info
            // The latest fetch any device recorded as an update: one that only has the chapter
            // as "came with the manga" (synced or restored) publishes none, so it never hides
            // another's real one.
            let fetched = [existing.info?.dateFetch, chapter.info?.dateFetch].compactMap(\.self).max()
            existing.info?.dateFetch = fetched
            existing.read = existing.read.merged(with: chapter.read)
            existing.bookmark = existing.bookmark.merged(with: chapter.bookmark)
            let lastPage = existing.lastPageRead.merged(with: chapter.lastPageRead)
            existing.lastPageDevice = positionDevice(existing, chapter, merged: lastPage)
            existing.lastPageRead = lastPage
            existing.lastRead = max(existing.lastRead, chapter.lastRead)
            // Total time read per device only grows; the largest is the best estimate without
            // counting the same reading twice.
            existing.timeRead = max(existing.timeRead, chapter.timeRead)
            existing.historyCleared = max(existing.historyCleared, chapter.historyCleared)
            byURL[chapter.url] = existing
        }
        return byURL.values.sorted { $0.url < $1.url }
    }

    /// The device behind the merged reading position: the one whose position won. On a tie
    /// (the same position relayed by another device) a known device beats an unknown one and
    /// the smaller ID breaks a clash, so every device picks the same.
    static func positionDevice(
        _ lhs: SyncChapter,
        _ rhs: SyncChapter,
        merged: Stamped<Int>
    ) -> SyncPositionDevice? {
        let left = lhs.lastPageRead
        let right = rhs.lastPageRead
        if left.updatedAt != right.updatedAt {
            return left.updatedAt > right.updatedAt ? lhs.lastPageDevice : rhs.lastPageDevice
        }
        if left.value != right.value {
            return merged.value == left.value ? lhs.lastPageDevice : rhs.lastPageDevice
        }
        switch (lhs.lastPageDevice, rhs.lastPageDevice) {
        case let (first?, second?): return first.id <= second.id ? first : second
        case let (first?, nil): return first
        case let (nil, second?): return second
        case (nil, nil): return nil
        }
    }
}
