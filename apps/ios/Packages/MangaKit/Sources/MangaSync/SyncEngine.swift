import Foundation
import MangaData

/// Another device seen in the sync folder.
public struct SyncPeer: Codable, Hashable, Sendable, Identifiable {
    public var device: SyncDevice
    /// When it last wrote its file, in milliseconds.
    public var writtenAt: Millis
    public var libraryCount: Int

    public var id: String {
        device.installID
    }

    public init(device: SyncDevice, writtenAt: Millis, libraryCount: Int) {
        self.device = device
        self.writtenAt = writtenAt
        self.libraryCount = libraryCount
    }
}

public struct SyncRunResult: Sendable {
    public var report: SyncApplyReport
    public var peers: [SyncPeer]
    /// Device files still downloading from iCloud; they are read on a later sync.
    public var pending: [String]
    /// Files that could not be read, with why.
    public var problems: [String]
    /// Whether this device's file was rewritten (it is left alone when nothing changed).
    public var wroteFile: Bool
    /// Settings and covers taken from the other devices.
    public var extrasChanged = 0
    /// What the media (anime, TV, movies) files changed here.
    public var mediaReport = MediaSyncApplyReport()
    /// Whether this device's media file was rewritten.
    public var wroteMediaFile = false
    /// What the novel files changed here.
    public var novelReport = NovelSyncApplyReport()
    /// Whether this device's novels file was rewritten.
    public var wroteNovelsFile = false
}

/// Where a device keeps what syncs outside its database (settings, custom covers). The engine
/// merges every device's `SyncExtras` and hands the result over.
public protocol SyncExtrasStore: Sendable {
    /// This device's settings and covers, with when each last changed. Covers it publishes are
    /// written to the folder's covers directory first.
    func localExtras(folder: SyncFolder) async throws -> SyncExtras
    /// Takes in the merge of all devices. Returns how many things changed here and this device's
    /// state afterwards, to publish: a cover whose file has not arrived yet keeps the old one, so
    /// it is taken in on a later sync.
    func apply(_ merged: SyncExtras, folder: SyncFolder) async throws -> (changed: Int, extras: SyncExtras)
}

/// One sync: read every other device's file, merge them into the database, publish this
/// device's merged state. Safe to run any number of times on any number of devices: merging
/// is idempotent and each device writes only its own file.
public struct SyncEngine: Sendable {
    public let database: AppDatabase
    public let folder: SyncFolder
    public let device: SyncDevice
    /// An unchanged file is still rewritten after this long, so the others see the device is
    /// alive.
    public var heartbeat: TimeInterval = 6 * 3600
    /// Settings and covers; without one only the database syncs.
    public var extras: (any SyncExtrasStore)?
    /// Media (anime, TV, movies) through `media/<installID>.json.gz`, next to the manga files.
    public var syncsMedia = true
    /// Novels through `novels/<installID>.json.gz`.
    public var syncsNovels = true

    public init(
        database: AppDatabase,
        folder: SyncFolder,
        device: SyncDevice,
        extras: (any SyncExtrasStore)? = nil
    ) {
        self.database = database
        self.folder = folder
        self.device = device
        self.extras = extras
    }

    public func run(now: Date = Date()) async throws -> SyncRunResult {
        let gathered = try await Task.detached(priority: .utility) { [self] in try gather() }.value
        let outcome = try await database.applySync(
            gathered.remotes.map(\.snapshot),
            device: SyncPositionDevice(id: device.installID, name: device.name)
        )
        var published: SyncExtras?
        var extrasChanged = 0
        if let extras {
            let local = try await extras.localExtras(folder: folder)
            let merged = SyncExtras.merge([local] + gathered.remotes.compactMap(\.extras))
            (extrasChanged, published) = try await extras.apply(merged, folder: folder)
        }
        let file = SyncFile(
            device: device,
            writtenAt: Millis(now.timeIntervalSince1970 * 1000),
            snapshot: outcome.snapshot,
            extras: published
        )
        let wrote = try await Task.detached(priority: .utility) { [self] in
            try publish(file, previous: gathered.own, now: now)
        }.value
        let media = syncsMedia ? try await runMedia(now: now) : MediaRun()
        let novels = syncsNovels ? try await runNovels(now: now) : NovelRun()
        return SyncRunResult(
            report: outcome.report,
            peers: gathered.remotes.map { remote in
                SyncPeer(
                    device: remote.device,
                    writtenAt: remote.writtenAt,
                    libraryCount: remote.snapshot.manga.count { $0.library.value.favorite }
                )
            },
            pending: gathered.pending + media.pending + novels.pending,
            problems: gathered.problems + media.problems + novels.problems,
            wroteFile: wrote,
            extrasChanged: extrasChanged,
            mediaReport: media.report,
            wroteMediaFile: media.wrote,
            novelReport: novels.report,
            wroteNovelsFile: novels.wrote
        )
    }

    // MARK: Novels

    private struct NovelRun: Sendable {
        var report = NovelSyncApplyReport()
        var wrote = false
        var pending: [String] = []
        var problems: [String] = []
    }

    private struct NovelGathered: Sendable {
        var remotes: [NovelSyncFile] = []
        var own: NovelSyncFile?
        var pending: [String] = []
        var problems: [String] = []
    }

    /// The novels half of a sync: the same read, merge and publish, on the novels files.
    private func runNovels(now: Date) async throws -> NovelRun {
        let gathered = try await Task.detached(priority: .utility) { [self] in try gatherNovels() }.value
        let outcome = try await database.applyNovelSync(
            gathered.remotes.map(\.snapshot),
            device: SyncPositionDevice(id: device.installID, name: device.name)
        )
        let file = NovelSyncFile(
            device: device,
            writtenAt: Millis(now.timeIntervalSince1970 * 1000),
            snapshot: outcome.snapshot
        )
        let wrote = try await Task.detached(priority: .utility) { [self] in
            try publishNovels(file, previous: gathered.own, now: now)
        }.value
        return NovelRun(report: outcome.report, wrote: wrote, pending: gathered.pending, problems: gathered.problems)
    }

