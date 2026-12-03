import SwiftUI

/// Discover's hero: up to six trending titles with a banner, 16:10 cards with the neighbours peeking, page dots, and
/// an advance every 7 s unless the user is dragging.
struct DiscoverHero: View {
    let items: [CatalogMedia]

    @Environment(\.catalogActions) private var actions
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var current: Int?
    @State private var dragging = false

    var body: some View {
        VStack(spacing: 10) {
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 10) {
                    ForEach(items) { media in
                        HeroCard(media: media)
                            .containerRelativeFrame(.horizontal)
                            .id(media.id)
                    }
                }
                .scrollTargetLayout()
            }
            .contentMargins(.horizontal, 16, for: .scrollContent)
            .scrollTargetBehavior(.viewAligned)
            .scrollPosition(id: $current)
            .simultaneousGesture(DragGesture().onChanged { _ in dragging = true }.onEnded { _ in dragging = false })
            dots
        }
        .task(id: items.map(\.id)) {
            guard items.count > 1 else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(7))
                guard !Task.isCancelled, !dragging else { continue }
                let index = items.firstIndex { $0.id == current } ?? 0
                let next = items[(index + 1) % items.count].id
                if reduceMotion {
                    current = next
                } else {
                    withAnimation(.smooth(duration: 0.5)) { current = next }
                }
            }
        }
        .accessibilityIdentifier("discover.hero")
    }

    private var dots: some View {
        let index = items.firstIndex { $0.id == current } ?? 0
        return HStack(spacing: 6) {
            ForEach(items.indices, id: \.self) { dot in
                Circle()
                    .fill(dot == index ? Color.primary.opacity(0.75) : Color.primary.opacity(0.2))
                    .frame(width: 6, height: 6)
            }
        }
        .animation(.snappy, value: index)
        .accessibilityHidden(true)
    }
}

/// One hero card: the banner under a dark gradient, genres and year, the title, then Watch, + and ⓘ.
private struct HeroCard: View {
    let media: CatalogMedia

    @Environment(\.catalogActions) private var actions
    @State private var banner: UIImage?

    private static let radius: CGFloat = 18

    var body: some View {
        Button {
            actions.info(media)
        } label: {
            MediaPlaceholder(seed: media.title, systemImage: "")
                .aspectRatio(16 / 10, contentMode: .fit)
                .overlay {
                    if let banner {
                        Image(uiImage: banner).resizable().scaledToFill()
                    }
                }
                .overlay {
                    LinearGradient(
                        stops: [
                            .init(color: .clear, location: 0.25),
                            .init(color: .black.opacity(0.45), location: 0.6),
                            .init(color: .black.opacity(0.85), location: 1),
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                }
                .clipShape(RoundedRectangle(cornerRadius: Self.radius, style: .continuous))
        }
        .buttonStyle(.plain)
        .overlay(alignment: .bottomLeading) { details }
        .task(id: media.banner) { banner = await MediaImages.load(media.banner) }
        .accessibilityElement(children: .contain)
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 6) {
            let label = (media.genres.prefix(2) + [media.startYear.map(String.init)].compactMap(\.self))
                .joined(separator: " · ")
            if !label.isEmpty {
                Text(label).font(.footnote.weight(.medium)).foregroundStyle(.white.opacity(0.8))
            }
            Text(media.title)
                .font(.title2.weight(.bold))
                .foregroundStyle(.white)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
            HStack(spacing: 10) {
                Button {
                    actions.open(media)
                } label: {
                    Label("Watch", systemImage: "play.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 10)
                        .background(Capsule().fill(.white))
                }
                .accessibilityIdentifier("discover.hero.watch")
                roundButton("plus", label: "Plan to watch") { actions.addToPlan(media) }
                roundButton("info", label: "Info") { actions.info(media) }
            }
            .buttonStyle(.plain)
            .padding(.top, 4)
        }
        .padding(16)
    }

    private func roundButton(_ systemImage: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.body.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: 40, height: 40)
                .glassBackground(.ultraThinMaterial, solid: .black.opacity(0.5), in: Circle())
                .overlay(Circle().strokeBorder(.white.opacity(0.35), lineWidth: 1))
        }
        .accessibilityLabel(label)
    }
}

/// The hero's grey 16:10 card while trending loads.
struct DiscoverHeroSkeleton: View {
    var body: some View {
        VStack(spacing: 10) {
            SkeletonShape(cornerRadius: 18)
                .aspectRatio(16 / 10, contentMode: .fit)
                .padding(.horizontal, 16)
            Color.clear.frame(height: 6)
        }
        .accessibilityLabel("Loading")
    }
}
