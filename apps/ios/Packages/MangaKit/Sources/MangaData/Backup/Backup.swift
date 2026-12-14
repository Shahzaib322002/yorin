import Foundation

// swiftlint:disable cyclomatic_complexity

/// A `.tachibk`: Tachiyomi's manga fields (1, 2, 100/101), Aniyomi's anime fields (500–503, or
/// 3/4/103 in its old layout) and our extras (7700). Field numbers are in `BackupFieldPlan`.
public struct Backup: Equatable, Sendable {
    public var manga: [BackupManga] = []
    public var categories: [BackupCategory] = []
    public var sources: [BackupSource] = []
    /// Aniyomi's anime (top-level 501, or 3 in its old layout).
    public var anime: [BackupAnime] = []
    /// Anime categories (502, or 4 in the old layout); `BackupAnime.categories` holds their `order`.
    public var animeCategories: [BackupCategory] = []
    /// Anime source names (503, or 103 in the old layout).
    public var animeSources: [BackupAnimeSource] = []
    /// Novels (7701), their categories (7702) and sources (7703).
    public var novels: [BackupNovel] = []
    public var novelCategories: [BackupCategory] = []
    public var novelSources: [BackupSource] = []
    /// The Binge queue (7704), in queue order.
    public var queue: [BackupQueueEntry] = []
    /// Ours (7700).
    public var extras: ShioriExtras?

    public init(
        manga: [BackupManga] = [],
        categories: [BackupCategory] = [],
        sources: [BackupSource] = [],
        anime: [BackupAnime] = [],
        animeCategories: [BackupCategory] = [],
        animeSources: [BackupAnimeSource] = [],
        novels: [BackupNovel] = [],
        novelCategories: [BackupCategory] = [],
        novelSources: [BackupSource] = [],
        queue: [BackupQueueEntry] = [],
        extras: ShioriExtras? = nil
    ) {
        self.manga = manga
        self.categories = categories
        self.sources = sources
        self.anime = anime
        self.animeCategories = animeCategories
        self.animeSources = animeSources
        self.novels = novels
        self.novelCategories = novelCategories
        self.novelSources = novelSources
        self.queue = queue
        self.extras = extras
    }

    /// Whether any of Aniyomi's media fields (500–503) get written.
    var hasMedia: Bool {
        !anime.isEmpty || !animeCategories.isEmpty || !animeSources.isEmpty
    }

    init(protobuf data: Data) throws {
        typealias Field = BackupFieldPlan.Top
        var reader = Protobuf.Reader(data)
        var isLegacy = true
        var legacy = Backup()
        for (field, value) in try reader.fields() {
            switch field {
            case Field.manga: try manga.append(BackupManga(protobuf: value.data))
            case Field.categories: try categories.append(BackupCategory(protobuf: value.data))
            // 100 is the old "broken" source list (field 0 for the name), 101 the current one.
            case Field.brokenSources: try sources.append(BackupSource(protobuf: value.data, nameField: 0, idField: 1))
            case Field.sources: try sources.append(BackupSource(protobuf: value.data, nameField: 1, idField: 2))
            case Field.isLegacy: isLegacy = value.bool
            case Field.anime: try anime.append(BackupAnime(protobuf: value.data))
            case Field.animeCategories: try animeCategories.append(BackupCategory(protobuf: value.data))
            case Field.animeSources: try animeSources.append(BackupSource(
                    protobuf: value.data,
                    nameField: 1,
                    idField: 2
                ))
            case Field.legacyAnime: try legacy.anime.append(BackupAnime(protobuf: value.data))
            case Field.legacyAnimeCategories: try legacy.animeCategories.append(BackupCategory(protobuf: value.data))
            case Field.legacyAnimeSources:
                try legacy.animeSources.append(BackupSource(protobuf: value.data, nameField: 1, idField: 2))
            case Field.novels: try novels.append(BackupNovel(protobuf: value.data))
            case Field.novelCategories: try novelCategories.append(BackupCategory(protobuf: value.data))
            case Field.queue: try queue.append(BackupQueueEntry(protobuf: value.data))
            case Field.novelSources: try novelSources.append(BackupSource(
                    protobuf: value.data,
                    nameField: 1,
                    idField: 2
                ))
            case Field.shioriExtras: extras = try ShioriExtras(protobuf: value.data)
            default: break
            }
        }
        // Aniyomi's rule: a backup that doesn't say `isLegacy = false` may carry the old layout.
        if isLegacy {
            anime = legacy.anime + anime
            animeCategories = legacy.animeCategories + animeCategories
            animeSources = legacy.animeSources + animeSources
        }
    }

