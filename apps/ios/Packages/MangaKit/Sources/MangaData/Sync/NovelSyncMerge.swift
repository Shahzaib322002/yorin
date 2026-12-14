import Foundation

/// The merge of several devices' novel snapshots, with the media merge's rules: per field the latest change
/// wins (ties broken the same way everywhere), so the result does not depend on the order the snapshots come
/// in and merging a result again changes nothing. The locator is last-writer-wins with its device.
public struct NovelSyncMergeResult: Hashable, Sendable {
    public var snapshot: NovelSyncSnapshot
    /// Novel categories made separately on two devices under the same name are one category.
    public var categoryAliases: [String: String]
}

public enum NovelSyncMerge {
    public static func merge(_ snapshots: [NovelSyncSnapshot]) -> NovelSyncMergeResult {
        let (categories, aliases) = SyncMerge.mergeCategories(snapshots.flatMap(\.categories))
        var novels: [NovelSyncKey: NovelSyncEntry] = [:]
        for entry in snapshots.flatMap(\.novels) {
            novels[entry.key] = novels[entry.key].map { merge($0, entry) } ?? normalized(entry)
        }
        let merged = novels.values
            .map { entry in
                var entry = entry
                entry.categories.value = Set(entry.categories.value.map { aliases[$0] ?? $0 }).sorted()
                return entry
            }
            .sorted { $0.key < $1.key }
        return NovelSyncMergeResult(
            snapshot: NovelSyncSnapshot(categories: categories, novels: merged),
            categoryAliases: aliases
        )
    }

    static func merge(_ lhs: NovelSyncEntry, _ rhs: NovelSyncEntry) -> NovelSyncEntry {
        // Details from whichever side last changed its library state (the larger title on a tie).
        let rhsDetails = rhs.library.updatedAt > lhs.library.updatedAt
            || (rhs.library.updatedAt == lhs.library.updatedAt && rhs.title > lhs.title)
        var result = rhsDetails ? rhs : lhs
        let other = rhsDetails ? lhs : rhs
        result.externalIDs = result.externalIDs.merging(other.externalIDs) { mine, _ in mine }
        result.author = result.author ?? other.author
        result.thumbnailURL = result.thumbnailURL ?? other.thumbnailURL
        result.library = lhs.library.merged(with: rhs.library)
        result.chapterFlags = lhs.chapterFlags.merged(with: rhs.chapterFlags)
        result.viewerFlags = lhs.viewerFlags.merged(with: rhs.viewerFlags)
        result.categories = lhs.categories.merged(with: rhs.categories)
        result.tracks = MediaSyncMerge.mergeTracks(lhs.tracks + rhs.tracks)
        result.chapters = mergeChapters(lhs.chapters + rhs.chapters)
        return result
    }

    static func normalized(_ entry: NovelSyncEntry) -> NovelSyncEntry {
        var entry = entry
        entry.tracks = MediaSyncMerge.mergeTracks(entry.tracks)
        entry.chapters = mergeChapters(entry.chapters)
        return entry
    }

    static func mergeChapters(_ all: [NovelSyncChapter]) -> [NovelSyncChapter] {
        var byURL: [String: NovelSyncChapter] = [:]
        for chapter in all {
            guard var existing = byURL[chapter.url] else {
                byURL[chapter.url] = chapter
                continue
            }
            existing.info = existing.info ?? chapter.info
            existing.read = existing.read.merged(with: chapter.read)
            existing.bookmark = existing.bookmark.merged(with: chapter.bookmark)
            let locator = existing.locator.merged(with: chapter.locator)
            existing.locatorDevice = locatorDevice(existing, chapter, merged: locator)
            existing.locator = locator
            existing.lastRead = max(existing.lastRead, chapter.lastRead)
            existing.readMs = max(existing.readMs, chapter.readMs)
            existing.historyCleared = max(existing.historyCleared, chapter.historyCleared)
            byURL[chapter.url] = existing
        }
        return byURL.values.sorted { $0.url < $1.url }
    }

    /// The device behind the merged locator: the one whose locator won. On a tie a known device beats an
    /// unknown one and the smaller ID breaks a clash, so every device picks the same.
    static func locatorDevice(
        _ lhs: NovelSyncChapter,
        _ rhs: NovelSyncChapter,
        merged: Stamped<NovelSyncLocator>
    ) -> SyncPositionDevice? {
        let left = lhs.locator
        let right = rhs.locator
        if left.updatedAt != right.updatedAt {
            return left.updatedAt > right.updatedAt ? lhs.locatorDevice : rhs.locatorDevice
        }
        if left.value != right.value {
            return merged.value == left.value ? lhs.locatorDevice : rhs.locatorDevice
        }
        switch (lhs.locatorDevice, rhs.locatorDevice) {
        case let (first?, second?): return first.id <= second.id ? first : second
        case let (first?, nil): return first
        case let (nil, second?): return second
        case (nil, nil): return nil
        }
    }
}
