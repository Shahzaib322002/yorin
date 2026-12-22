import Foundation
import MangaCore
import Observation
import os
import SourceRuntime

/// The extension runtime as a one-time download (boards ios-ExtDownloading, ios-ExtFailed): the signed manifest is
/// checked against the key built into the app, the zip against the manifest, and only then is it unpacked into
/// Application Support (excluded from backups). Yorin Dev also has the runtime bundled, used when none is downloaded.
///
/// Where it comes from: the Info.plist's `YorinRuntimeManifestURL` and `YorinRuntimePublicKey` (base64 Ed25519),
/// set per build (tools/ios-runtime/package.sh makes both); debug builds can point it elsewhere (a file:// or a
/// local http address) in Settings › Sources › Manga.
@MainActor
@Observable
final class LocalRuntimeDownload {
    enum State: Equatable {
        case idle
        case checking
        case downloading(received: Int64, total: Int64)
        case verifying
        case failed(String)
    }

    /// A runtime unpacked on this iPhone.
    struct Installed: Codable, Equatable {
        var version: String
        var folder: String
        var bytes: Int64

        var directory: URL {
            LocalRuntimeDownload.root.appendingPathComponent(folder, isDirectory: true)
        }
    }

    private(set) var state: State = .idle
    private(set) var installed: Installed?
    /// The version just installed over an older one and not yet announced (RootView's alert).
    private(set) var pendingUpdateNotice: Int?
    /// The size the manifest announces, once read (for the switch's "about 20 MB").
    private(set) var announcedBytes: Int64?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var download: URLSessionDownloadTask?
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var startedAt = Date()
    private static let logger = Logger(subsystem: "Tachiyomi", category: "local-extensions")
    static let overrideKey = "manga.localExtensions.runtimeURL"
    static let announcedKey = "manga.localExtensions.announcedRuntimeVersion"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        installed = Self.readInstalled()
    }

    nonisolated static var root: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ExtensionRuntime", isDirectory: true)
    }

    private nonisolated static var marker: URL {
        root.appendingPathComponent("installed.json")
    }

    nonisolated static var target: String {
        #if targetEnvironment(simulator)
            "simulator"
        #else
            "device"
        #endif
    }

    var manifestURL: URL? {
        let override = defaults.string(forKey: Self.overrideKey)?.trimmingCharacters(in: .whitespaces) ?? ""
        let configured = Bundle.main.object(forInfoDictionaryKey: "YorinRuntimeManifestURL") as? String ?? ""
        let text = override.isEmpty ? configured : override
        return text.isEmpty ? nil : URL(string: text)
    }

    var publicKey: Data? {
        (Bundle.main.object(forInfoDictionaryKey: "YorinRuntimePublicKey") as? String)
            .flatMap { Data(base64Encoded: $0.trimmingCharacters(in: .whitespaces)) }
            .flatMap { $0.count == 32 ? $0 : nil }
    }

    /// This build knows where to download a runtime from and which key signs it.
    var isConfigured: Bool {
        manifestURL != nil && publicKey != nil
    }

    var isBusy: Bool {
        switch state {
        case .checking, .downloading, .verifying: true
        case .idle, .failed: false
        }
    }

    /// Seconds left at the current pace, once there is one.
    var secondsLeft: Int? {
        guard case let .downloading(received, total) = state, received > 0, total > received else { return nil }
        let elapsed = Date().timeIntervalSince(startedAt)
        guard elapsed > 1 else { return nil }
        return Int((Double(total - received) / (Double(received) / elapsed)).rounded(.up))
    }

    /// Reads the manifest only, for its size.
    func announce() async {
        guard announcedBytes == nil, let url = manifestURL, let key = publicKey else { return }
        if let (manifest, _) = try? await fetchManifest(url, key: key),
           let archive = try? manifest.archive(for: Self.target) {
            announcedBytes = archive.size
        }
    }

    /// Downloads, checks and unpacks the runtime; `done` runs after it is in place.
    func start(done: @escaping @MainActor () async -> Void) {
        guard !isBusy else { return }
        guard let url = manifestURL, let key = publicKey else {
            state = .failed("This build has no runtime download set up.")
            return
        }
        state = .checking
        task = Task {
            do {
                try await run(manifestURL: url, key: key)
                state = .idle
                await done()
            } catch is CancellationError {
                state = .idle
            } catch let error as URLError where error.code == .cancelled {
                state = .idle
            } catch {
                Self.logger.error("Runtime download failed: \(error.localizedDescription, privacy: .public)")
                state = .failed(error.localizedDescription)
            }
        }
    }

    /// The alert was answered: this version is announced for good.
    func acknowledgeUpdateNotice() {
        if let version = pendingUpdateNotice {
            defaults.set(version, forKey: Self.announcedKey)
        }
        pendingUpdateNotice = nil
    }

    /// A runtime is on this iPhone but older than `minimumVersion` (it downloads again by itself).
    var isOutdated: Bool {
        installed == nil && (Self.readMarker().flatMap { Int($0.version) } ?? Int.max) < Self.minimumVersion
    }

    func cancel() {
        download?.cancel()
        task?.cancel()
        state = .idle
    }

    /// Deletes the downloaded runtime (a running VM keeps what it already opened until Yorin quits).
    func remove() {
        cancel()
        try? FileManager.default.removeItem(at: Self.root)
        installed = nil
    }

    private func run(manifestURL: URL, key: Data) async throws {
        let (manifest, _) = try await fetchManifest(manifestURL, key: key)
        let previous = Self.readMarker().flatMap { Int($0.version) }
        let archive = try manifest.archive(for: Self.target)
        announcedBytes = archive.size
        guard let archiveURL = LocalRuntimeManifest.url(of: archive, manifestURL: manifestURL) else {
            throw LocalRuntimeManifest.Failure.malformed
        }
        startedAt = Date()
        state = .downloading(received: 0, total: archive.size)
        let file = try await fetchArchive(archiveURL, total: archive.size)
        defer { try? FileManager.default.removeItem(at: file) }
        try Task.checkCancellation()
        state = .verifying
        let folder = "runtime-\(manifest.version)"
        let bytes = try await Task.detached(priority: .userInitiated) { () throws -> Int64 in
            try LocalRuntimeManifest.check(file, against: archive)
            let fm = FileManager.default
            let root = LocalRuntimeDownload.root
            try fm.createDirectory(at: root, withIntermediateDirectories: true)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            var excluded = root
            try? excluded.setResourceValues(values)
            let partial = root.appendingPathComponent(folder + ".partial", isDirectory: true)
            try? fm.removeItem(at: partial)
            try LocalRuntimeManifest.unpack(file, into: partial)
            let final = root.appendingPathComponent(folder, isDirectory: true)
            try? fm.removeItem(at: final)
            try fm.moveItem(at: partial, to: final)
            return LocalRuntimeDownload.size(of: final)
        }.value
        let record = Installed(version: manifest.version, folder: folder, bytes: bytes)
        try JSONEncoder().encode(record).write(to: Self.marker, options: .atomic)
        // Older versions go.
        for item in (try? FileManager.default.contentsOfDirectory(at: Self.root, includingPropertiesForKeys: nil)) ?? []
            where item.lastPathComponent.hasPrefix("runtime-") && item.lastPathComponent != folder {
            try? FileManager.default.removeItem(at: item)
        }
        installed = record
        if let new = Int(manifest.version) {
            let last = defaults.object(forKey: Self.announcedKey) as? Int
            if RuntimeUpdateNotice.shouldAnnounce(old: previous, new: new, lastAnnounced: last) {
                pendingUpdateNotice = new
            } else if last == nil || (last ?? 0) < new, previous == nil {
                defaults.set(new, forKey: Self.announcedKey)
            }
        }
        Self.logger.info("Runtime \(manifest.version, privacy: .public) installed: \(bytes) bytes")
    }

    private func fetchManifest(_ url: URL, key: Data) async throws -> (LocalRuntimeManifest, Data) {
        let data: Data
        if url.isFileURL {
            data = try Data(contentsOf: url)
        } else {
            let (body, response) = try await URLSession.shared.data(from: url)
            if let http = response as? HTTPURLResponse, !(200 ..< 300).contains(http.statusCode) {
                throw URLError(.badServerResponse)
            }
            data = body
        }
        return try (LocalRuntimeManifest.verified(envelope: data, publicKey: key), data)
    }

    private func fetchArchive(_ url: URL, total: Int64) async throws -> URL {
        let target = FileManager.default.temporaryDirectory.appendingPathComponent("runtime-\(UUID().uuidString).zip")
        if url.isFileURL {
            try FileManager.default.copyItem(at: url, to: target)
            state = .downloading(received: total, total: total)
            return target
        }
        let delegate = ArchiveDelegate(target: target) { [weak self] received, expected in
            Task { @MainActor in
                guard let self, case .downloading = self.state else { return }
                self.state = .downloading(received: received, total: expected > 0 ? expected : total)
            }
        }
        let session = URLSession(configuration: .default, delegate: delegate, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                delegate.continuation = continuation
                let task = session.downloadTask(with: url)
                download = task
                task.resume()
            }
        } onCancel: { [weak delegate] in
            delegate?.cancelTask()
        }
    }

    /// The oldest runtime this build runs: 2 has Yorin Server's CloudStream engine. An older one is downloaded again.
    nonisolated static let minimumVersion = 8

    private static func readMarker() -> Installed? {
        guard let data = try? Data(contentsOf: marker) else { return nil }
        return try? JSONDecoder().decode(Installed.self, from: data)
    }

    private static func readInstalled() -> Installed? {
        guard let record = readMarker(),
              FileManager.default.fileExists(atPath: record.directory.appendingPathComponent("home/lib/modules").path),
              (Int(record.version) ?? 0) >= minimumVersion
        else { return nil }
        return record
    }

    nonisolated static func size(of directory: URL) -> Int64 {
        guard let walker = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: [.fileSizeKey])
        else { return 0 }
        var total: Int64 = 0
        for case let url as URL in walker {
            total += Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
        return total
    }
}

/// Progress and the finished file of the archive's download task.
private final class ArchiveDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    let target: URL
    let progress: @Sendable (Int64, Int64) -> Void
    var continuation: CheckedContinuation<URL, Error>?
    private weak var task: URLSessionTask?
    private let lock = NSLock()

    init(target: URL, progress: @escaping @Sendable (Int64, Int64) -> Void) {
        self.target = target
        self.progress = progress
    }

    func cancelTask() {
        task?.cancel()
    }

    private func finish(_ result: Result<URL, Error>) {
        lock.withLock {
            continuation?.resume(with: result)
            continuation = nil
        }
    }

    func urlSession(
        _: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData _: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        task = downloadTask
        progress(totalBytesWritten, totalBytesExpectedToWrite)
    }

    func urlSession(_: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        if let http = downloadTask.response as? HTTPURLResponse, !(200 ..< 300).contains(http.statusCode) {
            finish(.failure(URLError(.badServerResponse)))
            return
        }
        do {
            try? FileManager.default.removeItem(at: target)
            try FileManager.default.moveItem(at: location, to: target)
            finish(.success(target))
        } catch {
            finish(.failure(error))
        }
    }

    func urlSession(_: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error {
            finish(.failure(error))
        }
    }
}
