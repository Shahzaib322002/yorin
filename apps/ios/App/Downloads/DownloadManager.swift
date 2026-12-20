import ExtensionRuntime
import Foundation
import MangaCore
import MangaData
import Observation

/// Where downloads live. Mirrors J2K's `DownloadProvider`: `Downloads/<Source (LANG)>/<manga>/<chapter>/`
/// with names cleaned as J2K's `DiskUtil.buildValidFilename`.
enum DownloadPaths {
    static func root() -> URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return support.appendingPathComponent("Downloads", isDirectory: true)
    }

    static func validFilename(_ name: String) -> String {
        let trimmed = name.trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        guard !trimmed.isEmpty else { return "(invalid)" }
        let invalid = CharacterSet(charactersIn: "\"*/:<>?\\|").union(.controlCharacters)
        let cleaned = String(trimmed.unicodeScalars.map { invalid.contains($0) ? "_" : Character($0) })
        return String(cleaned.prefix(240))
    }

    static func chapterDirectoryName(_ chapter: ChapterRecord) -> String {
        if let scanlator = chapter.scanlator, !scanlator.trimmingCharacters(in: .whitespaces).isEmpty {
            return validFilename("\(scanlator)_\(chapter.name)")
        }
        return validFilename(chapter.name)
    }

    static func mangaDirectory(sourceName: String, manga: MangaRecord, root: URL = root()) -> URL {
        root.appendingPathComponent(validFilename(sourceName), isDirectory: true)
            .appendingPathComponent(validFilename(manga.title), isDirectory: true)
    }

    static func chapterDirectory(
        sourceName: String,
        manga: MangaRecord,
        chapter: ChapterRecord,
        root: URL = root()
    ) -> URL {
        mangaDirectory(sourceName: sourceName, manga: manga, root: root)
            .appendingPathComponent(chapterDirectoryName(chapter), isDirectory: true)
    }

    /// Whether a manga folder holds at least one finished chapter (unfinished ones end in `_tmp`).
    static func hasChapters(in mangaDirectory: URL) -> Bool {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: mangaDirectory.path)) ?? []
        return names.contains { !$0.hasSuffix("_tmp") && !$0.hasPrefix(".") }
    }

    /// Page images of a downloaded chapter, in order, or nil if it is not fully downloaded.
    static func pages(in directory: URL) -> [URL]? {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        guard !files.contains(where: { $0.pathExtension == "tmp" }) else { return nil }
        let images = files
            .filter { ["jpg", "jpeg", "png", "webp", "gif", "avif", "heic"].contains($0.pathExtension.lowercased()) }
        return images.isEmpty ? nil : images.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }
}

/// Where a queued chapter download is.
enum DownloadState: Hashable {
    case queued, downloading(done: Int, total: Int), failed(String)
}

/// The download queue. Mirrors J2K's `DownloadManager`/`Downloader`: chapters download one at a
/// time, pages a few at a time, into a temporary folder that is renamed when complete, so a
/// half-finished chapter never looks downloaded.
@MainActor
@Observable
final class DownloadManager {
    struct Item: Identifiable, Hashable {
        let manga: MangaRecord
        let chapter: ChapterRecord
        var state: DownloadState = .queued

        var id: Int64 {
            chapter.id ?? 0
        }
    }

    private(set) var queue: [Item] = []
    private(set) var running = false
    /// Chapter IDs known to be on disk, refreshed as downloads finish or are deleted.
    private(set) var downloaded: Set<Int64> = []
    private let root: URL
    private var worker: Task<Void, Never>?

    init(root: URL = DownloadPaths.root()) {
        self.root = root
    }

    /// Reads which of a manga's chapters are on disk, in one pass over its folder.
    func scan(_ chapters: [ChapterRecord], manga: MangaRecord, sourceName: String) {
        guard let any = chapters.first else { return }
        let mangaDirectory = DownloadPaths.chapterDirectory(
            sourceName: sourceName,
            manga: manga,
            chapter: any,
            root: root
        )
        .deletingLastPathComponent()
        let present = Set((try? FileManager.default.contentsOfDirectory(atPath: mangaDirectory.path)) ?? [])
        // Worked out on a copy and set once, only when it changed: every change to `downloaded`
        // has the views showing it (library, series page, recents) update.
        var updated = downloaded
        for chapter in chapters {
            guard let id = chapter.id else { continue }
            if present.contains(DownloadPaths.chapterDirectoryName(chapter)) {
                updated.insert(id)
            } else {
                updated.remove(id)
            }
        }
        if updated != downloaded {
            downloaded = updated
        }
    }

    /// Whether a chapter is downloaded, queued or downloading, for the chapter list's icon.
    func status(of chapter: ChapterRecord) -> DownloadState? {
        guard let id = chapter.id else { return nil }
        return queue.first { $0.id == id }?.state
    }

    func isDownloaded(_ chapter: ChapterRecord, manga: MangaRecord, sourceName: String) -> Bool {
        if let id = chapter.id, downloaded.contains(id) {
            return true
        }
        let directory = DownloadPaths.chapterDirectory(
            sourceName: sourceName,
            manga: manga,
            chapter: chapter,
            root: root
        )
        let found = DownloadPaths.pages(in: directory) != nil
        if found, let id = chapter.id {
            downloaded.insert(id)
        }
        return found
    }

