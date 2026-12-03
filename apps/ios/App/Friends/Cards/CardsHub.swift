import SwiftUI

/// The Library's 🃏 button, next to the Arena's trophy: opens the Shiori Cards hub.
struct CardsToolbarButton: View {
    var body: some View {
        NavigationLink(value: Route.cardsHub) {
            Text("🃏").font(.title3)
        }
        .accessibilityLabel("Shiori Cards")
    }
}

/// The hub's top: today's pulls, how to make a card, friends' latest pulls and the collection's
/// stats. The album (my cards) follows as the hub's main content (`CardAlbumView(hub: true)`).
struct CardsHubIntro: View {
    @Environment(\.palette) private var palette
    private var store: CardStore {
        .shared
    }

    private var friendsPulls: [ShioriCard] {
        CardsHub.friendsPulls(store.album, me: store.me)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            makeCard
            if !friendsPulls.isEmpty {
                friendsStrip
            }
            stats
        }
    }

    private var makeCard: some View {
        HStack(alignment: .center, spacing: 14) {
            Text("🃏").font(.system(size: 40))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Make a card").font(.headline)
                    Spacer()
                    Text("Pulled today \(store.pulledToday[store.me ?? ""] ?? 0)/\(CardRules.dailyLimit)")
                        .font(.caption.weight(.bold).monospacedDigit())
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(palette.primary.opacity(0.18), in: Capsule())
                }
                Text("Open any chapter → screenshot button → Make a card")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .themedCard(padding: 14, cornerRadius: 18)
    }

    private var friendsStrip: some View {
        let pulls = friendsPulls
        let ids = pulls.map(\.id)
        return VStack(alignment: .leading, spacing: 8) {
            Text("From friends").font(.headline)
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 12) {
                    ForEach(pulls) { card in
                        NavigationLink(value: Route.cards(ids: ids, start: card.id)) {
                            CardThumb(card: card, showOwner: true).frame(width: 96)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 6)
                .padding(.horizontal, 4)
            }
            .scrollIndicators(.hidden)
        }
    }

    private var stats: some View {
        let mine = store.mine
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Collection").font(.headline)
                Spacer()
                Text(CardsHub.summary(mine)).font(.caption).foregroundStyle(.secondary)
            }
            if let rarest = CardAlbum.rarest(mine) {
                NavigationLink(value: Route.card(id: rarest.id)) {
                    HStack(spacing: 12) {
                        CardMiniature(card: rarest)
                            .frame(width: 56)
                            .shadow(
                                color: CardStyle.glow(rarest.grade).color,
                                radius: CardStyle.glow(rarest.grade).radius
                            )
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Rarest").font(.caption.weight(.bold)).foregroundStyle(.secondary)
                            Text(rarest.cardName).font(.subheadline.weight(.semibold)).lineLimit(1)
                            Text(rarest.grade.label).font(.caption).foregroundStyle(CardStyle.color(rarest.grade))
                        }
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(.tertiary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .themedCard(padding: 14, cornerRadius: 18)
    }
}

enum CardsHub {
    static let friendsLimit = 20

    /// Others' pulls, newest first.
    static func friendsPulls(_ album: [ShioriCard], me: String?, limit: Int = friendsLimit) -> [ShioriCard] {
        Array(album.filter { $0.owner != me }.sorted { $0.createdAt > $1.createdAt }.prefix(limit))
    }

    /// "12 cards · 5 series".
    static func summary(_ cards: [ShioriCard]) -> String {
        let series = Set(cards.map(CardAlbum.seriesID)).count
        let count = cards.count == 1 ? "1 card" : "\(cards.count) cards"
        return series == 1 ? "\(count) · 1 series" : "\(count) · \(series) series"
    }
}
