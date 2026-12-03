import MangaData
import SwiftUI

/// The details page's reading stats line ("3h 20m read · 2.5 chapters a day"), shown once the
/// series has been read; tapping it opens the full stats.
struct SeriesStatsRow: View {
    let manga: MangaRecord
    /// The chapters the page shows (excluded scanlators already left out).
    let chapters: [ChapterRecord]

    @Environment(AppModel.self) private var app
    @State private var stats: SeriesReadingStats?
    @State private var showingStats = false

    var body: some View {
        Group {
            if let stats, stats.hasHistory {
                Button {
                    showingStats = true
                } label: {
                    HStack(spacing: 6) {
                        Label(stats.summary, systemImage: "chart.bar.xaxis")
                        Image(systemName: "chevron.right").font(.caption2.weight(.semibold))
                            .accessibilityHidden(true)
                        Spacer(minLength: 0)
                    }
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Shows your reading stats for this series")
                .accessibilityIdentifier("series-stats")
                .padding(.horizontal, 20)
                .padding(.bottom, 6)
                .listRowInsets(EdgeInsets())
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
                .sheet(isPresented: $showingStats) {
                    SeriesStatsSheet(title: manga.title, stats: stats)
                        .presentationDetents([.medium, .large])
                }
            }
        }
        .task(id: reloadKey) { await load() }
    }

    private var unread: Int {
        chapters.count(where: { !$0.read })
    }

    /// Reloads when chapters are read or arrive.
    private var reloadKey: [Int] {
        [chapters.count, unread]
    }

    private func load() async {
        guard let id = manga.id,
              let record = try? await app.database.seriesReadingRecord(mangaID: id) else { return }
        let fresh = SeriesReadingStats(record: record, unread: unread)
        if fresh != stats {
            stats = fresh
        }
    }
}

/// Everything about how the series was read.
struct SeriesStatsSheet: View {
    let title: String
    let stats: SeriesReadingStats

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text(stats.paceText).font(.headline)
                    if let days = stats.daysToFinish, days > 0,
                       let date = Calendar.current.date(byAdding: .day, value: days, to: .now) {
                        LabeledContent("Around", value: date.formatted(date: .abbreviated, time: .omitted))
                    }
                } footer: {
                    Text("The pace is the chapters you finished per day, from your first read to your latest.")
                }
                Section {
                    LabeledContent("Time read", value: SeriesReadingStats.durationText(stats.timeRead))
                    LabeledContent("Chapters finished", value: "\(stats.chaptersFinished)")
                    LabeledContent(
                        "Chapters a day",
                        value: stats.chaptersPerDay.map(SeriesReadingStats.rateText) ?? "–"
                    )
                    LabeledContent("Days read", value: "\(stats.readingDays)")
                    LabeledContent("Unread", value: "\(stats.unread)")
                }
                Section {
                    if let started = stats.started {
                        LabeledContent("Started", value: started.formatted(date: .abbreviated, time: .omitted))
                    }
                    if let lastRead = stats.lastRead {
                        LabeledContent("Last read", value: lastRead.formatted(.relative(presentation: .named)))
                    }
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}
