import Charts
import SwiftUI

/// Chapters per hour of the day as 24 bars coloured cool → hot, with the peak hour.
struct HourStrip: View {
    let hours: [Int]

    private static let cool = Color(hex: 0x6AA8FF)
    private static let warm = Color(hex: 0x8B5CF6)
    private static let hot = Color(hex: 0xFF5A4E)

    static func heat(_ fraction: Double) -> Color {
        fraction < 0.5
            ? cool.blended(with: warm, ratio: fraction * 2)
            : warm.blended(with: hot, ratio: (fraction - 0.5) * 2)
    }

    var body: some View {
        let top = max(hours.max() ?? 0, 1)
        let peak = hours.max().flatMap { $0 > 0 ? hours.firstIndex(of: $0) : nil }
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .bottom, spacing: 2) {
                ForEach(0 ..< 24, id: \.self) { hour in
                    let value = hour < hours.count ? hours[hour] : 0
                    let fraction = Double(value) / Double(top)
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(value > 0 ? Self.heat(fraction) : Color.secondary.opacity(0.12))
                        .frame(height: 8 + 44 * fraction)
                        .frame(maxWidth: .infinity)
                }
            }
            .frame(height: 52, alignment: .bottom)
            HStack {
                ForEach([0, 6, 12, 18], id: \.self) { hour in
                    Text(String(format: "%02d", hour)).frame(maxWidth: .infinity, alignment: .leading)
                }
                Text("24")
            }
            .font(.caption2.monospacedDigit())
            .foregroundStyle(.secondary)
            Text(peak.map { String(format: "Peak at %02d:00", $0) } ?? "No reading yet")
                .font(.subheadline.weight(.bold))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }

    private var accessibilityText: String {
        let busiest = hours.enumerated().filter { $0.element > 0 }.sorted { $0.element > $1.element }.prefix(3)
        guard !busiest.isEmpty else { return "No reading yet" }
        return "Busiest hours: " + busiest.map { String(format: "%02d:00, %d chapters", $0.offset, $0.element) }
            .joined(separator: "; ")
    }
}

/// Lifetime XP day by day, with dashed lines at the level thresholds it crossed.
struct XPOverTime: View {
    let points: [XPPoint]

    var body: some View {
        let violet = Color(hex: ArenaXP.colorHex)
        let top = points.last?.xp ?? 0
        let levels = (1 ... max(ArenaLevel(xp: top).level + 1, 1)).map(ArenaLevel.threshold).suffix(4)
        if points.count < 2 {
            Text("Your XP curve starts after your first day in the Arena.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        } else {
            Chart {
                ForEach(points) { point in
                    AreaMark(x: .value("Day", point.day, unit: .day), y: .value("XP", point.xp))
                        .foregroundStyle(LinearGradient(
                            colors: [violet.opacity(0.35), violet.opacity(0.02)],
                            startPoint: .top,
                            endPoint: .bottom
                        ))
                        .interpolationMethod(.monotone)
                    LineMark(x: .value("Day", point.day, unit: .day), y: .value("XP", point.xp))
                        .foregroundStyle(violet)
                        .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round))
                        .interpolationMethod(.monotone)
                }
                ForEach(Array(levels), id: \.self) { threshold in
                    RuleMark(y: .value("Level", threshold))
                        .foregroundStyle(.secondary.opacity(0.6))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                        .annotation(position: .top, alignment: .leading) {
                            Text("Lv \(ArenaLevel.level(forXP: threshold))").font(.caption2.weight(.bold))
                                .foregroundStyle(.secondary)
                        }
                }
            }
            .chartYScale(domain: 0 ... max(Double(top), Double(levels.last ?? 100)) * 1.08)
            .frame(height: 170)
            .accessibilityLabel("XP over time, now \(top) XP")
        }
    }
}

/// Genres as a donut with the top share in the middle, and bars for the top six.
struct GenreBreakdown: View {
    let genres: [GenreCount]

    private static let colors: [Color] = [
        Color(hex: 0x8B5CF6), Color(hex: 0xFF6B6B), Color(hex: 0x34D399), Color(hex: 0xF5C542),
        Color(hex: 0x6AA8FF), Color(hex: 0xFF9F0A), Color.secondary,
    ]

    var body: some View {
        if genres.isEmpty {
            Text("No genres yet.").font(.subheadline).foregroundStyle(.secondary)
        } else {
            let shown = slices
            let total = max(genres.reduce(0) { $0 + $1.chapters }, 1)
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center, spacing: 16) {
                    donut(shown, total: total).frame(width: 130, height: 130)
                    bars(shown, total: total)
                }
                VStack(spacing: 14) {
                    donut(shown, total: total).frame(width: 150, height: 150)
                    bars(shown, total: total)
                }
            }
        }
    }

    /// The top six, the rest as "Other".
    private var slices: [GenreCount] {
        var top = Array(genres.prefix(6))
        let rest = genres.dropFirst(6).reduce(0) { $0 + $1.chapters }
        if rest > 0 {
            top.append(GenreCount(genre: "Other", chapters: rest))
        }
        return top
    }

    private func donut(_ slices: [GenreCount], total: Int) -> some View {
        Chart(Array(slices.enumerated()), id: \.element.id) { index, slice in
            SectorMark(
                angle: .value("Chapters", slice.chapters),
                innerRadius: .ratio(0.62),
                angularInset: 1.5
            )
            .cornerRadius(3)
            .foregroundStyle(Self.colors[min(index, Self.colors.count - 1)])
        }
        .chartLegend(.hidden)
        .overlay {
            if let first = slices.first {
                VStack(spacing: 0) {
                    Text("\(first.chapters * 100 / total)%").font(.system(.title3, design: .rounded).weight(.black))
                    Text(first.genre).font(.caption2.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
                }
                .frame(width: 70)
            }
        }
        .accessibilityHidden(true)
    }

    private func bars(_ slices: [GenreCount], total: Int) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(slices.enumerated()), id: \.element.id) { index, slice in
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(slice.genre).font(.caption.weight(.semibold)).lineLimit(1)
                        Spacer(minLength: 4)
                        Text("\(slice.chapters)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
                    GeometryReader { proxy in
                        Capsule()
                            .fill(Self.colors[min(index, Self.colors.count - 1)].gradient)
                            .frame(width: max(4, proxy.size.width * Double(slice.chapters) / Double(total)))
                    }
                    .frame(height: 5)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(slice.genre): \(LeagueFormat.chapters(slice.chapters))")
            }
        }
        .frame(maxWidth: .infinity)
    }
}

