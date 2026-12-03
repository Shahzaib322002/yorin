import SwiftUI

/// "Library stats" on a profile (v5): the player's own Statistics screen numbers as a grid, top
/// genres and sources as chips, and when they were last updated.
struct ArenaLibraryStatsCard: View {
    let playerID: String
    let isMe: Bool

    @Environment(\.palette) private var palette
    private var extras: ArenaProfileExtras {
        .shared
    }

    var body: some View {
        let row = extras.stats[playerID]
        LeagueCard(
            title: "Library stats",
            systemImage: "books.vertical.circle.fill",
            trailing: row?.updatedAt.map { "updated \(Self.ago($0))" }
        ) {
            if let row {
                content(row.stats)
            } else {
                Text(isMe ? "Your library stats appear here after the next sync." : "Not shared yet.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .task(id: playerID) { await extras.loadStats(user: playerID) }
    }

    /// "5 min ago", "just now".
    static func ago(_ date: Date, now: Date = Date()) -> String {
        guard now.timeIntervalSince(date) >= 60 else { return "just now" }
        return date.formatted(.relative(presentation: .numeric, unitsStyle: .abbreviated))
    }

    @ViewBuilder
    private func content(_ stats: LibraryStatsPayload) -> some View {
        let score = stats.meanScore.map { String(format: "%.1f", $0) } ?? "–"
        let tiles = [
            Tile(value: "\(stats.libraryCount)", label: "In library", symbol: "books.vertical.fill"),
            Tile(value: "\(stats.completedCount)", label: "Completed", symbol: "checkmark.seal.fill"),
            Tile(value: "\(stats.startedCount)", label: "Started", symbol: "book.fill"),
            Tile(value: "\(stats.localCount)", label: "Local", symbol: "folder.fill"),
            Tile(
                value: "\(stats.chaptersRead) / \(stats.chaptersTotal)",
                label: "Chapters read",
                symbol: "text.book.closed.fill"
            ),
            Tile(value: "\(stats.chaptersDownloaded)", label: "Downloaded", symbol: "arrow.down.circle.fill"),
            Tile(value: LeagueFormat.duration(seconds: stats.readSeconds), label: "Time read", symbol: "hourglass"),
            Tile(value: "\(stats.trackedCount)", label: "Tracked", symbol: "arrow.triangle.2.circlepath"),
            Tile(value: score, label: "Mean score", symbol: "star.leadinghalf.filled"),
            Tile(value: "\(stats.trackersUsed)", label: "Trackers", symbol: "link"),
        ]
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 8)], spacing: 8) {
            ForEach(tiles, id: \.label) { tile($0) }
        }
        if !stats.topGenres.isEmpty {
            chips("Top genres", stats.topGenres, color: Color(hex: 0x8B5CF6))
        }
        if !stats.topSources.isEmpty {
            chips("Top sources", stats.topSources, color: palette.readableAccent(on: palette.background))
        }
        if !stats.app.isEmpty {
            Text("From \(Self.appName(stats.app))\(stats.appVersion.isEmpty ? "" : " \(stats.appVersion)")")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    static func appName(_ app: String) -> String {
        switch app {
        case "mihon": "Mihon"
        case "shiori-ios": "Shiori"
        case "tachiyomi-ios": "Tachiyomi"
        default: app
        }
    }

    private func tile(_ tile: Tile) -> some View {
        VStack(spacing: 3) {
            Image(systemName: tile.symbol)
                .font(.footnote.weight(.bold))
                .foregroundStyle(palette.readableAccent(on: palette.background))
            Text(tile.value)
                .font(.system(.headline, design: .rounded).weight(.black).monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.5)
            Text(tile.label)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, minHeight: 72)
        .padding(.horizontal, 4)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(tile.label): \(tile.value)")
    }

    private func chips(_ title: String, _ items: [NamedCount], color: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.caption.weight(.heavy)).foregroundStyle(.secondary)
            ChipFlow(spacing: 6, maxRows: 3) {
                ForEach(items) { item in
                    HStack(spacing: 4) {
                        Text(item.name).lineLimit(1)
                        Text("\(item.count)").monospacedDigit().opacity(0.7)
                    }
                    .font(.caption.weight(.bold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(color.opacity(0.18)))
                    .overlay(Capsule().strokeBorder(color.opacity(0.4), lineWidth: 1))
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private struct Tile {
        let value: String
        let label: String
        let symbol: String
    }
}

/// "Activity" on a profile (v5): the player's counted reads grouped by day in the Arena time
/// zone, collapsed except Today, older pages with "Load more".
struct ArenaActivitySection: View {
    let playerID: String
    let zone: TimeZone

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var expanded: Set<String> = []
    @State private var touched: Set<String> = []
    private var extras: ArenaProfileExtras {
        .shared
    }

    var body: some View {
        let feed = extras.feeds[playerID] ?? ArenaProfileExtras.Feed()
        let days = ActivityDay.group(feed.rows, zone: zone)
        let now = Date()
        LeagueCard(title: "Activity", systemImage: "calendar") {
            if days.isEmpty {
                Text(feed.loading ? "Loading…" : feed.failed ? "Couldn't load the activity." : "No reads yet.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            ForEach(days) { day in
                dayGroup(day, open: isOpen(day, now: now), now: now)
            }
            if !feed.exhausted, !days.isEmpty {
                Button {
                    Task { await extras.loadFeed(user: playerID, reset: false) }
                } label: {
                    HStack {
                        Spacer()
                        if feed.loading {
                            ProgressView()
                        } else {
                            Text("Load more").font(.subheadline.weight(.semibold))
                        }
                        Spacer()
                    }
                }
                .buttonStyle(.borderless)
            }
        }
        .task(id: playerID) { await extras.loadFeed(user: playerID, reset: true) }
        .task(id: feed.rows.compactMap(\.clientID)) { await ArenaSocialStore.shared.load(feed.rows) }
    }

    /// Today starts open; everything else closed until tapped.
    private func isOpen(_ day: ActivityDay, now: Date) -> Bool {
        touched.contains(day.id) ? expanded.contains(day.id) : day.id == LeagueCalendar.dayKey(now, zone: zone)
    }

    private func dayGroup(_ day: ActivityDay, open: Bool, now: Date) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.85)) {
                    touched.insert(day.id)
                    if open {
                        expanded.remove(day.id)
                    } else {
                        expanded.insert(day.id)
                    }
                }
            } label: {
                HStack {
                    Text(day.header(now: now, zone: zone))
                        .font(.subheadline.weight(.bold))
                        .monospacedDigit()
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.bold))
                        .rotationEffect(.degrees(open ? 90 : 0))
                        .foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(open ? "Expanded" : "Collapsed")
            if open {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(day.rows.enumerated()), id: \.offset) { _, row in
                        VStack(alignment: .leading, spacing: 4) {
                            readRow(row)
                            FeedSocialBar(row: row).padding(.leading, 40)
                        }
                    }
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }

    private func readRow(_ row: FeedRow) -> some View {
        let chapter = LeagueFeedCard.chapterText(row)
        let time = row.readAt.formatted(Date.FormatStyle(date: .omitted, time: .shortened, timeZone: zone))
        return HStack(spacing: 10) {
            ArenaCover(key: row.seriesKey, url: row.coverURL, title: row.seriesTitle, cornerRadius: 4)
                .frame(width: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(row.seriesTitle).font(.subheadline.weight(.semibold)).lineLimit(1)
                Text(chapter).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
            Text(time).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(row.seriesTitle), \(chapter), \(time)")
    }
}
