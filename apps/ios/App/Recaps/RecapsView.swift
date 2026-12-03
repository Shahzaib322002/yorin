import MangaData
import SwiftUI

extension RecapLibrary {
    /// The whole history from the database, indexed off the main thread.
    static func load(database: AppDatabase, calendar: Calendar = RecapPeriod.calendar()) async -> RecapLibrary {
        let entries = await (try? database.readingSessions()) ?? []
        let series = await (try? database.recapSeries()) ?? [:]
        return await Task.detached(priority: .userInitiated) {
            RecapLibrary(entries: entries, series: series, calendar: calendar)
        }.value
    }
}

/// Text shared by the recap screens and the share image.
@MainActor
enum RecapFormat {
    /// "▲ 12%", "▼ 8%", or "=" for no change.
    static func change(_ fraction: Double) -> String {
        let percent = Int((abs(fraction) * 100).rounded())
        guard percent > 0 else { return "= 0%" }
        return fraction > 0 ? "▲ \(percent)%" : "▼ \(percent)%"
    }

    static func spokenChange(_ fraction: Double, kind: RecapPeriod.Kind) -> String {
        let percent = Int((abs(fraction) * 100).rounded())
        guard percent > 0 else { return "same as last \(kind.noun)" }
        return "\(fraction > 0 ? "up" : "down") \(percent)% on last \(kind.noun)"
    }

    static func changeColor(_ fraction: Double) -> Color {
        fraction > 0.005 ? .green : fraction < -0.005 ? .orange : .secondary
    }

    /// "42 chapters · 3h 10m · 5 series".
    static func summary(_ totals: RecapTotals) -> String {
        var parts = [AccessibilityText.count(totals.chapters, "chapter")]
        if totals.time >= 60000 {
            parts.append(StatsView.duration(totals.time))
        }
        parts.append(AccessibilityText.count(totals.series, "series", "series"))
        return parts.joined(separator: " · ")
    }
}

/// Reading recaps: this week and month so far at the top, then every past week or month with
/// reading, grouped by month (weeks) or year (months). Each opens its full recap.
struct RecapsView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var palette
    @AppStorage("recaps_kind") private var kind: RecapPeriod.Kind = .week
    @State private var library: RecapLibrary?
    @State private var current: [Recap] = []

    private let calendar = RecapPeriod.calendar()

    var body: some View {
        ScrollView {
            if let library, library.isEmpty {
                ContentUnavailableView(
                    "No recaps yet",
                    systemImage: "sparkles",
                    description: Text("Read a few chapters and your weekly and monthly recaps show up here.")
                )
                .padding(.top, 80)
            } else {
                VStack(spacing: 22) {
                    inProgress
                    Picker("Recaps", selection: $kind) {
                        Text("Weeks").tag(RecapPeriod.Kind.week)
                        Text("Months").tag(RecapPeriod.Kind.month)
                    }
                    .pickerStyle(.segmented)
                    history
                }
                .padding(.horizontal)
                .padding(.vertical, 12)
                .readableContentWidth()
                .redacted(reason: library == nil ? .placeholder : [])
            }
        }
        .themedBackground()
        .navigationTitle("Recaps")
        .task { await load() }
    }

    // MARK: Sections

    private var inProgress: some View {
        VStack(spacing: 10) {
            CardHeader("In progress", systemImage: "hourglass")
            AdaptiveStack(verticalAlignment: .top, spacing: 12) {
                ForEach(current, id: \.period) { recap in
                    NavigationLink(value: Route.recap(recap.period)) {
                        CurrentRecapTile(recap: recap)
                    }
                    .buttonStyle(PressableStyle())
                }
            }
        }
    }

    @ViewBuilder
    private var history: some View {
        let groups = groups()
        if groups.isEmpty {
            Text("Past \(kind.noun)s with reading appear here once they end.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .themedCard()
        }
        ForEach(groups, id: \.title) { group in
            let most = max(group.periods.map { library?.totals(for: $0).chapters ?? 0 }.max() ?? 1, 1)
            VStack(spacing: 10) {
                CardHeader(group.title)
                VStack(spacing: 0) {
                    ForEach(Array(group.periods.enumerated()), id: \.element) { index, period in
                        if index > 0 {
                            Divider().padding(.leading, 16)
                        }
                        NavigationLink(value: Route.recap(period)) {
                            row(period, most: most)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("recap-history-row")
                    }
                }
                .themedCard(padding: 0)
            }
        }
    }

    private func row(_ period: RecapPeriod, most: Int) -> some View {
        let totals = library?.totals(for: period) ?? RecapTotals()
        let previous = period.previous(calendar: calendar).flatMap { library?.totals(for: $0) } ?? RecapTotals()
        let change = Recap.change(totals.chapters, previous.chapters)
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 5) {
                Text(period.relativeTitle(calendar: calendar))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                Text(RecapFormat.summary(totals))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .adaptiveLineLimit(1)
                GeometryReader { proxy in
                    Capsule().fill(palette.primary.opacity(0.75))
                        .frame(width: max(6, proxy.size.width * Double(totals.chapters) / Double(most)))
                }
                .frame(height: 5)
                .accessibilityHidden(true)
            }
            Spacer(minLength: 8)
            if let change {
                Text(RecapFormat.change(change))
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(RecapFormat.changeColor(change))
            }
            Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityValue(change.map { RecapFormat.spokenChange($0, kind: period.kind) } ?? "")
    }

    // MARK: Data

    private struct Group {
        let title: String
        let periods: [RecapPeriod]
    }

    /// Past periods of the picked kind, newest first, grouped by month (weeks, by the month
    /// their Thursday falls in, as ISO weeks belong to years) or by year (months).
    private func groups() -> [Group] {
        guard let library else { return [] }
        let now = Date.now
        let past = library.periods(kind).filter { $0.hasEnded(at: now) }
        var groups: [Group] = []
        for period in past {
            let title: String
            switch kind {
            case .week:
                let thursday = calendar.date(byAdding: .day, value: 3, to: period.start) ?? period.start
                title = RecapPeriod.format(thursday, .dateTime.month(.wide).year(), calendar: calendar)
            case .month:
                title = String(calendar.component(.year, from: period.start))
            }
            if groups.last?.title == title {
                groups[groups.count - 1] = Group(title: title, periods: groups[groups.count - 1].periods + [period])
            } else {
                groups.append(Group(title: title, periods: [period]))
            }
        }
        return groups
    }

    private func load() async {
        let library = await RecapLibrary.load(database: app.database, calendar: calendar)
        let now = Date.now
        current = RecapPeriod.Kind.allCases.compactMap { RecapPeriod($0, containing: now, calendar: calendar) }
            .map { library.recap(for: $0, now: now) }
        self.library = library
    }
}

