import SwiftUI

// Modern Browse's featured carousel.

/// A hero title: its shelf item plus what the buttons do.
struct HeroEntry: Identifiable {
    let item: ShelfItem
    /// Small caps over the title: the source, genres or year.
    var eyebrow: String?
    var primaryTitle: String
    var primaryImage: String
    let primary: () -> Void
    var secondaryImage: String?
    var secondaryLabel: String?
    var secondary: (() -> Void)?

    var id: String {
        item.id
    }
}

/// The hero's titles while they load, once they have, or nothing (failed, or none with art).
enum HeroState {
    case loading
    case ready([HeroEntry])
    case none

    var entries: [HeroEntry] {
        if case let .ready(entries) = self {
            return entries
        }
        return []
    }
}

/// The featured carousel: big cards with the neighbours peeking, page dots, and an advance every 7 s while the user
/// isn't touching it (never with Reduce Motion). `current` follows the visible card, for the backdrop.
struct ModernHero: View {
    let entries: [HeroEntry]
    @Binding var current: String?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var dragging = false

    var body: some View {
        VStack(spacing: 12) {
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 12) {
                    ForEach(entries) { entry in
                        ModernHeroCard(entry: entry)
                            .containerRelativeFrame(.horizontal)
                            .id(Optional(entry.id))
                    }
                }
                .scrollTargetLayout()
            }
            .contentMargins(.horizontal, ModernMetrics.gutter, for: .scrollContent)
            .scrollTargetBehavior(.viewAligned)
            .scrollPosition(id: $current)
            .scrollClipDisabled()
            .simultaneousGesture(DragGesture().onChanged { _ in dragging = true }.onEnded { _ in dragging = false })
            if entries.count > 1 {
                dots
            }
        }
        .onAppear {
            if current == nil || !entries.contains(where: { $0.id == current }) {
                current = entries.first?.id
            }
        }
        .task(id: entries.map(\.id)) {
            guard entries.count > 1, !reduceMotion else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(7))
                guard !Task.isCancelled, !dragging else { continue }
                let index = entries.firstIndex { $0.id == current } ?? 0
                withAnimation(.smooth(duration: 0.6)) { current = entries[(index + 1) % entries.count].id }
            }
        }
        .accessibilityIdentifier("browse.modern.hero")
    }

    private var dots: some View {
        let index = entries.firstIndex { $0.id == current } ?? 0
        return HStack(spacing: 6) {
            ForEach(entries.indices, id: \.self) { dot in
                Capsule()
                    .fill(Color.primary.opacity(dot == index ? 0.7 : 0.18))
                    .frame(width: dot == index ? 18 : 6, height: 6)
            }
        }
        .animation(reduceMotion ? nil : .snappy, value: index)
        .accessibilityHidden(true)
    }
}

/// One hero card, 16:11. With wide art the art fills it and the title sits at the bottom; with only a cover, the
/// cover blurred fills it, the cover itself leans at the right and the title and buttons sit beside it.
private struct ModernHeroCard: View {
    let entry: HeroEntry

    static let aspect: CGFloat = 16 / 11

    private var hasArt: Bool {
        entry.item.art != nil
    }

