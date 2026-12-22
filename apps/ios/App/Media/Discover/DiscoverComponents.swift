import SwiftUI

/// A Discover row's header: the title in sentence case, an optional caption, and "See all ›". The whole header is
/// the tap target.
struct DiscoverHeader: View {
    let title: String
    var caption: String?
    var seeAll: (() -> Void)?

    @Environment(\.palette) private var palette

    var body: some View {
        Button {
            seeAll?()
        } label: {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.title2.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    if let caption {
                        Text(caption).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Spacer(minLength: 8)
                if seeAll != nil {
                    HStack(spacing: 3) {
                        Text("See all")
                        Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
                    }
                    .font(.body)
                    .foregroundStyle(palette.primary)
                }
            }
            .padding(.horizontal, 16)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .allowsHitTesting(seeAll != nil)
        .accessibilityAddTraits(.isHeader)
        .accessibilityHint(seeAll == nil ? "" : "Shows all")
    }
}

/// One catalog title as a poster with its caption.
struct CatalogPoster: View {
    let media: CatalogMedia
    var caption: String?
    var inLibrary = false

    var body: some View {
        MediaPosterCell(
            title: media.title,
            coverURL: media.cover,
            subtitle: caption ?? media.posterCaption,
            inLibrary: inLibrary
        )
    }
}

/// A horizontal row of catalog posters; a tap goes through the matcher, a long press offers the info page.
struct CatalogPosterRow: View {
    let items: [CatalogMedia]
    var caption: (CatalogMedia) -> String? = { _ in nil }

    @Environment(\.catalogActions) private var actions

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(alignment: .top, spacing: 12) {
                ForEach(items) { media in
                    CatalogPosterButton(media: media, caption: caption(media))
                        .frame(width: DiscoverMetrics.posterWidth)
                }
            }
            .padding(.horizontal, 16)
        }
    }
}

/// A catalog poster that opens through the matcher, with Info and Plan to watch on a long press.
struct CatalogPosterButton: View {
    let media: CatalogMedia
    var caption: String?

    @Environment(\.catalogActions) private var actions

    var body: some View {
        Button {
            actions.open(media)
        } label: {
            CatalogPoster(media: media, caption: caption)
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("Watch", systemImage: "play.fill") { actions.open(media) }
            Button("Info", systemImage: "info.circle") { actions.info(media) }
            Button("Plan to watch", systemImage: "plus") { actions.addToPlan(media) }
        }
    }
}

enum DiscoverMetrics {
    static let posterWidth: CGFloat = 118
}

/// Four pulsing grey poster shapes while a row loads.
struct PosterRowSkeleton: View {
    var body: some View {
        // Four fixed-width cards are wider than a phone: a horizontal scroll view (not scrollable) clips them to
        // the screen instead of widening the page they sit in.
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 12) {
                ForEach(0 ..< 4, id: \.self) { _ in
                    VStack(alignment: .leading, spacing: 6) {
                        SkeletonShape(cornerRadius: 8).aspectRatio(2 / 3, contentMode: .fit)
                        SkeletonShape(cornerRadius: 4).frame(width: 90, height: 10)
                        SkeletonShape(cornerRadius: 4).frame(width: 60, height: 8)
                    }
                    .frame(width: DiscoverMetrics.posterWidth)
                }
            }
            .padding(.horizontal, 16)
        }
        .scrollDisabled(true)
        .accessibilityLabel("Loading")
    }
}

/// A grey shape that pulses (still with Reduce Motion). The pulse animates only the shape's own opacity: a
/// `withAnimation(.repeatForever)` started in `onAppear` also caught the layout settling around it (the search field,
/// the rows above), so whole screens bounced up and down for as long as a skeleton was on screen.
struct SkeletonShape: View {
    var cornerRadius: CGFloat = 8

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).fill(Color.primary.opacity(0.1))
        if reduceMotion {
            shape
        } else {
            shape.phaseAnimator([false, true]) { content, dim in
                content.opacity(dim ? 0.5 : 1)
            } animation: { _ in
                .easeInOut(duration: 0.9)
            }
        }
    }
}

/// A failed row: one quiet line and Retry.
struct RowFailedLine: View {
    let title: String
    let retry: () -> Void

    @Environment(\.palette) private var palette

    var body: some View {
        HStack {
            Text("Couldn't load \(title)")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer()
            Button("Retry", action: retry)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(palette.primary)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
    }
}

/// One line of genre capsules; a tap opens the genre's grid.
struct GenreChips: View {
    let pick: (String) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(AniListQueries.genres, id: \.self) { genre in
                    Button(genre) { pick(genre) }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(Capsule().fill(.primary.opacity(0.07)))
                        .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
        }
    }
}

/// A small capsule label (genres, Tracked, In library, LIVE).
struct TagCapsule: View {
    let text: String
    var tint: Color = .secondary
    var filled = false

    var body: some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(filled ? Color.white : tint)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(Capsule().fill(filled ? tint : tint.opacity(0.14)))
            .lineLimit(1)
    }
}
