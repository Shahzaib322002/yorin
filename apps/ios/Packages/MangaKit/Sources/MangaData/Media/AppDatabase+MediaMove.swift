import Foundation
import GRDB

/// "Watching from" (`docs/anilist-search.md`): an anime moves to another source and keeps its progress per episode
/// number, its tracks, history, categories and library state.
public enum MediaEpisodeRemap {
    public struct Plan: Equatable, Sendable {
        /// Stored rows that take a new episode's address and details, keeping their progress.
        public var updates: [MediaEpisodeRecord]
        public var inserts: [MediaEpisodeRecord]
        /// Rows the new source doesn't have.
        public var deletes: [Int64]
    }

    /// Each new episode takes over the stored row with its number; when the numbers hardly overlap (a source that
    /// counts on from the previous season) they pair up in watching order instead.
    public static func plan(stored: [MediaEpisodeRecord], incoming rawIncoming: [MediaEpisodeRecord]) -> Plan {
        // A source may list one link twice (sub and dub, or the same link per season): the first one stays, as
        // `syncEpisodes` keeps it. Two rows with one url would break the (media, url) key.
        var seenURLs = Set<String>()
        let incoming = rawIncoming.filter { seenURLs.insert($0.url).inserted }
        let order: (MediaEpisodeRecord, MediaEpisodeRecord) -> Bool = {
            ($0.seasonNumber, $0.episodeNumber) < ($1.seasonNumber, $1.episodeNumber)
        }
        let numbers = Set(stored.map(\.episodeNumber))
        let overlap = incoming.filter { numbers.contains($0.episodeNumber) }.count
        let byOrder = overlap * 2 < min(stored.count, incoming.count)
        var pairs: [(MediaEpisodeRecord, MediaEpisodeRecord?)]
        if byOrder {
            let mine = stored.sorted(by: order)
            pairs = incoming.sorted(by: order).enumerated().map { index, episode in
                (episode, index < mine.count ? mine[index] : nil)
            }
        } else {
            var best: [Double: MediaEpisodeRecord] = [:]
            for row in stored {
                if let current = best[row.episodeNumber],
                   (current.seen ? 1 : 0, current.positionMs) >= (row.seen ? 1 : 0, row.positionMs) {
                    continue
                }
                best[row.episodeNumber] = row
            }
            pairs = incoming.map { ($0, best[$0.episodeNumber]) }
        }
        var used: Set<Int64> = []
        var updates: [MediaEpisodeRecord] = []
        var inserts: [MediaEpisodeRecord] = []
        for (order, (episode, own)) in pairs.enumerated() {
            if var own, let id = own.id, used.insert(id).inserted {
                own.url = episode.url
                own.name = episode.name
                own.episodeNumber = episode.episodeNumber
                own.seasonNumber = episode.seasonNumber
                own.sourceOrder = order
                own.filler = episode.filler
                own.previewURL = episode.previewURL ?? own.previewURL
                updates.append(own)
            } else {
                var fresh = episode
                fresh.id = nil
                fresh.sourceOrder = order
                inserts.append(fresh)
            }
        }
        let deletes = stored.compactMap(\.id).filter { !used.contains($0) }
        return Plan(updates: updates, inserts: inserts, deletes: deletes)
    }
}

public extension AppDatabase {
    /// Moves the entry to `url` on `sourceID` with that source's `episodes` (`MediaEpisodeRemap`). An entry already
    /// stored there (a browsed one) hands over its progress by number and makes way.
    @discardableResult
    func moveMedia(
        mediaID: Int64,
        toSource sourceID: Int64,
        url: String,
        episodes incoming: [MediaEpisodeRecord]
    ) async throws -> MediaRecord? {
        try await moveMedia(mediaID: mediaID, toSource: sourceID, url: url, episodes: incoming, beforeCommit: nil)
    }

    /// One transaction: when anything throws (or `beforeCommit` does) the entry stays on its old source with its
    /// old rows.
    @discardableResult
    internal func moveMedia(
        mediaID: Int64,
        toSource sourceID: Int64,
        url: String,
        episodes incoming: [MediaEpisodeRecord],
        beforeCommit: (@Sendable (Database) throws -> Void)?
    ) async throws -> MediaRecord? {
        try await writer.write { db in
            guard var media = try MediaRecord.fetchOne(db, key: mediaID) else { return nil }
            let byNumber = { (rows: [MediaEpisodeRecord]) in
                Dictionary(rows.map { ($0.episodeNumber, $0) }, uniquingKeysWith: { first, _ in first })
            }
            if let other = try Self.media(sourceID: sourceID, url: url, db: db), let otherID = other.id,
               otherID != mediaID {
                let theirs = try MediaEpisodeRecord.filter(MediaEpisodeRecord.CodingKeys.mediaID == otherID)
                    .fetchAll(db)
                let mine = try byNumber(MediaEpisodeRecord.filter(MediaEpisodeRecord.CodingKeys.mediaID == mediaID)
                    .fetchAll(db))
                for episode in theirs where episode.seen || episode.positionMs > 0 {
                    guard var own = mine[episode.episodeNumber], !own.seen,
                          episode.seen || episode.positionMs > own.positionMs else { continue }
                    own.seen = episode.seen
                    own.positionMs = episode.positionMs
                    own.durationMs = episode.durationMs
                    try own.update(db)
                }
                _ = try MediaRecord.deleteOne(db, key: otherID)
            }
            media.sourceID = sourceID
            media.url = url
            try media.update(db)
            let stored = try MediaEpisodeRecord.filter(MediaEpisodeRecord.CodingKeys.mediaID == mediaID).fetchAll(db)
            let plan = MediaEpisodeRemap.plan(stored: stored, incoming: incoming)
            for id in plan.deletes {
                _ = try MediaEpisodeRecord.deleteOne(db, key: id)
            }
            // Rows take each other's addresses (a source whose urls overlap the stored ones): park them first, so
            // the (media, url) key is never held twice while the updates run.
            for row in plan.updates {
                guard let id = row.id else { continue }
                try db.execute(
                    sql: "UPDATE media_episode SET url = ? WHERE _id = ?",
                    arguments: ["\u{1}move:\(id)", id]
                )
            }
            for row in plan.updates {
                try row.update(db)
            }
            for var row in plan.inserts {
                row.mediaID = mediaID
                row.dateFetch = 0
                try row.insert(db)
            }
            try beforeCommit?(db)
            return media
        }
    }
}
