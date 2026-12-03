import Foundation
import MangaCore
import Testing
import zlib
@testable import Tachiyomi

struct LocalSourceTests {
    /// A ZIP with one stored and one deflated entry, built by hand.
    static func zip(_ files: [(name: String, data: Data, deflate: Bool)]) -> Data {
        var archive = Data()
        var central = Data()
        func le16(_ value: Int) -> Data {
            Data([UInt8(value & 0xFF), UInt8((value >> 8) & 0xFF)])
        }
        func le32(_ value: Int) -> Data {
            le16(value & 0xFFFF) + le16((value >> 16) & 0xFFFF)
        }
        for file in files {
            let body = file.deflate ? rawDeflate(file.data) : file.data
            let crc = file.data.withUnsafeBytes { Int(crc32(
                0,
                $0.bindMemory(to: Bytef.self).baseAddress,
                uInt($0.count)
            )) }
            let offset = archive.count
            let name = Data(file.name.utf8)
            let method = file.deflate ? 8 : 0
            var local = le32(0x0403_4B50) + le16(20) + le16(0) + le16(method)
            local += le32(0) + le32(crc) + le32(body.count) + le32(file.data.count)
            local += le16(name.count) + le16(0)
            archive += local + name + body
            var entry = le32(0x0201_4B50) + le16(20) + le16(20) + le16(0) + le16(method)
            entry += le32(0) + le32(crc) + le32(body.count) + le32(file.data.count)
            entry += le16(name.count) + le16(0) + le16(0) + le16(0) + le16(0)
            entry += le32(0) + le32(offset)
            central += entry + name
        }
        let centralOffset = archive.count
        archive += central
        var end = le32(0x0605_4B50) + le16(0) + le16(0) + le16(files.count) + le16(files.count)
        end += le32(central.count) + le32(centralOffset) + le16(0)
        archive += end
        return archive
    }

    static func rawDeflate(_ data: Data) -> Data {
        var stream = z_stream()
        deflateInit2_(
            &stream,
            Z_DEFAULT_COMPRESSION,
            Z_DEFLATED,
            -15,
            8,
            Z_DEFAULT_STRATEGY,
            ZLIB_VERSION,
            Int32(MemoryLayout<z_stream>.size)
        )
        defer { deflateEnd(&stream) }
        var input = data
        var output = Data(count: data.count + 64)
        input.withUnsafeMutableBytes { raw in
            output.withUnsafeMutableBytes { out in
                stream.next_in = raw.bindMemory(to: Bytef.self).baseAddress
                stream.avail_in = uInt(raw.count)
                stream.next_out = out.bindMemory(to: Bytef.self).baseAddress
                stream.avail_out = uInt(out.count)
                deflate(&stream, Z_FINISH)
            }
        }
        output.count = Int(stream.total_out)
        return output
    }

    func makeLibrary() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let manga = root.appendingPathComponent("My Comic")
        try FileManager.default.createDirectory(
            at: manga.appendingPathComponent("Chapter 1"),
            withIntermediateDirectories: true
        )
        try Data("p1".utf8).write(to: manga.appendingPathComponent("Chapter 1/002.jpg"))
        try Data("p0".utf8).write(to: manga.appendingPathComponent("Chapter 1/001.jpg"))
        try Data("cover".utf8).write(to: manga.appendingPathComponent("cover.jpg"))
        try Data(#"{"title":"My Comic!","author":"Me","genre":["Action","Drama"],"status":"1"}"#.utf8)
            .write(to: manga.appendingPathComponent("details.json"))
        let page = Data(String(repeating: "image bytes ", count: 50).utf8)
        try Self.zip([("02.png", page, true), ("01.png", Data("first".utf8), false)])
            .write(to: manga.appendingPathComponent("Chapter 2.cbz"))
        return root
    }

    @Test func listsDetailsAndChaptersLikeJ2K() async throws {
        let source = try LocalSource(root: makeLibrary())
        #expect(source.id == 0)
        let popular = try await source.popular(page: 1)
        let manga = try #require(popular.mangas.first)
        #expect(manga.title == "My Comic")
        #expect(manga.thumbnailURL?.hasSuffix("cover.jpg") == true)

        let update = try await source.mangaUpdate(manga, chapters: [], fetchDetails: true, fetchChapters: true)
        #expect(update.manga.title == "My Comic!")
        #expect(update.manga.author == "Me")
        #expect(update.manga.genre == "Action, Drama")
        #expect(update.manga.status == .ongoing)
        #expect(update.chapters.map(\.name) == ["Chapter 2", "Chapter 1"])
    }

    @Test func readsImageFoldersAndArchives() async throws {
        let source = try LocalSource(root: makeLibrary())
        let update = try await source.mangaUpdate(
            SManga(url: "My Comic", title: "My Comic"),
            chapters: [],
            fetchDetails: false,
            fetchChapters: true
        )
        let folder = try #require(update.chapters.first { $0.name == "Chapter 1" })
        let folderPages = try await source.pages(folder)
        #expect(try await source.fetchImage(folderPages[0]) == Data("p0".utf8))

        let archive = try #require(update.chapters.first { $0.name == "Chapter 2" })
        let archivePages = try await source.pages(archive)
        #expect(archivePages.count == 2)
        #expect(try await source.fetchImage(archivePages[0]) == Data("first".utf8))
        #expect(try await source.fetchImage(archivePages[1]) == Data(String(repeating: "image bytes ", count: 50).utf8))
    }

    @Test func searchFiltersByFolderName() async throws {
        let source = try LocalSource(root: makeLibrary())
        #expect(try await source.search(page: 1, query: "comic", filters: []).mangas.count == 1)
        #expect(try await source.search(page: 1, query: "nothing", filters: []).mangas.isEmpty)
    }
}
