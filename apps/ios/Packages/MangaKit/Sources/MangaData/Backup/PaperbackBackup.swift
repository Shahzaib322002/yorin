import Foundation
import MangaCore
import SourceRuntime

/// A Paperback backup (`.pas4`) turned into the app's own `Backup`, so the usual restore (`AppDatabase.restore`)
/// brings it in. A `.pas4` is a ZIP of JSON files, each a dictionary keyed by UUID: `__LIBRARY_MANGA_V4`,
/// `__SOURCE_MANGA_V4`, `__MANGA_INFO_V4`, `__CHAPTER_V4`, `__CHAPTER_PROGRESS_MARKER_V4-<n>` and, with categories,
/// `__LIBRARY_TAB_V4`. Dates are seconds since 2001-01-01. Every part is read defensively: a missing or odd part or
/// entry is skipped, never fatal.
///
/// Paperback extensions don't run here, so each Paperback source becomes a placeholder source (a stable ID from
/// `paperback:<sourceId>`, named like the Paperback source), always: the Paperback manga and chapter IDs are stored
/// as the URLs and don't fit an installed source's URL scheme, so a later migration finds each title by name. An
/// installed source with the same name is only reported (`installedID`) as the suggested migration target.
public enum PaperbackBackup {
    /// One Paperback source in the backup and what became of it.
    public struct Source: Equatable, Hashable, Sendable, Identifiable {
        /// The placeholder source ID the titles are stored under.
        public var id: Int64
        public var name: String
        public var titles: Int
        /// The ID of the installed source with the same name, when there is one: the suggested migration target.
        public var installedID: Int64?
        public var isMatched: Bool {
            installedID != nil
        }
    }

    /// The backup, ready for `restore`, with the counts the result screen shows.
    public struct Import: Equatable, Sendable {
        public var backup: Backup
        public var sources: [Source]
        public var titles: Int
        public var categories: Int
        public var chapters: Int
        public var read: Int
    }

    public enum Failure: Error, Equatable, LocalizedError {
        case notPaperback

        public var errorDescription: String? {
            "This is not a Paperback backup."
        }
    }

    static let partLimit = 512 * 1024 * 1024
    static let referenceOffset: Double = 978_307_200

    /// Whether `data` is a ZIP with Paperback's parts, so a file is recognised by what is in it, not by its name.
    public static func isPaperback(_ data: Data) -> Bool {
        guard data.count > 22, data.prefix(2) == Data([0x50, 0x4B]),
              let zip = try? ZipArchive(data: data) else { return false }
        return zip.entries.keys.contains { name in
            let base = name.split(separator: "/").last.map(String.init) ?? name
            return base.hasPrefix("__LIBRARY_MANGA_V4") || base.hasPrefix("__SOURCE_MANGA_V4")
                || base.hasPrefix("__MANGA_INFO_V4")
        }
    }

    /// Reads a `.pas4`. `installed` are the installed sources (ID and name) to match Paperback sources against.
    public static func read(_ data: Data, installed: [(id: Int64, name: String)] = []) throws -> Import {
        guard let zip = try? ZipArchive(data: data) else { throw Failure.notPaperback }
        var parts: [String: [Data]] = [:]
        for path in zip.entries.keys.sorted() {
            let name = path.split(separator: "/").last.map(String.init) ?? path
            guard name.hasPrefix("__"), !path.hasPrefix("__MACOSX") else { continue }
            let base = name.split(separator: "-", maxSplits: 1).first.map(String.init) ?? name
            if let bytes = try? zip.contents(of: path, limit: partLimit) {
                parts[base, default: []].append(bytes)
            }
        }
        guard parts["__LIBRARY_MANGA_V4"] != nil || parts["__SOURCE_MANGA_V4"] != nil else {
            throw Failure.notPaperback
        }
        return map(parts, installed: installed)
    }

    /// The parts of a backup by name, each as its entries.
    private struct Parts {
        let library: [(key: String, value: [String: Any])]
        let sourceManga: [String: [String: Any]]
        let infos: [String: [String: Any]]
        let tabs: [(key: String, value: [String: Any])]
        let progress: [String: [String: Any]]
        let chaptersByManga: [String: [[String: Any]]]

        init(_ parts: [String: [Data]]) {
            func records(_ name: String) -> [(key: String, value: [String: Any])] {
                (parts[name] ?? []).flatMap { PaperbackBackup.records(in: $0) }
            }
            library = records("__LIBRARY_MANGA_V4")
            sourceManga = Dictionary(
                records("__SOURCE_MANGA_V4").map { (PaperbackBackup.id($0), $0.value) }
            ) { first, _ in first }
            infos = Dictionary(
                records("__MANGA_INFO_V4").map { (PaperbackBackup.id($0), $0.value) }
            ) { first, _ in first }
            tabs = records("__LIBRARY_TAB_V4")
            var progress: [String: [String: Any]] = [:]
            for marker in records("__CHAPTER_PROGRESS_MARKER_V4") {
                let chapterID = PaperbackBackup.string((marker.value["chapter"] as? [String: Any])?["id"])
                    ?? marker.key
                progress[chapterID] = marker.value
            }
            self.progress = progress
            var byManga: [String: [[String: Any]]] = [:]
            var seen = Set<String>()
            for chapter in records("__CHAPTER_V4") {
                let chapterID = PaperbackBackup.id(chapter)
                guard seen.insert(chapterID).inserted,
                      let mangaID = PaperbackBackup.string((chapter.value["sourceManga"] as? [String: Any])?["id"])
                else { continue }
                var value = chapter.value
                value["id"] = chapterID
                byManga[mangaID, default: []].append(value)
            }
            chaptersByManga = byManga
        }
    }

