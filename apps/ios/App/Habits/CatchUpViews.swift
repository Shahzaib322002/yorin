import MangaData
import SwiftUI

/// The top of Library and Recents: the "today" pill, and in Recents, series to pick up again.
struct HabitsHeader: View {
    var showsPickUpAgain = false
    /// Recents' Today's reading option; nil (Library) shows the pill only with the daily goal on.
    var showsToday: Bool?

    @Environment(AppModel.self) private var app
    @Environment(\.navigate) private var navigate
    @State private var stalled: [SeriesLastRead] = []
    private let settings = HabitSettings.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // In Library, with the goal off nothing about habits shows; Recents has its own option.
            if showsToday ?? settings.goalEnabled {
                HStack {
                    TodayPill()
                    Spacer(minLength: 0)
                }
            }
            if showsPickUpAgain, settings.pickUpAgain, !stalled.isEmpty {
                pickUpAgain
            }
        }
        .task(id: showsPickUpAgain && settings.pickUpAgain) {
            guard showsPickUpAgain, settings.pickUpAgain else { return }
            let all = await (try? app.database.seriesLastRead()) ?? []
            let hidden = CatchUp.hidden()
            let due = all.filter { CatchUp.isDue($0, now: .now, calendar: .current, hidden: hidden) }
            // Most recently left first: the likeliest to pick up again.
            stalled = Array(due.reversed().prefix(10))
        }
    }

    private var pickUpAgain: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Pick up again", systemImage: "arrow.uturn.forward")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
            ScrollView(.horizontal) {
                HStack(spacing: 10) {
                    ForEach(stalled) { series in
                        Button {
                            navigate(.manga(id: series.id))
                        } label: {
                            card(series)
                        }
                        .buttonStyle(PressableStyle())
                    }
                }
            }
            .scrollIndicators(.hidden)
        }
        .accessibilityIdentifier("pick-up-again")
    }

    private func card(_ series: SeriesLastRead) -> some View {
        HStack(spacing: 8) {
            CoverImage(url: series.manga.coverURL, referer: app.referer(sourceID: series.manga.source))
                .frame(width: 36, height: 52)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(series.manga.displayTitle)
                    .font(.footnote.weight(.semibold))
                    .lineLimit(1)
                Text("\(series.unread) new")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: 140, alignment: .leading)
        }
        .padding(8)
        .themedCard()
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(series.manga.displayTitle), \(CatchUp.text(series))")
    }
}

/// On a series' page, above the read button: "You stopped at Ch. 84 · 23 new since" for a series
/// not opened in a month with unread chapters, to resume or hide.
struct CatchUpBanner: View {
    let mangaID: Int64
    let chapters: [ChapterRecord]

    @Environment(AppModel.self) private var app
    @Environment(\.navigate) private var navigate
    @Environment(\.palette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    @State private var series: SeriesLastRead?

    var body: some View {
        Group {
            if let series {
                banner(series)
                    .padding(.horizontal, 24)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        // Looked at once per visit: reading from here updates the history, not the banner.
        .task {
            let latest = await (try? app.database.seriesLastRead(mangaID: mangaID))?.first
            let due = latest.flatMap { latest in
                CatchUp.isDue(latest, now: .now, calendar: .current, hidden: CatchUp.hidden()) ? latest : nil
            }
            withAnimation(.snappy) { series = due }
        }
    }

    private func banner(_ series: SeriesLastRead) -> some View {
        let card = palette.card(dark: colorScheme == .dark)
        let accent = palette.readableAccent(on: card)
        return HStack(spacing: 10) {
            Image(systemName: "arrow.uturn.forward.circle.fill")
                .font(.system(size: 20))
                .foregroundStyle(accent)
            Text(CatchUp.text(series))
                .font(.subheadline.weight(.semibold))
                .adaptiveLineLimit(2)
            Spacer(minLength: 4)
            Button("Hide") {
                CatchUp.hide(series)
                withAnimation(.snappy) { self.series = nil }
            }
            .buttonStyle(.borderless)
            .font(.subheadline)
            .foregroundStyle(.secondary)
            Button("Resume") { resume(series) }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.capsule)
                .controlSize(.small)
                .tint(palette.primary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityIdentifier("catch-up-banner")
    }

    /// The chapter stopped at when unfinished, else the next one in reading order.
    private func resume(_ series: SeriesLastRead) {
        let target: ChapterRecord? = if let last = chapters.first(where: { $0.id == series.chapterID }) {
            last.read ? RecentsLogic.nextChapter(after: last, in: chapters) : last
        } else {
            nil
        }
        guard let id = target?.id else { return }
        navigate(.reader(mangaID: mangaID, chapterID: id))
    }
}
