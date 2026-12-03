import MangaData
import SwiftUI

/// When Recents offers a recap: once a week or month with reading has ended, until the recap is
/// opened or the card dismissed, remembered per period. Last month comes first in the week
/// after it ends; otherwise last week.
enum RecapReminder {
    static let seenKey = "recaps_seen_periods"
    /// How long after a month ends its card may still appear.
    static let monthWindowDays = 7
    /// Remembered periods kept; older ones can't come back as candidates anyway.
    static let seenLimit = 24

    static func ready(log: [ReadingLogEntry], now: Date, calendar: Calendar, seen: Set<String>) -> RecapPeriod? {
        let dates = log.filter { $0.lastRead > 0 }.map { ReadingInsights.date($0.lastRead) }
        return ready(readDates: dates, now: now, calendar: calendar, seen: seen)
    }

    static func ready(readDates: [Date], now: Date, calendar: Calendar, seen: Set<String>) -> RecapPeriod? {
        var candidates: [RecapPeriod] = []
        if let month = RecapPeriod(.month, containing: now, calendar: calendar)?.previous(calendar: calendar),
           let window = calendar.date(byAdding: .day, value: monthWindowDays, to: month.end), now < window {
            candidates.append(month)
        }
        if let week = RecapPeriod(.week, containing: now, calendar: calendar)?.previous(calendar: calendar) {
            candidates.append(week)
        }
        return candidates.first { period in
            !seen.contains(period.key) && readDates.contains(where: period.contains)
        }
    }

    static func seen(defaults: UserDefaults = .standard) -> Set<String> {
        Set(defaults.stringArray(forKey: seenKey) ?? [])
    }

    static func markSeen(_ period: RecapPeriod, defaults: UserDefaults = .standard) {
        var keys = defaults.stringArray(forKey: seenKey) ?? []
        guard !keys.contains(period.key) else { return }
        keys.append(period.key)
        defaults.set(Array(keys.suffix(seenLimit)), forKey: seenKey)
    }
}

/// Recents' "Your week recap is ready" card: opens the recap, or is dismissed for good.
struct RecapReadyCard: View {
    let period: RecapPeriod
    let open: () -> Void
    let dismiss: () -> Void

    @Environment(\.palette) private var palette

    var body: some View {
        HStack(spacing: 12) {
            Button(action: open) {
                HStack(spacing: 12) {
                    Image(systemName: period.kind == .week ? "sparkles" : "calendar.badge.checkmark")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(palette.onPrimary)
                        .frame(width: 40, height: 40)
                        .background(
                            palette.primary.gradient,
                            in: RoundedRectangle(cornerRadius: 11, style: .continuous)
                        )
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Your \(period.kind.noun) recap is ready")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                        Text(period.title(calendar: RecapPeriod.calendar()))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(.tertiary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(PressableStyle())
            .accessibilityHint("Opens the recap")
            Button(action: dismiss) {
                Image(systemName: "xmark")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 30, height: 30)
                    .background(.quaternary, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Dismiss recap")
        }
        .themedCard(padding: 12, cornerRadius: 18)
        .accessibilityIdentifier("recap-ready-card")
    }
}

/// Where a recap entry point leads: the recaps list, or one period's recap.
enum RecapRoute: Hashable {
    case list
    case period(RecapPeriod)

    /// The page this leads to, on the tab's navigation path.
    var route: Route {
        switch self {
        case .list: .recaps
        case let .period(period): .recap(period)
        }
    }
}

/// The stats page's way into the recaps, above the reading insights.
struct RecapsEntryCard: View {
    @Environment(\.palette) private var palette

    var body: some View {
        NavigationLink(value: Route.recaps) {
            HStack(spacing: 12) {
                Image(systemName: "sparkles")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(palette.onPrimary)
                    .frame(width: 40, height: 40)
                    .background(palette.primary.gradient, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Reading recaps").font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                    Text("Your weeks and months in review").font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(.tertiary)
            }
            .themedCard(padding: 12, cornerRadius: 18)
        }
        .buttonStyle(PressableStyle())
        .accessibilityIdentifier("recaps-stats-entry")
    }
}
