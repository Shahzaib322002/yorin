import MangaCore
import MangaData
import SwiftUI

/// A series personal data names, found in the database: library series with their counts,
/// others (queued or listed from a source) with the stored manga only.
struct ResolvedSeries: Identifiable, Equatable {
    let key: SeriesKey
    let manga: MangaRecord
    /// Unread chapters, when the series is in the library.
    var unread: Int?

    var id: SeriesKey {
        key
    }

    /// Looks up `keys` in the library, then the database; unknown ones are left out.
    static func load(_ keys: [SeriesKey], app: AppModel) async -> [SeriesKey: ResolvedSeries] {
        guard !keys.isEmpty else { return [:] }
        let library = await (try? app.database.library()) ?? []
        var found: [SeriesKey: ResolvedSeries] = [:]
        for item in library {
            let key = SeriesKey(item.manga)
            found[key] = ResolvedSeries(key: key, manga: item.manga, unread: item.unread)
        }
        for key in Set(keys) where found[key] == nil {
            guard let source = key.source, let url = key.url,
                  let manga = try? await app.database.manga(url: url, source: source) else { continue }
            found[key] = ResolvedSeries(key: key, manga: manga)
        }
        return found
    }

    var subtitle: String? {
        unread.map { $0 == 0 ? "All caught up" : $0 == 1 ? "1 unread" : "\($0) unread" }
    }
}

/// The binge queue: series lined up to read next, in the reader's order. Drag to reorder,
/// swipe to take one out. Finishing a series offers the next one here. With the goal built from the queue
/// (`docs/reading-plan.md`) it also holds each series' chapters a day, today's total and the streak; opened from the
/// Today pill (`todayList`) it is today's list: each row opens that series at its next chapter.
struct BingeQueueView: View {
    var todayList = false
    var inSheet = false

    @Environment(AppModel.self) private var app
    @Environment(\.navigate) private var navigate
    @Environment(\.dismiss) private var dismiss
    @State private var resolved: [SeriesKey: ResolvedSeries] = [:]
    private let plan = HabitPlan.shared
    private let settings = HabitSettings.shared

    private var store: PersonalStore {
        .shared
    }

    private var planMode: Bool {
        settings.queueMode
    }

    /// The queued library series, in queue order.
    static func queued(_ queue: [SeriesKey], items: [LibraryManga]) -> [LibraryManga] {
        let byKey = Dictionary(items.map { (SeriesKey($0.manga), $0) }) { first, _ in first }
        return queue.compactMap { byKey[$0] }
    }

    private var footerText: String {
        if planMode {
            return "Set chapters a day on each series. Only those chapters count towards today's goal, "
                + "each towards its own series. A series with nothing left to read is skipped."
        }
        return "Add series from their page or by holding a cover in the library. When you finish a "
            + "series, the reader offers the next one with chapters left."
    }

    /// The rows shown: the whole queue, or in today's list the series in today's plan.
    private var keys: [SeriesKey] {
        guard todayList, planMode else { return store.queue }
        return plan.rows.map(\.key)
    }

    var body: some View {
        List {
            if planMode, !store.queue.isEmpty {
                Section { header }
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
            }
            Section {
                ForEach(Array(keys.enumerated()), id: \.element) { index, key in
                    row(key, number: index + 1)
                }
                .onMove { store.moveQueue(from: $0, to: $1) }
                .onDelete { offsets in
                    for key in offsets.map({ keys[$0] }) {
                        store.removeFromQueue(key)
                    }
                }
                .moveDisabled(todayList && planMode)
            } footer: {
                Text(footerText)
            }
            .themedRows()
        }
        .overlay {
            if keys.isEmpty {
                ContentUnavailableView(
                    todayList ? "Nothing left today" : "Nothing queued",
                    systemImage: "text.line.first.and.arrowtriangle.forward",
                    description: Text(todayList
                        ? "Every series in today's plan is read or has nothing left."
                        : "Line up series to binge, one after another.")
                )
            }
        }
        .navigationTitle(todayList ? "Today's plan" : "Binge queue")
        .navigationBarTitleDisplayMode(.inline)
        .themedBackground()
        .toolbar {
            if !store.queue.isEmpty, !todayList {
                ToolbarItem(placement: .primaryAction) { EditButton() }
            }
            if inSheet {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
            }
        }
        .task(id: store.queue) { resolved = await ResolvedSeries.load(store.queue, app: app) }
        .task(id: store.dailyCounts) {
            await HabitStore.shared.refresh(database: app.database)
            await plan.refresh(app: app)
        }
    }

    // MARK: Header