    var body: some View {
        let item = entry.item
        Color.clear
            .aspectRatio(Self.aspect, contentMode: .fit)
            .background {
                if hasArt {
                    ShelfImage(url: item.art, referer: item.referer, seed: item.title)
                } else {
                    ShelfImage(url: item.cover, referer: item.referer, seed: item.title)
                        .scaleEffect(1.3)
                        .blur(radius: 28, opaque: true)
                        .overlay(Color.black.opacity(0.18))
                }
            }
            .overlay {
                LinearGradient(
                    stops: hasArt
                        ? [
                            .init(color: .clear, location: 0.3),
                            .init(color: .black.opacity(0.5), location: 0.62),
                            .init(color: .black.opacity(0.88), location: 1),
                        ]
                        : [
                            .init(color: .black.opacity(0.05), location: 0),
                            .init(color: .black.opacity(0.55), location: 1),
                        ],
                    startPoint: hasArt ? .top : .trailing,
                    endPoint: hasArt ? .bottom : .leading
                )
            }
            .overlay {
                GeometryReader { proxy in
                    let height = proxy.size.height
                    let posterHeight = height * 0.8
                    let posterWidth = posterHeight / 1.5
                    ZStack(alignment: .bottomLeading) {
                        if !hasArt {
                            ShelfImage(url: item.cover, referer: item.referer, seed: item.title)
                                .frame(width: posterWidth, height: posterHeight)
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .overlay {
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .strokeBorder(.white.opacity(0.3), lineWidth: 0.5)
                                }
                                .shadow(color: .black.opacity(0.45), radius: 14, y: 8)
                                .rotationEffect(.degrees(2.5))
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
                                .padding(.trailing, 20)
                        }
                        details
                            .frame(
                                width: hasArt ? proxy.size.width : proxy.size.width - posterWidth - 30,
                                alignment: .leading
                            )
                    }
                    .frame(width: proxy.size.width, height: proxy.size.height, alignment: .bottomLeading)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: ModernMetrics.heroRadius, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: ModernMetrics.heroRadius, style: .continuous))
            .onTapGesture(perform: entry.primary)
            .shadow(color: .black.opacity(0.18), radius: 18, y: 10)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(AccessibilityText.join([entry.item.title, entry.eyebrow]))
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let eyebrow = entry.eyebrow, !eyebrow.isEmpty {
                Text(eyebrow.uppercased())
                    .font(.caption2.weight(.bold))
                    .tracking(0.8)
                    .foregroundStyle(.white.opacity(0.75))
                    .lineLimit(2)
            }
            Text(entry.item.title)
                .font((hasArt ? Font.title2 : .title3).weight(.bold))
                .foregroundStyle(.white)
                .lineLimit(hasArt ? 2 : 3)
                .multilineTextAlignment(.leading)
                .minimumScaleFactor(0.85)
            if !hasArt, let subtitle = entry.item.subtitle {
                Text(subtitle).font(.subheadline).foregroundStyle(.white.opacity(0.75)).lineLimit(1)
            }
            if entry.item.progress > 0 {
                HStack(spacing: 8) {
                    MediaProgressBar(value: entry.item.progress, tint: .white, height: 4)
                        .frame(maxWidth: 120)
                    Text("\(Int((entry.item.progress * 100).rounded()))%")
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.8))
                }
                .padding(.top, 2)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(Int((entry.item.progress * 100).rounded())) percent read")
            }
            HStack(spacing: 10) {
                Button(action: entry.primary) {
                    Label(entry.primaryTitle, systemImage: entry.primaryImage)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                        .fixedSize()
                        .foregroundStyle(.black)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)
                        .background(Capsule().fill(.white))
                }
                .accessibilityIdentifier("browse.modern.hero.primary")
                if let secondary = entry.secondary, let image = entry.secondaryImage {
                    Button(action: secondary) {
                        Image(systemName: image)
                            .font(.body.weight(.semibold))
                            .foregroundStyle(.white)
                            .frame(width: 38, height: 38)
                            .glassBackground(.ultraThinMaterial, solid: .black.opacity(0.5), in: Circle())
                            .overlay(Circle().strokeBorder(.white.opacity(0.35), lineWidth: 1))
                    }
                    .accessibilityLabel(entry.secondaryLabel ?? "")
                }
            }
            .buttonStyle(.plain)
            .padding(.top, 6)
        }
        .padding(18)
    }
}

/// The hero's shape while its titles load.
struct ModernHeroSkeleton: View {
    var body: some View {
        VStack(spacing: 12) {
            SkeletonShape(cornerRadius: ModernMetrics.heroRadius)
                .aspectRatio(16 / 11, contentMode: .fit)
                .padding(.horizontal, ModernMetrics.gutter)
            Color.clear.frame(height: 6)
        }
        .accessibilityElement()
        .accessibilityLabel("Loading")
    }
}
