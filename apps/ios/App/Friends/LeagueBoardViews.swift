import SwiftUI

/// "Leading by 4 chapters": where you stand in the selected period, on a gradient card.
struct LeagueStandingBanner: View {
    let snapshot: LeagueSnapshot

    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let standing = snapshot.standing
        let mine = snapshot.mine
        let first = standing?.place == 1 && standing?.tied == false && (mine?.chapters ?? 0) > 0
        HStack(spacing: 14) {
            Text(first ? "🏆" : standing?.place == 2 ? "🥈" : "📖")
                .font(.system(size: 38))
            VStack(alignment: .leading, spacing: 3) {
                Text(headline)
                    .font(.title3.weight(.bold))
                    .contentTransition(.opacity)
                Text(subtitle)
                    .font(.subheadline)
                    .opacity(0.85)
            }
            Spacer(minLength: 0)
            if let place = snapshot.standing?
                .place ?? (snapshot.period == .season ? snapshot.places[snapshot.me] : nil),
               snapshot.board.count > 1 {
                VStack(spacing: 0) {
                    Text("#\(place)")
                        .font(.system(.title, design: .rounded).weight(.heavy).monospacedDigit())
                        .contentTransition(reduceMotion ? .identity : .numericText(value: Double(place)))
                    Text("of \(snapshot.board.count)").font(.caption.weight(.semibold)).opacity(0.8)
                }
            }
        }
        .foregroundStyle(palette.onPrimary)
        .padding(16)
        .background(
            LinearGradient(
                colors: [palette.primary, palette.primary.blended(with: first ? .orange : .purple, ratio: 0.35)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            ),
            in: RoundedRectangle(cornerRadius: 20, style: .continuous)
        )
        .shadow(color: palette.primary.opacity(0.3), radius: 10, y: 4)
        .animation(reduceMotion ? nil : .snappy, value: standing)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(headline). \(subtitle)")
    }

    private var headline: String {
        if snapshot.period == .season, snapshot.board.count > 1 {
            let place = snapshot.places[snapshot.me] ?? 1
            return place == 1 ? "1st this season" : "#\(place) this season"
        }
        guard let standing = snapshot.standing else {
            return snapshot.board.count < 2 ? "Waiting for a rival" : "Start reading!"
        }
        if snapshot.board.allSatisfy({ $0.chapters == 0 }) {
            return "Nobody has read \(snapshot.period.phrase) yet"
        }
        return standing.headline
    }

    private var subtitle: String {
        let mine = snapshot.mine
        let chapters = LeagueFormat.chapters(mine?.chapters ?? 0)
        let time = LeagueFormat.duration(seconds: mine?.seconds ?? 0)
        if snapshot.board.count < 2 {
            return "Your friends join the Arena when they register"
        }
        if snapshot.period == .season {
            let xp = snapshot.seasonXP[snapshot.me] ?? 0
            return "You: \(xp) season XP · \(ArenaTier.tier(forXP: xp).name)"
        }
        return "You: \(chapters) · \(time) \(snapshot.period.phrase)"
    }
}

/// The top three on pedestals, 2nd · 1st · 3rd, sliding when the order changes.
struct LeaguePodium: View {
    let snapshot: LeagueSnapshot

