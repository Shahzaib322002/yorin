import Foundation
@testable import MangaData

/// A fixed manga-only backup, and its bytes as the encoder wrote them before media existed.
/// Media must never change a single manga byte, so every media backup test compares against this.
enum MangaGolden {
    static func backup() -> Backup {
        var manga = BackupManga(source: 42, url: "/m/1")
        manga.title = "Synthetic Manga"
        manga.author = "Author"
        manga.genre = ["Action", "Drama"]
        manga.status = 2
        manga.thumbnailURL = "https://example.org/c.jpg"
        manga.dateAdded = 1_700_000_000_000
        var chapter = BackupChapter(url: "/c/1", name: "Ch.1")
        chapter.read = true
        chapter.chapterNumber = 1
        chapter.dateFetch = 1_700_000_100_000
        var second = BackupChapter(url: "/c/2", name: "Ch.2")
        second.lastPageRead = 7
        second.pagesLeft = 3
        second.chapterNumber = 2.5
        manga.chapters = [chapter, second]
        manga.categories = [0]
        var track = BackupTracking(syncID: 2)
        track.mediaID = 123_456
        track.title = "Synthetic Manga"
        track.lastChapterRead = 1
        track.score = 8.5
        track.status = 1
        manga.tracking = [track]
        manga.viewerFlags = 0
        manga.history = [BackupHistory(url: "/c/1", lastRead: 1_700_000_200_000, readDuration: 60000)]
        manga.excludedScanlators = ["Bad Scans"]
        return Backup(
            manga: [manga],
            categories: [BackupCategory(name: "Reading", order: 0)],
            sources: [BackupSource(name: "Synthetic", sourceID: 42)]
        )
    }

    /// `backup().protobuf()` from the encoder at phase-2-sources 180046a, before media existed, with one
    /// deliberate fix: tracking field 2 (libraryId) is now always written (`1000` after `0802`, so the
    /// tracking and manga lengths grow by 2). Mihon and J2K declare it with no default and rejected the
    /// whole backup when it was left out at 0.
    static let preChangeHex = """
    0adc01082a12042f6d2f311a0f53796e746865746963204d616e67612a06417574686f723a06416374696f6e3a054472616d6140024a1968\
    747470733a2f2f6578616d706c652e6f72672f632e6a70676880d095ffbc3182011a0a042f632f31120443682e31200138a0dd9bffbc314d\
    0000803f8201160a042f632f32120443682e3230074d00002040803203880100920126080210002a0f53796e746865746963204d616e6761\
    350000803f45000008414801a006c0c407a00601b80600c206110a042f632f3110c0eaa1ffbc3118e0d403e20609426164205363616e7312\
    090a0752656164696e67aa060d0a0953796e746865746963102a
    """

    static var preChangeBytes: Data {
        var data = Data()
        var digits = preChangeHex.makeIterator()
        while let high = digits.next(), let low = digits.next() {
            data.append(UInt8(String([high, low]), radix: 16) ?? 0)
        }
        return data
    }
}
