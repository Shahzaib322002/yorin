import Charts
import MangaData
import SwiftUI

/// The cards of a recap page, top to bottom. Every chart reads as one sentence to VoiceOver.
struct RecapSections: View {
    let recap: Recap
    let calendar: Calendar

    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var palette
    @Environment(\.navigate) private var navigate
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .caption) private var barRowHeight: CGFloat = 30

    var body: some View {
        VStack(spacing: 22) {
            RecapHeroCard(recap: recap, calendar: calendar)
            if recap.headlines.count > 1 {
                highlights
            }
            if !recap.topSeries.isEmpty {
                topSeries
            }
            activity
            timeOfDay
            if !recap.genres.isEmpty {
                genres
            }
            if !recap.newSeries.isEmpty || !recap.finished.isEmpty {
                newAndFinished
            }
            comparison
        }
    }

    // MARK: Cards

    private var highlights: some View {
        VStack(spacing: 10) {
            CardHeader("Highlights", systemImage: "sparkles")
            VStack(alignment: .leading, spacing: 12) {
                ForEach(recap.headlines.dropFirst()) { headline in
                    Label {
                        Text(headline.text).font(.subheadline.weight(.semibold))
                    } icon: {
                        Image(systemName: headline.systemImage).foregroundStyle(palette.primary)
                    }
                }
            }
            .themedCard()
        }
    }

    private var topSeries: some View {
        VStack(spacing: 10) {
            CardHeader("Top series", systemImage: "star")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 12) {
                    ForEach(Array(recap.topSeries.enumerated()), id: \.element.id) { rank, series in
                        Button {
                            navigate(.manga(id: series.mangaID))
                        } label: {
                            cover(series, rank: rank)
                        }
                        .buttonStyle(PressableStyle())
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
            }
            .themedCard(padding: 0)
        }
    }

    private func cover(_ series: ReadingInsights.Series, rank: Int) -> some View {
        let manga = recap.manga[series.mangaID]
        let width: CGFloat = rank == 0 ? 112 : 92
        return VStack(alignment: .leading, spacing: 6) {
            CoverImage(
                url: manga?.coverURL,
                referer: manga.flatMap { app.referer(sourceID: $0.source) },
                cornerRadius: 10
            )
            .frame(width: width)
            .overlay(alignment: .topLeading) {
                Text("\(rank + 1)")
                    .font(.caption.weight(.heavy).monospacedDigit())
                    .foregroundStyle(rank == 0 ? palette.onPrimary : .white)
                    .frame(width: 24, height: 24)
                    .background(
                        rank == 0 ? AnyShapeStyle(palette.primary) : AnyShapeStyle(.black.opacity(0.55)),
                        in: Circle()
                    )
                    .padding(6)
            }
            .shadow(color: .black.opacity(0.18), radius: 6, y: 3)
            Text(series.title).font(.caption.weight(.semibold)).foregroundStyle(.primary).lineLimit(2)
            Text(AccessibilityText.count(series.chapters, "chapter"))
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .frame(width: width, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            "Number \(rank + 1), \(series.title), \(AccessibilityText.count(series.chapters, "chapter"))"
        )
        .accessibilityAddTraits(.isButton)
    }

    private var activity: some View {
        let busiest = recap.busiestDay
        let isWeek = recap.period.kind == .week
        return VStack(spacing: 10) {
            CardHeader("Day by day", systemImage: "calendar")
            VStack(alignment: .leading, spacing: 12) {
                Chart(recap.days) { day in
                    BarMark(x: .value("Day", day.date, unit: .day), y: .value("Chapters", day.chapters))
                        .foregroundStyle(day.date == busiest?.date ? palette.primary : palette.primary.opacity(0.45))
                        .cornerRadius(isWeek ? 5 : 2)
                }
                .chartXAxis {
                    if isWeek {
                        AxisMarks(values: .stride(by: .day)) { _ in
                            AxisValueLabel(format: .dateTime.weekday(.narrow), centered: true)
                        }
                    } else {
                        AxisMarks(values: .stride(by: .day, count: 7)) { _ in
                            AxisGridLine()
                            AxisValueLabel(format: .dateTime.day())
                        }
                    }
                }
                .chartYAxis {
                    AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { _ in
                        AxisGridLine()
                        AxisValueLabel()
                    }
                }
                .frame(height: 130)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Chapters per day")
                .accessibilityValue(spokenDays)
                HStack(spacing: 12) {
                    fact(
                        "Busiest day",
                        busiest.map { $0.date.formatted(.dateTime.weekday(.wide).day().month(.abbreviated)) } ?? "—",
                        detail: busiest.map { AccessibilityText.count($0.chapters, "chapter") },
                        systemImage: "trophy.fill",
                        color: .yellow
                    )
                    fact(
                        "Longest streak",
                        AccessibilityText.count(recap.longestStreak, "day"),
                        detail: "\(recap.days.filter { $0.chapters > 0 }.count) of \(recap.days.count) days read",
                        systemImage: "flame.fill",
                        color: .orange
                    )
                }
            }
            .themedCard()
        }
    }

    private func fact(
        _ title: String,
        _ value: String,
        detail: String?,
        systemImage: String,
        color: Color
    ) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: systemImage).foregroundStyle(color).font(.subheadline)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.caption).foregroundStyle(.secondary)
                Text(value).font(.subheadline.weight(.semibold)).adaptiveLineLimit(1).minimumScaleFactor(0.8)
                if let detail {
                    Text(detail).font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var timeOfDay: some View {
        let busiest = recap.busiestSlot?.part
        let most = Double(max(recap.slots.map(\.chapters).max() ?? 0, 1))
        return VStack(spacing: 10) {
            CardHeader("Time of day", systemImage: "clock")
            VStack(alignment: .leading, spacing: 10) {
                if let busiest {
                    Text("Mostly in the \(busiest.name.lowercased())").font(.subheadline.weight(.semibold))
                }
                ForEach(recap.slots) { slot in
                    HStack(spacing: 10) {
                        Image(systemName: slot.part.systemImage)
                            .foregroundStyle(slot.part == busiest ? palette.primary : .secondary)
                            .frame(width: 22)
                        Text(slot.part.name).font(.subheadline).frame(minWidth: 84, alignment: .leading)
                        GeometryReader { proxy in
                            Capsule()
                                .fill(slot.part == busiest ? palette.primary : palette.primary.opacity(0.35))
                                .frame(width: max(4, proxy.size.width * Double(slot.chapters) / most))
                                .frame(maxHeight: .infinity)
                        }
                        .frame(height: 10)
                        Text("\(slot.chapters)")
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(minWidth: 24, alignment: .trailing)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(slot.part.name)
                    .accessibilityValue(AccessibilityText.count(slot.chapters, "chapter"))
                }
            }
            .themedCard()
        }
    }

    private var genres: some View {
        VStack(spacing: 10) {
            CardHeader("Top genres", systemImage: "theatermasks")
            VStack(alignment: .leading, spacing: 8) {
                Chart(recap.genres) { genre in
                    BarMark(
                        x: .value(recap.genresByTime ? "Time" : "Chapters", genreValue(genre)),
                        y: .value("Genre", genre.name)
                    )
                    .foregroundStyle(palette.primary.gradient)
                    .cornerRadius(5)
                    .annotation(position: .trailing, alignment: .leading) {
                        Text(genreLabel(genre)).font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                    }
                }
                .chartXAxis(.hidden)
                .chartYAxis {
                    AxisMarks { _ in AxisValueLabel().font(.caption) }
                }
                .frame(height: CGFloat(recap.genres.count) * barRowHeight + 8)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Top genres")
                .accessibilityValue(recap.genres.map { "\($0.name), \(genreLabel($0))" }.joined(separator: "; "))
            }
            .themedCard()
        }
    }

    private var newAndFinished: some View {
        VStack(spacing: 10) {
            CardHeader("New and finished", systemImage: "checkmark.seal")
            VStack(alignment: .leading, spacing: 14) {
                if !recap.newSeries.isEmpty {
                    seriesList(
                        "Started \(AccessibilityText.count(recap.newSeries.count, "new series", "new series"))",
                        systemImage: "sparkle",
                        color: .blue,
                        items: recap.newSeries.map {
                            ListedSeries(
                                id: $0.mangaID,
                                title: $0.title,
                                detail: AccessibilityText.count($0.chapters, "chapter")
                            )
                        }
                    )
                }
                if !recap.finished.isEmpty {
                    seriesList(
                        "Caught up on \(AccessibilityText.count(recap.finished.count, "series", "series"))",
                        systemImage: "checkmark.circle.fill",
                        color: .green,
                        items: recap.finished.map {
                            ListedSeries(
                                id: $0.mangaID,
                                title: $0.title,
                                detail: $0.completed ? "Completed" : "Caught up"
                            )
                        }
                    )
                }
            }
            .themedCard()
        }
    }

    private struct ListedSeries {
        let id: Int64
        let title: String
        let detail: String
    }

    private func seriesList(
        _ title: String,
        systemImage: String,
        color: Color,
        items: [ListedSeries]
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(title, systemImage: systemImage)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(color)
            ForEach(items.prefix(8), id: \.id) { item in
                Button {
                    navigate(.manga(id: item.id))
                } label: {
                    HStack(spacing: 10) {
                        CoverImage(
                            url: recap.manga[item.id]?.coverURL,
                            referer: recap.manga[item.id].flatMap { app.referer(sourceID: $0.source) },
                            cornerRadius: 4
                        )
                        .frame(width: 30)
                        Text(item.title).font(.subheadline).foregroundStyle(.primary).adaptiveLineLimit(1)
                        Spacer(minLength: 6)
                        Text(item.detail).font(.caption).foregroundStyle(.secondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
            }
            if items.count > 8 {
                Text("and \(items.count - 8) more").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var comparison: some View {
        let kind = recap.period.kind
        return VStack(spacing: 10) {
            CardHeader(
                recap.isInProgress ? "So far vs last \(kind.noun)" : "Vs last \(kind.noun)",
                systemImage: "arrow.left.arrow.right"
            )
            VStack(spacing: 10) {
                compareRow("Chapters", "\(recap.totals.chapters)", "\(recap.previous.chapters)", recap.chaptersChange)
                Divider()
                compareRow(
                    "Time read",
                    StatsView.duration(recap.totals.time),
                    StatsView.duration(recap.previous.time),
                    recap.timeChange
                )
                Divider()
                compareRow("Series", "\(recap.totals.series)", "\(recap.previous.series)", recap.seriesChange)
            }
            .themedCard()
        }
    }

    private func compareRow(_ title: String, _ value: String, _ previous: String, _ change: Double?) -> some View {
        HStack(spacing: 10) {
            Text(title).font(.subheadline)
            Spacer(minLength: 8)
            Text(previous).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
            Image(systemName: "arrow.right").font(.caption2).foregroundStyle(.tertiary)
            Text(value).font(.subheadline.weight(.semibold).monospacedDigit())
            Text(change.map(RecapFormat.change) ?? "new")
                .font(.caption.weight(.bold).monospacedDigit())
                .foregroundStyle(change.map(RecapFormat.changeColor) ?? .blue)
                .frame(minWidth: 52, alignment: .trailing)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(
            "\(value), last \(recap.period.kind.noun) \(previous)"
                + (change.map { ", " + RecapFormat.spokenChange($0, kind: recap.period.kind) } ?? "")
        )
    }

    // MARK: Text

    private func genreValue(_ genre: ReadingInsights.Genre) -> Double {
        recap.genresByTime ? Double(genre.time) / 60000 : Double(genre.chapters)
    }

    private func genreLabel(_ genre: ReadingInsights.Genre) -> String {
        recap.genresByTime ? StatsView.duration(genre.time) : AccessibilityText.count(genre.chapters, "chapter")
    }

    private var spokenDays: String {
        let read = recap.days.filter { $0.chapters > 0 }.sorted { $0.chapters > $1.chapters }
        return read.prefix(5).map {
            "\($0.date.formatted(.dateTime.weekday(.wide).day())), \(AccessibilityText.count($0.chapters, "chapter"))"
        }
        .joined(separator: "; ")
    }
}
