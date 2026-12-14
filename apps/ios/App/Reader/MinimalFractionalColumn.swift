import MangaCore
import SwiftUI

/// Puts its one child on an edge, `fraction` of the way up the free height (0 bottom, 1 top).
struct MinimalFractionalColumn: Layout {
    var fraction: Double
    var trailing: Bool

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache _: inout ()) -> CGSize {
        let size = subviews.first?.sizeThatFits(.unspecified) ?? .zero
        return CGSize(width: proposal.width ?? size.width, height: proposal.height ?? size.height)
    }

    func placeSubviews(in bounds: CGRect, proposal _: ProposedViewSize, subviews: Subviews, cache _: inout ()) {
        guard let child = subviews.first else { return }
        let size = child.sizeThatFits(.unspecified)
        let top = ReaderMinimalLayout.topOffset(free: bounds.height, length: size.height, fraction: fraction)
        let x = trailing ? bounds.maxX - size.width : bounds.minX
        child.place(at: CGPoint(x: x, y: bounds.minY + top), proposal: ProposedViewSize(size))
    }
}
