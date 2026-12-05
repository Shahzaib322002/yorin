import Foundation
import MediaCore
import Testing
@testable import Tachiyomi

/// The local videos folder: scanning, titling, import and the player's loader, all against temp folders.
@MainActor
struct LocalVideosTests {
    private func folder(files: [String: Data] = [:]) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("local-videos-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for (name, data) in files {
            try data.write(to: dir.appendingPathComponent(name))
        }
        return dir
    }

    @Test func scanListsVideosWithCleanTitles() throws {
        let dir = try folder(files: [
            "Harbor.Lights.S01E02.1080p.WEB-DL.mkv": Data("fake".utf8),
            "Quiet Orbit (2019).mp4": Data("fake".utf8),
            "Quiet Orbit (2019).en.srt": Data("fake".utf8),
            "notes.txt": Data("fake".utf8),
            ".hidden.mp4": Data("fake".utf8),
        ])
        try FileManager.default.createDirectory(
            at: dir.appendingPathComponent("Season 1", isDirectory: true), withIntermediateDirectories: true
        )
        try Data("fake".utf8).write(to: dir.appendingPathComponent("Season 1/Episode 1.mp4"))

        let entries = LocalVideos.entries(root: dir)
        #expect(entries.map(\.name) == ["Harbor.Lights.S01E02.1080p.WEB-DL.mkv", "Quiet Orbit (2019).mp4"])
        #expect(entries.map(\.title) == ["Harbor Lights S01E02", "Quiet Orbit (2019)"])
        #expect(entries[0].subtitles.isEmpty)
        #expect(entries[1].subtitles.count == 1)
        #expect(entries[1].subtitles.first?.lang == "en")
        #expect(entries[1].path == "/Quiet Orbit (2019).mp4")
    }

    @Test func scanCreatesTheFolder() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("local-videos-tests-\(UUID().uuidString)", isDirectory: true)
        #expect(!FileManager.default.fileExists(atPath: dir.path))
        #expect(LocalVideos.entries(root: dir).isEmpty)
        #expect(FileManager.default.fileExists(atPath: dir.path))
    }

    @Test func importMovesAndUniquifies() throws {
        let dir = try folder()
        let source = try folder(files: ["Movie.mkv": Data("fake".utf8)])
            .appendingPathComponent("Movie.mkv")
        let moved = try LocalVideos.importFile(from: source, to: dir)
        #expect(moved.lastPathComponent == "Movie.mkv")
        #expect(!FileManager.default.fileExists(atPath: source.path))
        #expect(FileManager.default.fileExists(atPath: moved.path))

        let second = try folder(files: ["Movie.mkv": Data("fake".utf8)])
            .appendingPathComponent("Movie.mkv")
        let movedAgain = try LocalVideos.importFile(from: second, to: dir)
        #expect(movedAgain.lastPathComponent == "Movie (2).mkv")
        #expect(LocalVideos.uniqueName("Movie.mkv", in: dir) == "Movie (3).mkv")
    }

    @Test func loaderOpensTheFileItself() async throws {
        let dir = try folder(files: [
            "Alien.mkv": Data("fake".utf8),
            "Harbor.mp4": Data("fake".utf8),
            "Harbor.en.srt": Data("fake".utf8),
        ])
        let loader = LocalVideos.loader(root: dir)
        let mkv = try await loader("/Alien.mkv", nil)
        #expect(mkv.count == 1)
        #expect(mkv[0].url == dir.appendingPathComponent("Alien.mkv").absoluteString)
        #expect(mkv[0].container == .mkv)
        #expect(mkv[0].subtitles.isEmpty)
        let mp4 = try await loader("/Harbor.mp4", nil)
        #expect(mp4[0].container == .mp4)
        #expect(mp4[0].subtitles.count == 1)
        #expect(mp4[0].subtitles.first?.lang == "en")
    }

    @Test func fileURLStripsTheLeadingSlash() throws {
        let dir = try folder()
        #expect(LocalVideos.fileURL(for: "/Movie.mkv", root: dir) == dir.appendingPathComponent("Movie.mkv"))
    }
}
