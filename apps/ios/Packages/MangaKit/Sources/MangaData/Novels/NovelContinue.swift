import Foundation

/// Which chapter Continue opens and whether the novel was started, in one pass each (a title page asks once per
/// update, never once per row).
public enum NovelContinue {
    public static func chapter(in chapters: [NovelChapterRecord]) -> NovelChapterRecord? {
        var lastReadIndex: Int?
        for (index, chapter) in chapters.enumerated() where chapter.lastRead > 0 {
            if lastReadIndex.map({ chapters[$0].lastRead < chapter.lastRead }) ?? true {
                lastReadIndex = index
            }
        }
        if let index = lastReadIndex {
            let lastRead = chapters[index]
            if !lastRead.read {
                return lastRead
            }
            return index + 1 < chapters.count ? chapters[index + 1] : lastRead
        }
        return chapters.first { !$0.read } ?? chapters.first
    }

    public static func hasStarted(_ chapters: [NovelChapterRecord]) -> Bool {
        chapters.contains { $0.read || $0.progress > 0 }
    }

    /// Chapters by id, for O(1) lookups from a row.
    public static func byID(_ chapters: [NovelChapterRecord]) -> [Int64: NovelChapterRecord] {
        var out: [Int64: NovelChapterRecord] = [:]
        out.reserveCapacity(chapters.count)
        for chapter in chapters {
            if let id = chapter.id {
                out[id] = chapter
            }
        }
        return out
    }
}
