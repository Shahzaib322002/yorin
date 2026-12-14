import Foundation
import MangaData
import NovelCore

/// Fetches a plugin novel again (parseNovel, and parsePage for paged plugins) and merges its details and chapters.
/// Used by the title page's refresh and by library updates.
enum NovelRefresher {
    /// The number of chapters that are new since the last fetch.
    @MainActor
    @discardableResult
    static func refresh(_ novel: NovelRecord, app: AppModel) async throws -> Int {
        // A novel imported from a tracker has no source until it is matched ("Find in sources").
        guard let novelID = novel.id, novel.sourceID != NovelIDs.trackerSourceID else { return 0 }
        await app.novels.refresh()
        let plugin = try await app.novels.plugin(sourceID: novel.sourceID)
        let parsed = try await plugin.parseNovel(path: novel.url)
        var items = parsed.chapters ?? []
        if plugin.description.hasPages, let total = parsed.totalPages, total > 1 {
            for page in 2 ... total {
                items += try await plugin.parsePage(path: novel.url, page: String(page)).chapters
            }
        }
        var seen: Set<String> = []
        let rows = items.filter { seen.insert($0.path).inserted }.map { item in
            var row = NovelChapterRecord(
                novelID: novelID,
                url: item.path,
                name: item.name,
                number: item.chapterNumber ?? NovelChapterNaming.chapterNumber(in: item.name) ?? -1,
                volume: NovelChapterNaming.volume(in: item.name) ?? -1
            )
            row.dateUpload = NovelDetailModel.milliseconds(item.releaseTime)
            return row
        }
        try await app.database.updateNovel(id: novelID, with: NovelDetails(
            title: parsed.name.isEmpty ? nil : parsed.name,
            author: parsed.author,
            artist: parsed.artist,
            description: parsed.summary,
            genres: parsed.genres?.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) },
            status: NovelStatusLabel.code(parsed.status),
            coverURL: parsed.cover
        ))
        return try await app.database.syncNovelChapters(rows, novelID: novelID)
    }
}
