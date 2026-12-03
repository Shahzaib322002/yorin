import Foundation
import MangaCore
import Testing
@testable import MangaData

/// J2K's "Edit" dialog: edits kept apart from the source's details, surviving a refresh and
/// undone by "Reset".
struct CustomInfoTests {
    let database: AppDatabase

    init() throws {
        database = try .inMemory()
    }

    private func insert() async throws -> Int64 {
        let manga = try await database.networkToLocalManga(SManga(url: "/m/1", title: "Source title"), source: 2)
        let id = try #require(manga.id)
        let details = SManga(
            url: "/m/1",
            title: "Source title",
            artist: "Source artist",
            author: "Source author",
            description: "Source description",
            genre: "Action, Drama",
            status: .ongoing
        )
        _ = try await database.updateDetails(mangaID: id, from: details)
        return id
    }

    @Test func savesEditsOverTheSourceValues() async throws {
        let id = try await insert()
        let edited = try #require(try await database.setCustomInfo(mangaID: id, MangaInfoEdit(
            title: "  My title ",
            author: "Source author",
            description: "",
            genres: ["Comedy", "Drama"],
            status: .completed
        )))
        #expect(edited.title == "My title")
        #expect(edited.author == "Source author")
        #expect(edited.description == "Source description")
        #expect(edited.genre == "Comedy, Drama")
        #expect(edited.status == MangaStatus.completed.rawValue)
        // Only what differs from the source is stored.
        let info = try #require(try await database.customInfo(mangaID: id))
        #expect(info.title == "My title")
        #expect(info.author == nil)
        #expect(info.description == nil)
        #expect(info.sourceTitle == "Source title")
        #expect(try await database.manga(id: id)?.title == "My title")
    }

    @Test func refreshKeepsEditsAndRecordsNewSourceValues() async throws {
        let id = try await insert()
        try await database.setCustomInfo(mangaID: id, MangaInfoEdit(title: "My title", status: .completed))
        let refreshed = try #require(try await database.updateDetails(mangaID: id, from: SManga(
            url: "/m/1",
            title: "New source title",
            author: "New author",
            status: .onHiatus
        )))
        #expect(refreshed.title == "My title")
        #expect(refreshed.status == MangaStatus.completed.rawValue)
        // Fields not edited follow the source.
        #expect(refreshed.author == "New author")
        let info = try #require(try await database.customInfo(mangaID: id))
        #expect(info.sourceTitle == "New source title")
        #expect(info.sourceStatus == MangaStatus.onHiatus.rawValue)
    }

    @Test func resetBringsBackTheSourceValues() async throws {
        let id = try await insert()
        try await database.setCustomInfo(mangaID: id, MangaInfoEdit(title: "My title", genres: ["Romance"]))
        _ = try await database.updateDetails(mangaID: id, from: SManga(url: "/m/1", title: "Renamed"))
        let reset = try #require(try await database.resetCustomInfo(mangaID: id))
        #expect(reset.title == "Renamed")
        #expect(reset.genre == "Action, Drama")
        #expect(try await database.customInfo(mangaID: id) == nil)
    }

    @Test func anEditMatchingTheSourceRemovesTheEntry() async throws {
        let id = try await insert()
        try await database.setCustomInfo(mangaID: id, MangaInfoEdit(title: "My title"))
        let manga = try #require(try await database.setCustomInfo(mangaID: id, MangaInfoEdit(
            title: "Source title",
            genres: ["Action", "Drama"],
            status: .ongoing
        )))
        #expect(manga.title == "Source title")
        #expect(try await database.customInfo(mangaID: id) == nil)
    }

    @Test func editingAgainKeepsTheOriginalSourceValues() async throws {
        let id = try await insert()
        try await database.setCustomInfo(mangaID: id, MangaInfoEdit(title: "First"))
        try await database.setCustomInfo(mangaID: id, MangaInfoEdit(title: "Second", author: "Me"))
        let info = try #require(try await database.customInfo(mangaID: id))
        #expect(info.sourceTitle == "Source title")
        #expect(info.sourceAuthor == "Source author")
        #expect(info.edit.title == "Second")
        #expect(info.edit.author == "Me")
        let source = try info.sourceManga(#require(try await database.manga(id: id)))
        #expect(source.title == "Source title")
    }
}
