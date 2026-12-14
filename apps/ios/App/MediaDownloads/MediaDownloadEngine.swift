import Foundation
import MediaCore
import Network
import Observation
import os

/// The files of downloads, fetched by background `URLSession`s that keep going while the app is suspended (and
/// relaunch it when they finish). Each file is one download task whose description is `<item id>\n<path>`, so the
/// work survives a relaunch with nothing else remembered. Every request carries the stream's headers (Referer,
/// Origin, User-Agent, cookies): the segments of an HLS stream are fetched one by one, exactly as the loopback proxy
/// fetches them for playback. `file:` sources (the debug fixtures) are copied in-process.
///
/// Delegate callbacks run on the engine's serial operation queue; finished files are moved there (the system
/// deletes the temporary file when the callback returns) and the center hears about them on the main actor.
final class MediaDownloadEngine: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    /// What the engine reports, on the main actor.
    enum Event: Sendable {
        case finished(item: String, path: String, bytes: Int64)
        case failed(item: String, path: String, message: String, attempts: Int)
        case progress(item: String, path: String, written: Int64, expected: Int64)
    }

    static let identifierBase = (Bundle.main.bundleIdentifier ?? "app.yorin.ios") + ".media-downloads"
    private static let logger = Logger(subsystem: "Tachiyomi", category: "media-downloads")

    let root: URL
    var onEvent: (@MainActor (Event) -> Void)?
    /// Kept by the app delegate until the session's queued events are delivered.
    private var backgroundCompletion: [String: CompletionBox] = [:]

    /// UIKit's completion handler, carried to the main actor.
    struct CompletionBox: @unchecked Sendable {
        let run: () -> Void
    }

    private let operations: OperationQueue
    private var wifiSession: URLSession!
    private var anySession: URLSession!
    /// Failed attempts per file (`<item>\n<path>`), for the three retries.
    private var attempts: [String: Int] = [:]
    private let lock = NSLock()

    init(root: URL) {
        self.root = root
        operations = OperationQueue()
        operations.maxConcurrentOperationCount = 1
        operations.name = "media-downloads"
        super.init()
        wifiSession = makeSession(wifiOnly: true)
        anySession = makeSession(wifiOnly: false)
    }

    private func makeSession(wifiOnly: Bool) -> URLSession {
        let identifier = Self.identifierBase + (wifiOnly ? ".wifi" : ".any")
        let configuration = URLSessionConfiguration.background(withIdentifier: identifier)
        configuration.sessionSendsLaunchEvents = true
        configuration.isDiscretionary = false
        configuration.allowsCellularAccess = !wifiOnly
        configuration.allowsExpensiveNetworkAccess = !wifiOnly
        // Up to 20 downloads run at once; the per-host cap must not quietly re-impose a lower limit when a
        // batch's links share one CDN host. (Some hosts throttle parallel connections themselves; their
        // failures retry and fail over as before.)
        configuration.httpMaximumConnectionsPerHost = 20
        configuration.httpCookieStorage = .shared
        configuration.timeoutIntervalForRequest = 60
        return URLSession(configuration: configuration, delegate: self, delegateQueue: operations)
    }

    static func ownsSession(_ identifier: String) -> Bool {
        identifier.hasPrefix(identifierBase)
    }

    func folder(for item: String) -> URL {
        root.appendingPathComponent(item, isDirectory: true)
    }

    // MARK: Work

    /// Starts every file of `item` not yet on disk. A paused single file resumes from its resume data.
    func start(_ item: MediaDownloadItem, wifiOnly: Bool) {
        let session = wifiOnly ? wifiSession! : anySession!
        let folder = folder(for: item.id)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var request: [DownloadResource] = []
        for resource in item.resources where !item.done.contains(resource.path) {
            request.append(resource)
        }
        lock.withLock {
            for resource in request {
                attempts[key(item.id, resource.path)] = 0
            }
        }
        session.getAllTasks { [self] tasks in
            let running = Set(tasks.compactMap { task -> String? in
                guard task.state == .running || task.state == .suspended else { return nil }
                return task.taskDescription
            })
            for resource in request where !running.contains(key(item.id, resource.path)) {
                guard let url = URL(string: resource.url) else {
                    report(.failed(item: item.id, path: resource.path, message: "Bad address", attempts: 99))
                    continue
                }
                if url.isFileURL {
                    copyLocal(url, item: item.id, path: resource.path)
                    continue
                }
                let resume = resumeDataURL(item: item.id, path: resource.path)
                let task: URLSessionDownloadTask
                if let data = try? Data(contentsOf: resume) {
                    try? FileManager.default.removeItem(at: resume)
                    task = session.downloadTask(withResumeData: data)
                } else {
                    task = session.downloadTask(with: Self.request(url, headers: item.headers))
                }
                task.taskDescription = key(item.id, resource.path)
                task.priority = resource.path.hasSuffix(".m3u8") ? URLSessionTask.highPriority : 0.5
                task.resume()
            }
        }
    }

    /// Stops `item`'s tasks; a single file keeps resume data so Resume continues where it was.
    func stop(_ itemID: String, keepResumeData: Bool = true) {
        for session in [wifiSession!, anySession!] {
            session.getAllTasks { [self] tasks in
                for task in tasks where task.taskDescription?.hasPrefix(itemID + "\n") == true {
                    if keepResumeData, let download = task as? URLSessionDownloadTask {
                        let path = String(task.taskDescription?.dropFirst(itemID.count + 1) ?? "")
                        let target = resumeDataURL(item: itemID, path: path)
                        download.cancel { data in
                            if let data {
                                try? FileManager.default.createDirectory(
                                    at: target.deletingLastPathComponent(),
                                    withIntermediateDirectories: true
                                )
                                try? data.write(to: target)
                            }
                        }
                    } else {
                        task.cancel()
                    }
                }
            }
        }
    }

    /// Cancels the item's tasks and deletes its folder.
    func remove(_ itemID: String) {
        stop(itemID, keepResumeData: false)
        try? FileManager.default.removeItem(at: folder(for: itemID))
    }

    /// The item ids with tasks still in the sessions (after a relaunch).
    func runningItems() async -> Set<String> {
        var ids: Set<String> = []
        for session in [wifiSession!, anySession!] {
            let tasks = await session.allTasks
            for task in tasks where task.state == .running {
                if let id = task.taskDescription?.split(separator: "\n").first {
                    ids.insert(String(id))
                }
            }
        }
        return ids
    }

    static func request(_ url: URL, headers: [String: String]) -> URLRequest {
        var request = URLRequest(url: url, timeoutInterval: 60)
        for (name, value) in headers {
            request.setValue(value, forHTTPHeaderField: name)
        }
        return request
    }

    private func key(_ item: String, _ path: String) -> String {
        "\(item)\n\(path)"
    }

    private func resumeDataURL(item: String, path: String) -> URL {
        folder(for: item).appendingPathComponent(".resume-" + path.replacingOccurrences(of: "/", with: "_"))
    }

    private func copyLocal(_ source: URL, item: String, path: String) {
        let target = folder(for: item).appendingPathComponent(path)
        do {
            try FileManager.default.createDirectory(
                at: target.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try? FileManager.default.removeItem(at: target)
            try FileManager.default.copyItem(at: source, to: target)
            let size = (try? target.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
            report(.finished(item: item, path: path, bytes: size))
        } catch {
            report(.failed(item: item, path: path, message: error.localizedDescription, attempts: 99))
        }
    }

    private func report(_ event: Event) {
        let handler = onEvent
        Task { @MainActor in handler?(event) }
    }

    private func split(_ task: URLSessionTask) -> (item: String, path: String)? {
        guard let description = task.taskDescription, let cut = description.firstIndex(of: "\n") else { return nil }
        return (String(description[..<cut]), String(description[description.index(after: cut)...]))
    }

    // MARK: URLSessionDownloadDelegate

    func urlSession(_: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let (item, path) = split(downloadTask) else { return }
        if let http = downloadTask.response as? HTTPURLResponse, !(200 ..< 300).contains(http.statusCode) {
            // Reported from didCompleteWithError's side: mark the status as the failure.
            lock.withLock { statusFailures[downloadTask.taskIdentifier] = http.statusCode }
            return
        }
        let target = folder(for: item).appendingPathComponent(path)
        do {
            try FileManager.default.createDirectory(
                at: target.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try? FileManager.default.removeItem(at: target)
            try FileManager.default.moveItem(at: location, to: target)
            let size = (try? target.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
            lock.withLock { finishedTasks.insert(downloadTask.taskIdentifier) }
            report(.finished(item: item, path: path, bytes: size))
        } catch {
            Self.logger.error("Move failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    private var statusFailures: [Int: Int] = [:]
    private var finishedTasks: Set<Int> = []

    func urlSession(
        _: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData _: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        guard let (item, path) = split(downloadTask) else { return }
        report(.progress(item: item, path: path, written: totalBytesWritten, expected: totalBytesExpectedToWrite))
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let (item, path) = split(task) else { return }
        let (finished, status) = lock.withLock {
            (finishedTasks.remove(task.taskIdentifier) != nil, statusFailures.removeValue(forKey: task.taskIdentifier))
        }
        if finished, error == nil {
            return
        }
        if let error = error as? URLError, error.code == .cancelled {
            return
        }
        let message = status.map { "The server answered \($0)" } ?? error?.localizedDescription ?? "Download failed"
        let count = lock.withLock { () -> Int in
            let next = (attempts[key(item, path)] ?? 0) + 1
            attempts[key(item, path)] = next
            return next
        }
        // Transient failures are retried three times before the item fails (Media3 does the same).
        if count <= 3, status.map({ $0 >= 500 || $0 == 429 }) ?? true, let request = task.originalRequest {
            let retry = session.downloadTask(with: request)
            retry.taskDescription = task.taskDescription
            retry.earliestBeginDate = Date().addingTimeInterval(Double(count) * 2)
            retry.resume()
            return
        }
        report(.failed(item: item, path: path, message: message, attempts: count))
    }

    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        guard let identifier = session.configuration.identifier else { return }
        // The center's work for the last events (queue.complete, saving, and the remux) is queued on the
        // main actor ahead of this hop, so by the time it runs the remux has started if there is one.
        // Holding the system's completion handler until the remux drains keeps iOS from suspending the
        // app mid-remux and leaving a half-finished item.
        Task { @MainActor [weak self] in
            guard let self else { return }
            if self.shouldDelayBackgroundCompletion?(identifier) == true {
                self.delayedCompletionIdentifiers.insert(identifier)
                return
            }
            self.runBackgroundCompletion(identifier: identifier)
        }
    }

    /// The system's completion handler, held until the session's events — and any remux they started — are
    /// done. Set by the download center; true while a remux is in flight.
    var shouldDelayBackgroundCompletion: (@MainActor (String) -> Bool)?
    /// Session identifiers whose completion handler is held (main actor only).
    private var delayedCompletionIdentifiers: Set<String> = []

    private func runBackgroundCompletion(identifier: String) {
        delayedCompletionIdentifiers.remove(identifier)
        let completion = lock.withLock { backgroundCompletion.removeValue(forKey: identifier) }
        completion?.run()
    }

    /// Every held completion is ready. Called on the main actor.
    func releaseAllDelayedBackgroundCompletions() {
        while let identifier = delayedCompletionIdentifiers.popFirst() {
            runBackgroundCompletion(identifier: identifier)
        }
    }

    /// From the app delegate: hold on to the completion handler until the session's events are in.
    func handleBackgroundEvents(identifier: String, completion: @escaping () -> Void) {
        lock.withLock { backgroundCompletion[identifier] = CompletionBox(run: completion) }
    }
}