    /// The manga fields come first, byte for byte as before media existed. Media fields follow
    /// only when there is media, so a manga-only backup is unchanged. `BackupStreamWriter` writes
    /// the same fields, in the same order, straight from the database.
    func protobuf() -> Data {
        typealias Top = BackupTopLevel
        var data = Data()
        for manga in manga {
            data.append(Top.manga(manga))
        }
        for category in categories {
            data.append(Top.category(category))
        }
        for source in sources {
            data.append(Top.source(source))
        }
        if hasMedia {
            data.append(Top.notLegacy())
        }
        for entry in anime {
            data.append(Top.anime(entry))
        }
        for category in animeCategories {
            data.append(Top.animeCategory(category))
        }
        for source in animeSources {
            data.append(Top.animeSource(source))
        }
        for novel in novels {
            data.append(Top.novel(novel))
        }
        for category in novelCategories {
            data.append(Top.novelCategory(category))
        }
        for source in novelSources {
            data.append(Top.novelSource(source))
        }
        for entry in queue {
            data.append(Top.queue(entry))
        }
        if let extras, !extras.isEmpty {
            data.append(Top.extras(extras))
        }
        return data
    }
}

/// One top-level field of a backup each, as bytes. A backup is these fields one after another
/// (a top-level protobuf message has no length prefix), so the streaming writer can send each to
/// the gzip stream as soon as it is made.
enum BackupTopLevel {
    typealias Field = BackupFieldPlan.Top

    static func manga(_ manga: BackupManga) -> Data {
        field { $0.bytes(Field.manga, manga.protobuf()) }
    }

    static func category(_ category: BackupCategory) -> Data {
        field { $0.bytes(Field.categories, category.protobuf()) }
    }

    static func source(_ source: BackupSource) -> Data {
        field { writer in
            writer.message(Field.sources) { message in
                message.string(1, source.name)
                message.int(2, source.sourceID)
            }
        }
    }

    /// `isLegacy = false`, written whenever there is media.
    static func notLegacy() -> Data {
        field { $0.bool(Field.isLegacy, false, always: true) }
    }

    static func anime(_ entry: BackupAnime) -> Data {
        field { $0.bytes(Field.anime, entry.protobuf()) }
    }

    static func animeCategory(_ category: BackupCategory) -> Data {
        field { $0.bytes(Field.animeCategories, category.protobuf(includeID: true)) }
    }

    static func animeSource(_ source: BackupAnimeSource) -> Data {
        field { writer in
            writer.message(Field.animeSources) { message in
                message.string(BackupFieldPlan.Source.name, source.name)
                message.int(BackupFieldPlan.Source.sourceID, source.sourceID, always: true)
            }
        }
    }

    static func novel(_ novel: BackupNovel) -> Data {
        field { $0.bytes(Field.novels, novel.protobuf()) }
    }

    static func novelCategory(_ category: BackupCategory) -> Data {
        field { $0.bytes(Field.novelCategories, category.protobuf(includeID: true)) }
    }

    static func novelSource(_ source: BackupSource) -> Data {
        field { writer in
            writer.message(Field.novelSources) { message in
                message.string(BackupFieldPlan.Source.name, source.name)
                message.int(BackupFieldPlan.Source.sourceID, source.sourceID, always: true)
            }
        }
    }

    static func queue(_ entry: BackupQueueEntry) -> Data {
        field { $0.bytes(Field.queue, entry.protobuf()) }
    }

    static func extras(_ extras: ShioriExtras) -> Data {
        field { $0.bytes(Field.shioriExtras, extras.protobuf()) }
    }

    private static func field(_ build: (inout Protobuf.Writer) -> Void) -> Data {
        var writer = Protobuf.Writer()
        build(&writer)
        return writer.data
    }
}

// swiftlint:enable cyclomatic_complexity
