import MangaData
import SwiftUI

/// "📖 3 today" near the top of Library and Recents, or with a daily goal, a ring "7/10" and the
/// goal streak. Tapping it opens today's chapters in a sheet.
struct TodayPill: View {
    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase
    @State private var showingToday = false
    private let store = HabitStore.shared
    private let settings = HabitSettings.shared

    var body: some View {
        // Read here so the pill follows the goal setting.
        let summary = store.summary()
        let card = palette.card(dark: colorScheme == .dark)
        let accent = palette.readableAccent(on: card)
        Button {
            showingToday = true
        } label: {
            HStack(spacing: 8) {
                if let goal = summary.goal {
                    ring(summary.progress, accent: accent)
                    Text("\(summary.today)/\(goal)").monospacedDigit()
                    if summary.goalStreak > 0 {
                        Text("🔥 \(summary.goalStreak)").monospacedDigit()
                    }
                } else {
                    Text("📖 \(summary.today) today").monospacedDigit()
                }
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Color.primary)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(card, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(PressableStyle())
        .accessibilityLabel(Self.accessibilityText(summary))
        .accessibilityHint("Shows today's chapters")
        .accessibilityIdentifier("today-pill")
        .animation(.snappy, value: summary)
        .sheet(isPresented: $showingToday) {
            NavigationStack {
                DayChaptersView(day: .now, inSheet: true)
            }
            .presentationDetents([.medium, .large])
        }
        .task(id: scenePhase) {
            if scenePhase == .active {
                await store.refresh(database: app.database)
            }
        }
    }

    private func ring(_ progress: Double, accent: Color) -> some View {
        ZStack {
            Circle().stroke(accent.opacity(0.2), lineWidth: 3)
            Circle()
                .trim(from: 0, to: progress)
                .stroke(progress >= 1 ? Color.orange : accent, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .frame(width: 16, height: 16)
    }

    static func accessibilityText(_ summary: HabitSummary) -> String {
        var text = AccessibilityText.count(summary.today, "chapter") + " read today"
        if let goal = summary.goal {
            text += ", goal \(goal)"
            if summary.goalStreak > 0 {
                text += ", \(AccessibilityText.count(summary.goalStreak, "day")) streak"
            }
        }
        return text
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
