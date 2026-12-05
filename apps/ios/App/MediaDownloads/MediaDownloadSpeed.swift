import Foundation
import MediaCore

/// The smoothed download rate of one item, from (bytes, time) samples. Pure and testable: the center feeds it
/// byte counts as they arrive and reads `bytesPerSecond` back.
///
/// The first sample only sets the baseline — there is no rate until bytes have moved over a measured interval.
/// Later samples blend into an exponentially weighted moving average (30% new, 70% history) so the number does
/// not jump with every segment: HLS downloads arrive in whole-segment bursts, single files in a steady stream,
/// and both should read as one calm figure. Samples less than 50 ms apart, or that do not move forward, are
/// ignored for the rate (they still move the baseline, so the next interval measures real progress).
struct DownloadSpeedTracker: Sendable {
    /// Smoothed bytes per second, once at least two samples have arrived. Nil while unknown.
    private(set) var bytesPerSecond: Double?
    private var lastBytes: Int64?
    private var lastSampleAt: Date?
    private(set) var sampleCount = 0

    mutating func record(bytes: Int64, at date: Date) {
        defer {
            lastBytes = bytes
            lastSampleAt = date
            sampleCount += 1
        }
        guard let lastBytes, let lastSampleAt else { return }
        let interval = date.timeIntervalSince(lastSampleAt)
        guard interval >= 0.05, bytes > lastBytes else { return }
        let instant = Double(bytes - lastBytes) / interval
        guard instant.isFinite, instant > 0 else { return }
        if let current = bytesPerSecond {
            bytesPerSecond = current * 0.7 + instant * 0.3
        } else {
            bytesPerSecond = instant
        }
    }

    mutating func reset() {
        bytesPerSecond = nil
        lastBytes = nil
        lastSampleAt = nil
        sampleCount = 0
    }
}

/// Time remaining for a download, from what is already on disk and the current speed.
enum DownloadETA {
    /// How long the download has left, in seconds. Nil when there is no usable basis: no speed yet, nothing
    /// left to fetch, or an ETA so large it would be meaningless (over a day).
    static func secondsRemaining(for item: MediaDownloadItem, bytesPerSecond: Double) -> TimeInterval? {
        guard bytesPerSecond > 0, bytesPerSecond.isFinite else { return nil }
        guard let remaining = remainingBytes(for: item), remaining > 0 else { return nil }
        let seconds = Double(remaining) / bytesPerSecond
        guard seconds.isFinite, seconds <= 24 * 60 * 60 else { return nil }
        return seconds
    }

    /// Bytes still to fetch. A single file with a known size uses it directly; a multi-file download (HLS, no
    /// expected size) estimates the total from the average size of the required files already finished.
    /// Nil when neither basis exists — no finished required file yet and no expected size.
    static func remainingBytes(for item: MediaDownloadItem) -> Int64? {
        let required = item.required
        if required.count <= 1, let expected = item.expectedBytes, expected > 0 {
            return expected - item.bytes
        }
        let finished = required.filter { item.done.contains($0.path) }
        guard !finished.isEmpty else { return nil }
        let average = Double(item.bytes) / Double(finished.count)
        let remainingFiles = required.count - finished.count
        guard remainingFiles > 0 else { return 0 }
        return Int64((average * Double(remainingFiles)).rounded())
    }

    /// "2.4 MB/s", from the same formatter the rest of the app uses for byte counts.
    static func formatRate(_ bytesPerSecond: Double) -> String {
        "\(formattedSize(Int64(bytesPerSecond.rounded())))/s"
    }

    /// A short duration: "0:42" under a minute (under ten seconds it is about to finish), "3 min left" under
    /// an hour, "1 h 5 min left" beyond that.
    static func formatDuration(_ seconds: TimeInterval) -> String {
        if seconds < 10 {
            return "Less than a minute"
        }
        if seconds < 60 {
            return "0:\(String(format: "%02d", Int(seconds)))"
        }
        let minutes = Int(seconds / 60)
        if minutes < 60 {
            return "\(minutes) min left"
        }
        return "\(minutes / 60) h \(minutes % 60) min left"
    }
}

extension MediaDownloadCenter {
    /// The status line for a downloading item, with speed and time remaining when they are known:
    /// "42% · 2.4 MB/s · 3 min left". Every other phase reads exactly as before.
    func statusText(for item: MediaDownloadItem) -> String {
        guard item.phase == .downloading else { return item.statusText }
        let percent = "\(Int((item.progress * 100).rounded(.down)))%"
        guard let rate = speedBytesPerSecond(for: item.id) else { return percent }
        var parts = [percent, DownloadETA.formatRate(rate)]
        if let seconds = DownloadETA.secondsRemaining(for: item, bytesPerSecond: rate) {
            parts.append(DownloadETA.formatDuration(seconds))
        }
        return parts.joined(separator: " · ")
    }

    /// The movie page's button title while downloading: "Downloading · 42% · 2.4 MB/s · 3 min left".
    /// Every other phase reads exactly as before.
    func movieTitle(for item: MediaDownloadItem) -> String {
        guard item.phase == .downloading else { return item.movieTitle }
        let percent = "\(Int((item.progress * 100).rounded(.down)))%"
        guard let rate = speedBytesPerSecond(for: item.id) else { return "Downloading · \(percent)" }
        var parts = ["Downloading · \(percent)", DownloadETA.formatRate(rate)]
        if let seconds = DownloadETA.secondsRemaining(for: item, bytesPerSecond: rate) {
            parts.append(DownloadETA.formatDuration(seconds))
        }
        return parts.joined(separator: " · ")
    }

    /// The displayed rate for a downloading item, or nil while it is unknown, zero, or the item is not
    /// downloading. The value is published at most twice a second, so the row does not flicker.
    func speedBytesPerSecond(for id: String) -> Double? {
        guard queue[id]?.phase == .downloading else { return nil }
        return displayedSpeeds[id]
    }
}
