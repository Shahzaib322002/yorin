import Foundation
import MangaCore
import zlib

/// J2K's local source (`LocalSource`): manga stored on the device in `Documents/local`, which the
/// Files app shows as On My iPhone → Tachiyomi → local. Each manga is a folder; each chapter is a
/// folder of images or a .cbz/.zip archive. An optional `cover.jpg` and `details.json`
/// (title, author, artist, description, genre, status) fill in the details, as in J2K.
struct LocalSource: Source {
    /// J2K's `LocalSource.ID`.
    static let sourceID: Int64 = 0

    let id = LocalSource.sourceID
    let name = "Local source"
    let lang = "other"
    let supportsLatest = true
    let root: URL

    init(root: URL = LocalSource.defaultRoot) {
        self.root = root
    }

    static var defaultRoot: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("local")
    }

    static let imageExtensions: Set<String> = ["jpg", "jpeg", "png", "webp", "gif", "avif", "heic"]
    static let archiveExtensions: Set<String> = ["cbz", "zip"]

    private var fileManager: FileManager {
        .default
    }

    private func contents(_ url: URL) -> [URL] {
        (try? fileManager.contentsOfDirectory(at: url, includingPropertiesForKeys: [.contentModificationDateKey]))?
            .filter { !$0.lastPathComponent.hasPrefix(".") } ?? []
    }

    private func isDirectory(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
    }

    private func modified(_ url: URL) -> Date {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
    }

    // MARK: Listing

    private func allManga() -> [URL] {
        try? fileManager.createDirectory(at: root, withIntermediateDirectories: true)
        return contents(root).filter(isDirectory)
    }

    private func manga(for folder: URL) -> SManga {
        var manga = SManga(url: folder.lastPathComponent, title: folder.lastPathComponent)
        if let cover = contents(folder).first(where: {
            $0.deletingPathExtension().lastPathComponent.lowercased() == "cover"
                && Self.imageExtensions.contains($0.pathExtension.lowercased())
        }) {
            // Relative to the local folder, so it survives the container moving on reinstall.
            manga.thumbnailURL = LocalCoverPath.reference(for: cover, root: root) ?? cover.absoluteString
        }
        return manga
    }

    func popular(page _: Int) async throws -> MangaPage {
        let mangas = allManga()
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
            .map(manga(for:))
        return MangaPage(mangas: mangas, hasNextPage: false)
    }

    func latest(page _: Int) async throws -> MangaPage {
        let mangas = allManga().sorted { modified($0) > modified($1) }.map(manga(for:))
        return MangaPage(mangas: mangas, hasNextPage: false)
    }

    func search(page _: Int, query: String, filters _: [Filter]) async throws -> MangaPage {
        let mangas = allManga()
            .filter { query.isEmpty || $0.lastPathComponent.localizedCaseInsensitiveContains(query) }
            .map(manga(for:))
        return MangaPage(mangas: mangas, hasNextPage: false)
    }

    // MARK: Details and chapters

    /// J2K's `details.json`.
    struct Details: Decodable {
        let title: String?
        let author: String?
        let artist: String?
        let description: String?
        let genre: [String]?
        let status: String?
    }

    func mangaUpdate(
        _ manga: SManga,
        chapters: [SChapter],
        fetchDetails: Bool,
        fetchChapters: Bool
    ) async throws -> MangaUpdate {
        let folder = root.appendingPathComponent(manga.url, isDirectory: true)
        var updated = self.manga(for: folder)
        updated.initialized = true
        if fetchDetails, let data = try? Data(contentsOf: folder.appendingPathComponent("details.json")),
           let details = try? JSONDecoder().decode(Details.self, from: data) {
            updated.title = details.title ?? updated.title
            updated.author = details.author
            updated.artist = details.artist
            updated.description = details.description
            updated.genre = details.genre?.joined(separator: ", ")
            // J2K's details.json status: 0 unknown, 1 ongoing, 2 completed, 3 licensed.
            updated.status = details.status.flatMap(Int.init).flatMap(MangaStatus.init(rawValue:)) ?? .unknown
        }
        guard fetchChapters else { return MangaUpdate(manga: updated, chapters: chapters) }
        let found = contents(folder)
            .filter { isDirectory($0) || Self.archiveExtensions.contains($0.pathExtension.lowercased()) }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedDescending }
            .map { file in
                SChapter(
                    url: "\(manga.url)/\(file.lastPathComponent)",
                    name: isDirectory(file) ? file.lastPathComponent : file.deletingPathExtension().lastPathComponent,
                    dateUpload: Int64(modified(file).timeIntervalSince1970 * 1000)
                )
            }
        return MangaUpdate(manga: updated, chapters: found)
    }

    // MARK: Pages

    func pages(_ chapter: SChapter) async throws -> [Page] {
        let location = root.appendingPathComponent(chapter.url)
        if isDirectory(location) {
            return contents(location)
                .filter { Self.imageExtensions.contains($0.pathExtension.lowercased()) }
                .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
                .enumerated()
                .map { Page(index: $0.offset, url: "", imageURL: $0.element.absoluteString) }
        }
        let archive = try ZipArchive(url: location)
        return archive.entries
            .filter {
                Self.imageExtensions.contains(($0.name as NSString).pathExtension.lowercased()) && !$0.name
                    .hasPrefix("__MACOSX")
            }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            .enumerated()
            .map { Page(index: $0.offset, url: "\(chapter.url)#\($0.element.name)", imageURL: nil) }
    }

    func imageURL(_ page: Page) async throws -> String {
        page.imageURL ?? page.url
    }

    func fetchImage(_ page: Page) async throws -> Data {
        if let imageURL = page.imageURL, let url = URL(string: imageURL), url.isFileURL {
            return try Data(contentsOf: url)
        }
        // "<manga>/<archive>#<entry>": an image inside a .cbz/.zip.
        let parts = page.url.split(separator: "#", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { throw SourceError.missingImageURL(page: page.index) }
        return try ZipArchive(url: root.appendingPathComponent(parts[0])).data(for: parts[1])
    }
}

