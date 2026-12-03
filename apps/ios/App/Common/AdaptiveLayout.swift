import SwiftUI
import UIKit

/// iPad layout helpers. Phones keep their layouts: these only change things on an iPad, and
/// most only in a regular width window (not in a narrow Split View or Slide Over window).
enum AdaptiveLayout {
    /// Whether the window gets the iPad layouts: an iPad window of regular width. Phones in
    /// landscape (some are regular width) keep their phone layouts.
    @MainActor
    static func isPadRegular(_ sizeClass: UserInterfaceSizeClass?) -> Bool {
        isPad && sizeClass == .regular
    }

    @MainActor
    static var isPad: Bool {
        UIDevice.current.userInterfaceIdiom == .pad
    }

    /// Cover grids on an iPad use somewhat larger covers, which suit its viewing distance.
    @MainActor
    static var coverScale: CGFloat {
        isPad ? 1.3 : 1
    }

    /// The widest a plain list's rows get before the list gains side margins.
    static let readableWidth: CGFloat = 820

    /// Side margins that keep content at most `maxWidth` wide in a container `width` wide.
    static func sideMargin(width: CGFloat, maxWidth: CGFloat = readableWidth) -> CGFloat {
        max(0, (width - maxWidth) / 2)
    }
}

private struct ReadableContentWidth: ViewModifier {
    let maxWidth: CGFloat
    @State private var width: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .contentMargins(
                .horizontal,
                AdaptiveLayout.sideMargin(width: width, maxWidth: maxWidth),
                for: .scrollContent
            )
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }
}

private struct FormSheetSizing: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 18, *) {
            content.presentationSizing(.form)
        } else {
            content
        }
    }
}

extension View {
    /// Keeps a full-width scroll view's content to a readable width on wide windows.
    func readableContentWidth(_ maxWidth: CGFloat = AdaptiveLayout.readableWidth) -> some View {
        modifier(ReadableContentWidth(maxWidth: maxWidth))
    }

    /// On iPad, a sheet the size of a form rather than of the page; phones are unchanged.
    func formSheetSizing() -> some View {
        modifier(FormSheetSizing())
    }

    /// The pointer's lift over a card on iPad (a cover, a chapter), shaped like the card.
    func cardHoverEffect(cornerRadius: CGFloat = 8) -> some View {
        contentShape(.hoverEffect, RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .hoverEffect(.lift)
    }
}
