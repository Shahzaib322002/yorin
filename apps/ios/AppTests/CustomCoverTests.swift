import Foundation
import MangaCore
import MangaData
import Testing
import UIKit
@testable import Tachiyomi

/// J2K's custom covers (`CoverCache`) and local covers kept relative to the local folder.
@MainActor
struct CustomCoverTests {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("custom-covers-\(UUID().uuidString)", isDirectory: true)

    static func png(_ color: UIColor = .red) -> Data {
        UIGraphicsImageRenderer(size: CGSize(width: 4, height: 6)).pngData { context in
            color.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 4, height: 6))
        }
    }

    @Test func setStoresTheImageAndGivesAFileURL() throws {
        let covers = CustomCovers(directory: directory)
        #expect(covers.url(for: 7) == nil)
        try covers.set(Self.png(), mangaID: 7)
        let url = try #require(covers.url(for: 7))
        #expect(covers.hasCover(7))
        #expect(url.hasPrefix(covers.file(for: 7).absoluteString))
        #expect(FileManager.default.contents(atPath: covers.file(for: 7).path) == Self.png())
        // Another instance (the next launch) finds it on disk.
        #expect(CustomCovers(directory: directory).hasCover(7))
    }

    @Test func replacingChangesTheURLSoCachesMiss() throws {
        let covers = CustomCovers(directory: directory)
        try covers.set(Self.png(.red), mangaID: 7)
        let first = try #require(covers.url(for: 7))
        try covers.set(Self.png(.blue), mangaID: 7)
        let second = try #require(covers.url(for: 7))
        #expect(first != second)
    }

    @Test func resetRemovesTheCover() throws {
        let covers = CustomCovers(directory: directory)
        try covers.set(Self.png(), mangaID: 7)
        covers.reset(mangaID: 7)
        #expect(covers.url(for: 7) == nil)
        #expect(!FileManager.default.fileExists(atPath: covers.file(for: 7).path))
        #expect(!CustomCovers(directory: directory).hasCover(7))
    }

    @Test func rejectsDataThatIsNotAnImage() {
        let covers = CustomCovers(directory: directory)
        #expect(throws: CustomCovers.Failure.self) { try covers.set(Data("nope".utf8), mangaID: 7) }
        #expect(!covers.hasCover(7))
    }

    @Test func readerHookNeedsALibraryOrLocalManga() throws {
        let covers = CustomCovers(directory: directory)
        var manga = MangaRecord(source: 2, manga: SManga(url: "/m", title: "M"))
        manga.id = 3
        #expect(throws: CustomCovers.Failure.self) { try covers.setCover(Self.png(), for: manga) }
        manga.favorite = true
        try covers.setCover(Self.png(), for: manga)
        #expect(covers.hasCover(3))
        try covers.copy(from: 3, to: 4)
        #expect(covers.hasCover(4))
    }

    @Test func versionedFileURLsLoadThroughTheImageLoader() async throws {
        let covers = CustomCovers(directory: directory)
        try covers.set(Self.png(), mangaID: 9)
        let stored = try #require(covers.url(for: 9))
        let url = try #require(URL(string: stored))
        let data = try await ImageLoader.data(for: url, referer: nil, session: .shared)
        #expect(data == Self.png())
    }

    // MARK: Local covers

    @Test func localCoversAreStoredRelativeToTheLocalFolder() {
        let root = URL(fileURLWithPath: "/var/mobile/Containers/Data/Application/NEW/Documents/local")
        let cover = root.appendingPathComponent("My Manga/cover.jpg")
        let stored = LocalCoverPath.reference(for: cover, root: root)
        #expect(stored == "local://My%20Manga/cover.jpg")
        #expect(LocalCoverPath.fileURL(for: stored ?? "", root: root) == cover)
        #expect(LocalCoverPath.reference(for: URL(fileURLWithPath: "/tmp/x.jpg"), root: root) == nil)
    }

    @Test func absolutePathsFromAnOldContainerAreRebased() {
        let root = URL(fileURLWithPath: "/var/mobile/Containers/Data/Application/NEW/Documents/local")
        let old = "file:///var/mobile/Containers/Data/Application/OLD/Documents/local/My%20Manga/cover.jpg"
        #expect(LocalCoverPath.resolve(old, root: root) == root.appendingPathComponent("My Manga/cover.jpg")
            .absoluteString)
        #expect(LocalCoverPath.migrated(old) == "local://My%20Manga/cover.jpg")
        // J2K on Android stored a plain path.
        #expect(LocalCoverPath.migrated("/storage/emulated/0/Tachiyomi/local/A/cover.png") == "local://A/cover.png")
        // Web covers are left alone.
        let web = "https://example.com/local/cover.jpg"
        #expect(LocalCoverPath.resolve(web, root: root) == web)
        #expect(LocalCoverPath.migrated(web) == nil)
    }

    @Test func localSourceStoresRelativeCovers() async throws {
        let root = directory.appendingPathComponent("local", isDirectory: true)
        let folder = root.appendingPathComponent("Manga A", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Self.png().write(to: folder.appendingPathComponent("cover.png"))
        let page = try await LocalSource(root: root).popular(page: 1)
        let stored = try #require(page.mangas.first?.thumbnailURL)
        #expect(stored == "local://Manga%20A/cover.png")
        #expect(LocalCoverPath.fileURL(for: stored, root: root)?.path == folder.appendingPathComponent("cover.png")
            .path)
    }
}