    /// "Today 14 / 24 · 12 days (best 30)" over a bar.
    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("Today").font(.subheadline).foregroundStyle(.secondary)
                Text(plan.todayText).font(.title3.weight(.bold).monospacedDigit())
                Spacer()
                if plan.streak.current > 0 || plan.streak.longest > 0 {
                    Label("\(plan.streakText) (best \(plan.streak.longest))", systemImage: "flame.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.orange)
                }
            }
            ProgressView(value: plan.fraction)
                .tint(plan.goalMet ? .orange : .accentColor)
        }
        .themedCard(padding: 14)
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            "Today \(plan.done) of \(plan.target) chapters. \(plan.streakText) streak, best \(plan.streak.longest)"
        )
        .accessibilityIdentifier("queue-header")
    }

    // MARK: Rows

    @ViewBuilder
    private func row(_ key: SeriesKey, number: Int) -> some View {
        if let series = resolved[key] {
            let planRow = plan.row(for: key)
            HStack(spacing: 8) {
                Text("\(number)").font(.footnote.monospacedDigit()).foregroundStyle(.secondary).frame(minWidth: 14)
                    .accessibilityHidden(true)
                Button {
                    open(series, planRow: planRow)
                } label: {
                    MangaListRow(
                        title: series.manga.displayTitle,
                        coverURL: series.manga.coverURL,
                        referer: app.referer(sourceID: series.manga.source),
                        subtitle: subtitle(series, planRow: planRow)
                    )
                }
                .buttonStyle(.borderless)
                .foregroundStyle(Color.primary)
                if planMode, !todayList {
                    DailyCountStepper(
                        count: store.dailyCount(key),
                        title: series.manga.displayTitle
                    ) { store.setDailyCount($0, for: key) }
                }
            }
        } else {
            Text("Series not found").foregroundStyle(.secondary)
        }
    }

    private func subtitle(_ series: ResolvedSeries, planRow: PlanRow?) -> String? {
        guard planMode else { return series.subtitle }
        guard let planRow else {
            if plan.skipped.contains(series.key) {
                return "Nothing left to read"
            }
            return store.dailyCount(series.key) == nil ? "Not in today's plan" : series.subtitle
        }
        return "\(planRow.done) / \(planRow.target) today" + (planRow.finished ? " ✓" : "")
    }

    private func open(_ series: ResolvedSeries, planRow: PlanRow?) {
        guard let mangaID = series.manga.id else { return }
        if inSheet {
            dismiss()
        }
        if todayList, let chapterID = planRow?.nextChapterID {
            navigate(.reader(mangaID: mangaID, chapterID: chapterID))
        } else {
            navigate(.manga(id: mangaID))
        }
    }
}

/// Chapters a day for a queued series: 1 to 20, or none (not in today's plan).
struct DailyCountStepper: View {
    let count: Int?
    let title: String
    let onChange: (Int?) -> Void

    var body: some View {
        HStack(spacing: 2) {
            Button {
                guard let count else { return }
                onChange(count > ReadingPlan.countRange.lowerBound ? count - 1 : nil)
            } label: {
                Image(systemName: "minus.circle").imageScale(.large).frame(minWidth: 32, minHeight: 36)
            }
            .disabled(count == nil)
            .accessibilityLabel("Fewer chapters a day for \(title)")
            if let count {
                Text("\(count)").font(.subheadline.weight(.semibold).monospacedDigit()).frame(minWidth: 22)
                    .accessibilityLabel("\(count) chapters a day")
            }
            Button {
                onChange(min((count ?? 0) + 1, ReadingPlan.countRange.upperBound))
            } label: {
                Image(systemName: "plus.circle").imageScale(.large).frame(minWidth: 32, minHeight: 36)
            }
            .disabled(count == ReadingPlan.countRange.upperBound)
            .accessibilityLabel("More chapters a day for \(title)")
        }
        .buttonStyle(.borderless)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("daily-count-stepper")
    }
}

/// At the end of a series' last chapter: the next queued series with chapters left, opened at
/// its next chapter.
struct QueueNextOffer: View {
    let manga: MangaRecord?

    @Environment(AppModel.self) private var app
    @Environment(\.navigate) private var navigate
    @State private var next: (manga: MangaRecord, chapter: ChapterRecord)?

    var body: some View {
        Group {
            if let next, let mangaID = next.manga.id, let chapterID = next.chapter.id {
                Button {
                    Haptics.play(.press)
                    navigate(.reader(mangaID: mangaID, chapterID: chapterID))
                } label: {
                    Label("Next in queue: \(next.manga.displayTitle)", systemImage: "play.fill")
                        .lineLimit(1)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .accessibilityIdentifier("queue-next")
            }
        }
        .task(id: manga?.id) { await load() }
    }

    private func load() async {
        guard let manga else { return }
        let queue = PersonalStore.shared.queue
        let current = SeriesKey(manga)
        guard queue.contains(where: { $0 != current }) else { return }
        // Each queued series' next chapter, worked out before choosing.
        var chapters: [SeriesKey: (MangaRecord, ChapterRecord)] = [:]
        for key in queue where key != current {
            guard let source = key.source, let url = key.url,
                  let found = try? await app.database.manga(url: url, source: source), let id = found.id,
                  let stored = try? await app.database.chapters(mangaID: id),
                  case let list = ScanlatorFilter.visible(stored, manga: found),
                  let chapter = UpNextLogic.nextChapter(in: list) else { continue }
            chapters[key] = (found, chapter)
        }
        if let key = BingeQueueLogic.next(after: current, in: queue, hasChaptersLeft: { chapters[$0] != nil }),
           let found = chapters[key] {
            next = (found.0, found.1)
        }
    }
}
