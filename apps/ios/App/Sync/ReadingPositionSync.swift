import Foundation
import MangaData

/// Reading positions across devices. Every page turn already saves the position to the
/// database (and sync's change tracking stamps it); this sends it to the folder while reading,
/// at most every half minute, and decides when another device's position is worth offering.
enum ReadingPositionSync {
    /// How long a moved position waits before it is synced.
    static let interval: Duration = .seconds(30)

    /// The reader's hook, after a page's position is saved.
    @MainActor
    static func pageSaved(app: AppModel) {
        app.sync.readingPositionChanged(app: app)
    }

    /// "Continue from page 23 · iPhone · 5 min ago": the latest position, when another device
    /// set it, in a chapter not finished, past its first page.
    static func hint(for position: ReadingPositionInfo?, installID: String) -> ContinueHint? {
        guard let position, let device = position.device, device.id != installID,
              !position.read, position.page > 0 else { return nil }
        return ContinueHint(
            chapterID: position.chapterID,
            chapterName: position.chapterName,
            page: position.page + 1,
            deviceName: device.name.isEmpty ? "another device" : device.name,
            updatedAt: position.updatedAt
        )
    }
}

/// Another device's reading position, as the manga page offers it.
struct ContinueHint: Equatable {
    let chapterID: Int64
    let chapterName: String
    /// One-based, as shown.
    let page: Int
    let deviceName: String
    /// Milliseconds.
    let updatedAt: Millis
    /// Continue on: the page to open at, from the other device's now-playing record (the folder sync's position is
    /// already in the chapter).
    var resumePage: Int?

    func text(now: Date = Date()) -> String {
        "Continue from page \(page) · \(deviceName) · \(Self.ago(updatedAt, now: now))"
    }

    /// "just now", "5 min ago", "3 h ago", "2 days ago", then the date.
    static func ago(_ time: Millis, now: Date) -> String {
        let date = Date(timeIntervalSince1970: Double(time) / 1000)
        let seconds = max(0, now.timeIntervalSince(date))
        switch seconds {
        case ..<60: return "just now"
        case ..<3600: return "\(Int(seconds / 60)) min ago"
        case ..<86400: return "\(Int(seconds / 3600)) h ago"
        case ..<(7 * 86400):
            let days = Int(seconds / 86400)
            return days == 1 ? "yesterday" : "\(days) days ago"
        default: return date.formatted(date: .abbreviated, time: .omitted)
        }
    }
}
