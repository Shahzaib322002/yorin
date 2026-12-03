import Charts
import MangaData
import SwiftUI

/// Weeks of days for the heatmap: columns of seven days, oldest first, the last holding today,
/// each starting on the calendar's first weekday. Days after today are left out.
enum HeatmapGrid {
    static func weeks(count: Int, today: Date, calendar: Calendar) -> [[Date]] {
        let day = calendar.startOfDay(for: today)
        let offset = (calendar.component(.weekday, from: day) - calendar.firstWeekday + 7) % 7
        guard let thisWeek = calendar.date(byAdding: .day, value: -offset, to: day) else { return [] }
        return (0 ..< count).reversed().map { back in
            let start = calendar.date(byAdding: .weekOfYear, value: -back, to: thisWeek) ?? thisWeek
            return (0 ..< 7).compactMap { calendar.date(byAdding: .day, value: $0, to: start) }.filter { $0 <= day }
        }
    }

    /// 0 for nothing read, then 1 to 4 by how many chapters.
    static func level(_ chapters: Int) -> Int {
        switch chapters {
        case ..<1: 0
        case 1: 1
        case 2 ... 3: 2
        case 4 ... 6: 3
        default: 4
        }
    }
}

/// The stats page's habit cards: a calendar heatmap of chapters finished (tap a day for its
/// chapters), active reading time today and per day, and the way to the year in review.
struct HabitStatsCards: View {
    @Environment(AppModel.self) private var app
    @Environment(\.navigate) private var navigate
    @Environment(\.palette) private var palette
    @State private var times: [String: Millis] = [:]
    @ScaledMetric(relativeTo: .caption) private var cell: CGFloat = 13

    private let store = HabitStore.shared
    private let calendar = Calendar.current
    private static let weekCount = 26
    private static let chartDays = 14

    var body: some View {
        let summary = store.summary()
        VStack(spacing: 22) {
            heatmapCard(summary)
            timeCard
        }
        .task {
            await store.refresh(database: app.database)
            let start = calendar.date(byAdding: .day, value: -(Self.chartDays - 1), to: .now) ?? .now
            times = await (try? app.database.readingTimes(since: ReadingDay.key(start, calendar: calendar))) ?? [:]
        }
    }

    // MARK: Heatmap

    private func heatmapCard(_ summary: HabitSummary) -> some View {
        let weeks = HeatmapGrid.weeks(count: Self.weekCount, today: .now, calendar: calendar)
        return VStack(spacing: 10) {
            CardHeader("Reading calendar", systemImage: "calendar")
            VStack(alignment: .leading, spacing: 10) {
                ScrollView(.horizontal) {
                    HStack(alignment: .top, spacing: 3) {
                        ForEach(weeks, id: \.self) { week in
                            VStack(spacing: 3) {
                                ForEach(week, id: \.self) { day in
                                    square(day, chapters: summary.perDay[day] ?? 0)
                                }
                            }
                        }
                    }
                }
                .defaultScrollAnchor(.trailing)
                .scrollIndicators(.hidden)
                HStack(spacing: 4) {
                    Text("Less")
                    ForEach(0 ..< 5) { level in
                        RoundedRectangle(cornerRadius: 2).fill(color(level: level)).frame(width: 10, height: 10)
                    }
                    Text("More")
                    Spacer()
                    Button {
                        navigate(.yearInReview(calendar.component(.year, from: .now)))
                    } label: {
                        Label("Year in review", systemImage: "sparkles")
                    }
                    .font(.caption.weight(.semibold))
                    .accessibilityIdentifier("year-in-review-entry")
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
            }
            .themedCard()
        }
    }

    private func square(_ day: Date, chapters: Int) -> some View {
        Button {
            navigate(.readingDay(day))
        } label: {
            RoundedRectangle(cornerRadius: 3, style: .continuous)
                .fill(color(level: HeatmapGrid.level(chapters)))
                .frame(width: cell, height: cell)
                .overlay {
                    if calendar.isDateInToday(day) {
                        RoundedRectangle(cornerRadius: 3, style: .continuous).stroke(Color.primary.opacity(0.5))
                    }
                }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(day.formatted(date: .abbreviated, time: .omitted))
        .accessibilityValue(AccessibilityText.count(chapters, "chapter"))
    }

    private func color(level: Int) -> Color {
        level == 0 ? palette.onSurface.opacity(0.08) : palette.primary.opacity([0, 0.3, 0.5, 0.75, 1][level])
    }

    // MARK: Reading time

    private var days: [(day: Date, minutes: Double)] {
        let today = calendar.startOfDay(for: .now)
        return (0 ..< Self.chartDays).reversed().compactMap { back in
            guard let day = calendar.date(byAdding: .day, value: -back, to: today) else { return nil }
            let time = times[ReadingDay.key(day, calendar: calendar)] ?? 0
            return (day, Double(time) / 60000)
        }
    }

    private var timeCard: some View {
        let today = times[ReadingDay.key(.now, calendar: calendar)] ?? 0
        return VStack(spacing: 10) {
            CardHeader("Reading time", systemImage: "timer")
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(StatsView.duration(today)).font(.title3.weight(.bold).monospacedDigit())
                    Text("today").font(.subheadline).foregroundStyle(.secondary)
                }
                Chart(days, id: \.day) { entry in
                    BarMark(
                        x: .value("Day", entry.day, unit: .day),
                        y: .value("Minutes", entry.minutes)
                    )
                    .foregroundStyle(palette.primary.gradient)
                    .cornerRadius(3)
                }
                .chartXAxis {
                    AxisMarks(values: .stride(by: .day, count: 2)) {
                        AxisValueLabel(format: .dateTime.day(), centered: true)
                    }
                }
                .chartYAxisLabel("min")
                .frame(height: 140)
                .accessibilityLabel("Minutes read per day, last \(Self.chartDays) days")
                Text("Time with pages turning; pauses over two minutes and time away don't count.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .themedCard()
        }
    }
}
