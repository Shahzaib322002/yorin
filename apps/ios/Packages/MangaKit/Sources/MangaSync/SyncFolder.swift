import Foundation

/// The shared folder: `<picked folder>/Shiori Sync/devices/<installID>.json`, one file per
/// device. Each device only ever writes its own file, so two devices never write the same file;
/// reads and writes go through `NSFileCoordinator` so a file provider (iCloud Drive) never hands
/// out a half-written file.
///
/// Files in iCloud Drive may not be on this device yet: they are asked for
/// (`startDownloadingUbiquitousItem`) and counted as pending, and the next sync reads them.
public struct SyncFolder: Sendable {
    public static let directoryName = "Shiori Sync"
    public static let fileExtension = "json"
    public static let mediaFileExtension = "json.gz"

    public let root: URL

    public init(root: URL) {
        self.root = root
    }

    public var devicesDirectory: URL {
        root.appendingPathComponent(Self.directoryName, isDirectory: true)
            .appendingPathComponent("devices", isDirectory: true)
    }

    /// Custom covers, as small JPEGs named by their content: `Shiori Sync/covers/<name>.jpg`.
    public var coversDirectory: URL {
        root.appendingPathComponent(Self.directoryName, isDirectory: true)
            .appendingPathComponent("covers", isDirectory: true)
    }

    /// Media sync files, one per device: `Shiori Sync/media/<installID>.json.gz`. Builds without
    /// media sync never look here.
    public var mediaDirectory: URL {
        root.appendingPathComponent(Self.directoryName, isDirectory: true)
            .appendingPathComponent("media", isDirectory: true)
    }

    public func mediaFileURL(installID: String) -> URL {
        mediaDirectory.appendingPathComponent("\(installID).\(Self.mediaFileExtension)")
    }

    public func writeMedia(_ data: Data, installID: String) throws {
        try FileManager.default.createDirectory(at: mediaDirectory, withIntermediateDirectories: true)
        try coordinatedWrite(data, to: mediaFileURL(installID: installID))
    }

    /// Novel sync files, one per device: `Shiori Sync/novels/<installID>.json.gz`. Builds without Novels never
    /// look here.
    public var novelsDirectory: URL {
        root.appendingPathComponent(Self.directoryName, isDirectory: true)
            .appendingPathComponent("novels", isDirectory: true)
    }

    public func novelsFileURL(installID: String) -> URL {
        novelsDirectory.appendingPathComponent("\(installID).\(Self.mediaFileExtension)")
    }

    public func writeNovels(_ data: Data, installID: String) throws {
        try FileManager.default.createDirectory(at: novelsDirectory, withIntermediateDirectories: true)
        try coordinatedWrite(data, to: novelsFileURL(installID: installID))
    }

    public func coverURL(name: String) -> URL {
        coversDirectory.appendingPathComponent("\(name).jpg")
    }

    public func fileURL(installID: String) -> URL {
        devicesDirectory.appendingPathComponent("\(installID).\(Self.fileExtension)")
    }

    public struct Listing: Sendable {
        /// Files on this device, ready to read.
        public var ready: [URL] = []
        /// Files still downloading from iCloud.
        public var pending: [String] = []
    }

    /// The device files, starting downloads for any not on this device yet.
    public func list() throws -> Listing {
        try list(in: devicesDirectory, fileExtension: Self.fileExtension)
    }

    /// The media files (`media/<installID>.json.gz`), starting downloads as `list()` does.
    public func listMedia() throws -> Listing {
        try list(in: mediaDirectory, fileExtension: Self.mediaFileExtension)
    }

    /// The novel files (`novels/<installID>.json.gz`), starting downloads as `list()` does.
    public func listNovels() throws -> Listing {
        try list(in: novelsDirectory, fileExtension: Self.mediaFileExtension)
    }

