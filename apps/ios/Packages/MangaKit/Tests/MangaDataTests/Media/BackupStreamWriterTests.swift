import Foundation
import MangaCore
import Testing
@testable import MangaData

/// The streaming writer (`writeBackup`) must produce exactly the bytes of the old path,
/// `createBackup().encoded()`, which builds the whole backup in memory first.
struct BackupStreamWriterTests {
    private func streamed(_ database: AppDatabase, pageSize: Int = 100, options: MediaBackupOptions = .init())
        async throws -> Data {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("stream-\(UUID().uuidString).tachibk")
        defer { try? FileManager.default.removeItem(at: url) }
        let count = try await database.writeBackup(
            to: url, sourceNames: [42: "Given"], media: options, pageSize: pageSize
        )
        let data = try Data(contentsOf: url)
        #expect(count == data.count)
        return data
    }

    private func old(_ database: AppDatabase, options: MediaBackupOptions = .init()) async throws -> Data {
        try await database.createBackup(sourceNames: [42: "Given"], media: options).encoded()
    }

    @Test func gzipStreamEqualsOneShotWhateverTheSplit() throws {
        var input = Data()
        var seed: UInt64 = 0x9E37_79B9_7F4A_7C15
        for index in 0 ..< 400_000 {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            // Mostly text-like with some noise, so the matcher has real work.
            input.append(index % 7 == 0 ? UInt8(truncatingIfNeeded: seed >> 33) : UInt8(97 + (index / 13) % 26))
        }
        let expected = try Gzip.compress(input)
        for split in [1, 7, 4096, 65535, 65536, 100_003, input.count] {
            var output = Data()
            let writer = try GzipStreamWriter { output.append($0) }
            var offset = 0
            while offset < input.count {
                let end = min(offset + split, input.count)
                try writer.write(input.subdata(in: offset ..< end))
                offset = end
            }
            try writer.finish()
            #expect(output == expected, "split \(split)")
        }
        let empty = try GzipStreamWriter { _ in }
        try empty.finish()
    }

    @Test func emptyLibrary() async throws {
        let database = try AppDatabase.inMemory()
        #expect(try await streamed(database) == old(database))
    }

    @Test func mangaAndMediaLibraryAtEveryPageSize() async throws {
        let database = try await MediaBackupRestoreTests().populated()
        let expected = try await old(database)
        for size in [1, 2, 3, 100] {
            #expect(try await streamed(database, pageSize: size) == expected, "page size \(size)")
        }
        let full = MediaBackupOptions(
            fullEpisodeLists: true,
            mediaSourceNames: [MediaFixtures.animeSource: "Synthetic Anime"],
            settings: [BackupSetting(key: "player.quality", value: .string("720p"))]
        )
        #expect(try await streamed(database, pageSize: 2, options: full) == old(database, options: full))
    }

    /// 1,280 titles (880 manga, 400 media) with gaps from titles outside the library, across pages.
    @Test func largeLibraryIsByteForByteTheSame() async throws {
        let database = try AppDatabase.inMemory()
        var backup = MediaFixtures.large()
        let template = MangaGolden.backup().manga[0]
        backup.manga = (0 ..< 880).map { index in
            var manga = template
            manga.url = "/big/\(index)"
            manga.title = "Synthetic Big \(index)"
            manga.source = Int64(40 + index % 9)
            manga.favorite = index % 11 != 5
            return manga
        }
        backup.anime = backup.anime.enumerated().map { index, entry in
            var entry = entry
            entry.favorite = index % 13 != 4
            return entry
        }
        let restored = try await database.restore(backup)
        #expect(restored.errors.isEmpty)
        let reference = try await database.createBackup()
        #expect(reference.manga.count == 800)
        #expect(reference.anime.count > 300)
        let expected = try await old(database)
        let streamed = try await streamed(database)
        #expect(try Gzip.decompress(streamed) == Gzip.decompress(expected))
        #expect(streamed == expected)
        #expect(try await self.streamed(database, pageSize: 37) == expected)
    }
}