    // swiftlint:disable function_body_length
    /// The mapping from the parts' bytes (part name without its `-<n>` suffix) to a backup.
    static func map(_ rawParts: [String: [Data]], installed: [(id: Int64, name: String)]) -> Import {
        let parts = Parts(rawParts)
        // Categories: Paperback's library tabs, in their sort order, numbered 0… as a Mihon backup's `order`.
        let orderedTabs = parts.tabs.map { (
            id: Self.id($0),
            name: Self.string($0.value["name"]) ?? "",
            sort: Self.double($0.value["sortOrder"]) ?? 0
        ) }
        .filter { !$0.name.isEmpty }
        .sorted { ($0.sort, $0.name) < ($1.sort, $1.name) }
        var backup = Backup()
        var orderByTab: [String: Int] = [:]
        for (index, tab) in orderedTabs.enumerated() {
            backup.categories.append(BackupCategory(name: tab.name, order: index))
            orderByTab[tab.id] = index
        }

        var sources: [String: Source] = [:]
        var sourceOrder: [String] = []
        var read = 0
        var chapterCount = 0
        for entry in parts.library {
            let primary = (entry.value["primarySource"] as? [String: Any])?["id"]
            let secondary = (entry.value["secondarySources"] as? [[String: Any]])?.compactMap { $0["id"] }
            guard let sourceMangaID = Self.string(primary) ?? secondary?.compactMap({ Self.string($0) }).first,
                  let link = parts.sourceManga[sourceMangaID],
                  let paperbackSource = Self.string(link["sourceId"]), !paperbackSource.isEmpty,
                  let mangaURL = Self.string(link["mangaId"]), !mangaURL.isEmpty
            else { continue }
            let infoID = Self.string((link["mangaInfo"] as? [String: Any])?["id"])

            let key = Self.normalized(paperbackSource)
            if sources[key] == nil {
                let match = installed.first { Self.normalized($0.name) == key }
                sources[key] = Source(
                    id: Self.placeholderID(paperbackSource),
                    name: paperbackSource,
                    titles: 0,
                    installedID: match?.id
                )
                sourceOrder.append(key)
            }
            sources[key]?.titles += 1
            guard let sourceID = sources[key]?.id else { continue }

            var manga = BackupManga(source: sourceID, url: mangaURL)
            Self.fill(&manga, info: infoID.flatMap { parts.infos[$0] } ?? [:])
            manga.dateAdded = Self.milliseconds(entry.value["dateBookmarked"]) ?? 0
            manga.categories = (entry.value["libraryTabs"] as? [Any] ?? [])
                .compactMap { Self.string($0) }.compactMap { orderByTab[$0] }
            let rows = (parts.chaptersByManga[sourceMangaID] ?? [])
                .sorted { (Self.double($0["sortingIndex"]) ?? 0) < (Self.double($1["sortingIndex"]) ?? 0) }
            for (index, row) in rows.enumerated() {
                guard let chapter = Self.chapter(
                    row,
                    order: rows.count - 1 - index,
                    added: manga.dateAdded,
                    marker: parts.progress[Self.string(row["id"]) ?? ""],
                    history: &manga.history
                ) else { continue }
                read += chapter.read ? 1 : 0
                chapterCount += 1
                manga.chapters.append(chapter)
            }
            backup.manga.append(manga)
        }
        let ordered = sourceOrder.compactMap { sources[$0] }
        backup.sources = ordered.map { BackupSource(name: $0.name, sourceID: $0.id) }
        return Import(
            backup: backup,
            sources: ordered,
            titles: backup.manga.count,
            categories: backup.categories.count,
            chapters: chapterCount,
            read: read
        )
    }

    // swiftlint:enable function_body_length

    /// A title's details from its `__MANGA_INFO_V4` entry.
    private static func fill(_ manga: inout BackupManga, info: [String: Any]) {
        manga.title = (info["titles"] as? [Any])?.compactMap { Self.string($0) }.first { !$0.isEmpty } ?? manga.url
        manga.artist = string(info["artist"])
        manga.author = string(info["author"])
        manga.description = string(info["desc"])
        manga.thumbnailURL = string(info["image"]) ?? (info["covers"] as? [Any])?.compactMap { string($0) }.first
        manga.status = status(info["status"])
        manga.genre = labels(info["tags"])
    }

