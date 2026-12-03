import SwiftUI

/// The Arena's "Cards" section: a compact entry to the Shiori Cards hub with your counts.
struct ArenaCardsSection: View {
    @Environment(\.palette) private var palette
    private var store: CardStore {
        .shared
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ArenaSectionTitle(
                "Shiori Cards",
                systemImage: "rectangle.portrait.on.rectangle.portrait.angled.fill",
                trailing: "Pulled today \(store.pulledToday[store.me ?? ""] ?? 0)/\(CardRules.dailyLimit)"
            )
            NavigationLink(value: Route.cardsHub) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 10) {
                        Text("🃏").font(.title2).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Open Shiori Cards").font(.subheadline.weight(.semibold))
                            Text("\(store.mine.count) mine · \(store.album.count) in the Arena")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(.tertiary)
                    }
                    if !store.mine.isEmpty {
                        CardGradeCounts(cards: store.mine)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .themedCard(padding: 14, cornerRadius: 18)
        }
        .task { await store.load() }
    }
}

/// A profile's cards: the collection by grade, the rarest card and today's pulls.
struct ProfileCardsSection: View {
    let playerID: String

    private var store: CardStore {
        .shared
    }

    var body: some View {
        let cards = store.album.filter { $0.owner == playerID }
        LeagueCard(
            title: "Cards",
            systemImage: "rectangle.portrait.on.rectangle.portrait.angled.fill",
            trailing: "Pulled today \(store.pulledToday[playerID] ?? 0)/\(CardRules.dailyLimit)"
        ) {
            CardGradeCounts(cards: cards)
            if let rarest = CardAlbum.rarest(cards) {
                HStack(alignment: .top, spacing: 14) {
                    CardThumb(card: rarest).frame(width: 110)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Rarest card").font(.caption.weight(.bold)).foregroundStyle(.secondary)
                        Text(rarest.cardName).font(.headline)
                        Text(rarest.grade.label).font(.subheadline.weight(.semibold))
                            .foregroundStyle(CardStyle.color(rarest.grade))
                        Text(rarest.seriesLine).font(.caption).foregroundStyle(.secondary)
                        Text("\(cards.count) cards collected").font(.caption).foregroundStyle(.secondary)
                    }
                }
            } else {
                Text("No cards yet.").font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .task {
            await store.load()
            await store.loadPulledToday(playerID)
        }
    }
}

/// A feed line for an R+ pull: "Riku pulled ✦ Epic · The Crimson Swordsman".
struct CardFeedRow: View {
    let card: ShioriCard

    var body: some View {
        NavigationLink(value: Route.card(id: card.id)) {
            HStack(spacing: 10) {
                Text(card.grade.rank)
                    .font(.system(size: 18, weight: .black))
                    .foregroundStyle(CardStyle.color(card.grade))
                    .frame(width: 32, height: 32)
                    .background(CardStyle.color(card.grade).opacity(0.18), in: Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text(CardAlbum.feedText(name: CardNames.name(card.owner), card: card))
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    Text("\(card.seriesTitle) · \(card.createdAt.formatted(.relative(presentation: .named)))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                CardMiniature(card: card).frame(width: 28)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(CardAlbum.feedText(name: CardNames.name(card.owner), card: card))
    }
}
