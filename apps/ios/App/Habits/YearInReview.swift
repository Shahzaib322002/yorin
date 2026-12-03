import MangaData
import SwiftUI

/// A year's reading: chapters finished, active reading time, top series, the longest run of
/// days with reading and the busiest day. Worked out from the finished chapters and the
/// reading time per day; years before reading time was measured fall back to the history's.
struct YearReview: Equatable {
    struct Series: Identifiable, Equatable {
        let mangaID: Int64
        let title: String
        let chapters: Int

        var id: Int64 {
            mangaID
        }
    }

    let year: Int
    var chapters = 0
    var time: Millis = 0
    var seriesCount = 0
    /// Most chapters first; at most five.
    var topSeries: [Series] = []
    var longestStreak = 0
    var activeDays = 0
    var busiestDay: Recap.Day?

    var isEmpty: Bool {
        chapters == 0
    }

    init(year: Int) {
        self.year = year
    }

    init(year: Int, finishes: [ChapterFinish], times: [String: Millis], historyTime: Millis, calendar: Calendar) {
        self.year = year
        let prefix = String(format: "%04d-", year)
        let inYear = finishes.filter { calendar.component(.year, from: ReadingActivity.date($0.finishedAt)) == year }
        chapters = inYear.count
        let measured = times.filter { $0.key.hasPrefix(prefix) }.values.reduce(0, +)
        time = measured > 0 ? measured : historyTime
        let perSeries = Dictionary(grouping: inYear, by: \.mangaID)
        seriesCount = perSeries.count
        let ranked = perSeries.map { id, items in
            Series(mangaID: id, title: items[0].mangaTitle, chapters: items.count)
        }
        .sorted { $0.chapters != $1.chapters ? $0.chapters > $1.chapters : $0.title < $1.title }
        topSeries = Array(ranked.prefix(5))
        var perDay: [Date: Int] = [:]
        for finish in inYear {
            perDay[calendar.startOfDay(for: ReadingActivity.date(finish.finishedAt)), default: 0] += 1
        }
        activeDays = perDay.count
        let days = Self.days(of: year, calendar: calendar).map { day in
            Recap.Day(date: day, chapters: perDay[day] ?? 0, time: times[ReadingDay.key(day, calendar: calendar)] ?? 0)
        }
        longestStreak = Recap.longestStreak(days)
        busiestDay = days.filter { $0.chapters > 0 }.max { lhs, rhs in
            lhs.chapters != rhs.chapters ? lhs.chapters < rhs.chapters : lhs.date > rhs.date
        }
    }

    /// Local midnights of the year, first to last.
    static func days(of year: Int, calendar: Calendar) -> [Date] {
        guard let start = calendar.date(from: DateComponents(year: year, month: 1, day: 1)),
              let end = calendar.date(from: DateComponents(year: year + 1, month: 1, day: 1)) else { return [] }
        var days: [Date] = []
        var day = start
        while day < end {
            days.append(day)
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = calendar.startOfDay(for: next)
        }
        return days
    }
}

/// The year in review, in the recaps' style, shared as an image from the toolbar.
struct YearInReviewView: View {
    let year: Int

    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var palette
    @State private var review: YearReview?
    @State private var manga: [Int64: MangaRecord] = [:]
    @State private var sharing = false

    private let calendar = Calendar.current