    private func gatherNovels() throws -> NovelGathered {
        let listing = try folder.listNovels()
        var gathered = NovelGathered(pending: listing.pending.map { "novels/\($0)" })
        let ownName = folder.novelsFileURL(installID: device.installID).lastPathComponent
        for url in listing.ready {
            let isOwn = url.lastPathComponent == ownName
            do {
                let file = try NovelSyncFile.decode(folder.read(url))
                if isOwn || file.device.installID == device.installID {
                    gathered.own = isOwn ? file : gathered.own
                } else {
                    gathered.remotes.append(file)
                }
            } catch {
                if !isOwn {
                    gathered.problems.append("novels/\(url.lastPathComponent): \(error.localizedDescription)")
                }
            }
        }
        return gathered
    }

    /// Writes this device's novels file unless it would say the same as the one there. A device that has
    /// never had a novel writes none.
    private func publishNovels(_ file: NovelSyncFile, previous: NovelSyncFile?, now: Date) throws -> Bool {
        if let previous {
            if previous.snapshot == file.snapshot, previous.device == file.device, previous.format == file.format,
               now.timeIntervalSince1970 * 1000 - Double(previous.writtenAt) < heartbeat * 1000 {
                return false
            }
        } else if file.snapshot.isEmpty {
            return false
        }
        try folder.writeNovels(file.encoded(), installID: device.installID)
        return true
    }

    // MARK: Media

    private struct MediaRun: Sendable {
        var report = MediaSyncApplyReport()
        var wrote = false
        var pending: [String] = []
        var problems: [String] = []
    }

    private struct MediaGathered: Sendable {
        var remotes: [MediaSyncFile] = []
        var own: MediaSyncFile?
        var pending: [String] = []
        var problems: [String] = []
    }

    /// The media half of a sync: the same read, merge and publish, on the media files.
    private func runMedia(now: Date) async throws -> MediaRun {
        let gathered = try await Task.detached(priority: .utility) { [self] in try gatherMedia() }.value
        let outcome = try await database.applyMediaSync(
            gathered.remotes.map(\.snapshot),
            device: SyncPositionDevice(id: device.installID, name: device.name)
        )
        let file = MediaSyncFile(
            device: device,
            writtenAt: Millis(now.timeIntervalSince1970 * 1000),
            snapshot: outcome.snapshot
        )
        let wrote = try await Task.detached(priority: .utility) { [self] in
            try publishMedia(file, previous: gathered.own, now: now)
        }.value
        return MediaRun(report: outcome.report, wrote: wrote, pending: gathered.pending, problems: gathered.problems)
    }

    private func gatherMedia() throws -> MediaGathered {
        let listing = try folder.listMedia()
        var gathered = MediaGathered(pending: listing.pending.map { "media/\($0)" })
        let ownName = folder.mediaFileURL(installID: device.installID).lastPathComponent
        for url in listing.ready {
            let isOwn = url.lastPathComponent == ownName
            do {
                let file = try MediaSyncFile.decode(folder.read(url))
                if isOwn || file.device.installID == device.installID {
                    gathered.own = isOwn ? file : gathered.own
                } else {
                    gathered.remotes.append(file)
                }
            } catch {
                if !isOwn {
                    gathered.problems.append("media/\(url.lastPathComponent): \(error.localizedDescription)")
                }
            }
        }
        return gathered
    }

    /// Writes this device's media file unless it would say the same as the one there. A device
    /// that has never watched anything writes none.
    private func publishMedia(_ file: MediaSyncFile, previous: MediaSyncFile?, now: Date) throws -> Bool {
        if let previous {
            if previous.snapshot == file.snapshot, previous.device == file.device, previous.format == file.format,
               now.timeIntervalSince1970 * 1000 - Double(previous.writtenAt) < heartbeat * 1000 {
                return false
            }
        } else if file.snapshot.isEmpty {
            return false
        }
        try folder.writeMedia(file.encoded(), installID: device.installID)
        return true
    }

    private struct Gathered: Sendable {
        var remotes: [SyncFile] = []
        var own: SyncFile?
        var pending: [String] = []
        var problems: [String] = []
    }

    private func gather() throws -> Gathered {
        let listing = try folder.list()
        var gathered = Gathered(pending: listing.pending)
        let ownName = folder.fileURL(installID: device.installID).lastPathComponent
        for url in listing.ready {
            let isOwn = url.lastPathComponent == ownName
            do {
                let file = try SyncFile.decode(folder.read(url))
                if isOwn || file.device.installID == device.installID {
                    gathered.own = isOwn ? file : gathered.own
                } else {
                    gathered.remotes.append(file)
                }
            } catch {
                // Our own file unreadable is not a problem: it is about to be rewritten.
                if !isOwn {
                    gathered.problems.append("\(url.lastPathComponent): \(error.localizedDescription)")
                }
            }
        }
        return gathered
    }

    /// Writes this device's file unless it would say the same as the one already there.
    private func publish(_ file: SyncFile, previous: SyncFile?, now: Date) throws -> Bool {
        if let previous, previous.snapshot == file.snapshot, previous.extras == file.extras,
           previous.device == file.device, previous.format == file.format,
           now.timeIntervalSince1970 * 1000 - Double(previous.writtenAt) < heartbeat * 1000 {
            return false
        }
        try folder.write(file.encoded(), installID: device.installID)
        return true
    }
}
