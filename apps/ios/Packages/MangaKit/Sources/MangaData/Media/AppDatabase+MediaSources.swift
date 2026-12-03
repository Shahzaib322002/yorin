import Foundation
import GRDB

// MARK: - Stremio add-ons

public extension AppDatabase {
    func stremioAddons() async throws -> [StremioAddonRecord] {
        try await writer.read { db in
            try StremioAddonRecord
                .order(StremioAddonRecord.CodingKeys.position, StremioAddonRecord.CodingKeys.addedAt)
                .fetchAll(db)
        }
    }

    /// Adds or replaces an add-on by its transport URL.
    func saveStremioAddon(_ addon: StremioAddonRecord) async throws {
        try await writer.write { db in
            try addon.insert(db, onConflict: .replace)
        }
    }

    func removeStremioAddon(transportURL: String) async throws {
        try await writer.write { db in
            _ = try StremioAddonRecord.deleteOne(db, key: transportURL)
        }
    }
}

// MARK: - Media source repos

public extension AppDatabase {
    func mediaSourceRepos() async throws -> [MediaSourceRepoRecord] {
        try await writer.read { try MediaSourceRepoRecord.order(MediaSourceRepoRecord.CodingKeys.url).fetchAll($0) }
    }

    func saveMediaSourceRepo(_ repo: MediaSourceRepoRecord) async throws {
        try await writer.write { db in
            try repo.insert(db, onConflict: .replace)
        }
    }

    func removeMediaSourceRepo(url: String) async throws {
        try await writer.write { db in
            _ = try MediaSourceRepoRecord.deleteOne(db, key: url)
        }
    }
}

// MARK: - Catalog ↔ source mappings

public extension AppDatabase {
    /// Where a catalog entry lives on each source it was matched on.
    func mediaMappings(catalogProvider: String, catalogID: String) async throws -> [MediaMappingRecord] {
        try await writer.read { db in
            try MediaMappingRecord
                .filter(
                    MediaMappingRecord.CodingKeys.catalogProvider == catalogProvider
                        && MediaMappingRecord.CodingKeys.catalogID == catalogID
                )
                .order(MediaMappingRecord.CodingKeys.updatedAt.desc)
                .fetchAll(db)
        }
    }

    /// Saves a match. An automatic match never replaces one the user picked.
    func saveMediaMapping(_ mapping: MediaMappingRecord) async throws {
        try await writer.write { db in
            if !mapping.manual, let existing = try MediaMappingRecord
                .filter(
                    MediaMappingRecord.CodingKeys.catalogProvider == mapping.catalogProvider
                        && MediaMappingRecord.CodingKeys.catalogID == mapping.catalogID
                        && MediaMappingRecord.CodingKeys.sourceID == mapping.sourceID
                )
                .fetchOne(db), existing.manual {
                return
            }
            var record = mapping
            record.id = nil
            try record.insert(db)
        }
    }
}
