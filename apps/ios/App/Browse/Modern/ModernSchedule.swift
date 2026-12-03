import Foundation
import SwiftUI

/// The Schedule shelf's order and badges, kept pure for tests.
enum BrowseScheduleLogic {
    struct Slot: Equatable {
        let entry: AiringEntry
        /// "LIVE", "in 2h 14m", "Tomorrow 18:30", "Wed 18:30".
        let badge: String
        let isLive: Bool
    }

    static let limit = 30

    /// Today's episodes still to come (live ones first in time order), then the rest of the week by air time.
    /// Episodes that already aired today drop out.
    static func slots(_ entries: [AiringEntry], now: Date, calendar: Calendar = .current) -> [Slot] {
        let (_, endOfToday) = ScheduleModel.bounds(now, calendar: calendar)
        let upcoming = entries
            .filter { ScheduleModel.status($0.airingAt, now: now) != .aired }
            .sorted { $0.airingAt < $1.airingAt }
        let today = upcoming.filter { $0.airingAt < endOfToday }
        let later = upcoming.filter { $0.airingAt >= endOfToday }
        return (today + later).prefix(limit).map { entry in
            let live = ScheduleModel.status(entry.airingAt, now: now) == .live
            return Slot(entry: entry, badge: badge(entry.airingAt, now: now, calendar: calendar), isLive: live)
        }
    }

    static func badge(_ date: Date, now: Date, calendar: Calendar = .current) -> String {
        if ScheduleModel.status(date, now: now) == .live {
            return "LIVE"
        }
        let time = date
            .formatted(Date.FormatStyle(date: .omitted, time: .shortened).locale(calendar.locale ?? .current))
        if calendar.isDate(date, inSameDayAs: now) {
            return ScheduleModel.countdown(date, now: now) ?? time
        }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(
            date,
            inSameDayAs: tomorrow
        ) {
            return "Tomorrow \(time)"
        }
        var weekday = Date.FormatStyle().weekday(.abbreviated)
        weekday.calendar = calendar
        weekday.timeZone = calendar.timeZone
        return "\(date.formatted(weekday)) \(time)"
    }
}

/// The week's airing schedule from AniList for Modern Browse, kept for 30 minutes; the client's own cache and rate
/// limit sit underneath.
@MainActor
@Observable
final class ModernScheduleStore {
    static let shared = ModernScheduleStore()

    private(set) var state: Loadable<[AiringEntry]> = .loading
    @ObservationIgnored private var loadedAt: Date?
    @ObservationIgnored private var running = false

    func load(adult: Bool, force: Bool = false) async {
        if running ||
            (!force && state.value != nil && loadedAt.map { Date().timeIntervalSince($0) < 30 * 60 } == true) {
            return
        }
        running = true
        defer { running = false }
        if state.value == nil {
            state = .loading
        }
        let start = Calendar.current.startOfDay(for: Date())
        let end = Calendar.current.date(byAdding: .day, value: 7, to: start) ?? start.addingTimeInterval(7 * 86400)
        do {
            let entries = try await AniListCatalogClient.shared.schedule(from: start, to: end)
            state = .ready(entries.filter { adult || !$0.media.isAdult })
            loadedAt = Date()
        } catch {
            if state.value == nil {
                state = .failed(error.localizedDescription)
            }
        }
    }
}

/// Anime's Schedule shelf: what airs today, then the rest of the week, with a time badge on each cover; a tap opens
/// the title through the matcher, See all opens the full Schedule.
struct ModernScheduleShelf: View {
    let style: BrowseCardStyle
    let size: BrowseCoverSize
    let inLibrary: (Int) -> Bool

    @Environment(\.catalogActions) private var actions
    @Environment(\.navigate) private var navigate
    private var store = ModernScheduleStore.shared
    private var discover = DiscoverPreferences.shared

    init(style: BrowseCardStyle, size: BrowseCoverSize, inLibrary: @escaping (Int) -> Bool) {
        self.style = style
        self.size = size
        self.inLibrary = inLibrary
    }

    var body: some View {
        let slots = store.state.value.map { BrowseScheduleLogic.slots($0, now: Date()) } ?? []
        let state: Loadable<[ShelfItem]> = switch store.state {
        case .loading: .loading
        case let .failed(message): .failed(message)
        case .ready: .ready(slots.map(item))
        }
        ModernShelf(
            title: "Schedule",
            state: state,
            style: style,
            size: size,
            emptyText: "Nothing else airs this week.",
            retry: { Task { await store.load(adult: discover.adult, force: true) } },
            open: { shelf in media(shelf, slots).map(actions.open) },
            header: {
                ModernSectionHeader(
                    title: "Schedule",
                    caption: "Today, then this week",
                    seeAll: { navigate(.schedule) }
                )
            },
            itemMenu: { shelf in
                if let media = media(shelf, slots) {
                    Button("Watch", systemImage: "play.fill") { actions.open(media) }
                    Button("Info", systemImage: "info.circle") { actions.info(media) }
                    Button("Plan to watch", systemImage: "plus") { actions.addToPlan(media) }
                }
            }
        )
        .task { await store.load(adult: discover.adult) }
        .accessibilityIdentifier("browse.modern.schedule")
    }

    private func item(_ slot: BrowseScheduleLogic.Slot) -> ShelfItem {
        let media = slot.entry.media
        var item = ShelfItem(
            id: String(slot.entry.id),
            title: media.title,
            subtitle: "Episode \(slot.entry.episode)",
            cover: media.cover,
            art: media.banner,
            inLibrary: inLibrary(media.id)
        )
        item.badge = slot.badge
        item.badgeIsLive = slot.isLive
        return item
    }

    private func media(_ shelf: ShelfItem, _ slots: [BrowseScheduleLogic.Slot]) -> CatalogMedia? {
        slots.first { String($0.entry.id) == shelf.id }?.entry.media
    }
}

/// A time badge on a cover: white on a dark glass capsule, red while live.
struct ShelfTimeBadge: View {
    let text: String
    var live = false

    var body: some View {
        Text(text)
            .font(.caption2.weight(.bold))
            .foregroundStyle(.white)
            .lineLimit(1)
            .padding(.horizontal, 7)
            .padding(.vertical, 4)
            .background {
                if live {
                    Capsule().fill(.red)
                } else {
                    Capsule().fill(.black.opacity(0.62))
                }
            }
            .padding(6)
    }
}
