import SwiftUI

/// Chips in rows, wrapping, up to `maxRows`; chips past it are left out.
struct ChipFlow: Layout {
    var spacing: CGFloat = 6
    var maxRows = 2
    var centered = false

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache _: inout ()) -> CGSize {
        let rows = rows(width: proposal.width ?? .infinity, subviews: subviews)
        let height = rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(rows.count - 1, 0))
        return CGSize(width: proposal.width ?? rows.map(\.width).max() ?? 0, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal _: ProposedViewSize, subviews: Subviews, cache _: inout ()) {
        let rows = rows(width: bounds.width, subviews: subviews)
        var placed: Set<Int> = []
        var y = bounds.minY
        for row in rows {
            var x = centered ? bounds.minX + (bounds.width - row.width) / 2 : bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
                x += size.width + spacing
                placed.insert(index)
            }
            y += row.height + spacing
        }
        // Chips that did not fit go off the card, which is clipped.
        for index in subviews.indices where !placed.contains(index) {
            subviews[index].place(at: CGPoint(x: -10000, y: -10000), proposal: .zero)
        }
    }

    private struct Row {
        var indices: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func rows(width: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = []
        var current = Row()
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            let needed = current.indices.isEmpty ? size.width : current.width + spacing + size.width
            if needed > width, !current.indices.isEmpty {
                rows.append(current)
                guard rows.count < maxRows else { return rows }
                current = Row()
            }
            current.width = current.indices.isEmpty ? size.width : current.width + spacing + size.width
            current.height = max(current.height, size.height)
            current.indices.append(index)
        }
        if !current.indices.isEmpty, rows.count < maxRows {
            rows.append(current)
        }
        return rows
    }
}
