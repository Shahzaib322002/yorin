import CoreSpotlight
import Foundation
import MangaData
import os
import UIKit
import UniformTypeIdentifiers

/// The library in Spotlight search (CoreSpotlight needs no entitlement): title, author, artist,
/// genres and source as keywords, and a small cover. Kept up to date from the library itself, so
/// adding, editing and removing manga anywhere in the app (sync included) shows up; tapping a
/// result opens the manga.
@MainActor
final class SpotlightIndexer {
    private static let logger = Logger(subsystem: "Tachiyomi", category: "spotlight")
    private static let domain = "library"
    private static let signaturesKey = "spotlight_signatures"
    private let defaults: UserDefaults
    private var observation: Task<Void, Never>?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    static func identifier(mangaID: Int64) -> String {
        "manga/\(mangaID)"
    }

    static func mangaID(from identifier: String) -> Int64? {
        guard identifier.hasPrefix("manga/") else { return nil }
        return Int64(identifier.dropFirst("manga/".count))
    }

    /// Follows the library while `enabled`; turning it off empties the index.
    func update(enabled: Bool, app: AppModel) {
        observation?.cancel()
        observation = nil
        guard enabled, CSSearchableIndex.isIndexingAvailable() else {
            if !enabled {
                defaults.removeObject(forKey: Self.signaturesKey)
                CSSearchableIndex.default().deleteSearchableItems(withDomainIdentifiers: [Self.domain]) { _ in }
            }
            return
        }
        let library = app.database.observeLibrary()
        observation = Task { [weak self] in
            for await entries in library.replacingErrors() {
                // Library emissions come in bursts (reading changes counts); index once they settle.
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled else { return }
                await self?.index(entries.map(\.manga), app: app)
            }
        }
    }

    /// Indexes what is new or changed since last time and removes what left the library.
    private func index(_ library: [MangaRecord], app: AppModel) async {
        let previous = defaults.dictionary(forKey: Self.signaturesKey) as? [String: String] ?? [:]
        var current: [String: String] = [:]
        var changed: [MangaRecord] = []
        for manga in library {
            guard let id = manga.id else { continue }
            let identifier = Self.identifier(mangaID: id)
            let signature = Self.signature(manga)
            current[identifier] = signature
            if previous[identifier] != signature {
                changed.append(manga)
            }
        }
        let removed = Set(previous.keys).subtracting(current.keys)
        if !removed.isEmpty {
            try? await CSSearchableIndex.default().deleteSearchableItems(withIdentifiers: Array(removed))
        }
        for batch in stride(from: 0, to: changed.count, by: 25)
            .map({ Array(changed[$0 ..< min($0 + 25, changed.count)]) }) {
            guard !Task.isCancelled else { return }
            var items: [CSSearchableItem] = []
            for manga in batch {
                await items.append(item(for: manga, app: app))
            }
            do {
                try await CSSearchableIndex.default().indexSearchableItems(items)
            } catch {
                Self.logger.error("Indexing failed: \(error.localizedDescription, privacy: .public)")
                return
            }
        }
        defaults.set(current, forKey: Self.signaturesKey)
    }

    private static func signature(_ manga: MangaRecord) -> String {
        [manga.title, manga.author ?? "", manga.artist ?? "", manga.genre ?? "", manga.thumbnailURL ?? ""]
            .joined(separator: "\u{1F}")
    }

    private func item(for manga: MangaRecord, app: AppModel) async -> CSSearchableItem {
        let attributes = CSSearchableItemAttributeSet(contentType: .content)
        attributes.title = manga.title
        attributes.displayName = manga.title
        let people = [manga.author, manga.artist].compactMap(\.self).filter { !$0.isEmpty }
        let source = await app.sourceName(id: manga.source)
        attributes.contentDescription = ([people.joined(separator: ", "), source].filter { !$0.isEmpty })
            .joined(separator: " · ")
        attributes.creator = manga.author
        attributes.artist = manga.artist
        attributes.alternateNames = people
        attributes.keywords = manga.sManga.genres + people + [source]
        if let url = manga.thumbnailURL {
            attributes.thumbnailData = await Self.thumbnail(url, referer: app.referer(sourceID: manga.source))
        }
        let item = CSSearchableItem(
            uniqueIdentifier: Self.identifier(mangaID: manga.id ?? 0),
            domainIdentifier: Self.domain,
            attributeSet: attributes
        )
        item.expirationDate = .distantFuture
        return item
    }

    /// A small JPEG of the cover, from the cover cache when it is there.
    private static func thumbnail(_ url: String, referer: String?) async -> Data? {
        guard let image = try? await ImageLoader.shared.image(for: url, referer: referer) else { return nil }
        return await Task.detached(priority: .utility) {
            let thumbnail = image.preparingThumbnail(of: CGSize(width: 120, height: 180)) ?? image
            return thumbnail.jpegData(compressionQuality: 0.7)
        }.value
    }
}
