import Foundation
import GRDB

/// Where this device stands on one title, as contract rows (Continue on: "you already continued here").
public struct LocalUnitProgress: Hashable, Sendable {
    public var unitKey: String
    /// Media: milliseconds; manga: the 0-based page.
    public var position: Int64
    /// Milliseconds on this device's clock.
    public var updatedAt: Millis
    /// The chapter is read or the episode watched.
    public var finished: Bool

    public init(unitKey: String, position: Int64, updatedAt: Millis, finished: Bool = false) {
        self.unitKey = unitKey
        self.position = position
        self.updatedAt = updatedAt
        self.finished = finished
    }
}

public extension AppDatabase {
    /// This device's progress rows for the title with `itemKey` (`manga:<source>:<url>` or `media:<source>:<url>`);
    /// empty when the title is not here.
    func localProgress(itemKey: String) async throws -> [LocalUnitProgress] {
        guard let item = CloudKeys.parseItem(itemKey) else { return [] }
        return try await writer.read { db in
            let reader = CloudLocalReader(db: db)
            if item.manga {
                guard let id = try reader.mangaID(source: item.source, url: item.url) else { return [] }
                return try reader.chapterProgress(mangaID: id).map {
                    LocalUnitProgress(
                        unitKey: $0.unitKey,
                        position: $0.data["last_page"]?.int64 ?? 0,
                        updatedAt: $0.updatedAt,
                        finished: $0.data["read"]?.bool ?? false
                    )
                }
            }
            guard let id = try reader.mediaID(source: item.source, url: item.url) else { return [] }
            return try reader.episodeProgress(mediaID: id).map {
                LocalUnitProgress(
                    unitKey: $0.unitKey,
                    position: $0.positionMs,
                    updatedAt: $0.updatedAt,
                    finished: $0.data["watched"]?.bool ?? false
                )
            }
        }
    }
}