    func localPages(_ chapter: ChapterRecord, manga: MangaRecord, sourceName: String) -> [URL]? {
        DownloadPaths.pages(in: DownloadPaths.chapterDirectory(
            sourceName: sourceName,
            manga: manga,
            chapter: chapter,
            root: root
        ))
    }

    func enqueue(_ chapters: [ChapterRecord], manga: MangaRecord, app: AppModel) {
        let queued = Set(queue.map(\.id))
        // Oldest first, as J2K downloads in reading order.
        for chapter in chapters.sorted(by: { $0.sourceOrder > $1.sourceOrder })
            where !queued.contains(chapter.id ?? -1) && !downloaded.contains(chapter.id ?? -1) {
            queue.append(Item(manga: manga, chapter: chapter))
        }
        start(app: app)
    }

    func cancel(_ item: Item) {
        queue.removeAll { $0.id == item.id }
    }

    func clearQueue() {
        queue.removeAll()
    }

    func delete(_ chapters: [ChapterRecord], manga: MangaRecord, sourceName: String) {
        for chapter in chapters {
            let directory = DownloadPaths.chapterDirectory(
                sourceName: sourceName,
                manga: manga,
                chapter: chapter,
                root: root
            )
            try? FileManager.default.removeItem(at: directory)
            if let id = chapter.id {
                downloaded.remove(id)
            }
        }
    }

    func start(app: AppModel) {
        guard worker == nil, !queue.isEmpty else { return }
        running = true
        let before = downloaded.count
        worker = Task { [weak self] in
            while let self, let next = queue.first(where: { $0.state == .queued }) {
                await download(next, app: app)
            }
            // One tap when the queue is done, not one per chapter.
            if let self, downloaded.count > before {
                Haptics.play(.success)
            }
            self?.running = false
            self?.worker = nil
        }
    }

    private func update(_ id: Int64, _ state: DownloadState) {
        if let index = queue.firstIndex(where: { $0.id == id }) {
            queue[index].state = state
        }
    }

    /// `001.jpg`…: the place in the chapter, zero-padded to at least three digits (more for longer chapters), so
    /// sorting the names keeps the order.
    nonisolated static func pageFileName(position: Int, of count: Int, data: Data) -> String {
        let digits = max(3, String(count).count)
        let number = String(position + 1)
        return String(repeating: "0", count: max(0, digits - number.count)) + number + "." + fileExtension(for: data)
    }

    private func download(_ item: Item, app: AppModel) async {
        guard let source = app.catalog(id: item.manga.source) else {
            update(item.id, .failed("Extension not installed"))
            return
        }
        let target = DownloadPaths.chapterDirectory(
            sourceName: source.displayName,
            manga: item.manga,
            chapter: item.chapter,
            root: root
        )
        let temporary = target.deletingLastPathComponent().appendingPathComponent(target.lastPathComponent + "_tmp")
        do {
            // A folder left by an interrupted download may hold pages of another attempt (other names or formats),
            // which would sort in between: start empty.
            try? FileManager.default.removeItem(at: temporary)
            try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
            let pages = try await source.pages(item.chapter.sChapter)
            update(item.id, .downloading(done: 0, total: pages.count))
            var done = 0
            // A few pages at a time, as J2K's downloader.
            // Files are named by the page's place in the list, not the index the source gives it: some sources give
            // every page the same index or their own numbering, and the pages then came back in the wrong order.
            let numbered = Array(pages.enumerated())
            for batch in stride(from: 0, to: numbered.count, by: 3)
                .map({ Array(numbered[$0 ..< min($0 + 3, numbered.count)]) }) {
                try await withThrowingTaskGroup(of: Void.self) { group in
                    for (position, page) in batch {
                        group.addTask {
                            let data = try await source.fetchImage(page)
                            let name = Self.pageFileName(position: position, of: pages.count, data: data)
                            try data.write(to: temporary.appendingPathComponent(name), options: .atomic)
                        }
                    }
                    try await group.waitForAll()
                }
                done += batch.count
                guard queue.contains(where: { $0.id == item.id }) else {
                    try? FileManager.default.removeItem(at: temporary)
                    return
                }
                update(item.id, .downloading(done: done, total: pages.count))
            }
            try? FileManager.default.removeItem(at: target)
            try FileManager.default.moveItem(at: temporary, to: target)
            downloaded.insert(item.id)
            queue.removeAll { $0.id == item.id }
        } catch {
            try? FileManager.default.removeItem(at: temporary)
            update(item.id, .failed(error.localizedDescription))
        }
    }

    /// Picks a file extension from an image's first bytes.
    nonisolated static func fileExtension(for data: Data) -> String {
        let bytes = [UInt8](data.prefix(12))
        if bytes.starts(with: [0x89, 0x50, 0x4E, 0x47]) {
            return "png"
        }
        if bytes.starts(with: [0x47, 0x49, 0x46]) {
            return "gif"
        }
        if bytes.count >= 12, bytes[0 ..< 4] == [0x52, 0x49, 0x46, 0x46], bytes[8 ..< 12] == [0x57, 0x45, 0x42, 0x50] {
            return "webp"
        }
        return "jpg"
    }
}
