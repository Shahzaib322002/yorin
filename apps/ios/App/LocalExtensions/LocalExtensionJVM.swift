import Darwin
import Foundation
import os
import SourceRuntime

/// The extension host in the app's own Java VM (docs/ios-on-device-extensions.md, YorinJVM.m). The VM's code must be
/// linked into the app (only Yorin Dev does so far: tools/ios-dev-device.sh); its files come from the signed download
/// (`LocalRuntimeDownload`) or, in Yorin Dev, from the bundle (`lib/`, the java.home, and `extension-host/`, the
/// host's jars). A build without the VM finds no `yorin_jvm_start` and reports the runtime as not in this build.
///
/// TODO(ios-on-device-extensions): link the VM into the plain and Nightly builds (their CI needs the runtime's
/// static libraries), so they can use the download too.
final class LocalExtensionJVM: LocalExtensionHost, @unchecked Sendable {
    static let shared = LocalExtensionJVM()

    private typealias StartFunction = @convention(c) (
        UnsafePointer<CChar>?, UnsafePointer<CChar>?, UnsafePointer<CChar>?, UnsafePointer<CChar>?,
        UnsafePointer<CChar>?, Int64
    ) -> UnsafeMutablePointer<CChar>?
    private typealias CallFunction = @convention(c) (UnsafePointer<CChar>?, UnsafePointer<CChar>?)
        -> UnsafeMutablePointer<CChar>?
    private typealias TimeFunction = @convention(c) () -> Double

    private let startFunction: StartFunction?
    private let callFunction: CallFunction?
    private let createTime: TimeFunction?
    private let hostTime: TimeFunction?
    private let lock = NSLock()
    /// Calls block a thread each (the VM runs them on threads of its own): a few at a time.
    private let queue: OperationQueue = {
        let queue = OperationQueue()
        queue.name = "Local extensions"
        queue.maxConcurrentOperationCount = 4
        queue.qualityOfService = .userInitiated
        return queue
    }()
    private var started: Result<Void, LocalExtensionError>?
    private static let logger = Logger(subsystem: "Tachiyomi", category: "local-extensions")

    /// What starting took: the VM, then the host; nil before the start.
    struct StartTimes: Sendable, Equatable {
        var vmMilliseconds: Double
        var hostMilliseconds: Double
    }

    private init() {
        func symbol<T>(_ name: String, as _: T.Type) -> T? {
            dlsym(UnsafeMutableRawPointer(bitPattern: -2), name).map { unsafeBitCast($0, to: T.self) }
        }
        startFunction = symbol("yorin_jvm_start", as: StartFunction.self)
        callFunction = symbol("yorin_jvm_call", as: CallFunction.self)
        createTime = symbol("yorin_jvm_create_ms", as: TimeFunction.self)
        hostTime = symbol("yorin_jvm_host_ms", as: TimeFunction.self)
    }

    /// Where the runtime's files are: java.home and the folder of the host's jars.
    struct Files: Sendable, Equatable {
        var home: URL
        var jars: URL
        /// Bundled with the app (java.home is then the VM's default, `<executable dir>/lib`).
        var bundled: Bool

        var isComplete: Bool {
            FileManager.default.fileExists(atPath: home.appendingPathComponent("lib/modules").path)
                && !LocalExtensionJVM.jars(in: jars).isEmpty
        }

        var bytes: Int64 {
            LocalExtensionJVM.size(of: home) + LocalExtensionJVM.size(of: jars)
        }
    }

    /// The runtime bundled in Yorin Dev, when there is one.
    static let bundledFiles: Files? = {
        let files = Files(
            home: Bundle.main.bundleURL.appendingPathComponent("lib"),
            jars: Bundle.main.bundleURL.appendingPathComponent("extension-host"),
            bundled: true
        )
        return files.isComplete ? files : nil
    }()

    /// True when this build has the VM's code.
    var hasVM: Bool {
        startFunction != nil && callFunction != nil
    }

    /// The files the next start uses (set by the hub: the download, else the bundled ones).
    private var files: Files?

    func use(_ files: Files?) {
        lock.withLock { self.files = files }
    }

    var isStarted: Bool {
        lock.withLock { if case .success = started { true } else { false } }
    }

    var startTimes: StartTimes? {
        guard isStarted, let createTime, let hostTime else { return nil }
        return StartTimes(vmMilliseconds: createTime(), hostMilliseconds: hostTime())
    }

    /// Where the host keeps APKs, converted jars and preferences.
    static var dataDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("LocalExtensions", isDirectory: true)
    }

    /// Starts the VM and the host once (blocking; off the main thread). A failed start is remembered: the VM can't
    /// be created twice in one process.
    func start() throws {
        try lock.withLock {
            if let started { return try started.get() }
            guard let startFunction else {
                let error = LocalExtensionError(code: "unavailable", message: "This build doesn't include the extension runtime.")
                started = .failure(error)
                throw error
            }
            // Not remembered: the runtime can still be downloaded.
            guard let files, files.isComplete else {
                throw LocalExtensionError(code: "noRuntime", message: "The extension runtime isn't on this iPhone yet.")
            }
            try? FileManager.default.createDirectory(at: Self.dataDirectory, withIntermediateDirectories: true)
            let classPath = Self.jars(in: files.jars).map(\.path).joined(separator: ":")
            let home = files.bundled ? "" : files.home.path
            let agent = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) "
                + "Version/18.0 Mobile/15E148 Safari/604.1"
            let failure = startFunction(
                home, classPath, Self.dataDirectory.path, NSTemporaryDirectory(), agent,
                Self.heapMegabytes(physicalMemory: ProcessInfo.processInfo.physicalMemory)
            )
            if let failure {
                let message = String(cString: failure)
                free(failure)
                Self.logger.error("The extension runtime didn't start: \(message, privacy: .public)")
                let error = LocalExtensionError(code: "startFailed", message: message)
                started = .failure(error)
                throw error
            }
            started = .success(())
            Self.logger.info("Extension runtime started: VM \(self.createTime?() ?? -1) ms, host \(self.hostTime?() ?? -1) ms")
        }
    }

    func call(_ method: String, json: Data) async throws -> Data {
        let args = String(decoding: json, as: UTF8.self)
        return try await withCheckedThrowingContinuation { continuation in
            queue.addOperation {
                do {
                    try self.start()
                    guard let callFunction = self.callFunction, let answer = callFunction(method, args) else {
                        throw LocalExtensionError(code: "failed", message: "The extension host gave no answer")
                    }
                    let data = Data(bytes: answer, count: strlen(answer))
                    free(answer)
                    continuation.resume(returning: try LocalExtensionAnswer.result(data))
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    fileprivate static func jars(in folder: URL) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "jar" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    fileprivate static func size(of directory: URL) -> Int64 {
        guard let walker = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: [.fileSizeKey])
        else { return 0 }
        var total: Int64 = 0
        for case let url as URL in walker {
            total += Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
        return total
    }
}

extension LocalExtensionJVM {
    /// The VM's heap: large extensions (and converting them the first time) need more than 256 MB, and iOS lets an app
    /// use about half the device's memory, so a 6 GB iPhone gets 768 MB and a 4 GB one 512 MB.
    nonisolated static func heapMegabytes(physicalMemory: UInt64) -> Int64 {
        // Reported memory is a little under the label (a 6 GB iPhone says about 5.6 GB).
        if physicalMemory >= 5_000_000_000 { return 768 }
        if physicalMemory >= 3_500_000_000 { return 512 }
        return 256
    }
}