    var body: some View {
        ScrollView {
            if let review {
                if review.isEmpty {
                    ContentUnavailableView(
                        "Nothing read",
                        systemImage: "book.closed",
                        description: Text("No chapters were finished in \(String(year)).")
                    )
                    .padding(.top, 80)
                } else {
                    content(review)
                        .padding(.horizontal)
                        .padding(.vertical, 12)
                        .readableContentWidth()
                }
            } else {
                ProgressView().padding(.top, 80)
            }
        }
        .themedBackground()
        .navigationTitle("\(String(year)) in review")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    Task { await share() }
                } label: {
                    if sharing {
                        ProgressView()
                    } else {
                        Image(systemName: "square.and.arrow.up")
                    }
                }
                .disabled(review?.isEmpty ?? true || sharing)
                .accessibilityLabel("Share year in review as image")
            }
        }
        .task { await load() }
    }

    private func content(_ review: YearReview) -> some View {
        VStack(spacing: 22) {
            YearShareCard(review: review, covers: [:], accent: palette.primary, compact: true)
                .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                .accessibilityElement(children: .combine)
            VStack(spacing: 10) {
                CardHeader("Top series", systemImage: "trophy")
                VStack(spacing: 12) {
                    ForEach(Array(review.topSeries.enumerated()), id: \.element.id) { rank, series in
                        HStack(spacing: 12) {
                            Text("\(rank + 1)").font(.headline.monospacedDigit()).frame(width: 22)
                            CoverImage(
                                url: manga[series.mangaID]?.coverURL,
                                referer: manga[series.mangaID].flatMap { app.referer(sourceID: $0.source) }
                            )
                            .frame(width: 40)
                            Text(series.title).font(.subheadline.weight(.semibold)).lineLimit(2)
                            Spacer()
                            Text(AccessibilityText.count(series.chapters, "chapter"))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .themedCard()
            }
        }
    }

    private func load() async {
        let database = app.database
        guard let start = calendar.date(from: DateComponents(year: year, month: 1, day: 1)),
              let end = calendar.date(from: DateComponents(year: year + 1, month: 1, day: 1)) else { return }
        let from = Millis(start.timeIntervalSince1970 * 1000)
        let to = Millis(end.timeIntervalSince1970 * 1000)
        let finishes = await (try? database.chapterFinishes(from: from, to: to)) ?? []
        let times = await (try? database.readingTimes(since: String(format: "%04d-01-01", year))) ?? [:]
        let log = await (try? database.readingLog(since: from)) ?? []
        let historyTime = log.filter { $0.lastRead < to }.reduce(0) { $0 + max($1.timeRead, 0) }
        let fresh = YearReview(
            year: year,
            finishes: finishes,
            times: times,
            historyTime: historyTime,
            calendar: calendar
        )
        for series in fresh.topSeries {
            manga[series.mangaID] = try? await database.manga(id: series.mangaID)
        }
        review = fresh
    }

    /// Renders the share card with the top covers loaded first, then opens the share sheet.
    private func share() async {
        guard let review, !sharing else { return }
        sharing = true
        defer { sharing = false }
        var covers: [Int64: UIImage] = [:]
        for series in review.topSeries {
            guard let record = manga[series.mangaID], let url = record.coverURL else { continue }
            covers[series.mangaID] = try? await ImageLoader.shared.image(
                for: url,
                referer: app.referer(sourceID: record.source)
            )
        }
        let card = YearShareCard(review: review, covers: covers, accent: palette.primary)
        let renderer = ImageRenderer(content: card)
        renderer.scale = RecapShareCard.renderScale
        renderer.proposedSize = ProposedViewSize(RecapShareCard.canvas)
        guard let image = renderer.uiImage else { return }
        ImageExport.share(image, name: ImageExport.fileName("\(Brand.name) \(String(year)) in review", suffix: ""))
    }
}

/// The year in review as a picture, on the recap share card's canvas and gradient.
struct YearShareCard: View {
    let review: YearReview
    let covers: [Int64: UIImage]
    let accent: Color
    /// On the page: fits the width, without the cover strip.
    var compact = false

    var body: some View {
        let dark = accent.blended(with: .black, ratio: 0.6)
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("MY YEAR IN MANGA")
                        .font(.system(size: 11, weight: .heavy))
                        .tracking(1.3)
                        .opacity(0.8)
                    Text(String(review.year)).font(.system(size: 34, weight: .heavy, design: .rounded))
                }
                Spacer()
                BrandMark(tint: .white.opacity(0.95), size: 22)
            }
            HStack(spacing: 8) {
                number("\(review.chapters)", review.chapters == 1 ? "chapter" : "chapters")
                number(StatsView.duration(review.time), "read")
            }
            HStack(spacing: 8) {
                number("\(review.longestStreak)", review.longestStreak == 1 ? "day streak" : "days streak")
                number("\(review.seriesCount)", "series")
            }
            if let busiest = review.busiestDay {
                Label(
                    "Busiest day: \(busiest.date.formatted(.dateTime.month(.abbreviated).day())) · \(busiest.chapters)",
                    systemImage: "flame.fill"
                )
                .font(.system(size: 13, weight: .semibold))
            }
            if !compact {
                Spacer(minLength: 0)
                coverStrip
            }
        }
        .foregroundStyle(.white)
        .padding(22)
        .frame(
            width: compact ? nil : RecapShareCard.canvas.width,
            height: compact ? nil : RecapShareCard.canvas.height,
            alignment: .topLeading
        )
        .frame(maxWidth: compact ? .infinity : nil, alignment: .leading)
        .background {
            LinearGradient(colors: [accent, dark], startPoint: .topLeading, endPoint: .bottomTrailing)
                .overlay(alignment: .topTrailing) {
                    Circle().fill(.white.opacity(0.07)).frame(width: 260).offset(x: 110, y: -120)
                }
        }
        .environment(\.colorScheme, .dark)
    }

    private func number(_ value: String, _ unit: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value)
                .font(.system(size: 26, weight: .bold, design: .rounded).monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(unit).font(.system(size: 11, weight: .medium)).opacity(0.8)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var coverStrip: some View {
        HStack(alignment: .bottom, spacing: 8) {
            ForEach(Array(review.topSeries.enumerated()), id: \.element.id) { rank, series in
                VStack(spacing: 4) {
                    CardCoverArt(
                        image: covers[series.mangaID],
                        width: rank == 0 ? 64 : 52,
                        radius: 8,
                        tint: .white
                            .opacity(0.22)
                    )
                    Text("\(series.chapters) ch")
                        .font(.system(size: 9, weight: .semibold).monospacedDigit())
                        .opacity(0.8)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
