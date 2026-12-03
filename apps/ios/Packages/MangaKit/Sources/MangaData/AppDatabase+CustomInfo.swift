import Foundation
import GRDB
import MangaCore

/// What the user typed in J2K's "Edit" dialog (`CustomMangaManager.MangaJson`): nil or blank
/// fields keep the source's value, as J2K's `trimOrNull`.
public struct MangaInfoEdit: Hashable, Sendable {
    public var title: String?
    public var author: String?
    public var artist: String?
    public var description: String?
    public var genres: [String]?
    public var status: MangaStatus?

    public init(
        title: String? = nil,
        author: String? = nil,
        artist: String? = nil,
        description: String? = nil,
        genres: [String]? = nil,
        status: MangaStatus? = nil
    ) {
        self.title = title
        self.author = author
        self.artist = artist
        self.description = description
        self.genres = genres
        self.status = status
    }

    /// Whether nothing differs from the source, which J2K treats as removing the edits.
    public var isEmpty: Bool {
        title == nil && author == nil && artist == nil && description == nil && genres == nil && status == nil
    }

    /// Only the fields that differ from what the source says, trimmed; the rest become nil so
    /// later source changes to them still show. Mirrors J2K's `updateManga` for non-local manga.
    public func changes(from source: MangaRecord) -> MangaInfoEdit {
        func changed(_ value: String?, _ original: String?) -> String? {
            guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty,
                  trimmed != original else { return nil }
            return trimmed
        }
        let tags = (genres ?? []).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let originalTags = source.sManga.genres
        return MangaInfoEdit(
            title: changed(title, source.title),
            author: changed(author, source.author),
            artist: changed(artist, source.artist),
            description: changed(description, source.description),
            genres: tags.isEmpty || tags == originalTags ? nil : tags,
            status: status.flatMap { $0.rawValue == source.status ? nil : $0 }
        )
    }
}

/// A manga's edited details and what the source last said (J2K's `edits.json` entry). The
/// `mangas` row holds the edited values, so every screen shows them; the source values here
/// let a refresh keep the edits and "Reset" bring the source's back.
public struct MangaCustomInfo: Codable, Hashable, Sendable, FetchableRecord, PersistableRecord {
    public static let databaseTableName = "manga_custom_info"

    public var mangaID: Int64
    public var title: String?
    public var author: String?
    public var artist: String?
    public var description: String?
    public var genre: String?
    public var status: Int?
    public var sourceTitle: String
    public var sourceAuthor: String?
    public var sourceArtist: String?
    public var sourceDescription: String?
    public var sourceGenre: String?
    public var sourceStatus: Int

    public enum CodingKeys: String, CodingKey, ColumnExpression {
        case mangaID = "manga_id"
        case title, author, artist, description, genre, status
        case sourceTitle = "source_title"
        case sourceAuthor = "source_author"
        case sourceArtist = "source_artist"
        case sourceDescription = "source_description"
        case sourceGenre = "source_genre"
        case sourceStatus = "source_status"
    }

    init(mangaID: Int64, source manga: MangaRecord, edit: MangaInfoEdit) {
        self.mangaID = mangaID
        sourceTitle = manga.title
        sourceAuthor = manga.author
        sourceArtist = manga.artist
        sourceDescription = manga.description
        sourceGenre = manga.genre
        sourceStatus = manga.status
        set(edit)
    }

    mutating func set(_ edit: MangaInfoEdit) {
        title = edit.title
        author = edit.author
        artist = edit.artist
        description = edit.description
        genre = edit.genres?.joined(separator: ", ")
        status = edit.status?.rawValue
    }

    /// The edit as the dialog shows it.
    public var edit: MangaInfoEdit {
        MangaInfoEdit(
            title: title,
            author: author,
            artist: artist,
            description: description,
            genres: genre.map { SManga(url: "", title: "", genre: $0).genres },
            status: status.flatMap(MangaStatus.init(rawValue:))
        )
    }

    /// Puts the source's values back on the manga.
    func restoreSource(to manga: inout MangaRecord) {
        manga.title = sourceTitle
        manga.author = sourceAuthor
        manga.artist = sourceArtist
        manga.description = sourceDescription
        manga.genre = sourceGenre
        manga.status = sourceStatus
    }

    /// Remembers what the source now says, from a manga holding the source's values.
    mutating func recordSource(from manga: MangaRecord) {
        sourceTitle = manga.title
        sourceAuthor = manga.author
        sourceArtist = manga.artist
        sourceDescription = manga.description
        sourceGenre = manga.genre
        sourceStatus = manga.status
    }

    /// Lays the edits over the manga's source values.
    func applyEdits(to manga: inout MangaRecord) {
        manga.title = title ?? sourceTitle
        manga.author = author ?? sourceAuthor
        manga.artist = artist ?? sourceArtist
        manga.description = description ?? sourceDescription
        manga.genre = genre ?? sourceGenre
        manga.status = status ?? sourceStatus
    }

    /// The manga as the source has it, without the edits.
    public func sourceManga(_ manga: MangaRecord) -> MangaRecord {
        var original = manga
        restoreSource(to: &original)
        return original
    }
}

// MARK: - Edited details

public extension AppDatabase {
    func customInfo(mangaID: Int64) async throws -> MangaCustomInfo? {
        try await writer.read { try MangaCustomInfo.fetchOne($0, key: mangaID) }
    }

    /// Saves the user's edits (J2K's `CustomMangaManager.saveMangaInfo`): only fields that
    /// differ from the source are kept, and an edit that changes nothing removes the entry.
    /// Returns the manga with the edits applied.
    @discardableResult
    func setCustomInfo(mangaID: Int64, _ edit: MangaInfoEdit) async throws -> MangaRecord? {
        try await writer.write { db in
            guard var manga = try MangaRecord.fetchOne(db, key: mangaID) else { return nil }
            let existing = try MangaCustomInfo.fetchOne(db, key: mangaID)
            existing?.restoreSource(to: &manga)
            let changes = edit.changes(from: manga)
            if changes.isEmpty {
                try existing?.delete(db)
            } else {
                var info = existing ?? MangaCustomInfo(mangaID: mangaID, source: manga, edit: changes)
                info.set(changes)
                try info.save(db)
                info.applyEdits(to: &manga)
            }
            try manga.update(db)
            return manga
        }
    }

    /// Drops the edits and puts the source's values back (the dialog's "Reset").
    @discardableResult
    func resetCustomInfo(mangaID: Int64) async throws -> MangaRecord? {
        try await setCustomInfo(mangaID: mangaID, MangaInfoEdit())
    }
}
