import Foundation
import MangaCore
import os
import SourceRuntime

/// What a page needs beyond its image URL, kept in `Page.url`: the source's page context, and
/// for `PageContent::Zip` the image's path inside the archive.
struct AixPageReference: Codable, Hashable {
    static let prefix = "aidoku-page:"

    var context: [String: String]?
    var zipPath: String?

    init(context: [String: String]? = nil, zipPath: String? = nil) {
        self.context = context
        self.zipPath = zipPath
    }

    init?(_ url: String) {
        guard url.hasPrefix(Self.prefix),
              let reference = try? JSONDecoder().decode(Self.self, from: Data(url.dropFirst(Self.prefix.count).utf8))
        else { return nil }
        self = reference
    }

    var url: String {
        guard context != nil || zipPath != nil,
              let json = try? JSONEncoder().encode(self) else { return "" }
        return Self.prefix + (String(bytes: json, encoding: .utf8) ?? "")
    }
}

extension AixPage {
    /// The app's page, or nil for content the reader cannot show (text pages).
    func appPage(index: Int, takeImage: (Int32) -> Data?) -> Page? {
        switch content {
        case let .url(url, context):
            return Page(index: index, url: AixPageReference(context: context).url, imageURL: url)
        case let .image(rid):
            guard let data = takeImage(rid) else { return nil }
            return Page(index: index, imageURL: "data:image/png;base64,\(data.base64EncodedString())")
        case let .zip(url, path):
            return Page(index: index, url: AixPageReference(zipPath: path).url, imageURL: url)
        case .text:
            return nil
        }
    }
}

extension AixSource {
    public func imageRequest(_ page: Page) async throws -> URLRequest {
        guard let string = page.imageURL else { throw SourceError.missingImageURL(page: page.index) }
        let context = AixPageReference(page.url)?.context
        if exports.contains("get_image_request") {
            return try await runtime.run { try $0.imageRequest(url: string, context: context) }
        }
        guard let url = URL(string: string) else { throw SourceError.invalidURL(string) }
        return URLRequest(url: url)
    }

    public func fetchImage(_ page: Page) async throws -> Data {
        if let inline = page.imageURL.flatMap(Self.dataURL) {
            return inline
        }
        let reference = AixPageReference(page.url)
        if let path = reference?.zipPath {
            return try await zipImage(page, path: path)
        }
        let request = try await imageRequest(page)
        let response = try await network.client.send(request, fetch: .image)
        guard exports.contains("process_page_image") else { return response.data }
        let info = AixImageResponseInfo(
            code: response.statusCode,
            headers: Self.headers(of: response.response),
            url: request.url?.absoluteString,
            requestHeaders: request.allHTTPHeaderFields ?? [:]
        )
        let data = response.data
        return try await runtime.run { instance in
            try instance.processPageImage(data, response: info, context: reference?.context)
        }
    }

    private func zipImage(_ page: Page, path: String) async throws -> Data {
        let request = try await imageRequest(page)
        guard let key = request.url?.absoluteString else { throw SourceError.missingImageURL(page: page.index) }
        let archive: ZipArchive
        if let cached = AixZipCache.shared.archive(for: key) {
            archive = cached
        } else {
            archive = try await ZipArchive(data: network.client.send(request).data)
            AixZipCache.shared.store(archive, for: key)
        }
        guard let data = try archive.contents(of: path) else {
            throw SourceError.parsing("\(path) is missing from the chapter archive")
        }
        return data
    }

    private static func dataURL(_ string: String) -> Data? {
        guard string.hasPrefix("data:"), let comma = string.firstIndex(of: ",") else { return nil }
        return Data(base64Encoded: String(string[string.index(after: comma)...]))
    }

    private static func headers(of response: HTTPURLResponse) -> [String: String] {
        var headers: [String: String] = [:]
        for (name, value) in response.allHeaderFields {
            headers[String(describing: name)] = String(describing: value)
        }
        return headers
    }
}

/// The last chapter archive downloaded, so a zip's pages do not download it once each.
final class AixZipCache: Sendable {
    static let shared = AixZipCache()

    private let entry = OSAllocatedUnfairLock<(key: String, archive: ZipArchive)?>(initialState: nil)

    func archive(for key: String) -> ZipArchive? {
        entry.withLock { $0?.key == key ? $0?.archive : nil }
    }

    func store(_ archive: ZipArchive, for key: String) {
        entry.withLock { $0 = (key, archive) }
    }
}

// MARK: - Model conversion

extension AixManga {
    /// The manga as a source sees it, from what the app stored.
    init(_ manga: SManga) {
        self.init(key: manga.url, title: manga.title)
        cover = manga.thumbnailURL
        artists = manga.artist.map { [$0] }
        authors = manga.author.map { [$0] }
        description = manga.description
        tags = manga.genre == nil ? nil : manga.genres
        status = switch manga.status {
        case .ongoing: .ongoing
        case .completed, .publishingFinished: .completed
        case .cancelled: .cancelled
        case .onHiatus: .hiatus
        default: .unknown
        }
        updateStrategy = manga.updateStrategy == .onlyFetchOnce ? 1 : 0
    }

    var sManga: SManga {
        SManga(
            url: key,
            title: title,
            artist: artists.flatMap { $0.isEmpty ? nil : $0.joined(separator: ", ") },
            author: authors.flatMap { $0.isEmpty ? nil : $0.joined(separator: ", ") },
            description: description,
            genre: tags.flatMap { $0.isEmpty ? nil : $0.joined(separator: ", ") },
            status: appStatus,
            thumbnailURL: cover,
            updateStrategy: updateStrategy == 1 ? .onlyFetchOnce : .alwaysUpdate
        )
    }

    private var appStatus: MangaStatus {
        switch status {
        case .unknown: .unknown
        case .ongoing: .ongoing
        case .completed: .completed
        case .cancelled: .cancelled
        case .hiatus: .onHiatus
        }
    }
}

extension AixChapter {
    /// The chapter as the app stores it. Aidoku shows "Vol. 2 Ch. 10 - Title"; so does this name.
    func sChapter(mangaKey: String, multiLanguage: Bool) -> SChapter {
        var parts: [String] = []
        if let volumeNumber {
            parts.append("Vol. \(Self.format(volumeNumber))")
        }
        if let chapterNumber {
            parts.append("Ch. \(Self.format(chapterNumber))")
        }
        var name = parts.joined(separator: " ")
        if let title, !title.isEmpty {
            name = name.isEmpty ? title : "\(name) - \(title)"
        }
        if name.isEmpty {
            name = "Chapter"
        }
        if multiLanguage, let language, !language.isEmpty {
            name += " [\(language.uppercased())]"
        }
        if locked {
            name = "(Locked) " + name
        }
        return SChapter(
            url: AixChapterKey(manga: mangaKey, chapter: key).url,
            name: name,
            dateUpload: (dateUploaded ?? 0) * 1000,
            chapterNumber: chapterNumber ?? -1,
            scanlator: scanlators.flatMap { $0.isEmpty ? nil : $0.joined(separator: ", ") }
        )
    }

    private static func format(_ number: Float) -> String {
        number == number.rounded() ? String(Int(number)) : String(number)
    }
}
