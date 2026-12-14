import Foundation
import MangaData
import Observation
import YorinAccount

/// Continue on, the sending side: this device's one now-playing row (`docs/continue-on.md`). The player and the
/// reader hand over a record when something worth sharing happens; this decides whether to send it (signed in,
/// setting on) and sends it without ever blocking them: one request at a time, the newest record wins, at most one
/// a second (the server allows 60 a minute), and a failed write is dropped silently (the next event retries).
@MainActor
@Observable
final class NowPlayingPublisher {
    static let defaultsKey = "continue_on_share"
    /// A reading position waits this long before it is sent, so paging through a chapter is one write.
    static let readingDebounce: Duration = .seconds(15)
    /// A playing video repeats its record this often, so other devices see it is still running.
    static let heartbeat: Duration = .seconds(60)
    static let minimumSpacing: Duration = .seconds(1)

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private weak var app: AppModel?
    @ObservationIgnored private var pending: NowPlayingRecord?
    @ObservationIgnored private var flushing = false
    @ObservationIgnored private var lastSent: ContinuousClock.Instant?
    @ObservationIgnored private var readingTask: Task<Void, Never>?
    @ObservationIgnored private var laterReading: NowPlayingRecord?
    /// Bumped by `clear`, so a write that was waiting for its turn does not undo it.
    @ObservationIgnored private var epoch = 0

    /// "Share what I'm playing with my devices": on by default, per device. Off deletes this device's row.
    var enabled: Bool {
        didSet {
            defaults.set(enabled, forKey: Self.defaultsKey)
            if enabled != oldValue, !enabled {
                clear()
            }
        }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        enabled = defaults.object(forKey: Self.defaultsKey) as? Bool ?? true
    }

    func attach(app: AppModel) {
        self.app = app
    }

    /// Signed in, beta not holding the account back, setting on.
    var isActive: Bool {
        guard enabled, let app else { return false }
        return app.account.isSignedIn && !app.account.isHeld
    }

    /// The device id and a "now" on the server's clock, for building records.
    var deviceID: String? {
        app.map { $0.account.deviceID($0) }
    }

    var serverNowMs: Int64 {
        Int64(Date().timeIntervalSince1970 * 1000) + (app?.account.clockOffset ?? 0)
    }

    // MARK: Sending

    /// Sends `record` as soon as the spacing allows.
    func publish(_ record: NowPlayingRecord) {
        guard isActive else { return }
        readingTask?.cancel()
        readingTask = nil
        pending = record
        flushIfIdle()
    }

    /// A reading position: the first change starts a 15 s wait, later ones replace what will be sent.
    func publishReadingLater(_ record: NowPlayingRecord) {
        guard isActive else { return }
        guard readingTask == nil else {
            laterReading = record
            return
        }
        laterReading = record
        readingTask = Task { [weak self] in
            try? await Task.sleep(for: Self.readingDebounce)
            guard !Task.isCancelled, let self else { return }
            readingTask = nil
            if let record = laterReading {
                laterReading = nil
                publish(record)
            }
        }
    }

    /// Deletes this device's row and drops whatever waits to be sent.
    func clear() {
        epoch += 1
        pending = nil
        laterReading = nil
        readingTask?.cancel()
        readingTask = nil
        guard let app, let api = app.account.api, app.account.session != nil else { return }
        let device = app.account.deviceID(app)
        Task { try? await api.nowPlayingClear(device: device) }
    }

    private func flushIfIdle() {
        guard !flushing else { return }
        flushing = true
        Task { [weak self] in await self?.flush() }
    }

    private func flush() async {
        defer { flushing = false }
        while pending != nil {
            let mine = epoch
            if let lastSent {
                let wait = Self.minimumSpacing - lastSent.duration(to: .now)
                if wait > .zero {
                    try? await Task.sleep(for: wait)
                }
            }
            // The newest record may have replaced it while waiting.
            guard mine == epoch, let next = pending, let app, let api = app.account.api, isActive else {
                pending = nil
                return
            }
            pending = nil
            lastSent = .now
            try? await api.nowPlayingSet(device: app.account.deviceID(app), record: next)
        }
    }
}

extension NowPlayingPublisher {
    /// The record for a chapter being read. `unitLabel` is "Ch. 12" when the chapter has a number, else its name.
    // swiftlint:disable:next function_parameter_count
    func readingRecord(
        manga: MangaRecord,
        chapter: ChapterRecord,
        page: Int,
        pageCount: Int,
        sourceName: String,
        finished: Bool
    ) -> NowPlayingRecord? {
        guard let device = deviceID else { return nil }
        let number = Double(chapter.chapterNumber)
        return NowPlayingRecord(
            deviceId: device,
            deviceName: "",
            kind: .manga,
            itemKey: CloudKeys.manga(source: manga.source, url: manga.url),
            title: manga.title,
            cover: manga.thumbnailURL,
            unitKey: CloudKeys.chapter(url: chapter.url),
            unitLabel: number >= 0 ? "Ch. \(CloudKeys.format(number))" : chapter.name,
            position: Int64(max(0, page)),
            length: Int64(max(0, pageCount)),
            source: .init(id: String(manga.source), name: sourceName),
            state: finished ? .finished : .paused,
            at: serverNowMs
        )
    }

    /// Reading: a chapter opened or changed, or the reader closed, goes out at once; page turns wait 15 s.
    func shareReading(_ record: NowPlayingRecord?, immediately: Bool) {
        guard let record else { return }
        if immediately || record.state == .finished {
            publish(record)
        } else {
            publishReadingLater(record)
        }
    }
}
