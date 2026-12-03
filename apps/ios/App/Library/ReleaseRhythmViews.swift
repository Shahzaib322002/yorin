import MangaData
import SwiftUI

/// The details page's release rhythm line ("Usually updates on Tuesdays"), under the header.
/// Finished series and ones with too few chapters show nothing.
struct ReleaseRhythmRow: View {
    let manga: MangaRecord
    let chapters: [ChapterRecord]

    @Environment(\.palette) private var palette

    var body: some View {
        if let rhythm, let summary = rhythm.summary {
            Label(summary, systemImage: rhythm.systemImage)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 20)
                .padding(.bottom, 6)
                .listRowInsets(EdgeInsets())
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
                .accessibilityIdentifier("release-rhythm")
        }
    }

    private var rhythm: ReleaseRhythm? {
        UpcomingLogic.isFinished(manga) ? nil : ReleaseRhythmLogic.infer(chapters, now: .now)
    }
}

enum UpcomingLogic {
    /// One day of the upcoming calendar.
    struct Day: Identifiable, Equatable {
        let date: Date
        var entries: [Entry]
        var id: Date {
            date
        }
    }

    struct Entry: Identifiable, Equatable {
        let manga: MangaRecord
        let rhythm: ReleaseRhythm
        let confidence: Double
        var id: Int64 {
            manga.id ?? 0
        }
    }

    /// Completed, finished or cancelled at the source: nothing more is coming.
    static func isFinished(_ manga: MangaRecord) -> Bool {
        [2, 4, 5].contains(manga.status)
    }

    /// Today and the next `count - 1` days, each with the series likely to release then, most
    /// likely first.
    static func days(
        _ items: [LibraryManga],
        chapters: [Int64: [ChapterRecord]],
        now: Millis,
        count: Int = 7,
        calendar: Calendar = .current
    ) -> [Day] {
        let today = calendar.startOfDay(for: ReleaseRhythmLogic.date(now))
        var days = (0 ..< count).compactMap { offset in
            calendar.date(byAdding: .day, value: offset, to: today).map { Day(date: $0, entries: []) }
        }
        for item in items where !isFinished(item.manga) {
            let dates = ReleaseRhythmLogic.releaseDates(chapters[item.id] ?? [])
            guard let last = dates.max() else { continue }
            let rhythm = ReleaseRhythmLogic.infer(dates: dates, now: now, calendar: calendar)
            let expected = ReleaseRhythmLogic.expected(
                mangaID: item.id, rhythm: rhythm, lastRelease: last, now: now, days: count, calendar: calendar
            )
            for guess in expected {
                if let index = days.firstIndex(where: { $0.date == guess.day }) {
                    days[index].entries.append(Entry(manga: item.manga, rhythm: rhythm, confidence: guess.confidence))
                }
            }
        }
        for index in days.indices {
            days[index].entries.sort {
                $0.confidence != $1.confidence
                    ? $0.confidence > $1.confidence
                    : $0.manga.title.localizedCaseInsensitiveCompare($1.manga.title) == .orderedAscending
            }
        }
        return days
    }
}

/// The week ahead: library series likely to get a chapter on each of the next seven days, from
/// their release rhythm. Reached from the library update menu (Library and Updates).
struct UpcomingView: View {
    @Environment(AppModel.self) private var app
    @State private var days: [UpcomingLogic.Day] = []
    @State private var loaded = false

    var body: some View {
        List {
            if loaded {
                ForEach(days) { day in
                    Section {
                        if day.entries.isEmpty {
                            Text("Nothing expected").foregroundStyle(.secondary)
                        }
                        ForEach(day.entries) { entry in
                            NavigationLink(value: Route.manga(id: entry.id)) { row(entry) }
                        }
                    } header: {
                        Text(title(day.date))
                    }
                    .themedRows()
                }
                Section {} footer: {
                    Text("Guessed from when each series' chapters came out. Finished series, ones on hiatus "
                        + "and ones with only a few chapters aren't shown.")
                }
            } else {
                ProgressView().frame(maxWidth: .infinity).listRowBackground(Color.clear)
            }
        }
        .navigationTitle("Upcoming")
        .themedBackground()
        .task { await load() }
        .refreshable { await load() }
    }

    private func row(_ entry: UpcomingLogic.Entry) -> some View {
        HStack(spacing: 12) {
            CoverImage(url: entry.manga.coverURL, referer: app.referer(sourceID: entry.manga.source))
                .frame(width: 40)
            VStack(alignment: .leading, spacing: 3) {
                Text(entry.manga.displayTitle).font(.subheadline.weight(.semibold)).lineLimit(2)
                if let summary = entry.rhythm.summary {
                    Text(summary).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            ConfidenceChip(confidence: entry.confidence)
        }
        .accessibilityElement(children: .combine)
    }

    private func title(_ date: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) {
            return "Today"
        }
        if calendar.isDateInTomorrow(date) {
            return "Tomorrow"
        }
        return date.formatted(.dateTime.weekday(.wide).day().month())
    }

    private func load() async {
        let items = await (try? app.database.library()) ?? []
        let chapters = await (try? app.database.chapters(mangaIDs: items.map(\.id))) ?? [:]
        let now = Millis.now
        let computed = await Task.detached { UpcomingLogic.days(items, chapters: chapters, now: now) }.value
        withAnimation(.snappy) {
            days = computed
            loaded = true
        }
    }
}

/// How sure a guess is, as a small tinted capsule.
struct ConfidenceChip: View {
    let confidence: Double

    var body: some View {
        let color: Color = confidence >= 0.8 ? .green : confidence >= 0.6 ? .teal : .orange
        Text(ReleaseRhythmLogic.confidenceTitle(confidence))
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .foregroundStyle(color)
            .background(color.opacity(0.14), in: Capsule())
    }
}
