import MangaData
import SwiftUI

/// Today's reading near the top of Library and Recents: a ring (with a daily goal) or a book, "Today" over
/// the chapters read and the time spent, and the goal streak. Tapping it opens today's chapters in a sheet.
struct TodayPill: View {
    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase
    @State private var showingToday = false
    /// Active reading time today, from the reading clock.
    @State private var timeToday: Millis = 0
    private let store = HabitStore.shared
    private let settings = HabitSettings.shared
    private let plan = HabitPlan.shared

    var body: some View {
        // Read here so the pill follows the goal setting.
        let summary = store.summary()
        let queueMode = settings.queueMode
        let card = palette.card(dark: colorScheme == .dark)
        let accent = palette.readableAccent(on: card)
        let progress: Double? = queueMode ? plan.fraction : (summary.goal == nil ? nil : summary.progress)
        Button {
            showingToday = true
        } label: {
            HStack(spacing: 10) {
                badge(progress, accent: accent)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Today")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text(figures(summary, queueMode: queueMode))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.primary)
                        .monospacedDigit()
                        .contentTransition(.numericText())
                }
                if (queueMode || summary.goal != nil), plan.streak.current > 0 {
                    HStack(spacing: 3) {
                        Image(systemName: "flame.fill")
                        Text("\(plan.streak.current)").monospacedDigit()
                    }
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.orange.opacity(0.14), in: Capsule())
                    .padding(.leading, 4)
                }
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.tertiary)
                    .padding(.leading, 2)
            }
            .padding(.leading, 8)
            .padding(.trailing, 14)
            .padding(.vertical, 8)
            .background(card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(PressableStyle())
        .accessibilityLabel(queueMode ? Self.planAccessibilityText(plan) : Self.accessibilityText(summary, plan: plan))
        .accessibilityHint(queueMode ? "Shows today's plan" : "Shows today's chapters")
        .accessibilityIdentifier("today-pill")
        .animation(.snappy, value: summary)
        .animation(.snappy, value: plan.done)
        .animation(.snappy, value: timeToday)
        .sheet(isPresented: $showingToday) {
            NavigationStack {
                if queueMode {
                    BingeQueueView(todayList: true, inSheet: true)
                } else {
                    DayChaptersView(day: .now, inSheet: true)
                }
            }
            .presentationDetents([.medium, .large])
        }
        .task(id: scenePhase) {
            if scenePhase == .active {
                await store.refresh(database: app.database)
                await plan.refresh(app: app)
                let key = ReadingDay.key(.now, calendar: .current)
                timeToday = await (try? app.database.readingTimes(since: key))?[key] ?? 0
            }
        }
    }

    /// "3 chapters · 24m", "7/10 chapters · 1h 5m", or "Nothing yet" before the first chapter.
    private func figures(_ summary: HabitSummary, queueMode: Bool) -> String {
        let chapters = if queueMode {
            "\(plan.done)/\(plan.target) chapters"
        } else if let goal = summary.goal {
            "\(summary.today)/\(goal) chapters"
        } else if summary.today > 0 {
            AccessibilityText.count(summary.today, "chapter")
        } else {
            "Nothing yet"
        }
        guard timeToday >= 60000 else { return chapters }
        return chapters + " · " + SeriesReadingStats.durationText(TimeInterval(timeToday) / 1000)
    }

    /// The goal ring with a book inside, or the book alone without a goal.
    private func badge(_ progress: Double?, accent: Color) -> some View {
        ZStack {
            Circle().fill(accent.opacity(0.14))
            if let progress {
                ring(progress, accent: accent)
                    .padding(3)
            }
            Image(systemName: progress.map { $0 >= 1 } == true ? "checkmark" : "book.fill")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(progress.map { $0 >= 1 } == true ? Color.orange : accent)
        }
        .frame(width: 34, height: 34)
    }

    private func ring(_ progress: Double, accent: Color) -> some View {
        ZStack {
            Circle().stroke(accent.opacity(0.2), lineWidth: 3)
            Circle()
                .trim(from: 0, to: progress)
                .stroke(progress >= 1 ? Color.orange : accent, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
    }

    static func accessibilityText(_ summary: HabitSummary, plan: HabitPlan) -> String {
        var text = AccessibilityText.count(summary.today, "chapter") + " read today"
        if let goal = summary.goal {
            text += ", goal \(goal)"
            text += streakText(plan)
        }
        return text
    }

    static func planAccessibilityText(_ plan: HabitPlan) -> String {
        "\(plan.done) of \(AccessibilityText.count(plan.target, "chapter")) in today's plan" + streakText(plan)
    }

    private static func streakText(_ plan: HabitPlan) -> String {
        guard plan.streak.current > 0 else { return "" }
        return ", \(AccessibilityText.count(plan.streak.current, "day")) streak, best \(plan.streak.longest)"
    }
}

/// One day's finished chapters, grouped by series, with the time each was finished and the
/// day's reading time. The "today" sheet, and a page from the heatmap and Siri.
struct DayChaptersView: View {
    let day: Date
    var inSheet = false

    @Environment(AppModel.self) private var app
    @Environment(\.navigate) private var navigate
    @Environment(\.dismiss) private var dismiss
    @State private var groups: [SeriesGroup] = []
    @State private var time: Millis = 0
    @State private var loaded = false

    struct SeriesGroup: Identifiable, Equatable {
        let mangaID: Int64
        let title: String
        var chapters: [ChapterFinish]

        var id: Int64 {
            mangaID
        }
    }

    var body: some View {
        List {
            if loaded, groups.isEmpty {
                ContentUnavailableView(
                    "No chapters finished",
                    systemImage: "book.closed",
                    description: Text("Chapters count when you read to the last page or mark them read.")
                )
                .listRowBackground(Color.clear)
            } else {
                Section {
                    HStack {
                        Label(
                            AccessibilityText.count(groups.reduce(0) { $0 + $1.chapters.count }, "chapter"),
                            systemImage: "book"
                        )
                        Spacer()
                        Label(StatsView.duration(time), systemImage: "clock")
                            .foregroundStyle(.secondary)
                    }
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                }
                .themedRows()
                ForEach(groups) { group in
                    Section {
                        ForEach(group.chapters) { finish in
                            Button {
                                open(group.mangaID)
                            } label: {
                                row(finish)
                            }
                            .foregroundStyle(Color.primary)
                        }
                    } header: {
                        Text(group.title)
                    }
                    .themedRows()
                }
            }
        }
        .themedBackground()
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if inSheet {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .task { await load() }
    }

    private var title: String {
        let calendar = Calendar.current
        if calendar.isDateInToday(day) {
            return "Today"
        }
        if calendar.isDateInYesterday(day) {
            return "Yesterday"
        }
        return day.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())
    }

    private func row(_ finish: ChapterFinish) -> some View {
        HStack {
            Text(Self.chapterTitle(finish)).lineLimit(1)
            Spacer()
            Text(ReadingActivity.date(finish.finishedAt).formatted(date: .omitted, time: .shortened))
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(.secondary)
        }
    }

    static func chapterTitle(_ finish: ChapterFinish) -> String {
        if let name = finish.chapterName, !name.isEmpty {
            return name
        }
        if let number = finish.chapterNumber, number >= 0 {
            return "Chapter \(ChapterNumberText.format(number))"
        }
        return "Chapter"
    }

    /// Series in the order they were first read that day, chapters in reading order.
    static func groups(_ finishes: [ChapterFinish]) -> [SeriesGroup] {
        var groups: [SeriesGroup] = []
        var index: [Int64: Int] = [:]
        for finish in finishes.sorted(by: { $0.finishedAt < $1.finishedAt }) {
            if let position = index[finish.mangaID] {
                groups[position].chapters.append(finish)
            } else {
                index[finish.mangaID] = groups.count
                groups.append(SeriesGroup(mangaID: finish.mangaID, title: finish.mangaTitle, chapters: [finish]))
            }
        }
        return groups
    }

    private func open(_ mangaID: Int64) {
        if inSheet {
            dismiss()
        }
        navigate(.manga(id: mangaID))
    }

    private func load() async {
        let calendar = Calendar.current
        let range = ReadingDay.range(of: day, calendar: calendar)
        let finishes = await (try? app.database.chapterFinishes(from: range.start, to: range.end)) ?? []
        let key = ReadingDay.key(day, calendar: calendar)
        time = await (try? app.database.readingTimes(since: key))?[key] ?? 0
        groups = Self.groups(finishes)
        loaded = true
    }
}
