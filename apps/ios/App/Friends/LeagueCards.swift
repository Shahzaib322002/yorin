import Charts
import SwiftUI

/// You against each rival: a bar pair per metric and the month's tally of days won.
struct HeadToHeadCard: View {
    let snapshot: LeagueSnapshot

    @Environment(\.palette) private var palette

    var body: some View {
        if let mine = snapshot.mine, !snapshot.rivals.isEmpty {
            LeagueCard(title: "Head-to-head", systemImage: "figure.fencing", trailing: snapshot.period.title) {
                ForEach(Array(snapshot.rivals.enumerated()), id: \.element.id) { index, rival in
                    if index > 0 {
                        Divider().overlay(palette.onSurface.opacity(0.08))
                    }
                    matchup(mine, rival)
                }
            }
        }
    }

    private func matchup(_ mine: BoardEntry, _ rival: BoardEntry) -> some View {
        let wins = LeagueMath.dayWins(me: snapshot.me, rival: rival.userID, daily: snapshot.monthDaily)
        let myColor = snapshot.color(for: mine.userID, palette: palette)
        let theirColor = snapshot.color(for: rival.userID, palette: palette)
        let best = LeagueMath.bestDays(snapshot.periodDaily)
        let count: (Double) -> String = { "\(Int($0))" }
        let metrics = [
            Metric(name: "Chapters", mine: mine.chapters, theirs: rival.chapters, format: count),
            Metric(name: "Time", mine: mine.seconds, theirs: rival.seconds) { LeagueFormat.duration(seconds: Int($0)) },
            Metric(name: "Series", mine: mine.series, theirs: rival.series, format: count),
            Metric(
                name: "Streak",
                mine: snapshot.streaks[mine.userID] ?? 0,
                theirs: snapshot.streaks[rival.userID] ?? 0
            ) { "\(Int($0))d" },
            Metric(name: "Best day", mine: best[mine.userID] ?? 0, theirs: best[rival.userID] ?? 0, format: count),
        ]
        return VStack(spacing: 10) {
            HStack {
                FriendsAvatar(name: mine.displayName, url: mine.avatarURL, size: 30, color: myColor)
                Text("You").font(.subheadline.weight(.bold))
                Spacer()
                VStack(spacing: 0) {
                    Text("\(wins.mine) – \(wins.theirs)")
                        .font(.system(.title3, design: .rounded).weight(.heavy).monospacedDigit())
                    Text("days won this month").font(.caption2).foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Days won this month: you \(wins.mine), \(rival.displayName) \(wins.theirs)")
                Spacer()
                Text(rival.displayName).font(.subheadline.weight(.bold)).lineLimit(1)
                FriendsAvatar(name: rival.displayName, url: rival.avatarURL, size: 30, color: theirColor)
            }
            ForEach(metrics, id: \.name) { metric in
                let (name, left, right, format) = (metric.name, metric.mine, metric.theirs, metric.format)
                MetricBars(
                    name: name,
                    left: left,
                    right: right,
                    leftText: format(left),
                    rightText: format(right),
                    leftColor: myColor,
                    rightColor: theirColor
                )
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(name): you \(format(left)), \(rival.displayName) \(format(right))")
            }
        }
    }
}

/// One head-to-head line: a name, both values and how to show them.
private struct Metric {
    let name: String
    let mine: Double
    let theirs: Double
    let format: (Double) -> String

    init(name: String, mine: Int, theirs: Int, format: @escaping (Double) -> String) {
        self.name = name
        self.mine = Double(mine)
        self.theirs = Double(theirs)
        self.format = format
    }
}

/// Two bars growing out from the middle, the bigger value in bold.
private struct MetricBars: View {
    let name: String
    let left: Double
    let right: Double
    let leftText: String
    let rightText: String
    let leftColor: Color
    let rightColor: Color

    @State private var grown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let top = max(left, right, 1)
        VStack(spacing: 3) {
            HStack {
                Text(leftText).fontWeight(left > right ? .bold : .regular)
                Spacer()
                Text(name).foregroundStyle(.secondary)
                Spacer()
                Text(rightText).fontWeight(right > left ? .bold : .regular)
            }
            .font(.caption.monospacedDigit())
            HStack(spacing: 4) {
                bar(left / top, color: leftColor, alignment: .trailing)
                bar(right / top, color: rightColor, alignment: .leading)
            }
            .frame(height: 8)
        }
        .onAppear {
            withAnimation(reduceMotion ? nil : .spring(response: 0.6, dampingFraction: 0.8).delay(0.15)) {
                grown = true
            }
        }
    }

    private func bar(_ fraction: Double, color: Color, alignment: Alignment) -> some View {
        GeometryReader { proxy in
            ZStack(alignment: alignment) {
                Capsule().fill(Color.secondary.opacity(0.12))
                Capsule().fill(color.gradient)
                    .frame(width: max(fraction > 0 ? 8 : 0, proxy.size.width * (grown ? fraction : 0)))
            }
        }
    }
}

/// Chapters per day this week or month, a bar per player.
struct LeagueChartCard: View {
    let snapshot: LeagueSnapshot

    @Environment(\.palette) private var palette
    @State private var range: LeaguePeriod = .week

    private struct Point: Identifiable {
        let day: Date
        let player: String
        let chapters: Int

        var id: String {
            "\(player)-\(day.timeIntervalSince1970)"
        }
    }

    var body: some View {
        let zone = snapshot.league.timeZone
        let interval = LeagueCalendar.interval(range, now: snapshot.now, zone: zone)
        let keys = LeagueCalendar.dayKeys(in: interval, through: snapshot.now, zone: zone)
        let members = snapshot.monthBoard.isEmpty ? snapshot.board : snapshot.monthBoard
        let names = Dictionary(uniqueKeysWithValues: members.map {
            ($0.userID, $0.userID == snapshot.me ? "You" : $0.displayName)
        })
        let counts = Dictionary(
            snapshot.daily.map { ("\($0.userID)|\($0.day)", $0.chapters) },
            uniquingKeysWith: +
        )
        let points = keys.flatMap { key in
            members.compactMap { member -> Point? in
                guard let day = LeagueCalendar.date(dayKey: key, zone: zone) else { return nil }
                return Point(
                    day: day,
                    player: names[member.userID] ?? member.displayName,
                    chapters: counts["\(member.userID)|\(key)"] ?? 0
                )
            }
        }
        let domain = members.map { names[$0.userID] ?? $0.displayName }
        let colors = members.map { snapshot.color(for: $0.userID, palette: palette) }
        LeagueCard(title: "Activity chart", systemImage: "chart.bar.fill") {
            Picker("Range", selection: $range) {
                Text("This week").tag(LeaguePeriod.week)
                Text("This month").tag(LeaguePeriod.month)
            }
            .pickerStyle(.segmented)
            Chart(points) { point in
                BarMark(
                    x: .value("Day", point.day, unit: .day),
                    y: .value("Chapters", point.chapters)
                )
                .foregroundStyle(by: .value("Player", point.player))
                .position(by: .value("Player", point.player))
                .cornerRadius(3)
            }
            .chartForegroundStyleScale(domain: domain, range: colors)
            .chartXAxis {
                AxisMarks(values: .stride(by: .day, count: range == .week ? 1 : 7)) { _ in
                    AxisGridLine()
                    AxisValueLabel(format: range == .week ? .dateTime.weekday(.narrow) : .dateTime.day())
                }
            }
            .chartLegend(position: .bottom, spacing: 8)
            .frame(height: 180)
            .animation(.snappy, value: range)
            .accessibilityLabel("Chapters per day \(range == .week ? "this week" : "this month")")
        }
    }
}