/// Reads ZIP/CBZ archives: the central directory, then stored or deflated entries.
struct ZipArchive {
    struct Entry {
        let name: String
        let method: UInt16
        let compressedSize: Int
        let size: Int
        let localHeaderOffset: Int
    }

    struct Failure: Error {
        let reason: String
    }

    let data: Data
    let entries: [Entry]

    init(url: URL) throws {
        try self.init(data: Data(contentsOf: url, options: .mappedIfSafe))
    }

    init(data: Data) throws {
        self.data = data
        let bytes = [UInt8](data)
        func u16(_ offset: Int) -> Int {
            Int(bytes[offset]) | Int(bytes[offset + 1]) << 8
        }
        func u32(_ offset: Int) -> Int {
            u16(offset) | u16(offset + 2) << 16
        }
        // Find the end-of-central-directory record from the end.
        guard bytes.count >= 22, let end = stride(from: bytes.count - 22, through: max(0, bytes.count - 65557), by: -1)
            .first(where: { u32($0) == 0x0605_4B50 }) else { throw Failure(reason: "not a zip archive") }
        let count = u16(end + 10)
        var offset = u32(end + 16)
        var entries: [Entry] = []
        for _ in 0 ..< count {
            guard offset + 46 <= bytes.count,
                  u32(offset) == 0x0201_4B50 else { throw Failure(reason: "bad central directory") }
            let nameLength = u16(offset + 28)
            let extraLength = u16(offset + 30)
            let commentLength = u16(offset + 32)
            let name = String(bytes: bytes[(offset + 46) ..< (offset + 46 + nameLength)], encoding: .utf8) ?? ""
            entries.append(Entry(
                name: name,
                method: UInt16(u16(offset + 10)),
                compressedSize: u32(offset + 20),
                size: u32(offset + 24),
                localHeaderOffset: u32(offset + 42)
            ))
            offset += 46 + nameLength + extraLength + commentLength
        }
        self.entries = entries
    }

    func data(for name: String) throws -> Data {
        guard let entry = entries.first(where: { $0.name == name }) else { throw Failure(reason: "no entry \(name)") }
        let bytes = data
        let header = entry.localHeaderOffset
        func u16(_ offset: Int) -> Int {
            Int(bytes[bytes.startIndex + offset]) | Int(bytes[bytes.startIndex + offset + 1]) << 8
        }
        let start = header + 30 + u16(header + 26) + u16(header + 28)
        let compressed = bytes
            .subdata(in: (bytes.startIndex + start) ..< (bytes.startIndex + start + entry.compressedSize))
        switch entry.method {
        case 0: return compressed
        case 8: return try Self.inflateRaw(compressed, expectedSize: entry.size)
        default: throw Failure(reason: "unsupported compression \(entry.method)")
        }
    }

    /// Raw deflate (no zlib header), as ZIP stores it.
    static func inflateRaw(_ input: Data, expectedSize: Int) throws -> Data {
        var stream = z_stream()
        guard inflateInit2_(&stream, -15, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else {
            throw Failure(reason: "inflate init")
        }
        defer { inflateEnd(&stream) }
        var output = Data(count: max(expectedSize, 1))
        var source = input
        let status: Int32 = source.withUnsafeMutableBytes { raw in
            output.withUnsafeMutableBytes { out in
                stream.next_in = raw.bindMemory(to: Bytef.self).baseAddress
                stream.avail_in = uInt(raw.count)
                stream.next_out = out.bindMemory(to: Bytef.self).baseAddress
                stream.avail_out = uInt(out.count)
                return inflate(&stream, Z_FINISH)
            }
        }
        guard status == Z_STREAM_END else { throw Failure(reason: "inflate failed (\(status))") }
        output.count = Int(stream.total_out)
        return output
    }
}
