import Foundation
import UserNotifications

/// The parts of a day the timeline groups episodes into.
enum DayPart: Int, CaseIterable, Comparable, Sendable {
    case morning, afternoon, evening

    var title: String {
        switch self {
        case .morning: "Morning"
        case .afternoon: "Afternoon"
        case .evening: "Evening"
        }
    }

    static func < (lhs: DayPart, rhs: DayPart) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

enum AiringStatus: Equatable, Sendable {
    case upcoming, live, aired
}

/// Schedule's pure parts: the week strip, day bounds, parts of the day, live window and countdowns.
enum ScheduleModel {
    static let liveWindow: TimeInterval = 30 * 60

    /// The strip: yesterday, today and the five days after.
    static func week(today: Date, calendar: Calendar = .current) -> [Date] {
        let start = calendar.startOfDay(for: today)
        return (-1 ... 5).compactMap { calendar.date(byAdding: .day, value: $0, to: start) }
    }

    /// Start and end of `day`'s calendar day.
    static func bounds(_ day: Date, calendar: Calendar = .current) -> (Date, Date) {
        let start = calendar.startOfDay(for: day)
        return (start, calendar.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86400))
    }

    static func part(_ date: Date, calendar: Calendar = .current) -> DayPart {
        switch calendar.component(.hour, from: date) {
        case ..<12: .morning
        case ..<18: .afternoon
        default: .evening
        }
    }

    /// The day's episodes in time order, grouped into parts of the day (empty parts left out). With `libraryOnly`,
    /// only titles whose AniList id is in `library`.
    static func group(
        _ entries: [AiringEntry],
        libraryOnly: Bool,
        library: Set<Int>,
        calendar: Calendar = .current
    ) -> [(part: DayPart, entries: [AiringEntry])] {
        let kept = entries
            .filter { !libraryOnly || library.contains($0.media.id) }
            .sorted { $0.airingAt < $1.airingAt }
        let grouped = Dictionary(grouping: kept) { part($0.airingAt, calendar: calendar) }
        return DayPart.allCases.compactMap { part in grouped[part].map { (part, $0) } }
    }

    /// Live from the moment it airs until `liveWindow` later.
    static func status(_ airingAt: Date, now: Date) -> AiringStatus {
        if now < airingAt {
            return .upcoming
        }
        return now.timeIntervalSince(airingAt) < liveWindow ? .live : .aired
    }

    /// "in 2h 14m" until it airs, or nil once it has.
    static func countdown(_ airingAt: Date, now: Date) -> String? {
        now < airingAt ? MediaCountdown.left(Int(airingAt.timeIntervalSince(now))) : nil
    }

    /// The first episode that is live or still to come, to open today's timeline there; nil when all have aired.
    static func firstUpcoming(_ groups: [(part: DayPart, entries: [AiringEntry])], now: Date) -> AiringEntry? {
        groups.lazy.flatMap(\.entries).first { status($0.airingAt, now: now) != .aired }
    }

    /// Airing today's poster caption: "E9 · in 2h 14m", "E9 · LIVE" or the time.
    static func posterCaption(_ entry: AiringEntry, now: Date) -> String {
        let when: String = switch status(entry.airingAt, now: now) {
        case .upcoming: countdown(entry.airingAt, now: now) ?? ""
        case .live: "LIVE"
        case .aired: entry.airingAt.formatted(date: .omitted, time: .shortened)
        }
        return "E\(entry.episode) · \(when)"
    }

    /// What's still to come first; what aired earlier today after it.
    static func todayOrder(_ entries: [AiringEntry], now: Date) -> [AiringEntry] {
        entries.sorted { lhs, rhs in
            let left = status(lhs.airingAt, now: now) == .aired
            let right = status(rhs.airingAt, now: now) == .aired
            return left == right ? lhs.airingAt < rhs.airingAt : !left
        }
    }

    static func reminderKey(_ entry: AiringEntry) -> String {
        "\(entry.media.id):\(entry.episode)"
    }
}

/// "Remind me": a local notification when an episode airs.
@MainActor
enum EpisodeReminder {
    enum Outcome {
        case on, off, notificationsOff
    }

    /// Kept small: the oldest keys go first.
    private static let maxKept = 200

    static func isOn(_ entry: AiringEntry, preferences: DiscoverPreferences = .shared) -> Bool {
        preferences.reminders.contains(ScheduleModel.reminderKey(entry))
    }

    /// Turns the reminder for `entry` on or off.
    static func toggle(_ entry: AiringEntry, preferences: DiscoverPreferences = .shared) async -> Outcome {
        let key = ScheduleModel.reminderKey(entry)
        let center = UNUserNotificationCenter.current()
        let identifier = "episode-reminder-\(key)"
        if preferences.reminders.contains(key) {
            center.removePendingNotificationRequests(withIdentifiers: [identifier])
            preferences.reminders.remove(key)
            return .off
        }
        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .denied:
            return .notificationsOff
        case .notDetermined:
            let granted = await (try? center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
            if !granted {
                return .notificationsOff
            }
        default:
            break
        }
        let content = UNMutableNotificationContent()
        content.title = "Episode \(entry.episode) is out"
        content.body = entry.media.title
        content.sound = .default
        content.threadIdentifier = "episode-reminders"
        let delay = max(1, entry.airingAt.timeIntervalSinceNow)
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: delay, repeats: false)
        try? await center.add(UNNotificationRequest(identifier: identifier, content: content, trigger: trigger))
        var kept = preferences.reminders.sorted()
        if kept.count >= maxKept {
            kept.removeFirst(kept.count - maxKept + 1)
        }
        preferences.reminders = Set(kept).union([key])
        return .on
    }
}