/// The most read series, as covers.
struct TopSeriesCovers: View {
    let series: [TopSeries]

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 10) {
                ForEach(series) { item in
                    VStack(alignment: .leading, spacing: 4) {
                        ArenaCover(key: item.key, url: item.cover, title: item.title, cornerRadius: 8)
                            .frame(width: 76)
                            .overlay(alignment: .bottomTrailing) {
                                Text("\(item.chapters)")
                                    .font(.caption2.weight(.bold).monospacedDigit())
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 2)
                                    .background(.black.opacity(0.6), in: Capsule())
                                    .padding(4)
                            }
                        Text(item.title).font(.caption2.weight(.medium)).lineLimit(2).frame(
                            width: 76,
                            alignment: .leading
                        )
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(item.title), \(LeagueFormat.chapters(item.chapters))")
                }
            }
        }
    }
}

/// This season's tier so far, then each finished season's final tier and place.
struct SeasonHistory: View {
    let arena: ArenaSnapshot
    let player: ArenaPlayer

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let past = arena.pastSeasons(for: player.id)
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 14) {
                season(arena.season.shortName, tier: player.tier, detail: "\(player.seasonXP) XP · now")
                ForEach(past) { item in
                    season(item.season.shortName, tier: item.tier, detail: "#\(item.place) · \(item.xp) XP")
                }
            }
            .padding(.vertical, 4)
        }
        if past.isEmpty {
            Text("Finished seasons show up here with their final tier and place.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func season(_ name: String, tier: ArenaTier, detail: String) -> some View {
        VStack(spacing: 4) {
            TierBadge(tier: tier, size: 44)
            Text(name).font(.caption.weight(.heavy))
            Text(tier.name).font(.caption2.weight(.bold)).foregroundStyle(tier.textColor(dark: colorScheme == .dark))
            Text(detail).font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
        }
        .frame(minWidth: 76)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(name): \(tier.name), \(detail)")
    }
}

/// Challenge trophies, most recent first.
struct TrophyList: View {
    let trophies: [Challenge]

    var body: some View {
        if trophies.isEmpty {
            Text("No challenge won yet.").font(.subheadline).foregroundStyle(.secondary)
        }
        ForEach(trophies) { challenge in
            HStack(spacing: 10) {
                Text("🏆").font(.title3)
                Text(challenge.emoji).font(.title3)
                VStack(alignment: .leading, spacing: 1) {
                    Text(challenge.title).font(.subheadline.weight(.bold))
                    Text(challenge.endsAt.formatted(date: .abbreviated, time: .omitted))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .accessibilityElement(children: .combine)
        }
    }
}

/// Days won, lost and tied against each other player.
struct RivalRecords: View {
    let arena: ArenaSnapshot
    let player: ArenaPlayer

    @Environment(\.palette) private var palette

    var body: some View {
        ForEach(arena.records(for: player.id), id: \.rival) { item in
            let rival = arena.player(item.rival)
            let record = item.record
            let played = max(record.won + record.lost + record.tied, 1)
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    FriendsAvatar(
                        name: rival?.name ?? "?",
                        url: rival?.avatarURL,
                        size: 28,
                        color: arena.cardColor(for: item.rival, palette: palette)
                    )
                    Text(item.rival == arena.me ? "vs You" : "vs \(rival?.name ?? "Player")")
                        .font(.subheadline.weight(.bold))
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text("\(record.won)–\(record.lost)–\(record.tied)")
                        .font(.system(.headline, design: .rounded).weight(.black).monospacedDigit())
                }
                GeometryReader { proxy in
                    HStack(spacing: 2) {
                        Capsule().fill(Color(hex: 0x34D399))
                            .frame(width: proxy.size.width * Double(record.won) / Double(played))
                        Capsule().fill(Color.secondary.opacity(0.4))
                            .frame(width: proxy.size.width * Double(record.tied) / Double(played))
                        Capsule().fill(Color(hex: 0xFF6B6B))
                            .frame(width: proxy.size.width * Double(record.lost) / Double(played))
                    }
                }
                .frame(height: 6)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(
                "Against \(rival?.name ?? "player"): \(record.won) days won, \(record.lost) lost, \(record.tied) tied"
            )
        }
        Text("Finished days since both joined; days nobody read are skipped.")
            .font(.caption2)
            .foregroundStyle(.secondary)
    }
}
