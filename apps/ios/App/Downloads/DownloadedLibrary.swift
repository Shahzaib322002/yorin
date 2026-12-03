import Foundation
import MangaData

/// A downloaded chapter folder on disk.
struct DownloadedChapter: Hashable, Identifiable, Sendable {
    let folderName: String
    let url: URL
    let size: Int64
    let pageCount: Int
    /// The database chapter the folder belongs to, when it could be matched.
    var record: ChapterRecord?

    var id: String {
        url.path
    }

    var title: String {
        record?.name ?? folderName
    }
}

/// A manga folder on disk with its finished chapters (`Downloads/<source>/<manga>/<chapter>/`).
struct DownloadedManga: Hashable, Identifiable, Sendable {
    let sourceFolder: String
    let mangaFolder: String
    let url: URL
    var chapters: [DownloadedChapter]
    /// The database manga the folder belongs to, when it could be matched.
    var manga: MangaRecord?
    var sourceName: String?

    var id: String {
        url.path
    }

    var title: String {
        manga?.title ?? mangaFolder
    }

    var size: Int64 {
        chapters.reduce(0) { $0 + $1.size }
    }
}

/// Reads what is downloaded, for the download manager. The folders are the truth: every manga
/// folder is listed, and matched to a database manga (for its cover and chapter names) by the
/// same cleaned names the downloader writes.
enum DownloadedLibrary {
    private static let imageExtensions: Set = ["jpg", "jpeg", "png", "webp", "gif", "avif", "heic"]

    /// Every manga folder with at least one finished chapter, largest first. Unfinished
    /// chapters (`_tmp`) and hidden files are skipped.
    static func scan(root: URL) -> [DownloadedManga] {
        let fileManager = FileManager.default
        var result: [DownloadedManga] = []
        for source in visibleChildren(of: root, fileManager) {
            for manga in visibleChildren(of: source, fileManager) {
                let chapters = visibleChildren(of: manga, fileManager)
                    .filter { !$0.lastPathComponent.hasSuffix("_tmp") }
                    .map { chapter -> DownloadedChapter in
                        let (size, pages) = contents(of: chapter, fileManager)
                        return DownloadedChapter(
                            folderName: chapter.lastPathComponent,
                            url: chapter,
                            size: size,
                            pageCount: pages
                        )
                    }
                    .sorted { $0.folderName.localizedStandardCompare($1.folderName) == .orderedAscending }
                guard !chapters.isEmpty else { continue }
                result.append(DownloadedManga(
                    sourceFolder: source.lastPathComponent,
                    mangaFolder: manga.lastPathComponent,
                    url: manga,
                    chapters: chapters
                ))
            }
        }
        return result.sorted { $0.size > $1.size }
    }

    /// Attaches database manga and chapters to scanned folders. `candidates` pairs each manga
    /// with its source's name; `chapters` maps manga IDs to their chapters.
    static func match(
        _ folders: [DownloadedManga],
        candidates: [(manga: MangaRecord, sourceName: String)],
        chapters: [Int64: [ChapterRecord]]
    ) -> [DownloadedManga] {
        var byKey: [String: (MangaRecord, String)] = [:]
        for candidate in candidates {
            let key = folderKey(
                source: DownloadPaths.validFilename(candidate.sourceName),
                manga: DownloadPaths.validFilename(candidate.manga.title)
            )
            // Library manga come first in `candidates` and win over same-named others.
            if byKey[key] == nil {
                byKey[key] = (candidate.manga, candidate.sourceName)
            }
        }
        return folders.map { folder in
            var folder = folder
            guard let (manga, sourceName) = byKey[folderKey(source: folder.sourceFolder, manga: folder.mangaFolder)]
            else { return folder }
            folder.manga = manga
            folder.sourceName = sourceName
            let records = chapters[manga.id ?? -1] ?? []
            let byFolder = Dictionary(records.map { (DownloadPaths.chapterDirectoryName($0), $0) }) { first, _ in
                first
            }
            for index in folder.chapters.indices {
                folder.chapters[index].record = byFolder[folder.chapters[index].folderName]
            }
            // Newest first, as the details page lists chapters.
            folder.chapters.sort { lhs, rhs in
                switch (lhs.record, rhs.record) {
                case let (left?, right?): left.sourceOrder < right.sourceOrder
                case (_?, nil): true
                case (nil, _?): false
                case (nil, nil): lhs.folderName.localizedStandardCompare(rhs.folderName) == .orderedDescending
                }
            }
            return folder
        }
    }

    private static func folderKey(source: String, manga: String) -> String {
        "\(source)/\(manga)"
    }

    private static func visibleChildren(of directory: URL, _ fileManager: FileManager) -> [URL] {
        let children = (try? fileManager.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )) ?? []
        return children.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
    }

    /// Total bytes and page images of a chapter folder.
    private static func contents(of directory: URL, _ fileManager: FileManager) -> (Int64, Int) {
        let files = (try? fileManager.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.totalFileAllocatedSizeKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        )) ?? []
        var size: Int64 = 0
        var pages = 0
        for file in files {
            let values = try? file.resourceValues(forKeys: [.totalFileAllocatedSizeKey, .fileSizeKey])
            size += Int64(values?.totalFileAllocatedSize ?? values?.fileSize ?? 0)
            if imageExtensions.contains(file.pathExtension.lowercased()) {
                pages += 1
            }
        }
        return (size, pages)
    }
}
