import SwiftUI

/// The Library's Shiori Cards row (Settings → Library → "Show Cards on Library"): your latest
/// pulls, newest first, and a "See all" into the cards hub. Hidden until you have a card.
struct CardsLibraryStrip: View {
    @Environment(\.palette) private var palette
    private var store: CardStore {
        .shared
    }

    var body: some View {
        let recent = CardsLibraryStrip.recent(store.album, me: store.me)
        let ids = recent.map(\.id)
        // A container that is always there, so its `.task` runs even while the row is empty
        // (a `Group` would hand the task to its children, and an empty one has none).
        VStack(alignment: .leading, spacing: 0) {
            if !recent.isEmpty {
                header
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 12) {
                        ForEach(recent) { card in
                            NavigationLink(value: Route.cards(ids: ids, start: card.id)) {
                                CardThumb(card: card).frame(width: 84)
                            }
                            .buttonStyle(PressableStyle())
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                }
                .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(.snappy, value: ids)
        .task {
            // Who "me" is comes from the Friends player, which the Library otherwise only
            // starts from the Arena card; the album may not have been loaded yet either.
            await FriendsStore.shared.start()
            await store.load()
        }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            LibraryRowHeader(title: "🃏 Shiori Cards")
            Spacer()
            NavigationLink(value: Route.cardsHub) {
                Text("See all")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.primary)
            }
            .padding(.horizontal, 16)
            .accessibilityLabel("See all cards")
        }
    }

    nonisolated static let limit = 12

    /// Your cards in the album, newest first; none until we know who you are.
    nonisolated static func recent(_ album: [ShioriCard], me: String?, limit: Int = limit) -> [ShioriCard] {
        guard let me else { return [] }
        return Array(album.filter { $0.owner == me }.sorted { $0.createdAt > $1.createdAt }.prefix(limit))
    }

    /// Whether the row belongs on the Library: switched on, Friends set up and not filtering.
    nonisolated static func shows(enabled: Bool, configured: Bool, narrowed: Bool) -> Bool {
        enabled && configured && !narrowed
    }
}