    @Environment(\.palette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var raised = false

    var body: some View {
        let top = Array(snapshot.board.prefix(3))
        let order = [1, 0, 2].filter { $0 < top.count }
        HStack(alignment: .bottom, spacing: 10) {
            ForEach(order, id: \.self) { index in
                Button {
                    FriendsStore.shared.showPlayer(top[index].userID)
                } label: {
                    step(top[index], index: index)
                }
                .buttonStyle(PressableStyle())
                .accessibilityHint("Opens their profile")
                .id(top[index].userID)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 8)
        .animation(reduceMotion ? nil : .spring(response: 0.55, dampingFraction: 0.75), value: top.map(\.userID))
        .onAppear {
            if reduceMotion {
                raised = true
            } else {
                withAnimation(.spring(response: 0.6, dampingFraction: 0.7).delay(0.1)) { raised = true }
            }
        }
    }

    private func step(_ entry: BoardEntry, index: Int) -> some View {
        let place = snapshot.places[entry.userID] ?? index + 1
        let height: CGFloat = [96, 70, 52][index]
        let medal = Medal(rawValue: place)
        let isMe = entry.userID == snapshot.me
        let color = snapshot.color(for: entry.userID, palette: palette)
        return VStack(spacing: 6) {
            ZStack(alignment: .bottomTrailing) {
                FriendsAvatar(
                    name: entry.displayName,
                    url: entry.avatarURL,
                    size: index == 0 ? 68 : 54,
                    color: color,
                    ring: index == 0 ? .yellow : nil
                )
                if let medal {
                    Text(medal.emoji).font(.system(size: index == 0 ? 26 : 22)).offset(x: 6, y: 6)
                }
            }
            .overlay(alignment: .top) {
                if index == 0, entry.chapters > 0 {
                    Text("👑").font(.system(size: 24)).offset(y: -24)
                }
            }
            Text(isMe ? "You" : entry.displayName)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
            Text(snapshot.scoreText(entry))
                .font(.caption.weight(.medium).monospacedDigit())
                .foregroundStyle(.secondary)
                .contentTransition(.numericText(value: Double(snapshot.score(entry))))
            UnevenRoundedRectangle(topLeadingRadius: 12, topTrailingRadius: 12, style: .continuous)
                .fill(LinearGradient(
                    colors: [color.opacity(0.9), color.opacity(0.45)],
                    startPoint: .top,
                    endPoint: .bottom
                ))
                .frame(height: raised ? height : 8)
                .overlay(alignment: .top) {
                    Text("\(place)")
                        .font(.system(.title2, design: .rounded).weight(.heavy))
                        .foregroundStyle(.white.opacity(0.95))
                        .padding(.top, 6)
                        .opacity(raised ? 1 : 0)
                }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            "Place \(place): \(isMe ? "you" : entry.displayName), \(snapshot.scoreText(entry))"
        )
    }
}

/// Everyone in order: avatar, name and title, chapters, time, series and streak.
struct LeagueBoardList: View {
    let snapshot: LeagueSnapshot

    @Environment(\.palette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let card = palette.card(dark: colorScheme == .dark)
        VStack(spacing: 0) {
            ForEach(Array(snapshot.board.enumerated()), id: \.element.id) { index, entry in
                Button {
                    FriendsStore.shared.showPlayer(entry.userID)
                } label: {
                    row(entry).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Opens their profile")
                if index < snapshot.board.count - 1 {
                    Divider().overlay(palette.onSurface.opacity(0.06)).padding(.leading, 76)
                }
            }
        }
        .background(card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .animation(reduceMotion ? nil : .snappy(duration: 0.4), value: snapshot.board.map(\.userID))
    }

    private func row(_ entry: BoardEntry) -> some View {
        let place = snapshot.places[entry.userID] ?? 0
        let isMe = entry.userID == snapshot.me
        let streak = snapshot.streaks[entry.userID] ?? 0
        return HStack(spacing: 10) {
            Text("\(place)")
                .font(.system(.headline, design: .rounded).weight(.heavy).monospacedDigit())
                .foregroundStyle(place == 1 ? Color.orange : Color.secondary)
                .frame(width: 22)
            FriendsAvatar(
                name: entry.displayName,
                url: entry.avatarURL,
                size: 40,
                color: snapshot.color(for: entry.userID, palette: palette)
            )
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 4) {
                    if snapshot.period == .season {
                        TierBadge(
                            tier: ArenaTier.tier(forXP: snapshot.seasonXP[entry.userID] ?? 0),
                            size: 16,
                            glow: false
                        )
                    }
                    Text(isMe ? "\(entry.displayName) (you)" : entry.displayName)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    if streak > 0 {
                        Label("\(streak)", systemImage: "flame.fill")
                            .labelStyle(.titleAndIcon)
                            .font(.caption.weight(.bold).monospacedDigit())
                            .foregroundStyle(streak >= 3 ? Color.orange : Color.secondary)
                    }
                }
                if let title = entry.title, !title.isEmpty {
                    TitleChip(title: title, compact: true)
                }
                Text("\(LeagueFormat.duration(seconds: entry.seconds)) · \(entry.series) series")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            score(entry)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(isMe ? palette.primary.opacity(0.08) : .clear)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText(entry, place: place, streak: streak, isMe: isMe))
    }

    private func score(_ entry: BoardEntry) -> some View {
        VStack(alignment: .trailing, spacing: 0) {
            Text("\(snapshot.score(entry))")
                .font(.system(.title3, design: .rounded).weight(.bold).monospacedDigit())
                .contentTransition(.numericText(value: Double(snapshot.score(entry))))
            Text(snapshot.period == .season ? "XP" : entry.chapters == 1 ? "chapter" : "chapters")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    private func accessibilityText(_ entry: BoardEntry, place: Int, streak: Int, isMe: Bool) -> String {
        [
            "Place \(place)",
            isMe ? "\(entry.displayName), you" : entry.displayName,
            entry.title,
            LeagueFormat.chapters(entry.chapters),
            LeagueFormat.duration(seconds: entry.seconds),
            "\(entry.series) series",
            streak > 0 ? "\(streak) day streak" : nil,
        ].compactMap(\.self).joined(separator: ", ")
    }
}
