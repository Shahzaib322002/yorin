import Charts
import MangaData
import SwiftUI

/// The stats page's insight cards: habits (longest binge, average session), favourite genres,
/// busiest hours and days, chapters per week and the most-read series. Every chart reads as a
/// single sentence to VoiceOver, as the library charts above them do.
struct ReadingInsightsCards: View {
    let insights: ReadingInsights

    @Environment(\.palette) private var palette
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .caption) private var barRowHeight: CGFloat = 30

    var body: some View {
        if insights.isEmpty {
            VStack(spacing: 10) {
                CardHeader("Reading insights", systemImage: "sparkles")
                Label("Read a few chapters and your habits show up here.", systemImage: "book")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .themedCard()
            }
        } else {
            habits
            if !insights.genres.isEmpty {
                genresCard
            }
            hoursCard
            weekdaysCard
            weeksCard
            if !insights.topSeries.isEmpty {
                seriesCard
            }
        }
    }

    // MARK: Cards

    private var habits: some View {
        let columns = dynamicTypeSize.isAccessibilitySize ? 1 : 2
        return VStack(spacing: 10) {
            CardHeader("Reading habits", systemImage: "sparkles")
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: columns), spacing: 12) {
                StatTile(
                    title: "Longest binge",
                    value: insights.longestBinge.map { AccessibilityText.count($0.chapters, "chapter") } ?? "—",
                    systemImage: "flame.fill",
                    color: .orange,
                    detail: insights.longestBinge.map(Self.bingeDetail)
                )
                StatTile(
                    title: "Average session",
                    value: insights.averageSession.map(Self.duration) ?? "—",
                    systemImage: "timer",
                    color: .blue,
                    detail: AccessibilityText.count(insights.sessionCount, "session")
                )
            }
        }
    }

    private var genresCard: some View {
        let genres = insights.genres
        return VStack(spacing: 10) {
            CardHeader("Favourite genres", systemImage: "theatermasks")
            VStack(alignment: .leading, spacing: 8) {
                Chart(genres) { genre in
                    BarMark(
                        x: .value(insights.genresByTime ? "Time" : "Chapters", value(genre)),
                        y: .value("Genre", genre.name)
                    )
                    .foregroundStyle(palette.primary.gradient)
                    .cornerRadius(5)
                    .annotation(position: .trailing, alignment: .leading) {
                        Text(label(genre)).font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                    }
                }
                .chartXAxis(.hidden)
                .chartYAxis {
                    AxisMarks { _ in AxisValueLabel().font(.caption) }
                }
                .frame(height: CGFloat(genres.count) * barRowHeight + 8)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Favourite genres")
                .accessibilityValue(genres.map { "\($0.name), \(label($0))" }.joined(separator: "; "))
                Text(insights.genresByTime ? "By time read." : "By chapters read; no reading time recorded yet.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .themedCard()
        }
    }

    private var hoursCard: some View {
        let busiest = insights.busiestHour?.value
        return VStack(spacing: 10) {
            CardHeader("Busiest hours", systemImage: "clock")
            VStack(alignment: .leading, spacing: 8) {
                if let busiest {
                    Text("Most often around \(Self.hour(busiest))").font(.subheadline.weight(.semibold))
                }
                Chart(insights.hours) { bucket in
                    BarMark(x: .value("Hour", bucket.value), y: .value("Chapters", bucket.chapters), width: .ratio(0.7))
                        .foregroundStyle(bucket.value == busiest ? palette.primary : palette.primary.opacity(0.45))
                        .cornerRadius(3)
                }
                .chartXScale(domain: -0.5 ... 23.5)
                .chartXAxis {
                    AxisMarks(values: [0, 6, 12, 18]) { value in
                        AxisGridLine()
                        AxisValueLabel { Text(value.as(Int.self).map(Self.hour) ?? "") }
                    }
                }
                .chartYAxis(.hidden)
                .frame(height: 120)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Chapters by hour of day")
                .accessibilityValue(spokenBuckets(insights.hours, name: Self.hour))
            }
            .themedCard()
        }
    }

    private var weekdaysCard: some View {
        let busiest = insights.busiestWeekday?.value
        return VStack(spacing: 10) {
            CardHeader("Busiest days", systemImage: "calendar")
            VStack(alignment: .leading, spacing: 8) {
                if let busiest {
                    Text("\(Self.weekday(busiest))s are your reading days").font(.subheadline.weight(.semibold))
                }
                Chart(insights.weekdays) { bucket in
                    BarMark(x: .value("Day", Self.shortWeekday(bucket.value)), y: .value("Chapters", bucket.chapters))
                        .foregroundStyle(bucket.value == busiest ? palette.primary : palette.primary.opacity(0.45))
                        .cornerRadius(4)
                }
                .chartYAxis(.hidden)
                .frame(height: 120)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Chapters by day of week")
                .accessibilityValue(spokenBuckets(insights.weekdays, name: Self.weekday))
            }
            .themedCard()
        }
    }

    private var weeksCard: some View {
        VStack(spacing: 10) {
            CardHeader("Chapters per week", systemImage: "chart.xyaxis.line")
            VStack(alignment: .leading, spacing: 8) {
                if let trend = insights.weeklyTrend {
                    Label(Self.trendText(trend), systemImage: trend >= 0 ? "arrow.up.right" : "arrow.down.right")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(trend >= 0 ? Color.green : Color.orange)
                }
                Chart(insights.weeks) { week in
                    AreaMark(x: .value("Week", week.start, unit: .weekOfYear), y: .value("Chapters", week.chapters))
                        .foregroundStyle(palette.primary.opacity(0.18).gradient)
                        .interpolationMethod(.monotone)
                    LineMark(x: .value("Week", week.start, unit: .weekOfYear), y: .value("Chapters", week.chapters))
                        .foregroundStyle(palette.primary)
                        .interpolationMethod(.monotone)
                        .symbol(.circle)
                        .symbolSize(18)
                }
                .chartXAxis {
                    AxisMarks(values: .stride(by: .weekOfYear, count: 4)) { _ in
                        AxisGridLine()
                        AxisValueLabel(format: .dateTime.month(.abbreviated).day())
                    }
                }
                .frame(height: 140)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Chapters per week, last \(ReadingInsights.weeksShown) weeks")
                .accessibilityValue(spokenWeeks)
            }
            .themedCard()
        }
    }

    private var seriesCard: some View {
        VStack(spacing: 10) {
            CardHeader("Most read", systemImage: "star")
            VStack(spacing: 12) {
                ForEach(Array(insights.topSeries.enumerated()), id: \.element.id) { rank, series in
                    HStack(spacing: 12) {
                        Text("\(rank + 1)")
                            .font(.subheadline.weight(.bold).monospacedDigit())
                            .foregroundStyle(rank == 0 ? palette.primary : .secondary)
                            .frame(minWidth: 18)
                        Text(series.title).font(.subheadline).adaptiveLineLimit(2)
                        Spacer(minLength: 8)
                        VStack(alignment: .trailing, spacing: 1) {
                            Text(AccessibilityText.count(series.chapters, "chapter"))
                                .font(.subheadline.weight(.semibold).monospacedDigit())
                            if series.time >= 60000 {
                                Text(StatsView.duration(series.time)).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .themedCard()
        }
    }

    // MARK: Text

    private func value(_ genre: ReadingInsights.Genre) -> Double {
        insights.genresByTime ? Double(genre.time) / 60000 : Double(genre.chapters)
    }

    private func label(_ genre: ReadingInsights.Genre) -> String {
        insights.genresByTime ? StatsView.duration(genre.time) : AccessibilityText.count(genre.chapters, "chapter")
    }

    /// Only the buckets with reading, busiest first: "22:00, 14 chapters; 21:00, 9 chapters".
    private func spokenBuckets(_ buckets: [ReadingInsights.Bucket], name: (Int) -> String) -> String {
        let read = buckets.filter { $0.chapters > 0 }.sorted { $0.chapters > $1.chapters }
        return read.prefix(5).map { "\(name($0.value)), \(AccessibilityText.count($0.chapters, "chapter"))" }
            .joined(separator: "; ")
    }

    private var spokenWeeks: String {
        let total = insights.weeks.map(\.chapters).reduce(0, +)
        let thisWeek = insights.weeks.last?.chapters ?? 0
        var text = "\(AccessibilityText.count(total, "chapter")) in total, \(thisWeek) this week"
        if let trend = insights.weeklyTrend {
            text += ". " + Self.trendText(trend)
        }
        return text
    }

    static func trendText(_ trend: Double) -> String {
        let percent = Int((abs(trend) * 100).rounded())
        return trend >= 0 ? "Up \(percent)% on the month before" : "Down \(percent)% on the month before"
    }

    static func bingeDetail(_ session: ReadingInsights.Session) -> String {
        let day = session.start.formatted(.dateTime.month(.abbreviated).day())
        return session.duration >= 60 ? "\(duration(session.duration)) · \(day)" : day
    }

    static func duration(_ seconds: TimeInterval) -> String {
        StatsView.duration(Millis(seconds * 1000))
    }

    static func hour(_ hour: Int) -> String {
        var components = DateComponents()
        components.hour = hour
        guard let date = Calendar.current.date(from: components) else { return "\(hour):00" }
        return date.formatted(.dateTime.hour())
    }

    static func weekday(_ weekday: Int) -> String {
        let names = Calendar.current.standaloneWeekdaySymbols
        return names.indices.contains(weekday - 1) ? names[weekday - 1] : ""
    }

    static func shortWeekday(_ weekday: Int) -> String {
        let names = Calendar.current.shortStandaloneWeekdaySymbols
        return names.indices.contains(weekday - 1) ? names[weekday - 1] : ""
    }
}
