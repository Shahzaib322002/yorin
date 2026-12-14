import SwiftUI

/// How a row's cards look.
enum TVRowStyle {
    case poster, still

    var cardWidth: CGFloat {
        self == .poster ? TVTheme.posterWidth : TVTheme.stillWidth
    }

    var cardHeight: CGFloat {
        self == .poster ? TVTheme.posterHeight : TVTheme.stillHeight
    }
}

/// A titled horizontal row of cards. A lazy stack (nothing is built until it scrolls in), its own focus section,
/// focus restored to the last card when the row is entered again, and the next six pictures prefetched.
struct TVRow: View {
    let key: String
    let title: String
    let items: [TVItem]
    var style = TVRowStyle.poster
    /// Still cards resume playback instead of opening the page (Continue watching).
    var resumes = false
    var actions: (TVItem) -> [TVCardAction] = { _ in [] }

    @Environment(\.tvFocus) private var focus
    @Environment(\.tvRestore) private var restore
    @Environment(\.displayScale) private var displayScale
    @Environment(\.tvInset) private var inset

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .font(TVTheme.Fonts.rowTitle)
                .foregroundStyle(TVTheme.text)
                .padding(.leading, inset)
                .accessibilityAddTraits(.isHeader)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: TVTheme.cardGap) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        card(item)
                            .onAppear { prefetch(after: index) }
                    }
                }
                .padding(.vertical, TVTheme.space4)
            }
            .contentMargins(.leading, inset, for: .scrollContent)
            .contentMargins(.trailing, TVTheme.safeSide, for: .scrollContent)
            .scrollClipDisabled()
        }
        .focusSection()
        .modifier(TVRestoreFocus(target: restore(key).map { .item($0) }))
    }

    @ViewBuilder
    private func card(_ item: TVItem) -> some View {
        switch style {
        case .poster: TVPosterCard(item: item, rowKey: key, actions: actions(item))
        case .still: TVStillCard(item: item, rowKey: key, actions: actions(item), resumes: resumes)
        }
    }

    private func prefetch(after index: Int) {
        let urls = items.dropFirst(index + 1).prefix(6).compactMap { style == .poster ? $0.poster : $0.still }
        guard !urls.isEmpty else { return }
        let pixel = Int((style.cardWidth.rounded(.up) * max(displayScale, 1) * 1.1).rounded(.up))
        let list = Array(urls)
        let referer = items.first?.posterReferer
        Task(priority: .utility) { await TVImagePipeline.shared.prefetch(list, maxPixel: pixel, referer: referer) }
    }
}

/// Prefers the last focused card when focus enters the row.
struct TVRestoreFocus: ViewModifier {
    let target: TVFocusID?
    @Environment(\.tvFocus) private var focus
    @FocusState private var unused: TVFocusID?

    func body(content: Content) -> some View {
        if let focus, let target {
            content.defaultFocus(focus, target)
        } else {
            content
        }
    }
}

/// A row title with one line under it, for pages that group cards in sections.
struct TVSectionTitle: View {
    let text: String

    var body: some View {
        Text(text)
            .font(TVTheme.Fonts.rowTitle)
            .foregroundStyle(TVTheme.text)
            .accessibilityAddTraits(.isHeader)
    }
}
