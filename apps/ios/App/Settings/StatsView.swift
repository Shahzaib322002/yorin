import Charts
import MangaData
import SwiftUI

/// The numbers behind the stats page, worked out from the library once it loads.
struct LibraryStatsSummary: Equatable {
    struct Slice: Identifiable, Equatable {
        let name: String
        let count: Int

        var id: String {
            name
        }
    }

    var series = 0
    var chapters = 0
    var read = 0
    var unread = 0
    var completedSeries = 0
    var inProgressSeries = 0
    var notStartedSeries = 0
    var byStatus: [Slice] = []
    var bySource: [Slice] = []
    var byCategory: [Slice] = []

    static let statusNames = [
        "Unknown", "Ongoing", "Completed", "Licensed", "Publishing finished", "Cancelled", "On hiatus",
    ]

    init() {}

    init(library: [LibraryManga], sourceNames: [Int64: String], categories: [CategoryRecord]) {
        series = library.count
        chapters = library.reduce(0) { $0 + $1.totalChapters }
        read = library.reduce(0) { $0 + $1.read }
        unread = library.reduce(0) { $0 + $1.unread }
        for item in library {
            if item.totalChapters > 0, item.read >= item.totalChapters {
                completedSeries += 1
            } else if item.read > 0 {
                inProgressSeries += 1
            } else {
                notStartedSeries += 1
            }
        }
        byStatus = Self.slices(Dictionary(grouping: library, by: \.manga.status).map { status, items in
            (Self.statusNames.indices.contains(status) ? Self.statusNames[status] : "Other", items.count)
        })
        bySource = Self.slices(Dictionary(grouping: library, by: \.manga.source).map { source, items in
            (sourceNames[source] ?? "Source \(source)", items.count)
        })
        let names = Dictionary(categories.compactMap { category in category.id.map { ($0, category.name) } }) { $1 }
        var perCategory: [String: Int] = [:]
        for item in library {
            let ids = item.categoryIDs.filter { names[$0] != nil }
            for name in ids.isEmpty ? ["Default"] : ids.compactMap({ names[$0] }) {
                perCategory[name, default: 0] += 1
            }
        }
        byCategory = Self.slices(perCategory.map { ($0.key, $0.value) })
    }

    var readFraction: Double {
        chapters > 0 ? Double(read) / Double(chapters) : 0
    }

    /// Largest first, ties by name, so charts are stable.
    private static func slices(_ pairs: [(String, Int)]) -> [Slice] {
        pairs.map { Slice(name: $0.0, count: $0.1) }.sorted {
            $0.count != $1.count ? $0.count > $1.count : $0.name < $1.name
        }
    }
}

