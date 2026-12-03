import Foundation

/// How often folder sync runs on its own. "Sync now" always works.
enum SyncFrequency: String, CaseIterable, Identifiable {
    /// On launch and coming back, after each chapter, while reading and on leaving.
    case automatic
    /// At most once a day, checked on launch, coming back, leaving and background wake-ups.
    case daily
    /// Only "Sync now".
    case manual

    var id: Self {
        self
    }

    var title: String {
        switch self {
        case .automatic: "Automatic"
        case .daily: "Once a day"
        case .manual: "Manual"
        }
    }

    var explanation: String {
        switch self {
        case .automatic: "When opening and leaving the app, while reading and after each chapter."
        case .daily: "At most once every 24 hours, when the app opens, closes or wakes in the background."
        case .manual: "Only when you tap Sync now. Reading positions are still kept on this device."
        }
    }

    /// The setting before this one was a switch: off becomes manual, on (or never set) automatic.
    static func stored(_ raw: String?, legacyAutomatic: Bool?) -> SyncFrequency {
        if let raw, let frequency = SyncFrequency(rawValue: raw) {
            return frequency
        }
        return legacyAutomatic == false ? .manual : .automatic
    }
}

/// What asks for an automatic sync.
enum SyncTrigger {
    /// Launch or coming back to the foreground.
    case foreground
    /// Going to the background.
    case background
    /// A background refresh task woke the app.
    case backgroundRefresh
    /// A chapter was finished.
    case chapterFinished
    /// The reading position moved (sent at most every half minute).
    case readingPosition
}

/// When automatic syncs may run, by frequency.
enum SyncSchedule {
    static let dailyInterval: TimeInterval = 24 * 3600

    static func shouldSync(
        frequency: SyncFrequency,
        trigger: SyncTrigger,
        lastSync: Date?,
        now: Date = Date()
    ) -> Bool {
        switch frequency {
        case .manual:
            false
        case .automatic:
            true
        case .daily:
            switch trigger {
            case .foreground, .background, .backgroundRefresh: isDailyDue(lastSync: lastSync, now: now)
            // Reading never triggers a daily sync; its changes go with the next one.
            case .chapterFinished, .readingPosition: false
            }
        }
    }

    static func isDailyDue(lastSync: Date?, now: Date) -> Bool {
        guard let lastSync else { return true }
        return now.timeIntervalSince(lastSync) >= dailyInterval
    }

    /// When the next daily sync is due; nil when it is due now or the frequency is not daily.
    static func nextAutomaticSync(frequency: SyncFrequency, lastSync: Date?, now: Date = Date()) -> Date? {
        guard frequency == .daily, let lastSync, !isDailyDue(lastSync: lastSync, now: now) else { return nil }
        return lastSync.addingTimeInterval(dailyInterval)
    }
}
