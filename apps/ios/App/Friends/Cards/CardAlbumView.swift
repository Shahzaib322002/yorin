import SwiftUI

/// The album (CARD_SPEC §11, §13): my cards or every Arena player's ("Mine · Everyone", remembered
/// per device), filtered and sorted, in season sections under a sticky header. Tapping a card opens
/// the pager over this exact order.
struct CardAlbumView: View {
    /// The Shiori Cards hub: today's pulls, friends' pulls and stats above the collection.
    var hub = false

    @Environment(\.palette) private var palette
    @AppStorage(CardCollectionScope.key) private var scope: CardCollectionScope = .mine
    @State private var filter = CardAlbumFilter()
    @State private var sort: CardAlbumSort = .newest
    private var store: CardStore {
        .shared
    }

    private var source: [ShioriCard] {
        scope.cards(store.album, me: store.me)
    }

    private var sections: [CardAlbumSection] {
        CardAlbum.collection(
            source,
            filter: filter,
            sort: sort,
            zone: store.zone,
            ownerName: CardNames.name
        )
    }

    /// The width the grid lays out in (the page minus its margins), measured.
    @State private var gridWidth: CGFloat = 0

    var body: some View {
        let sections = sections
        let ids = sections.flatMap { $0.cards.map(\.id) }
        ScrollView {
            if hub {
                CardsHubIntro()
                    .padding(.horizontal, 16)
                    .padding(.top, 12)
                HStack {
                    Text(scope.heading).font(.title3.weight(.bold))
                    Spacer()
                }
                .padding(.horizontal, 16)
                .padding(.top, 18)
            }
            if ids.isEmpty {
                CardAlbumEmpty(filtered: filter.isActive) { filter = CardAlbumFilter() }
                    .padding(.top, 48)
            } else {
                // Rows of fixed-size cells in a lazy stack (not a LazyVGrid): every row's height is
                // known from the width alone, so updates to the album while scrolling don't make
                // the stack re-estimate rows and move the page.
                let grid = CardAlbumGrid(width: gridWidth)
                LazyVStack(alignment: .leading, spacing: CardAlbumGrid.rowSpacing, pinnedViews: [.sectionHeaders]) {
                    ForEach(sections) { section in
                        Section {
                            ForEach(grid.rows(section.cards)) { row in
                                HStack(alignment: .top, spacing: CardAlbumGrid.spacing) {
                                    ForEach(row.cards) { card in
                                        NavigationLink(value: Route.cards(ids: ids, start: card.id)) {
                                            CardThumb(card: card, showOwner: scope == .everyone, width: grid.cellWidth)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }
                        } header: {
                            sectionHeader(section)
                        }
                    }
                }
                .padding(.horizontal, CardAlbumGrid.margin)
                .padding(.bottom, 24)
            }
        }
        .frame(maxWidth: 900)
        .onGeometryChange(for: CGFloat.self) { $0.size.width - CardAlbumGrid.margin * 2 } action: { gridWidth = $0 }
        .frame(maxWidth: .infinity)
        .safeAreaInset(edge: .top, spacing: 0) { header(count: ids.count) }
        .themedBackground()
        .navigationTitle(hub ? "Shiori Cards" : "Card album")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await store.load(force: true) }
        .task { await store.load() }
        .onChange(of: scope) {
            filter.owner = nil
            if !CardAlbumSort.offered(scope).contains(sort) {
                sort = .newest
            }
        }
    }

    /// The sticky header: scope, grade chips (tap to filter), the count and the filter menu.
    private func header(count: Int) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("Collection", selection: $scope) {
                ForEach(CardCollectionScope.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            CardGradeCounts(cards: source, selected: $filter.grades)
            HStack {
                Text(count == 1 ? "1 card" : "\(count) cards")
                    .font(.footnote.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.secondary)
                Spacer()
                filterMenu
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 10)
        .frame(maxWidth: 900)
        .frame(maxWidth: .infinity)
        .background(.bar)
        .overlay(alignment: .bottom) { Divider() }
    }

    private func sectionHeader(_ section: CardAlbumSection) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(section.title).font(.headline)
            Spacer()
            Text(section.cards.count == 1 ? "1 card" : "\(section.cards.count) cards")
                .font(.caption.weight(.semibold).monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 4)
        .background(palette.background.opacity(0.94))
        .accessibilityAddTraits(.isHeader)
    }

    private var filterMenu: some View {
        Menu {
            Picker("Sort", selection: $sort) {
                ForEach(CardAlbumSort.offered(scope)) { Text($0.title).tag($0) }
            }
            Menu("Rank") {
                ForEach(CardGrade.allCases) { grade in
                    Toggle(grade.label, isOn: binding(grade, in: \.grades))
                }
            }
            Menu("Theme") {
                ForEach(CardTheme.allCases) { theme in
                    Toggle(theme.name, isOn: binding(theme, in: \.themes))
                }
            }
            Menu("Series") {
                Picker("Series", selection: $filter.series) {
                    Text("All series").tag(String?.none)
                    ForEach(CardAlbum.series(in: source), id: \.id) { Text($0.title).tag(String?.some($0.id)) }
                }
            }
            if scope == .everyone {
                Menu("Owner") {
                    Picker("Owner", selection: $filter.owner) {
                        Text("Everyone").tag(String?.none)
                        ForEach(owners, id: \.id) { Text($0.name).tag(String?.some($0.id)) }
                    }
                }
            }
            if filter.isActive {
                Button("Clear filters", role: .destructive) { filter = CardAlbumFilter() }
            }
        } label: {
            Label(
                sort.title,
                systemImage: filter.isActive
                    ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle"
            )
            .font(.footnote.weight(.semibold))
        }
        .accessibilityLabel("Filter and sort")
    }

    private var owners: [(id: String, name: String)] {
        Set(store.album.map(\.owner)).map { ($0, CardNames.name($0)) }.sorted { $0.name < $1.name }
    }

    private func binding<T: Hashable>(_ value: T, in path: WritableKeyPath<CardAlbumFilter, Set<T>>) -> Binding<Bool> {
        Binding {
            filter[keyPath: path].contains(value)
        } set: { on in
            if on {
                filter[keyPath: path].insert(value)
            } else {
                filter[keyPath: path].remove(value)
            }
        }
    }
}

/// No cards (yet, or for these filters): three fanned card backs.
private struct CardAlbumEmpty: View {
    let filtered: Bool
    let clear: () -> Void

    var body: some View {
        VStack(spacing: 18) {
            ZStack {
                ForEach([-8.0, 0, 8], id: \.self) { angle in
                    CardBackView(glow: nil)
                        .frame(width: 96)
                        .rotationEffect(.degrees(angle), anchor: .bottom)
                        .offset(x: angle * 3)
                        .shadow(color: .black.opacity(0.25), radius: 6, y: 3)
                }
            }
            .frame(height: 150)
            .accessibilityHidden(true)
            Text(filtered ? "No cards match" : "No cards yet").font(.title3.weight(.bold))
            Text(filtered ? "Try fewer filters." : "In the reader, tap the camera button → Make a card.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            if filtered {
                Button("Clear filters", action: clear).buttonStyle(.bordered)
            }
        }
        .padding(.horizontal, 32)
        .frame(maxWidth: .infinity)
    }
}

/// Player names for cards, from the Arena.
@MainActor
enum CardNames {
    static func name(_ id: String) -> String {
        if id == FriendsStore.shared.profile?.id {
            return "You"
        }
        return FriendsStore.shared.arena?.player(id)?.name ?? "Someone"
    }

    /// The real name (for the printable back: "Pulled by Riku", never "You").
    static func player(_ id: String) -> String {
        if id == FriendsStore.shared.profile?.id, let mine = FriendsStore.shared.profile?.displayName {
            return mine
        }
        return FriendsStore.shared.arena?.player(id)?.name ?? "Someone"
    }
}

/// How many cards of each grade, as small coloured chips; with `selected`, a tap toggles that
/// grade in the album's filter.
struct CardGradeCounts: View {
    let cards: [ShioriCard]
    var selected: Binding<Set<CardGrade>>?

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(CardAlbum.counts(cards), id: \.grade) { item in
                    chip(item.grade, count: item.count)
                }
            }
        }
        .scrollIndicators(.hidden)
    }

    @ViewBuilder
    private func chip(_ grade: CardGrade, count: Int) -> some View {
        let on = selected?.wrappedValue.contains(grade) ?? false
        let label = HStack(spacing: 4) {
            Text(grade.rank)
            Text("\(count)").monospacedDigit()
        }
        .font(.caption.weight(.bold))
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(CardStyle.color(grade).opacity(on ? 0.6 : count >= 1 ? 0.28 : 0.1), in: Capsule())
        .overlay { Capsule().strokeBorder(CardStyle.color(grade), lineWidth: on ? 1.5 : 0) }
        .opacity(count >= 1 || on ? 1 : 0.5)
        if let selected {
            Button {
                if on {
                    selected.wrappedValue.remove(grade)
                } else {
                    selected.wrappedValue.insert(grade)
                }
                Haptics.play(.selection)
            } label: { label }
                .buttonStyle(.plain)
                .accessibilityLabel("\(count) \(grade.name)")
                .accessibilityAddTraits(on ? .isSelected : [])
        } else {
            label.accessibilityLabel("\(count) \(grade.name)")
        }
    }
}