    /// A chapter with its read state and last page, and its history entry. Nil without a chapter ID.
    private static func chapter(
        _ row: [String: Any],
        order: Int,
        added: Int64,
        marker: [String: Any]?,
        history: inout [BackupHistory]
    ) -> BackupChapter? {
        guard let url = string(row["chapterId"]), !url.isEmpty else { return nil }
        let number = double(row["chapNum"]) ?? 0
        var chapter = BackupChapter(url: url, name: chapterName(row, number: number))
        let group = string(row["group"])
        chapter.scanlator = group?.isEmpty == false ? group : nil
        chapter.chapterNumber = Float(number)
        chapter.dateUpload = milliseconds(row["time"]) ?? 0
        chapter.dateFetch = added
        // Paperback numbers oldest first; a Mihon backup counts from the newest chapter.
        chapter.sourceOrder = order
        guard let marker else { return chapter }
        let completed = bool(marker["completed"])
        let page = count(marker["lastPage"])
        let total = count(marker["totalPages"])
        chapter.read = completed
        if !completed {
            chapter.lastPageRead = page
            chapter.pagesLeft = total > page ? total - page : 0
        }
        if completed || page > 0, let time = milliseconds(marker["time"]), time > 0 {
            history.append(BackupHistory(url: url, lastRead: time))
        }
        return chapter
    }

    /// The placeholder source ID for a Paperback source: the same on every device and every restore.
    public static func placeholderID(_ paperbackSource: String) -> Int64 {
        SourceID.generate(name: "paperback:\(paperbackSource)", lang: "paperback")
    }

    /// Case- and space-insensitive form of a source name.
    static func normalized(_ name: String) -> String {
        name.lowercased().filter { !$0.isWhitespace }
    }

    // MARK: JSON helpers

    /// The entries of a part: a dictionary of objects keyed by UUID, or a plain array of objects.
    private static func records(in data: Data) -> [(key: String, value: [String: Any])] {
        guard let json = try? JSONSerialization.jsonObject(with: data) else { return [] }
        if let dictionary = json as? [String: Any] {
            return dictionary.keys.sorted().compactMap { key in
                (dictionary[key] as? [String: Any]).map { (key, $0) }
            }
        }
        if let array = json as? [[String: Any]] {
            return array.enumerated().map { (string($1["id"]) ?? "#\($0)", $1) }
        }
        return []
    }

    private static func id(_ record: (key: String, value: [String: Any])) -> String {
        string(record.value["id"]) ?? record.key
    }

    private static func string(_ value: Any?) -> String? {
        switch value {
        case let text as String: text
        case let number as NSNumber where CFGetTypeID(number) != CFBooleanGetTypeID(): number.stringValue
        default: nil
        }
    }

    private static func double(_ value: Any?) -> Double? {
        switch value {
        case let number as NSNumber where CFGetTypeID(number) != CFBooleanGetTypeID(): number.doubleValue
        case let text as String: Double(text.trimmingCharacters(in: .whitespaces))
        default: nil
        }
    }

    /// A non-negative whole number, clamped so odd values can't trap.
    private static func count(_ value: Any?) -> Int {
        Int(min(max(double(value) ?? 0, 0), 1e9))
    }

    private static func bool(_ value: Any?) -> Bool {
        switch value {
        case let flag as Bool: flag
        case let number as NSNumber: number.intValue != 0
        case let text as String: ["true", "1", "yes"].contains(text.lowercased())
        default: false
        }
    }

    /// Seconds since 2001-01-01 as milliseconds since 1970; nil when absent or not a date.
    private static func milliseconds(_ value: Any?) -> Int64? {
        guard let seconds = double(value), seconds.isFinite, seconds > 0, seconds < 1e10 else { return nil }
        return Int64((seconds + referenceOffset) * 1000)
    }

    private static func status(_ value: Any?) -> Int {
        if let number = double(value), value is NSNumber {
            return (0 ... 6).contains(Int(number)) ? Int(number) : 0
        }
        switch string(value)?.lowercased().trimmingCharacters(in: .whitespaces) {
        case "ongoing", "publishing": return 1
        case "completed", "complete", "finished": return 2
        case "licensed": return 3
        case "cancelled", "canceled", "dropped": return 5
        case "hiatus", "on hiatus", "on_hiatus": return 6
        default: return 0
        }
    }

    /// Every tag label of every tag group.
    private static func labels(_ value: Any?) -> [String] {
        var labels: [String] = []
        for group in value as? [[String: Any]] ?? [] {
            for tag in group["tags"] as? [[String: Any]] ?? [] {
                if let label = string(tag["label"]), !label.isEmpty, !labels.contains(label) {
                    labels.append(label)
                }
            }
        }
        return labels
    }

    private static func chapterName(_ row: [String: Any], number: Double) -> String {
        if let name = string(row["name"])?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
            return name
        }
        let text = number == number.rounded() && abs(number) < 1e9 ? String(Int(number)) : String(number)
        if let volume = double(row["volume"]), volume > 0 {
            return "Vol. \(Int(volume)) Chapter \(text)"
        }
        return "Chapter \(text)"
    }
}