/// This week or month so far: chapters, time, the change on last time, and a bar per day.
private struct CurrentRecapTile: View {
    let recap: Recap

    @Environment(\.palette) private var palette

    var body: some View {
        let kind = recap.period.kind
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("This \(kind.noun)").font(.subheadline.weight(.semibold))
                Spacer()
                Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(.tertiary)
            }
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text("\(recap.totals.chapters)").font(.title.weight(.bold).monospacedDigit())
                Text(recap.totals.chapters == 1 ? "chapter" : "chapters").font(.subheadline).foregroundStyle(.secondary)
            }
            HStack(spacing: 6) {
                Text(StatsView.duration(recap.totals.time))
                if let change = recap.badge(recap.chaptersChange) {
                    Text(RecapFormat.change(change)).foregroundStyle(RecapFormat.changeColor(change))
                }
            }
            .font(.caption.weight(.medium).monospacedDigit())
            .foregroundStyle(.secondary)
            RecapDayBars(days: recap.days, tint: palette.primary, height: 34)
        }
        .foregroundStyle(.primary)
        .themedCard(padding: 14)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("This \(kind.noun) so far")
        .accessibilityValue(RecapFormat.summary(recap.totals))
    }
}

/// A small bar per day, empty days as stubs; for tiles, where a chart's axes would crowd.
struct RecapDayBars: View {
    let days: [Recap.Day]
    let tint: Color
    var height: CGFloat = 40

    var body: some View {
        let most = Double(max(days.map(\.chapters).max() ?? 0, 1))
        HStack(alignment: .bottom, spacing: days.count > 10 ? 1.5 : 4) {
            ForEach(days) { day in
                RoundedRectangle(cornerRadius: days.count > 10 ? 1.5 : 3, style: .continuous)
                    .fill(day.chapters > 0 ? tint : tint.opacity(0.15))
                    .frame(height: max(4, height * Double(day.chapters) / most))
                    .frame(maxWidth: days.count > 10 ? .infinity : 14)
                    .frame(maxWidth: .infinity)
            }
        }
        .frame(height: height, alignment: .bottom)
        .accessibilityHidden(true)
    }
}
