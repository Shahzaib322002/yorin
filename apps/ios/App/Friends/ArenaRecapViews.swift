import SwiftUI

/// The recap itself, drawn with fixed colours so the shared image looks the same everywhere.
struct WeekRecapContent: View {
    let recap: WeekRecap
    let zone: TimeZone

    private static let you = Color(hex: 0x8B5CF6)
    private static let rival = Color(hex: 0xFF6B6B)
    private static let gold = Color(hex: 0xF5C542)

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            Text(recap.headline)
                .font(.system(.title2, design: .rounded).weight(.black))
                .foregroundStyle(recap.winner == nil ? .white : Self.gold)
            totals
            challengeResult
            highlights
        }
        .foregroundStyle(.white)
        .padding(18)
        .background(
            LinearGradient(
                colors: [Color(hex: 0x2A1B4D), Color(hex: 0x14102A)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            ),
            in: RoundedRectangle(cornerRadius: 24, style: .continuous)
        )
    }

    private var header: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 2) {
                Text(recap.title.uppercased())
                    .font(.system(.caption, design: .rounded).weight(.black))
                    .kerning(1.2)
                    .foregroundStyle(.white.opacity(0.7))
                Text("\(recap.challenge.emoji) \(recap.challenge.title)").font(.headline.weight(.heavy))
                Text(recap.dateRange).font(.caption).foregroundStyle(.white.opacity(0.7))
            }
            Spacer()
            Text("📊").font(.system(size: 30))
        }
    }

    private func color(_ id: String) -> Color {
        id == recap.me ? Self.you : Self.rival
    }

    private var totals: some View {
        HStack(spacing: 10) {
            ForEach(recap.players.prefix(3)) { player in
                VStack(spacing: 6) {
                    Text(String(player.name.prefix(1)).uppercased())
                        .font(.headline.weight(.black))
                        .frame(width: 36, height: 36)
                        .background(Circle().fill(color(player.id)))
                        .overlay(alignment: .topTrailing) {
                            if recap.winner == player.id {
                                Text("👑").font(.caption).offset(x: 6, y: -8)
                            }
                        }
                    Text(recap.name(player.id)).font(.caption.weight(.bold)).lineLimit(1)
                    stat("\(player.chapters)", "chapters")
                    stat("\(player.minutes)", "min")
                    stat("\(player.xp)", "XP")
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
        }
    }

    private func stat(_ value: String, _ label: String) -> some View {
        HStack(spacing: 3) {
            Text(value).font(.subheadline.weight(.heavy).monospacedDigit())
            Text(label).font(.caption2).foregroundStyle(.white.opacity(0.7))
        }
    }

    private var challengeResult: some View {
        let winners = recap.challengeWinners.sorted().map(recap.name)
        let result = switch winners.count {
        case 0: "Nobody won"
        case 1: "\(winners[0]) won"
        default: "\(winners.joined(separator: " & ")) shared it"
        }
        let scores = recap.scores.map { "\(recap.name($0.userID)) \(recap.challenge.format($0.score))" }
        return VStack(alignment: .leading, spacing: 3) {
            Text("🏆 Challenge: \(result)").font(.subheadline.weight(.bold))
            Text(scores.joined(separator: " · ")).font(.caption).foregroundStyle(.white.opacity(0.75))
        }
    }

    private var highlights: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("HIGHLIGHTS").font(.system(.caption2, design: .rounded).weight(.black)).kerning(1)
                .foregroundStyle(.white.opacity(0.6))
            ForEach(recap.players.prefix(3)) { player in
                if let best = player.bestDay {
                    line("📅", "\(recap.name(player.id)) best day: \(WeekRecap.bestDayText(best, zone: zone))")
                }
                if let top = player.topSeries {
                    line("📚", "\(recap.name(player.id)) top series: \(top.title) (\(top.chapters))")
                }
                if let bet = player.bet {
                    let amount = "\(bet >= 0 ? "+" : "−")\(abs(bet)) XP"
                    line("🎲", "\(recap.name(player.id)) \(bet >= 0 ? "won" : "lost") a bet: \(amount)")
                }
            }
            ForEach(recap.genreChanges, id: \.genre) { change in
                line("⚔️", recap.text(change))
            }
            line("🔄", recap.leadChanges == 1 ? "1 lead change" : "\(recap.leadChanges) lead changes")
        }
    }

    private func line(_ emoji: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(emoji)
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
        .font(.caption)
    }
}

/// Share button that renders the recap as an image.
struct WeekRecapShareButton: View {
    let recap: WeekRecap
    let zone: TimeZone

    @State private var image: Image?

    var body: some View {
        Group {
            if let image {
                ShareLink(item: image, preview: SharePreview(recap.title, image: image)) {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
            } else {
                ProgressView()
            }
        }
        .task(id: recap) { image = render() }
    }

    private func render() -> Image? {
        let renderer = ImageRenderer(content: WeekRecapContent(recap: recap, zone: zone).frame(width: 380))
        renderer.scale = 3
        return renderer.uiImage.map { Image(uiImage: $0) }
    }
}

/// The latest week's recap on the Arena, for 7 days after it ended.
struct ArenaRecapCard: View {
    let arena: ArenaSnapshot

    var body: some View {
        if let recap = arena.freshRecap {
            VStack(alignment: .leading, spacing: 10) {
                ArenaSectionTitle(recap.title, systemImage: "calendar.badge.checkmark")
                WeekRecapContent(recap: recap, zone: arena.zone)
                HStack {
                    WeekRecapShareButton(recap: recap, zone: arena.zone)
                    Spacer()
                    NavigationLink(value: Route.arenaRecaps) {
                        Label("All recaps", systemImage: "clock.arrow.circlepath")
                    }
                }
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 4)
            }
        }
    }
}

/// Every finished week, newest first.
struct ArenaRecapsView: View {
    private var store: FriendsStore {
        .shared
    }

    var body: some View {
        let recaps = store.arena?.recaps ?? []
        List {
            if recaps.isEmpty {
                Text("Recaps appear here after the first week ends.").foregroundStyle(.secondary)
            }
            ForEach(recaps) { recap in
                NavigationLink(value: Route.arenaRecap(recap.id)) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("\(recap.challenge.emoji) \(recap.title)").font(.headline)
                        Text("\(recap.challenge.title) · \(recap.dateRange)")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        Text(recap.headline).font(.subheadline.weight(.semibold))
                    }
                }
            }
        }
        .themedBackground()
        .navigationTitle("Weekly recaps")
    }
}

/// One week's recap, full size, with Share.
struct ArenaRecapDetailView: View {
    let id: Int

    private var store: FriendsStore {
        .shared
    }

    var body: some View {
        Group {
            if let arena = store.arena, let recap = arena.recap(id) {
                ScrollView {
                    WeekRecapContent(recap: recap, zone: arena.zone)
                        .padding(16)
                        .frame(maxWidth: 560)
                        .frame(maxWidth: .infinity)
                }
                .navigationTitle(recap.title)
                .toolbar {
                    ToolbarItem(placement: .primaryAction) {
                        WeekRecapShareButton(recap: recap, zone: arena.zone)
                    }
                }
            } else {
                ContentUnavailableView("Recap not found", systemImage: "calendar.badge.exclamationmark")
            }
        }
        .themedBackground()
        .navigationBarTitleDisplayMode(.inline)
    }
}