enum CardStyle {
    /// The rank's colour (Cards v1.2 brief §6).
    static func color(_ grade: CardGrade) -> Color {
        Color(cardHex: grade.rankHex) ?? .gray
    }

    /// The thumbnail glow: the rank's colour, stronger for higher ranks.
    static func glow(_ grade: CardGrade) -> (color: Color, radius: CGFloat) {
        let color = color(grade)
        switch grade {
        case .common, .uncommon: return (color.opacity(0.25), 4)
        case .rare, .epic: return (color.opacity(0.55), 8)
        case .legendary, .mythic, .secret: return (color.opacity(0.75), 12)
        }
    }
}

/// A small, still card with its grade glow, name and grade (and the ✨ Custom mark).
struct CardThumb: View {
    let card: ShioriCard
    var showOwner = false
    /// A fixed width from the layout (the album grid): the card is then exactly 5:7 of it and
    /// the cell's size never depends on its image.
    var width: CGFloat?

    var body: some View {
        let glow = CardStyle.glow(card.grade)
        VStack(alignment: .leading, spacing: 5) {
            CardMiniature(card: card)
                .frame(width: width, height: width.map { $0 * 7 / 5 })
                .shadow(color: glow.color, radius: glow.radius)
                .overlay(alignment: .topLeading) {
                    if card.frameImagePath != nil {
                        Text("✨ Custom")
                            .font(.system(size: 9, weight: .bold))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(.black.opacity(0.6), in: Capsule())
                            .foregroundStyle(.white)
                            .padding(5)
                    }
                }
                .overlay(alignment: .topTrailing) {
                    if card.favorite {
                        Image(systemName: "heart.fill").font(.caption2).foregroundStyle(.pink).padding(6)
                    }
                }
            Text(card.cardName).font(.caption.weight(.semibold)).lineLimit(1)
            Text(showOwner ? "\(CardNames.name(card.owner)) · \(card.grade.label)" : card.grade.label)
                .font(.caption2)
                .foregroundStyle(CardStyle.color(card.grade))
                .lineLimit(1)
        }
        .frame(width: width, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// A still card from the thumbnail cache (300 × 420, rendered once per card and frame).
struct CardMiniature: View {
    let card: ShioriCard

    @State private var image: UIImage?
    private var store: CardStore {
        .shared
    }

    var body: some View {
        let key = CardThumbCache.key(card)
        let shape = RoundedRectangle(cornerRadius: 4, style: .continuous)
        GeometryReader { proxy in
            let radius = CardSpec.cornerRadius(width: proxy.size.width)
            Group {
                if let image = image ?? CardThumbCache.shared.cached(key) {
                    ZStack {
                        Image(uiImage: image).resizable()
                        CardShineLayer(grade: card.grade, context: .thumbnail)
                    }
                    .compositingGroup()
                } else {
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .fill(CardStyle.color(card.grade).opacity(0.15))
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        }
        .aspectRatio(5.0 / 7.0, contentMode: .fit)
        .contentShape(shape)
        .task(id: key) {
            guard CardThumbCache.shared.cached(key) == nil else { return }
            let images = await store.images(for: card)
            image = await CardThumbCache.shared.render(
                key: key,
                face: CardFace(card: card, zone: store.zone),
                art: images.art,
                customFrame: images.customFrame
            )
        }
        .accessibilityLabel("\(card.grade.name) card: \(card.cardName)")
    }
}

/// Album thumbnails, rendered off the main thread once per card and frame (§13).
final class CardThumbCache: @unchecked Sendable {
    static let shared = CardThumbCache()
    /// 1500 × 2100 × 0.2 = 300 × 420.
    static let scale: CGFloat = 0.2
    private let cache = NSCache<NSString, UIImage>()

    init() {
        cache.countLimit = 400
    }

    /// `card id | frame_path | frame_anim | name`.
    static func key(_ card: ShioriCard) -> String {
        "\(card.id)|\(card.framePath ?? "")|\(card.frameAnimPath ?? "")|\(card.cardName)"
    }

    func cached(_ key: String) -> UIImage? {
        cache.object(forKey: key as NSString)
    }

    func render(key: String, face: CardFace, art: CGImage?, customFrame: CGImage?) async -> UIImage? {
        if let hit = cached(key) {
            return hit
        }
        guard let pack = CardPack.bundled else { return nil }
        let image = await Task.detached(priority: .userInitiated) {
            CardRenderer.render(face, art: art, customFrame: customFrame, pack: pack, scale: Self.scale)
        }.value
        cache.setObject(image, forKey: key as NSString)
        return image
    }
}
