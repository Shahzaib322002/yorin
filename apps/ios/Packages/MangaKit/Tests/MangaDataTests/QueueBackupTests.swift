import Foundation
import Testing
@testable import MangaData

/// The Binge queue in a backup (7704, `BackupQueueEntry`).
struct QueueBackupTests {
    private let queue = [
        BackupQueueEntry(source: 1001, url: "/series/alpha", dailyCount: 4),
        BackupQueueEntry(source: 1001, url: "/series/beta", dailyCount: 0),
        BackupQueueEntry(source: -5, url: "/series/gamma", dailyCount: 20),
    ]

    @Test func roundTripsInOrderAndStreamsTheSameBytes() async throws {
        var backup = Backup()
        backup.queue = queue
        let decoded = try Backup.decode(backup.encoded())
        #expect(decoded.queue == queue)

        let database = try AppDatabase.inMemory()
        let options = MediaBackupOptions(queue: queue)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("queue-\(UUID()).tachibk")
        defer { try? FileManager.default.removeItem(at: file) }
        try await database.writeBackup(to: file, media: options)
        let streamed = try Gzip.decompress(Data(contentsOf: file))
        let whole = try await database.createBackup(media: options).protobuf()
        #expect(streamed == whole)
        #expect(try Backup.decode(Data(contentsOf: file)).queue == queue)
    }

    @Test func emptyQueueWritesNothing() throws {
        #expect(try Backup.decode(Backup().encoded()).queue.isEmpty)
    }

    @Test func restoreHandsTheQueueToTheApp() async throws {
        var backup = Backup()
        backup.queue = queue
        let result = try await AppDatabase.inMemory().restore(backup)
        #expect(result.queue == queue)
    }

    @Test func mergeIsAUnionAndCountsOnlyFillGaps() {
        let local = [
            BackupQueueEntry(source: 1, url: "/b", dailyCount: 2),
            BackupQueueEntry(source: 1, url: "/a", dailyCount: 0),
        ]
        let incoming = [
            BackupQueueEntry(source: 1, url: "/a", dailyCount: 5),
            BackupQueueEntry(source: 1, url: "/b", dailyCount: 9),
            BackupQueueEntry(source: 2, url: "/c", dailyCount: 3),
        ]
        let merged = BackupQueueEntry.merged(local: local, backup: incoming)
        #expect(merged.map(\.url) == ["/b", "/a", "/c"])
        #expect(merged.map(\.dailyCount) == [2, 5, 3])
    }
}