/// J2K's Stats, redesigned: headline tiles, reading progress, and the library by status,
/// source, category and tracker, with charts.
struct StatsView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var palette
    @State private var summary = LibraryStatsSummary()
    @State private var stats = LibraryStats()
    @State private var downloadedSize: Int64?
    @State private var insights = ReadingInsights()
    @State private var loaded = false
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    /// A bar chart row's height, growing with the text size so the names fit.
    @ScaledMetric(relativeTo: .caption) private var barRowHeight: CGFloat = 34

    private static let chartColors: [Color] = [.blue, .orange, .green, .pink, .purple, .teal, .yellow, .red, .indigo]

    var body: some View {
        ScrollView {
            if loaded, summary.series == 0 {
                ContentUnavailableView(
                    "No stats yet",
                    systemImage: "chart.bar.xaxis",
                    description: Text("Add manga to your library to see stats about it.")
                )
                .padding(.top, 80)
            } else {
                VStack(spacing: 22) {
                    tiles
                    progressCard
                    if !summary.byStatus.isEmpty {
                        statusCard
                    }
                    if !summary.bySource.isEmpty {
                        barCard("By source", systemImage: "safari", slices: summary.bySource)
                    }
                    if summary.byCategory.count > 1 {
                        barCard("By category", systemImage: "folder", slices: summary.byCategory)
                    }
                    if !stats.trackerCounts.isEmpty {
                        trackersCard
                    }
                    if !insights.isEmpty {
                        RecapsEntryCard()
                    }
                    HabitStatsCards()
                    ReadingInsightsCards(insights: insights)
                }
                .padding(.horizontal)
                .padding(.vertical, 12)
                .redacted(reason: loaded ? [] : .placeholder)
            }
        }
        .themedBackground()
        .navigationTitle("Statistics")
        .task { await load() }
    }

    // MARK: Cards

    private var tiles: some View {
        // One column at accessibility text sizes, so the numbers and titles fit.
        let columns = dynamicTypeSize.isAccessibilitySize ? 1 : 2
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: columns), spacing: 12) {
            StatTile(title: "In library", value: "\(summary.series)", systemImage: "books.vertical.fill", color: .red)
            StatTile(
                title: "Chapters read",
                value: "\(summary.read)",
                systemImage: "checkmark.circle.fill",
                color: .green,
                detail: "of \(summary.chapters)"
            )
            StatTile(
                title: "Reading time",
                value: Self.duration(stats.readDuration),
                systemImage: "clock.fill",
                color: .blue
            )
            StatTile(
                title: "Unread",
                value: "\(summary.unread)",
                systemImage: "book.closed.fill",
                color: .orange
            )
            StatTile(
                title: "Tracked",
                value: "\(stats.trackedManga)",
                systemImage: "arrow.triangle.2.circlepath",
                color: .purple,
                detail: stats.meanScore.map { String(format: "Mean score %.1f", $0 / 10) }
            )
            StatTile(
                title: "Downloaded",
                value: downloadedSize.map(formattedSize) ?? "—",
                systemImage: "arrow.down.circle.fill",
                color: .teal
            )
        }
    }

    private var progressCard: some View {
        VStack(spacing: 10) {
            CardHeader("Reading progress", systemImage: "chart.pie")
            AdaptiveStack(spacing: 20) {
                ZStack {
                    Circle().stroke(palette.primary.opacity(0.15), lineWidth: 12)
                    Circle()
                        .trim(from: 0, to: summary.readFraction)
                        .stroke(palette.primary, style: StrokeStyle(lineWidth: 12, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    VStack(spacing: 0) {
                        Text(summary.readFraction, format: .percent.precision(.fractionLength(0)))
                            .font(.title3.weight(.bold).monospacedDigit())
                        Text("read").font(.caption2).foregroundStyle(.secondary)
                    }
                    // Drawn inside the ring, so it stops growing at the largest standard size.
                    .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                }
                .frame(width: 96, height: 96)
                .accessibilityElement(children: .combine)
                VStack(alignment: .leading, spacing: 10) {
                    legendRow("Finished", summary.completedSeries, color: .green)
                    legendRow("Reading", summary.inProgressSeries, color: palette.primary)
                    legendRow("Not started", summary.notStartedSeries, color: .secondary)
                }
                Spacer(minLength: 0)
            }
            .themedCard()
        }
    }

    private var statusCard: some View {
        VStack(spacing: 10) {
            CardHeader("By status", systemImage: "flag")
            VStack(spacing: 14) {
                Chart(summary.byStatus) { slice in
                    SectorMark(angle: .value("Series", slice.count), innerRadius: .ratio(0.62), angularInset: 1.5)
                        .cornerRadius(4)
                        .foregroundStyle(by: .value("Status", slice.name))
                }
                .chartForegroundStyleScale(domain: summary.byStatus.map(\.name), range: colors(summary.byStatus))
                .chartLegend(.hidden)
                .frame(height: 170)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Series by status")
                .accessibilityValue(Self.spokenSummary(summary.byStatus))
                VStack(spacing: 8) {
                    ForEach(Array(summary.byStatus.enumerated()), id: \.element.id) { index, slice in
                        legendRow(slice.name, slice.count, color: color(index))
                    }
                }
            }
            .themedCard()
        }
    }

    private func barCard(_ title: String, systemImage: String, slices: [LibraryStatsSummary.Slice]) -> some View {
        let shown = Array(slices.prefix(8))
        return VStack(spacing: 10) {
            CardHeader(title, systemImage: systemImage)
            Chart(shown) { slice in
                BarMark(x: .value("Series", slice.count), y: .value("Name", slice.name))
                    .foregroundStyle(palette.primary.gradient)
                    .cornerRadius(5)
                    .annotation(position: .trailing, alignment: .leading) {
                        Text("\(slice.count)").font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                    }
            }
            .chartXAxis(.hidden)
            .chartYAxis {
                AxisMarks { _ in
                    AxisValueLabel().font(.caption)
                }
            }
            .frame(height: CGFloat(shown.count) * barRowHeight + 8)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Series \(title.lowercased())")
            .accessibilityValue(Self.spokenSummary(shown))
            .themedCard()
        }
    }

    private var trackersCard: some View {
        VStack(spacing: 10) {
            CardHeader("By tracker", systemImage: "arrow.triangle.2.circlepath")
            VStack(spacing: 12) {
                ForEach(stats.trackerCounts.sorted { $0.key < $1.key }, id: \.key) { tracker, count in
                    HStack(spacing: 12) {
                        if let id = TrackerID(rawValue: tracker) {
                            TrackerLogo(tracker: id, size: 30)
                        }
                        Text(TrackerID(rawValue: tracker)?.name ?? "Tracker \(tracker)")
                        Spacer()
                        Text("\(count) series").font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                    }
                }
            }
            .themedCard()
        }
    }

    // MARK: Helpers

    private func legendRow(_ title: String, _ count: Int, color: Color) -> some View {
        HStack(spacing: 8) {
            Circle().fill(color).frame(width: 9, height: 9)
            Text(title).font(.subheadline)
            Spacer(minLength: 8)
            Text("\(count)").font(.subheadline.weight(.semibold).monospacedDigit())
        }
        .accessibilityElement(children: .combine)
    }

    private func color(_ index: Int) -> Color {
        Self.chartColors[index % Self.chartColors.count]
    }

    private func colors(_ slices: [LibraryStatsSummary.Slice]) -> [Color] {
        slices.indices.map(color)
    }

    private func load() async {
        let library = await (try? app.database.library()) ?? []
        let categories = await (try? app.database.categories()) ?? []
        var names: [Int64: String] = [:]
        for source in Set(library.map(\.manga.source)) {
            names[source] = await app.sourceName(id: source)
        }
        summary = LibraryStatsSummary(library: library, sourceNames: names, categories: categories)
        stats = await (try? app.database.libraryStats()) ?? LibraryStats()
        let sessions = await (try? app.database.readingSessions()) ?? []
        let calendar = Calendar.current
        // A long history is a lot of date maths; keep it off the main thread.
        insights = await Task.detached(priority: .userInitiated) {
            ReadingInsights(entries: sessions, now: Date(), calendar: calendar)
        }.value
        loaded = true
        let root = DownloadPaths.root()
        downloadedSize = await Task.detached {
            DownloadedLibrary.scan(root: root).reduce(0) { $0 + $1.size }
        }.value
    }

    /// A chart's numbers for VoiceOver: "Ongoing, 12 series; Completed, 3 series".
    static func spokenSummary(_ slices: [LibraryStatsSummary.Slice]) -> String {
        slices.map { "\($0.name), \(AccessibilityText.count($0.count, "series", "series"))" }
            .joined(separator: "; ")
    }

    static func duration(_ millis: Millis) -> String {
        guard millis >= 60000 else { return "0m" }
        let formatter = DateComponentsFormatter()
        formatter.allowedUnits = [.day, .hour, .minute]
        formatter.unitsStyle = .abbreviated
        formatter.maximumUnitCount = 2
        return formatter.string(from: Double(millis) / 1000) ?? "0m"
    }
}
