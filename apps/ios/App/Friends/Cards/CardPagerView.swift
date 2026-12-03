import SwiftUI

/// The detail pager's index logic (CARD_SPEC §14): no wrap-around.
struct CardPager: Equatable {
    var ids: [String]

    /// How far ahead the carousel loads full images: the centred card and two each side.
    static let prefetchRadius = 2

    var count: Int {
        ids.count
    }

    /// The index of `id`, 0 when it isn't in the list.
    func index(of id: String?) -> Int {
        id.flatMap { ids.firstIndex(of: $0) } ?? 0
    }

    func next(_ index: Int) -> Int {
        guard !ids.isEmpty else { return 0 }
        return min(index + 1, count - 1)
    }

    func previous(_ index: Int) -> Int {
        max(index - 1, 0)
    }

    /// "3 of 15"; nil for a list of one (no indicator).
    func label(_ index: Int) -> String? {
        count > 1 ? "\(min(max(index, 0), count - 1) + 1) of \(count)" : nil
    }

    /// Under the card: "3 of 15 · Riku", just the owner for a list of one.
    func caption(_ index: Int, owner: String) -> String {
        label(index).map { "\($0) · \(owner)" } ?? owner
    }

    /// The indices to have full images for, nearest first: i, i + 1, i − 1, i + 2, i − 2 (inside
    /// the list).
    func prefetchWindow(_ index: Int, radius: Int = prefetchRadius) -> [Int] {
        guard !ids.isEmpty else { return [] }
        let center = min(max(index, 0), count - 1)
        var window = [center]
        for step in 1 ... max(radius, 1) where step <= radius {
            window += [center + step, center - step].filter { ids.indices.contains($0) }
        }
        return window
    }

    /// The card to show after `id` is deleted: the next one, else the previous, else none.
    func afterRemoving(_ id: String) -> (pager: CardPager, current: String?) {
        guard let index = ids.firstIndex(of: id) else { return (self, ids.first) }
        var rest = ids
        rest.remove(at: index)
        let current = rest.isEmpty ? nil : rest[min(index, rest.count - 1)]
        return (CardPager(ids: rest), current)
    }
}

/// The carousel's geometry (§14): the centred card at 86 % of the width (420 pt at most), its
/// neighbours peeking in at the sides, scaled to 0.9, dimmed and pulled 8 pt toward the centre.
enum CardCarousel {
    static let widthFraction: CGFloat = 0.86
    static let maxCardWidth: CGFloat = 420
    static let neighbourScale: CGFloat = 0.9
    static let neighbourOpacity: Double = 0.65
    static let pull: CGFloat = 8
    /// Room above and below the card inside the carousel, so its edge coming toward you on a
    /// tilt (8° with perspective, ~16 pt on a big card) isn't clipped by the scroll view.
    static let tiltRoom: CGFloat = 24

    /// The carousel's height: the card (5:7) plus the tilt room above and below.
    static func height(cardWidth: CGFloat) -> CGFloat {
        cardWidth * 7 / 5 + 8 + tiltRoom * 2
    }

    static func cardWidth(_ width: CGFloat) -> CGFloat {
        min(width * widthFraction, maxCardWidth)
    }

    /// 0 for the centred card, 1 for a neighbour (or farther), in between while swiping.
    static func distance(midX: CGFloat, center: CGFloat, cardWidth: CGFloat) -> CGFloat {
        guard cardWidth > 0 else { return 0 }
        return min(abs(midX - center) / cardWidth, 1)
    }

    static func scale(_ distance: CGFloat) -> CGFloat {
        1 - (1 - neighbourScale) * distance
    }

    static func opacity(_ distance: CGFloat) -> Double {
        1 - (1 - neighbourOpacity) * Double(distance)
    }
}