    private func list(in directory: URL, fileExtension: String) throws -> Listing {
        let fileManager = FileManager.default
        var listing = Listing()
        guard fileManager.fileExists(atPath: directory.path) else { return listing }
        let keys: [URLResourceKey] = [.isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey]
        let names = try fileManager.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: keys,
            options: []
        )
        for url in names {
            let name = url.lastPathComponent
            // A file iCloud has not downloaded yet: ".<name>.icloud".
            if let placeholder = Self.placeholderTarget(name, fileExtension: fileExtension) {
                let target = directory.appendingPathComponent(placeholder)
                if !listing.ready.contains(target) {
                    try? fileManager.startDownloadingUbiquitousItem(at: target)
                    listing.pending.append(placeholder)
                }
                continue
            }
            guard name.hasSuffix(".\(fileExtension)"), !name.hasPrefix(".") else { continue }
            let values = try? url.resourceValues(forKeys: Set(keys))
            if values?.isUbiquitousItem == true, let status = values?.ubiquitousItemDownloadingStatus,
               status != .current {
                try? fileManager.startDownloadingUbiquitousItem(at: url)
                if status == .notDownloaded {
                    listing.pending.append(name)
                    continue
                }
                // An older version is on the device: read it now, the new one next time.
            }
            listing.ready.append(url)
        }
        listing.pending.removeAll { pending in listing.ready.contains { $0.lastPathComponent == pending } }
        listing.ready.sort { $0.lastPathComponent < $1.lastPathComponent }
        return listing
    }

    /// The real file name behind an iCloud placeholder (".name.json.icloud"), if it is one.
    static func placeholderTarget(_ name: String, fileExtension: String = SyncFolder.fileExtension) -> String? {
        guard name.hasPrefix("."), name.hasSuffix(".icloud") else { return nil }
        let target = String(name.dropFirst().dropLast(".icloud".count))
        return target.hasSuffix(".\(fileExtension)") ? target : nil
    }

    public func read(_ url: URL) throws -> Data {
        var coordinationError: NSError?
        var result: Result<Data, Error> = .failure(CocoaError(.fileReadUnknown))
        NSFileCoordinator().coordinate(readingItemAt: url, options: [.withoutChanges], error: &coordinationError) {
            result = Result { [url = $0] in try Data(contentsOf: url) }
        }
        if let coordinationError {
            throw coordinationError
        }
        return try result.get()
    }

    public func write(_ data: Data, installID: String) throws {
        try FileManager.default.createDirectory(at: devicesDirectory, withIntermediateDirectories: true)
        try coordinatedWrite(data, to: fileURL(installID: installID))
    }

    /// Whether a cover is in the folder, downloaded or not.
    public func hasCover(name: String) -> Bool {
        let placeholder = coversDirectory.appendingPathComponent(".\(name).jpg.icloud")
        return FileManager.default.fileExists(atPath: coverURL(name: name).path)
            || FileManager.default.fileExists(atPath: placeholder.path)
    }

    /// Writes a cover unless one by that name is there already (names are content hashes).
    public func writeCover(_ data: Data, name: String) throws {
        guard !hasCover(name: name) else { return }
        try FileManager.default.createDirectory(at: coversDirectory, withIntermediateDirectories: true)
        try coordinatedWrite(data, to: coverURL(name: name))
    }

    /// A cover's bytes, or nil while it is missing or still downloading from iCloud (asked for,
    /// so a later sync finds it).
    public func readCover(name: String) -> Data? {
        let url = coverURL(name: name)
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: url.path) else {
            try? fileManager.startDownloadingUbiquitousItem(at: url)
            return nil
        }
        let values = try? url.resourceValues(forKeys: [.isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey])
        if values?.isUbiquitousItem == true, values?.ubiquitousItemDownloadingStatus == .notDownloaded {
            try? fileManager.startDownloadingUbiquitousItem(at: url)
            return nil
        }
        return try? read(url)
    }

    private func coordinatedWrite(_ data: Data, to url: URL) throws {
        var coordinationError: NSError?
        var result: Result<Void, Error> = .success(())
        NSFileCoordinator().coordinate(writingItemAt: url, options: [.forReplacing], error: &coordinationError) {
            result = Result { [url = $0] in try data.write(to: url, options: .atomic) }
        }
        if let coordinationError {
            throw coordinationError
        }
        try result.get()
    }

    /// Removes a device's file ("Forget device"). What it synced stays on the others.
    public func remove(installID: String) throws {
        let url = fileURL(installID: installID)
        var coordinationError: NSError?
        var result: Result<Void, Error> = .success(())
        NSFileCoordinator().coordinate(writingItemAt: url, options: [.forDeleting], error: &coordinationError) {
            result = Result { [url = $0] in try FileManager.default.removeItem(at: url) }
        }
        if let coordinationError {
            throw coordinationError
        }
        try result.get()
    }
}