/// Cards one by one in a carousel over the album's order: the centred card big, the previous and
/// next peeking in; one card per swipe. Only the centred card runs the live holo; every card
/// remembers whether it's flipped. The current card's actions and details follow below.
struct CardDetailView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var pager: CardPager
    @State private var current: String?
    @State private var flipped: Set<String> = []
    @State private var loader = CardCarouselLoader()
    /// The card open in the 3D viewer.
    @State private var viewing: CardViewerItem?
    private var store: CardStore {
        .shared
    }

    init(ids: [String], start: String) {
        let list = ids.isEmpty ? [start] : ids
        _pager = State(initialValue: CardPager(ids: list))
        _current = State(initialValue: list.contains(start) ? start : list.first)
        #if DEBUG
            // DEBUG: `-cards-flip` opens the first card on its back, for screenshots.
            if ProcessInfo.processInfo.arguments.contains("-cards-flip") {
                _flipped = State(initialValue: [start])
            }
        #endif
    }

    init(id: String) {
        self.init(ids: [id], start: id)
    }

    private var shown: [String] {
        pager.ids.filter { store.card($0) != nil }
    }

    var body: some View {
        let shown = shown
        GeometryReader { proxy in
            let cardWidth = CardCarousel.cardWidth(proxy.size.width)
            ScrollView {
                VStack(spacing: 14) {
                    carousel(shown, width: proxy.size.width, cardWidth: cardWidth)
                    if let current, let card = store.card(current) {
                        Text(CardPager(ids: shown).caption(
                            shown.firstIndex(of: current) ?? 0,
                            owner: CardNames.name(card.owner)
                        ))
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(.thinMaterial, in: Capsule())
                        CardDetailPanel(
                            id: current,
                            images: loader.images[current] ?? CardImages(),
                            flipped: flipBinding(current),
                            deleted: { removed(current) }
                        )
                        .id(current)
                    }
                }
                .padding(.bottom, 16)
                .frame(maxWidth: .infinity)
            }
            .scrollIndicators(.hidden)
        }
        .overlay {
            if shown.isEmpty {
                ContentUnavailableView("Card not found", systemImage: "rectangle.portrait.slash")
            }
        }
        .themedBackground()
        .navigationTitle(current.flatMap { store.card($0)?.serialText } ?? "Card")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { loadWindow() }
        .onDisappear { loader.cancelAll() }
        .onChange(of: current) { _, _ in
            Haptics.play(.selection)
            loadWindow()
        }
        .onChange(of: current.flatMap { store.card($0) }.map(CardThumbCache.key)) { _, _ in
            current.map(loader.refresh)
        }
        .fullScreenCover(item: $viewing) { item in
            CardViewer3D(item: item) { side in
                // Come back on the face the viewer closed on.
                flipBinding(item.id).wrappedValue = side == .back
            }
        }
        #if DEBUG
        .onChange(of: current.flatMap { loader.images[$0] } != nil) { _, loaded in
            if loaded, Self.debugOpensViewer, let current {
                Self.debugOpensViewer = false
                open(current, pose: Self.debugPose)
            }
        }
        #endif
    }

    /// A tap on the centred card opens it in the 3D viewer (once its images are in); on a
    /// neighbour, it brings that card to the centre.
    private func tapped(_ id: String) {
        guard id == current else {
            withAnimation(.snappy) { current = id }
            return
        }
        open(id)
    }

    private func open(_ id: String, pose: CardSpin? = nil) {
        guard let card = store.card(id), let images = loader.images[id] else { return }
        Haptics.play(.press)
        viewing = CardViewerItem(
            card: card,
            images: images,
            side: flipped.contains(id) ? .back : .front,
            pose: pose
        )
    }

    #if DEBUG
        /// DEBUG: `-cards-viewer` opens the first card in the 3D viewer once it's loaded;
        /// `-cards-viewer-angle "35,-20"` holds it turned 35° sideways and 20° up/down.
        private static var debugOpensViewer = ProcessInfo.processInfo.arguments.contains("-cards-viewer")

        private static var debugPose: CardSpin? {
            guard let text = UserDefaults.standard.string(forKey: "cards-viewer-angle") else { return nil }
            let parts = text.split(separator: ",").compactMap { Float($0.trimmingCharacters(in: .whitespaces)) }
            guard parts.count == 2 else { return nil }
            return CardSpin(yaw: parts[0] * .pi / 180, pitch: parts[1] * .pi / 180)
        }
    #endif

    private func carousel(_ shown: [String], width: CGFloat, cardWidth: CGFloat) -> some View {
        ScrollView(.horizontal) {
            LazyHStack(spacing: 0) {
                ForEach(shown, id: \.self) { id in
                    if let card = store.card(id) {
                        CardCarouselItem(
                            card: card,
                            images: loader.images[id],
                            isActive: id == current,
                            flipped: flipped.contains(id)
                        )
                        .frame(width: cardWidth)
                        .visualEffect { content, geometry in
                            let midX = geometry.frame(in: .scrollView).midX
                            let distance = CardCarousel.distance(midX: midX, center: width / 2, cardWidth: cardWidth)
                            let side: CGFloat = midX < width / 2 ? 1 : -1
                            return content
                                .scaleEffect(CardCarousel.scale(distance))
                                .opacity(CardCarousel.opacity(distance))
                                .offset(x: side * CardCarousel.pull * distance)
                        }
                        // Double-tap still flips in place; one tap opens the 3D viewer (after the
                        // double-tap's short wait).
                        .onTapGesture(count: 2) { flip(id) }
                        .onTapGesture { tapped(id) }
                        .accessibilityAction(named: "Open in 3D") { open(id) }
                    }
                }
            }
            .scrollTargetLayout()
        }
        .contentMargins(.horizontal, (width - cardWidth) / 2, for: .scrollContent)
        .contentMargins(.vertical, CardCarousel.tiltRoom, for: .scrollContent)
        // One card per swipe: a fast fling moves at most the carousel's width.
        .scrollTargetBehavior(.viewAligned(limitBehavior: .always))
        .scrollPosition(id: $current, anchor: .center)
        .scrollIndicators(.hidden)
        .frame(height: CardCarousel.height(cardWidth: cardWidth))
    }

    private func loadWindow() {
        let ids = shown
        loader.update(ids: ids, index: ids.firstIndex(of: current ?? "") ?? 0)
    }

    private func flip(_ id: String) {
        withAnimation(.spring(response: 0.5, dampingFraction: 0.8)) {
            if flipped.contains(id) {
                flipped.remove(id)
            } else {
                flipped.insert(id)
            }
        }
        Haptics.play(.selection)
    }

    private func flipBinding(_ id: String) -> Binding<Bool> {
        Binding {
            flipped.contains(id)
        } set: { on in
            if on {
                flipped.insert(id)
            } else {
                flipped.remove(id)
            }
        }
    }

    private func removed(_ id: String) {
        let next = pager.afterRemoving(id)
        pager = next.pager
        current = next.current
        if next.current == nil {
            dismiss()
        }
    }
}

/// One card in the carousel: its album thumbnail at once, cross-fading to the full card when its
/// images are in (never an empty dark box); flipped, the back.
private struct CardCarouselItem: View {
    let card: ShioriCard
    let images: CardImages?
    let isActive: Bool
    let flipped: Bool

    private var store: CardStore {
        .shared
    }

    var body: some View {
        ZStack {
            if flipped {
                CardBackImage(face: CardBackFace(card: card))
                    .rotation3DEffect(.degrees(180), axis: (x: 0, y: 1, z: 0))
            } else {
                // One card only: the thumbnail is the live card's placeholder, inside its tilted
                // layer, so tilting never reveals a still copy behind it.
                if let images {
                    CardForgingFrame(
                        card: card,
                        images: images,
                        animated: isActive,
                        draggable: false,
                        showsLoading: false,
                        placeholder: card
                    )
                } else {
                    CardMiniature(card: card)
                }
            }
        }
        .rotation3DEffect(.degrees(flipped ? 180 : 0), axis: (x: 0, y: 1, z: 0))
        .frame(maxHeight: .infinity, alignment: .top)
    }
}
